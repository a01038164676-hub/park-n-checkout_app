/// 서버 JSON 값을 안전하게 꺼내는 도우미 (숫자가 int/double 어느 쪽으로 와도 처리)

int asInt(dynamic v, [int fallback = 0]) {
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? double.tryParse(v)?.toInt() ?? fallback;
  return fallback;
}

int? asIntOrNull(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? double.tryParse(v)?.toInt();
  return null;
}

double asDouble(dynamic v, [double fallback = 0]) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v) ?? fallback;
  return fallback;
}

String? asStr(dynamic v) {
  if (v == null) return null;
  final s = v.toString();
  return s;
}

/// 빈 문자열도 없음으로
String? asText(dynamic v) {
  final s = asStr(v);
  return (s == null || s.trim().isEmpty) ? null : s;
}

bool asBool(dynamic v) => v == true || v == 'true';

Map<String, dynamic> asMap(dynamic v) =>
    v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

List<Map<String, dynamic>> asList(dynamic v) => v is List
    ? v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
    : <Map<String, dynamic>>[];
