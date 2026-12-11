import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 기본 위젯 테스트 (flutter create 가 기본 예제 테스트를 다시 만들지 않도록 이 파일을 둡니다)
void main() {
  testWidgets('글자 표시', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Text('Park N Checkout'))));
    expect(find.text('Park N Checkout'), findsOneWidget);
  });
}
