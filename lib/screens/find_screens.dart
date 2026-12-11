import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/json.dart';
import '../core/routes.dart';
import '../ui/contact_fields.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

// =====================================================================================
// 아이디 및 비밀번호 찾기 (웹 find.html)
// =====================================================================================
class FindScreen extends StatelessWidget {
  const FindScreen({super.key});

  @override
  Widget build(BuildContext context) {
    Widget choice(String title, String text, String route) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Material(
            color: C.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: C.line),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => Navigator.of(context).pushNamed(route),
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 4),
                      Text(text, style: const TextStyle(color: C.muted, fontSize: 14)),
                    ]),
                  ),
                  const Icon(Icons.chevron_right, color: C.muted),
                ]),
              ),
            ),
          ),
        );
    return Scaffold(
      appBar: pncAppBar(context, '아이디 및 비밀번호 찾기'),
      body: ScreenBody(children: [
        const SizedBox(height: 20),
        choice('아이디 찾기', '이름과 가입한 이메일로 찾습니다.', Routes.findId),
        choice('비밀번호 찾기', '이름과 아이디를 확인한 뒤 새 비밀번호를 만듭니다.', Routes.findPw),
      ]),
      bottomNavigationBar: FootBar(alignEnd: true, children: [
        PncButton('로그인화면', kind: BtnKind.ghost, onPressed: () => _toLogin(context)),
      ]),
    );
  }
}

void _toLogin(BuildContext context) {
  Navigator.of(context).pushNamedAndRemoveUntil(
    Routes.login,
    (r) => r.settings.name == Routes.landing,
  );
}

// =====================================================================================
// 아이디 찾기: 이름 + 이메일 → 코드 보내기 → 코드 확인 → 확인(아이디 조회) (웹 find-id.html)
// =====================================================================================
class FindIdScreen extends StatefulWidget {
  const FindIdScreen({super.key});

  @override
  State<FindIdScreen> createState() => _FindIdScreenState();
}

