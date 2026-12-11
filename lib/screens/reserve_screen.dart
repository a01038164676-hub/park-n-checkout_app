import 'dart:async';

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/json.dart';
import '../core/routes.dart';
import '../ui/car_number_field.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'card_register.dart';
import 'home_shell.dart';

class ReserveArgs {
  const ReserveArgs({required this.lotId, this.date});

  final int lotId;

  /// "2026-11-23" (메인 화면에서 고른 날짜)
  final String? date;
}

enum _View { form, ok, fail }

/// 예약 (웹 reserve.html): 방문 날짜·시작 시각·이용 시간·차종·차량 번호·선불/후불·결제 정보
/// → 정산하기(선불) / 예약하기(후불) → 정산 완료·예약 완료 / 결제 오류·예약 실패
class ReserveScreen extends StatefulWidget {
  const ReserveScreen({super.key, required this.args});

  final ReserveArgs args;

  @override
  State<ReserveScreen> createState() => _ReserveScreenState();
}

class _ReserveScreenState extends State<ReserveScreen> {
  Map<String, dynamic>? _lot;
  List<Map<String, dynamic>> _cards = [];
  Map<String, dynamic>? _quote;
  String? _quoteError;
  Timer? _quoteTimer;

  late DateTime _date;
  int _start = 9;
  int _hours = 2;
  String _carType = 'MIDSIZE';
  final _carNumber = TextEditingController();
  String _timing = 'PREPAY';

  /// "" / "card:12" / "onsite"
  String _pay = '';
  int _payRev = 0;
  String _overtimeNote = '';
  bool _busy = false;

  _View _view = _View.form;
  String _resultTitle = '';
  String _resultReason = '';
  List<MapEntry<String, String>> _summary = [];

  int get lotId => widget.args.lotId;
  bool get _post => _timing == 'POSTPAY';

  DateTime get _today {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  bool get _isToday => isoDate(_date) == isoDate(DateTime.now());

  @override
  void initState() {
    super.initState();
    final today = _today;
    final wanted = parseIsoDate(widget.args.date);
    final max = today.add(const Duration(days: 60));
    _date = wanted != null && !wanted.isBefore(today) && !wanted.isAfter(max) ? wanted : today;
    _fixStart();
    _init();
  }

  @override
  void dispose() {
    _quoteTimer?.cancel();
    _carNumber.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    try {
      final lot = asMap(await Api.get('/parking/$lotId'));
      if (!mounted) return;
      setState(() => _lot = lot);
    } catch (e) {
      if (!mounted) return;
      await showMessage(context, errorText(e));
      if (mounted) Navigator.of(context).pop();
      return;
    }
    try {
      final me = asMap(await Api.get('/user/me'));
      final ct = asText(me['carType']);
      if (mounted) {
        setState(() {
          if (ct != null && ct != 'GENERAL') _carType = ct;
          _carNumber.text = asStr(me['carNumber']) ?? '';
        });
      }
    } catch (_) {
      // 내 정보가 없어도 예약 화면은 사용 가능
    }
    _loadOvertimeNote();
    await _loadCards();
    _scheduleQuote();
  }

  Future<void> _loadOvertimeNote() async {
    Map<String, dynamic>? c;
    try {
      c = await PncConfig.load();
    } catch (_) {
      c = null; // 기본값 사용
    }
    if (mounted) {
      setState(() => _overtimeNote = '${overtimeRuleText(_lot, c)} 후불 카드·선불은 등록 카드로 자동 결제됩니다.');
    }
  }

  // ------------------------------------------------------------ 시간 선택
  int get _firstHour => _isToday ? DateTime.now().hour : 0;

  /// 날짜가 바뀌면 시작 시각·이용 시간을 고를 수 있는 범위로 맞춤
  void _fixStart({bool keep = false}) {
    final from = _firstHour;
    final now = DateTime.now();
    final fallback = _isToday ? (from + (now.minute > 0 ? 1 : 0)).clamp(0, 23).toInt() : 9;
    if (!keep || _start < from || _start > 23) _start = fallback;
    _hours = _hours.clamp(1, 24 - _start).toInt();
  }

  Future<void> _pickDate() async {
    final today = _today;
    final d = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: today,
      lastDate: today.add(const Duration(days: 60)),
      helpText: '방문 날짜',
    );
    if (d == null) return;
    setState(() {
      _date = d;
      _fixStart(keep: true);
    });
    _scheduleQuote();
  }

