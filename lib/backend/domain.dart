import 'dart:math' as math;

import 'db.dart';
import 'util.dart';

// ---------------------------------------------------------------------------
// 차종 (예전 CarType)
// ---------------------------------------------------------------------------

enum CarType {
  compact('COMPACT', '경차'),
  small('SMALL', '소형'),
  midsize('MIDSIZE', '중형'),
  large('LARGE', '대형'),
  ev('EV', '전기·친환경차'),
  etc('ETC', '기타'),
  // ---- 이전 버전 호환용 (새로 선택하는 화면에는 노출하지 않음)
  general('GENERAL', '일반'),
  suv('SUV', 'SUV'),
  van('VAN', '승합');

  const CarType(this.code, this.label);

  /// DB·응답에 쓰는 이름 (COMPACT ...)
  final String code;
  final String label;

  static const selectable = [compact, small, midsize, large, ev, etc];

  bool get isLarge => this == large || this == suv || this == van;

  static CarType from(String? value) {
    if (value == null || value.trim().isEmpty) return general;
    final v = value.trim().toUpperCase();
    for (final t in CarType.values) {
      if (t.code == v) return t;
    }
    switch (value.trim()) {
      case '경차':
        return compact;
      case '소형':
      case '소형차':
        return small;
      case '중형':
      case '중형차':
        return midsize;
      case '대형':
      case '대형차':
        return large;
      case '기타':
        return etc;
      case '전기차':
      case '친환경차':
      case '전기':
      case '전기·친환경차':
      case '하이브리드':
        return ev;
      case '승합':
      case '승합차':
        return van;
      default:
        return general;
    }
  }

  /// DB 에 저장된 값 (null 이면 null)
  static CarType? fromDb(String? value) => value == null ? null : from(value);
}

/// 비밀번호 규칙: 영문+숫자 포함 8~20자 (공백 제외 출력 가능한 ASCII)
final _passwordRule = RegExp(r'^(?=.*[A-Za-z])(?=.*\d)[\x21-\x7E]{8,20}$');

bool passwordValid(String? pw) => pw != null && _passwordRule.hasMatch(pw);

/// 전화번호 숫자만
String normalizePhone(String? phone) => phone == null ? '' : phone.replaceAll(RegExp(r'[^0-9]'), '');

// ---------------------------------------------------------------------------
// 거리 (예전 GeoUtil)
// ---------------------------------------------------------------------------

const _earthRadiusM = 6371000.0;

double _rad(double deg) => deg * math.pi / 180.0;

double distanceMeters(double lat1, double lng1, double lat2, double lng2) {
  final dLat = _rad(lat2 - lat1);
  final dLng = _rad(lng2 - lng1);
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(_rad(lat1)) * math.cos(_rad(lat2)) * math.sin(dLng / 2) * math.sin(dLng / 2);
  return _earthRadiusM * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}

double latDelta(double radiusMeters) => radiusMeters / 111320.0;

double lngDelta(double lat, double radiusMeters) {
  var c = math.cos(_rad(lat));
  if (c < 0.01) c = 0.01;
  return radiusMeters / (111320.0 * c);
}

// ---------------------------------------------------------------------------
// 주차장 행
// ---------------------------------------------------------------------------

class Lot {
  Lot(Row r)
      : lotId = r.i('lot_id'),
        name = r.s('name') ?? '',
        address = r.s('address'),
        lat = r.d('latitude'),
        lng = r.d('longitude'),
        lotCategory = r.s('lot_category'),
        lotType = r.s('lot_type'),
        totalSpaces = r.i('total_spaces'),
        reservableSpaces = r.i('reservable_spaces'),
        baseHourlyFee = r.i('base_hourly_fee'),
        baseDailyFee = r.i('base_daily_fee'),
        free = r.b('is_free'),
        suvAllowed = r.b('suv_allowed'),
        operInfo = r.s('oper_info'),
        phone = r.s('phone'),
        source = r.s('source'),
        externalId = r.s('external_id'),
        kotsaCenterId = r.s('kotsa_center_id'),
        addUnitMinutes = r.iN('add_unit_minutes'),
        addUnitFee = r.iN('add_unit_fee');

