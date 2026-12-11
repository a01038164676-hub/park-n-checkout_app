import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/json.dart';
import '../core/routes.dart';
import '../core/session.dart';
import '../ui/car_number_field.dart';
import '../ui/contact_fields.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'card_register.dart';

/// 설정 (웹 settings.html): 내 정보 / 차량 정보 / 결제수단 관리 / 비밀번호 변경 / 기타(진단·로그아웃)
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.active, required this.onBack});

  final bool active;
  final VoidCallback onBack;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  Map<String, dynamic>? _me;
  List<Map<String, dynamic>> _cards = [];
  String? _cardsError;

  final _birth = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _carNumber = TextEditingController();
  String? _carType;

  final _curPw = TextEditingController();
  final _newPw = TextEditingController();
  final _newPw2 = TextEditingController();
  String? _checkedPw;
  FieldNote? _pwNote;

  @override
  void initState() {
    super.initState();
    if (widget.active) _loadAll();
  }

  @override
  void didUpdateWidget(SettingsScreen old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _loadAll();
  }

  @override
  void dispose() {
    for (final c in [_birth, _phone, _email, _carNumber, _curPw, _newPw, _newPw2]) {
      c.dispose();
    }
    super.dispose();
  }

  void _loadAll() {
    _loadMe();
    _loadCards();
  }

  bool get _isGuest => _me != null && asStr(_me!['memberType']) != 'USER';

  Future<void> _loadMe() async {
    try {
      final me = asMap(await Api.get('/user/me'));
      if (!mounted) return;
      setState(() {
        _me = me;
        _birth.text = asStr(me['birthDate']) ?? '';
        // 저장된 번호는 숫자만 있으므로 하이픈을 넣어 보여 줌 (01012345678 -> 010-1234-5678)
        _phone.text = PhoneNumberFormatter.format(asStr(me['phone']) ?? '');
        _email.text = asStr(me['email']) ?? '';
        final ct = asText(me['carType']);
        _carType = ct != null && ct != 'GENERAL' ? ct : null;
        _carNumber.text = asStr(me['carNumber']) ?? '';
      });
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  Future<void> _loadCards() async {
    try {
      final cards = asList(await Api.get('/payment/card'));
      if (mounted) {
        setState(() {
          _cards = cards;
          _cardsError = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _cardsError = errorText(e));
    }
  }

  Future<void> _pickBirth() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: parseIsoDate(_birth.text) ?? DateTime(now.year - 30),
      firstDate: DateTime(1900),
      lastDate: now,
      helpText: '생년월일',
    );
    if (d != null) setState(() => _birth.text = isoDate(d));
  }

  Future<void> _saveProfile() async {
    final phone = _phone.text.trim();
    final email = _email.text.trim();
    if (phone.isEmpty || email.isEmpty) {
      await showMessage(context, '전화번호와 이메일을 입력하세요.');
      return;
    }
    final error = PhoneNumberFormatter.check(phone) ?? EmailField.check(email);
    if (error != null) {
      await showMessage(context, error);
      return;
    }
    try {
      await Api.put('/user/profile', {
        'phone': phone,
        'email': email,
        'birthDate': _birth.text.trim().isEmpty ? null : _birth.text.trim(),
      });
      if (mounted) await showMessage(context, '내 정보가 저장되었습니다.');
      _loadMe();
    } catch (e) {
      if (mounted) await showMessage(context, errorText(e));
    }
  }

  Future<void> _saveCar() async {
    final number = _carNumber.text.trim();
    if (_carType == null || number.isEmpty) {
      await showMessage(context, '차종과 차량 번호를 입력하세요.');
      return;
    }
    final carError = CarNumberField.check(number);
    if (carError != null) {
      await showMessage(context, carError);
      return;
    }
    try {
      await Api.post('/user/car', {'carNumber': number, 'carType': _carType});
      if (mounted) await showMessage(context, '차량 정보가 저장되었습니다.');
    } catch (e) {
      if (mounted) await showMessage(context, errorText(e));
    }
  }

  Future<void> _deleteCard(int methodId) async {
    if (!await showConfirm(context, '이 카드를 삭제할까요?', ok: '삭제', cancel: '닫기', danger: true)) return;
    try {
      await Api.delete('/payment/card/$methodId');
      if (mounted) toast(context, '카드를 삭제했습니다.');
      _loadCards();
    } catch (e) {
      if (mounted) await showMessage(context, errorText(e));
    }
  }

  Future<void> _addCard() async {
    await registerCard(context);
    _loadCards();
  }

  Future<void> _checkPw() async {
    final pw = _newPw.text;
    if (pw.isEmpty) {
      setState(() => _pwNote = FieldNote.err('새 비밀번호를 입력하세요.'));
      return;
    }
    try {
      final d = asMap(await Api.post('/user/password/check', {'newPassword': pw}));
      final usable = asBool(d['usable']);
      setState(() {
        _checkedPw = usable ? pw : null;
        _pwNote = FieldNote(asStr(d['message']) ?? '', ok: usable);
      });
    } catch (e) {
      setState(() {
        _checkedPw = null;
        _pwNote = FieldNote.err(errorText(e));
      });
    }
  }

  void _resetPw() {
    _curPw.clear();
    _newPw.clear();
    _newPw2.clear();
    setState(() {
      _checkedPw = null;
      _pwNote = null;
    });
  }

  Future<void> _changePw() async {
    final cur = _curPw.text;
    final pw = _newPw.text;
    final pw2 = _newPw2.text;
    if (cur.isEmpty) {
      await showMessage(context, '현재 비밀번호를 입력하세요.');
      return;
    }
    if (pw.isEmpty || pw != pw2) {
      await showMessage(context, '일치하지 않습니다. 다시 작성해주세요');
      _resetPw();
      return;
    }
    if (_checkedPw != pw) {
      await showMessage(context, '새 비밀번호의 중복확인을 먼저 해주세요.');
      return;
    }
    try {
      await Api.put('/user/password', {'currentPassword': cur, 'newPassword': pw, 'newPasswordConfirm': pw2});
      if (mounted) await showMessage(context, '비밀번호가 변경되었습니다.');
      _resetPw();
    } catch (e) {
      if (mounted) await showMessage(context, errorText(e));
    }
  }

  Future<void> _logout() async {
    final guest = Session.profile?.isGuest ?? false;
    final q = guest ? '로그아웃할까요? 비회원으로 등록한 결제수단은 로그아웃하면 삭제됩니다.' : '로그아웃할까요?';
    if (!await showConfirm(context, q, ok: '로그아웃', danger: true)) return;
    await Api.logout();
    if (mounted) Navigator.of(context).pushNamedAndRemoveUntil(Routes.landing, (_) => false);
  }

  @override
  Widget build(BuildContext context) {
    final me = _me;
    const kv = TextStyle(color: C.muted, fontSize: 14);
    const kvv = TextStyle(fontWeight: FontWeight.w700, fontSize: 14);
    Widget row(String k, String v) => Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(children: [SizedBox(width: 64, child: Text(k, style: kv)), Expanded(child: Text(v, style: kvv))]),
        );

    return Scaffold(
      appBar: pncAppBar(context, '설정', onBack: widget.onBack),
      body: RefreshIndicator(
        onRefresh: () async {
          _loadAll();
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          children: [
            if (me != null && !_isGuest)
              PncCard(title: '내 정보', children: [
                row('이름', asStr(me['name']) ?? '-'),
                row('아이디', asStr(me['id']) ?? '-'),
                row('가입일', asText(me['joinedAt']) ?? '-'),
                const SizedBox(height: 12),
                Field(
                  label: '생년월일',
                  child: TextField(
                    controller: _birth,
                    readOnly: true,
                    onTap: _pickBirth,
                    decoration: const InputDecoration(suffixIcon: Icon(Icons.calendar_month_outlined)),
                  ),
                ),
                Field(label: '전화번호', child: PhoneField(controller: _phone)),
                Field(
                  label: '이메일',
                  child: EmailField(controller: _email),
                ),
                PncButton('내 정보 저장', expand: true, onPressed: _saveProfile),
              ]),
            PncCard(title: '차량 정보', children: [
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text('예약 화면에 미리 채워지고, 경차·친환경차 할인에 쓰입니다.', style: TextStyle(color: C.muted, fontSize: 13)),
              ),
              Field(
                label: '차종',
                child: PncDropdown<String>(
                  value: _carType,
                  hint: '선택하세요',
                  items: [
                    for (final e in carTypeChoices(_carType)) DropdownMenuItem(value: e.key, child: Text(e.value)),
                  ],
                  onChanged: (v) => setState(() => _carType = v),
                ),
              ),
              // 차량 번호는 앞자리·뒷자리 두 칸이라 한 줄을 다 씀
              Field(
                label: '차량 번호',
                child: CarNumberField(controller: _carNumber),
              ),
              PncButton('차량 정보 저장', expand: true, onPressed: _saveCar),
            ]),
            PncCard(title: '결제수단 관리', children: [
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: Text('선불 결제와 출차 자동 정산에 쓰는 카드입니다.', style: TextStyle(color: C.muted, fontSize: 13)),
              ),
              if (_cardsError != null)
                Padding(padding: const EdgeInsets.all(12), child: Text(_cardsError!, textAlign: TextAlign.center)),
              if (_cardsError == null && _cards.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('등록된 카드가 없습니다.', textAlign: TextAlign.center, style: TextStyle(color: C.muted)),
                ),
              for (final c in _cards)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(children: [
                    Expanded(
                      child: Text.rich(TextSpan(children: [
                        TextSpan(text: asText(c['cardCompany']) ?? '카드', style: const TextStyle(fontWeight: FontWeight.w800)),
                        TextSpan(text: ' ${asStr(c['cardNumber']) ?? ''}'),
                      ])),
                    ),
                    PncButton('삭제', small: true, kind: BtnKind.danger, onPressed: () => _deleteCard(asInt(c['methodId']))),
                  ]),
                ),
              const SizedBox(height: 4),
              PncButton('카드 등록', expand: true, kind: BtnKind.ghost, onPressed: _addCard),
            ]),
            if (me != null && !_isGuest)
              PncCard(title: '비밀번호 변경', children: [
                Field(label: '현재 비밀번호', child: TextField(controller: _curPw, obscureText: true)),
                Field(
                  label: '새 비밀번호',
                  hint: '영문과 숫자를 포함해 8~20자',
                  note: _pwNote,
                  trailing: PncButton('중복확인', kind: BtnKind.ghost, onPressed: _checkPw),
                  child: TextField(
                    controller: _newPw,
                    obscureText: true,
                    onChanged: (_) => setState(() {
                      _checkedPw = null;
                      _pwNote = null;
                    }),
                  ),
                ),
                Field(label: '새 비밀번호 확인', child: TextField(controller: _newPw2, obscureText: true)),
                PncButton('비밀번호 변경', expand: true, onPressed: _changePw),
              ]),
            PncCard(title: '기타', children: [
              Wrap(spacing: 8, runSpacing: 8, children: [
                PncButton('지도 연결 진단', kind: BtnKind.ghost,
                    onPressed: () => Navigator.of(context).pushNamed(Routes.mapCheck)),
                PncButton('공공데이터 연결 확인', kind: BtnKind.ghost,
                    onPressed: () => Navigator.of(context).pushNamed(Routes.dataCheck)),
                PncButton('로그아웃', kind: BtnKind.danger, onPressed: _logout),
              ]),
              Hint('데이터는 이 휴대폰(에뮬레이터) 안에 저장됩니다.'),
            ]),
          ],
        ),
      ),
    );
  }
}
