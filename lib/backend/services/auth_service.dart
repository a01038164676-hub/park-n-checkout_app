import 'dart:isolate';

import '../app.dart';
import '../db.dart';
import '../domain.dart';
import '../errors.dart';
import '../jwt.dart';
import '../util.dart';
import '../vendor/dbcrypt.dart';

// ---------------------------------------------------------------------------
// 비밀번호 암호화 (BCrypt - 예전 서버가 저장한 $2a$10$... 와 호환)
// ---------------------------------------------------------------------------

final _bcrypt = DBCrypt();

String hashPassword(String raw) => _bcrypt.hashpw(raw, _bcrypt.gensaltWithRounds(10));

/// BCrypt 는 계산이 무거워서(휴대폰에서 0.1~1초) 화면이 멈추지 않도록 다른 Isolate 에서 계산
Future<String> hashPasswordAsync(String raw) => Isolate.run(() => hashPassword(raw));

Future<bool> passwordMatchesAsync(String? raw, String? hashed) => Isolate.run(() => passwordMatches(raw, hashed));

bool passwordMatches(String? raw, String? hashed) {
  if (raw == null || hashed == null || hashed.isEmpty) return false;
  try {
    return _bcrypt.checkpw(raw, hashed);
  } catch (_) {
    return false;
  }
}

// ---------------------------------------------------------------------------
// 문자 인증 (비회원) - 실제 문자 발송 연동 전까지 개발 모드에서는 인증번호를 응답으로 알려 줌
// ---------------------------------------------------------------------------

class _Pending {
  _Pending(this.code, this.expiresAt, [this.failures = 0]);

  final String code;
  final DateTime expiresAt;
  final int failures;
}

class SmsVerificationService {
  SmsVerificationService(this.app);

  final App app;
  final _store = <String, _Pending>{};

  String? send(String phone) {
    final code = sixDigits();
    _store[normalizePhone(phone)] =
        _Pending(code, DateTime.now().add(Duration(minutes: app.cfg.smsCodeValidMinutes)));
    app.info('[SMS 인증] $phone -> 인증번호 $code');
    return app.cfg.smsDevMode ? code : null;
  }

  bool verify(String phone, String? code) {
    if (code == null) return false;
    final key = normalizePhone(phone);
    final p = _store[key];
    if (p == null || p.expiresAt.isBefore(DateTime.now())) {
      _store.remove(key);
      return false;
    }
    final ok = p.code == code.trim();
    if (ok) _store.remove(key);
    return ok;
  }
}

// ---------------------------------------------------------------------------
// 이메일 인증코드 (아이디·비밀번호 찾기)
//  - 메일 서버(SMTP) 연동은 아직 없음 → 개발 모드(pnc.mail.dev-mode: true)에서 화면에 코드를 보여 줌
// ---------------------------------------------------------------------------

enum Purpose { findId, resetPw }

class _Verified {
  _Verified(this.purpose, this.key, this.expiresAt);

  final Purpose purpose;
  final String key;
  final DateTime expiresAt;
}

class EmailVerificationService {
  EmailVerificationService(this.app);

  static const _maxFailures = 5;
  static const _tokenValidMinutes = 10;

  final App app;
  final _codes = <String, _Pending>{};
  final _tokens = <String, _Verified>{};

  /// 반환: (메일 발송 여부, 개발 모드 코드)
  (bool, String?) issue(Purpose purpose, String key, String? email, bool deliver) {
    _cleanup();
    final code = sixDigits();
    final minutes = app.cfg.mailCodeValidMinutes;
    _codes[_slot(purpose, key)] = _Pending(code, DateTime.now().add(Duration(minutes: minutes)));
    const sent = false; // 메일 발송 미연동
    final dev = app.cfg.mailDevMode;
    if (dev) app.info('[이메일 인증 - 개발 모드] ${purpose.name} $key -> 코드 $code');
    return (sent, dev ? code : null);
  }