  final int lotId;
  final String name;
  final String? address;
  final double lat;
  final double lng;
  final String? lotCategory;
  final String? lotType;
  final int totalSpaces;
  final int reservableSpaces;
  final int baseHourlyFee;
  final int baseDailyFee;
  final bool free;
  final bool suvAllowed;
  final String? operInfo;
  final String? phone;
  final String? source;
  final String? externalId;
  final String? kotsaCenterId;
  final int? addUnitMinutes;
  final int? addUnitFee;

  bool get isPublicLot => lotCategory != null && lotCategory!.contains('공영');
}

const lotColumns = 'lot_id, name, address, latitude, longitude, lot_category, lot_type, total_spaces, reservable_spaces, '
    'base_hourly_fee, base_daily_fee, is_free, suv_allowed, oper_info, phone, source, external_id, kotsa_center_id, '
    'add_unit_minutes, add_unit_fee';

/// 지도 영역 안 주차장 (가운데에 가까운 순, limit 개)
Future<List<Lot>> findLotsInBounds(Sqlx db, double minLat, double minLng, double maxLat, double maxLng, int limit) async {
  final rows = await db.query(
    'SELECT $lotColumns FROM parking_lot '
    'WHERE latitude BETWEEN @minLat AND @maxLat AND longitude BETWEEN @minLng AND @maxLng '
    'ORDER BY abs(latitude - @cLat) + abs(longitude - @cLng), lot_id LIMIT $limit',
    {
      'minLat': minLat,
      'maxLat': maxLat,
      'minLng': minLng,
      'maxLng': maxLng,
      'cLat': (minLat + maxLat) / 2.0,
      'cLng': (minLng + maxLng) / 2.0,
    },
  );
  return rows.map(Lot.new).toList();
}

// ---------------------------------------------------------------------------
// 요금 (예전 FeeCalculator)
// ---------------------------------------------------------------------------

class FeeInfo {
  const FeeInfo(this.applyDate, this.hourlyFee, this.dailyFee, this.specialRate);

  final DateTime applyDate;
  final int hourlyFee;
  final int dailyFee;
  final bool specialRate;

  Map<String, Object?> toJson() => {
        'date': fmtDate(applyDate),
        'hourlyFee': hourlyFee,
        'dailyFee': dailyFee,
        'specialRate': specialRate,
      };
}

Future<FeeInfo> feeFor(Sqlx db, Lot lot, DateTime date) async {
  if (lot.free) return FeeInfo(date, 0, 0, false);
  final f = await db.one(
    'SELECT hourly_fee, daily_fee FROM parking_fee WHERE lot_id = @id AND apply_date = @d',
    {'id': lot.lotId, 'd': sqlDate(date)},
  );
  if (f != null) return FeeInfo(date, f.i('hourly_fee'), f.i('daily_fee'), true);
  return FeeInfo(date, lot.baseHourlyFee, lot.baseDailyFee, false);
}

Future<Map<int, FeeInfo>> feesFor(Sqlx db, List<Lot> lots, DateTime date) async {
  final result = <int, FeeInfo>{};
  if (lots.isEmpty) return result;
  final special = <int, Row>{};
  final rows = await db.query(
    'SELECT lot_id, hourly_fee, daily_fee FROM parking_fee WHERE lot_id IN (${idList(lots.map((l) => l.lotId))}) '
    'AND apply_date = @d',
    {'d': sqlDate(date)},
  );
  for (final f in rows) {
    special[f.i('lot_id')] = f;
  }
  for (final lot in lots) {
    final f = special[lot.lotId];
    if (lot.free) {
      result[lot.lotId] = FeeInfo(date, 0, 0, false);
    } else if (f != null) {
      result[lot.lotId] = FeeInfo(date, f.i('hourly_fee'), f.i('daily_fee'), true);
    } else {
      result[lot.lotId] = FeeInfo(date, lot.baseHourlyFee, lot.baseDailyFee, false);
    }
  }
  return result;
}

