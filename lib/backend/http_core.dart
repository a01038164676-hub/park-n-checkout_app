import 'dart:async';
import 'dart:convert';

import 'errors.dart';
import 'jwt.dart';
import 'util.dart';

/// 앱 화면 → 앱 안 백엔드 요청 (예전에는 HTTP 로 서버에 보내던 것)
class LocalRequest {
  LocalRequest(this.method, this.uri, this.headers, this.bodyText);

  final String method;

  /// 예: /parking/map?swLat=...
  final Uri uri;
  final Map<String, String> headers;
  final String? bodyText;

  String get path => uri.path;
}

/// 앱 안 백엔드 응답 (예전 HTTP 응답과 같은 모양: 상태 코드 + JSON 글자)
class LocalResponse {
  const LocalResponse(this.statusCode, this.body);

  final int statusCode;
  final String body;
}

/// 성공 응답 {status:"SUCCESS", code:200, data}
LocalResponse okJson(Object? data) => LocalResponse(200, jsonEncode({'status': 'SUCCESS', 'code': 200, 'data': data}));

/// 오류 응답 {status:"ERROR", code, data:{code,ko,en,detail}}
LocalResponse errorJson(ApiException e, {int? status}) {
  final s = status ?? e.code.status;
  return LocalResponse(s, jsonEncode({'status': 'ERROR', 'code': s, 'data': e.toJson()}));
}

/// 요청 하나의 정보
class Ctx {
  Ctx(this.req, this.params, this.principal);

  final LocalRequest req;
  final Map<String, String> params;
  final Principal? principal;
  Map<String, dynamic>? _body;

  /// 로그인한 사람 (인증이 필요한 주소에서만 사용)
  Principal get me => principal ?? (throw ApiException(ErrorCode.FAILURE_JWT_VERIFIED));

  String? query(String name) => req.uri.queryParameters[name];

  /// 필수 쿼리 값 (없으면 400)
  String requiredQuery(String name, String typeName) {
    final v = query(name);
    if (v == null) {
      throw ApiException(ErrorCode.INVALID_REQUEST,
          "${ErrorCode.INVALID_REQUEST.ko} (Required request parameter '$name' for method parameter type $typeName is not present)");
    }
    return v;
  }

  double requiredDouble(String name) {
    final raw = requiredQuery(name, 'double');
    final v = double.tryParse(raw.trim());
    if (v == null) throw _typeMismatch(name, raw);
    return v;
  }

  int requiredInt(String name) {
    final raw = requiredQuery(name, 'int');
    final v = int.tryParse(raw.trim());
    if (v == null) throw _typeMismatch(name, raw);
    return v;
  }

  int intQuery(String name, int defaultValue) {
    final raw = query(name);
    if (raw == null || raw.isEmpty) return defaultValue;
    final v = int.tryParse(raw.trim());
    if (v == null) throw _typeMismatch(name, raw);
    return v;
  }

  bool boolQuery(String name, bool defaultValue) {
    final raw = query(name);
    if (raw == null || raw.isEmpty) return defaultValue;
    final l = raw.trim().toLowerCase();
    if (l == 'true' || l == 'on' || l == 'yes' || l == '1') return true;
    if (l == 'false' || l == 'off' || l == 'no' || l == '0') return false;
    throw _typeMismatch(name, raw);
  }

  /// yyyy-MM-dd 날짜 쿼리 (없으면 null)
  DateTime? dateQuery(String name, {bool required = false}) {
    final raw = required ? requiredQuery(name, 'LocalDate') : query(name);
    if (raw == null || raw.trim().isEmpty) return null;
    final d = parseDate(raw);
    if (d == null) throw _typeMismatch(name, raw);
    return d;
  }

  int pathInt(String name) {
    final raw = params[name] ?? '';
    final v = int.tryParse(raw);
    if (v == null) throw _typeMismatch(name, raw);
    return v;
  }

  ApiException _typeMismatch(String name, String raw) => ApiException(ErrorCode.INVALID_REQUEST,
      "${ErrorCode.INVALID_REQUEST.ko} (Method parameter '$name': Failed to convert value '$raw')");

