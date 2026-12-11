import 'dart:math' as math;

import '../app.dart';
import '../db.dart';
import '../domain.dart';
import '../errors.dart';
import '../jwt.dart';
import '../util.dart';

Map<String, Object?> paymentJson(Row p) => {
      'payId': p.i('pay_id'),
      'methodId': p.iN('method_id'),
      'payType': p.s('pay_type'),
      'payCategory': p.s('pay_category'),
      'amount': p.i('amount'),
      'status': p.s('status'),
      'errorReason': p.s('error_reason'),
      'orderId': p.s('order_id'),
      'paidAt': fmtDateTimeN(p.t('paid_at')),
    };

Map<String, Object?> methodJson(Row m) => {
      'methodId': m.i('method_id'),
      'cardCompany': m.s('card_company'),
      'cardNumber': m.s('card_number'),
      'createdAt': fmtDateTimeN(m.t('created_at')),
    };

bool _ownedBy(Row r, Principal p) {
  if (p.isUser) return r.s('user_id') == p.userId;
  final g = r.iN('guest_id');
  return g != null && g == p.guestId;
}

/// 카드 등록(토스 빌링) · 자동결제 · 환불 · 출차 정산 (예전 PaymentService)
class PaymentService {
  PaymentService(this.app);

  final App app;
  final _checkoutInProgress = <int>{};

  Db get db => app.db;

  // ------------------------------------------------------------------ 결제 수단

  Future<Map<String, Object?>> prepareCard(Principal p) async {
    final base = app.cfg.baseUrl;
    final clientKey = app.cfg.tossClientKey;
    final now = sqlTs(DateTime.now());
    if (p.isUser) {
      final u = await db.one('SELECT name, email, customer_key FROM users WHERE user_id = @id', {'id': p.userId});
      if (u == null) throw ApiException(ErrorCode.NOT_FOUND_USER);
      var key = u.s('customer_key');
      if (key == null) {
        key = uuid();
        await db.exec('UPDATE users SET customer_key = @k, updated_at = @now WHERE user_id = @id',
            {'k': key, 'now': now, 'id': p.userId});
      }
      return {
        'clientKey': clientKey,
        'customerKey': key,
        'successUrl': '$base/billing-success.html',
        'failUrl': '$base/billing-fail.html',
        'customerName': u.s('name'),
        'customerEmail': u.s('email'),
      };
    }
    final g = await db.one('SELECT customer_key FROM guest WHERE guest_id = @id', {'id': p.guestId});
    if (g == null) throw ApiException(ErrorCode.NOT_FOUND_USER);
    var key = g.s('customer_key');
    if (key == null) {
      key = uuid();
      await db.exec('UPDATE guest SET customer_key = @k, updated_at = @now WHERE guest_id = @id',
          {'k': key, 'now': now, 'id': p.guestId});
    }
    return {
      'clientKey': clientKey,
      'customerKey': key,
      'successUrl': '$base/billing-success.html',
      'failUrl': '$base/billing-fail.html',
      'customerName': '비회원',
      'customerEmail': null,
    };
  }

  Future<Map<String, Object?>> registerCard(Principal p, String authKey, String customerKey) async {
    final row = p.isUser
        ? await db.one('SELECT customer_key FROM users WHERE user_id = @id', {'id': p.userId})
        : await db.one('SELECT customer_key FROM guest WHERE guest_id = @id', {'id': p.guestId});
    final expected = row?.s('customer_key');
    if (expected == null || expected != customerKey) throw ApiException(ErrorCode.CUSTOMER_KEY_MISMATCH);
    // 외부 API 호출은 트랜잭션 밖에서
    final r = await app.toss.issueBillingKey(authKey, customerKey);
    final now = sqlTs(DateTime.now());
    final methodId = await db.insert(
      'INSERT INTO payment_method (user_id, guest_id, customer_key, billing_key, card_company, card_number, is_active, '
      'created_by, created_at, updated_by, updated_at) '
      'VALUES (@uid, @gid, @ck, @bk, @company, @number, 1, @by, @now, @by, @now)',
      {
        'uid': p.userId,
        'gid': p.guestId,
        'ck': customerKey,
        'bk': r.billingKey,
        'company': truncate(r.cardCompany, 30),
        'number': truncate(r.cardNumber, 30),
        'by': p.auditor,
        'now': now,
      },
    );
    final m = await db.one('SELECT * FROM payment_method WHERE method_id = @id', {'id': methodId});
    return methodJson(m!);
  }

  Future<List<Map<String, Object?>>> listMethods(Principal p) async =>
      (await _activeMethods(db, p)).map(methodJson).toList();

