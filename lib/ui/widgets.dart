import 'package:flutter/material.dart';

import '../core/api.dart';
import 'theme.dart';

// =====================================================================================
// 버튼 (웹의 .btn-sign / .btn-ghost / .btn-danger)
// =====================================================================================
enum BtnKind { sign, ghost, danger, dark }

class PncButton extends StatelessWidget {
  const PncButton(
    this.label, {
    super.key,
    required this.onPressed,
    this.kind = BtnKind.sign,
    this.small = false,
    this.expand = false,
    this.busy = false,
    this.icon,
  });

  final String label;
  final VoidCallback? onPressed;
  final BtnKind kind;
  final bool small;
  final bool expand;
  final bool busy;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final (Color bg, Color fg, Color? side) = switch (kind) {
      BtnKind.sign => (C.sign, Colors.white, null),
      BtnKind.ghost => (C.surface, C.asphalt, C.line),
      BtnKind.danger => (C.surface, C.signal, C.signal),
      BtnKind.dark => (C.asphalt, Colors.white, null),
    };
    final style = ButtonStyle(
      backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? bg.withValues(alpha: 0.5) : bg),
      foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? fg.withValues(alpha: 0.6) : fg),
      overlayColor: WidgetStatePropertyAll(fg.withValues(alpha: 0.08)),
      elevation: const WidgetStatePropertyAll(0),
      minimumSize: WidgetStatePropertyAll(Size(expand ? double.infinity : 0, small ? 40 : 48)),
      padding: WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: small ? 12 : 16, vertical: small ? 8 : 10)),
      shape: WidgetStatePropertyAll(RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: side == null ? BorderSide.none : BorderSide(color: side, width: 1.5),
      )),
      textStyle: WidgetStatePropertyAll(
          TextStyle(fontWeight: FontWeight.w700, fontSize: small ? 14 : 15)),
    );
    final child = busy
        ? SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2.2, color: fg),
          )
        : icon == null
            ? Text(label, textAlign: TextAlign.center)
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [Icon(icon, size: 18), const SizedBox(width: 6), Text(label)],
              );
    return TextButton(onPressed: busy ? null : onPressed, style: style, child: child);
  }
}

// =====================================================================================
// 상단 막대 (웹의 .appbar: ← 뒤로 + 제목)
// =====================================================================================
PreferredSizeWidget pncAppBar(
  BuildContext context,
  String title, {
  VoidCallback? onBack,
  bool showBack = true,
  List<Widget>? actions,
  Widget? leading,
}) {
  return AppBar(
    automaticallyImplyLeading: false,
    titleSpacing: showBack || leading != null ? 0 : 16,
    leading: leading ??
        (showBack
            ? IconButton(
                tooltip: '뒤로',
                icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 22),
                onPressed: onBack ?? () => Navigator.of(context).maybePop(),
              )
            : null),
    title: Text(title),
    actions: actions,
  );
}

// =====================================================================================
// 입력 칸
// =====================================================================================
/// 입력창 아래 안내 문구 (ok: 초록, err: 빨강)
class FieldNote {
  const FieldNote(this.text, {this.ok = false});

  final String text;
  final bool ok;

  static FieldNote? err(String text) => FieldNote(text);
  static FieldNote? good(String text) => FieldNote(text, ok: true);
}

class NoteText extends StatelessWidget {
  const NoteText(this.note, {super.key});

  final FieldNote? note;

  @override
  Widget build(BuildContext context) {
    final n = note;
    if (n == null || n.text.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        n.text,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: n.ok ? C.go : C.signal,
        ),
      ),
    );
  }
}

class Hint extends StatelessWidget {
  const Hint(this.text, {super.key, this.center = false, this.color});

  final String text;
  final bool center;
  final Color? color;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(
          text,
          textAlign: center ? TextAlign.center : TextAlign.start,
          style: TextStyle(fontSize: 13, color: color ?? C.muted, height: 1.4),
        ),
      );
}

/// 라벨 + 입력 + 안내
class Field extends StatelessWidget {
  const Field({
    super.key,
    required this.label,
    required this.child,
    this.optional = false,
    this.hint,
    this.note,
    this.trailing,
  });

  final String label;
  final Widget child;
  final bool optional;
  final String? hint;
  final FieldNote? note;

  /// 입력창 오른쪽 버튼 (코드 보내기, 중복확인 등)
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text.rich(TextSpan(children: [
              TextSpan(
                  text: label,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: C.asphalt)),
              if (optional)
                const TextSpan(text: ' (선택)', style: TextStyle(fontSize: 13, color: C.muted)),
            ])),
          ),
          if (trailing == null)
            child
          else
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: child),
              const SizedBox(width: 8),
              trailing!,
            ]),
          if (hint != null) Hint(hint!),
          NoteText(note),
        ],
      ),
    );
  }
}

/// 선택 목록 (웹의 <select>)
class PncDropdown<T> extends StatelessWidget {
  const PncDropdown({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
    this.hint,
    this.revision,
  });

  /// 값을 같은 값으로 되돌려야 할 때(예: "+ 결제수단 추가" 선택 후) 바꾸면 다시 그림
  final Object? revision;

  final T? value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?>? onChanged;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final has = value != null && items.any((i) => i.value == value);
    return DropdownButtonFormField<T>(
      key: ValueKey('${items.length}:$value:$revision'),
      initialValue: has ? value : null,
      items: items,
      isExpanded: true,
      onChanged: onChanged,
      hint: hint == null ? null : Text(hint!),
      decoration: const InputDecoration(),
      borderRadius: BorderRadius.circular(8),
    );
  }
}

