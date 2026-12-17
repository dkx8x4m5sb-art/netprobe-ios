import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netprobe/core/reading_value.dart';
import 'package:netprobe/ui/widgets/rolling_number.dart';

void main() {
  testWidgets('RollingNumber 渲染并在数值变化后更新', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: RollingNumber(reading: ReadingValue.fromBps(123.4e6)),
        ),
      ),
    ));
    expect(find.text('123'), findsOneWidget);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: RollingNumber(reading: ReadingValue.fromBps(156.7e6)),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();
    expect(find.text('157'), findsOneWidget);

    // 改用 Gbps 单位
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: RollingNumber(reading: ReadingValue.fromBps(1500e6)),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('1.50'), findsOneWidget);
  });
}