  Future<void> deleteMethod(Principal p, int methodId) async {
    final m = await db.one('SELECT * FROM payment_method WHERE method_id = @id', {'id': methodId});
    if (m == null || !_ownedBy(m, p) || !m.b('is_active')) throw ApiException(ErrorCode.NOT_FOUND_PAYMENT_METHOD);
    await db.exec('UPDATE payment_method SET is_active = 0, updated_by = @by, updated_at = @now WHERE method_id = @id',
        {'by': p.auditor, 'now': sqlTs(DateTime.now()), 'id': methodId});
  }

  /// 비회원 카드 정리 (로그아웃·재인증 때). 결제 기록에 쓰인 카드는 숨김, 아니면 삭제
  Future<int> removeGuestMethods(int? guestId) async {
    if (guestId == null) return 0;
    return db.tx((tx) async {
      var count = 0;
      final methods = await tx.query(
          'SELECT method_id FROM payment_method WHERE guest_id = @g AND is_active = 1 ORDER BY method_id DESC', {'g': guestId});
      for (final m in methods) {
        final id = m.i('method_id');
        final inUse = await tx.count('SELECT count(*) FROM reservation WHERE method_id = @id', {'id': id}) > 0 ||
            await tx.count('SELECT count(*) FROM payment WHERE method_id = @id', {'id': id}) > 0;
        if (inUse) {
          await tx.exec('UPDATE payment_method SET is_active = 0, updated_at = @now WHERE method_id = @id',
              {'now': sqlTs(DateTime.now()), 'id': id});
        } else {
          await tx.exec('DELETE FROM payment_method WHERE method_id = @id', {'id': id});
        }
        count++;
      }
      return count;
    });
  }

  /// 쓸 수 있는 결제수단 (methodId 가 없으면 가장 최근 카드, 없으면 null)
  Future<Row?> findUsableMethod(Sqlx conn, Principal p, int? methodId) async {
    if (methodId != null) {
      final m = await conn.one('SELECT * FROM payment_method WHERE method_id = @id', {'id': methodId});
      if (m == null || !_ownedBy(m, p) || !m.b('is_active')) throw ApiException(ErrorCode.NOT_FOUND_PAYMENT_METHOD);
      return m;
    }
    final list = await _activeMethods(conn, p);
    return list.isEmpty ? null : list.first;
  }

  Future<List<Row>> _activeMethods(Sqlx conn, Principal p) => p.isUser
      ? conn.query('SELECT * FROM payment_method WHERE user_id = @id AND is_active = 1 ORDER BY method_id DESC', {'id': p.userId})
      : conn.query('SELECT * FROM payment_method WHERE guest_id = @id AND is_active = 1 ORDER BY method_id DESC', {'id': p.guestId});

  // ------------------------------------------------------------------ 결제 승인

  Future<Map<String, Object?>> chargeReservation(int reservationId, int methodId, int amount, String category, String auditor) async {
    final orderId = 'PNC$reservationId-$category-${uuid().substring(0, 8)}';
    final r = await db.one(
      'SELECT r.reservation_id, l.name AS lot_name FROM reservation r JOIN parking_lot l ON l.lot_id = r.lot_id '
      'WHERE r.reservation_id = @id',
      {'id': reservationId},
    );
    if (r == null) throw ApiException(ErrorCode.NOT_FOUND_RESERVATION);
    final m = await db.one('SELECT billing_key, customer_key FROM payment_method WHERE method_id = @id', {'id': methodId});
    if (m == null) throw ApiException(ErrorCode.NOT_FOUND_PAYMENT_METHOD);
    final now = sqlTs(DateTime.now());
    final payId = await db.insert(
      'INSERT INTO payment (reservation_id, method_id, pay_type, pay_category, amount, status, order_id, created_by, created_at, updated_by, updated_at) '
      "VALUES (@rid, @mid, 'CARD', @cat, @amount, 'READY', @order, @by, @now, @by, @now)",
      {'rid': reservationId, 'mid': methodId, 'cat': category, 'amount': amount, 'order': orderId, 'by': auditor, 'now': now},
    );
    final orderName = truncate('PNC 주차 ${r.s('lot_name')} #$reservationId (${_categoryLabel(category)})', 100)!;
    final result = await app.toss.charge(m.s('billing_key')!, m.s('customer_key')!, amount, orderId, orderName);
    final done = sqlTs(DateTime.now());
    if (result.success) {
      await db.exec(
        "UPDATE payment SET status = 'DONE', payment_key = @key, paid_at = @now, error_reason = NULL, "
        'updated_by = @by, updated_at = @now WHERE pay_id = @id',
        {'key': result.paymentKey, 'now': done, 'by': auditor, 'id': payId},
      );
    } else {
      final reason = '${result.errorMessage}${result.errorCode == null ? '' : ' [${result.errorCode}]'}';
      await db.exec(
        "UPDATE payment SET status = 'FAILED', error_reason = @reason, updated_by = @by, updated_at = @now WHERE pay_id = @id",
        {'reason': truncate(reason, 200), 'now': done, 'by': auditor, 'id': payId},
      );
    }
    final saved = await db.one('SELECT * FROM payment WHERE pay_id = @id', {'id': payId});
    return paymentJson(saved!);
  }

