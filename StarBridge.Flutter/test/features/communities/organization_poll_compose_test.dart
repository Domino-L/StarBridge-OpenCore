import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/common/organization_activity_reader.dart';
import 'package:starbridge_flutter/features/common/organization_activity_metrics.dart';
import 'package:starbridge_flutter/features/common/organization_poll_actions.dart';
import 'package:starbridge_flutter/features/common/organization_poll_compose.dart';
import 'package:starbridge_flutter/features/common/organization_poll_view.dart';

import '../../_support/organization_activity_wire.dart';
import '../../_support/organization_poll_fixture.dart';
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;

void main() {
  testWidgets('type changes the default visibility until the user chooses it', (
    tester,
  ) async {
    final wire = ActivityWire();
    const target = (type: 'COMMUNITY', id: 'Example');
    final reader = OrganizationActivityReader(wire.session, target)
      ..status = OrganizationActivityStatus.ready
      ..canCreatePoll = true;
    final actions = PollActions(reader);
    size(tester, const Size(1280, 900));
    await tester.pumpWidget(
      scopedApp(
        OrganizationPollCompose(organization: '星海舰桥', actions: actions),
        InteractionSuite.standard,
      ),
    );
    // scopedApp builds its child on the next frame.
    await tester.pump();
    await tester.tap(find.byKey(const Key('poll-compose-类型-true')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('poll-compose-zone')), findsOneWidget);
    expect(find.text('显示名字'), findsWidgets);
    await tester.tap(find.text('只显示票数'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('普通投票'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('poll-compose-类型-true')));
    await tester.pumpAndSettle();
    expect(find.text('只显示票数'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
    actions.dispose();
    reader.dispose();
    await tester.runAsync(() => wire.session.close());
  });

  testWidgets(
    'compose uses connected tracks, an inline counter and a persistent deadline hint',
    (tester) async {
      final wire = ActivityWire();
      final reader =
          OrganizationActivityReader(wire.session, (
              type: 'COMMUNITY',
              id: 'Example',
            ))
            ..status = OrganizationActivityStatus.ready
            ..canCreatePoll = true;
      final actions = PollActions(reader);
      size(tester, const Size(1280, 900));
      await tester.pumpWidget(
        scopedApp(
          OrganizationPollCompose(organization: '星海舰桥', actions: actions),
          InteractionSuite.standard,
        ),
      );
      await tester.pump();
      for (final group in ['类型', '怎么选', '结果显示', '截止']) {
        final track = find.byKey(ValueKey('poll-compose-track-$group'));
        final choices = [
          for (final value in group == '截止' ? [0, 1, 2, 3, 4] : [false, true])
            find.descendant(
              of: track,
              matching: find.byKey(ValueKey('poll-compose-$group-$value')),
            ),
        ];
        for (var i = 1; i < choices.length; i++) {
          expect(
            tester.getRect(choices[i - 1]).right,
            closeTo(
              tester.getRect(choices[i]).left -
                  ActivityMetrics.forWidth(1280)(ActivityPx.segmentGap),
              .01,
            ),
          );
        }
      }
      final title = find.byKey(const Key('poll-compose-title'));
      expect(
        tester.getTopLeft(find.text('标题')).dy,
        lessThan(tester.getTopLeft(title).dy),
      );
      expect(
        tester.getRect(title).contains(tester.getCenter(find.text('0/40'))),
        isTrue,
      );
      await tester.enterText(title, '周末投票');
      await tester.pump();
      expect(find.text('4/40'), findsOneWidget);
      final remove = find.widgetWithText(TextButton, '×');
      expect(remove, findsNWidgets(2));
      expect(
        tester.widgetList<TextButton>(remove).map((button) => button.onPressed),
        everyElement(isNull),
      );
      expect(find.text('最长 7 天'), findsOneWidget);
      await tester.tap(find.byKey(const Key('poll-compose-截止-4')));
      await tester.pump();
      expect(find.text('最长 7 天'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      actions.dispose();
      reader.dispose();
      await tester.runAsync(wire.session.close);
    },
  );

  testWidgets('unvoted reminder starts enabled and a confirmed vote hides it', (
    tester,
  ) async {
    final wire = ActivityWire();
    const target = (type: 'COMMUNITY', id: 'Example');
    final reader = OrganizationActivityReader(wire.session, target);
    final actions = PollActions(reader);
    Widget view(bool voted) => scopedApp(
      SingleChildScrollView(
        child: OrganizationPollView(
          poll: samplePoll(voted: voted),
          now: DateTime.now(),
          actions: actions,
        ),
      ),
      InteractionSuite.standard,
    );
    await tester.pumpWidget(view(false));
    await tester.pump();
    final control = find.byKey(const Key('poll-reminder'));
    expect(tester.widget<Switch>(control).value, isTrue);
    await tester.pumpWidget(view(true));
    await tester.pump();
    expect(control, findsNothing);
    await tester.pumpWidget(const SizedBox());
    actions.dispose();
    reader.dispose();
    await tester.runAsync(() => wire.session.close());
  });
}
