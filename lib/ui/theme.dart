import 'package:flutter/material.dart';

/// 웹 화면(style.css)과 같은 색: 아스팔트·콘크리트 바탕, 주차 표지판 파랑, 차선 노랑
class C {
  C._();

  static const asphalt = Color(0xFF262A2E);
  static const asphalt2 = Color(0xFF3A3F45);
  static const concrete = Color(0xFFEEF1F4);
  static const surface = Color(0xFFFFFFFF);
  static const line = Color(0xFFD5DBE1);
  static const muted = Color(0xFF5F6A74);
  static const sign = Color(0xFF1747A6);
  static const signDark = Color(0xFF12398A);
  static const signTint = Color(0xFFEAF0FB);
  static const paint = Color(0xFFF5C518);
  static const signal = Color(0xFFC8261B);
  static const signalTint = Color(0xFFFDE8E6);
  static const go = Color(0xFF13773A);
  static const goTint = Color(0xFFE3F3E8);
  static const landingText = Color(0xFFC5CCD3);
}

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: C.sign,
    primary: C.sign,
    onPrimary: Colors.white,
    secondary: C.paint,
    error: C.signal,
    surface: C.surface,
    brightness: Brightness.light,
  );
  OutlineInputBorder border(Color c, [double w = 1.5]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: c, width: w),
      );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: C.concrete,
    appBarTheme: const AppBarThemeData(
      backgroundColor: C.surface,
      foregroundColor: C.asphalt,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(color: C.asphalt, fontSize: 18, fontWeight: FontWeight.w800),
      shape: Border(bottom: BorderSide(color: C.line)),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: C.surface,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
      border: border(C.line),
      enabledBorder: border(C.line),
      focusedBorder: border(C.sign, 2),
      errorBorder: border(C.signal),
      hintStyle: const TextStyle(color: Color(0xFF9AA3AB)),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    dividerColor: C.line,
    textTheme: const TextTheme(
      bodyMedium: TextStyle(color: C.asphalt, fontSize: 15, height: 1.45),
      bodySmall: TextStyle(color: C.muted, fontSize: 13, height: 1.4),
    ),
  );
}
