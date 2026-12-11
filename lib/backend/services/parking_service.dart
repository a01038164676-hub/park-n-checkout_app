import 'dart:math' as math;

import '../app.dart';
import '../db.dart';
import '../domain.dart';
import '../errors.dart';
import '../util.dart';

class Center {
  const Center(this.lat, this.lng, this.label);

  final double lat;
  final double lng;
  final String? label;

  Map<String, Object?> toJson() => {'lat': lat, 'lng': lng, 'label': label};
}

/// 주차장 목록에 쓰는 요약 (예전 LotSummaryResponseDto)
class LotSummary {
  LotSummary(this.lot, this.fee, this.distanceM);

  final Lot lot;
  final FeeInfo fee;
  final int? distanceM;

  int get hourlyFee => fee.hourlyFee;

  Map<String, Object?> toJson() => {
        'lotId': lot.lotId,
        'name': lot.name,
        'address': lot.address,
        'lat': lot.lat,
        'lng': lot.lng,
        'hourlyFee': fee.hourlyFee,
        'dailyFee': fee.dailyFee,
        'free': lot.free,
        'lotCategory': lot.lotCategory,
        'suvAllowed': lot.suvAllowed,
        'reservableSpaces': lot.reservableSpaces,
        'distanceM': distanceM,
        'lotType': lot.lotType,
        'totalSpaces': lot.totalSpaces,
        'operInfo': lot.operInfo,
        'phone': lot.phone,
        'source': lot.source,
      };
}

/// 지도·검색·상세·잔여면 (예전 ParkingService)
class ParkingService {
  ParkingService(this.app);

  static const _mapLimit = 300;
  final App app;

  Db get db => app.db;

  Future<List<Map<String, Object?>>> mapLots(double swLat, double swLng, double neLat, double neLng, DateTime? date) async {
    final minLat = math.min(swLat, neLat), maxLat = math.max(swLat, neLat);
    final minLng = math.min(swLng, neLng), maxLng = math.max(swLng, neLng);
    final d = date ?? today();
    final lots = await findLotsInBounds(db, minLat, minLng, maxLat, maxLng, _mapLimit);
    final fees = await feesFor(db, lots, d);
    return [for (final l in lots) LotSummary(l, fees[l.lotId]!, null).toJson()];
  }

  Future<Lot> getLot(int lotId, [Sqlx? conn]) async {
    final r = await (conn ?? db).one('SELECT $lotColumns FROM parking_lot WHERE lot_id = @id', {'id': lotId});
    if (r == null) throw ApiException(ErrorCode.NOT_FOUND_LOT);
    return Lot(r);
  }

  Future<Map<String, Object?>> detail(int lotId, DateTime? date) async {
    final lot = await getLot(lotId);
    final d = date ?? today();
    final fee = await feeFor(db, lot, d);
    final t = today();
    // 오늘부터 14일 요금 (날짜별 특별 요금이 있으면 그 값)
    final special = <String, Row>{};
    if (!lot.free) {
      final rows = await db.query(
        'SELECT apply_date, hourly_fee, daily_fee FROM parking_fee WHERE lot_id = @id AND apply_date BETWEEN @from AND @to',
        {'id': lot.lotId, 'from': sqlDate(t), 'to': sqlDate(addDays(t, 13))},
      );
      for (final r in rows) {
        final ad = r.date('apply_date');
        if (ad != null) special[fmtDate(ad)] = r;
      }
    }
    final upcoming = <Map<String, Object?>>[];
    for (var i = 0; i < 14; i++) {
      final day = addDays(t, i);
      final f = special[fmtDate(day)];
      final info = lot.free
          ? FeeInfo(day, 0, 0, false)
          : f != null
              ? FeeInfo(day, f.i('hourly_fee'), f.i('daily_fee'), true)
              : FeeInfo(day, lot.baseHourlyFee, lot.baseDailyFee, false);
      upcoming.add(info.toJson());
    }
    final c = app.cfg;
    final rule = overtimeRuleFor(lot.addUnitMinutes, lot.addUnitFee, fee.hourlyFee, c.overtimeUnitMinutes, c.overtimeUnitFee);
    final ruleSource = lot.free ? 'FREE' : (rule.fromPublicData ? 'PUBLIC_DATA' : 'ESTIMATED');
    return {
      'lotId': lot.lotId,
      'name': lot.name,
      'address': lot.address,
      'lat': lot.lat,
      'lng': lot.lng,
      'lotCategory': lot.lotCategory,
      'lotType': lot.lotType,
      'totalSpaces': lot.totalSpaces,
      'reservableSpaces': lot.reservableSpaces,
      'free': lot.free,
      'suvAllowed': lot.suvAllowed,
      'operInfo': lot.operInfo,
      'phone': lot.phone,
      'source': lot.source,
      'realtimeLinked': lot.kotsaCenterId != null,
      'fee': fee.toJson(),
      'upcomingFees': upcoming,
      'overtimeUnitMinutes': lot.free ? 0 : rule.unitMinutes,
      'overtimeUnitFee': lot.free ? 0 : rule.unitFee,
      'overtimeRuleSource': ruleSource,
    };
  }