class _FindIdScreenState extends State<FindIdScreen> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _code = TextEditingController();
  String? _sentEmail;
  String? _token;
  String? _sendInfo;
  String? _devCode;
  FieldNote? _codeNote;
  bool _sending = false;

  // 결과 화면
  Map<String, dynamic>? _found;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _code.dispose();
    super.dispose();
  }

  /// 코드를 받은 뒤 이름/이메일을 바꾸면 확인 상태를 무효로
  void _resetVerification() {
    setState(() {
      _token = null;
      _codeNote = null;
    });
  }

  void _resetAll() {
    _name.clear();
    _email.clear();
    _code.clear();
    setState(() {
      _sentEmail = null;
      _token = null;
      _codeNote = null;
      _sendInfo = null;
      _devCode = null;
    });
  }

  Future<void> _sendCode() async {
    final name = _name.text.trim();
    final email = _email.text.trim();
    if (name.isEmpty || email.isEmpty) {
      await showMessage(context, '이름과 이메일을 입력하세요.');
      return;
    }
    final emailError = EmailField.check(email);
    if (emailError != null) {
      await showMessage(context, emailError);
      return;
    }
    setState(() => _sending = true);
    try {
      final d = asMap(await Api.post('/auth/find/id/code', {'name': name, 'email': email}));
      var info = '${asStr(d['target'])} (으)로 코드를 보냈습니다. ${asInt(d['validMinutes'])}분 안에 입력하세요.';
      if (!asBool(d['mailSent'])) info += ' (메일 서버가 설정되지 않아 실제 메일은 발송되지 않았습니다)';
      final dev = asText(d['devCode']);
      setState(() {
        _sentEmail = email.toLowerCase();
        _token = null;
        _codeNote = null;
        _sendInfo = info;
        _devCode = dev == null ? null : '개발 모드 코드: $dev';
      });
    } catch (e) {
      if (mounted) await showMessage(context, errorText(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _checkCode() async {
    final code = _code.text.trim();
    if (_sentEmail == null) {
      setState(() => _codeNote = FieldNote.err('먼저 코드 보내기를 눌러 주세요.'));
      return;
    }
    if (code.isEmpty) {
      setState(() => _codeNote = FieldNote.err('코드를 입력하세요.'));
      return;
    }
    try {
      final d = asMap(await Api.post('/auth/find/id/verify', {'email': _sentEmail, 'code': code}));
      final ok = asBool(d['verified']);
      setState(() {
        _token = ok ? asStr(d['verifyToken']) : null;
        _codeNote = ok ? FieldNote.good('확인되었습니다.') : FieldNote.err('일치하지 않습니다. 이메일을 확인하세요');
      });
    } catch (e) {
      setState(() {
        _token = null;
        _codeNote = FieldNote.err(errorText(e));
      });
    }
  }

  Future<void> _fail() async {
    await showMessage(context, '정보가 일치하지 않습니다. 다시 작성해주세요');
    _resetAll();
  }

  /// 오른쪽 아래 확인: "확인되었습니다" 상태일 때만 아이디 조회 화면으로
  Future<void> _submit() async {
    final email = _email.text.trim().toLowerCase();
    final verified = _token != null && (_codeNote?.ok ?? false);
    if (!verified || email != _sentEmail) {
      await _fail();
      return;
    }
    try {
      final d = asMap(await Api.post('/auth/find/id', {
        'name': _name.text.trim(),
        'email': email,
        'verifyToken': _token,
      }));
      setState(() => _found = d);
    } catch (_) {
      if (mounted) await _fail();
    }
  }

  @override
  Widget build(BuildContext context) {
    final found = _found;
    if (found != null) {
      return Scaffold(
        appBar: pncAppBar(context, '아이디 조회'),
        body: ScreenBody(children: [
          const SizedBox(height: 30),
          Text('${asStr(found['name'])} 님의 아이디', textAlign: TextAlign.center, style: const TextStyle(color: C.muted)),
          const SizedBox(height: 10),
          Text(asStr(found['userId']) ?? '',
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w900)),
          if (asText(found['joinedAt']) != null)
            Hint('가입일 ${asStr(found['joinedAt'])}', center: true),
        ]),
        bottomNavigationBar: FootBar(children: [
          PncButton('비밀번호 찾기', kind: BtnKind.ghost,
              onPressed: () => Navigator.of(context).pushReplacementNamed(Routes.findPw)),
          PncButton('로그인화면', onPressed: () => _toLogin(context)),
        ]),
      );
    }
    return Scaffold(
      appBar: pncAppBar(context, '아이디 찾기'),
      body: ScreenBody(children: [
        Field(
          label: '이름',
          child: TextField(controller: _name, onChanged: (_) => _resetVerification()),
        ),
        Field(
          label: '이메일',
          trailing: PncButton(_sentEmail == null ? '코드 보내기' : '다시 보내기',
              kind: BtnKind.ghost, busy: _sending, onPressed: _sendCode),
          child: EmailField(controller: _email, onChanged: _resetVerification),
        ),
        if (_sendInfo != null) Padding(padding: const EdgeInsets.only(bottom: 4), child: Hint(_sendInfo!)),
        if (_devCode != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: DevCodeBox(_devCode)),
        Field(
          label: '코드',
          note: _codeNote,
          trailing: PncButton('확인', kind: BtnKind.ghost, onPressed: _checkCode),
          child: TextField(
            controller: _code,
            keyboardType: TextInputType.number,
            maxLength: 6,
            decoration: const InputDecoration(counterText: ''),
            onSubmitted: (_) => _checkCode(),
          ),
        ),
      ]),
      bottomNavigationBar: FootBar(alignEnd: true, children: [
        PncButton('확인', onPressed: _submit),
      ]),
    );
  }
}

// =====================================================================================
// 비밀번호 찾기: 이름 + 아이디 확인 → 가입 이메일 코드 확인 → 새 비밀번호 생성 (웹 find-pw.html)
// =====================================================================================
class FindPwScreen extends StatefulWidget {
  const FindPwScreen({super.key});

  @override
  State<FindPwScreen> createState() => _FindPwScreenState();
}

enum _PwStep { identify, verify, create }

class _FindPwScreenState extends State<FindPwScreen> {
  final _name = TextEditingController();
  final _userId = TextEditingController();
  final _code = TextEditingController();
  final _newPw = TextEditingController();
  final _newPw2 = TextEditingController();
  _PwStep _step = _PwStep.identify;
  String? _who;
  String? _whoId;
  String? _token;
  String? _checkedPw;
  String? _lead;
  String? _devCode;
  FieldNote? _codeNote;
  FieldNote? _pwNote;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_name, _userId, _code, _newPw, _newPw2]) {
      c.dispose();
    }
    super.dispose();
  }

  void _resetIdentify() {
    _name.clear();
    _userId.clear();
    setState(() {
      _who = null;
      _whoId = null;
      _token = null;
      _checkedPw = null;
    });
  }

  void _resetNew() {
    _newPw.clear();
    _newPw2.clear();
    setState(() {
      _checkedPw = null;
      _pwNote = null;
    });
  }

  void _renderSent(Map<String, dynamic> d) {
    var lead = '가입할 때 등록한 이메일 ${asStr(d['target'])} (으)로 코드를 보냈습니다. ${asInt(d['validMinutes'])}분 안에 입력하세요.';
    if (!asBool(d['mailSent'])) lead += ' (메일 서버가 설정되지 않아 실제 메일은 발송되지 않았습니다)';
    final dev = asText(d['devCode']);
    _lead = lead;
    _devCode = dev == null ? null : '개발 모드 코드: $dev';
  }

  Future<Map<String, dynamic>> _requestCode(String name, String userId) async =>
      asMap(await Api.post('/auth/find/pw/code', {'name': name, 'userId': userId}));

  // 1단계: 이름 + 아이디를 DB 와 대조
  Future<void> _identify() async {
    final name = _name.text.trim();
    final userId = _userId.text.trim();
    if (name.isEmpty || userId.isEmpty) {
      await showMessage(context, '이름과 아이디를 입력하세요.');
      return;
    }
    setState(() => _busy = true);
    try {
      final d = await _requestCode(name, userId);
      _code.clear();
      setState(() {
        _who = name;
        _whoId = userId;
        _token = null;
        _codeNote = null;
        _renderSent(d);
        _step = _PwStep.verify;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.code == 'NOT_MATCHED_ACCOUNT') {
        await showMessage(context, '정보가 일치하지 않습니다. 다시 작성해주세요');
        _resetIdentify();
      } else {
        await showMessage(context, e.message);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // 2단계: 코드 확인
  Future<void> _checkCode() async {
    final code = _code.text.trim();
    if (code.isEmpty) {
      setState(() => _codeNote = FieldNote.err('코드를 입력하세요.'));
      return;
    }
    try {
      final d = asMap(await Api.post('/auth/find/pw/verify', {'userId': _whoId, 'code': code}));
      final ok = asBool(d['verified']);
      setState(() {
        _token = ok ? asStr(d['verifyToken']) : null;
        _codeNote = ok ? FieldNote.good('확인되었습니다.') : FieldNote.err('일치하지 않습니다. 이메일을 확인하세요');
      });
    } catch (e) {
      setState(() => _codeNote = FieldNote.err(errorText(e)));
    }
  }

  Future<void> _verifyNext() async {
    if (_token == null) {
      await showMessage(context, '코드 확인을 먼저 해주세요.');
      return;
    }
    _resetNew();
    setState(() => _step = _PwStep.create);
  }

  Future<void> _resend() async {
    try {
      final d = await _requestCode(_who ?? '', _whoId ?? '');
      _code.clear();
      setState(() {
        _token = null;
        _codeNote = null;
        _renderSent(d);
      });
      if (mounted) toast(context, '코드를 다시 보냈습니다.');
    } catch (e) {
      if (mounted) await showMessage(context, errorText(e));
    }
  }

  // 3단계: 중복확인 (규칙 + 지금 비밀번호와 같은지)
  Future<void> _checkPw() async {
    final pw = _newPw.text;
    if (pw.isEmpty) {
      setState(() => _pwNote = FieldNote.err('새 비밀번호를 입력하세요.'));
      return;
    }
    try {
      final d = asMap(await Api.post('/auth/password/check', {'verifyToken': _token, 'newPassword': pw}));
      final usable = asBool(d['usable']);
      setState(() {
        _checkedPw = usable ? pw : null;
        _pwNote = FieldNote(asStr(d['message']) ?? '', ok: usable);
      });
    } on ApiException catch (e) {
      _checkedPw = null;
      if (e.code == 'VERIFY_REQUIRED') {
        await _expired(e.message);
        return;
      }
      setState(() => _pwNote = FieldNote.err(e.message));
    }
  }

  Future<void> _expired(String text) async {
    await showMessage(context, text);
    _resetIdentify();
    setState(() => _step = _PwStep.identify);
  }

  Future<void> _createPw() async {
    final pw = _newPw.text;
    final pw2 = _newPw2.text;
    if (pw.isEmpty || pw != pw2) {
      await showMessage(context, '일치하지 않습니다. 다시 작성해주세요');
      _resetNew();
      return;
    }
    if (_checkedPw != pw) {
      await showMessage(context, '새 비밀번호의 중복확인을 먼저 해주세요.');
      return;
    }
    setState(() => _busy = true);
    try {
      await Api.post('/auth/password/reset', {'verifyToken': _token, 'newPassword': pw, 'newPasswordConfirm': pw2});
      if (!mounted) return;
      await showMessage(context, '성공적으로 비밀번호가 생성되었습니다.');
      if (mounted) _toLogin(context);
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.code == 'VERIFY_REQUIRED') {
        await _expired(e.message);
      } else if (e.code == 'PASSWORD_MISMATCH') {
        await showMessage(context, '일치하지 않습니다. 다시 작성해주세요');
        _resetNew();
      } else {
        await showMessage(context, e.message);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _back() async {
    switch (_step) {
      case _PwStep.identify:
        Navigator.of(context).pop();
      case _PwStep.verify:
        setState(() => _step = _PwStep.identify);
      case _PwStep.create:
        if (await showConfirm(context, '비밀번호 만들기를 그만두고 처음 단계로 돌아갈까요?', ok: '돌아가기', cancel: '계속 작성')) {
          _resetIdentify();
          setState(() => _step = _PwStep.identify);
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final (Widget body, Widget foot) = switch (_step) {
      _PwStep.identify => (
          ScreenBody(children: [
            Field(label: '이름', child: TextField(controller: _name)),
            Field(
              label: '아이디',
              child: TextField(controller: _userId, autocorrect: false, onSubmitted: (_) => _identify()),
            ),
          ]),
          FootBar(alignEnd: true, children: [PncButton('비밀번호 찾기', busy: _busy, onPressed: _identify)]),
        ),
      _PwStep.verify => (
          ScreenBody(children: [
            if (_lead != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(_lead!, style: const TextStyle(color: C.muted, fontSize: 15)),
              ),
            if (_devCode != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: DevCodeBox(_devCode)),
            Field(
              label: '코드',
              note: _codeNote,
              trailing: PncButton('확인', kind: BtnKind.ghost, onPressed: _checkCode),
              child: TextField(
                controller: _code,
                keyboardType: TextInputType.number,
                maxLength: 6,
                decoration: const InputDecoration(counterText: ''),
                onSubmitted: (_) => _checkCode(),
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(onPressed: _resend, child: const Text('코드 다시 보내기')),
            ),
          ]),
          FootBar(alignEnd: true, children: [PncButton('다음', onPressed: _verifyNext)]),
        ),
      _PwStep.create => (
          ScreenBody(children: [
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
            Field(label: '비밀번호 확인', child: TextField(controller: _newPw2, obscureText: true)),
          ]),
          FootBar(alignEnd: true, children: [PncButton('새 비밀번호 생성', busy: _busy, onPressed: _createPw)]),
        ),
    };
    return PopScope(
      canPop: _step == _PwStep.identify,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        appBar: pncAppBar(context, _step == _PwStep.create ? '새 비밀번호 생성' : '비밀번호 찾기', onBack: _back),
        body: body,
        bottomNavigationBar: foot,
      ),
    );
  }
}
