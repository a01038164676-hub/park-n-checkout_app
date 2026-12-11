import '../app.dart';
import '../db.dart';

/// 앱 시작 시 기본 데이터 준비 (예전 서버의 DataSeeder)
///  - 공통 코드, 검색용 장소 35곳 (주차장은 공공데이터에서 받음 - 샘플·더미 없음)
class DataSeeder {
  DataSeeder(this.app);

  final App app;

  Db get db => app.db;

  Future<void> run() async {
    await db.tx((tx) => _seedCodes(tx));
    await db.tx((tx) => _seedPlaces(tx));
    if (await db.count('SELECT count(*) FROM place_lot') == 0 && await db.count('SELECT count(*) FROM parking_lot') > 0) {
      await app.sync.rebuildPlaceLinks();
    }
    final lots = await db.count('SELECT count(*) FROM parking_lot');
    final places = await db.count('SELECT count(*) FROM place');
    app.info('[초기화] 주차장 $lots건, 장소 $places건 준비 완료');
  }

  static const _codes = [
    ['CAR_TYPE', 'COMPACT', '경차', 1],
    ['CAR_TYPE', 'SMALL', '소형', 2],
    ['CAR_TYPE', 'MIDSIZE', '중형', 3],
    ['CAR_TYPE', 'LARGE', '대형', 4],
    ['CAR_TYPE', 'EV', '전기·친환경차', 5],
    ['CAR_TYPE', 'ETC', '기타', 6],
    // 이전 버전 데이터 호환 (화면에서는 선택 불가)
    ['CAR_TYPE', 'GENERAL', '일반', 90],
    ['CAR_TYPE', 'SUV', 'SUV', 91],
    ['CAR_TYPE', 'VAN', '승합', 92],
    ['PAY_TIMING', 'PREPAY', '선불', 1],
    ['PAY_TIMING', 'POSTPAY', '후불', 2],
    ['PAY_METHOD', 'CARD', '등록 카드', 1],
    ['PAY_METHOD', 'ONSITE', '현장 결제', 2],
    ['RESERVATION_STATUS', 'PENDING_PAYMENT', '결제 대기', 1],
    ['RESERVATION_STATUS', 'CONFIRMED', '예약 확정', 2],
    ['RESERVATION_STATUS', 'PAYMENT_FAILED', '결제 실패', 3],
    ['RESERVATION_STATUS', 'CHECKED_OUT', '출차 완료', 4],
    ['RESERVATION_STATUS', 'CANCELLED', '예약 취소', 5],
    ['PAYMENT_STATUS', 'READY', '결제 요청', 1],
    ['PAYMENT_STATUS', 'DONE', '결제 완료', 2],
    ['PAYMENT_STATUS', 'FAILED', '결제 실패', 3],
    ['PAYMENT_STATUS', 'CANCELED', '결제 취소', 4],
    ['PAYMENT_STATUS', 'ONSITE_PENDING', '현장 결제 대기', 5],
    ['PAY_CATEGORY', 'PREPAY', '선결제', 1],
    ['PAY_CATEGORY', 'POSTPAY', '후불 정산', 2],
    ['PAY_CATEGORY', 'OVERTIME', '초과 요금', 3],
    ['PLACE_TYPE', 'AREA', '지역', 1],
    ['PLACE_TYPE', 'BUILDING', '건물', 2],
    ['PLACE_TYPE', 'SPOT', '장소', 3],
  ];

  Future<void> _seedCodes(Tx tx) async {
    for (final c in _codes) {
      await tx.exec(
        'INSERT OR IGNORE INTO common_code (comm_typ_cd, code, code_name, sort_order) VALUES (@t, @c, @n, @o)',
        {'t': c[0], 'c': c[1], 'n': c[2], 'o': c[3]},
      );
    }
  }

