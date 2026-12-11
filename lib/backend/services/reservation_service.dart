import '../app.dart';
import '../db.dart';
import '../domain.dart';
import '../errors.dart';
import '../jwt.dart';
import '../util.dart';
import 'payment_service.dart';

/// 예약 한 건 (DB 행 + 주차장 이름/주소)
class Resv {
  Resv(Row r)
      : id = r.i('reservation_id'),
        lotId = r.i('lot_id'),
        lotName = r.s('lot_name'),
        lotAddress = r.s('lot_address'),
        userId = r.s('user_id'),
        guestId = r.iN('guest_id'),
        visitDate = r.date('visit_date')!,
        startHour = r.i('start_hour'),
        usageHours = r.i('usage_hours'),
        carNumber = r.s('car_number'),
        carType = r.s('car_type'),
        payTiming = r.s('pay_timing'),
        payMethod = r.s('pay_method'),
        methodId = r.iN('method_id'),
        baseFee = r.i('base_fee'),
        discountAmount = r.i('discount_amount'),
        discountRate = r.d('discount_rate'),
        discountDetail = r.s('discount_detail'),
        totalFee = r.i('total_fee'),
        status = r.s('status') ?? '',
        overtimeMinutes = r.i('overtime_minutes'),
        overtimeFee = r.i('overtime_fee'),
        checkoutAt = r.t('checkout_at'),
        cancelledAt = r.t('cancelled_at'),
        hiddenAt = r.t('hidden_at'),
        createdAt = r.t('created_at');

  final int id;
  final int lotId;
  final String? lotName;
  final String? lotAddress;
  final String? userId;
  final int? guestId;
  final DateTime visitDate;
  final int startHour;
  final int usageHours;
  final String? carNumber;
  final String? carType;
  final String? payTiming;
  final String? payMethod;
  final int? methodId;
  final int baseFee;
  final int discountAmount;
  final double discountRate;
  final String? discountDetail;
  final int totalFee;
  final String status;
  final int overtimeMinutes;
  final int overtimeFee;
  final DateTime? checkoutAt;
  final DateTime? cancelledAt;
  final DateTime? hiddenAt;
  final DateTime? createdAt;

  DateTime get reservedStart => DateTime(visitDate.year, visitDate.month, visitDate.day, startHour);
  DateTime get reservedEnd => reservedStart.add(Duration(hours: usageHours));
  bool get isHidden => hiddenAt != null;

  bool isOwnedBy(Principal p) {
    if (p.isUser) return p.userId == userId;
    return guestId != null && guestId == p.guestId;
  }

  bool get isFinished =>
      status == ReservationStatus.checkedOut || status == ReservationStatus.cancelled || status == ReservationStatus.paymentFailed;

  bool isPast(DateTime now, int afterHours) => isFinished || now.isAfter(reservedEnd.add(Duration(hours: afterHours)));

  /// 과거예약 정렬 기준 (취소 시각 / 출차 시각 / 이용 종료 시각)
  DateTime get historyTime {
    if (status == ReservationStatus.cancelled && cancelledAt != null) return cancelledAt!;
    if (status == ReservationStatus.checkedOut && checkoutAt != null) return checkoutAt!;
    return reservedEnd;
  }

  bool occupiesHour(int hour) => hour >= startHour && hour < startHour + usageHours;
}

const _resvSelect = 'SELECT r.*, l.name AS lot_name, l.address AS lot_address FROM reservation r '
    'JOIN parking_lot l ON l.lot_id = r.lot_id';

/// 예약 생성·조회·취소 (예전 ReservationService)
class ReservationService {
  ReservationService(this.app) : discounts = DiscountCalculator(app.cfg.discountMaxRate);

  static const _pendingHoldMinutes = 10;

  final App app;
  final DiscountCalculator discounts;

  Db get db => app.db;
  PaymentService get payments => app.payments;

  // ------------------------------------------------------------------ 요금 미리보기

