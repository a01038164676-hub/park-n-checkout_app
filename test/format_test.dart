import 'package:flutter_test/flutter_test.dart';
import 'package:pnc_app/core/format.dart';

/// 웹(common.js / main.js)과 같은 결과가 나오는지 확인하는 테스트.
/// Android Studio: test 폴더 우클릭 > Run 'tests in test' (또는 터미널에서 flutter test)
void main() {
  test('금액 표시', () {
    expect(won(0), '0원');
    expect(won(1500), '1,500원');
    expect(won(1234567), '1,234,567원');
    expect(won(null), '-');
    expect(comma(-12000), '-12,000');
  });

  test('날짜 표시', () {
    expect(isoDate(DateTime(2026, 3, 5)), '2026-03-05');
    expect(dateLabel('2026-11-23'), '11월 23일 (월)');
    expect(dateLabel('2026-11-22'), '11월 22일 (일)');
    expect(dateTimeLabel('2026-11-23T09:05:00'), '11/23 09:05');
    expect(isoDateTime(DateTime(2026, 1, 2, 3, 4)), '2026-01-02T03:04:00');
  });

  test('운영 시간', () {
    const info = '평일 09:00~22:00 / 토 10:00~18:00 / 공휴일 00:00~23:59';
    final monMorning = DateTime(2026, 11, 23, 8, 30); // 월요일
    expect(operStatus(info, monMorning)!.open, false);
    expect(operStatus(info, monMorning)!.tail, '오전 9:00에 운영 시작');
    final monNoon = DateTime(2026, 11, 23, 12, 0);
    expect(operStatus(info, monNoon)!.head, '운영 중');
    expect(operStatus(info, monNoon)!.tail, '오후 10:00에 운영 종료');
    final sunday = DateTime(2026, 11, 22, 3, 0);
    expect(operStatus(info, sunday)!.head, '24시간 운영');
    expect(operStatus(null, monNoon), isNull);
  });

  test('초과 요금 안내', () {
    final cfg = {'graceMinutes': 10};
    expect(overtimeRuleText({'overtimeRuleSource': 'FREE', 'overtimeUnitFee': 0}, cfg), '무료 주차장이라 초과 요금이 없습니다.');
    expect(
      overtimeRuleText({'overtimeRuleSource': 'PUBLIC_DATA', 'overtimeUnitFee': 500, 'overtimeUnitMinutes': 10}, cfg),
      '예약 종료 후 10분까지는 무료, 그 뒤로는 10분마다 500원씩 붙습니다 (이 주차장의 요금 정보 기준).',
    );
  });

  test('차종·상태 이름', () {
    expect(carTypeLabel('EV'), '전기·친환경차');
    expect(carTypeLabel('GENERAL'), '일반');
    expect(carTypeChoices('SUV').last.value, 'SUV');
    expect(statusLabel('CHECKED_OUT'), '출차 완료');
  });

  test('거리', () {
    expect(distanceLabel(850), '850m');
    expect(distanceLabel(1530), '1.5km');
    final d = distanceMeters(37.4979, 127.0276, 37.5665, 126.9780);
    expect(d, greaterThan(8000));
    expect(d, lessThan(9500));
  });
}