  String? verify(Purpose purpose, String key, String? code) {
    final slot = _slot(purpose, key);
    final p = _codes[slot];
    if (p == null || code == null) return null;
    if (p.expiresAt.isBefore(DateTime.now())) {
      _codes.remove(slot);
      return null;
    }
    if (p.code != code.trim()) {
      if (p.failures + 1 >= _maxFailures) {
        _codes.remove(slot); // 5번 틀리면 코드 폐기
      } else {
        _codes[slot] = _Pending(p.code, p.expiresAt, p.failures + 1);
      }
      return null;
    }
    _codes.remove(slot);
    final token = uuid();
    _tokens[token] = _Verified(purpose, _normalize(purpose, key), DateTime.now().add(const Duration(minutes: _tokenValidMinutes)));
    return token;
  }

  String resolve(Purpose purpose, String? token) {
    final v = token == null ? null : _tokens[token];
    if (v == null || v.purpose != purpose || v.expiresAt.isBefore(DateTime.now())) {
      throw ApiException(ErrorCode.VERIFY_REQUIRED);
    }
    return v.key;
  }

  void consume(String? token) {
    if (token != null) _tokens.remove(token);
  }

  String _slot(Purpose purpose, String key) => '${purpose.name}:${_normalize(purpose, key)}';

  static String _normalize(Purpose purpose, String? key) {
    final k = (key ?? '').trim();
    return purpose == Purpose.findId ? k.toLowerCase() : k;
  }

  void _cleanup() {
    final now = DateTime.now();
    _codes.removeWhere((_, v) => v.expiresAt.isBefore(now));
    _tokens.removeWhere((_, v) => v.expiresAt.isBefore(now));
  }
}

// ---------------------------------------------------------------------------
// 로그인 / 회원가입 / 토큰 / 아이디·비밀번호 찾기 (예전 AuthService)
// ---------------------------------------------------------------------------

class AuthService {
  AuthService(this.app)
      : sms = SmsVerificationService(app),
        emailVerification = EmailVerificationService(app);

  final App app;
  final SmsVerificationService sms;
  final EmailVerificationService emailVerification;

  Db get db => app.db;
  JwtUtil get jwt => app.jwt;

  Future<Map<String, Object?>> login(String userId, String password) async {
    final user = await db.one('SELECT user_id, password, name FROM users WHERE user_id = @id', {'id': userId.trim()});
    if (user == null) throw ApiException(ErrorCode.FAILURE_LOGIN);
    if (!await passwordMatchesAsync(password, user.s('password'))) throw ApiException(ErrorCode.FAILURE_LOGIN);
    final sid = await _newSession(db, userId: user.s('user_id'));
    return _issueTokens(Principal('USER', user.s('user_id')!, sid), user.s('name') ?? '');
  }

