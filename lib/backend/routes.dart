import 'dart:math' as math;

import 'app.dart';
import 'errors.dart';
import 'http_core.dart';

/// API 주소 목록 - 예전 서버의 Controller 들과 같은 주소·같은 요청/응답 모양 (지금은 앱 안에서 처리).
/// (먼저 적은 주소가 먼저 맞춰지므로 /parking/map 등은 /parking/{lotId} 보다 위에)
ApiRouter buildRouter(App app) {
  final r = ApiRouter();

  r.get('/health', (c) => {'ok': true});

  // ================================================================ /auth
  r.post('/auth/login', (c) async {
    final v = Validator(await c.body());
    final userId = v.notBlank('userId', '아이디를 입력하세요');
    final password = v.notBlank('password', '비밀번호를 입력하세요');
    v.check();
    return app.auth.login(userId!, password!);
  });

  r.post('/auth/signup', (c) async {
    final v = Validator(await c.body());
    final memberType = v.notBlank('memberType', 'memberType 은 USER 또는 GUEST');
    v.pattern('memberType', memberType, 'USER|GUEST', 'USER 또는 GUEST');
    final userId = v.str('userId');
    v.size('userId', userId, min: 4, max: 20, message: '아이디는 4~20자');
    final password = v.str('password');
    v.size('password', password, min: 8, max: 50, message: '비밀번호는 8자 이상');
    final name = v.str('name');
    v.size('name', name, max: 30);
    final birthDate = v.date('birthDate');
    final phone = v.notBlank('phone', '전화번호를 입력하세요');
    v.pattern('phone', phone, r'[0-9\-]{9,15}', '전화번호 형식 오류');
    final email = v.str('email');
    v.size('email', email, max: 100);
    final address = v.str('address');
    v.size('address', address, max: 200);
    final carNumber = v.str('carNumber');
    v.size('carNumber', carNumber, max: 15);
    final carType = v.str('carType');
    final verificationCode = v.str('verificationCode');
    final passwordConfirm = v.str('passwordConfirm');
    v.check();
    if (memberType == 'GUEST') {
      return app.auth.signupGuest(phone: phone, verificationCode: verificationCode, carNumber: carNumber, carType: carType);
    }
    return app.auth.signupUser(
      userId: userId,
      password: password,
      passwordConfirm: passwordConfirm,
      name: name,
      birthDate: birthDate,
      phone: phone,
      email: email,
      address: address,
      carNumber: carNumber,
      carType: carType,
    );
  });

  r.post('/auth/refresh', (c) async {
    final v = Validator(await c.body());
    final token = v.notBlank('refreshToken');
    v.check();
    return app.auth.refresh(token!);
  });

  r.post('/auth/guest/sms/send', (c) async {
    final v = Validator(await c.body());
    final phone = v.notBlank('phone');
    v.pattern('phone', phone, r'[0-9\-]{9,15}', '전화번호 형식 오류');
    v.check();
    return app.auth.sendGuestSms(phone!);
  });

  r.post('/auth/logout', (c) async {
    await app.auth.logout(c.me);
    return null;
  });

  r.post('/auth/find/id/code', (c) async {
    final v = Validator(await c.body());
    final name = v.notBlank('name', '이름을 입력하세요');
    final email = v.notBlank('email', '이메일을 입력하세요');
    v.email('email', email, '이메일 형식이 올바르지 않습니다');
    v.check();
    return app.auth.sendFindIdCode(name!, email!);
  });

  r.post('/auth/find/id/verify', (c) async {
    final v = Validator(await c.body());
    final email = v.notBlank('email', '이메일을 입력하세요');
    final code = v.notBlank('code', '코드를 입력하세요');
    v.check();
    return app.auth.verifyFindIdCode(email!, code!);
  });

  r.post('/auth/find/id', (c) async {
    final v = Validator(await c.body());
    final name = v.notBlank('name', '이름을 입력하세요');
    final email = v.notBlank('email', '이메일을 입력하세요');
    final token = v.notBlank('verifyToken', '이메일 인증을 먼저 완료해 주세요');
    v.check();
    return app.auth.findId(name!, email!, token!);
  });

  r.post('/auth/find/pw/code', (c) async {
    final v = Validator(await c.body());
    final name = v.notBlank('name', '이름을 입력하세요');
    final userId = v.notBlank('userId', '아이디를 입력하세요');
    v.check();
    return app.auth.sendFindPwCode(name!, userId!);
  });

  r.post('/auth/find/pw/verify', (c) async {
    final v = Validator(await c.body());
    final userId = v.notBlank('userId', '아이디를 입력하세요');
    final code = v.notBlank('code', '코드를 입력하세요');
    v.check();
    return app.auth.verifyFindPwCode(userId!, code!);
  });

  r.post('/auth/password/check', (c) async {
    final v = Validator(await c.body());
    final token = v.notBlank('verifyToken', '이메일 인증을 먼저 완료해 주세요');
    final pw = v.notBlank('newPassword', '새 비밀번호를 입력하세요');
    v.check();
    return app.auth.checkNewPassword(token!, pw!);
  });

  r.post('/auth/password/reset', (c) async {
    final v = Validator(await c.body());
    final token = v.notBlank('verifyToken', '이메일 인증을 먼저 완료해 주세요');
    final pw = v.notBlank('newPassword', '새 비밀번호를 입력하세요');
    final confirm = v.notBlank('newPasswordConfirm', '비밀번호 확인을 입력하세요');
    v.check();
    await app.auth.resetPassword(token!, pw!, confirm!);
    return null;
  });

  // ================================================================ /user
  r.get('/user/me', (c) => app.users.me(c.me));
  r.get('/user/car', (c) => app.users.me(c.me));

  r.post('/user/car', (c) async {
    final v = Validator(await c.body());
    final number = v.notBlank('carNumber', '차량 번호를 입력하세요');
    v.size('carNumber', number, max: 15);
    final type = v.str('carType');
    v.check();
    return app.users.updateCar(c.me, number!, type);
  });

  r.put('/user/profile', (c) async {
    final v = Validator(await c.body());
    final phone = v.notBlank('phone', '전화번호를 입력하세요');
    v.pattern('phone', phone, r'[0-9\-]{9,15}', '전화번호 형식 오류');
    final email = v.notBlank('email', '이메일을 입력하세요');
    v.email('email', email, '이메일 형식이 올바르지 않습니다');
    final birthDate = v.date('birthDate');
    v.check();
    return app.users.updateProfile(c.me, phone!, email!, birthDate);
  });

  r.post('/user/password/check', (c) async {
    final v = Validator(await c.body());
    final pw = v.str('newPassword');
    return app.users.checkPassword(c.me, pw);
  });

  r.put('/user/password', (c) async {
    final v = Validator(await c.body());
    final current = v.notBlank('currentPassword', '현재 비밀번호를 입력하세요');
    final pw = v.notBlank('newPassword', '새 비밀번호를 입력하세요');
    final confirm = v.notBlank('newPasswordConfirm', '비밀번호 확인을 입력하세요');
    v.check();
    await app.users.changePassword(c.me, current!, pw!, confirm!);
    return null;
  });

  // ================================================================ /common
  r.get('/common/code/{commTypCd}', (c) => app.common.findAllCode(c.params['commTypCd']!));
  r.get('/common/config', (c) => app.common.publicConfig());

  // ================================================================ /parking
  r.get('/parking/map', (c) => app.parking.mapLots(
        c.requiredDouble('swLat'),
        c.requiredDouble('swLng'),
        c.requiredDouble('neLat'),
        c.requiredDouble('neLng'),
        c.dateQuery('date'),
      ));

  // lat/lng: 지금 보고 있는 지도 가운데 (선택) - 같은 이름 장소가 여러 곳일 때 가까운 곳
  r.get('/parking/search', (c) => app.parking.keywordSearch(c.requiredQuery('keyword', 'String'), c.dateQuery('date'),
      double.tryParse(c.query('lat') ?? ''), double.tryParse(c.query('lng') ?? '')));

  r.post('/parking/search/ai', (c) async {
    final v = Validator(await c.body());
    final query = v.notBlank('query', '검색 문장을 입력하세요');
    v.size('query', query, max: 200);
    final lat = v.dbl('lat');
    final lng = v.dbl('lng');
    // 3단계 정렬: AI(AI 추천순, 기본) / DISTANCE(거리순) / PRICE_ASC(저렴한순) / PRICE_DESC(높은가격순)
    final sort = v.str('sort');
    v.check();
    return app.aiSearch.search(query!, lat, lng, sort);
  });

  // 공공데이터 상태 (로그인 없이) - /parking/{lotId} 보다 먼저
  r.get('/parking/data-status', (c) => app.dataStatus.status(c.boolQuery('check', false)));

  r.get('/parking/{lotId}', (c) => app.parking.detail(c.pathInt('lotId'), c.dateQuery('date')));
  r.get('/parking/{lotId}/status', (c) => app.parking.status(c.pathInt('lotId')));

  // ================================================================ /favorite (즐겨찾기, 로그인 필요: 회원·비회원 모두)
  r.get('/favorite', (c) => app.favorites.list(c.me));

  r.post('/favorite', (c) async {
    final v = Validator(await c.body());
    final lotId = v.notNullInt('lotId', '주차장 번호(lotId)가 필요합니다');
    v.check();
    return app.favorites.add(c.me, lotId!);
  });

  r.delete('/favorite/{lotId}', (c) async {
    await app.favorites.remove(c.me, c.pathInt('lotId'));
    return null;
  });

  // ================================================================ /reservation
  r.post('/reservation', (c) async {
    final v = Validator(await c.body());
    final lotId = v.notNullInt('lotId', 'lotId 필수');
    final visitDate = v.date('visitDate');
    if (visitDate == null) v.custom('visitDate', '방문 날짜 필수');
    final startHour = v.notNullInt('startHour', '시작 시각 필수');
    v.range('startHour', startHour, min: 0, max: 23);
    final usageHours = v.notNullInt('usageHours', '이용 시간 필수');
    v.range('usageHours', usageHours, min: 1, max: 24);
    final carNumber = v.str('carNumber');
    v.size('carNumber', carNumber, max: 15);
    final carType = v.str('carType');
    final payTiming = v.notBlank('payTiming');
    v.pattern('payTiming', payTiming, 'PREPAY|POSTPAY', 'PREPAY 또는 POSTPAY');
    final payMethod = v.str('payMethod');
    v.pattern('payMethod', payMethod, 'CARD|ONSITE', 'CARD 또는 ONSITE');
    final methodId = v.integer('methodId');
    v.check();
    final result = await app.reservations.create(
      c.me,
      lotId: lotId!,
      visitDate: visitDate!,
      startHour: startHour!,
      usageHours: usageHours!,
      carNumberParam: carNumber,
      carTypeParam: carType,
      payTiming: payTiming!,
      payMethodParam: payMethod,
      methodIdParam: methodId,
    );
    if (!result.$1) return errorJson(ApiException(ErrorCode.FAILURE_PAYMENT, result.$2));
    return result.$3;
  });

  r.get('/reservation/quote', (c) {
    final lotId = c.requiredInt('lotId');
    final visitDate = c.dateQuery('visitDate', required: true)!;
    final usageHours = c.requiredInt('usageHours');
    return app.reservations.quote(c.me, lotId, visitDate, usageHours, c.query('carType'));
  });

  r.get('/reservation/my', (c) => app.reservations.list(c.me, c.query('scope')));

  r.post('/reservation/history/delete', (c) async {
    final v = Validator(await c.body());
    final ids = v.intList('reservationIds');
    if (ids == null || ids.isEmpty) v.custom('reservationIds', '삭제할 예약을 선택하세요');
    v.check();
    return {'deleted': await app.reservations.deleteHistory(c.me, ids!)};
  });

  r.get('/reservation/{reservationId}', (c) => app.reservations.get(c.me, c.pathInt('reservationId')));
  r.put('/reservation/{reservationId}/cancel', (c) => app.reservations.cancel(c.me, c.pathInt('reservationId')));

  // ================================================================ /payment
  r.get('/payment/card/prepare', (c) => app.payments.prepareCard(c.me));

  r.post('/payment/card', (c) async {
    final v = Validator(await c.body());
    final authKey = v.notBlank('authKey');
    final customerKey = v.notBlank('customerKey');
    v.check();
    return app.payments.registerCard(c.me, authKey!, customerKey!);
  });

  r.get('/payment/card', (c) => app.payments.listMethods(c.me));

  r.delete('/payment/card/{methodId}', (c) async {
    await app.payments.deleteMethod(c.me, c.pathInt('methodId'));
    return null;
  });

  r.post('/payment/checkout', (c) async {
    final v = Validator(await c.body());
    final reservationId = v.notNullInt('reservationId');
    final exitTime = v.dateTime('exitTime');
    v.check();
    final result = await app.payments.checkout(c.me, reservationId!, exitTime);
    if (!result.$1) return errorJson(ApiException(ErrorCode.FAILURE_PAYMENT, result.$2['message'] as String?));
    return result.$2;
  });

  // ================================================================ /admin (로그인 필요)
  r.post('/admin/sync/parking', (c) {
    final maxPages = c.intQuery('maxPages', 20);
    return app.sync.syncStandardData(math.max(1, math.min(100, maxPages)));
  });

  r.post('/admin/sync/kotsa', (c) {
    final maxPages = c.intQuery('maxPages', 5);
    return app.sync.syncKotsa(c.query('sidoCd'), math.max(1, math.min(50, maxPages)));
  });

  r.post('/admin/places/rebuild', (c) async => {'placeLotCount': await app.sync.rebuildPlaceLinks()});

  r.post('/admin/sync/parking/start', (c) => app.dataStatus.startSync(c.intQuery('maxPages', 0)));

  return r;
}