  Future<Map<String, Object?>> quote(Principal p, int lotId, DateTime visitDate, int usageHours, String? carTypeParam) async {
    if (usageHours < 1 || usageHours > 24) {
      throw ApiException(ErrorCode.INVALID_RESERVATION_TIME, '이용 시간은 1~24시간입니다.');
    }
    final lot = await app.parking.getLot(lotId);
    final carType = await _resolveCarType(p, carTypeParam);
    final fee = await feeFor(db, lot, visitDate);
    final d = _calcDiscount(lot, fee, carType, visitDate, usageHours);
    return {
      'lotId': lotId,
      'visitDate': fmtDate(visitDate),
      'usageHours': usageHours,
      'carType': carType.code,
      'hourlyFee': fee.hourlyFee,
      'dailyFee': fee.dailyFee,
      'baseFee': d.baseAmount,
      'discountAmount': d.discountAmount,
      'discountRate': d.effectiveRate,
      'totalFee': d.finalAmount,
      'appliedDiscounts': [for (final a in d.applied) a.toJson()],
    };
  }

  // ------------------------------------------------------------------ 예약 생성

  /// 반환: (성공 여부, 메시지, 예약)
  Future<(bool, String, Map<String, Object?>)> create(
    Principal p, {
    required int lotId,
    required DateTime visitDate,
    required int startHour,
    required int usageHours,
    String? carNumberParam,
    String? carTypeParam,
    required String payTiming,
    String? payMethodParam,
    int? methodIdParam,
  }) async {
    _validateTime(visitDate, startHour, usageHours);
    final lotInfo = await app.parking.getLot(lotId);
    final carType = await _resolveCarType(p, carTypeParam);
    final carNumber = await _resolveCarNumber(p, carNumberParam);
    if (carType.isLarge && !lotInfo.suvAllowed) {
      throw ApiException(ErrorCode.INVALID_REQUEST, '이 주차장은 대형·SUV 차량 진입이 제한됩니다(기계식/타워형).');
    }
    var payMethod = isBlank(payMethodParam) ? Pay.card : payMethodParam!;
    if (payTiming == Pay.timingPrepay) payMethod = Pay.card;

    // 요금 + 복합 할인 자동 산출
    final fee = await feeFor(db, lotInfo, visitDate);
    final discount = _calcDiscount(lotInfo, fee, carType, visitDate, usageHours);
    final total = discount.finalAmount;

    // 결제수단 확인
    final prepayCharge = payTiming == Pay.timingPrepay && total > 0;
    final needsCard = prepayCharge || (payMethod == Pay.card && total > 0);
    final method = (needsCard || methodIdParam != null) ? await payments.findUsableMethod(db, p, methodIdParam) : null;
    if (needsCard && method == null) throw ApiException(ErrorCode.PAYMENT_METHOD_REQUIRED);
    final methodId = method?.i('method_id');

    // 실시간 잔여면 확인 (오늘·곧 시작하는 예약이고 한국교통안전공단 연동 주차장일 때)
    _checkRealtime(lotInfo, visitDate, startHour);

    final initial = prepayCharge ? ReservationStatus.pendingPayment : ReservationStatus.confirmed;

    // [트랜잭션] 재검증 -> 저장. SQLite 트랜잭션은 한 번에 하나씩만 실행되므로
    // 더블클릭 등 동시 요청도 한 줄로 서서 처리됩니다 (같은 시간대 자리·같은 차량 겹침 재확인 = 오버부킹 방지)
    final reservationId = await db.tx((tx) async {
      final locked = await tx.one('SELECT $lotColumns FROM parking_lot WHERE lot_id = @id', {'id': lotId});
      if (locked == null) throw ApiException(ErrorCode.NOT_FOUND_LOT);
      final lot = Lot(locked);
      await _assertNoDuplicate(tx, carNumber, visitDate, startHour, usageHours);
      await _assertCapacity(tx, lot, visitDate, startHour, usageHours);
      final now = sqlTs(DateTime.now());
      return tx.insert(
        'INSERT INTO reservation (lot_id, user_id, guest_id, visit_date, start_hour, usage_hours, car_number, car_type, '
        'pay_timing, pay_method, method_id, base_fee, discount_amount, discount_rate, discount_detail, total_fee, status, '
        'overtime_minutes, overtime_fee, created_by, created_at, updated_by, updated_at) '
        'VALUES (@lot, @uid, @gid, @visit, @start, @hours, @car, @carType, @timing, @method, @mid, @base, @disc, '
        '@rate, @detail, @total, @status, 0, 0, @by, @now, @by, @now)',
        {
          'lot': lotId,
          'uid': p.userId,
          'gid': p.guestId,
          'visit': sqlDate(visitDate),
          'start': startHour,
          'hours': usageHours,
          'car': carNumber,
          'carType': carType.code,
          'timing': payTiming,
          'method': payMethod,
          'mid': methodId,
          'base': discount.baseAmount,
          'disc': discount.discountAmount,
          'rate': discount.effectiveRate,
          'detail': discount.summary(),
          'total': total,
          'status': initial,
          'by': p.auditor,
          'now': now,
        },
      );
    });

    if (!prepayCharge) {
      final msg = payMethod == Pay.onsite
          ? '예약이 확정되었습니다. 출차 시 현장에서 결제해 주세요.'
          : (total == 0 ? '예약이 확정되었습니다.' : '예약이 확정되었습니다. 출차 시 등록 카드로 자동 정산됩니다.');
      return (true, msg, await get(p, reservationId));
    }

    // 선불 결제 (락 해제 후 외부 결제 호출 - 결제 지연이 다른 예약을 막지 않도록)
    final pay = await payments.chargeReservation(reservationId, methodId!, total, Pay.categoryPrepay, p.auditor);
    final paid = pay['status'] == 'DONE';
    await db.exec(
      'UPDATE reservation SET status = @s, updated_by = @by, updated_at = @now WHERE reservation_id = @id',
      {
        's': paid ? ReservationStatus.confirmed : ReservationStatus.paymentFailed,
        'by': p.auditor,
        'now': sqlTs(DateTime.now()),
        'id': reservationId,
      },
    );
    if (paid) return (true, '결제가 완료되어 예약이 확정되었습니다.', await get(p, reservationId));
    return (false, '결제에 실패했습니다: ${pay['errorReason']}', await get(p, reservationId));
  }

