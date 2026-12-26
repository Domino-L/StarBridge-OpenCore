import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_alert_dialog.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_checkbox_tile.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_dialog.dart';
import 'package:starbridge_flutter/features/settings/community_sharing.dart';
import 'package:starbridge_flutter/features/settings/community_join_answer.dart';
import 'package:starbridge_flutter/features/settings/community_sharing_dialog.dart';
import 'package:starbridge_flutter/features/settings/event_scope_editor.dart';
import 'package:starbridge_flutter/features/settings/help_support_waiting.dart';

import 'interaction_batch3do_test.dart' as fixture;

final sharingTarget = CommunitySharingTarget(
  code: 'B',
  name: 'Organization B',
  joinedAt: '2026-09-30T00:00:00Z',
);

class SharingProbe {
  final calls = <String>[];
  final fields = <int>[];
  final hangar = <bool>[];
  final events = <EventSharingChoice>[];
  final gates = List.generate(3, (_) => Completer<bool>());
  // JOIN-SHARING FIX3: 共享范围先保存，活动与机库随后独立保存。
  static const order = ['status', 'events', 'hangar'];
  CommunitySharingDialog dialog() => CommunitySharingDialog(
    target: sharingTarget,
    shown: () => JoinShown(sharingTarget.choice(fields: 0)),
    offersHangar: true,
    offersEvents: true,
    onConfirm: (answer, _) async {
      final result = JoinResult();
      calls.add('status');
      fields.add(answer.fields);
      result
        ..events = false
        ..hangar = false;
      if (!(result.scope = await gates[0].future)) return result;
      calls.add('events');
      events.add(answer.events);
      result.events = await gates[1].future;
      calls.add('hangar');
      hangar.add(answer.hangar);
      result.hangar = await gates[2].future;
      return result;
    },
  );
}