// =====================================================================================
// 메시지 창 / 알림
// =====================================================================================
/// 기획안의 "메세지 창": [확인]을 누르면 닫힘
Future<void> showMessage(BuildContext context, String text) async {
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      content: Text(text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, height: 1.5)),
      actions: [
        PncButton('확인', small: true, onPressed: () => Navigator.of(ctx).pop()),
      ],
    ),
  );
}

/// 확인/취소 메시지 창: 확인이면 true
Future<bool> showConfirm(
  BuildContext context,
  String text, {
  String ok = '확인',
  String cancel = '취소',
  bool danger = false,
}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      content: Text(text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, height: 1.5)),
      actions: [
        PncButton(cancel, small: true, kind: BtnKind.ghost, onPressed: () => Navigator.of(ctx).pop(false)),
        PncButton(ok,
            small: true,
            kind: danger ? BtnKind.danger : BtnKind.sign,
            onPressed: () => Navigator.of(ctx).pop(true)),
      ],
    ),
  );
  return r ?? false;
}

/// 화면 아래 잠깐 뜨는 알림 (웹의 toast)
void toast(BuildContext context, String text, {bool error = false}) {
  final m = ScaffoldMessenger.maybeOf(context);
  if (m == null) return;
  m
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(text),
      backgroundColor: error ? C.signal : C.asphalt,
      duration: const Duration(milliseconds: 3200),
    ));
}

/// 오류를 사람이 읽을 문장으로
String errorText(Object e) => e is ApiException ? e.message : '오류가 발생했습니다: $e';

// =====================================================================================
// 화면 조각
// =====================================================================================
/// 화면 아래 고정 버튼 줄 (웹의 .screen-foot)
class FootBar extends StatelessWidget {
  const FootBar({super.key, required this.children, this.alignEnd = false});

  final List<Widget> children;
  final bool alignEnd;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: C.surface,
        border: Border(top: BorderSide(color: C.line)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Row(
            mainAxisAlignment: alignEnd ? MainAxisAlignment.end : MainAxisAlignment.start,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) const SizedBox(width: 10),
                alignEnd ? children[i] : Expanded(child: children[i]),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 흰 카드 (설정 화면 등)
class PncCard extends StatelessWidget {
  const PncCard({super.key, this.title, required this.children, this.padding});

  final String? title;
  final List<Widget> children;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: padding ?? const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: C.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: C.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(title!, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            ),
          ...children,
        ],
      ),
    );
  }
}

/// 작은 표시 (웹의 .badge)
class PncTag extends StatelessWidget {
  const PncTag(this.text, {super.key, this.bg = C.concrete, this.fg = C.asphalt});

  final String text;
  final Color bg;
  final Color fg;

  factory PncTag.sign(String t) => PncTag(t, bg: C.sign, fg: Colors.white);
  factory PncTag.ok(String t) => PncTag(t, bg: C.goTint, fg: C.go);
  factory PncTag.warn(String t) => PncTag(t, bg: C.signalTint, fg: C.signal);

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(4)),
        child: Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: fg)),
      );
}

/// 결과 표시 (정산 완료 / 예약 실패 / 카드 등록 결과 …): 파란 P 또는 빨간 !
class ResultBox extends StatelessWidget {
  const ResultBox({super.key, required this.ok, required this.title, this.reason});

  final bool ok;
  final String title;
  final String? reason;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Column(
        children: [
          Container(
            width: 72,
            height: 72,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: ok ? C.sign : C.signal,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: [BoxShadow(color: ok ? C.sign : C.signal, spreadRadius: 3)],
            ),
            child: Text(ok ? 'P' : '!',
                style: const TextStyle(color: Colors.white, fontSize: 44, fontWeight: FontWeight.w900, height: 1)),
          ),
          const SizedBox(height: 18),
          Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
          if (reason != null && reason!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(reason!, textAlign: TextAlign.center, style: const TextStyle(color: C.muted, fontSize: 15, height: 1.5)),
          ],
        ],
      ),
    );
  }
}

/// 개발 모드 인증코드 표시 (메일·문자 발송이 없어서 코드를 화면에 보여줌)
class DevCodeBox extends StatelessWidget {
  const DevCodeBox(this.text, {super.key});

  final String? text;

  @override
  Widget build(BuildContext context) {
    final t = text;
    if (t == null || t.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF6D6),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: C.paint),
      ),
      child: Text(t, style: const TextStyle(fontWeight: FontWeight.w800, letterSpacing: 0.5)),
    );
  }
}

/// 화면 본문 공통 여백 + 스크롤
class ScreenBody extends StatelessWidget {
  const ScreenBody({super.key, required this.children, this.lead});

  final List<Widget> children;
  final String? lead;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        if (lead != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Text(lead!, style: const TextStyle(color: C.muted, fontSize: 15)),
          ),
        ...children,
      ],
    );
  }
}

/// 체크 목록 한 줄 (진단 화면): ✓ / ! / – / …
class CheckRow extends StatelessWidget {
  const CheckRow({super.key, required this.state, required this.title, required this.text});

  /// ok / bad / warn / wait
  final String state;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    final (String mark, Color bg, Color fg) = switch (state) {
      'ok' => ('✓', C.goTint, C.go),
      'bad' => ('!', C.signalTint, C.signal),
      'warn' => ('–', const Color(0xFFFFF6D6), const Color(0xFF8A6D00)),
      _ => ('…', C.concrete, C.muted),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
            child: Text(mark, style: TextStyle(color: fg, fontWeight: FontWeight.w900)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(text, style: const TextStyle(color: C.muted, fontSize: 14, height: 1.45)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
