import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme.dart';

/// 차량 번호 입력: 앞 숫자(12) / 한글(가) / 뒤 숫자(3456) 세 칸
///
/// [controller] 에는 세 칸을 붙인 값("12가3456")이 들어갑니다. 서버·DB 에는 예전과 같은 모양으로 저장되고,
/// 저장된 값을 불러와 controller 에 넣으면 세 칸으로 나눠 보여 줍니다.
class CarNumberField extends StatefulWidget {
  const CarNumberField({super.key, required this.controller, this.onChanged});

  final TextEditingController controller;
  final VoidCallback? onChanged;

  /// 앞 숫자: 2~3자리 (예전 지역 번호판 "서울12" 처럼 저장된 값도 그대로 인정)
  static final numberPattern = RegExp(r'^([가-힣]{2})?\d{2,3}$');

  /// 한글: 완성된 글자 1자 (가, 나, 허, 배 …)
  static final hangulPattern = RegExp(r'^[가-힣]$');

  /// 뒤 숫자: 4자리
  static final backPattern = RegExp(r'^\d{4}$');

  /// "12가3456", "12 가 3456", "서울12가3456" -> (앞 숫자, 한글, 뒤 숫자). 모양이 다르면 (전체, '', '')
  static (String, String, String) split(String value) {
    final v = value.replaceAll(RegExp(r'\s+'), '');
    if (v.isEmpty) return ('', '', '');
    // 가운데는 입력 중인 자음·모음(ㄱ, ㅏ)도 그 칸 값으로 봄 -> 안내 문구가 가운데 칸을 가리키도록
    final m = RegExp(r'^((?:[가-힣]{2})?\d{0,3})([ㄱ-ㅎㅏ-ㅣ가-힣]?)(\d{0,4})$').firstMatch(v);
    if (m != null) return (m.group(1)!, m.group(2)!, m.group(3)!);
    return (v, '', '');
  }

  /// 세 칸 모두 비었으면 null, 아니면 형식 오류 문구 (맞으면 null)
  static String? check(String value) {
    final (number, hangul, back) = split(value);
    if (number.isEmpty && hangul.isEmpty && back.isEmpty) return null;
    if (!numberPattern.hasMatch(number)) return '차량 번호 첫 칸에 앞 숫자 2~3자리를 입력하세요. (예: 12, 123)';
    if (!hangulPattern.hasMatch(hangul)) return '차량 번호 가운데 칸에 한글 한 글자를 입력하세요. (예: 가)';
    if (!backPattern.hasMatch(back)) return '차량 번호 마지막 칸에 뒤 숫자 4자리를 입력하세요. (예: 3456)';
    return null;
  }

  @override
  State<CarNumberField> createState() => _CarNumberFieldState();
}

class _CarNumberFieldState extends State<CarNumberField> {
  final _number = TextEditingController();
  final _hangul = TextEditingController();
  final _back = TextEditingController();
  final _hangulFocus = FocusNode();
  final _backFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _fromParent();
    widget.controller.addListener(_fromParent);
  }

  @override
  void didUpdateWidget(CarNumberField old) {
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
    for (final c in [_number, _hangul, _back]) {
      c.dispose();
    }
    _hangulFocus.dispose();
    _backFocus.dispose();
    super.dispose();
  }

  String get _joined => '${_number.text.trim()}${_hangul.text.trim()}${_back.text.trim()}';

  /// 저장된 값을 불러와 controller 가 바뀌면 세 칸으로 나눔 (세 칸에서 입력해 바뀐 경우는 그대로)
  void _fromParent() {
    final v = widget.controller.text;
    if (v.replaceAll(' ', '') == _joined) return;
    final (number, hangul, back) = CarNumberField.split(v);
    _number.text = number;
    _hangul.text = hangul;
    _back.text = back;
  }

  void _toParent() {
    final v = _joined;
    if (widget.controller.text != v) widget.controller.text = v;
    widget.onChanged?.call();
  }

  InputDecoration _box(String hint) => InputDecoration(
        hintText: hint,
        counterText: '',
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
      );

  @override
  Widget build(BuildContext context) {
    const center = TextAlign.center;
    const style = TextStyle(fontSize: 16, fontWeight: FontWeight.w700);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // 1) 앞 숫자 2~3자리 - 3자리를 다 쓰면 한글 칸으로
        Expanded(
          flex: 3,
          child: TextField(
            controller: _number,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.next,
            textAlign: center,
            style: style,
            maxLength: 3,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: _box('12'),
            onChanged: (v) {
              _toParent();
              if (v.length == 3) _hangulFocus.requestFocus();
            },
            onSubmitted: (_) => _hangulFocus.requestFocus(),
          ),
        ),
        const SizedBox(width: 8),
        // 2) 한글 한 글자 - 한글 입력 중(조합 중)에는 칸을 옮기지 않음
        Expanded(
          flex: 2,
          child: TextField(
            controller: _hangul,
            focusNode: _hangulFocus,
            keyboardType: TextInputType.text,
            textInputAction: TextInputAction.next,
            textAlign: center,
            style: style,
            maxLength: 1,
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[ㄱ-ㅎㅏ-ㅣ가-힣]'))],
            decoration: _box('가'),
            onChanged: (_) => _toParent(),
            onSubmitted: (_) => _backFocus.requestFocus(),
          ),
        ),
        const SizedBox(width: 8),
        // 3) 뒤 숫자 4자리
        Expanded(
          flex: 4,
          child: TextField(
            controller: _back,
            focusNode: _backFocus,
            keyboardType: TextInputType.number,
            textAlign: center,
            style: style,
            maxLength: 4,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: _box('3456'),
            onChanged: (_) => _toParent(),
          ),
        ),
      ]),
      const Padding(
        padding: EdgeInsets.only(top: 4),
        child: Text('예: 12 / 가 / 3456  (앞 숫자 / 한글 / 뒤 숫자)', style: TextStyle(fontSize: 12, color: C.muted)),
      ),
    ]);
  }
}
