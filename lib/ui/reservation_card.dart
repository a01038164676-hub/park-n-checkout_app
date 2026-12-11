import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/json.dart';
import 'theme.dart';
import 'widgets.dart';

/// 예약 정보 카드 (나의 예약 / 과거예약조회 공용, 웹 resv-card.js)
class ReservationCard extends StatelessWidget {
  const ReservationCard({
    super.key,
    required this.r,
    this.onCheckout,
    this.onCancel,
    this.selectable = false,
    this.selected = false,
    this.onTap,
  });

  final Map<String, dynamic> r;
  final VoidCallback? onCheckout;
  final VoidCallback? onCancel;
  final bool selectable;
  final bool selected;
  final VoidCallback? onTap;

  static String payText(Map<String, dynamic> r) {
    if (asStr(r['payTiming']) == 'PREPAY') return '선불 결제';
    return asStr(r['payMethod']) == 'ONSITE' ? '후불, 현장결제' : '후불, 등록 카드 자동 정산';
  }

  @override
  Widget build(BuildContext context) {
    final status = asStr(r['status']) ?? '';
    final start = asInt(r['startHour']);
    final hours = asInt(r['usageHours']);
    final car = asText(r['carNumber']);
    final paidLabel = status == 'CHECKED_OUT' || asStr(r['payTiming']) == 'PREPAY' ? '결제 금액' : '예정 금액';
    final (Color sbg, Color sfg) = switch (status) {
      'CONFIRMED' => (C.signTint, C.sign),
      'CHECKED_OUT' => (C.goTint, C.go),
      'CANCELLED' => (C.concrete, C.muted),
      _ => (C.signalTint, C.signal),
    };
    final canCheckout = onCheckout != null && status == 'CONFIRMED';
    final canCancel = onCancel != null && asBool(r['cancellable']);

    Widget money(String k, Widget v) => Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Row(children: [Expanded(child: Text(k, style: const TextStyle(fontSize: 14))), v]),
        );

    final card = Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: C.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: selected ? C.sign : C.line, width: selected ? 2 : 1),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (selectable)
            Padding(
              padding: const EdgeInsets.only(right: 10, top: 2),
              child: Icon(selected ? Icons.check_circle : Icons.radio_button_unchecked,
                  color: selected ? C.sign : C.muted),
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: Text(asStr(r['lotName']) ?? '',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  ),
                  const SizedBox(width: 8),
                  PncTag(statusLabel(status), bg: sbg, fg: sfg),
                ]),
                const SizedBox(height: 6),
                Text('${dateLabel(asStr(r['visitDate']))}, ${pad2(start)}:00 ~ ${pad2(start + hours)}:00 ($hours시간)',
                    style: const TextStyle(fontSize: 14)),
                Padding(
                  padding: const EdgeInsets.only(top: 2, bottom: 10),
                  child: Text('${car != null ? '$car, ' : ''}${payText(r)}',
                      style: const TextStyle(fontSize: 13, color: C.muted)),
                ),
                money(paidLabel,
                    Text(won(r['totalFee']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
                if (asInt(r['overtimeFee']) > 0)
                  money('초과 요금 (${asInt(r['overtimeMinutes'])}분)',
                      Text(won(r['overtimeFee']), style: const TextStyle(fontWeight: FontWeight.w800))),
                if (asText(r['checkoutAt']) != null) money('출차', Text(dateTimeLabel(asStr(r['checkoutAt'])))),
                if (canCheckout || canCancel)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Wrap(spacing: 8, runSpacing: 8, children: [
                      if (canCheckout) PncButton('출차 정산', small: true, onPressed: onCheckout),
                      if (canCancel) PncButton('예약 취소', small: true, kind: BtnKind.danger, onPressed: onCancel),
                    ]),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return card;
    return GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: card);
  }
}