  /// 실시간 잔여면 (한국교통안전공단 연동 주차장) 또는 앱 예약 현황
  Future<Map<String, Object?>> status(int lotId) async {
    final lot = await getLot(lotId);
    final now = DateTime.now();
    final hour = now.hour;
    final active = await db.query(
      "SELECT status, start_hour, usage_hours, created_at FROM reservation "
      "WHERE lot_id = @id AND visit_date = @d AND status IN ('CONFIRMED', 'PENDING_PAYMENT')",
      {'id': lot.lotId, 'd': sqlDate(now)},
    );
    final pendingCutoff = now.subtract(const Duration(minutes: 10));
    final reservedNow = active.where((r) {
      final created = r.t('created_at');
      final holds = r.s('status') != ReservationStatus.pendingPayment || (created != null && created.isAfter(pendingCutoff));
      return holds && occupiesHour(r, hour);
    }).length;
    final remaining = math.max(0, lot.reservableSpaces - reservedNow);
    final rt = app.kotsa.realtime(lot.kotsaCenterId);
    if (rt != null) {
      final total = rt.totalSpaces > 0 ? rt.totalSpaces : lot.totalSpaces;
      return {
        'lotId': lot.lotId,
        'source': 'KOTSA_REALTIME',
        'totalSpaces': total,
        'realtimeAvailable': rt.availableSpaces,
        'reservableSpaces': lot.reservableSpaces,
        'reservedNow': reservedNow,
        'remainingReservableNow': math.min(remaining, rt.availableSpaces),
        'checkedAt': fmtDateTime(now),
      };
    }
    return {
      'lotId': lot.lotId,
      'source': 'INTERNAL',
      'totalSpaces': lot.totalSpaces,
      'realtimeAvailable': null,
      'reservableSpaces': lot.reservableSpaces,
      'reservedNow': reservedNow,
      'remainingReservableNow': remaining,
      'checkedAt': fmtDateTime(now),
    };
  }

  static bool occupiesHour(Row r, int hour) {
    final start = r.i('start_hour');
    return hour >= start && hour < start + r.i('usage_hours');
  }