  Future<Map<String, Object?>> signupUser({
    required String? userId,
    required String? password,
    required String? passwordConfirm,
    required String? name,
    required DateTime? birthDate,
    required String? phone,
    required String? email,
    required String? address,
    required String? carNumber,
    required String? carType,
  }) async {
    if (isBlank(userId) || isBlank(password) || isBlank(name) || isBlank(email)) {
      throw ApiException(ErrorCode.INVALID_REQUEST, '회원가입에는 userId, password, name, phone, email 이 필요합니다.');
    }
    if (!passwordValid(password)) throw ApiException(ErrorCode.INVALID_PASSWORD);
    if (passwordConfirm != null && passwordConfirm != password) {
      throw ApiException(ErrorCode.PASSWORD_MISMATCH, '비밀번호 확인이 일치하지 않습니다.');
    }
    final id = userId!.trim();
    final ph = normalizePhone(phone);
    final mail = email!.trim().toLowerCase();
    // 기획안: 아이디·전화번호·이메일 중 하나라도 이미 있으면 "중복되는 내용이 있습니다"
    final dup = <String>[];
    if (await db.count('SELECT count(*) FROM users WHERE user_id = @v', {'v': id}) > 0) dup.add('아이디');
    if (await db.count('SELECT count(*) FROM users WHERE phone = @v', {'v': ph}) > 0) dup.add('전화번호');
    if (await db.count('SELECT count(*) FROM users WHERE email = @v', {'v': mail}) > 0) dup.add('이메일');
    if (dup.isNotEmpty) {
      throw ApiException(ErrorCode.DUPLICATED_DATA, '중복되는 내용이 있습니다. 다시 작성해주세요 (이미 등록된 ${dup.join(', ')})');
    }
    final now = sqlTs(DateTime.now());
    final userName = name!.trim();
    final pwHash = await hashPasswordAsync(password!);
    final sid = await db.tx((tx) async {
      await tx.exec(
        'INSERT INTO users (user_id, password, name, birth_date, phone, email, address, car_type, car_number, created_at, updated_at) '
        'VALUES (@id, @pw, @name, @birth, @phone, @email, @address, @carType, @carNumber, @now, @now)',
        {
          'id': id,
          'pw': pwHash,
          'name': userName,
          'birth': birthDate == null ? null : sqlDate(birthDate),
          'phone': ph,
          'email': mail,
          'address': address,
          'carType': CarType.from(carType).code,
          'carNumber': trimOrNull(carNumber),
          'now': now,
        },
      );
      return _newSession(tx, userId: id);
    });
    return _issueTokens(Principal('USER', id, sid), userName);
  }

  Future<Map<String, Object?>> signupGuest({
    required String? phone,
    required String? verificationCode,
    required String? carNumber,
    required String? carType,
  }) async {
    final ph = normalizePhone(phone);
    if (!sms.verify(ph, verificationCode)) throw ApiException(ErrorCode.INVALID_SMS_CODE);
    final now = sqlTs(DateTime.now());
    final guestId = await db.tx((tx) async {
      // 같은 번호로 인증한 비회원이 있으면 재사용(차량정보만 갱신)
      final g = await tx.one('SELECT guest_id, car_number, car_type FROM guest WHERE phone = @p ORDER BY guest_id DESC LIMIT 1', {'p': ph});
      var curNumber = g?.s('car_number');
      var curType = g == null ? CarType.general.code : g.s('car_type');
      if (!isBlank(carNumber) || !isBlank(carType)) {
        curNumber = isBlank(carNumber) ? curNumber : carNumber!.trim();
        curType = isBlank(carType) ? curType : CarType.from(carType).code;
      }
      if (g == null) {
        return tx.insert(
          'INSERT INTO guest (phone, car_number, car_type, is_verified, created_at, updated_at) '
          'VALUES (@p, @num, @type, 1, @now, @now)',
          {'p': ph, 'num': curNumber, 'type': curType, 'now': now},
        );
      }
      await tx.exec(
        'UPDATE guest SET car_number = @num, car_type = @type, is_verified = 1, updated_at = @now WHERE guest_id = @id',
        {'num': curNumber, 'type': curType, 'now': now, 'id': g.i('guest_id')},
      );
      return g.i('guest_id');
    });
    // 비회원 결제수단은 한 번의 로그인 동안만 유지 (지난번 로그아웃 없이 닫은 경우의 카드도 정리)
    await app.payments.removeGuestMethods(guestId);
    final sid = await _newSession(db, guestId: guestId);
    return _issueTokens(Principal('GUEST', '$guestId', sid), '비회원');
  }

  Map<String, Object?> sendGuestSms(String phone) {
    final dev = sms.send(phone);
    return {'phone': normalizePhone(phone), 'validMinutes': app.cfg.smsCodeValidMinutes, 'devCode': dev};
  }

  // ------------------------------------------------------------------ 아이디 찾기

  Future<Map<String, Object?>> sendFindIdCode(String name, String email) async {
    final mail = email.trim().toLowerCase();
    final u = await db.one('SELECT name FROM users WHERE email = @e LIMIT 1', {'e': mail});
    final matched = u != null && u.s('name') == name.trim();
    final r = emailVerification.issue(Purpose.findId, mail, mail, matched);
    return {'target': maskEmail(mail), 'validMinutes': app.cfg.mailCodeValidMinutes, 'mailSent': r.$1, 'devCode': r.$2};
  }

