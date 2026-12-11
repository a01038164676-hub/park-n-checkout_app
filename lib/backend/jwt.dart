import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'config.dart';
import 'errors.dart';

/// 로그인한 사람 (예전 JwtPrincipal)
class Principal {
  const Principal(this.type, this.id, this.sessionId);

  /// USER / GUEST
  final String type;

  /// 회원 아이디 또는 비회원 번호(guest_id)
  final String id;
  final String? sessionId;

  bool get isUser => type == 'USER';
  bool get isGuest => type == 'GUEST';
  String? get userId => isUser ? id : null;
  int? get guestId => isGuest ? int.tryParse(id) : null;

  /// created_by / updated_by 에 남기는 값 (예전 LoginUserAuditorAware)
  String get auditor => isUser ? id : 'GUEST:$id';
}

/// JWT 발급·검증 (HS256). 토큰 내용은 예전 서버와 같음: sub=아이디, typ=USER/GUEST, sid=세션, tt=access/refresh
class JwtUtil {
  JwtUtil(Config cfg)
      : _key = utf8.encode(_padSecret(cfg.jwtSecret)),
        accessMinutes = cfg.accessTokenMinutes,
        refreshDays = cfg.refreshTokenDays;

  static const tokenAccess = 'access';
  static const tokenRefresh = 'refresh';

  final List<int> _key;
  final int accessMinutes;
  final int refreshDays;

  int get accessExpiresInSeconds => accessMinutes * 60;

  static String _padSecret(String? secret) {
    final s = secret ?? '';
    if (utf8.encode(s).length < 32) return '$s-pnc-default-padding-0123456789abcdefghijklmnop';
    return s;
  }

  String createAccessToken(Principal p) =>
      _create(p, tokenAccess, DateTime.now().add(Duration(minutes: accessMinutes)));

  String createRefreshToken(Principal p) =>
      _create(p, tokenRefresh, DateTime.now().add(Duration(days: refreshDays)));

  String _create(Principal p, String tokenType, DateTime expiresAt) {
    final header = {'alg': 'HS256', 'typ': 'JWT'};
    final claims = {
      'sub': p.id,
      'typ': p.type,
      'sid': p.sessionId,
      'tt': tokenType,
      'iat': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      'exp': expiresAt.millisecondsSinceEpoch ~/ 1000,
    };
    final h = _b64(utf8.encode(jsonEncode(header)));
    final c = _b64(utf8.encode(jsonEncode(claims)));
    final sig = _b64(Hmac(sha256, _key).convert(utf8.encode('$h.$c')).bytes);
    return '$h.$c.$sig';
  }

  /// 서명·만료·토큰 종류 확인. 실패하면 JWT_EXPIRED / INVALID_JWT
  Principal parse(String token, String expectedTokenType) {
    final parts = token.trim().split('.');
    if (parts.length != 3) throw ApiException(ErrorCode.INVALID_JWT);
    Map<String, dynamic> header;
    Map<String, dynamic> claims;
    try {
      header = jsonDecode(utf8.decode(_unb64(parts[0]))) as Map<String, dynamic>;
      claims = jsonDecode(utf8.decode(_unb64(parts[1]))) as Map<String, dynamic>;
    } catch (_) {
      throw ApiException(ErrorCode.INVALID_JWT);
    }
    final alg = header['alg'];
    final Hash hash = switch (alg) {
      'HS256' => sha256,
      'HS384' => sha384,
      'HS512' => sha512,
      _ => throw ApiException(ErrorCode.INVALID_JWT),
    };
    final expected = Hmac(hash, _key).convert(utf8.encode('${parts[0]}.${parts[1]}')).bytes;
    List<int> actual;
    try {
      actual = _unb64(parts[2]);
    } catch (_) {
      throw ApiException(ErrorCode.INVALID_JWT);
    }
    if (!_constantTimeEquals(expected, actual)) throw ApiException(ErrorCode.INVALID_JWT);

    final exp = claims['exp'];
    if (exp is num && DateTime.now().millisecondsSinceEpoch ~/ 1000 >= exp) {
      throw ApiException(ErrorCode.JWT_EXPIRED);
    }
    if (claims['tt'] != expectedTokenType) throw ApiException(ErrorCode.INVALID_JWT);
    final type = claims['typ'];
    final sub = claims['sub'];
    if ((type != 'USER' && type != 'GUEST') || sub is! String) throw ApiException(ErrorCode.INVALID_JWT);
    return Principal(type as String, sub, claims['sid']?.toString());
  }

  static String _b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

  static List<int> _unb64(String s) {
    var t = s.replaceAll('-', '+').replaceAll('_', '/');
    while (t.length % 4 != 0) {
      t += '=';
    }
    return base64.decode(t);
  }

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var r = 0;
    for (var i = 0; i < a.length; i++) {
      r |= a[i] ^ b[i];
    }
    return r == 0;
  }
}
