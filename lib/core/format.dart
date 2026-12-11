import 'dart:math' as math;

import 'json.dart';

/// 화면에 보이는 글자 만들기 (웹 common.js 의 포맷 함수들과 같은 결과)

const List<String> kDays = ['일', '월', '화', '수', '목', '금', '토'];

/// Dart 요일(월=1 … 일=7) → kDays 인덱스(일=0 … 토=6)
String dayName(DateTime d) => kDays[d.weekday % 7];

String pad2(int n) => n.toString().padLeft(2, '0');

String comma(int n) {
  final neg = n < 0;
  final s = n.abs().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return (neg ? '-' : '') + b.toString();
}

/// 12345 → "12,345원", null → "-"
String won(dynamic n) {
  if (n == null) return '-';
  return '${comma(asInt(n))}원';
}

/// 2026-11-23
String isoDate(DateTime d) => '${d.year}-${pad2(d.month)}-${pad2(d.day)}';

DateTime? parseIsoDate(String? iso) {
  if (iso == null || iso.isEmpty) return null;
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(iso);
  if (m == null) return null;
  return DateTime(int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!));
}

/// "2026-11-23" → "11월 23일 (월)"
String dateLabel(String? iso) {
  final d = parseIsoDate(iso);
  if (d == null) return iso ?? '-';
  return '${d.month}월 ${d.day}일 (${dayName(d)})';
}

/// "2026-11-23T14:05:00" → "11/23 14:05"
String dateTimeLabel(String? s) {
  if (s == null || s.isEmpty) return '-';
  final d = DateTime.tryParse(s);
  if (d == null) return s;
  return '${d.month}/${d.day} ${pad2(d.hour)}:${pad2(d.minute)}';
}

/// 서버로 보낼 날짜시각 "2026-11-23T14:05:00"
String isoDateTime(DateTime d) =>
    '${isoDate(d)}T${pad2(d.hour)}:${pad2(d.minute)}:00';

String distanceLabel(int? m) {
  if (m == null) return '';
  return m >= 1000 ? '${(m / 1000).toStringAsFixed(1)}km' : '${m}m';
}

/// 두 지점 사이 거리(m)
double distanceMeters(double lat1, double lng1, double lat2, double lng2) {
  const r = math.pi / 180;
  final s1 = math.sin((lat2 - lat1) * r / 2);
  final s2 = math.sin((lng2 - lng1) * r / 2);
  final double a = s1 * s1 + math.cos(lat1 * r) * math.cos(lat2 * r) * s2 * s2;
  return 12742000.0 * math.asin(math.sqrt(a));
}

// ------------------------------------------------------------ 차종
/// 회원가입 화면의 경차/소형/중형/대형/기타 (+ 친환경 할인용 전기·친환경차)
const List<MapEntry<String, String>> kCarTypes = [
  MapEntry('COMPACT', '경차'),
  MapEntry('SMALL', '소형'),
  MapEntry('MIDSIZE', '중형'),
  MapEntry('LARGE', '대형'),
  MapEntry('EV', '전기·친환경차'),
  MapEntry('ETC', '기타'),
];

const Map<String, String> kLegacyCarTypes = {'GENERAL': '일반', 'SUV': 'SUV', 'VAN': '승합'};

String carTypeLabel(String? code) {
  for (final e in kCarTypes) {
    if (e.key == code) return e.value;
  }
  return kLegacyCarTypes[code] ?? (code == null || code.isEmpty ? '-' : code);
}

/// 차종 선택 목록. 예전에 저장된 차종(GENERAL 등)도 그대로 보이게
List<MapEntry<String, String>> carTypeChoices([String? selected]) {
  final list = List<MapEntry<String, String>>.of(kCarTypes);
  if (selected != null &&
      selected.isNotEmpty &&
      !list.any((e) => e.key == selected) &&
      kLegacyCarTypes.containsKey(selected)) {
    list.add(MapEntry(selected, kLegacyCarTypes[selected]!));
  }
  return list;
}

// ------------------------------------------------------------ 예약 상태
String statusLabel(String? s) => switch (s) {
      'PENDING_PAYMENT' => '결제 대기',
      'CONFIRMED' => '예약 확정',
      'PAYMENT_FAILED' => '결제 실패',
      'CHECKED_OUT' => '출차 완료',
      'CANCELLED' => '취소됨',
      _ => s ?? '-',
    };

/// 초과 요금 안내 문구 - 주차장마다 다름 (공공데이터의 추가단위시간/추가단위요금)
/// [lot] 주차장 상세(/parking/{id}), [cfg] 공개 설정(/common/config)
String overtimeRuleText(Map<String, dynamic>? lot, Map<String, dynamic>? cfg) {
  final grace = cfg != null && cfg['graceMinutes'] != null ? asInt(cfg['graceMinutes']) : 10;
  if (lot == null) {
    return '예약 종료 후 $grace분까지는 무료, 그 뒤로는 주차장마다 정해진 추가 요금이 붙습니다.';
  }
  final source = asStr(lot['overtimeRuleSource']);
  final unitFee = asInt(lot['overtimeUnitFee']);
  if (source == 'FREE' || unitFee <= 0) return '무료 주차장이라 초과 요금이 없습니다.';
  return '예약 종료 후 $grace분까지는 무료, 그 뒤로는 ${asInt(lot['overtimeUnitMinutes'])}분마다 ${won(unitFee)}씩 붙습니다'
      '${source == 'PUBLIC_DATA' ? ' (이 주차장의 요금 정보 기준).' : ' (요금 정보가 없어 1시간 요금으로 환산).'}';
}

// ------------------------------------------------------------ 운영 시간
class OperStatus {
  const OperStatus(this.open, this.head, this.tail);

  final bool open;
  final String head;
  final String tail;
}

/// "평일 09:00~22:00 / 토 … / 공휴일 …" → 지금 운영 중인지.
/// 오늘이 토요일이면 "토", 일요일이면 "공휴일", 그 밖에는 "평일" 시간을 봄
OperStatus? operStatus(String? info, DateTime now) {
  if (info == null || info.isEmpty) return null;
  final label = now.weekday == DateTime.sunday
      ? '공휴일'
      : now.weekday == DateTime.saturday
          ? '토'
          : '평일';
  final m = RegExp('(?:^|/ )$label (\\d{1,2}):(\\d{2})~(\\d{1,2}):(\\d{2})').firstMatch(info);
  if (m == null) return null;
  final open = int.parse(m.group(1)!) * 60 + int.parse(m.group(2)!);
  final close = int.parse(m.group(3)!) * 60 + int.parse(m.group(4)!);
  if ((open == 0 && close >= 23 * 60 + 59) || open == close) {
    return const OperStatus(true, '24시간 운영', '');
  }
  final cur = now.hour * 60 + now.minute;
  final isOpen = close > open ? (cur >= open && cur < close) : (cur >= open || cur < close);
  return isOpen
      ? OperStatus(true, '운영 중', '${clockLabel(close)}에 운영 종료')
      : OperStatus(false, '운영 종료', '${clockLabel(open)}에 운영 시작');
}

String clockLabel(int min) {
  if (min >= 24 * 60) return '자정';
  final h = min ~/ 60;
  final mm = min % 60;
  return '${h < 12 ? '오전 ' : '오후 '}${h % 12 == 0 ? 12 : h % 12}:${pad2(mm)}';
}
