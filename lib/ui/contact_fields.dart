import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme.dart';
import 'widgets.dart';

// ===========================================================================
// 전화번호: 숫자만 치면 하이픈(-)이 자동으로 들어감  01012345678 -> 010-1234-5678
// ===========================================================================

/// 전화번호 입력 칸에 붙이는 자동 하이픈 (서버는 숫자만 남겨 저장하므로 하이픈이 있어도 됨)
class PhoneNumberFormatter extends TextInputFormatter {
  /// 숫자만 -> 하이픈 넣은 모양
  ///  휴대폰 010-1234-5678 / 011-123-4567 / 서울 02-123-4567, 02-1234-5678 / 그 밖의 지역 031-123-4567
  static String format(String raw) {
    var d = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (d.startsWith('02')) {
      if (d.length > 10) d = d.substring(0, 10);
      if (d.length <= 2) return d;
      if (d.length <= 5) return '${d.substring(0, 2)}-${d.substring(2)}';
      if (d.length <= 9) return '${d.substring(0, 2)}-${d.substring(2, 5)}-${d.substring(5)}';
      return '${d.substring(0, 2)}-${d.substring(2, 6)}-${d.substring(6)}';
    }
    if (d.length > 11) d = d.substring(0, 11);
    if (d.length <= 3) return d;
    if (d.length <= 7) return '${d.substring(0, 3)}-${d.substring(3)}';
    // 10자리(011-123-4567, 031-123-4567)는 3-3-4, 나머지는 3-4-4 (010 은 입력 중에도 3-4-…)
    if (d.length == 10 && !d.startsWith('010')) return '${d.substring(0, 3)}-${d.substring(3, 6)}-${d.substring(6)}';
    return '${d.substring(0, 3)}-${d.substring(3, 7)}-${d.substring(7)}';
  }

  /// 형식 확인: 숫자 9~11자리 (비었으면 null 이 아니라 안내 문구)
  static String? check(String value) {
    final d = value.replaceAll(RegExp(r'[^0-9]'), '');
    if (d.isEmpty) return '전화번호를 입력하세요.';
    if (d.length < 9 || d.length > 11 || !d.startsWith('0')) return '전화번호를 확인하세요. (예: 010-1234-5678)';
    return null;
  }

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final text = format(newValue.text);
    // 커서 자리: 커서 앞 숫자 개수가 같은 곳으로 (가운데를 고쳐도 커서가 끝으로 튀지 않게)
    final end = newValue.selection.end.clamp(0, newValue.text.length);
    final digitsBefore = newValue.text.substring(0, end).replaceAll(RegExp(r'[^0-9]'), '').length;
    var pos = 0, seen = 0;
    while (pos < text.length && seen < digitsBefore) {
      if (RegExp(r'[0-9]').hasMatch(text[pos])) seen++;
      pos++;
    }
    return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: pos));
  }
}

/// 전화번호 입력 칸 (자동 하이픈 + 숫자 키패드)
class PhoneField extends StatelessWidget {
  const PhoneField({super.key, required this.controller, this.onChanged});

  final TextEditingController controller;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      keyboardType: TextInputType.phone,
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9\-]')), PhoneNumberFormatter()],
      decoration: const InputDecoration(hintText: '010-1234-5678'),
      onChanged: onChanged,
    );
  }
}

// ===========================================================================
// 이메일: 아이디 @ 도메인 + 도메인 목록 (직접입력 / naver.com / hanmail.net …)
// ===========================================================================

class EmailField extends StatefulWidget {
  const EmailField({super.key, required this.controller, this.onChanged});

  /// "아이디@도메인" 을 붙인 값이 들어감 (서버에는 예전과 같은 모양으로 저장)
  final TextEditingController controller;
  final VoidCallback? onChanged;

  static const direct = '직접입력';

  /// 도메인 목록 (사진의 회원가입 양식과 같은 순서)
  static const domains = [
    'naver.com', 'hanmail.net', 'nate.com', 'gmail.com', 'daum.net', 'hotmail.com', 'lycos.co.kr', 'korea.com',
    'empal.com', 'dreamwiz.com', 'yahoo.com', 'ymail.com', 'live.com', 'aol.com', 'msn.com', 'me.com', 'icloud.com',
    'rocketmail.com',
  ];

  static final _idPattern = RegExp(r'^[A-Za-z0-9._%+\-]+$');
  static final _domainPattern = RegExp(r'^[A-Za-z0-9](?:[A-Za-z0-9\-]*[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9\-]*[A-Za-z0-9])?)+$');

  /// "abc@gmail.com" -> (abc, gmail.com)
  static (String, String) split(String value) {
    final v = value.trim();
    final at = v.lastIndexOf('@');
    if (at < 0) return (v, '');
    return (v.substring(0, at), v.substring(at + 1));
  }

