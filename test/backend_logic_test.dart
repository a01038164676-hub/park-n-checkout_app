import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pnc_app/backend/clients.dart';
import 'package:pnc_app/backend/config.dart';
import 'package:pnc_app/backend/db.dart';
import 'package:pnc_app/backend/domain.dart';
import 'package:pnc_app/backend/jwt.dart';
import 'package:pnc_app/backend/services/ai_search_service.dart';
import 'package:pnc_app/backend/services/auth_service.dart';
import 'package:pnc_app/backend/services/location_resolver.dart';
import 'package:pnc_app/backend/services/parking_service.dart';
import 'package:pnc_app/backend/services/sync_service.dart';
import 'package:pnc_app/backend/util.dart';
import 'package:pnc_app/ui/car_number_field.dart';
import 'package:pnc_app/ui/contact_fields.dart';

/// 앱 안 백엔드(lib/backend) 계산 규칙 테스트 - DB 없이 돌아갑니다.
/// Android Studio: 이 파일 왼쪽 ▶ 또는 터미널에서 flutter test test/backend_logic_test.dart
void main() {
  test(r'기존 회원 비밀번호(BCrypt $2a$) 확인 - demo01 / test1234', () {
    const hash = r'$2a$10$bYrpVYjvhp6akqPj0gtJ6upl/ptG5Jw8k/xTF3CPFNi2fPHCxN59u';
    expect(passwordMatches('test1234', hash), isTrue);
    expect(passwordMatches('test12345', hash), isFalse);
    final mine = hashPassword('abc12345');
    expect(passwordMatches('abc12345', mine), isTrue);
  });

  test('비밀번호 규칙', () {
    expect(passwordValid('test1234'), isTrue);
    expect(passwordValid('abcdefgh'), isFalse);
    expect(passwordValid('12345678'), isFalse);
    expect(passwordValid('ab1'), isFalse);
  });

  test('복합 할인 (경차·공영 50% + 주말 10% + 8시간 10%)', () {
    final calc = DiscountCalculator(70);
    final r = calc.calculate(DiscountContext(CarType.compact, true, DateTime(2026, 11, 28), 8, 10000));
    expect(r.effectiveRate, 59.5);
    expect(r.discountAmount, 5950);
    expect(r.finalAmount, 4050);
    expect(r.summary(), '경차 할인 50%, 주말 할인 10%, 장시간 예약 할인 10%');
  });

  test('할인 없음 / 민영 경차 20% (10원 단위 절사)', () {
    final calc = DiscountCalculator(70);
    final none = calc.calculate(DiscountContext(CarType.midsize, false, DateTime(2026, 11, 24), 2, 6000));
    expect(none.discountAmount, 0);
    expect(none.applied, isEmpty);
    final compact = calc.calculate(DiscountContext(CarType.compact, false, DateTime(2026, 11, 24), 3, 4500));
    expect(compact.effectiveRate, 20.0);
    expect(compact.discountAmount, 900);
  });

  test('요금 (하루 최대 요금까지)', () {
    final fee = FeeInfo(DateTime(2026, 11, 24), 3000, 20000, false);
    expect(baseAmount(fee, 2), 6000);
    expect(baseAmount(fee, 10), 20000);
  });

  test('초과 요금 (유예 10분, 5분 단위)', () {
    final rule = overtimeRuleFor(null, null, 3000, 5, 0);
    expect(rule.unitMinutes, 5);
    expect(rule.unitFee, 250);
    expect(rule.fromPublicData, isFalse);
    expect(overtimeFee(10, 10, rule, false), 0);
    expect(overtimeFee(12, 10, rule, false), 750);
    expect(overtimeFee(60, 10, rule, true), 0);
    final pub = overtimeRuleFor(10, 500, 3000, 5, 0);
    expect(pub.fromPublicData, isTrue);
    expect(overtimeFee(25, 10, pub, false), 1500);
  });

  test('공공데이터 1시간 요금 계산', () {
    expect(ParkingDataSyncService.hourlyFee(30, 1000, 10, 500), 2500);
    expect(ParkingDataSyncService.hourlyFee(0, 0, 10, 500), 3000);
    expect(ParkingDataSyncService.hourlyFee(60, 2000, 10, 500), 2000);
  });

  test('AI 검색 규칙 해석 (1단계 조건)', () {
    final c = AiSearchService.ruleBasedParse('강남역 근처 3천원 이하 경차 주차장');
    expect(c.locationKeyword, '강남역');
    expect(c.carType, 'COMPACT');
    expect(c.maxHourlyFee, 3000);
    expect(c.radiusMeters, 1000);
    final walk = AiSearchService.ruleBasedParse('코엑스 걸어서 3분 무료 주차');
    expect(walk.locationKeyword, '코엑스');
    expect(walk.feeType, 'FREE');
    expect(walk.sortBy, 'DISTANCE');
    final neg = AiSearchService.ruleBasedParse('용산역 공영 말고 무료 제외 노상 주차장');
    expect(neg.category, 'PRIVATE');
    expect(neg.feeType, 'PAID');
    expect(neg.lotType, '노상');
  });

  test('표시 형식', () {
    expect(won(0), '0원');
    expect(won(12345), '12,345원');
    expect(AuthService.maskEmail('demo01@pnc.test'), 'de***@pnc.test');
    expect(CarType.from('경차'), CarType.compact);
    expect(CarType.from('모름'), CarType.general);
    expect(parseDate('2026-02-31'), isNull);
    expect(fmtDateTime(DateTime(2026, 11, 24, 9, 5, 3)), '2026-11-24T09:05:03');
  });

  test('SQL @이름 → ? 바꾸기', () {
    final r = bindNamed('SELECT * FROM t WHERE a = @a AND b = @b OR a2 = @a', {'a': 1, 'b': true});
    expect(r.$1, 'SELECT * FROM t WHERE a = ? AND b = ? OR a2 = ?');
    expect(r.$2, [1, 1, 1]);
    expect(likeContains('50%_할인'), '%50!%!_할인%');
  });

  test('로그인 토큰 만들기·확인', () {
    final jwt = JwtUtil(Config.fromMap({}));
    const p = Principal('USER', 'demo01', 'sid-1');
    final access = jwt.createAccessToken(p);
    final back = jwt.parse(access, JwtUtil.tokenAccess);
    expect(back.id, 'demo01');
    expect(back.sessionId, 'sid-1');
    expect(() => jwt.parse(access, JwtUtil.tokenRefresh), throwsA(anything));
  });

  LotSummary lot(int id, int fee, int spaces, int dist, {bool free = false, int daily = 0, String? oper}) => LotSummary(
      Lot({'lot_id': id, 'name': 'L$id', 'reservable_spaces': spaces, 'base_hourly_fee': fee, 'is_free': free ? 1 : 0,
        'oper_info': oper}),
      FeeInfo(DateTime(2026, 12, 3), fee, daily, false),
      dist);
  final lots = [
    lot(1, 3000, 5, 100),
    lot(2, 1000, 20, 250),
    lot(3, 1000, 5, 80),
    lot(4, 2000, 20, 50, oper: '평일 00:00~24:00'),
    lot(5, 0, 3, 60), // 요금 정보 없음
    lot(6, 0, 3, 300, free: true),
    lot(7, 0, 0, 70, daily: 15000), // 하루 요금만
  ];
  List<int> ids(List<LotSummary> l) => l.map((e) => e.lot.lotId).toList();

  test('3단계 정렬: 높은가격순 / 저렴한순 / 거리순 / 자리 많은 순', () {
    expect(ids(AiSearchService.sorted(lots, 'PRICE_DESC')), [1, 4, 3, 2, 7, 6, 5]); // 같은 1000원은 가까운 3 먼저
    expect(ids(AiSearchService.sorted(lots, 'PRICE_ASC')), [6, 3, 2, 4, 1, 7, 5]);
    expect(ids(AiSearchService.sorted(lots, 'DISTANCE')), [4, 5, 7, 3, 1, 2, 6]);
    expect(ids(AiSearchService.aiOrder(lots, 'SPACES')), [4, 2, 3, 1, 5, 6, 7]);
  });

  test('AI 추천순 1순위 = 문장의 의도 (비싼 → 높은가격순)', () {
    expect(ids(AiSearchService.aiOrder(lots, 'PRICE_DESC')), ids(AiSearchService.sorted(lots, 'PRICE_DESC')));
    expect(ids(AiSearchService.aiOrder(lots, 'PRICE')), ids(AiSearchService.sorted(lots, 'PRICE_ASC')));
    expect(AiSearchService.aiOrder(lots, 'PRICE_DESC').first.lot.lotId, 1); // 가장 비싼 곳이 맨 위
    // 예전 버그: '비싼' 이 의도로 잡히지 않아 BALANCED(요금·거리 반반 = 싼 곳 우대) 가 되면 가장 비싼 곳이 위로 오지 않음
    expect(AiSearchService.aiOrder(lots, 'BALANCED').first.lot.lotId, isNot(1));
    expect(AiSearchService.sortLabel('AI', 'PRICE_DESC'), 'AI 추천순 (높은가격순)');
    expect(AiSearchService.normalizeSort('price'), 'PRICE_ASC');
    expect(AiSearchService.normalizeSort(null), 'AI');
  });

  test('문장의 정렬 의도: 비싼 / 가격이 높은 / 비싼 곳 말고', () {
    expect(AiSearchService.sortIntent('압구정역 주변의 가격이 비싼 순서대로'), 'PRICE_DESC');
    expect(AiSearchService.sortIntent('압구정역 근처 비싼 주차장'), 'PRICE_DESC');
    expect(AiSearchService.sortIntent('여의도역 가격이 높은 곳'), 'PRICE_DESC');
    expect(AiSearchService.sortIntent('강남역 요금 높은 주차장'), 'PRICE_DESC');
    expect(AiSearchService.sortIntent('강남역 비싸도 되니까 가까운 곳'), 'DISTANCE'); // '비싸도' 는 가격 조건이 아님
    expect(AiSearchService.sortIntent('강남역 가까운 곳 중 비싼 순'), 'PRICE_DESC'); // '…순' 으로 말한 정렬이 1순위
    expect(AiSearchService.sortIntent('강남역 저렴하고 가까운 곳'), 'PRICE'); // '…순' 이 없으면 먼저 나온 말
    expect(AiSearchService.sortIntent('강남역 무료 말고 가격이 높은 순서대로'), 'PRICE_DESC');
    expect(AiSearchService.sortIntent('비싼 곳 말고 강남역 주차장'), 'PRICE');
    expect(AiSearchService.sortIntent('강남역 비싸지 않은 곳'), 'PRICE');
    expect(AiSearchService.sortIntent('홍대입구역 저렴한 주차장'), 'PRICE');
    expect(AiSearchService.sortIntent('코엑스 근처 자리 많은 곳'), 'SPACES');
    expect(AiSearchService.sortIntent('잠실역 주차장'), 'BALANCED');
    final c = AiSearchService.ruleBasedParse('압구정역 주변의 가격이 비싼 순서대로');
    expect(c.locationKeyword, '압구정역');
    expect(c.sortBy, 'PRICE_DESC');
    expect(AiSearchService.ruleBasedParse('여의도역 가격이 높은 곳').locationKeyword, '여의도역');
  });

  test('Gemini 결과 + 문장: 요금 방향은 문장을 따르고, 지어낸 조건은 버림', () {
    const q = '압구정역 근처 비싼 주차장';
    for (final llmSort in ['NONE', 'PRICE', 'PRICE_DESC']) {
      final c = AiSearchService.fromLlmArgs({'location_keyword': '압구정역', 'sort_by': llmSort}, q);
      expect(c.sortBy, 'PRICE_DESC', reason: 'Gemini sort_by=$llmSort');
    }
    final invented = AiSearchService.fromLlmArgs(
        {'location_keyword': '압구정역 근처', 'name_keyword': '비싼', 'max_hourly_fee': 5000, 'sort_by': 'PRICE_DESC'}, q);
    expect(invented.locationKeyword, '압구정역');
    expect(invented.nameKeyword, isNull); // '비싼' 이 이름 조건이면 1단계 결과가 0곳
    expect(invented.maxHourlyFee, isNull); // 문장에 금액이 없음
    final notExpensive = AiSearchService.fromLlmArgs({'location_keyword': '강남역', 'sort_by': 'PRICE_DESC'}, '비싼 곳 말고 강남역 주차장');
    expect(notExpensive.sortBy, 'PRICE');
    // 문장에 이름이 있으면 이름 조건은 그대로
    expect(AiSearchService.fromLlmArgs({'location_keyword': '강남역', 'name_keyword': '하이파킹'}, '강남역 하이파킹 주차장').nameKeyword,
        '하이파킹');
    expect(AiSearchService.fromLlmArgs({'max_hourly_fee': 3000}, '강남역 3천원 이하').maxHourlyFee, 3000);
    // Gemini 가 가까운/자리 많은 을 고르면 그대로
    expect(AiSearchService.fromLlmArgs({'sort_by': 'DISTANCE'}, '강남역 가장 가까운 곳').sortBy, 'DISTANCE');
  });

  test('1단계 조건 SQL / 24시간 운영', () {
    final params = <String, Object?>{};
    final where = AiSearchService.stage1Where(
        const SearchCriteria(
            category: 'PUBLIC', feeType: 'PAID', maxHourlyFee: 3000, carType: 'LARGE', lotType: '노상', reservableOnly: true,
            nameKeyword: '하이파킹'),
        params);
    for (final part in ["lot_category LIKE '%공영%'", 'is_free = 0', 'base_hourly_fee <= @maxFee', 'suv_allowed = 1',
      'lot_type LIKE @lotType', 'reservable_spaces > 0', 'lower(name) LIKE @nameKw']) {
      expect(where, contains(part));
    }
    expect(params, {'maxFee': 3000, 'lotType': '%노상%', 'nameKw': '%하이파킹%'});
    expect(AiSearchService.stage1Where(const SearchCriteria(), {}), '1 = 1'); // 조건 없음: 전부
    expect(AiSearchService.isOpen24h('평일 00:00~24:00 / 토 00:00~24:00'), isTrue);
    expect(AiSearchService.isOpen24h('평일 09:00~18:00'), isFalse);
  });

  test('위치 찾기 도움 함수 + 네이버 지역 검색 응답', () {
    expect(LocationResolver.normalize(' 고터 '), '고속터미널');
    expect(LocationResolver.regionTokens('대구 반월당'), ['대구']);
    expect(LocationResolver.mainToken('대구 반월당'), '반월당');
    expect(LocationResolver.addressLike.hasMatch('세종대로 110'), isTrue);
    expect(LocationResolver.addressLike.hasMatch('서울시청'), isFalse);
    expect(NaverLocalSearchClient.coord('1269780493'), closeTo(126.9780493, 1e-9));
    final hits = NaverLocalSearchClient.parse({
      'items': [
        {'title': '<b>서울</b>시청', 'category': '관공서', 'address': '서울 중구 태평로1가 31', 'roadAddress': '서울 중구 세종대로 110',
          'mapx': '1269780493', 'mapy': '375666805'},
        {'title': '부산시청', 'address': '부산 연제구 연산동', 'roadAddress': '', 'mapx': '1290750000', 'mapy': '351798000'},
        {'title': '바깥', 'mapx': '0', 'mapy': '0'},
      ]
    });
    expect(hits.length, 2);
    expect(hits.first.title, '서울시청');
    expect(hits.first.lat, closeTo(37.5666805, 1e-9));
    // 같은 이름이 여러 곳: 지역명이 있으면 그 지역, 없으면 지금 지도와 가까운 곳
    expect(LocationResolver.pick(hits, '부산 시청', null, null)!.title, '부산시청');
    expect(LocationResolver.pick(hits, '시청', 35.18, 129.07)!.title, '부산시청');
    expect(LocationResolver.pick(hits, '시청', 37.56, 126.97)!.title, '서울시청');
  });

  test('차량 번호 세 칸 (12 / 가 / 3456)', () {
    expect(CarNumberField.split('12가3456'), ('12', '가', '3456'));
    expect(CarNumberField.split('123가 4567'), ('123', '가', '4567'));
    expect(CarNumberField.split('서울12가3456'), ('서울12', '가', '3456')); // 예전 지역 번호판
    expect(CarNumberField.split(''), ('', '', ''));
    expect(CarNumberField.check('12가3456'), isNull);
    expect(CarNumberField.check(''), isNull); // 비워 두기 (선택 입력)
    expect(CarNumberField.check('1가3456'), contains('첫 칸'));
    expect(CarNumberField.check('12ㄱ3456'), contains('가운데 칸'));
    expect(CarNumberField.check('12가345'), contains('마지막 칸'));
  });

  test('전화번호 자동 하이픈', () {
    expect(PhoneNumberFormatter.format('01012345678'), '010-1234-5678');
    expect(PhoneNumberFormatter.format('010123'), '010-123'); // 입력 중
    expect(PhoneNumberFormatter.format('01012345'), '010-1234-5');
    expect(PhoneNumberFormatter.format('0111234567'), '011-123-4567');
    expect(PhoneNumberFormatter.format('0212345678'), '02-1234-5678');
    expect(PhoneNumberFormatter.format('021234567'), '02-123-4567');
    expect(PhoneNumberFormatter.format('0311234567'), '031-123-4567');
    expect(PhoneNumberFormatter.format('010-1234-5678'), '010-1234-5678'); // 이미 하이픈이 있어도 그대로
    expect(PhoneNumberFormatter.format('010123456789'), '010-1234-5678'); // 11자리까지만
    expect(PhoneNumberFormatter.check('010-1234-5678'), isNull);
    expect(PhoneNumberFormatter.check('010-12'), isNotNull);
    // 가운데를 고쳐도 커서가 끝으로 튀지 않음: '010-12|34-5678' 에서 숫자 하나 지우면 그 자리에 남음
    final v = PhoneNumberFormatter().formatEditUpdate(
        const TextEditingValue(text: '010-1234-5678'),
        const TextEditingValue(text: '010-134-5678', selection: TextSelection.collapsed(offset: 5)));
    expect(v.text, '010-1345-678');
    expect(v.selection.baseOffset, 5);
  });

  test('이메일 아이디 @ 도메인', () {
    expect(EmailField.split('abc020148@gmail.com'), ('abc020148', 'gmail.com'));
    expect(EmailField.split('abc'), ('abc', ''));
    expect(EmailField.check('abc@naver.com'), isNull);
    expect(EmailField.check('a.b_c-1@my-company.co.kr'), isNull);
    expect(EmailField.check(''), contains('입력'));
    expect(EmailField.check('abc@'), contains('도메인'));
    expect(EmailField.check('한글@naver.com'), contains('아이디'));
    expect(EmailField.check('abc@naver'), contains('도메인'));
    expect(EmailField.domains.first, 'naver.com');
    expect(EmailField.domains.length, 18);
  });
}
