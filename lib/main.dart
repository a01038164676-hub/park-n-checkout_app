import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'backend/app.dart' as backend;
import 'core/api.dart';
import 'core/routes.dart';
import 'core/session.dart';
import 'core/store.dart';
import 'screens/auth_screens.dart';
import 'screens/data_check_screen.dart';
import 'screens/find_screens.dart';
import 'screens/home_shell.dart';
import 'screens/landing_screen.dart';
import 'screens/map_check_screen.dart';
import 'screens/my_history_screen.dart';
import 'screens/reserve_screen.dart';
import 'ui/theme.dart';

/// Park N Checkout (Flutter 앱 - 백엔드도 앱 안 lib/backend 에 있음, PC 서버 필요 없음)
///
/// 화면 목록 (웹 화면 → Flutter 화면)
///   index.html          → LandingScreen        (/)
///   login.html          → LoginScreen          (/login)
///   signup.html         → SignupScreen         (/signup)
///   guest.html          → GuestScreen          (/guest)
///   find / find-id / find-pw.html → FindScreen / FindIdScreen / FindPwScreen
///   main / my / settings.html     → HomeShell 의 탭 3개 (/home)
///   reserve.html        → ReserveScreen        (/reserve)
///   my-history.html     → MyHistoryScreen      (/my-history)
///   billing-success/fail.html → BillingResultScreen (card_register.dart)
///   map-check / data-check.html → MapCheckScreen / DataCheckScreen
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Store.init();
  // 앱 안 백엔드 준비 (설정·DB·기본 데이터, 공공데이터는 백그라운드로 받음). 화면은 기다리지 않고 바로 뜸
  unawaited(backend.App.start().then((_) {}, onError: (Object e) => debugPrint('[PNC] 백엔드 시작 실패: $e')));
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  runApp(const PncApp());
}

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

/// 로그인해야 들어갈 수 있는 화면
const _needLogin = {Routes.home, Routes.reserve, Routes.myHistory};

Route<dynamic> generateRoute(RouteSettings s) {
  final name = s.name ?? Routes.landing;
  if (_needLogin.contains(name) && !Session.isLoggedIn) {
    return _page(const RouteSettings(name: Routes.login), const LoginScreen());
  }
  final Widget page = switch (name) {
    Routes.landing => const LandingScreen(),
    Routes.login => LoginScreen(args: s.arguments is LoginArgs ? s.arguments as LoginArgs : null),
    Routes.signup => const SignupScreen(),
    Routes.guest => const GuestScreen(),
    Routes.find => const FindScreen(),
    Routes.findId => const FindIdScreen(),
    Routes.findPw => const FindPwScreen(),
    Routes.home => HomeShell(args: s.arguments is HomeArgs ? s.arguments as HomeArgs : const HomeArgs()),
    Routes.reserve => ReserveScreen(args: s.arguments as ReserveArgs),
    Routes.myHistory => const MyHistoryScreen(),
    Routes.mapCheck => const MapCheckScreen(),
    Routes.dataCheck => const DataCheckScreen(),
    _ => const LandingScreen(),
  };
  return _page(s, page);
}

MaterialPageRoute<dynamic> _page(RouteSettings s, Widget w) =>
    MaterialPageRoute<dynamic>(settings: s, builder: (_) => w);

class PncApp extends StatefulWidget {
  const PncApp({super.key});

  @override
  State<PncApp> createState() => _PncAppState();
}

class _PncAppState extends State<PncApp> {
  bool _expiring = false;

  @override
  void initState() {
    super.initState();
    // 로그인 만료(토큰 재발급 실패) → 로그인 화면으로
    Api.onSessionExpired = () {
      if (_expiring) return;
      _expiring = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _expiring = false;
        navigatorKey.currentState?.pushNamedAndRemoveUntil(
          Routes.login,
          (_) => false,
          arguments: const LoginArgs(expired: true),
        );
      });
    };
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Park N Checkout',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      locale: const Locale('ko', 'KR'),
      supportedLocales: const [Locale('ko', 'KR'), Locale('en', 'US')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      navigatorKey: navigatorKey,
      // 이미 로그인한 상태면 바로 메인(지도) 화면으로
      initialRoute: Session.isLoggedIn ? Routes.home : Routes.landing,
      // '/home' 을 '/' 위에 쌓지 않고 그 화면 하나로 시작 (뒤로가기로 첫 화면이 나오지 않게)
      onGenerateInitialRoutes: (initial) => [generateRoute(RouteSettings(name: initial))],
      onGenerateRoute: generateRoute,
    );
  }
}