  // ------------------------------------------------------------------ 조회

  Future<Map<String, Object?>> get(Principal p, int reservationId) async {
    final r = await _find(db, reservationId);
    if (!r.isOwnedBy(p)) throw ApiException(ErrorCode.FORBIDDEN_ACCESS);
    return _toJson(r, await payments.paymentsOf(reservationId));
  }

  Future<List<Map<String, Object?>>> list(Principal p, String? scope) async {
    final now = DateTime.now();
    final after = app.cfg.historyAfterHours;
    final rows = p.isUser
        ? await db.query('$_resvSelect WHERE r.user_id = @id ORDER BY r.reservation_id DESC', {'id': p.userId})
        : await db.query('$_resvSelect WHERE r.guest_id = @id ORDER BY r.reservation_id DESC', {'id': p.guestId});
    var list = rows.map(Resv.new).where((r) => !r.isHidden).toList();
    final s = scope?.toLowerCase();
    if (s == 'current') {
      list = stableSorted(list.where((r) => !r.isPast(now, after)), (a, b) => a.reservedStart.compareTo(b.reservedStart));
    } else if (s == 'past') {
      // 최근에 끝난 순 (취소 시각 / 출차 시각 / 이용 종료 시각)
      list = stableSorted(list.where((r) => r.isPast(now, after)), (a, b) => b.historyTime.compareTo(a.historyTime));
    }
    return [for (final r in list) _toJson(r, const [])];
  }

  Future<int> deleteHistory(Principal p, List<int?> reservationIds) async {
    final now = DateTime.now();
    final after = app.cfg.historyAfterHours;
    return db.tx((tx) async {
      var count = 0;
      for (final id in reservationIds.toSet()) {
        if (id == null) continue;
        final r = await _find(tx, id);
        if (!r.isOwnedBy(p)) throw ApiException(ErrorCode.FORBIDDEN_ACCESS);
        if (!r.isPast(now, after)) {
          throw ApiException(ErrorCode.INVALID_REQUEST,
              '진행 중인 예약은 삭제할 수 없습니다. 출차·취소가 끝났거나 이용 종료 후 $after시간이 지난 예약만 삭제할 수 있습니다.');
        }
        if (!r.isHidden) {
          await tx.exec('UPDATE reservation SET hidden_at = @now, updated_by = @by, updated_at = @now '
              'WHERE reservation_id = @id', {'now': sqlTs(now), 'by': p.auditor, 'id': id});
          count++;
        }
      }
      return count;
    });
  }

  // ------------------------------------------------------------------ 취소 / 환불

