import 'dart:async';
import 'dart:convert';

import '../backend/app.dart' as backend;
import '../backend/http_core.dart' show LocalRequest, LocalResponse;
import 'json.dart';
import 'session.dart';

/// 서버 요청 실패.
/// 서버 오류 응답 { status: "ERROR", code: HTTP 상태, data: { code, ko, en, detail } } 을
/// status(HTTP 상태) · code(data.code) · message(data.detail 또는 data.ko) 로 바꾼 것
class ApiException implements Exception {
  ApiException(this.status, this.code, this.message, [this.data]);

  final int status;
  final String? code;
  final String message;
  final Map<String, dynamic>? data;

  bool get isNetwork => status == 0;

  @override
  String toString() => message;
}

/// PNC API (웹 common.js 의 api() 와 같은 규칙)
/// - 예전에는 PC 서버로 HTTP 요청을 보냈지만, 지금은 앱 안 백엔드(lib/backend)가 같은 주소·같은 응답으로 처리합니다
/// - 성공하면 응답의 data 를 돌려줌
/// - 401 이면 refreshToken 으로 한 번 재발급 후 다시 요청
/// - 재발급도 실패하면 로그아웃 처리 후 [onSessionExpired] 호출
class Api {
  Api._();

  static Future<bool>? _refreshing;

  /// 로그인이 만료됐을 때 (main.dart 가 로그인 화면으로 보냄)
  static void Function()? onSessionExpired;

  static Future<dynamic> get(String path) => request('GET', path);

  static Future<dynamic> post(String path, [Object? body]) => request('POST', path, body: body);

  static Future<dynamic> put(String path, [Object? body]) => request('PUT', path, body: body);

  static Future<dynamic> delete(String path) => request('DELETE', path);

  static String networkMessage() => '앱 데이터를 준비하지 못했습니다. 앱을 완전히 끄고 다시 실행해 주세요.';

  /// 앱 안 백엔드에 요청 하나 보내기 (예전 HTTP 요청 자리)
  static Future<LocalResponse> _send(String method, String path, Map<String, String> headers, Object? body) async {
    final app = await backend.App.start();
    return app.handle(LocalRequest(method, Uri.parse(path), headers, body == null ? null : jsonEncode(body)));
  }

  static Future<dynamic> request(
    String method,
    String path, {
    Object? body,
    bool retried = false,
  }) async {
    final headers = <String, String>{'Accept': 'application/json'};
    if (body != null) headers['Content-Type'] = 'application/json; charset=utf-8';
    final token = Session.access;
    if (token != null && token.isNotEmpty) headers['Authorization'] = 'Bearer $token';

    LocalResponse res;
    try {
      res = await _send(method, path, headers, body).timeout(const Duration(seconds: 90));
    } on TimeoutException {
      throw ApiException(0, 'NETWORK_TIMEOUT', '응답이 없습니다. 인터넷 연결을 확인하고 잠시 후 다시 시도해 주세요.');
    } catch (e) {
      throw ApiException(0, 'NETWORK_ERROR', '${networkMessage()} ($e)');
    }

    // 로그인/가입/찾기 요청의 401 은 "입력값 오류"이므로 재발급·로그아웃 처리를 하지 않음
    final isAuthCall = path.startsWith('/auth/') && path != '/auth/logout';

    if (res.statusCode == 401 && !isAuthCall && !retried && (Session.refresh ?? '').isNotEmpty) {
      if (await _refreshToken()) {
        return request(method, path, body: body, retried: true);
      }
    }

    Map<String, dynamic>? json;
    if (res.body.isNotEmpty) {
      try {
        final decoded = jsonDecode(res.body);
        if (decoded is Map) json = Map<String, dynamic>.from(decoded);
      } catch (_) {
        json = null;
      }
    }

    if (res.statusCode >= 400 || json?['status'] == 'ERROR') {
      if (res.statusCode == 401 && !isAuthCall) {
        await Session.clear();
        onSessionExpired?.call();
      }
      final err = asMap(json?['data']);
      final message = asText(err['detail']) ??
          asText(err['ko']) ??
          '요청에 실패했습니다. (HTTP ${res.statusCode})';
      throw ApiException(res.statusCode, asStr(err['code']), message, err);
    }
    return json?['data'];
  }

  /// refreshToken 으로 accessToken 재발급 (동시에 여러 요청이 401 이어도 한 번만)
  static Future<bool> _refreshToken() {
    final rt = Session.refresh;
    if (rt == null || rt.isEmpty) return Future.value(false);
    return _refreshing ??= () async {
      try {
        final res = await _send('POST', '/auth/refresh', {'Content-Type': 'application/json; charset=utf-8'},
            {'refreshToken': rt}).timeout(const Duration(seconds: 20));
        if (res.statusCode >= 400) {
          await Session.clear();
          return false;
        }
        final json = asMap(jsonDecode(res.body));
        await Session.save(asMap(json['data']));
        return true;
      } catch (_) {
        return false;
      } finally {
        _refreshing = null;
      }
    }();
  }

  /// 로그아웃 (로그인 세션 끊기 → 토큰 삭제). 만료된 토큰 등 오류는 무시
  static Future<void> logout() async {
    try {
      if (Session.isLoggedIn) await post('/auth/logout');
    } catch (_) {
      // ignore
    }
    await Session.clear();
  }
}

/// 공개 설정 /common/config (지도 키, 초과요금 기준 등). 한 번 받아서 재사용
class PncConfig {
  PncConfig._();

  static Map<String, dynamic>? _cache;
  static Future<Map<String, dynamic>>? _loading;

  static Future<Map<String, dynamic>> load() {
    final c = _cache;
    if (c != null) return Future.value(c);
    return _loading ??= () async {
      try {
        final d = asMap(await Api.get('/common/config'));
        _cache = d;
        return d;
      } finally {
        _loading = null;
      }
    }();
  }

  /// 받은 적 있으면 그 값, 없으면 null
  static Map<String, dynamic>? get cached => _cache;

  /// 다시 받도록
  static void reset() {
    _cache = null;
  }
}
