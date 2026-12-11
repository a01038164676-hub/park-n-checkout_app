import 'package:flutter/material.dart';
import 'package:flutter_naver_map/flutter_naver_map.dart';

import '../core/format.dart';
import '../core/json.dart';
import '../ui/theme.dart';

/// 지도 위 주차장 표시 (웹의 .lot-pin / .lot-dot):
/// [1시간] 3,000원 / [하루종일] 15,000원 / [무료] 0원 / 요금 정보 없으면 동그란 P
class PinSpec {
  PinSpec({required this.unit, required this.price, required this.free, required this.selected});

  /// null 이면 동그란 P
  final String? unit;
  final String price;
  final bool free;
  final bool selected;

  bool get isDot => unit == null;

  String get key => '${unit ?? 'dot'}|$price|$free|$selected';

  Size get size => isDot ? const Size(40, 40) : const Size(104, 72);

  NPoint get anchor => isDot ? const NPoint(0.5, 0.5) : const NPoint(0.5, 1.0);

  int get zIndex => isDot ? 50 : 100;

  factory PinSpec.of(Map<String, dynamic> lot, {required bool selected}) {
    if (asBool(lot['free'])) {
      return PinSpec(unit: '무료', price: '0원', free: true, selected: selected);
    }
    final hourly = asInt(lot['hourlyFee']);
    if (hourly > 0) return PinSpec(unit: '1시간', price: won(hourly), free: false, selected: selected);
    final daily = asInt(lot['dailyFee']);
    if (daily > 0) return PinSpec(unit: '하루종일', price: won(daily), free: false, selected: selected);
    return PinSpec(unit: null, price: '', free: false, selected: selected);
  }
}

class LotPinWidget extends StatelessWidget {
  const LotPinWidget(this.spec, {super.key});

  final PinSpec spec;

  @override
  Widget build(BuildContext context) {
    if (spec.isDot) {
      return Center(
        child: Container(
          width: 32,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
            border: Border.all(color: spec.selected ? C.sign : const Color(0xFF9AA3AB), width: 2),
            boxShadow: [
              if (spec.selected) const BoxShadow(color: C.signTint, spreadRadius: 3),
              const BoxShadow(color: Color(0x40172230), blurRadius: 4, offset: Offset(0, 1)),
            ],
          ),
          child: Text('P',
              style: TextStyle(
                  fontSize: 16, fontWeight: FontWeight.w900, color: spec.selected ? C.sign : C.muted, height: 1)),
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Container(
          constraints: const BoxConstraints(minWidth: 66),
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: spec.selected ? Border.all(color: C.sign, width: 3) : null,
            boxShadow: const [BoxShadow(color: Color(0x47172230), blurRadius: 6, offset: Offset(0, 2))],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  color: spec.free ? C.go : C.sign,
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(spec.unit!,
                    style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700, height: 1)),
              ),
              const SizedBox(height: 3),
              Text(spec.price,
                  maxLines: 1,
                  style: const TextStyle(color: C.asphalt, fontSize: 14, fontWeight: FontWeight.w800, height: 1.1)),
            ],
          ),
        ),
        // 아래 꼬리 (말풍선 삼각형)
        CustomPaint(size: const Size(14, 7), painter: _TailPainter(spec.selected ? C.sign : Colors.white)),
      ],
    );
  }
}

class _TailPainter extends CustomPainter {
  _TailPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width / 2, size.height)
      ..close();
    canvas.drawPath(p, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_TailPainter old) => old.color != color;
}

/// 검색한 장소 위치 (파란 점)
class CenterDot extends StatelessWidget {
  const CenterDot({super.key});

  @override
  Widget build(BuildContext context) => Center(
        child: Container(
          width: 18,
          height: 18,
          decoration: BoxDecoration(
            color: C.sign,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 3),
            boxShadow: const [BoxShadow(color: C.sign, spreadRadius: 2)],
          ),
        ),
      );
}

/// 마커 그림 만들기 (같은 모양은 한 번만 그림)
class PinImages {
  PinImages._();

  static final Map<String, Future<NOverlayImage>> _cache = {};

  static Future<NOverlayImage> of(BuildContext context, PinSpec spec) {
    return _cache.putIfAbsent(
      spec.key,
      () => NOverlayImage.fromWidget(widget: _plain(LotPinWidget(spec)), size: spec.size, context: context),
    );
  }

  static Future<NOverlayImage> center(BuildContext context) => _cache.putIfAbsent(
        'center',
        () => NOverlayImage.fromWidget(widget: _plain(const CenterDot()), size: const Size(28, 28), context: context),
      );

  /// 화면 밖에서 그릴 때 글자 기본 모양(밑줄 등)이 끼지 않게 Material 로 감쌈
  static Widget _plain(Widget child) => Material(type: MaterialType.transparency, child: child);
}