  Future<Map<String, Object?>> cancel(Principal p, int reservationId) async {
    final r = await _find(db, reservationId);
    if (!r.isOwnedBy(p)) throw ApiException(ErrorCode.FORBIDDEN_ACCESS);
    if (r.status == ReservationStatus.checkedOut || r.status == ReservationStatus.cancelled) {
      throw ApiException(ErrorCode.RESERVATION_NOT_ACTIVE);
    }
    if (r.status == ReservationStatus.confirmed && !r.reservedStart.isAfter(DateTime.now())) {
      throw ApiException(ErrorCode.CANCEL_NOT_ALLOWED);
    }
    var refunded = 0;
    if (r.status == ReservationStatus.confirmed || r.status == ReservationStatus.pendingPayment) {
      refunded = await payments.refundAll(reservationId, '고객 예약 취소', p.auditor);
    }
    final now = sqlTs(DateTime.now());
    await db.exec(
      "UPDATE reservation SET status = 'CANCELLED', cancelled_at = @now, updated_by = @by, updated_at = @now "
      'WHERE reservation_id = @id',
      {'now': now, 'by': p.auditor, 'id': reservationId},
    );
    final msg = refunded > 0 ? '$refunded원이 환불(결제 취소)되었습니다.' : '예약이 취소되었습니다.';
    return {'reservationId': reservationId, 'status': ReservationStatus.cancelled, 'refundedAmount': refunded, 'message': msg};
  }

  // ------------------------------------------------------------------ 내부

  Future<Resv> _find(Sqlx conn, int id) async {
    final row = await conn.one('$_resvSelect WHERE r.reservation_id = @id', {'id': id});
    if (row == null) throw ApiException(ErrorCode.NOT_FOUND_RESERVATION);
    return Resv(row);
  }

  void _validateTime(DateTime visitDate, int startHour, int hours) {
    final now = DateTime.now();
    final t = dateOnly(now);
    if (visitDate.isBefore(t)) throw ApiException(ErrorCode.INVALID_RESERVATION_TIME, '지난 날짜는 예약할 수 없습니다.');
    if (visitDate.isAfter(addDays(t, 60))) throw ApiException(ErrorCode.INVALID_RESERVATION_TIME, '60일 이내 날짜만 예약할 수 있습니다.');
    if (startHour + hours > 24) throw ApiException(ErrorCode.INVALID_RESERVATION_TIME, '예약은 당일 24시 이전에 끝나야 합니다.');
    if (visitDate == t && startHour < now.hour) {
      throw ApiException(ErrorCode.INVALID_RESERVATION_TIME, '이미 지난 시간은 예약할 수 없습니다.');
    }
  }

  static String _normalizeCar(String? carNumber) => carNumber == null ? '' : carNumber.replaceAll(' ', '').trim();

  Future<void> _assertNoDuplicate(Tx tx, String carNumber, DateTime date, int startHour, int hours) async {
    final car = _normalizeCar(carNumber);
    if (car.isEmpty) return;
    final staleBefore = DateTime.now().subtract(const Duration(minutes: _pendingHoldMinutes));
    final rows = await tx.query(
      "$_resvSelect WHERE r.visit_date = @d AND r.status IN ('CONFIRMED', 'PENDING_PAYMENT') "
      "AND replace(r.car_number, ' ', '') = @car AND r.start_hour < @end AND r.start_hour + r.usage_hours > @start "
      'ORDER BY r.reservation_id',
      {'d': sqlDate(date), 'car': car, 'end': startHour + hours, 'start': startHour},
    );
    for (final row in rows) {
      final r = Resv(row);
      final holds = r.status == ReservationStatus.confirmed || (r.createdAt != null && r.createdAt!.isAfter(staleBefore));
      if (!holds) continue;
      throw ApiException(
        ErrorCode.DUPLICATED_RESERVATION,
        '$carNumber 차량은 ${fmtDate(r.visitDate)} ${_two(r.startHour)}:00~${_two(r.startHour + r.usageHours)}:00 에 '
        "이미 '${r.lotName}' 예약(번호 ${r.id})이 있습니다. 시간을 바꾸거나 기존 예약을 취소해 주세요.",
      );
    }
  }