  /// JSON 본문 (객체)
  Future<Map<String, dynamic>> body() async {
    if (_body != null) return _body!;
    final text = req.bodyText ?? '';
    if (text.trim().isEmpty) {
      throw ApiException(ErrorCode.INVALID_REQUEST, '${ErrorCode.INVALID_REQUEST.ko} (Required request body is missing)');
    }
    try {
      final v = jsonDecode(text);
      if (v is! Map<String, dynamic>) throw const FormatException('JSON 객체가 아닙니다');
      return _body = v;
    } on FormatException catch (e) {
      throw ApiException(ErrorCode.INVALID_REQUEST, '${ErrorCode.INVALID_REQUEST.ko} (JSON parse error: ${e.message})');
    }
  }
}

/// 요청 본문 검사 (예전 @Valid 의 @NotBlank, @Size ...). 모아서 한 번에 400 으로 응답합니다.
class Validator {
  Validator(this.body);

  final Map<String, dynamic> body;
  final _errors = <String>[];

  void _add(String field, String message) => _errors.add('$field: $message');

  /// 글자 칸. 숫자 등이 오면 글자로 바꿔서 받음
  String? str(String field) {
    final v = body[field];
    if (v == null) return null;
    if (v is String) return v;
    if (v is num || v is bool) return v.toString();
    _add(field, '글자여야 합니다');
    return null;
  }

  String? notBlank(String field, [String message = '공백일 수 없습니다']) {
    final v = str(field);
    if (v == null || v.trim().isEmpty) _add(field, message);
    return v;
  }

  void size(String field, String? value, {int min = 0, required int max, String? message}) {
    if (value == null) return;
    if (value.length < min || value.length > max) _add(field, message ?? '크기가 $min에서 $max 사이여야 합니다');
  }

  void pattern(String field, String? value, String regex, String message) {
    if (value == null) return;
    if (!RegExp('^(?:$regex)\$').hasMatch(value)) _add(field, message);
  }

  void email(String field, String? value, String message) {
    if (value == null || value.isEmpty) return;
    if (!RegExp(r'^[^@\s]+@[^@\s]+$').hasMatch(value)) _add(field, message);
  }

  /// 정수 칸 (null 이면 null). "12" 같은 글자도 받음
  int? integer(String field) {
    final v = body[field];
    if (v == null) return null;
    if (v is int) return v;
    if (v is double && v == v.roundToDouble()) return v.toInt();
    if (v is String && int.tryParse(v.trim()) != null) return int.parse(v.trim());
    throw ApiException(ErrorCode.INVALID_REQUEST,
        "${ErrorCode.INVALID_REQUEST.ko} (JSON parse error: Cannot deserialize value of type `$field` from '$v')");
  }

  int? notNullInt(String field, [String message = '널이어서는 안됩니다']) {
    final v = integer(field);
    if (v == null) _add(field, message);
    return v;
  }

  void range(String field, int? value, {int? min, int? max}) {
    if (value == null) return;
    if (min != null && value < min) _add(field, '$min 이상이어야 합니다');
    if (max != null && value > max) _add(field, '$max 이하여야 합니다');
  }

  double? dbl(String field) {
    final v = body[field];
    if (v == null) return null;
    if (v is num) return v.toDouble();
    if (v is String && double.tryParse(v.trim()) != null) return double.parse(v.trim());
    throw ApiException(ErrorCode.INVALID_REQUEST,
        "${ErrorCode.INVALID_REQUEST.ko} (JSON parse error: Cannot deserialize value of type `double` from '$v')");
  }

  /// yyyy-MM-dd
  DateTime? date(String field) {
    final v = body[field];
    if (v == null || (v is String && v.isEmpty)) return null;
    final d = v is String ? parseDate(v) : null;
    if (d == null) {
      throw ApiException(ErrorCode.INVALID_REQUEST,
          "${ErrorCode.INVALID_REQUEST.ko} (JSON parse error: Cannot deserialize value of type `java.time.LocalDate` from String \"$v\")");
    }
    return d;
  }

