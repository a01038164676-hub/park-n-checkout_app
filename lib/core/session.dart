import 'dart:convert';

import 'json.dart';
import 'store.dart';

/// 로그인한 사람 (회원 USER / 비회원 GUEST)
class Profile {
  const Profile({required this.memberType, required this.id, required this.name});

  final String memberType;
  final String id;
  final String name;

  bool get isUser => memberType == 'USER';
  bool get isGuest => memberType == 'GUEST';
}

/// 로그인 토큰 (웹 common.js 의 auth 와 같은 역할)
class Session {
  Session._();

  static const _kAccess = 'pnc.accessToken';
  static const _kRefresh = 'pnc.refreshToken';
  static const _kProfile = 'pnc.profile';

  static String? get access => Store.getString(_kAccess);
  static String? get refresh => Store.getString(_kRefresh);
  static bool get isLoggedIn => (access ?? '').isNotEmpty;

  static Profile? get profile {
    final raw = Store.getString(_kProfile);
    if (raw == null) return null;
    try {
      final m = asMap(jsonDecode(raw));
      return Profile(
        memberType: asStr(m['memberType']) ?? '',
        id: asStr(m['id']) ?? '',
        name: asStr(m['name']) ?? '',
      );
    } catch (_) {
      return null;
    }
  }

  static bool get isUser => profile?.isUser ?? false;

  /// 로그인·회원가입·토큰 재발급 응답 저장 { accessToken, refreshToken, memberType, id, name }
  static Future<void> save(Map<String, dynamic> t) async {
    await Store.setString(_kAccess, asStr(t['accessToken']));
    final rt = asText(t['refreshToken']);
    if (rt != null) await Store.setString(_kRefresh, rt);
    await Store.setString(
      _kProfile,
      jsonEncode({
        'memberType': asStr(t['memberType']),
        'id': asStr(t['id']),
        'name': asStr(t['name']),
      }),
    );
  }

  static Future<void> clear() async {
    await Store.setString(_kAccess, null);
    await Store.setString(_kRefresh, null);
    await Store.setString(_kProfile, null);
  }
}