  static const _places = [
    ['강남역', '장소', '서울 강남구 강남대로 396', 37.4979, 127.0276],
    ['신논현역', '장소', '서울 강남구 봉은사로 102', 37.5045, 127.0250],
    ['역삼역', '장소', '서울 강남구 테헤란로 156', 37.5007, 127.0363],
    ['삼성역', '장소', '서울 강남구 테헤란로 538', 37.5089, 127.0631],
    ['코엑스', '건물', '서울 강남구 영동대로 513', 37.5115, 127.0595],
    ['고속터미널', '장소', '서울 서초구 신반포로 194', 37.5049, 127.0049],
    ['잠실역', '장소', '서울 송파구 올림픽로 265', 37.5133, 127.1001],
    ['롯데월드', '건물', '서울 송파구 올림픽로 240', 37.5111, 127.0982],
    ['홍대입구역', '장소', '서울 마포구 양화로 160', 37.5572, 126.9245],
    ['합정역', '장소', '서울 마포구 양화로 55', 37.5495, 126.9139],
    ['신촌역', '장소', '서울 서대문구 신촌로 90', 37.5552, 126.9369],
    ['서울역', '장소', '서울 용산구 한강대로 405', 37.5547, 126.9707],
    ['시청역', '장소', '서울 중구 세종대로 101', 37.5657, 126.9769],
    ['광화문', '장소', '서울 종로구 세종대로 172', 37.5710, 126.9768],
    ['명동역', '장소', '서울 중구 퇴계로 126', 37.5609, 126.9863],
    ['종로3가역', '장소', '서울 종로구 돈화문로 30', 37.5704, 126.9921],
    ['동대문역사문화공원역', '장소', '서울 중구 을지로 279', 37.5651, 127.0079],
    ['이태원역', '장소', '서울 용산구 이태원로 177', 37.5345, 126.9946],
    ['용산역', '장소', '서울 용산구 한강대로23길 55', 37.5299, 126.9648],
    ['여의도역', '장소', '서울 영등포구 여의나루로 40', 37.5216, 126.9243],
    ['영등포역', '장소', '서울 영등포구 경인로 846', 37.5157, 126.9076],
    ['건대입구역', '장소', '서울 광진구 아차산로 243', 37.5404, 127.0692],
    ['성수역', '장소', '서울 성동구 아차산로 100', 37.5446, 127.0559],
    ['왕십리역', '장소', '서울 성동구 왕십리광장로 17', 37.5612, 127.0371],
    ['서울대병원', '건물', '서울 종로구 대학로 101', 37.5796, 126.9990],
    ['세브란스병원', '건물', '서울 서대문구 연세로 50-1', 37.5622, 126.9408],
    ['삼성서울병원', '건물', '서울 강남구 일원로 81', 37.4881, 127.0855],
    ['서울아산병원', '건물', '서울 송파구 올림픽로43길 88', 37.5268, 127.1082],
    // 압구정·신사 일대 (좌표는 역 출입구 부근 근사값)
    ['압구정역', '장소', '서울 강남구 압구정로 지하 172', 37.5270, 127.0285],
    ['압구정로데오역', '장소', '서울 강남구 압구정로 지하 402', 37.5273, 127.0404],
    ['신사역', '장소', '서울 강남구 강남대로 지하 502', 37.5164, 127.0201],
    ['판교역', '장소', '경기 성남시 분당구 판교역로 160', 37.3948, 127.1112],
    ['수원역', '장소', '경기 수원시 팔달구 덕영대로 924', 37.2659, 127.0000],
    ['인천공항', '건물', '인천 중구 공항로 272', 37.4602, 126.4407],
    ['부산역', '장소', '부산 동구 중앙대로 206', 35.1151, 129.0414],
    ['해운대', '지역', '부산 해운대구 해운대해변로 264', 35.1587, 129.1604],
    ['대전역', '장소', '대전 동구 중앙로 215', 36.3324, 127.4342],
    ['동대구역', '장소', '대구 동구 동대구로 550', 35.8793, 128.6286],
  ];

  /// 장소 목록 (AI 검색 위치). 이름이 없는 것만 넣어서, 이미 설치된 앱에도 새 장소가 추가됨
  Future<void> _seedPlaces(Tx tx) async {
    var added = 0;
    for (final p in _places) {
      if (await tx.count('SELECT count(*) FROM place WHERE name = @n', {'n': p[0]}) > 0) continue;
      await tx.exec(
        'INSERT INTO place (name, place_type, address, latitude, longitude) VALUES (@n, @t, @a, @lat, @lng)',
        {'n': p[0], 't': p[1], 'a': p[2], 'lat': p[3], 'lng': p[4]},
      );
      added++;
    }
    if (added > 0) app.info('[초기화] 장소 $added건 등록');
  }
}