  /// 형식 확인: 맞으면 null, 아니면 안내 문구
  static String? check(String value) {
    final (id, domain) = split(value);
    if (id.isEmpty && domain.isEmpty) return '이메일을 입력하세요.';
    if (id.isEmpty || !_idPattern.hasMatch(id)) return '이메일 아이디(@ 앞)를 확인하세요. (영문·숫자·. _ - 만)';
    if (domain.isEmpty) return '이메일 도메인을 고르거나 직접 입력하세요. (예: naver.com)';
    if (!_domainPattern.hasMatch(domain)) return '이메일 도메인(@ 뒤)을 확인하세요. (예: naver.com)';
    return null;
  }

  @override
  State<EmailField> createState() => _EmailFieldState();
}

class _EmailFieldState extends State<EmailField> {
  final _id = TextEditingController();
  final _domain = TextEditingController();
  final _domainFocus = FocusNode();
  String _choice = EmailField.direct;

  @override
  void initState() {
    super.initState();
    _fromParent();
    widget.controller.addListener(_fromParent);
  }

  @override
  void didUpdateWidget(EmailField old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_fromParent);
      widget.controller.addListener(_fromParent);
      _fromParent();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_fromParent);
    _id.dispose();
    _domain.dispose();
    _domainFocus.dispose();
    super.dispose();
  }

  String get _joined {
    final id = _id.text.trim(), domain = _domain.text.trim();
    return id.isEmpty && domain.isEmpty ? '' : '$id@$domain';
  }

  /// 저장된 이메일을 불러오면 아이디 / 도메인으로 나눔. 목록에 있는 도메인이면 목록에서 골라 둠
  void _fromParent() {
    final v = widget.controller.text.trim();
    if (v == _joined) return;
    final (id, domain) = EmailField.split(v);
    _id.text = id;
    _setDomain(domain);
  }

  void _setDomain(String domain) {
    final d = domain.trim().toLowerCase();
    _domain.text = d;
    final choice = EmailField.domains.contains(d) ? d : EmailField.direct;
    if (choice != _choice) setState(() => _choice = choice);
  }

  void _toParent() {
    final v = _joined;
    if (widget.controller.text != v) widget.controller.text = v;
    widget.onChanged?.call();
  }

  /// 아이디 칸에 "abc@gmail.com" 을 통째로 치거나 붙여 넣으면 @ 뒤는 도메인 칸으로
  void _onIdChanged(String v) {
    if (v.contains('@')) {
      final (id, domain) = EmailField.split(v);
      _id.value = TextEditingValue(text: id, selection: TextSelection.collapsed(offset: id.length));
      if (domain.isNotEmpty) {
        _setDomain(domain);
      } else {
        _domainFocus.requestFocus();
      }
    }
    _toParent();
  }

  void _onChoice(String? v) {
    if (v == null) return;
    setState(() => _choice = v);
    if (v == EmailField.direct) {
      _domain.clear();
      _domainFocus.requestFocus();
    } else {
      _domain.text = v;
    }
    _toParent();
  }

  @override
  Widget build(BuildContext context) {
    final picked = _choice != EmailField.direct;
    final noSpace = FilteringTextInputFormatter.deny(RegExp(r'\s'));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: TextField(
            controller: _id,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            textInputAction: TextInputAction.next,
            inputFormatters: [noSpace],
            decoration: const InputDecoration(hintText: '아이디'),
            onChanged: _onIdChanged,
            onSubmitted: (_) {
              if (!picked) _domainFocus.requestFocus();
            },
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 6, vertical: 13),
          child: Text('@', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: C.muted)),
        ),
        Expanded(
          child: TextField(
            controller: _domain,
            focusNode: _domainFocus,
            // 목록에서 고른 도메인은 고칠 수 없게 (바꾸려면 목록에서 '직접입력')
            readOnly: picked,
            keyboardType: TextInputType.url,
            autocorrect: false,
            inputFormatters: [noSpace, FilteringTextInputFormatter.deny('@')],
            style: picked ? const TextStyle(color: C.muted) : null,
            decoration: InputDecoration(hintText: picked ? null : '직접 입력', filled: picked, fillColor: C.concrete),
            onChanged: (_) => _toParent(),
          ),
        ),
      ]),
      const SizedBox(height: 8),
      PncDropdown<String>(
        value: _choice,
        items: [
          const DropdownMenuItem(value: EmailField.direct, child: Text(EmailField.direct)),
          for (final d in EmailField.domains) DropdownMenuItem(value: d, child: Text(d)),
        ],
        onChanged: _onChoice,
      ),
    ]);
  }
}
