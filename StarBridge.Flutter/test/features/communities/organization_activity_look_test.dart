import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/common/organization_activity_page.dart';

import '../../_support/organization_activity_wire.dart';
import '../../_support/organization_event_fixture.dart';
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;

ActivityWire _wire({List<Map<String, Object?>>? announcementDays}) {
  final timePoll = eventPollFixture()
    ..['status'] = 'OPEN'
    ..['closesAt'] = eventNow.add(const Duration(days: 2)).toIso8601String();
  final wire = ActivityWire(eventCapability: true);
  return wire
    ..organizations = [
      eventOrganization(
        events: [eventFixture(starts: eventNow.add(const Duration(days: 3)))],
        polls: [timePoll],
      ),
    ]
    ..organizations.first.addAll({'announcementDays': ?announcementDays})
    ..readBody = (_) => {
      'complete': wire.complete,
      'organizations': wire.organizations,
      'features': ['events'],
    };
}

Future<void> _pump(WidgetTester tester, ActivityWire wire) async {
  size(tester, const Size(1600, 820));
  await tester.pumpWidget(
    scopedApp(
      OrganizationActivityPage(
        title: 'Example',
        session: wire.session,
        target: (type: 'COMMUNITY', id: 'Example'),
        announcement: (
          title: 'Fleet briefing',
          body: 'Bring a ship and meet at the hangar.',
          attribution: 'Captain',
          open: () {},
        ),
        history: () {},
      ),
      InteractionSuite.standard,
    ),
  );
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('"日历 ›" opens the month calendar with its month mark', (
    tester,
  ) async {
    final wire = _wire();
    await _pump(tester, wire);
    await tester.tap(find.byKey(const Key('activity-calendar')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('activity-event-calendar')), findsOneWidget);
    expect(find.byKey(const Key('activity-calendar-month-mark')), findsOne);
    expect(find.text('一月'), findsOneWidget);
    // An open time poll draws its candidates and its deadline.
    expect(find.textContaining('· 候选日'), findsWidgets);
    expect(find.text('约时间投票截止'), findsOneWidget);
    // "‹ 回到眼下" plays back to the deck.
    await tester.tap(find.byKey(const Key('activity-all-events-back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('activity-event-calendar')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => wire.session.close());
  });

  testWidgets('"全部日程" opens the list and the month switches months', (
    tester,
  ) async {
    final wire = _wire();
    await _pump(tester, wire);
    await tester.tap(find.byKey(const Key('activity-all-events')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('activity-event-calendar')), findsNothing);
    await tester.tap(find.byKey(const Key('activity-event-month')));
    await tester.pumpAndSettle();
    expect(find.text('一月'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('activity-calendar-month:1')));
    await tester.pumpAndSettle();
    expect(find.text('二月'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => wire.session.close());
  });

  testWidgets('announcement days show as "公告" cells; a bad list shows none', (
    tester,
  ) async {
    for (final (days, shown) in [
      (
        [
          {
            'announcementId': 'a1',
            'startsOn': '2030-01-07',
            'endsOn': '2030-01-08',
            'label': '训练周',
            'title': 'Fleet briefing',
          },
        ],
        true,
      ),
      (
        [
          {'announcementId': 'a1', 'startsOn': 'soon', 'title': 'x'},
        ],
        false,
      ),
    ]) {
      final wire = _wire(announcementDays: days);
      await _pump(tester, wire);
      await tester.tap(find.byKey(const Key('activity-calendar')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('activity-event-calendar')), findsOneWidget);
      expect(find.text('公告 · 训练周'), shown ? findsNWidgets(2) : findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => wire.session.close());
    }
  });
}
