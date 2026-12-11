import '../app.dart';
import '../db.dart';
import '../domain.dart';
import '../errors.dart';
import '../jwt.dart';
import '../util.dart';
import 'auth_service.dart';

/// 내 정보·차량·비밀번호 (예전 UserService)
class UserService {
  UserService(this.app);

  final App app;

  Db get db => app.db;

  Future<Map<String, Object?>> me(Principal p) async {
    if (p.isUser) {
      final u = await db.one(
          'SELECT user_id, name, phone, email, car_number, car_type, birth_date, created_at FROM users WHERE user_id = @id',
          {'id': p.userId});
      if (u == null) throw ApiException(ErrorCode.NOT_FOUND_USER);
      final t = CarType.fromDb(u.s('car_type')) ?? CarType.general;
      return {
        'memberType': 'USER',
        'id': u.s('user_id'),
        'name': u.s('name'),
        'phone': u.s('phone'),
        'email': u.s('email'),
        'carNumber': u.s('car_number'),
        'carType': t.code,
        'carTypeLabel': t.label,
        'birthDate': fmtDateN(u.date('birth_date')),
        'joinedAt': fmtDateN(u.date('created_at')),
      };
    }
    final g = await db.one('SELECT guest_id, phone, car_number, car_type FROM guest WHERE guest_id = @id', {'id': p.guestId});
    if (g == null) throw ApiException(ErrorCode.NOT_FOUND_USER);
    final t = CarType.fromDb(g.s('car_type')) ?? CarType.general;
    return {
      'memberType': 'GUEST',
      'id': '${g.i('guest_id')}',
      'name': '비회원',
      'phone': g.s('phone'),
      'email': null,
      'carNumber': g.s('car_number'),
      'carType': t.code,
      'carTypeLabel': t.label,
      'birthDate': null,
      'joinedAt': null,
    };
  }

  Future<Map<String, Object?>> updateCar(Principal p, String carNumber, String? carType) async {
    final type = CarType.from(carType).code;
    final number = carNumber.trim();
    final now = sqlTs(DateTime.now());
    final n = p.isUser
        ? await db.exec('UPDATE users SET car_number = @n, car_type = @t, updated_at = @now WHERE user_id = @id',
            {'n': number, 't': type, 'now': now, 'id': p.userId})
        : await db.exec('UPDATE guest SET car_number = @n, car_type = @t, updated_at = @now WHERE guest_id = @id',
            {'n': number, 't': type, 'now': now, 'id': p.guestId});
    if (n == 0) throw ApiException(ErrorCode.NOT_FOUND_USER);
    return me(p);
  }

  Future<Map<String, Object?>> updateProfile(Principal p, String phone, String email, DateTime? birthDate) async {
    if (!p.isUser) throw ApiException(ErrorCode.FORBIDDEN_ACCESS, '비회원은 내 정보를 수정할 수 없습니다.');
    final u = await db.one('SELECT user_id FROM users WHERE user_id = @id', {'id': p.userId});
    if (u == null) throw ApiException(ErrorCode.NOT_FOUND_USER);
    final ph = normalizePhone(phone);
    final mail = email.trim().toLowerCase();
    final dup = <String>[];
    if (await db.count('SELECT count(*) FROM users WHERE phone = @v AND user_id <> @id', {'v': ph, 'id': p.userId}) > 0) {
      dup.add('전화번호');
    }
    if (await db.count('SELECT count(*) FROM users WHERE email = @v AND user_id <> @id', {'v': mail, 'id': p.userId}) > 0) {
      dup.add('이메일');
    }
    if (dup.isNotEmpty) {
      throw ApiException(ErrorCode.DUPLICATED_DATA, '이미 다른 회원이 사용 중인 ${dup.join(', ')}입니다.');
    }
    await db.exec(
      'UPDATE users SET phone = @ph, email = @mail, birth_date = COALESCE(@birth, birth_date), updated_at = @now '
      'WHERE user_id = @id',
      {
        'ph': ph,
        'mail': mail,
        'birth': birthDate == null ? null : sqlDate(birthDate),
        'now': sqlTs(DateTime.now()),
        'id': p.userId,
      },
    );
    return me(p);
  }

  Future<Map<String, Object?>> checkPassword(Principal p, String? newPassword) async {
    if (!p.isUser) throw ApiException(ErrorCode.FORBIDDEN_ACCESS);
    final u = await db.one('SELECT password FROM users WHERE user_id = @id', {'id': p.userId});
    if (u == null) throw ApiException(ErrorCode.NOT_FOUND_USER);
    return await app.auth.checkPassword(u.s('password'), newPassword);
  }

  Future<void> changePassword(Principal p, String currentPassword, String newPassword, String confirm) async {
    if (!p.isUser) throw ApiException(ErrorCode.FORBIDDEN_ACCESS, '비회원은 비밀번호가 없습니다.');
    final u = await db.one('SELECT password FROM users WHERE user_id = @id', {'id': p.userId});
    if (u == null) throw ApiException(ErrorCode.NOT_FOUND_USER);
    if (!await passwordMatchesAsync(currentPassword, u.s('password'))) throw ApiException(ErrorCode.FAILURE_CURRENT_PASSWORD);
    if (newPassword != confirm) throw ApiException(ErrorCode.PASSWORD_MISMATCH);
    final check = await app.auth.checkPassword(u.s('password'), newPassword);
    if (check['usable'] != true) throw ApiException(ErrorCode.INVALID_PASSWORD, check['message'] as String?);
    final pwHash = await hashPasswordAsync(newPassword);
    await db.tx((tx) async {
      await tx.exec('UPDATE users SET password = @pw, updated_at = @now WHERE user_id = @id',
          {'pw': pwHash, 'now': sqlTs(DateTime.now()), 'id': p.userId});
      // 지금 기기 말고 다른 로그인은 해제
      await AuthService.deactivateAllOfUser(tx, p.userId!, p.sessionId);
    });
  }
}

/// 공통 코드·앱 설정 (예전 CommonService)
class CommonService {
  CommonService(this.app);

  final App app;

  Future<List<Map<String, Object?>>> findAllCode(String commTypCd) async {
    final rows = await app.db.query(
      "SELECT code, code_name, sort_order FROM common_code WHERE comm_typ_cd = @t AND use_yn = 'Y' ORDER BY sort_order ASC",
      {'t': commTypCd.toUpperCase()},
    );
    return [
      for (final r in rows) {'code': r.s('code'), 'name': r.s('code_name'), 'sortOrder': r.i('sort_order')},
    ];
  }

  Map<String, Object?> publicConfig() {
    final c = app.cfg;
    return {
      'mapProvider': c.mapProvider,
      'graceMinutes': c.graceMinutes,
      'overtimeUnitMinutes': c.overtimeUnitMinutes,
      'overtimeUnitFee': c.overtimeUnitFee,
      'historyAfterHours': c.historyAfterHours,
      'naverMapClientId': c.naverClientId,
      'naverMapKeyParam': c.naverMapKeyParam,
      'googleMapsKey': c.googleMapsKey,
      'carTypes': [
        for (final t in CarType.selectable) {'code': t.code, 'label': t.label},
      ],
      'tossClientKey': c.tossClientKey,
      'baseUrl': c.baseUrl,
      'defaultCenter': {'lat': 37.4979, 'lng': 127.0276},
      'aiEnabled': !isBlank(c.geminiApiKey),
      // AI 분석 안내 박스·결과 설명 줄 (배포 버전 false = 숨김)
      'showAiNote': c.showAiNote,
    };
  }
}
