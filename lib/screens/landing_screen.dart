import 'package:flutter/material.dart';

import '../core/routes.dart';
import '../core/session.dart';
import '../ui/theme.dart';

/// 첫 화면 (웹 index.html): 파란 P 표지 + 노란 차선 + 회원가입 / 로그인 / 비회원 예약
class LandingScreen extends StatefulWidget {
  const LandingScreen({super.key});

  @override
  State<LandingScreen> createState() => _LandingScreenState();
}

class _LandingScreenState extends State<LandingScreen> {
  @override
  void initState() {
    super.initState();
    // 이미 로그인한 상태면 바로 메인 화면으로
    if (Session.isLoggedIn) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pushReplacementNamed(Routes.home);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ghost = OutlinedButton.styleFrom(
      foregroundColor: Colors.white,
      side: const BorderSide(color: Color(0xFF69727B), width: 1.5),
      minimumSize: const Size.fromHeight(54),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
    );
    final sign = FilledButton.styleFrom(
      backgroundColor: C.sign,
      foregroundColor: Colors.white,
      minimumSize: const Size.fromHeight(54),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
    );
    return Scaffold(
      backgroundColor: C.asphalt,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _PSign(),
                    const SizedBox(height: 28),
                    const Text('Park N Checkout',
                        style: TextStyle(
                            color: Colors.white, fontSize: 34, fontWeight: FontWeight.w900, letterSpacing: -1.2, height: 1.15)),
                    const SizedBox(height: 12),
                    const Text('주차장을 찾고, 자리를 맡고,\n나갈 때는 등록한 카드로 알아서 정산됩니다.',
                        style: TextStyle(color: C.landingText, fontSize: 16, height: 1.5)),
                  ],
                ),
              ),
              const _Lane(),
              const SizedBox(height: 30),
              FilledButton(
                style: sign,
                onPressed: () => Navigator.of(context).pushNamed(Routes.signup),
                child: const Text('회원가입'),
              ),
              const SizedBox(height: 10),
              OutlinedButton(
                style: ghost,
                onPressed: () => Navigator.of(context).pushNamed(Routes.login),
                child: const Text('로그인'),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pushNamed(Routes.guest),
                child: const Text('회원가입 없이 휴대폰 인증으로 예약하기',
                    style: TextStyle(color: C.landingText, decoration: TextDecoration.underline, decorationColor: C.landingText)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 주차장 입구 표지: 흰 테두리 파란 P 판
class _PSign extends StatelessWidget {
  const _PSign();

  @override
  Widget build(BuildContext context) => Container(
        width: 96,
        height: 96,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: C.sign,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white, width: 4),
          boxShadow: const [BoxShadow(color: C.sign, spreadRadius: 4)],
        ),
        child: const Text('P',
            style: TextStyle(color: Colors.white, fontSize: 66, fontWeight: FontWeight.w900, height: 1)),
      );
}

/// 노란 점선 차선
class _Lane extends StatelessWidget {
  const _Lane();

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 6,
        child: CustomPaint(painter: _LanePainter(), size: const Size(double.infinity, 6)),
      );
}

class _LanePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = C.paint;
    for (double x = 0; x < size.width; x += 58) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(x, 0, (size.width - x).clamp(0, 36).toDouble(), size.height),
            const Radius.circular(3)),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
