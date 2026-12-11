import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/json.dart';
import '../ui/reservation_card.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

/// 과거예약조회 (웹 my-history.html): 출차 완료 또는 이용 종료 후 N시간이 지난 예약
/// [선택] → 선택 모드: 왼쪽 [취소], 오른쪽 [전체선택], 아래 [삭제]
class MyHistoryScreen extends StatefulWidget {
  const MyHistoryScreen({super.key});

  @override
  State<MyHistoryScreen> createState() => _MyHistoryScreenState();
}

class _MyHistoryScreenState extends State<MyHistoryScreen> {
  List<Map<String, dynamic>> _list = [];
  String? _error;
  bool _loading = true;
  bool _selecting = false;
  final Set<int> _selected = {};
  int _afterHours = 6;

  @override
  void initState() {
    super.initState();
    _load();
    PncConfig.load().then((c) {
      final h = asInt(c['historyAfterHours'], 6);
      if (mounted) setState(() => _afterHours = h > 0 ? h : 6);
    }).catchError((_) {});
  }

  Future<void> _load() async {
    try {
      final list = asList(await Api.get('/reservation/my?scope=past'));
      if (!mounted) return;
      final ids = list.map((r) => asInt(r['reservationId'])).toSet();
      setState(() {
        _list = list;
        _error = null;
        _selected.removeWhere((id) => !ids.contains(id));
        if (_list.isEmpty) _selecting = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _list = [];
          _error = errorText(e);
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _setSelecting(bool on) => setState(() {
        _selecting = on;
        if (!on) _selected.clear();
      });

  void _toggle(int id) => setState(() => _selected.contains(id) ? _selected.remove(id) : _selected.add(id));

  void _toggleAll() => setState(() {
        final all = _selected.length == _list.length;
        _selected.clear();
        if (!all) _selected.addAll(_list.map((r) => asInt(r['reservationId'])));
      });

  Future<void> _remove() async {
    final ids = _selected.toList();
    if (ids.isEmpty) return;
    if (!await showConfirm(context, '선택한 예약 ${ids.length}건을 삭제할까요?\n삭제한 기록은 다시 볼 수 없습니다.',
        ok: '삭제', cancel: '닫기', danger: true)) {
      return;
    }
    try {
      final d = asMap(await Api.post('/reservation/history/delete', {'reservationIds': ids}));
      if (mounted) toast(context, '${asInt(d['deleted'])}건의 예약 기록을 삭제했습니다.');
      _setSelecting(false);
    } catch (e) {
      if (mounted) await showMessage(context, errorText(e));
    }
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final n = _selected.length;
    final all = _list.isNotEmpty && n == _list.length;
    const barText = TextStyle(fontWeight: FontWeight.w700, fontSize: 15);
    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _setSelecting(false);
      },
      child: Scaffold(
        appBar: _selecting
            ? pncAppBar(
                context,
                n > 0 ? '$n개 선택' : '예약 선택',
                showBack: false,
                leading: TextButton(onPressed: () => _setSelecting(false), child: const Text('취소', style: barText)),
                actions: [TextButton(onPressed: _toggleAll, child: Text(all ? '전체해제' : '전체선택', style: barText))],
              )
            : pncAppBar(
                context,
                '과거예약조회',
                actions: [
                  if (_list.isNotEmpty)
                    TextButton(onPressed: () => _setSelecting(true), child: const Text('선택', style: barText)),
                ],
              ),
        body: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  '출차를 마쳤거나 취소한 예약은 바로, 그 밖의 예약은 이용 시간이 끝난 지 $_afterHours시간이 지나면 여기로 옮겨집니다.',
                  style: const TextStyle(color: C.muted, fontSize: 13),
                ),
              ),
              if (_loading) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
              if (!_loading && _error != null)
                Padding(padding: const EdgeInsets.all(24), child: Text(_error!, textAlign: TextAlign.center)),
              if (!_loading && _error == null && _list.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('과거 예약이 없습니다.', textAlign: TextAlign.center, style: TextStyle(color: C.muted)),
                ),
              for (final r in _list)
                ReservationCard(
                  r: r,
                  selectable: _selecting,
                  selected: _selected.contains(asInt(r['reservationId'])),
                  onTap: _selecting ? () => _toggle(asInt(r['reservationId'])) : null,
                ),
            ],
          ),
        ),
        bottomNavigationBar: _selecting
            ? FootBar(children: [
                PncButton(n > 0 ? '삭제 ($n)' : '삭제', kind: BtnKind.danger, onPressed: n > 0 ? _remove : null),
              ])
            : null,
      ),
    );
  }
}
