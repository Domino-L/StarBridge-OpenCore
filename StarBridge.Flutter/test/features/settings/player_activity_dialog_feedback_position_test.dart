import 'dart:async';

import 'package:flutter/foundation.dart' show precisionErrorTolerance;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/settings/player_activity_controller.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../friends/social_layout_test.dart' show size;
import 'player_activity_test.dart' show app, data;

const _window = Size(900, 560);
const _testButton = Key('player-activity-test');
const _closeButton = Key('player-activity-close');
const _reloadButton = Key('player-activity-reload');

void _expectFixedFeedback(WidgetTester tester, Finder feedback, Key buttonKey) {
  expect(feedback.hitTestable(), findsOneWidget);
  expect(
    find.ancestor(of: feedback, matching: find.byType(SingleChildScrollView)),
    findsNothing,
  );
  expect(
    find.ancestor(
      of: feedback,
      matching: find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.liveRegion == true,
      ),
    ),
    findsOneWidget,
  );
  final bounds = tester.getRect(feedback);
  expect(bounds.left, greaterThanOrEqualTo(0));
  expect(bounds.right, lessThanOrEqualTo(_window.width));
  expect(bounds.top, greaterThanOrEqualTo(0));
  expect(bounds.bottom, lessThanOrEqualTo(_window.height));

  final button = find.byKey(buttonKey);
  expect(button.hitTestable(), findsOneWidget);
  expect(tester.getRect(button).top - bounds.bottom, inInclusiveRange(0, 80));
}

void _expectFeedbackInViewport(
  WidgetTester tester,
  Finder feedback,
  ScrollableState outerScroll,
  Size window,
) {
  expect(feedback.hitTestable(), findsOneWidget);
  final bounds = tester.getRect(feedback);
  final viewport = tester.getRect(find.byWidget(outerScroll.widget));
  final visible = viewport.intersect(Offset.zero & window).intersect(bounds);
  expect(visible.width, closeTo(bounds.width, precisionErrorTolerance));
  expect(visible.height, closeTo(bounds.height, precisionErrorTolerance));
}