/// 시간 요금 x 시간, 하루 최대 요금이 있으면 그 금액까지
int baseAmount(FeeInfo fee, int hours) {
  var amount = fee.hourlyFee * hours;
  if (fee.dailyFee > 0 && amount > fee.dailyFee) amount = fee.dailyFee;
  return amount;
}

// ---------------------------------------------------------------------------
// 초과 요금 (예전 OvertimeFee)
// ---------------------------------------------------------------------------

class OvertimeRule {
  const OvertimeRule(this.unitMinutes, this.unitFee, this.fromPublicData);

  final int unitMinutes;
  final int unitFee;
  final bool fromPublicData;
}

OvertimeRule overtimeRuleFor(int? lotUnitMinutes, int? lotUnitFee, int hourlyFee, int fallbackUnitMinutes, int fallbackUnitFee) {
  if (lotUnitMinutes != null && lotUnitMinutes > 0 && lotUnitFee != null && lotUnitFee > 0) {
    return OvertimeRule(lotUnitMinutes, lotUnitFee, true);
  }
  final unitMin = math.max(1, fallbackUnitMinutes);
  final fee = fallbackUnitFee > 0 ? fallbackUnitFee : javaRound(math.max(0, hourlyFee) * unitMin / 60.0 / 10.0) * 10;
  return OvertimeRule(unitMin, fee, false);
}

/// 초과 요금: 유예 시간 이내면 0원, 넘으면 단위시간으로 올림 x 단위요금
int overtimeFee(int overtimeMinutes, int graceMinutes, OvertimeRule? rule, bool freeLot) {
  if (freeLot || rule == null || rule.unitFee <= 0 || overtimeMinutes <= 0 || overtimeMinutes <= graceMinutes) {
    return 0;
  }
  final unitMin = math.max(1, rule.unitMinutes);
  final units = (overtimeMinutes + unitMin - 1) ~/ unitMin;
  return units * rule.unitFee;
}

// ---------------------------------------------------------------------------
// 할인 (예전 DiscountCalculator + 정책들, 전략 패턴)
//  1) 같은 그룹 안에서는 가장 큰 할인 1개
//  2) 그룹끼리는 곱셈으로 중복 적용 : 1 - (1-a)(1-b)...
//  3) 전체 할인율 상한(pnc.discount.max-rate), 10원 단위 절사
// ---------------------------------------------------------------------------

enum DiscountGroup { vehicle, day, duration }

class DiscountContext {
  const DiscountContext(this.carType, this.publicLot, this.visitDate, this.usageHours, this.baseAmount);

  final CarType carType;
  final bool publicLot;
  final DateTime? visitDate;
  final int usageHours;
  final int baseAmount;
}

abstract class DiscountPolicy {
  String get code;
  String get displayName;
  DiscountGroup get group;
  bool isApplicable(DiscountContext ctx);
  int rate(DiscountContext ctx);
}

class CompactCarDiscountPolicy implements DiscountPolicy {
  @override
  String get code => 'COMPACT_CAR';
  @override
  String get displayName => '경차 할인';
  @override
  DiscountGroup get group => DiscountGroup.vehicle;
  @override
  bool isApplicable(DiscountContext ctx) => ctx.carType == CarType.compact;
  @override
  int rate(DiscountContext ctx) => ctx.publicLot ? 50 : 20;
}

class EcoCarDiscountPolicy implements DiscountPolicy {
  @override
  String get code => 'ECO_CAR';
  @override
  String get displayName => '친환경차 할인';
  @override
  DiscountGroup get group => DiscountGroup.vehicle;
  @override
  bool isApplicable(DiscountContext ctx) => ctx.carType == CarType.ev;
  @override
  int rate(DiscountContext ctx) => ctx.publicLot ? 50 : 10;
}