  Future<void> _assertCapacity(Tx tx, Lot lot, DateTime date, int startHour, int hours) async {
    final staleBefore = DateTime.now().subtract(const Duration(minutes: _pendingHoldMinutes));
    final rows = await tx.query(
      "$_resvSelect WHERE r.lot_id = @lot AND r.visit_date = @d AND r.status IN ('CONFIRMED', 'PENDING_PAYMENT')",
      {'lot': lot.lotId, 'd': sqlDate(date)},
    );
    final existing = rows
        .map(Resv.new)
        .where((r) => r.status == ReservationStatus.confirmed || (r.createdAt != null && r.createdAt!.isAfter(staleBefore)))
        .toList();
    final capacity = lot.reservableSpaces;
    for (var h = startHour; h < startHour + hours; h++) {
      final occupied = existing.where((r) => r.occupiesHour(h)).length;
      if (occupied >= capacity) {
        throw ApiException(ErrorCode.PARKING_FULL, '${_two(h)}:00~${_two(h + 1)}:00 시간대의 예약 가능 자리($capacity면)가 모두 찼습니다.');
      }
    }
  }

  void _checkRealtime(Lot lot, DateTime visitDate, int startHour) {
    if (lot.kotsaCenterId == null) return;
    final now = DateTime.now();
    if (visitDate != dateOnly(now) || startHour > now.hour + 1) return;
    final rt = app.kotsa.realtime(lot.kotsaCenterId);
    if (rt != null && rt.availableSpaces <= 0) throw ApiException(ErrorCode.PARKING_FULL_REALTIME);
  }

  DiscountResult _calcDiscount(Lot lot, FeeInfo fee, CarType carType, DateTime date, int hours) {
    final base = baseAmount(fee, hours);
    return discounts.calculate(DiscountContext(carType, lot.isPublicLot, date, hours, base));
  }

  Future<CarType> _resolveCarType(Principal p, String? param) async {
    if (!isBlank(param)) return CarType.from(param);
    final row = p.isUser
        ? await db.one('SELECT car_type FROM users WHERE user_id = @id', {'id': p.userId})
        : await db.one('SELECT car_type FROM guest WHERE guest_id = @id', {'id': p.guestId});
    return CarType.fromDb(row?.s('car_type')) ?? CarType.general;
  }

  Future<String> _resolveCarNumber(Principal p, String? param) async {
    if (!isBlank(param)) return param!.trim();
    final row = p.isUser
        ? await db.one('SELECT car_number FROM users WHERE user_id = @id', {'id': p.userId})
        : await db.one('SELECT car_number FROM guest WHERE guest_id = @id', {'id': p.guestId});
    final registered = row?.s('car_number');
    if (isBlank(registered)) {
      throw ApiException(ErrorCode.INVALID_REQUEST, '차량 번호를 입력하거나 회원 정보에 차량을 등록해 주세요.');
    }
    return registered!;
  }

  Map<String, Object?> _toJson(Resv r, List<Map<String, Object?>> payments) {
    final now = DateTime.now();
    final cancellable = (r.status == ReservationStatus.confirmed && r.reservedStart.isAfter(now)) ||
        r.status == ReservationStatus.paymentFailed;
    return {
      'reservationId': r.id,
      'lotId': r.lotId,
      'lotName': r.lotName,
      'lotAddress': r.lotAddress,
      'visitDate': fmtDate(r.visitDate),
      'startHour': r.startHour,
      'usageHours': r.usageHours,
      'startAt': fmtDateTime(r.reservedStart),
      'endAt': fmtDateTime(r.reservedEnd),
      'carNumber': r.carNumber,
      'carType': r.carType,
      'payTiming': r.payTiming,
      'payMethod': r.payMethod,
      'methodId': r.methodId,
      'baseFee': r.baseFee,
      'discountAmount': r.discountAmount,
      'discountRate': r.discountRate,
      'discountDetail': r.discountDetail,
      'totalFee': r.totalFee,
      'status': r.status,
      'overtimeMinutes': r.overtimeMinutes,
      'overtimeFee': r.overtimeFee,
      'checkoutAt': fmtDateTimeN(r.checkoutAt),
      'createdAt': fmtDateTimeN(r.createdAt),
      'cancellable': cancellable,
      'past': r.isPast(now, app.cfg.historyAfterHours),
      'payments': payments,
    };
  }

  static String _two(int n) => n.toString().padLeft(2, '0');
}
