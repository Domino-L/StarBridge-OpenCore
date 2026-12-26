import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/user_focus_read_trigger.dart';
import 'package:starbridge_flutter/platform/window/native_viewport_visibility.dart';

import '../../_support/social_test_app.dart';

void main() {
  testWidgets('主窗口未传作用域时按下即读一次，Tab 移入仍触发', (tester) async {
    final before = FocusNode(), field = FocusNode();
    addTearDown(before.dispose);
    addTearDown(field.dispose);
    var reads = 0;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(
      socialTestApp(
        const Locale('en'),
        NativeViewportScope(
          active: true,
          child: Column(
            children: [
              Focus(focusNode: before, child: const SizedBox.square(dimension: 40)),
              UserFocusReadTrigger(
                focus: field,
                onUserFocus: () => reads++,
                child: Focus(
                  focusNode: field,
                  child: const MouseRegion(child: SizedBox.square(dimension: 40)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    // Let socialTestApp finish loading its async localizations before lookup.
    await tester.pump();
    final trigger = find.byType(UserFocusReadTrigger);
    expect(trigger, findsOneWidget);
    final child = tester.widget<UserFocusReadTrigger>(trigger).child;
    final wrapper = find.descendant(
      of: trigger,
      matching: find.byWidgetPredicate(
        (widget) => widget is Listener && identical(widget.child, child),
      ),
    );
    expect(wrapper, findsOneWidget);
    final listener = tester.widget<Listener>(wrapper);
    expect(listener.onPointerMove, isNull);
    expect(listener.onPointerCancel, isNull);
    expect(listener.onPointerUp, isNull);
    final press = await tester.startGesture(tester.getCenter(trigger));
    expect(reads, 1);
    await press.up();
    await tester.pump();
    expect(reads, 1);
    before.requestFocus();
    await tester.pump();
    expect(before.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(field.hasPrimaryFocus, isTrue);
    expect(reads, 2);
  });

  testWidgets('only traversal into the field counts, never later refocus', (
    tester,
  ) async {
    final before = FocusNode(), field = FocusNode();
    addTearDown(before.dispose);
    addTearDown(field.dispose);
    var reads = 0;
    Widget surface(bool active) => socialTestApp(
      const Locale('en'),
      NativeViewportScope(
        active: active,
        child: Column(
          children: [
            Focus(focusNode: before, child: const SizedBox.square(dimension: 40)),
            UserFocusReadTrigger(
              focus: field,
              onUserFocus: () => reads++,
              child: Focus(
                focusNode: field,
                child: const SizedBox.square(dimension: 40),
              ),
            ),
          ],
        ),
      ),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(surface(true));
    before.requestFocus();
    await tester.pump();
    expect(before.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(field.hasPrimaryFocus, isTrue);
    expect(reads, 1);
    before.requestFocus();
    await tester.pump();
    field.requestFocus();
    await tester.pump();
    expect(reads, 1);
    await tester.pumpWidget(surface(false));
    before.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(reads, 1);
  });
}