  Map<String, Object?> verifyFindIdCode(String email, String code) {
    final token = emailVerification.verify(Purpose.findId, email.trim().toLowerCase(), code);
    return token == null
        ? {'verified': false, 'message': '일치하지 않습니다. 이메일을 확인하세요', 'verifyToken': null}
        : {'verified': true, 'message': '확인되었습니다.', 'verifyToken': token};
  }

  Future<Map<String, Object?>> findId(String name, String email, String verifyToken) async {
    final mail = email.trim().toLowerCase();
    final verified = emailVerification.resolve(Purpose.findId, verifyToken);
    if (verified != mail) throw ApiException(ErrorCode.NOT_MATCHED_ACCOUNT);
    final u = await db.one('SELECT user_id, name, created_at FROM users WHERE email = @e LIMIT 1', {'e': mail});
    if (u == null || u.s('name') != name.trim()) throw ApiException(ErrorCode.NOT_MATCHED_ACCOUNT);
    emailVerification.consume(verifyToken);
    return {'userId': u.s('user_id'), 'name': u.s('name'), 'joinedAt': fmtDateN(u.date('created_at'))};
  }

  // ------------------------------------------------------------------ 비밀번호 찾기

  Future<Map<String, Object?>> sendFindPwCode(String name, String userId) async {
    final u = await db.one('SELECT user_id, name, email FROM users WHERE user_id = @id', {'id': userId.trim()});
    if (u == null || u.s('name') != name.trim()) throw ApiException(ErrorCode.NOT_MATCHED_ACCOUNT);
    final r = emailVerification.issue(Purpose.resetPw, u.s('user_id')!, u.s('email'), true);
    return {'target': maskEmail(u.s('email')), 'validMinutes': app.cfg.mailCodeValidMinutes, 'mailSent': r.$1, 'devCode': r.$2};
  }

  Map<String, Object?> verifyFindPwCode(String userId, String code) {
    final token = emailVerification.verify(Purpose.resetPw, userId.trim(), code);
    return token == null
        ? {'verified': false, 'message': '일치하지 않습니다. 이메일을 확인하세요', 'verifyToken': null}
        : {'verified': true, 'message': '확인되었습니다.', 'verifyToken': token};
  }

  Future<Map<String, Object?>> checkNewPassword(String verifyToken, String newPassword) async {
    final userId = emailVerification.resolve(Purpose.resetPw, verifyToken);
    final u = await db.one('SELECT password FROM users WHERE user_id = @id', {'id': userId});
    if (u == null) throw ApiException(ErrorCode.NOT_FOUND_USER);
    return await checkPassword(u.s('password'), newPassword);
  }

  Future<void> resetPassword(String verifyToken, String newPassword, String confirm) async {
    final userId = emailVerification.resolve(Purpose.resetPw, verifyToken);
    if (newPassword != confirm) throw ApiException(ErrorCode.PASSWORD_MISMATCH);
    final u = await db.one('SELECT password FROM users WHERE user_id = @id', {'id': userId});
    if (u == null) throw ApiException(ErrorCode.NOT_FOUND_USER);
    final check = await checkPassword(u.s('password'), newPassword);
    if (check['usable'] != true) throw ApiException(ErrorCode.INVALID_PASSWORD, check['message'] as String?);
    final now = sqlTs(DateTime.now());
    final pwHash = await hashPasswordAsync(newPassword);
    await db.tx((tx) async {
      await tx.exec('UPDATE users SET password = @pw, updated_at = @now WHERE user_id = @id',
          {'pw': pwHash, 'now': now, 'id': userId});
      await deactivateAllOfUser(tx, userId, null); // 다른 기기 로그인 모두 해제
    });
    emailVerification.consume(verifyToken);
  }