Future<void> openSharing(
  WidgetTester tester,
  Widget dialog,
  InteractionSuite suite, {
  bool reduce = false,
  bool light = false,
}) async {
  await tester.pumpWidget(
    fixture.scopedApp(
      Builder(
        builder: (context) => GestureDetector(
          onTap: () => showStarBridgeDialog<void>(
            context,
            source: InteractionSource.programmatic,
            barrierDismissible: false,
            builder: (_) => dialog,
          ),
          child: const Text('Open'),
        ),
      ),
      suite,
      reduce: reduce,
      light: light,
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

Widget sharingApp(
  Widget dialog,
  InteractionSuite suite, {
  bool reduce = false,
  bool light = false,
  double scale = 1,
  Locale locale = const Locale('zh', 'CN'),
}) {
  final base = fixture.scopedApp(
    Builder(
      builder: (context) => GestureDetector(
        onTap: () => showStarBridgeDialog<void>(
          context,
          source: InteractionSource.programmatic,
          barrierDismissible: false,
          builder: (_) => dialog,
        ),
        child: const Text('Open'),
      ),
    ),
    suite,
    reduce: reduce,
    light: light,
    locale: locale,
  ) as MaterialApp;
  return RepaintBoundary(
    key: const Key('3dp-frame'),
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: locale,
      supportedLocales: base.supportedLocales,
      localizationsDelegates: base.localizationsDelegates,
      theme: base.theme,
      themeAnimationDuration: Duration.zero,
      home: base.home,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: base.builder!(context, child),
      ),
    ),
  );
}

StarBridgeActionButton sharingAction(WidgetTester t, String action) =>
    t.widget<StarBridgeActionButton>(
      find.descendant(
        of: find.byWidgetPredicate(
          (w) =>
              w is StarBridgeAlertDialog &&
              w.key == const Key('community-sharing-dialog'),
        ),
        matching: find.byWidgetPredicate(
          (w) =>
              w is StarBridgeActionButton &&
              w.controlKey == Key('community-sharing-$action'),
        ),
      ),
    );

Future<void> submit(
  WidgetTester t,
  String source, {
  String action = 'confirm',
}) => fixture.act(
  t,
  find.byKey(Key('community-sharing-$action')),
  source,
  action == 'none' ? '不共享' : '确认共享',
);

void main() {
  setUpAll(fixture.loadFonts);
  for (final suite in InteractionSuite.values) {
    for (final source in ['pointer', 'keyboard', 'reader']) {
      testWidgets(
        '${suite.name}/$source staged pending never skips or duplicates consent',
        (t) async {
          fixture.size(t, const Size(960, 900));
          final semantics = t.ensureSemantics();
          try {
            final p = SharingProbe();
            await openSharing(t, p.dialog(), suite);
            expect(p.calls, isEmpty);
            final old = sharingAction(t, 'confirm').onActivate!;
            await submit(t, source);
            await t.pump();
            old(InteractionSource.pointer);
            expect(p.calls, ['status']);
            expect(p.fields, [15]);
            final wait = t.widget<HelpSupportWaiting>(
              find.byType(HelpSupportWaiting),
            );
            expect(
              wait.source,
              source == 'pointer'
                  ? InteractionSource.pointer
                  : InteractionSource.keyboard,
            );
            expect(sharingAction(t, 'confirm').onActivate, isNull);
            expect(sharingAction(t, 'none').onActivate, isNull);
            for (final checkbox in t.widgetList<StarBridgeCheckboxTile>(
              find.byType(StarBridgeCheckboxTile),
            )) {
              expect(checkbox.onChanged, isNull);
            }
            expect(
              find.byType(SuiteProgressBar),
              source == 'pointer' ? findsOneWidget : findsNothing,
            );
            await t.sendKeyEvent(LogicalKeyboardKey.escape);
            await t.tapAt(const Offset(4, 4));
            await t.pump();
            expect(find.byType(CommunitySharingDialog), findsOneWidget);
            p.gates[0].complete(true);
            await t.pump();
            expect(p.calls, ['status', 'events']);
            expect(p.events.single.effectiveTypes, EventSharingChoice.allTypes);
            p.gates[1].complete(true);
            await t.pump();
            expect(p.calls, SharingProbe.order);
            expect(p.hangar, [true]);
            final route = ModalRoute.of(
              t.element(find.byType(CommunitySharingDialog)),
            )!;
            p.gates[2].complete(true);
            await t.pump();
            if (source != 'pointer') {
              expect(route.animation!.value, 0);
              await t.pump();
              expect(
                find.byType(CommunitySharingDialog),
                findsNothing,
                reason: 'Keyboard/reader completion has no route exit tail.',
              );
            }
            await t.pumpAndSettle();
            expect(find.byType(CommunitySharingDialog), findsNothing);
            expect(t.takeException(), isNull);
          } finally {
            semantics.dispose();
          }
        },
      );
    }
    for (final failedStage in [0, 1, 2]) {
      testWidgets(
        '${suite.name} failure $failedStage preserves choices for explicit retry',
        (t) async {
          fixture.size(t, const Size(960, 900));
          final p = SharingProbe();
          await openSharing(t, p.dialog(), suite);
          final server = find.byKey(const Key('community-sharing-8'));
          await t.ensureVisible(server);
          await t.pumpAndSettle();
          await t.tap(server);
          await t.pump();
          await submit(t, 'pointer');
          await t.pump();
          // CONSENT-STATE #15
          // 范围失败时保留活动和机库正向选择，等用户显式重试。
          for (var stage = 0; stage < 3; stage++) {
            p.gates[stage].complete(stage != failedStage);
            await t.pump();
          }
          await t.pumpAndSettle();
          expect(p.calls, failedStage == 0 ? ['status'] : SharingProbe.order);
          if (failedStage == 0) {
            expect(p.events, isEmpty);
            expect(p.hangar, isEmpty);
            for (final choice in ['events', 'hangar']) {
              expect(
                t
                    .widget<StarBridgeCheckboxTile>(
                      find.byKey(Key('community-sharing-$choice')),
                    )
                    .value,
                isTrue,
              );
            }
          }
          expect(find.byType(HelpSupportWaiting), findsNothing);
          expect(
            t
                .widget<StarBridgeCheckboxTile>(
                  find.byKey(const Key('community-sharing-8')),
                )
                .value,
            isFalse,
          );
          expect(sharingAction(t, 'confirm').onActivate, isNotNull);
          final strings = AppStrings.of(
            t.element(find.byType(CommunitySharingDialog)),
          );
          const labels = [
            'privacy.community.scopeLabel',
            'settings.privacy.events.title',
            'privacy.local.hangar',
          ];
          expect(
            find.text(
              '${strings.text(labels[failedStage])} · '
              '${strings.text('privacy.community.failed')}',
            ),
            findsOneWidget,
          );
          expect(p.fields, [7]);
          p.gates[failedStage] = Completer<bool>();
          await submit(t, 'pointer');
          await t.pump();
          expect(
            p.calls,
            failedStage == 0
                ? ['status', 'status']
                // Each press goes through all of it again.
                : [
                    ...SharingProbe.order,
                    ...SharingProbe.order.take(failedStage + 1),
                  ],
          );
          p.gates[failedStage].complete(true);
          await t.pumpAndSettle();
          expect(p.fields, [7, 7]);
          if (failedStage == 0) {
            expect(p.calls, ['status', 'status', 'events', 'hangar']);
            expect(p.events.single.effectiveTypes, EventSharingChoice.allTypes);
            expect(p.hangar, [true]);
          }
          expect(find.byType(CommunitySharingDialog), findsNothing);
          await t.pumpWidget(const SizedBox());
        },
      );
      testWidgets(
        '${suite.name} unmount during stage $failedStage leaves the next route alone',
        (t) async {
          fixture.size(t, const Size(960, 900));
          final p = SharingProbe();
          await openSharing(t, p.dialog(), suite);
          await submit(t, 'pointer');
          await t.pump();
          for (var stage = 0; stage < failedStage; stage++) {
            p.gates[stage].complete(true);
            await t.pump();
          }
          await t.pumpWidget(const SizedBox());
          await t.pumpWidget(const MaterialApp(home: Text('New owner')));
          p.gates[failedStage].complete(true);
          await t.pumpAndSettle();
          expect(find.text('New owner'), findsOneWidget);
          expect(t.takeException(), isNull);
        },
      );
    }
    testWidgets('${suite.name} none is an explicit three-owner refusal', (
      t,
    ) async {
      fixture.size(t, const Size(960, 900));
      final p = SharingProbe();
      await openSharing(t, p.dialog(), suite);
      await submit(t, 'pointer', action: 'none');
      await t.pump();
      expect(p.fields, [0]);
      for (var stage = 0; stage < 3; stage++) {
        p.gates[stage].complete(true);
        await t.pump();
      }
      await t.pumpAndSettle();
      expect(p.calls, SharingProbe.order);
      expect(p.events.single.enabled, isFalse);
      expect(p.hangar, [false]);
    });
    testWidgets(
      '${suite.name} unavailable optional owners remain disabled without writes on open',
      (t) async {
        fixture.size(t, const Size(960, 900));
        final fields = <int>[];
        await openSharing(
          t,
          CommunitySharingDialog(
            target: sharingTarget,
            shown: () => JoinShown(sharingTarget.choice(fields: 0)),
            onConfirm: (answer, _) async {
              fields.add(answer.fields);
              return JoinResult()..scope = true;
            },
          ),
          suite,
        );
        for (final key in [
          'hangar',
          'events',
          'event-presence',
          'event-life',
        ]) {
          final checkbox = t.widget<StarBridgeCheckboxTile>(
            find.byKey(Key('community-sharing-$key')),
          );
          expect(checkbox.onChanged, isNull);
          expect(checkbox.value, isFalse);
        }
        expect(fields, isEmpty);
        await t.pumpWidget(const SizedBox());
      },
    );
  }
}
