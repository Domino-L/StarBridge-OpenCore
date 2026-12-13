import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/common/organization_activity_page.dart';
import 'package:starbridge_flutter/features/common/organization_activity_reader.dart';
import 'package:starbridge_flutter/platform/bridge/activity_scope_handoff.dart'
    show ActivityScopeHandoff;

import '../../_support/organization_activity_wire.dart';
import '../../_support/organization_poll_fixture.dart';
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;

const _target = (type: 'COMMUNITY', id: 'EXAMPLE');

Future<void> _mount(
  WidgetTester tester,
  ActivityWire wire, {
  bool scrolling = false,
}) async {
  size(tester, const Size(1280, 700));
  final page = OrganizationActivityPage(
    title: 'Community',
    session: wire.session,
    target: _target,
  );
  await tester.pumpWidget(
    scopedApp(
      scrolling ? SingleChildScrollView(child: page) : page,
      InteractionSuite.standard,
    ),
  );
  // Finish mounting/localization and paint the asynchronous initial read.
  await tester.pump();
  await tester.pump();
}

Future<void> _unmount(WidgetTester tester, ActivityWire wire) async {
  await tester.pumpWidget(const SizedBox());
  await tester.runAsync(() => wire.session.close());
}

void main() {
  testWidgets('budget backoff keeps a poll and follows each host deadline', (
    tester,
  ) async {
    final wire = ActivityWire()
      ..organizations = [
        {
          'scopeType': _target.type,
          'scopeId': _target.id,
          'polls': [
            {...pollFixture(), 'title': 'Existing poll'},
          ],
        },
      ];
    await _mount(tester, wire);
    expect(find.text('Existing poll'), findsWidgets);
    wire
      ..readError = 'activities.readBudgetExceeded'
      ..retryAfterSeconds = 4;
    wire.event(activityInvalidatedEvent, scopeRef: wire.scope);
    // Deliver the invalidation/read reply, then paint the notified state.
    await tester.pump();
    await tester.pump();
    expect(wire.reads, hasLength(2));
    expect(find.text('Existing poll'), findsWidgets);
    expect(find.text('刚刚读过，4 秒后自动刷新'), findsOneWidget);
    final button = tester.widget<StarBridgeActionButton>(
      find.byWidgetPredicate(
        (widget) =>
            widget is StarBridgeActionButton &&
            widget.controlKey == const Key('activity-retry'),
      ),
    );
    expect(button.onActivate, isNull);

    await tester.pump(const Duration(seconds: 3));
    expect(find.text('刚刚读过，1 秒后自动刷新'), findsOneWidget);
    expect(wire.reads, hasLength(2));
    wire.retryAfterSeconds = 2;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(wire.reads, hasLength(3));
    expect(find.text('刚刚读过，2 秒后自动刷新'), findsOneWidget);
    expect(find.text('Existing poll'), findsWidgets);

    wire.readError = null;
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(wire.reads, hasLength(4));
    expect(wire.registrations, hasLength(1));
    expect(find.textContaining('秒后自动刷新'), findsNothing);
    await _unmount(tester, wire);
  });

  testWidgets('a scrolling page retains its poll and budget feedback', (
    tester,
  ) async {
    final wire = ActivityWire()
      ..organizations = [
        pollOrganization(_target.type, _target.id, [
          {...pollFixture(), 'title': 'Existing poll'},
        ]),
      ];
    await _mount(tester, wire, scrolling: true);
    expect(tester.takeException(), isNull);
    expect(find.text('Existing poll'), findsWidgets);
    wire
      ..readError = 'activities.readBudgetExceeded'
      ..retryAfterSeconds = 4;
    wire.event(activityInvalidatedEvent, scopeRef: wire.scope);
    await tester.pump();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(wire.reads, hasLength(2));
    expect(wire.registrations, hasLength(1));
    expect(find.text('Existing poll'), findsWidgets);
    expect(find.text('刚刚读过，4 秒后自动刷新'), findsOneWidget);
    await _unmount(tester, wire);
  });

  testWidgets('an empty page explains menu ownership and reads on release', (
    tester,
  ) async {
    final wire = ActivityWire();
    final menu = ActivityScopeHandoff.of(wire.session).menuOwnsScope;
    menu.value = true;
    await _mount(tester, wire);
    expect(wire.reads, isEmpty);
    await tester.pump(OrganizationActivityReader.menuWait);
    expect(find.text('正在读取活动'), findsNothing);
    expect(find.text('游戏内菜单正在显示活动'), findsOneWidget);
    expect(find.byKey(const Key('activity-retry')), findsOneWidget);

    menu.value = false;
    await tester.pump();
    await tester.pump();
    expect(wire.reads, hasLength(1));
    expect(find.text('游戏内菜单正在显示活动'), findsNothing);
    await _unmount(tester, wire);
  });
}
