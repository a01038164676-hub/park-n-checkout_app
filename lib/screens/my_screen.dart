import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/json.dart';
import '../core/routes.dart';
import '../ui/reservation_card.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

/// 나의 예약 (웹 my.html): 진행 중·예정 예약 + 출차 정산 / 예약 취소 + 과거예약조회
class MyScreen extends StatefulWidget {
  const MyScreen({super.key, required this.active, required this.onBack});

  /// 이 탭이 보이는 중인지 (탭을 열 때마다 새로 불러옴)
  final bool active;
  final VoidCallback onBack;

  @override
  State<MyScreen> createState() => _MyScreenState();
}

class _MyScreenState extends State<MyScreen> {
  List<Map<String, dynamic>> _list = [];
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    if (widget.active) _load();
  }

  @override
  void didUpdateWidget(MyScreen old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final list = asList(await Api.get('/reservation/my?scope=current'));
      if (!mounted) return;
      setState(() {
        _list = list;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _cancel(int id) async {
    if (!await showConfirm(context, '예약을 취소할까요?\n선불로 결제한 금액은 결제 취소(환불)됩니다.',
        ok: '예약 취소', cancel: '닫기', danger: true)) {
      return;
    }
    try {
      final d = asMap(await Api.put('/reservation/$id/cancel'));
      if (mounted) await showMessage(context, asText(d['message']) ?? '예약이 취소되었습니다.');
    } catch (e) {
      if (mounted) await showMessage(context, errorText(e));
    }
    _load();
  }

  Future<void> _checkout(Map<String, dynamic> r) async {
    await showDialog<void>(context: context, builder: (_) => CheckoutDialog(reservation: r));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: pncAppBar(context, '나의 예약', onBack: widget.onBack),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            if (_loading && _list.isEmpty && _error == null)
              const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: C.muted)),
              ),
            // 기획안: 진행 중인 예약이 없으면 아무것도 표시하지 않음
            for (final r in _list)
              ReservationCard(
                r: r,
                onCheckout: () => _checkout(r),
                onCancel: () => _cancel(asInt(r['reservationId'])),
              ),
            const SizedBox(height: 6),
            Material(
              color: C.surface,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14), side: const BorderSide(color: C.line)),
              child: ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                title: const Text('과거예약조회', style: TextStyle(fontWeight: FontWeight.w800)),
                subtitle: const Text('출차를 마쳤거나 취소했거나 이용 시간이 지난 예약'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  await Navigator.of(context).pushNamed(Routes.myHistory);
                  _load();
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 출차 정산 창: 출차 시각(비우면 지금) → /payment/checkout
class CheckoutDialog extends StatefulWidget {
  const CheckoutDialog({super.key, required this.reservation});

  final Map<String, dynamic> reservation;

  @override
  State<CheckoutDialog> createState() => _CheckoutDialogState();
}

class _CheckoutDialogState extends State<CheckoutDialog> {
  DateTime? _exit;
  String? _rule;
  bool _busy = false;

  // 결과
  bool? _ok;
  String _title = '';
  String _msg = '';

  Map<String, dynamic> get r => widget.reservation;

  @override
  void initState() {
    super.initState();
    _loadRule();
  }

  /// 그 주차장의 초과 요금 기준 표시
  Future<void> _loadRule() async {
    Map<String, dynamic>? c;
    Map<String, dynamic>? lot;
    try {
      c = await PncConfig.load();
    } catch (_) {}
    try {
      lot = asMap(await Api.get('/parking/${asInt(r['lotId'])}'));
    } catch (_) {}
    if (mounted) setState(() => _rule = '${overtimeRuleText(lot, c)} (시연용: 예약 종료보다 늦은 시각을 넣어 보세요)');
  }

  Future<void> _pickExit() async {
    final now = DateTime.now();
    final base = _exit ?? DateTime.tryParse(asStr(r['endAt']) ?? '') ?? now;
    final d = await showDatePicker(
      context: context,
      initialDate: base,
      firstDate: now.subtract(const Duration(days: 60)),
      lastDate: now.add(const Duration(days: 60)),
      helpText: '출차 날짜',
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(base), helpText: '출차 시각');
    if (t == null) return;
    setState(() => _exit = DateTime(d.year, d.month, d.day, t.hour, t.minute));
  }

  Future<void> _submit() async {
    setState(() => _busy = true);
    final body = <String, dynamic>{'reservationId': asInt(r['reservationId'])};
    if (_exit != null) body['exitTime'] = isoDateTime(_exit!);
    try {
      final d = asMap(await Api.post('/payment/checkout', body));
      _ok = true;
      _title = '출차 완료';
      _msg = asStr(d['message']) ?? '';
    } catch (e) {
      _ok = false;
      _title = '정산하지 못했습니다';
      _msg = errorText(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final done = _ok != null;
    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(20, 16, 8, 0),
      title: Row(children: [
        const Expanded(child: Text('출차 정산', style: TextStyle(fontWeight: FontWeight.w800))),
        IconButton(icon: const Icon(Icons.close), tooltip: '닫기', onPressed: () => Navigator.of(context).pop()),
      ]),
      content: SingleChildScrollView(
        child: done
            ? Column(mainAxisSize: MainAxisSize.min, children: [
                ResultBox(ok: _ok!, title: _title, reason: _msg),
                PncButton('확인', expand: true, onPressed: () => Navigator.of(context).pop()),
              ])
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('${asStr(r['lotName'])}, 예약 종료 ${dateTimeLabel(asStr(r['endAt']))}',
                      style: const TextStyle(color: C.muted)),
                  const SizedBox(height: 14),
                  Field(
                    label: '출차 시각',
                    optional: false,
                    hint: _rule,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        alignment: Alignment.centerLeft,
                        minimumSize: const Size.fromHeight(48),
                        side: const BorderSide(color: C.line, width: 1.5),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        foregroundColor: C.asphalt,
                      ),
                      icon: const Icon(Icons.schedule),
                      label: Text(_exit == null
                          ? '비워 두면 지금 (눌러서 시각 지정)'
                          : '${dateLabel(isoDate(_exit!))} ${pad2(_exit!.hour)}:${pad2(_exit!.minute)}'),
                      onPressed: _pickExit,
                    ),
                  ),
                  if (_exit != null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(onPressed: () => setState(() => _exit = null), child: const Text('지금으로 되돌리기')),
                    ),
                  PncButton('출차하고 정산하기', expand: true, busy: _busy, onPressed: _submit),
                ],
              ),
      ),
    );
  }
}
