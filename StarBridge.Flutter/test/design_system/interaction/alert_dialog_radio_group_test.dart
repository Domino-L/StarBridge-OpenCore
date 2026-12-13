import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_alert_dialog.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_dialog.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_radio_group.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import 'interaction_batch3i_test.dart' show scopedApp;

void main() {
  for (final suite in InteractionSuite.values) {
    testWidgets('${suite.name}: alert dialog closes with a result', (t) async {
      Object? result;
      await t.pumpWidget(
        scopedApp(
          Builder(
            builder: (context) => StarBridgeActionButton(
              controlKey: const Key('open'),
              onActivate: (source) async {
                result = await showStarBridgeDialog<Object?>(
                  context,
                  source: source,
                  builder: (_) => StarBridgeAlertDialog(
                    title: '删除方案？',
                    message: '删除后无法恢复。',
                    actions: [
                      const StarBridgeDialogAction.close(
                        label: '取消',
                        controlKey: Key('cancel'),
                        result: false,
                      ),
                      StarBridgeDialogAction(
                        label: '删除',
                        controlKey: const Key('delete'),
                        kind: StarBridgeActionKind.danger,
                        onActivate: (source) => dismissStarBridgeDialog(
                          context,
                          source: source,
                          result: true,
                        ),
                      ),
                    ],
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
          suite,
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('open')));
      await t.pumpAndSettle();
      expect(find.text('删除后无法恢复。'), findsOneWidget);
      // Actions are StarBridge buttons (plus the opener).
      expect(find.byType(StarBridgeActionButton), findsNWidgets(3));
      await t.tap(find.byKey(const Key('cancel')));
      await t.pumpAndSettle();
      expect(result, false);
    });

    testWidgets('${suite.name}: disabled dialog action shows its reason', (
      t,
    ) async {
      await t.pumpWidget(
        scopedApp(
          const StarBridgeAlertDialog(
            title: '发布活动',
            actions: [
              StarBridgeDialogAction.close(label: '取消'),
              StarBridgeDialogAction(
                label: '发布',
                disabledReason: '先填写标题',
                kind: StarBridgeActionKind.primary,
              ),
            ],
          ),
          suite,
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('先填写标题'), findsOneWidget);
      // The reason sits in the body, so the action row stays one row.
      expect(
        t.getRect(find.text('先填写标题')).bottom,
        lessThanOrEqualTo(t.getRect(find.text('取消')).top),
      );
      expect(
        t.getRect(find.text('取消')).center.dy,
        closeTo(t.getRect(find.text('发布')).center.dy, 1),
      );
    });

    testWidgets('${suite.name}: radio group selects without moving', (t) async {
      final semantics = t.ensureSemantics();
      final beforeGroup = FocusNode();
      final afterGroup = FocusNode();
      addTearDown(beforeGroup.dispose);
      addTearDown(afterGroup.dispose);
      var value = 'a';
      late StateSetter set;
      await t.pumpWidget(
        scopedApp(
          StatefulBuilder(
            builder: (context, setState) {
              set = setState;
              return SizedBox(
                width: 400,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Focus(
                      focusNode: beforeGroup,
                      child: const SizedBox(height: 16, width: 400),
                    ),
                    StarBridgeRadioGroup<String>(
                      value: value,
                      onChanged: (v) => setState(() => value = v),
                      options: const [
                        StarBridgeRadioOption(
                          value: 'a',
                          title: '允许',
                          subtitle: '只在本机统计',
                          controlKey: Key('a'),
                        ),
                        StarBridgeRadioOption(
                          value: 'b',
                          title: '不允许',
                          controlKey: Key('b'),
                        ),
                        StarBridgeRadioOption(
                          value: 'c',
                          title: '在线模式',
                          enabled: false,
                          disabledReason: '登录后可用',
                          controlKey: Key('c'),
                        ),
                      ],
                    ),
                    Focus(
                      focusNode: afterGroup,
                      child: const SizedBox(height: 16, width: 400),
                    ),
                  ],
                ),
              );
            },
          ),
          suite,
        ),
      );
      await t.pumpAndSettle();
      final before = [
        for (final k in 'abc'.split('')) t.getRect(find.byKey(Key(k))),
      ];
      await t.tap(find.byKey(const Key('b')));
      await t.pumpAndSettle();
      expect(value, 'b');
      expect([
        for (final k in 'abc'.split('')) t.getRect(find.byKey(Key(k))),
      ], before);
      await t.tap(find.byKey(const Key('c')), warnIfMissed: false);
      await t.pumpAndSettle();
      expect(value, 'b', reason: 'unavailable option does not select');
      expect(find.text('登录后可用'), findsOneWidget);

      beforeGroup.requestFocus();
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      final optionB = find.bySemanticsLabel('不允许');
      expect(optionB, findsOneWidget);
      expect(
        t.getSemantics(optionB),
        matchesSemantics(
          label: '不允许',
          hasCheckedState: true,
          isChecked: true,
          hasEnabledState: true,
          isEnabled: true,
          isFocusable: true,
          isFocused: true,
          isInMutuallyExclusiveGroup: true,
          hasTapAction: true,
        ),
      );
      expect(
        t.getSemantics(find.bySemanticsLabel('在线模式, 登录后可用')),
        matchesSemantics(
          label: '在线模式, 登录后可用',
          hasCheckedState: true,
          hasEnabledState: true,
          isInMutuallyExclusiveGroup: true,
        ),
      );

      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pumpAndSettle();
      expect(value, 'a', reason: 'Down skips c and wraps to a');
      expect(
        t.getSemantics(find.bySemanticsLabel('允许, 只在本机统计')),
        matchesSemantics(
          label: '允许, 只在本机统计',
          hasCheckedState: true,
          isChecked: true,
          hasEnabledState: true,
          isEnabled: true,
          isFocusable: true,
          isFocused: true,
          isInMutuallyExclusiveGroup: true,
          hasTapAction: true,
        ),
      );
      await t.sendKeyEvent(LogicalKeyboardKey.space);
      await t.pumpAndSettle();
      expect(value, 'a');

      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      expect(afterGroup.hasPrimaryFocus, isTrue);

      set(() => value = 'c');
      beforeGroup.requestFocus();
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      expect(value, 'c', reason: 'Tab moves focus without changing selection');
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(value, 'a', reason: 'Enter selects the first available option');
      // Disposed in the body: end-of-test checks run before tear-downs.
      semantics.dispose();
    });

    for (final backward in [false, true]) {
      final key = backward ? 'Shift+Tab' : 'Tab';
      testWidgets(
        '${suite.name}: $key leaves the radio group after external selection',
        (t) async {
          final semantics = t.ensureSemantics();
          final beforeGroup = FocusNode();
          final afterGroup = FocusNode();
          addTearDown(beforeGroup.dispose);
          addTearDown(afterGroup.dispose);
          final initial = backward ? 'b' : 'a';
          var value = initial;
          late StateSetter set;

          Future<void> tab() async {
            if (backward) {
              await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
            }
            try {
              await t.sendKeyEvent(LogicalKeyboardKey.tab);
            } finally {
              if (backward) {
                await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
              }
            }
            await t.pump();
          }

          try {
            await t.pumpWidget(
              scopedApp(
                StatefulBuilder(
                  builder: (context, setState) {
                    set = setState;
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Focus(
                          focusNode: beforeGroup,
                          child: const SizedBox(width: 400, height: 16),
                        ),
                        StarBridgeRadioGroup<String>(
                          value: value,
                          onChanged: (_) => fail('Tab changed the selection'),
                          options: const [
                            StarBridgeRadioOption(value: 'a', title: 'A'),
                            StarBridgeRadioOption(value: 'b', title: 'B'),
                          ],
                        ),
                        Focus(
                          focusNode: afterGroup,
                          child: const SizedBox(width: 400, height: 16),
                        ),
                      ],
                    );
                  },
                ),
                suite,
              ),
            );
            final entry = backward ? afterGroup : beforeGroup;
            final exit = backward ? beforeGroup : afterGroup;
            entry.requestFocus();
            await t.pump();
            await tab();
            final option = find.bySemanticsLabel(initial.toUpperCase());
            final focusedOption = FocusManager.instance.primaryFocus;
            expect(
              t
                  .getSemantics(option)
                  .getSemanticsData()
                  .flagsCollection
                  .isFocused
                  .toBoolOrNull(),
              isTrue,
            );

            set(() => value = backward ? 'a' : 'b');
            await t.pump();
            expect(FocusManager.instance.primaryFocus, same(focusedOption));
            await tab();
            expect(exit.hasPrimaryFocus, isTrue);
          } finally {
            semantics.dispose();
          }
        },
      );
    }
  }
}