void main() {
  testWidgets('player activity test success stays above the dialog buttons', (
    tester,
  ) async {
    size(tester, _window);
    var sends = 0;
    final controller = PlayerActivityController((name, _) async {
      if (name == 'playerActivity.test') {
        sends++;
        return {'schemaVersion': 1, 'submitted': true, 'reason': 'submitted'};
      }
      return data();
    }, generation: () => 1);
    addTearDown(controller.dispose);
    await tester.pumpWidget(app(controller));
    await tester.pumpAndSettle();

    final formScroll = find.byType(SingleChildScrollView);
    final scrollable = find.descendant(
      of: formScroll,
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(scrollable).position;
    expect(position.maxScrollExtent, greaterThan(0));
    expect(position.pixels, 0);

    final feedback = find.text('测试提醒已发送。');
    expect(feedback, findsNothing);
    final testButton = find.byKey(_testButton);
    expect(testButton.hitTestable(), findsOneWidget);
    await tester.tap(testButton);
    await tester.pumpAndSettle();

    expect(sends, 1);
    _expectFixedFeedback(tester, feedback, _testButton);
    _expectFixedFeedback(tester, feedback, _closeButton);
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    _expectFixedFeedback(tester, feedback, _closeButton);
  });

  testWidgets('player activity save error stays above Reload and Close', (
    tester,
  ) async {
    size(tester, _window);
    var saves = 0;
    final controller = PlayerActivityController((name, _) async {
      if (name == 'playerActivity.save') {
        saves++;
        throw StateError('synthetic save failure');
      }
      return data();
    }, generation: () => 1);
    addTearDown(controller.dispose);
    await tester.pumpWidget(app(controller));
    await tester.pumpAndSettle();

    final feedback = find.text('暂时无法完成操作，请重新读取设置。');
    expect(feedback, findsNothing);
    final enabled = find.byKey(
      const Key('notification-player-activity-enabled'),
    );
    await tester.ensureVisible(enabled);
    await tester.tap(enabled);
    await tester.pumpAndSettle();

    expect(saves, 1);
    _expectFixedFeedback(tester, feedback, _reloadButton);
    _expectFixedFeedback(tester, feedback, _closeButton);
  });

  testWidgets('large activity result lets the whole short dialog scroll', (
    tester,
  ) async {
    const window = Size(480, 220);
    size(tester, window);
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    var sends = 0;
    var saves = 0;
    final controller = PlayerActivityController((name, _) async {
      if (name == 'playerActivity.test') {
        sends++;
        throw StateError('synthetic delivery failure');
      }
      if (name == 'playerActivity.save') saves++;
      return data();
    }, generation: () => 1);
    addTearDown(controller.dispose);
    await tester.pumpWidget(app(controller));
    await tester.pumpAndSettle();

    final test = find.byKey(_testButton);
    await tester.ensureVisible(test);
    await tester.pumpAndSettle();
    await tester.tap(test);
    await tester.pumpAndSettle();
    expect(sends, 1);

    final feedback = find.text('测试提醒暂时未能发送，请稍后再试。设置仍可编辑。');
    expect(feedback, findsOneWidget);
    await Scrollable.ensureVisible(tester.element(feedback), alignment: 0.5);
    await tester.pumpAndSettle();
    expect(feedback.hitTestable(), findsOneWidget);

    final close = find.byKey(_closeButton);
    final outerScroll = Scrollable.of(tester.element(close));
    final position = outerScroll.position;
    expect(position.maxScrollExtent, greaterThan(0));
    position.jumpTo(position.minScrollExtent);
    await tester.pumpAndSettle();
    expect(close.hitTestable(), findsNothing);
    final viewport = find.byWidget(outerScroll.widget);
    for (final button in [test, close]) {
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(position.minScrollExtent));
      expect(button.hitTestable(), findsOneWidget);
      final bounds = tester.getRect(button);
      expect((Offset.zero & window).intersect(bounds), bounds);
      final visible = tester.getRect(viewport).intersect(bounds);
      expect(visible.width, closeTo(bounds.width, precisionErrorTolerance));
      expect(visible.height, closeTo(bounds.height, precisionErrorTolerance));
    }

    final actionsOffset = position.pixels;
    final enabled = find.byKey(
      const Key('notification-player-activity-enabled'),
    );
    await Scrollable.ensureVisible(tester.element(enabled), alignment: 0.5);
    await tester.pumpAndSettle();
    expect(position.pixels, lessThan(actionsOffset));

    // The switch face ignores pointer events. Its row handles taps.
    final enabledRow = find.ancestor(
      of: enabled,
      matching: find.byType(SuitePressable),
    );
    expect(enabledRow.hitTestable(), findsOneWidget);
    final switchCenter = tester.getCenter(enabled);
    expect(tester.getRect(viewport).contains(switchCenter), isTrue);
    await tester.tapAt(switchCenter);
    await tester.pumpAndSettle();
    expect(saves, 1);
  });

  testWidgets(
    'new activity result is fully visible after whole dialog scrolls',
    (tester) async {
      const window = Size(480, 360);
      size(tester, window);
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      // Leave enough height for the fixed footer until the feedback appears.
      tester.view.viewInsets = const FakeViewPadding(bottom: 100);
      addTearDown(tester.view.resetViewInsets);
      var sends = 0;
      final controller = PlayerActivityController((name, _) async {
        if (name == 'playerActivity.test') {
          sends++;
          return {'schemaVersion': 1, 'submitted': true, 'reason': 'submitted'};
        }
        return data();
      }, generation: () => 1);
      addTearDown(controller.dispose);
      await tester.pumpWidget(app(controller));
      await tester.pumpAndSettle();

      final feedback = find.text('测试提醒已发送。');
      final testButton = find.byKey(_testButton);
      final outerScroll = Scrollable.of(tester.element(testButton));
      expect(feedback, findsNothing);
      expect(testButton.hitTestable(), findsOneWidget);
      expect(
        outerScroll.position.maxScrollExtent,
        closeTo(0, precisionErrorTolerance),
      );

      await tester.tap(testButton);
      await tester.pumpAndSettle();

      expect(sends, 1);
      expect(outerScroll.position.maxScrollExtent, greaterThan(0));
      expect(
        outerScroll.position.pixels,
        greaterThan(outerScroll.position.minScrollExtent),
      );
      expect(feedback.hitTestable(), findsOneWidget);
      final bounds = tester.getRect(feedback);
      final viewport = tester.getRect(find.byWidget(outerScroll.widget));
      final visible = viewport
          .intersect(Offset.zero & window)
          .intersect(bounds);
      expect(visible.width, closeTo(bounds.width, precisionErrorTolerance));
      expect(visible.height, closeTo(bounds.height, precisionErrorTolerance));
    },
  );

  testWidgets('existing activity result is fully visible after resizing', (
    tester,
  ) async {
    size(tester, _window);
    const window = Size(480, 360);
    final controller = PlayerActivityController((name, _) async {
      if (name == 'playerActivity.test') {
        return {'schemaVersion': 1, 'submitted': true, 'reason': 'submitted'};
      }
      return data();
    }, generation: () => 1);
    addTearDown(controller.dispose);
    await tester.pumpWidget(app(controller));
    await tester.pumpAndSettle();

    final testButton = find.byKey(_testButton);
    final feedback = find.text('测试提醒已发送。');
    expect(testButton.hitTestable(), findsOneWidget);
    await tester.tap(testButton);
    await tester.pumpAndSettle();
    _expectFixedFeedback(tester, feedback, _testButton);
    final outerScroll = Scrollable.of(tester.element(testButton));
    expect(
      outerScroll.position.maxScrollExtent,
      closeTo(0, precisionErrorTolerance),
    );

    tester.view.physicalSize = window;
    // Use the same constrained dialog height as the result-arrival case.
    tester.view.viewInsets = const FakeViewPadding(bottom: 100);
    addTearDown(tester.view.resetViewInsets);
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();

    expect(outerScroll.position.maxScrollExtent, greaterThan(0));
    expect(outerScroll.position.pixels, greaterThan(0));
    _expectFeedbackInViewport(tester, feedback, outerScroll, window);
  });

  testWidgets('activity result received during a drag is revealed at idle', (
    tester,
  ) async {
    const window = Size(480, 220);
    size(tester, window);
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final reply = Completer<Map<String, Object?>>();
    var sends = 0;
    final controller = PlayerActivityController((name, _) async {
      if (name == 'playerActivity.test') {
        sends++;
        return reply.future;
      }
      return data();
    }, generation: () => 1);
    addTearDown(controller.dispose);
    await tester.pumpWidget(app(controller));
    await tester.pumpAndSettle();

    final testButton = find.byKey(_testButton);
    final outerScroll = Scrollable.of(tester.element(testButton));
    final position = outerScroll.position;
    expect(position.maxScrollExtent, greaterThan(0));
    await tester.ensureVisible(testButton);
    await tester.pumpAndSettle();
    await tester.tap(testButton);
    await tester.pump();
    expect(sends, 1);

    position.jumpTo(position.minScrollExtent);
    await tester.pump();
    final gesture = await tester.startGesture(
      tester.getCenter(find.byWidget(outerScroll.widget)),
    );
    await gesture.moveBy(
      const Offset(0, -32),
      timeStamp: const Duration(milliseconds: 200),
    );
    await gesture.moveBy(
      const Offset(0, -12),
      timeStamp: const Duration(milliseconds: 400),
    );
    await tester.pump();
    expect(position.isScrollingNotifier.value, isTrue);
    final draggedOffset = position.pixels;
    expect(draggedOffset, greaterThan(position.minScrollExtent));

    reply.complete({
      'schemaVersion': 1,
      'submitted': true,
      'reason': 'submitted',
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final feedback = find.text('测试提醒已发送。');
    expect(feedback, findsOneWidget);
    expect(feedback.hitTestable(), findsNothing);
    expect(position.isScrollingNotifier.value, isTrue);
    expect(position.pixels, draggedOffset);

    await gesture.up(timeStamp: const Duration(milliseconds: 900));
    await tester.pumpAndSettle();
    expect(position.isScrollingNotifier.value, isFalse);
    expect(position.pixels, greaterThan(draggedOffset));
    _expectFeedbackInViewport(tester, feedback, outerScroll, window);
  });

  testWidgets(
    'activity result waits until the pointer braking a fling is released',
    (tester) async {
      const window = Size(480, 220);
      size(tester, window);
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final reply = Completer<Map<String, Object?>>();
      var sends = 0;
      final controller = PlayerActivityController((name, _) async {
        if (name == 'playerActivity.test') {
          sends++;
          return reply.future;
        }
        return data();
      }, generation: () => 1);
      addTearDown(controller.dispose);
      await tester.pumpWidget(app(controller));
      await tester.pumpAndSettle();

      final testButton = find.byKey(_testButton);
      final outerScroll = Scrollable.of(tester.element(testButton));
      final position = outerScroll.position as ScrollPositionWithSingleContext;
      await tester.ensureVisible(testButton);
      await tester.pumpAndSettle();
      await tester.tap(testButton);
      await tester.pump();
      expect(sends, 1);

      position.jumpTo(position.minScrollExtent);
      position.goBallistic(200);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(position.isScrollingNotifier.value, isTrue);
      expect(position.pixels, greaterThan(position.minScrollExtent));

      reply.complete({
        'schemaVersion': 1,
        'submitted': true,
        'reason': 'submitted',
      });
      await tester.pump();
      final feedback = find.text('测试提醒已发送。');
      expect(feedback, findsOneWidget);
      expect(feedback.hitTestable(), findsNothing);
      expect(position.isScrollingNotifier.value, isTrue);

      final gesture = await tester.startGesture(
        tester.getCenter(find.byWidget(outerScroll.widget)),
      );
      // Set up the outer hold explicitly so the test controls when inertia ends.
      final hold = position.hold(() {});
      final heldOffset = position.pixels;
      await tester.pump();
      expect(position.pixels, heldOffset);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 500));
      expect(position.pixels, heldOffset);
      expect(feedback.hitTestable(), findsNothing);

      await gesture.up();
      hold.cancel();
      await tester.pumpAndSettle();
      expect(position.isScrollingNotifier.value, isFalse);
      expect(
        feedback,
        findsOneWidget,
        reason: 'Braking a fling must not trigger a settings change.',
      );
      expect(position.pixels, greaterThan(heldOffset));
      _expectFeedbackInViewport(tester, feedback, outerScroll, window);
    },
  );

  testWidgets('identical activity result is revealed after a quick retry', (
    tester,
  ) async {
    const window = Size(480, 360);
    size(tester, window);
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    tester.view.viewInsets = const FakeViewPadding(bottom: 100);
    addTearDown(tester.view.resetViewInsets);
    var sends = 0;
    final controller = PlayerActivityController((name, _) async {
      if (name == 'playerActivity.test') {
        sends++;
        return {'schemaVersion': 1, 'submitted': true, 'reason': 'submitted'};
      }
      return data();
    }, generation: () => 1);
    addTearDown(controller.dispose);
    await tester.pumpWidget(app(controller));
    await tester.pumpAndSettle();

    final testButton = find.byKey(_testButton);
    final feedback = find.text('测试提醒已发送。');
    final outerScroll = Scrollable.of(tester.element(testButton));
    final position = outerScroll.position;
    expect(testButton.hitTestable(), findsOneWidget);
    await tester.tap(testButton);
    await tester.pumpAndSettle();
    expect(sends, 1);
    _expectFeedbackInViewport(tester, feedback, outerScroll, window);

    position.jumpTo(position.minScrollExtent);
    await tester.pumpAndSettle();
    expect(position.pixels, position.minScrollExtent);
    expect(feedback.hitTestable(), findsNothing);

    // The test button is below the viewport. Complete the retry before pumping
    // a frame so the brief clearing of the result is never rendered.
    expect(await controller.test(), isTrue);
    await tester.pumpAndSettle();

    expect(sends, 2);
    expect(position.pixels, greaterThan(position.minScrollExtent));
    _expectFeedbackInViewport(tester, feedback, outerScroll, window);
  });
}