  DateTime? dateTime(String field) {
    final v = body[field];
    if (v == null || (v is String && v.isEmpty)) return null;
    final d = v is String ? parseDateTime(v) : null;
    if (d == null) {
      throw ApiException(ErrorCode.INVALID_REQUEST,
          "${ErrorCode.INVALID_REQUEST.ko} (JSON parse error: Cannot deserialize value of type `java.time.LocalDateTime` from String \"$v\")");
    }
    return d;
  }

  List<int?>? intList(String field) {
    final v = body[field];
    if (v == null) return null;
    if (v is! List) {
      throw ApiException(ErrorCode.INVALID_REQUEST, '${ErrorCode.INVALID_REQUEST.ko} (JSON parse error: $field 는 배열이어야 합니다)');
    }
    return v.map((e) {
      if (e == null) return null;
      if (e is int) return e;
      if (e is double && e == e.roundToDouble()) return e.toInt();
      if (e is String && int.tryParse(e.trim()) != null) return int.parse(e.trim());
      throw ApiException(ErrorCode.INVALID_REQUEST, '${ErrorCode.INVALID_REQUEST.ko} (JSON parse error: $field 값 $e)');
    }).toList();
  }

  void custom(String field, String message) => _add(field, message);

  /// 문제가 있으면 400 INVALID_REQUEST (detail = "필드: 메시지, ...")
  void check() {
    if (_errors.isNotEmpty) throw ApiException(ErrorCode.INVALID_REQUEST, _errors.join(', '));
  }
}

typedef RouteHandler = FutureOr<Object?> Function(Ctx ctx);

class _Route {
  _Route(this.method, String pattern, this.handler) : names = [] {
    final buf = StringBuffer('^');
    for (final seg in pattern.split('/').where((s) => s.isNotEmpty)) {
      buf.write('/');
      if (seg.startsWith('{') && seg.endsWith('}')) {
        names.add(seg.substring(1, seg.length - 1));
        buf.write('([^/]+)');
      } else {
        buf.write(RegExp.escape(seg));
      }
    }
    buf.write(r'/?$');
    regex = RegExp(buf.toString());
  }

  final String method;
  final RouteHandler handler;
  final List<String> names;
  late final RegExp regex;
}

class RouteMatch {
  RouteMatch(this.handler, this.params);

  final RouteHandler handler;
  final Map<String, String> params;
}

/// 아주 작은 라우터. 먼저 등록한 주소가 먼저 맞춰집니다 (/parking/map 을 /parking/{lotId} 보다 먼저).
class ApiRouter {
  final _routes = <_Route>[];

  void get(String p, RouteHandler h) => _routes.add(_Route('GET', p, h));
  void post(String p, RouteHandler h) => _routes.add(_Route('POST', p, h));
  void put(String p, RouteHandler h) => _routes.add(_Route('PUT', p, h));
  void delete(String p, RouteHandler h) => _routes.add(_Route('DELETE', p, h));

  RouteMatch? match(String method, String path) {
    final m = method == 'HEAD' ? 'GET' : method;
    for (final r in _routes) {
      if (r.method != m) continue;
      final hit = r.regex.firstMatch(path);
      if (hit == null) continue;
      final params = <String, String>{};
      for (var i = 0; i < r.names.length; i++) {
        params[r.names[i]] = Uri.decodeComponent(hit.group(i + 1)!);
      }
      return RouteMatch(r.handler, params);
    }
    return null;
  }

  /// 주소는 있는데 메서드가 다른 경우 (405)
  bool pathExists(String path) => _routes.any((r) => r.regex.hasMatch(path));
}

// ---------------------------------------------------------------------------
// 로그인 없이 쓸 수 있는 주소 (예전 서버의 SecurityPaths.PUBLIC)
// ---------------------------------------------------------------------------

const _publicExact = {
  '/auth/login', '/auth/signup', '/auth/refresh', '/auth/guest/sms/send',
  '/health',
};

const _publicPrefixes = ['/auth/find/', '/auth/password/', '/common/', '/parking/'];

bool isPublicPath(String path) {
  if (_publicExact.contains(path)) return true;
  if (path == '/common' || path == '/parking') return true;
  return _publicPrefixes.any(path.startsWith);
}
