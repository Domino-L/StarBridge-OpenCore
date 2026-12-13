import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/shared/guide/guide_controller.dart';
import 'package:starbridge_flutter/shared/guide/guide_copy.dart';
import 'package:starbridge_flutter/shared/guide/guide_scope.dart';
import 'package:starbridge_flutter/shared/guide/guide_settings_section.dart';
import 'package:starbridge_flutter/shared/guide/guide_state.dart';

import '../../features/friends/social_layout_test.dart' show app;

final class _Port implements GuideStatePort {
  GuideState state = const GuideState(
    available: true,
    eligible: true,
    seen: {'tip.fleet'},
    dismissed: true,
    collapsed: true,
    celebrated: true,
  );
  bool available = true;
  @override
  bool get supported => available;
  final pending = <(List<GuideOp>, Completer<GuideState>)>[];
  @override
  Future<GuideState> read() async => state;
  @override
  Future<GuideState> update(List<GuideOp> ops) {
    final reply = Completer<GuideState>();
    pending.add((ops, reply));
    return reply.future;
  }

  void succeed(int index) {
    final (ops, reply) = pending[index];
    for (final op in ops) {
      state = state.apply(op);
    }
    reply.complete(state);
  }
}

const _copy = GuideCopy(Locale('zh', 'CN'));

Future<GuideController> _pump(WidgetTester tester, _Port port) async {
  final controller = GuideController(port);
  final online = ValueNotifier(true);
  final local = ValueNotifier(false);
  final hub = GuideHub(
    controller: controller,
    online: online,
    localMode: local,
    navigate: (_) {},
  );
  addTearDown(() {
    hub.dispose();
    controller.dispose();
    online.dispose();
    local.dispose();
  });
  await tester.pumpWidget(
    app(
      GuideScope(
        hub: hub,
        child: GuideSettingsSection(
          panel: (title, subtitle, child) =>
              Column(children: [Text(title), child]),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

void main() {
  for (final key in ['resetTips', 'resetChecklist']) {
    testWidgets('$key save failure shows failure instead of completion', (
      tester,
    ) async {
      final port = _Port();
      final controller = await _pump(tester, port);
      await tester.tap(find.byKey(Key('guide-settings-$key')));
      await tester.pump();
      expect(port.pending, hasLength(1));
      expect(find.text(_copy.text('settings.done')), findsNothing);
      expect(find.text(_copy.text('settings.saveFailed')), findsNothing);
      port.pending.single.$2.completeError(StateError('write failed'));
      await tester.pumpAndSettle();
      expect(find.text(_copy.text('settings.done')), findsNothing);
      expect(find.text(_copy.text('settings.saveFailed')), findsOneWidget);
      if (key == 'resetTips') {
        expect(controller.value.seen, isEmpty);
        expect(port.state.seen, isNotEmpty);
      } else {
        expect(controller.value.dismissed, isFalse);
        expect(port.state.dismissed, isTrue);
      }
    });

    testWidgets('$key save success shows completion only after reply', (
      tester,
    ) async {
      final port = _Port();
      await _pump(tester, port);
      await tester.tap(find.byKey(Key('guide-settings-$key')));
      await tester.pump();
      expect(find.text(_copy.text('settings.done')), findsNothing);
      port.succeed(0);
      await tester.pumpAndSettle();
      expect(find.text(_copy.text('settings.done')), findsOneWidget);
      expect(find.text(_copy.text('settings.saveFailed')), findsNothing);
    });

    testWidgets('$key retry persists the reset after a failed save', (
      tester,
    ) async {
      final port = _Port();
      await _pump(tester, port);
      final button = find.byKey(Key('guide-settings-$key'));
      await tester.tap(button);
      await tester.pump();
      port.pending.single.$2.completeError(StateError('write failed'));
      await tester.pumpAndSettle();
      expect(find.text(_copy.text('settings.saveFailed')), findsOneWidget);
      await tester.tap(button);
      await tester.pump();
      expect(
        port.pending,
        hasLength(2),
        reason: 'session overlay must not skip retry',
      );
      expect(find.text(_copy.text('settings.done')), findsNothing);
      expect(find.text(_copy.text('settings.saveFailed')), findsNothing);
      port.succeed(1);
      await tester.pumpAndSettle();
      expect(find.text(_copy.text('settings.done')), findsOneWidget);
      expect(find.text(_copy.text('settings.saveFailed')), findsNothing);
      expect(
        key == 'resetTips' ? port.state.seen.isEmpty : !port.state.dismissed,
        isTrue,
      );
    });
  }

  test('unchanged resets succeed without writing', () async {
    final port = _Port()..state = const GuideState(available: true);
    final controller = GuideController(port);
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(await controller.resetSeen(), isTrue);
    expect(await controller.resetChecklist(), isTrue);
    expect(port.pending, isEmpty);
  });

  test('unavailable host and unsupported port return false', () async {
    final port = _Port()..state = GuideState.unavailable;
    final controller = GuideController(port);
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(await controller.resetSeen(), isFalse);
    expect(await controller.resetChecklist(), isFalse);
    port.state = const GuideState(available: true);
    await controller.refresh();
    port.available = false;
    expect(await controller.resetSeen(), isFalse);
    expect(await controller.resetChecklist(), isFalse);
    expect(port.pending, isEmpty);
  });

  testWidgets(
    'unavailable update reply shows failure and permits a real retry',
    (tester) async {
      final port = _Port();
      await _pump(tester, port);
      final button = find.byKey(const Key('guide-settings-resetTips'));
      await tester.tap(button);
      await tester.pump();
      port.pending.single.$2.complete(GuideState.unavailable);
      await tester.pumpAndSettle();
      expect(find.text(_copy.text('settings.done')), findsNothing);
      expect(find.text(_copy.text('settings.saveFailed')), findsOneWidget);
      await tester.tap(button);
      await tester.pump();
      expect(port.pending, hasLength(2));
      port.succeed(1);
      await tester.pumpAndSettle();
      expect(find.text(_copy.text('settings.done')), findsOneWidget);
    },
  );
}
