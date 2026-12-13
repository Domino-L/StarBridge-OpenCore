import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Selects through the actual notification window menu, preserving its owner.
Future<void> selectNotificationView(WidgetTester tester, String value) async {
  await tester.tap(find.byKey(const Key('notification-popup-filter')));
  await tester.pumpAndSettle();
  await tester.tap(
    find.byKey(ValueKey<Object>(('notification-popup-filter', value))),
  );
  await tester.pumpAndSettle();
}