  /// 새 비밀번호 사용 가능 여부 {usable, message}
  Future<Map<String, Object?>> checkPassword(String? currentHash, String? newPassword) async {
    if (!passwordValid(newPassword)) {
      return {'usable': false, 'message': '사용불가 - 영문과 숫자를 포함해 8~20자로 입력해 주세요.'};
    }
    if (await passwordMatchesAsync(newPassword, currentHash)) {
      return {'usable': false, 'message': '사용불가 - 지금 쓰고 있는 비밀번호와 같습니다.'};
    }
    return {'usable': true, 'message': '사용가능'};
  }

  static String maskEmail(String? email) {
    if (email == null) return '';
    final at = email.indexOf('@');
    if (at <= 0) return email;
    final local = email.substring(0, at);
    final shown = local.length <= 2 ? local.substring(0, 1) : local.substring(0, 2);
    return '$shown***${email.substring(at)}';
  }

  // ------------------------------------------------------------------ 토큰

  Future<Map<String, Object?>> refresh(String refreshToken) async {
    final p = jwt.parse(refreshToken, JwtUtil.tokenRefresh);
    if (p.sessionId == null || !await isSessionUsable(p.sessionId!)) throw ApiException(ErrorCode.SESSION_EXPIRED);
    var name = '비회원';
    if (p.isUser) {
      final u = await db.one('SELECT name FROM users WHERE user_id = @id', {'id': p.id});
      name = u?.s('name') ?? '';
    }
    return {
      'memberType': p.type,
      'id': p.id,
      'name': name,
      'accessToken': jwt.createAccessToken(p),
      'refreshToken': refreshToken,
      'expiresIn': jwt.accessExpiresInSeconds,
    };
  }

  Future<void> logout(Principal p) async {
    if (p.sessionId != null) {
      await db.exec('UPDATE login_session SET is_active = 0, updated_at = @now WHERE session_id = @sid',
          {'now': sqlTs(DateTime.now()), 'sid': p.sessionId});
    }
    if (p.isGuest) await app.payments.removeGuestMethods(p.guestId);
  }

  /// 로그인 세션이 살아 있는지 (로그아웃·비밀번호 변경으로 끊긴 세션은 false)
  Future<bool> isSessionUsable(String sessionId) async {
    final s = await db.one('SELECT is_active, expires_at FROM login_session WHERE session_id = @sid', {'sid': sessionId});
    if (s == null || !s.b('is_active')) return false;
    final exp = s.t('expires_at');
    return exp != null && exp.isAfter(DateTime.now());
  }

  static Future<void> deactivateAllOfUser(Sqlx db, String userId, String? keepSessionId) async {
    await db.exec(
      'UPDATE login_session SET is_active = 0, updated_at = @now '
      'WHERE user_id = @id AND is_active = 1 AND (@keep IS NULL OR session_id <> @keep)',
      {'now': sqlTs(DateTime.now()), 'id': userId, 'keep': keepSessionId},
    );
  }

  Future<String> _newSession(Sqlx db, {String? userId, int? guestId}) async {
    final sid = uuid();
    final now = DateTime.now();
    await db.exec(
      'INSERT INTO login_session (session_id, user_id, guest_id, login_type, expires_at, is_active, created_at, updated_at) '
      'VALUES (@sid, @uid, @gid, @type, @exp, 1, @now, @now)',
      {
        'sid': sid,
        'uid': userId,
        'gid': guestId,
        'type': userId != null ? 'USER' : 'GUEST',
        'exp': sqlTs(now.add(Duration(days: jwt.refreshDays))),
        'now': sqlTs(now),
      },
    );
    return sid;
  }

  Map<String, Object?> _issueTokens(Principal p, String name) => {
        'memberType': p.type,
        'id': p.id,
        'name': name,
        'accessToken': jwt.createAccessToken(p),
        'refreshToken': jwt.createRefreshToken(p),
        'expiresIn': jwt.accessExpiresInSeconds,
      };
}
