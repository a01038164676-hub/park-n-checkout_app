import 'package:shared_preferences/shared_preferences.dart';

/// 휴대폰에 저장하는 값 (웹의 localStorage 역할): 로그인 토큰, 최근 검색어 등
class Store {
  Store._();

  static late SharedPreferences prefs;

  static Future<void> init() async {
    prefs = await SharedPreferences.getInstance();
  }

  static String? getString(String key) => prefs.getString(key);

  static Future<void> setString(String key, String? value) async {
    if (value == null) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, value);
    }
  }

  static bool getBool(String key, {bool fallback = false}) => prefs.getBool(key) ?? fallback;

  static Future<void> setBool(String key, bool value) => prefs.setBool(key, value);
}
