import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/common/organization_activity_page.dart';
import 'package:starbridge_flutter/features/common/organization_activity_rows.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../../_support/organization_activity_wire.dart';
import '../../_support/organization_poll_fixture.dart';
import '../friends/social_layout_test.dart' show size;

const ActivityAnnouncement _announcement = (
  title: '本周六晚上八点舰队合照',
  body: '在新巴贝奇停机坪集合。',
  attribution: '指挥官',
  open: null,
);

Finder _inside(Finder area, Finder target) =>
    find.descendant(of: area, matching: target);

// D204: while the Host does not offer the activity methods (D151) the page
// keeps its full layout; polls and schedules say "coming soon", read nothing
// and pretend nothing.
void main() {
  testWidgets('without a session the page shows coming-soon rows', (
    tester,
  ) async {
    size(tester, const Size(1280, 700));
    await tester.pumpWidget(
      scopedApp(
        const OrganizationActivityPage(
          title: 'Fixture Fleet',
          announcement: _announcement,
          history: _noop,
        ),
        InteractionSuite.standard,
        reduce: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Fixture Fleet'), findsOneWidget);
    expect(find.text('组织活动'), findsNothing);
    expect(find.text(_announcement.title), findsOneWidget);
    for (final row in ['schedule', 'poll', 'randomTeams']) {
      final shelf = find.byKey(ValueKey('activity-shelf-$row'));
      expect(_inside(shelf, find.text('即将开放')), findsOneWidget, reason: row);
      expect(_inside(shelf, find.byType(ButtonStyleButton)), findsNothing);
    }
    expect(find.text('没有进行中的投票'), findsNothing);
    expect(find.byKey(const Key('activity-shelf-fortune')), findsNothing);
    expect(find.text('今日签'), findsNothing);

    // The directory lists the poll and schedule entries greyed out.
    for (final label in ['发起投票', '全部投票', '发起活动', '全部日程']) {
      final entry = find.ancestor(
        of: find.textContaining(label, findRichText: true),
        matching: find.byType(TextButton),
      );
      expect(entry, findsOneWidget, reason: label);
      expect(tester.widget<TextButton>(entry).onPressed, isNull, reason: label);
    }

    // Tapping a coming-soon row only shows a short note in place.
    final schedule = find.byKey(const ValueKey('activity-shelf-schedule'));
    const note = '会在服务器更新后开放';
    expect(find.text(note), findsNothing);
    await tester.tap(_inside(schedule, find.text('即将开放')));
    await tester.pump();
    expect(_inside(schedule, find.text(note)), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text(note), findsNothing);
    // Random teams appears once: as a row, not again as a directory entry.
    expect(find.textContaining('随机分队', findRichText: true), findsOneWidget);
  });

  _blockedAndRowsMain();

  // D214 C1: a service without activities for this organisation (communities
  // before they move to Hong Kong) answers ACTIVITIES_SCOPE_UNSUPPORTED; the
  // page then reads like a Host that offers nothing: "coming soon", no retry.
  for (final code in [
    'ACTIVITIES_SCOPE_UNSUPPORTED',
    'activities.scopeUnsupported',
  ]) {
    testWidgets('an unsupported scope shows coming-soon rows ($code)', (
      tester,
    ) async {
      size(tester, const Size(1280, 700));
      final wire = ActivityWire()
        ..organizations = [pollOrganization('COMMUNITY', 'Example', [])]
        ..readError = code;
      await tester.pumpWidget(
        scopedApp(
          OrganizationActivityPage(
            title: 'Example',
            session: wire.session,
            target: (type: 'COMMUNITY', id: 'Example'),
            announcement: _announcement,
          ),
          InteractionSuite.standard,
          reduce: true,
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(tester.takeException(), isNull);
      for (final row in ['schedule', 'poll']) {
        final shelf = find.byKey(ValueKey('activity-shelf-$row'));
        expect(_inside(shelf, find.text('即将开放')), findsOneWidget, reason: row);
      }
      expect(find.text('活动暂时不可用'), findsNothing);
      expect(find.text('活动需要更新后才能用'), findsNothing);
      expect(find.byKey(const Key('activity-retry')), findsNothing);
      expect(find.text(_announcement.title), findsOneWidget);
      final reads = wire.reads.length;
      await tester.pump(const Duration(minutes: 2));
      expect(wire.reads, hasLength(reads), reason: 'no automatic retry');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(wire.session.close);
    });
  }

  // D204: once the service supports the scope, reopening the page (leaving
  // and coming back) reads again and shows the real activities, no restart.
  testWidgets('reopening an unsupported scope reads again and goes live', (
    tester,
  ) async {
    size(tester, const Size(1280, 700));
    final wire = ActivityWire()
      ..organizations = [
        pollOrganization('COMMUNITY', 'Example', [pollFixture()]),
      ]
      ..readError = 'ACTIVITIES_SCOPE_UNSUPPORTED';
    var shown = true;
    late StateSetter toggle;
    await tester.pumpWidget(
      scopedApp(
        StatefulBuilder(
          builder: (context, setState) {
            toggle = setState;
            return TickerMode(
              enabled: shown,
              child: OrganizationActivityPage(
                title: 'Example',
                session: wire.session,
                target: (type: 'COMMUNITY', id: 'Example'),
              ),
            );
          },
        ),
        InteractionSuite.standard,
        reduce: true,
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await settle();
    expect(
      _inside(
        find.byKey(const ValueKey('activity-shelf-poll')),
        find.text('即将开放'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(ValueKey('poll-stage:$pollId')), findsNothing);
    final reads = wire.reads.length;

    wire.readError = null; // The service now offers the scope.
    toggle(() => shown = false);
    await settle();
    toggle(() => shown = true);
    await settle();
    expect(wire.reads.length, greaterThan(reads));
    expect(find.byKey(ValueKey('poll-stage:$pollId')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(wire.session.close);
  });

  testWidgets('a long organisation name ends in an ellipsis', (tester) async {
    size(tester, const Size(760, 600));
    final name = '星' * 80;
    await tester.pumpWidget(
      scopedApp(
        OrganizationActivityPage(title: name, announcement: _announcement),
        InteractionSuite.standard,
        reduce: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final heading = tester.widget<Text>(find.text(name));
    expect(heading.maxLines, 1);
    expect(heading.overflow, TextOverflow.ellipsis);
  });
}

void _noop() {}

void _blockedAndRowsMain() {
  testWidgets('a blocked or signed-out page says unavailable, with no note', (
    tester,
  ) async {
    size(tester, const Size(1280, 700));
    await tester.pumpWidget(
      scopedApp(
        const OrganizationActivityPage(
          title: 'Fixture Fleet',
          announcement: _announcement,
          history: _noop,
          notOffered: false,
        ),
        InteractionSuite.standard,
        reduce: true,
      ),
    );
    await tester.pumpAndSettle();
    for (final row in ['schedule', 'poll']) {
      final shelf = find.byKey(ValueKey('activity-shelf-$row'));
      expect(_inside(shelf, find.text('暂时不可用')), findsOneWidget, reason: row);
      expect(_inside(shelf, find.text('即将开放')), findsNothing, reason: row);
    }
    expect(find.textContaining('即将开放', findRichText: true), findsWidgets);
    for (final label in ['发起投票', '全部投票', '发起活动', '全部日程']) {
      expect(
        find.textContaining('$label 暂时不可用', findRichText: true),
        findsOneWidget,
        reason: label,
      );
    }
    final schedule = find.byKey(const ValueKey('activity-shelf-schedule'));
    await tester.tap(
      _inside(schedule, find.text('暂时不可用')),
      warnIfMissed: false,
    );
    await tester.pump();
    expect(find.text('会在服务器更新后开放'), findsNothing);
  });

  testWidgets('real rows scroll in full; fillers that do not fit drop out', (
    tester,
  ) async {
    final filler = FocusNode(debugLabel: 'filler');
    addTearDown(filler.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 300,
            height: 200,
            child: SingleChildScrollView(
              child: ActivityStackedRows(
                optionalFrom: 1,
                viewport: 200,
                gap: 10,
                children: [
                  const SizedBox(key: Key('real'), height: 500),
                  Focus(
                    focusNode: filler,
                    child: const SizedBox(key: Key('filler'), height: 40),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    // The real row keeps its full height (the scroll view reaches all of it).
    expect(tester.getSize(find.byKey(const Key('real'))).height, 500);
    expect(tester.getSize(find.byKey(const Key('real'))).width, 300);
    // The filler is neither drawn where it can be hit nor focusable.
    expect(find.byKey(const Key('filler')).hitTestable(), findsNothing);
    filler.requestFocus();
    await tester.pump();
    expect(filler.hasFocus, isFalse);
  });
}