  // ------------------------------------------------------------ 결제 정보
  Future<void> _loadCards() async {
    final before = _cards.map((c) => asInt(c['methodId'])).toSet();
    try {
      _cards = asList(await Api.get('/payment/card'));
    } catch (_) {
      _cards = [];
    }
    if (!mounted) return;
    setState(() {
      final values = _payValues();
      // 방금 등록한 카드가 있으면 그 카드로
      final added = _cards.where((c) => !before.contains(asInt(c['methodId']))).toList();
      if (before.isNotEmpty && added.isNotEmpty) {
        _pay = 'card:${asInt(added.first['methodId'])}';
      } else if (_pay.isEmpty || !values.contains(_pay)) {
        _pay = _cards.isNotEmpty ? 'card:${asInt(_cards.first['methodId'])}' : '';
      }
    });
  }

  List<String> _payValues() => [
        for (final c in _cards) 'card:${asInt(c['methodId'])}',
        if (_post) 'onsite',
      ];

  String _cardLabel(Map<String, dynamic> c) => '${asText(c['cardCompany']) ?? '카드'} ${asStr(c['cardNumber']) ?? ''}'.trim();

  String _payLabel(String v) {
    if (v == 'onsite') return '현장결제';
    for (final c in _cards) {
      if ('card:${asInt(c['methodId'])}' == v) return _cardLabel(c);
    }
    return '-';
  }

  String get _payHint {
    if (_pay.startsWith('card:')) {
      return _post ? '출차할 때 이 카드로 이용 요금이 자동 결제됩니다.' : '정산하기를 누르면 이 카드로 바로 결제됩니다.';
    }
    if (_pay == 'onsite') return '출차할 때 주차장에서 직접 결제합니다. 초과 요금도 현장에서 냅니다.';
    if (_cards.isEmpty) {
      return _post
          ? '등록된 카드가 없습니다. 현장결제를 고르거나 결제수단을 추가하세요.'
          : '선불은 등록된 카드로만 결제할 수 있습니다. 결제수단을 추가하세요.';
    }
    return '';
  }

  void _setTiming(String t) {
    setState(() {
      _timing = t;
      if (!_payValues().contains(_pay)) {
        _pay = _cards.isNotEmpty ? 'card:${asInt(_cards.first['methodId'])}' : '';
      }
    });
  }

  Future<void> _onPayChanged(String? v) async {
    if (v == null) return;
    if (v != 'add') {
      setState(() => _pay = v);
      return;
    }
    // + 결제수단 추가 → 토스 카드 등록 → 돌아오면 카드 목록 새로고침 (입력한 내용은 그대로)
    setState(() => _payRev++); // 드롭다운을 원래 선택으로 되돌림
    await registerCard(context);
    if (mounted) await _loadCards();
  }

  // ------------------------------------------------------------ 요금 미리보기
  void _scheduleQuote() {
    _quoteTimer?.cancel();
    _quoteTimer = Timer(const Duration(milliseconds: 200), _loadQuote);
  }

  Future<void> _loadQuote() async {
    final qs = Uri(queryParameters: {
      'lotId': '$lotId',
      'visitDate': isoDate(_date),
      'usageHours': '$_hours',
      'carType': _carType,
    }).query;
    try {
      final q = asMap(await Api.get('/reservation/quote?$qs'));
      if (mounted) {
        setState(() {
          _quote = q;
          _quoteError = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _quote = null;
          _quoteError = errorText(e);
        });
      }
    }
  }

