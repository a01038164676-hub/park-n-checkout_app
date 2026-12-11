import 'dart:math';

// ---------------------------------------------------------------------------
// 날짜·시각
//  - 서버는 예전처럼 "이 PC 의 현재 시각(한국 시각)" 기준으로 동작합니다.
//  - DB 의 TIMESTAMP(시간대 없음) 칸에는 'yyyy-MM-dd HH:mm:ss' 글자로 넣고, 읽을 때는 벽시계 값 그대로 씁니다.
//  - 응답 JSON 은 예전(Spring)과 같은 모양: 날짜 "2026-11-24", 시각 "2026-11-24T13:00:00"
// ---------------------------------------------------------------------------

String _two(int n) => n.toString().padLeft(2, '0');

String _four(int n) => n.toString().padLeft(4, '0');

/// 오늘 0시 (날짜만 쓰는 값)
DateTime today() {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day);
}

/// 날짜만 남김
DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// 날짜 + n일
DateTime addDays(DateTime d, int days) => DateTime(d.year, d.month, d.day + days);

/// "2026-11-24"
String fmtDate(DateTime d) => '${_four(d.year)}-${_two(d.month)}-${_two(d.day)}';

/// "2026-11-24T13:05:09" (JSON 응답용)
String fmtDateTime(DateTime d) =>
    '${fmtDate(d)}T${_two(d.hour)}:${_two(d.minute)}:${_two(d.second)}';

String? fmtDateN(DateTime? d) => d == null ? null : fmtDate(d);

String? fmtDateTimeN(DateTime? d) => d == null ? null : fmtDateTime(d);

/// DB 에 넣을 TIMESTAMP 글자 "2026-11-24 13:05:09.123456"
String sqlTs(DateTime d) =>
    '${fmtDate(d)} ${_two(d.hour)}:${_two(d.minute)}:${_two(d.second)}.'
    '${d.millisecond.toString().padLeft(3, '0')}${d.microsecond.toString().padLeft(3, '0')}';

/// DB 에 넣을 DATE 글자
String sqlDate(DateTime d) => fmtDate(d);

final _dateRe = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

/// "2026-11-24" → 날짜 (형식이 다르면 null)
DateTime? parseDate(String? s) {
  if (s == null) return null;
  final m = _dateRe.firstMatch(s.trim());
  if (m == null) return null;
  final y = int.parse(m[1]!), mo = int.parse(m[2]!), d = int.parse(m[3]!);
  final r = DateTime(y, mo, d);
  if (r.year != y || r.month != mo || r.day != d) return null; // 2026-02-31 같은 날짜
  return r;
}

/// "2026-11-24T13:00", "2026-11-24T13:00:00", "2026-11-24 13:00:00" → 로컬 시각.
/// 끝에 Z/+09:00 이 붙어 있으면 이 PC 시각으로 바꿉니다.
DateTime? parseDateTime(String? s) {
  if (s == null || s.trim().isEmpty) return null;
  final d = DateTime.tryParse(s.trim());
  if (d == null) return null;
  return d.isUtc ? d.toLocal() : d;
}

/// DB 에서 읽은 TIMESTAMP/DATE 값(벽시계 값이 UTC 로 표시됨)을 로컬 시각 값으로
DateTime? dbTime(Object? v) {
  if (v == null) return null;
  if (v is DateTime) {
    return DateTime(v.year, v.month, v.day, v.hour, v.minute, v.second, v.millisecond, v.microsecond);
  }
  if (v is String) return parseDateTime(v);
  return null;
}

// ---------------------------------------------------------------------------
// 기타
// ---------------------------------------------------------------------------

final _rnd = Random.secure();

/// UUID v4 문자열 (예전 서버의 UUID.randomUUID().toString() 과 같은 모양)
String uuid() {
  final b = List<int>.generate(16, (_) => _rnd.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

/// 0~999999 인증번호 6자리
String sixDigits() => _rnd.nextInt(1000000).toString().padLeft(6, '0');

/// "12,345원"
String won(int amount) {
  final neg = amount < 0;
  final s = amount.abs().toString();
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
    buf.write(s[i]);
  }
  return '${neg ? '-' : ''}$buf원';
}

String? truncate(String? s, int max) {
  if (s == null) return null;
  return s.length > max ? s.substring(0, max) : s;
}

bool isBlank(String? s) => s == null || s.trim().isEmpty;

String? trimOrNull(String? s) => isBlank(s) ? null : s!.trim();

/// 안정 정렬 (같은 값이면 원래 순서 유지 - Java 의 List.sort / Stream.sorted 와 같게)
List<T> stableSorted<T>(Iterable<T> items, int Function(T a, T b) compare) {
  final indexed = items.toList().asMap().entries.toList();
  indexed.sort((x, y) {
    final c = compare(x.value, y.value);
    return c != 0 ? c : x.key.compareTo(y.key);
  });
  return indexed.map((e) => e.value).toList();
}

/// Java Math.round(double) 과 같은 반올림 (x.5 는 위로)
int javaRound(double v) => (v + 0.5).floor();

// ---------------------------------------------------------------------------
// 공공데이터 JSON 읽기 도우미 (예전 JsonUtil)
// ---------------------------------------------------------------------------

Object? _findIgnoreCase(Object? node, String key) {
  if (node is! Map) return null;
  if (node.containsKey(key)) return node[key];
  final lower = key.toLowerCase();
  for (final e in node.entries) {
    if (e.key.toString().toLowerCase() == lower) return e.value;
  }
  return null;
}

/// 여러 키 중 처음으로 값이 있는 칸의 글자 (대소문자 무시, 앞뒤 공백 제거, 빈 글자는 null)
String? jText(Object? node, List<String> keys) {
  if (node is! Map) return null;
  for (final k in keys) {
    final v = _findIgnoreCase(node, k);
    if (v == null || v is Map || v is List) continue;
    final s = v.toString().trim();
    if (s.isNotEmpty) return s;
  }
  return null;
}

/// 정수 칸 (숫자 이외 글자는 빼고 읽음, 읽지 못하면 기본값)
int jInt(Object? node, int defaultValue, List<String> keys) {
  final s = jText(node, keys);
  if (s == null) return defaultValue;
  final d = double.tryParse(s.replaceAll(RegExp(r'[^0-9.\-]'), ''));
  if (d == null || d.isNaN || d.isInfinite) return defaultValue;
  return javaRound(d);
}

double? jDouble(Object? node, List<String> keys) {
  final s = jText(node, keys);
  if (s == null) return null;
  return double.tryParse(s.trim());
}

/// 배열이면 그대로, {item:[...]} 이면 item, 객체 하나면 [객체]
List<Object?> jList(Object? node) {
  if (node == null) return [];
  if (node is List) return List<Object?>.from(node);
  if (node is Map) {
    final item = node['item'];
    if (item != null) return jList(item);
    return [node];
  }
  return [];
}

/// 응답 어딘가에 있는 key 배열을 찾아 목록으로 (깊이 6까지)
List<Object?> jFindArray(Object? root, String key) => jList(_deepFind(root, key, 0));

Object? _deepFind(Object? node, String key, int depth) {
  if (node == null || depth > 6) return null;
  if (node is Map) {
    final direct = _findIgnoreCase(node, key);
    if (direct != null) return direct;
    for (final v in node.values) {
      final r = _deepFind(v, key, depth + 1);
      if (r != null) return r;
    }
  } else if (node is List) {
    for (final c in node) {
      final r = _deepFind(c, key, depth + 1);
      if (r != null) return r;
    }
  }
  return null;
}