class WeekendDiscountPolicy implements DiscountPolicy {
  @override
  String get code => 'WEEKEND';
  @override
  String get displayName => '주말 할인';
  @override
  DiscountGroup get group => DiscountGroup.day;
  @override
  bool isApplicable(DiscountContext ctx) {
    final d = ctx.visitDate;
    if (d == null) return false;
    return d.weekday == DateTime.saturday || d.weekday == DateTime.sunday;
  }

  @override
  int rate(DiscountContext ctx) => 10;
}

class LongStayDiscountPolicy implements DiscountPolicy {
  @override
  String get code => 'LONG_STAY';
  @override
  String get displayName => '장시간 예약 할인';
  @override
  DiscountGroup get group => DiscountGroup.duration;
  @override
  bool isApplicable(DiscountContext ctx) => ctx.usageHours >= 4;
  @override
  int rate(DiscountContext ctx) => ctx.usageHours >= 8 ? 10 : 5;
}

class AppliedDiscount {
  const AppliedDiscount(this.code, this.name, this.rate);

  final String code;
  final String name;
  final int rate;

  Map<String, Object?> toJson() => {'code': code, 'name': name, 'rate': rate};
}

class DiscountResult {
  const DiscountResult(this.baseAmount, this.discountAmount, this.finalAmount, this.effectiveRate, this.applied);

  final int baseAmount;
  final int discountAmount;
  final int finalAmount;
  final double effectiveRate;
  final List<AppliedDiscount> applied;

  /// "경차 할인 50%, 주말 할인 10%"
  String summary() => applied.map((a) => '${a.name} ${a.rate}%').join(', ');
}

class DiscountCalculator {
  DiscountCalculator(int maxRate) : maxRate = maxRate.clamp(0, 100).toInt();

  final int maxRate;

  /// 새 할인은 DiscountPolicy 를 만들어 여기에 추가하면 자동 적용
  final List<DiscountPolicy> policies = [
    CompactCarDiscountPolicy(),
    EcoCarDiscountPolicy(),
    LongStayDiscountPolicy(),
    WeekendDiscountPolicy(),
  ];

  DiscountResult calculate(DiscountContext ctx) {
    final best = <DiscountGroup, AppliedDiscount>{};
    for (final p in policies) {
      if (!p.isApplicable(ctx)) continue;
      final rate = p.rate(ctx).clamp(0, 100).toInt();
      if (rate == 0) continue;
      final cur = best[p.group];
      if (cur == null || rate > cur.rate) best[p.group] = AppliedDiscount(p.code, p.displayName, rate);
    }
    final inGroupOrder = [
      for (final g in DiscountGroup.values)
        if (best[g] != null) best[g]!,
    ];
    final applied = stableSorted(inGroupOrder, (a, b) => b.rate.compareTo(a.rate));
    var remain = 1.0;
    for (final a in applied) {
      remain *= (1.0 - a.rate / 100.0);
    }
    var effective = math.min(maxRate.toDouble(), (1.0 - remain) * 100.0);
    effective = javaRound(effective * 100.0) / 100.0;
    final discount = applyRateDiscount(ctx.baseAmount, effective);
    return DiscountResult(ctx.baseAmount, discount, ctx.baseAmount - discount, effective, applied);
  }

  static int applyRateDiscount(int amount, double ratePercent) {
    if (amount <= 0 || ratePercent <= 0) return 0;
    final discount = (amount * ratePercent / 100.0).floor();
    return (discount ~/ 10) * 10;
  }
}

// ---------------------------------------------------------------------------
// 예약 상태
// ---------------------------------------------------------------------------

class ReservationStatus {
  static const pendingPayment = 'PENDING_PAYMENT';
  static const confirmed = 'CONFIRMED';
  static const paymentFailed = 'PAYMENT_FAILED';
  static const checkedOut = 'CHECKED_OUT';
  static const cancelled = 'CANCELLED';
}

class Pay {
  static const card = 'CARD';
  static const onsite = 'ONSITE';
  static const timingPrepay = 'PREPAY';
  static const timingPostpay = 'POSTPAY';
  static const categoryPrepay = 'PREPAY';
  static const categoryPostpay = 'POSTPAY';
  static const categoryOvertime = 'OVERTIME';
}