  // ------------------------------------------------------------ 정산하기 / 예약하기
  Future<void> _submit() async {
    final carNumber = _carNumber.text.trim();
    if (carNumber.isEmpty) {
      await showMessage(context, '차량 번호를 입력하세요.');
      return;
    }
    final carError = CarNumberField.check(carNumber);
    if (carError != null) {
      await showMessage(context, carError);
      return;
    }
    final free = _quote != null && asInt(_quote!['totalFee'], -1) == 0;
    if (_pay.isEmpty && !free) {
      await showMessage(context, '결제 정보를 선택하세요.');
      return;
    }
    final body = <String, dynamic>{
      'lotId': lotId,
      'visitDate': isoDate(_date),
      'startHour': _start,
      'usageHours': _hours,
      'carNumber': carNumber,
      'carType': _carType,
      'payTiming': _post ? 'POSTPAY' : 'PREPAY',
      'payMethod': _pay == 'onsite' ? 'ONSITE' : 'CARD',
    };
    if (_pay.startsWith('card:')) body['methodId'] = int.parse(_pay.substring(5));

    setState(() => _busy = true);
    try {
      final r = asMap(await Api.post('/reservation', body));
      _showOk(r);
    } on ApiException catch (e) {
      const payCodes = {'FAILURE_PAYMENT', 'PAYMENT_METHOD_REQUIRED', 'NOT_FOUND_PAYMENT_METHOD', 'CUSTOMER_KEY_MISMATCH'};
      final paymentError = e.status == 402 || payCodes.contains(e.code);
      _showFail(paymentError ? '결제 오류' : '예약 실패', e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 예약 완료 안내 문장 (결제 방식에 따라)
  String _doneMessage(Map<String, dynamic> r) {
    final total = asInt(r['totalFee']);
    if (asStr(r['payTiming']) == 'PREPAY' && total > 0) return '결제가 완료되어 예약이 확정되었습니다.';
    if (asStr(r['payMethod']) == 'ONSITE') return '예약이 확정되었습니다. 출차 시 현장에서 결제해 주세요.';
    if (total == 0) return '예약이 확정되었습니다.';
    return '예약이 확정되었습니다. 출차 시 등록 카드로 자동 정산됩니다.';
  }

  void _showOk(Map<String, dynamic> r) {
    final start = asInt(r['startHour']);
    final hours = asInt(r['usageHours']);
    final post = asStr(r['payTiming']) == 'POSTPAY';
    setState(() {
      _view = _View.ok;
      _resultTitle = post ? '예약 완료' : '정산 완료';
      _resultReason = _doneMessage(r);
      _summary = [
        MapEntry('주차장', asStr(r['lotName']) ?? '-'),
        MapEntry('예약 일자', dateLabel(asStr(r['visitDate']))),
        MapEntry('이용 시간', '${pad2(start)}:00 ~ ${pad2(start + hours)}:00 ($hours시간)'),
        MapEntry('차량 번호', asText(r['carNumber']) ?? '-'),
        MapEntry('결제 방식',
            '${post ? '후불, ' : '선불, '}${asStr(r['payMethod']) == 'ONSITE' ? '현장결제' : _payLabel(_pay)}'),
        MapEntry(post ? '예정 금액' : '결제 금액', won(r['totalFee'])),
      ];
    });
  }

  void _showFail(String title, String reason) {
    setState(() {
      _view = _View.fail;
      _resultTitle = title;
      _resultReason = reason.isEmpty ? '알 수 없는 오류가 발생했습니다.' : reason;
    });
  }

  void _toHome({int tab = 0}) {
    Navigator.of(context).pushNamedAndRemoveUntil(Routes.home, (_) => false, arguments: HomeArgs(tab: tab));
  }

  void _back() {
    if (_view == _View.fail) {
      setState(() => _view = _View.form);
      _loadCards();
      return;
    }
    if (_view == _View.ok) {
      _toHome();
      return;
    }
    Navigator.of(context).pop();
  }

  // ------------------------------------------------------------ 화면
  @override
  Widget build(BuildContext context) {
    final title = _view == _View.form ? '예약' : _resultTitle;
    return PopScope(
      canPop: _view == _View.form,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        appBar: pncAppBar(context, title, onBack: _back),
        body: _view == _View.form ? _form() : _result(),
        bottomNavigationBar: switch (_view) {
          _View.form => FootBar(children: [
              PncButton(_post ? '예약하기' : '정산하기', busy: _busy, onPressed: _lot == null ? null : _submit),
            ]),
          _View.ok => FootBar(children: [
              PncButton('나의 예약', kind: BtnKind.ghost, onPressed: () => _toHome(tab: 1)),
              PncButton('메인화면', onPressed: _toHome),
            ]),
          _View.fail => FootBar(children: [
              PncButton('뒤로가기', kind: BtnKind.ghost, onPressed: _back),
              PncButton('취소', kind: BtnKind.danger, onPressed: _toHome),
            ]),
        },
      ),
    );
  }

  Widget _result() {
    return ScreenBody(children: [
      ResultBox(ok: _view == _View.ok, title: _resultTitle, reason: _resultReason),
      if (_view == _View.ok)
        PncCard(children: [
          for (final e in _summary)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 84, child: Text(e.key, style: const TextStyle(color: C.muted))),
                Expanded(child: Text(e.value, style: const TextStyle(fontWeight: FontWeight.w700))),
              ]),
            ),
        ]),
    ]);
  }

  Widget _form() {
    final lot = _lot;
    final hoursMax = 24 - _start;
    return ScreenBody(children: [
      PncCard(children: [
        Text(lot == null ? '주차장 정보를 불러오는 중…' : asStr(lot['name']) ?? '',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        if (asText(lot?['address']) != null) Hint(asStr(lot!['address'])!),
      ]),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Field(
            label: '방문 날짜',
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                alignment: Alignment.centerLeft,
                minimumSize: const Size.fromHeight(48),
                backgroundColor: C.surface,
                foregroundColor: C.asphalt,
                side: const BorderSide(color: C.line, width: 1.5),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: _pickDate,
              child: Text(dateLabel(isoDate(_date)), style: const TextStyle(fontSize: 15)),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Field(
            label: '시작 시각',
            child: PncDropdown<int>(
              value: _start,
              items: [
                for (var h = _firstHour; h <= 23; h++) DropdownMenuItem(value: h, child: Text('${pad2(h)}:00')),
              ],
              onChanged: (v) {
                if (v == null) return;
                setState(() {
                  _start = v;
                  _hours = _hours.clamp(1, 24 - _start).toInt();
                });
                _scheduleQuote();
              },
            ),
          ),
        ),
      ]),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Field(
            label: '이용 시간',
            child: PncDropdown<int>(
              value: _hours,
              items: [for (var h = 1; h <= hoursMax; h++) DropdownMenuItem(value: h, child: Text('$h시간'))],
              onChanged: (v) {
                if (v == null) return;
                setState(() => _hours = v);
                _scheduleQuote();
              },
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Field(
            label: '차종',
            child: PncDropdown<String>(
              value: _carType,
              items: [for (final e in carTypeChoices(_carType)) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: (v) {
                if (v == null) return;
                setState(() => _carType = v);
                _scheduleQuote();
              },
            ),
          ),
        ),
      ]),
      Field(
        label: '차량 번호',
        child: CarNumberField(controller: _carNumber),
      ),
      Field(
        label: '선불 / 후불',
        child: SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'PREPAY', label: Text('선불 (지금 결제)')),
            ButtonSegment(value: 'POSTPAY', label: Text('후불 (출차 시 정산)')),
          ],
          selected: {_timing},
          showSelectedIcon: false,
          onSelectionChanged: (s) => _setTiming(s.first),
          style: SegmentedButton.styleFrom(
            selectedBackgroundColor: C.sign,
            selectedForegroundColor: Colors.white,
            backgroundColor: C.surface,
            side: const BorderSide(color: C.line, width: 1.5),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
        ),
      ),
      Field(
        label: '결제 정보',
        hint: _payHint.isEmpty ? null : _payHint,
        child: PncDropdown<String>(
          value: _pay.isEmpty ? null : _pay,
          revision: _payRev,
          hint: '결제 정보를 선택하세요',
          items: [
            for (final c in _cards)
              DropdownMenuItem(value: 'card:${asInt(c['methodId'])}', child: Text(_cardLabel(c))),
            if (_post) const DropdownMenuItem(value: 'onsite', child: Text('현장결제 (출차할 때 주차장에서)')),
            const DropdownMenuItem(value: 'add', child: Text('+ 결제수단 추가', style: TextStyle(color: C.sign))),
          ],
          onChanged: _onPayChanged,
        ),
      ),
      _quoteBox(),
      Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Text(_overtimeNote, style: const TextStyle(color: C.muted, fontSize: 12.5, height: 1.45)),
      ),
    ]);
  }

  Widget _quoteBox() {
    final q = _quote;
    Widget line(String k, String v, {bool disc = false, bool total = false}) => Padding(
          padding: EdgeInsets.only(top: total ? 8 : 3),
          child: Row(children: [
            Expanded(
              child: Text(k,
                  style: TextStyle(
                      color: disc ? C.go : C.asphalt,
                      fontWeight: total ? FontWeight.w800 : FontWeight.w500,
                      fontSize: total ? 16 : 14)),
            ),
            Text(v,
                style: TextStyle(
                    color: disc ? C.go : (total ? C.sign : C.asphalt),
                    fontWeight: total ? FontWeight.w900 : FontWeight.w600,
                    fontSize: total ? 19 : 14)),
          ]),
        );
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: C.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: C.line),
      ),
      child: q == null
          ? Text(_quoteError ?? '요금을 계산하는 중…', style: const TextStyle(color: C.muted))
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              line('기본 요금 (${asInt(q['usageHours'])}시간)', won(q['baseFee'])),
              for (final d in asList(q['appliedDiscounts']))
                line('${asStr(d['name'])} ${asStr(d['rate'])}%', '적용', disc: true),
              if (asInt(q['discountAmount']) > 0) line('할인 합계', '-${won(q['discountAmount'])}', disc: true),
              const Divider(height: 18),
              line('결제 예정 금액', won(q['totalFee']), total: true),
            ]),
    );
  }
}
