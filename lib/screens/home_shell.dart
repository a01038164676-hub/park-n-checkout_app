import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui/theme.dart';
import 'main_screen.dart';
import 'my_screen.dart';
import 'settings_screen.dart';

class HomeArgs {
  const HomeArgs({this.tab = 0, this.lotId});

  /// 0 홈(지도) / 1 나의 예약 / 2 설정
  final int tab;

  /// 열면서 바로 보여줄 주차장 (예약 화면에서 뒤로 왔을 때)
  final int? lotId;
}

/// 로그인 후 화면: 아래 탭 3개 (웹의 main.html / my.html / settings.html + 하단 탭)
/// 지도는 탭을 바꿔도 그대로 유지됨
class HomeShell extends StatefulWidget {
  const HomeShell({super.key, this.args = const HomeArgs()});

  final HomeArgs args;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  final _mainKey = GlobalKey<MainScreenState>();
  late int _tab = widget.args.tab.clamp(0, 2).toInt();

  void _go(int i) => setState(() => _tab = i);

  /// Android 뒤로가기: 나의 예약·설정 → 홈, 홈에서는 열린 상세/검색 결과 닫기 → 앱 종료
  void _onBack() {
    if (_tab != 0) {
      _go(0);
      return;
    }
    if (_mainKey.currentState?.handleBack() ?? false) return;
    SystemNavigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack();
      },
      child: Scaffold(
        body: IndexedStack(
          index: _tab,
          children: [
            MainScreen(key: _mainKey, initialLotId: widget.args.lotId),
            MyScreen(active: _tab == 1, onBack: () => _go(0)),
            SettingsScreen(active: _tab == 2, onBack: () => _go(0)),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: _go,
          backgroundColor: C.surface,
          indicatorColor: C.signTint,
          height: 64,
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          destinations: const [
            NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home, color: C.sign), label: '홈'),
            NavigationDestination(
                icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long, color: C.sign), label: '나의 예약'),
            NavigationDestination(
                icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings, color: C.sign), label: '설정'),
          ],
        ),
      ),
    );
  }
}