  /// 검색: 장소 → 주차장 이름 → 네이버 Geocoding → 주소 순서
  /// 키워드 검색 (AI 검색을 끈 검색창)
  /// 1) 장소(PLACE) 이름 -> 연관주차장(PLACE_LOT) -> 주차장 (거리순)
  /// 2) 주차장 이름 직접 조회 (예: "강남역 공영주차장")
  /// 3) 장소 이름·주소 -> 좌표 (네이버 지역 검색 / Geocoding / 공공데이터 주차장 위도·경도) -> 주변 주차장
  /// [nearLat]/[nearLng]: 지금 보고 있는 지도 가운데 - 같은 이름 장소가 여러 곳이면 가까운 곳을 고름
  Future<Map<String, Object?>> keywordSearch(String? keyword, DateTime? date, [double? nearLat, double? nearLng]) async {
    if (isBlank(keyword)) throw ApiException(ErrorCode.INVALID_REQUEST, '검색어를 입력하세요.');
    final q = keyword!.trim();
    final d = date ?? today();

    final place = await app.locations.findPlace(q);
    if (place != null) {
      final rows = await db.query(
        'SELECT pl.distance_m, ${lotColumns.split(', ').map((c) => 'l.$c').join(', ')} '
        'FROM place_lot pl JOIN parking_lot l ON l.lot_id = pl.lot_id WHERE pl.place_id = @pid ORDER BY pl.distance_m ASC, l.lot_id',
        {'pid': place.i('place_id')},
      );
      final lots = rows.map(Lot.new).toList();
      final fees = await feesFor(db, lots, d);
      var result = <Map<String, Object?>>[
        for (var i = 0; i < lots.length; i++) LotSummary(lots[i], fees[lots[i].lotId]!, rows[i].i('distance_m')).toJson(),
      ];
      final plat = place.d('latitude'), plng = place.d('longitude');
      if (result.isEmpty) result = (await nearby(plat, plng, 1500, d)).map((s) => s.toJson()).toList();
      return _search(q, 'PLACE', Center(plat, plng, place.s('name')), result);
    }

    final byName = await _lotsLike('name', q, 50);
    if (byName.isNotEmpty) {
      final first = byName.first;
      final fees = await feesFor(db, byName, d);
      return _search(q, 'LOT_NAME', Center(first.lat, first.lng, first.name),
          [for (final l in byName) LotSummary(l, fees[l.lotId]!, null).toJson()]);
    }

    final found = await app.locations.resolve(q, nearLat, nearLng);
    if (found != null) {
      final c = found.center;
      return _search(q, found.source, c, (await nearby(c.lat, c.lng, 1500, d)).map((s) => s.toJson()).toList());
    }
    return _search(q, 'NONE', null, []);
  }

  Map<String, Object?> _search(String keyword, String matchedBy, Center? center, List<Map<String, Object?>> lots) => {
        'keyword': keyword,
        'matchedBy': matchedBy,
        'center': center?.toJson(),
        'lots': lots,
      };

  /// 검색어를 좌표로 (LocationResolver: 장소 목록 -> 네이버 지역 검색 -> 주소 -> 공공데이터 주차장 위도·경도)
  Future<Center?> resolveLocation(String? keyword, [double? nearLat, double? nearLng]) async =>
      (await app.locations.resolve(keyword, nearLat, nearLng))?.center;

  /// 주차장 목록 -> 오늘(지정일) 요금이 들어간 요약 (거리 없음). 즐겨찾기 목록에서 사용
  Future<Map<int, LotSummary>> summaries(List<Lot> lots, [DateTime? date]) async {
    final fees = await feesFor(db, lots, date ?? today());
    return {for (final l in lots) l.lotId: LotSummary(l, fees[l.lotId]!, null)};
  }

  /// 반경 안 주차장 (가까운 순)
  Future<List<LotSummary>> nearby(double lat, double lng, int radiusMeters, DateTime? date) async {
    final dLat = latDelta(radiusMeters.toDouble());
    final dLng = lngDelta(lat, radiusMeters.toDouble());
    final d = date ?? today();
    final lots = await findLotsInBounds(db, lat - dLat, lng - dLng, lat + dLat, lng + dLng, 1000);
    final inRadius = <Lot>[];
    final dists = <int>[];
    for (final lot in lots) {
      final dist = javaRound(distanceMeters(lat, lng, lot.lat, lot.lng));
      if (dist <= radiusMeters) {
        inRadius.add(lot);
        dists.add(dist);
      }
    }
    final fees = await feesFor(db, inRadius, d);
    final result = [for (var i = 0; i < inRadius.length; i++) LotSummary(inRadius[i], fees[inRadius[i].lotId]!, dists[i])];
    return stableSorted(result, (a, b) => (a.distanceM ?? 1 << 30).compareTo(b.distanceM ?? 1 << 30));
  }

  Future<List<Lot>> _lotsLike(String column, String q, int limit) async {
    final rows = await db.query(
      "SELECT $lotColumns FROM parking_lot WHERE lower($column) LIKE lower(@q) ESCAPE '!' ORDER BY lot_id LIMIT $limit",
      {'q': likeContains(q)},
    );
    return rows.map(Lot.new).toList();
  }
}