  Future<List<Map<String, Object?>>> paymentsOf(int reservationId) async {
    final rows = await db.query('SELECT * FROM payment WHERE reservation_id = @id ORDER BY pay_id', {'id': reservationId});
    return rows.map(paymentJson).toList();
  }

  /// 완료된 결제를 모두 취소(환불). 반환: 환불 금액 합계
  Future<int> refundAll(int reservationId, String reason, String auditor) async {
    final targets = await db.query(
      "SELECT pay_id, payment_key, amount FROM payment WHERE reservation_id = @id AND status = 'DONE' AND payment_key IS NOT NULL ORDER BY pay_id",
      {'id': reservationId},
    );
    var refunded = 0;
    for (final t in targets) {
      final cr = await app.toss.cancel(t.s('payment_key')!, reason);
      if (!cr.success) throw ApiException(ErrorCode.FAILURE_PAYMENT, '환불 실패: ${cr.errorMessage}');
      final now = sqlTs(DateTime.now());
      await db.exec(
        "UPDATE payment SET status = 'CANCELED', canceled_at = @now, updated_by = @by, updated_at = @now WHERE pay_id = @id",
        {'now': now, 'by': auditor, 'id': t.i('pay_id')},
      );
      refunded += t.i('amount');
    }
    return refunded;
  }

  // ------------------------------------------------------------------ 출차 정산 (Express Pay)

  /// 반환: (성공 여부, 응답 데이터)
  Future<(bool, Map<String, Object?>)> checkout(Principal p, int reservationId, DateTime? exitTimeParam) async {
    if (!_checkoutInProgress.add(reservationId)) {
      throw ApiException(ErrorCode.LOCK_TIMEOUT, '이미 출차 정산이 진행 중입니다.');
    }
    try {
      return await _doCheckout(p, reservationId, exitTimeParam ?? DateTime.now());
    } finally {
      _checkoutInProgress.remove(reservationId);
    }
  }

