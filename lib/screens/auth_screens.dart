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

// =====================================================================================
// 로그인 (웹 login.html)
// =====================================================================================
class LoginArgs {
  const LoginArgs({this.registered = false, this.expired = false});

  /// 회원가입 직후
  final bool registered;

  /// 로그인 만료로 넘어옴
  final bool expired;
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, this.args});

  final LoginArgs? args;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _id = TextEditingController();
  final _pw = TextEditingController();
  final _idFocus = FocusNode();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.args?.registered == true) toast(context, '회원가입이 완료되었습니다. 로그인해 주세요.');
      if (widget.args?.expired == true) toast(context, '로그인이 만료되었습니다. 다시 로그인해 주세요.');
    });
  }

  @override
  void dispose() {
    _id.dispose();
    _pw.dispose();
    _idFocus.dispose();
    super.dispose();
  }

  /// 기획안: 틀리면 메시지 창 → 확인 → 입력창을 비운 처음 상태로
  Future<void> _fail() async {
    await showMessage(context, '아이디 또는 비밀번호가 틀리거나 등록되지 않았습니다.');
    _id.clear();
    _pw.clear();
    _idFocus.requestFocus();
  }

  Future<void> _login() async {
    final userId = _id.text.trim();
    final password = _pw.text;
    if (userId.isEmpty || password.isEmpty) {
      await _fail();
      return;
    }
    setState(() => _busy = true);
    try {
      final d = asMap(await Api.post('/auth/login', {'userId': userId, 'password': password}));
      await Session.save(d);
      if (!mounted) return;
      Navigator.of(context).pushNamedAndRemoveUntil(Routes.home, (_) => false);
    } on ApiException catch (e) {
      if (e.status == 401 || e.status == 400 || e.code == 'FAILURE_LOGIN') {
        await _fail();
      } else if (mounted) {
        await showMessage(context, e.message);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _back() {
    final nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop();
    } else {
      nav.pushReplacementNamed(Routes.landing);
    }
  }

  @override
  Widget build(BuildContext context) {
    const label = TextStyle(fontWeight: FontWeight.w700, fontSize: 14);
    return Scaffold(
      appBar: pncAppBar(context, '로그인', onBack: _back),
      body: ScreenBody(
        lead: '가입한 아이디와 비밀번호를 입력하세요.',
        children: [
          // [아이디][입력] / [비밀번호][입력] + 오른쪽에 두 줄 높이 로그인 버튼
          IntrinsicHeight(
            child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Column(
                  children: [
                    Row(children: [
                      const SizedBox(width: 64, child: Text('아이디', style: label)),
                      Expanded(
                        child: TextField(
                          controller: _id,
                          focusNode: _idFocus,
                          autocorrect: false,
                          enableSuggestions: false,
                          textInputAction: TextInputAction.next,
                          autofillHints: const [AutofillHints.username],
                        ),
                      ),
                    ]),
                    const SizedBox(height: 10),
                    Row(children: [
                      const SizedBox(width: 64, child: Text('비밀번호', style: label)),
                      Expanded(
                        child: TextField(
                          controller: _pw,
                          obscureText: true,
                          textInputAction: TextInputAction.done,
                          autofillHints: const [AutofillHints.password],
                          onSubmitted: (_) => _login(),
                        ),
                      ),
                    ]),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(width: 84, child: PncButton('로그인', busy: _busy, onPressed: _login)),
            ],
          ),
          ),
          const SizedBox(height: 22),
          Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).pushNamed(Routes.find),
              child: const Text('아이디 및 비밀번호 찾기',
                  style: TextStyle(fontWeight: FontWeight.w700, decoration: TextDecoration.underline)),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Text('아직 회원이 아니라면 ', style: TextStyle(color: C.muted, fontSize: 13)),
              GestureDetector(
                onTap: () => Navigator.of(context).pushNamed(Routes.signup),
                child: const Text('회원가입',
                    style: TextStyle(color: C.sign, fontSize: 13, decoration: TextDecoration.underline)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// =====================================================================================
// 회원가입 (웹 signup.html)
// =====================================================================================
class SignupScreen extends StatefulWidget {
  const SignupScreen({super.key});

  @override
  State<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends State<SignupScreen> {
  final _name = TextEditingController();
  final _birth = TextEditingController();
  final _phone = TextEditingController();
  final _carNumber = TextEditingController();
  final _email = TextEditingController();
  final _userId = TextEditingController();
  final _pw = TextEditingController();
  final _pw2 = TextEditingController();
  final _scroll = ScrollController();
  String? _carType;
  String? _payMethod;
  bool _busy = false;

  List<TextEditingController> get _all => [_name, _birth, _phone, _carNumber, _email, _userId, _pw, _pw2];

  @override
  void dispose() {
    for (final c in _all) {
      c.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  void _resetAll() {
    for (final c in _all) {
      c.clear();
    }
    setState(() {
      _carType = null;
      _payMethod = null;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _pickBirth() async {
    final now = DateTime.now();
    final current = parseIsoDate(_birth.text);
    final d = await showDatePicker(
      context: context,
      initialDate: current ?? DateTime(now.year - 30, 1, 1),
      firstDate: DateTime(1900),
      lastDate: now,
      initialEntryMode: DatePickerEntryMode.calendarOnly,
      helpText: '생년월일',
    );
    if (d != null) setState(() => _birth.text = isoDate(d));
  }

  String get _payHint => _payMethod == 'LATER'
      ? '가입 후 설정 > 결제수단 관리 또는 예약 화면에서 언제든 등록할 수 있습니다.'
      : '카드를 고르면 가입 직후 토스페이먼츠 카드 등록 창으로 이동합니다.';

  FieldNote? get _pwMatch =>
      _pw2.text.isNotEmpty && _pw.text != _pw2.text ? FieldNote.err('일치하지 않습니다.') : null;

  Future<void> _create() async {
    final labels = <String, bool>{
      '이름': _name.text.trim().isNotEmpty,
      '생년월일': _birth.text.trim().isNotEmpty,
      '전화번호': _phone.text.trim().isNotEmpty,
      '차종': _carType != null,
      '이메일 주소': _email.text.trim().isNotEmpty,
      '아이디': _userId.text.trim().isNotEmpty,
      '비밀번호': _pw.text.isNotEmpty,
      '비밀번호 확인': _pw2.text.isNotEmpty,
      '결제수단': _payMethod != null,
    };
    final missing = labels.entries.where((e) => !e.value).map((e) => e.key).toList();
    if (missing.isNotEmpty) {
      await showMessage(context, '다음 항목을 입력해 주세요.\n${missing.join(', ')}');
      return;
    }
    final phoneError = PhoneNumberFormatter.check(_phone.text);
    if (phoneError != null) {
      await showMessage(context, phoneError);
      return;
    }
    final emailError = EmailField.check(_email.text);
    if (emailError != null) {
      await showMessage(context, emailError);
      return;
    }
    if (!RegExp(r'^[A-Za-z0-9]{4,20}$').hasMatch(_userId.text.trim())) {
      await showMessage(context, '아이디는 영문·숫자 4~20자로 입력해 주세요.');
      return;
    }
    if (!RegExp(r'^(?=.*[A-Za-z])(?=.*\d)[\x21-\x7E]{8,20}$').hasMatch(_pw.text)) {
      await showMessage(context, '비밀번호는 영문과 숫자를 포함해 8~20자로 입력해 주세요.');
      return;
    }
    if (_pw.text != _pw2.text) {
      setState(() {});
      await showMessage(context, '비밀번호 확인이 일치하지 않습니다.');
      return;
    }

    final carError = CarNumberField.check(_carNumber.text);
    if (carError != null) {
      await showMessage(context, carError);
      return;
    }
    final payMethod = _payMethod;
    final body = {
      'memberType': 'USER',
      'name': _name.text.trim(),
      'birthDate': _birth.text.trim(),
      'phone': _phone.text.trim(),
      'carType': _carType,
      'carNumber': _carNumber.text.trim().isEmpty ? null : _carNumber.text.trim(),
      'email': _email.text.trim(),
      'userId': _userId.text.trim(),
      'password': _pw.text,
      'passwordConfirm': _pw2.text,
    };
    setState(() => _busy = true);
    Map<String, dynamic> res;
    try {
      res = asMap(await Api.post('/auth/signup', body));
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      if (e.status == 409) {
        // 기획안: 중복 → 메시지 창 → 확인 → 아무것도 입력되지 않은 회원가입 화면
        await showMessage(context, e.message.isNotEmpty ? e.message : '중복되는 내용이 있습니다. 다시 작성해주세요');
        _resetAll();
      } else {
        await showMessage(context, e.message);
      }
      return;
    }

    // 카드 등록에 필요한 임시 로그인 (등록 후 로그아웃하고 로그인 화면으로)
    await Session.save(res);
    if (!mounted) return;
    await showMessage(context, '성공적으로 생성되었습니다. 감사합니다.');
    if (!mounted) return;

    if (payMethod == 'CARD') {
      final r = await registerCard(context, afterSignup: true);
      if (!mounted) return;
      if (r == CardResult.notOpened) {
        await showMessage(context, '카드는 로그인 후 설정 > 결제수단 관리에서 등록할 수 있습니다.');
      }
    }
    await Api.logout();
    if (!mounted) return;
    Navigator.of(context).pushNamedAndRemoveUntil(
      Routes.login,
      (r) => r.settings.name == Routes.landing,
      arguments: const LoginArgs(registered: true),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: pncAppBar(context, '회원가입'),
      body: ListView(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: [
          Field(label: '이름', child: TextField(controller: _name, textInputAction: TextInputAction.next)),
          Field(
            label: '생년월일',
            child: TextField(
              controller: _birth,
              readOnly: true,
              onTap: _pickBirth,
              decoration: const InputDecoration(hintText: '눌러서 선택', suffixIcon: Icon(Icons.calendar_month_outlined)),
            ),
          ),
          Field(
            label: '전화번호',
            child: PhoneField(controller: _phone),
          ),
          Field(
            label: '차종',
            child: PncDropdown<String>(
              value: _carType,
              hint: '선택하세요',
              items: [for (final e in carTypeChoices()) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: (v) => setState(() => _carType = v),
            ),
          ),
          Field(
            label: '차량 번호',
            optional: true,
            child: CarNumberField(controller: _carNumber),
          ),
          Field(
            label: '이메일 주소',
            child: EmailField(controller: _email),
          ),
          Field(
            label: '아이디',
            hint: '영문·숫자 4~20자',
            child: TextField(controller: _userId, autocorrect: false, enableSuggestions: false),
          ),
          Field(
            label: '비밀번호',
            hint: '영문과 숫자를 포함해 8~20자',
            child: TextField(controller: _pw, obscureText: true, onChanged: (_) => setState(() {})),
          ),
          Field(
            label: '비밀번호 확인',
            note: _pwMatch,
            child: TextField(controller: _pw2, obscureText: true, onChanged: (_) => setState(() {})),
          ),
          Field(
            label: '결제수단',
            hint: _payHint,
            child: PncDropdown<String>(
              value: _payMethod,
              hint: '선택하세요',
              items: const [
                DropdownMenuItem(value: 'CARD', child: Text('신용·체크카드 (토스페이먼츠에서 카드사 선택)')),
                DropdownMenuItem(value: 'TOSSPAY', enabled: false, child: Text('토스페이 (가맹점 계약 후 사용 가능)')),
                DropdownMenuItem(value: 'KAKAOPAY', enabled: false, child: Text('카카오페이 (가맹점 계약 후 사용 가능)')),
                DropdownMenuItem(value: 'LATER', child: Text('나중에 등록하기')),
              ],
              onChanged: (v) => setState(() => _payMethod = v),
            ),
          ),
        ],
      ),
      bottomNavigationBar: FootBar(children: [
        PncButton('뒤로가기', kind: BtnKind.ghost, onPressed: () => Navigator.of(context).maybePop()),
        PncButton('생성', busy: _busy, onPressed: _create),
      ]),
    );
  }
}

// =====================================================================================
// 비회원 예약 - 휴대폰 인증 (웹 guest.html)
// =====================================================================================
class GuestScreen extends StatefulWidget {
  const GuestScreen({super.key});

  @override
  State<GuestScreen> createState() => _GuestScreenState();
}

class _GuestScreenState extends State<GuestScreen> {
  final _phone = TextEditingController();
  final _code = TextEditingController();
  final _carNumber = TextEditingController();
  String _carType = 'MIDSIZE';
  String? _devCode;
  bool _sending = false;
  bool _busy = false;

  @override
  void dispose() {
    _phone.dispose();
    _code.dispose();
    _carNumber.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final phone = _phone.text.trim();
    final phoneError = PhoneNumberFormatter.check(phone);
    if (phoneError != null) {
      await showMessage(context, phoneError);
      return;
    }
    setState(() => _sending = true);
    try {
      final d = asMap(await Api.post('/auth/guest/sms/send', {'phone': phone}));
      if (!mounted) return;
      final dev = asText(d['devCode']);
      setState(() => _devCode = dev == null ? null : '개발 모드 인증번호: $dev');
      toast(context, '인증번호를 보냈습니다. ${asInt(d['validMinutes'])}분 안에 입력하세요.');
    } catch (e) {
      if (mounted) await showMessage(context, errorText(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _start() async {
    final phone = _phone.text.trim();
    final code = _code.text.trim();
    if (phone.isEmpty || code.isEmpty) {
      await showMessage(context, '휴대폰 번호와 인증번호를 입력하세요.');
      return;
    }
    final carError = CarNumberField.check(_carNumber.text);
    if (carError != null) {
      await showMessage(context, carError);
      return;
    }
    setState(() => _busy = true);
    try {
      final d = asMap(await Api.post('/auth/signup', {
        'memberType': 'GUEST',
        'phone': phone,
        'verificationCode': code,
        'carNumber': _carNumber.text.trim().isEmpty ? null : _carNumber.text.trim(),
        'carType': _carType,
      }));
      await Session.save(d);
      if (!mounted) return;
      Navigator.of(context).pushNamedAndRemoveUntil(Routes.home, (_) => false);
    } catch (e) {
      if (mounted) await showMessage(context, errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: pncAppBar(context, '비회원 예약'),
      body: ScreenBody(
        lead: '휴대폰 인증만 하면 회원가입 없이 예약할 수 있습니다.',
        children: [
          Field(
            label: '휴대폰 번호',
            trailing: PncButton('인증번호 받기', kind: BtnKind.ghost, busy: _sending, onPressed: _send),
            child: PhoneField(controller: _phone),
          ),
          if (_devCode != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: DevCodeBox(_devCode)),
          Field(
            label: '인증번호',
            child: TextField(controller: _code, keyboardType: TextInputType.number, maxLength: 6,
                decoration: const InputDecoration(counterText: '')),
          ),
          // 차량 번호는 앞자리·뒷자리 두 칸이라 한 줄을 다 씀
          Field(
            label: '차량 번호',
            child: CarNumberField(controller: _carNumber),
          ),
          Field(
            label: '차종',
            child: PncDropdown<String>(
              value: _carType,
              items: [for (final e in carTypeChoices()) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: (v) => setState(() => _carType = v ?? 'MIDSIZE'),
            ),
          ),
        ],
      ),
      bottomNavigationBar: FootBar(children: [
        PncButton('뒤로가기', kind: BtnKind.ghost, onPressed: () => Navigator.of(context).maybePop()),
        PncButton('인증하고 시작', busy: _busy, onPressed: _start),
      ]),
    );
  }
}