  Future<(bool, Map<String, Object?>)> _doCheckout(Principal p, int reservationId, DateTime exitTime) async {
    final cfg = app.cfg;
    final plan = await db.tx((tx) async {
      final r = await tx.one('SELECT * FROM reservation WHERE reservation_id = @id', {'id': reservationId});
      if (r == null) throw ApiException(ErrorCode.NOT_FOUND_RESERVATION);
      if (!_ownedBy(r, p)) throw ApiException(ErrorCode.FORBIDDEN_ACCESS);
      final status = r.s('status');
      if (status == ReservationStatus.checkedOut) throw ApiException(ErrorCode.ALREADY_CHECKED_OUT);
      if (status != ReservationStatus.confirmed) throw ApiException(ErrorCode.RESERVATION_NOT_ACTIVE);
      final lot = await app.parking.getLot(r.i('lot_id'), tx);

      // 초과 요금: 유예 시간 이내 0원, 넘으면 주차장별 추가단위시간으로 올림 x 추가단위요금 (공공데이터 기준)
      final visit = r.date('visit_date')!;
      final end = DateTime(visit.year, visit.month, visit.day, r.i('start_hour')).add(Duration(hours: r.i('usage_hours')));
      final overMin = math.max(0, exitTime.difference(end).inMinutes);
      final chargeableMin = overMin > cfg.graceMinutes ? overMin : 0;
      final overtimeHours = (chargeableMin + 59) ~/ 60; // 응답 호환용 (요금 계산에는 쓰지 않음)
      final fee = await feeFor(tx, lot, visit);
      final rule = overtimeRuleFor(lot.addUnitMinutes, lot.addUnitFee, fee.hourlyFee, cfg.overtimeUnitMinutes, cfg.overtimeUnitFee);
      final otFee = overtimeFee(overMin, cfg.graceMinutes, rule, lot.free);

      var charge = 0;
      var onsite = 0;
      final payTiming = r.s('pay_timing');
      final payMethod = r.s('pay_method');
      if (payTiming == Pay.timingPrepay) {
        charge = otFee;
      } else if (payMethod == Pay.card) {
        charge = r.i('total_fee') + otFee;
      } else {
        onsite = r.i('total_fee') + otFee;
      }
      var methodId = r.iN('method_id');
      if (charge > 0 && methodId == null) {
        final m = await findUsableMethod(tx, p, null);
        if (m == null) throw ApiException(ErrorCode.PAYMENT_METHOD_REQUIRED);
        methodId = m.i('method_id');
        await tx.exec('UPDATE reservation SET method_id = @m, updated_by = @by, updated_at = @now WHERE reservation_id = @id',
            {'m': methodId, 'by': p.auditor, 'now': sqlTs(DateTime.now()), 'id': reservationId});
      }
      return _CheckoutPlan(end, overMin, overtimeHours, otFee, charge, onsite, payTiming, payMethod, methodId);
    });

    Map<String, Object?>? payment;
    if (plan.chargeAmount > 0) {
      final category = plan.payTiming == Pay.timingPrepay ? Pay.categoryOvertime : Pay.categoryPostpay;
      payment = await chargeReservation(reservationId, plan.methodId!, plan.chargeAmount, category, p.auditor);
      if (payment['status'] != 'DONE') {
        return (
          false,
          _checkoutJson(reservationId, false, ReservationStatus.confirmed, plan, exitTime, 0, 0, payment,
              '자동 결제에 실패했습니다: ${payment['errorReason']} - 결제수단 확인 후 다시 시도해 주세요.'),
        );
      }
    } else if (plan.onsiteAmount > 0) {
      final now = sqlTs(DateTime.now());
      final onsiteId = await db.insert(
        'INSERT INTO payment (reservation_id, method_id, pay_type, pay_category, amount, status, order_id, created_by, created_at, updated_by, updated_at) '
        "VALUES (@rid, NULL, 'ONSITE', 'POSTPAY', @amount, 'ONSITE_PENDING', @order, @by, @now, @by, @now)",
        {
          'rid': reservationId,
          'amount': plan.onsiteAmount,
          'order': 'PNC$reservationId-ONSITE-${uuid().substring(0, 8)}',
          'by': p.auditor,
          'now': now,
        },
      );
      final row = await db.one('SELECT * FROM payment WHERE pay_id = @id', {'id': onsiteId});
      payment = paymentJson(row!);
    }
    await db.exec(
      "UPDATE reservation SET status = 'CHECKED_OUT', checkout_at = @exit, overtime_minutes = @om, overtime_fee = @of, "
      'updated_by = @by, updated_at = @now WHERE reservation_id = @id',
      {
        'exit': sqlTs(exitTime),
        'om': plan.overtimeMinutes,
        'of': plan.overtimeFee,
        'by': p.auditor,
        'now': sqlTs(DateTime.now()),
        'id': reservationId,
      },
    );
    String message;
    if (plan.chargeAmount > 0) {
      message = plan.overtimeFee > 0
          ? '초과 ${plan.overtimeMinutes}분 요금 ${won(plan.overtimeFee)}이 포함되어 ${won(plan.chargeAmount)}이 자동 결제되었습니다.'
          : '${won(plan.chargeAmount)}이 자동 결제되었습니다.';
    } else if (plan.onsiteAmount > 0) {
      message = '${plan.overtimeFee > 0 ? '초과 ${plan.overtimeMinutes}분 요금 ${won(plan.overtimeFee)} 포함, ' : ''}'
          '현장에서 ${won(plan.onsiteAmount)}을 결제해 주세요.';
    } else {
      message = '추가 요금 없이 출차가 완료되었습니다.';
    }
    return (
      true,
      _checkoutJson(reservationId, true, ReservationStatus.checkedOut, plan, exitTime, plan.chargeAmount, plan.onsiteAmount,
          payment, message),
    );
  }

  Map<String, Object?> _checkoutJson(int reservationId, bool success, String status, _CheckoutPlan plan, DateTime exitTime,
          int charged, int onsite, Map<String, Object?>? payment, String message) =>
      {
        'reservationId': reservationId,
        'success': success,
        'reservationStatus': status,
        'reservedEnd': fmtDateTime(plan.reservedEnd),
        'exitTime': fmtDateTime(exitTime),
        'overtimeMinutes': plan.overtimeMinutes,
        'overtimeHours': plan.overtimeHours,
        'overtimeFee': plan.overtimeFee,
        'chargedAmount': charged,
        'onsiteAmount': onsite,
        'payTiming': plan.payTiming,
        'payMethod': plan.payMethod,
        'payment': payment,
        'message': message,
      };

  static String _categoryLabel(String category) => switch (category) {
        Pay.categoryPrepay => '선결제',
        Pay.categoryOvertime => '초과요금',
        _ => '후불정산',
      };
}

class _CheckoutPlan {
  _CheckoutPlan(this.reservedEnd, this.overtimeMinutes, this.overtimeHours, this.overtimeFee, this.chargeAmount,
      this.onsiteAmount, this.payTiming, this.payMethod, this.methodId);

  final DateTime reservedEnd;
  final int overtimeMinutes;
  final int overtimeHours;
  final int overtimeFee;
  final int chargeAmount;
  final int onsiteAmount;
  final String? payTiming;
  final String? payMethod;
  final int? methodId;
}
