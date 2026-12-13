import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/common/organization_activity_page.dart';
import 'package:starbridge_flutter/platform/bridge/activity_protocol.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

import '../../_support/organization_activity_visibility.dart';
import '../../_support/organization_activity_wire.dart';
import '../../_support/organization_poll_fixture.dart';
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

void main() {
  testWidgets(
    'a shelf multi-choice change keeps every ticked option visible after the window shrinks',
    (tester) async {
      const target = (type: 'COMMUNITY', id: 'Example');
      const second = 'bbbbbbbb-2222-4222-8222-bbbbbbbbbbbb';
      final wire = ActivityWire()
        ..organizations = [
          pollOrganization(target.type, target.id, [
            pollFixture(count: 2, voted: true),
            {
              ...pollFixture(
                count: 6,
                names: true,
                voted: true,
                multiple: true,
              ),
              'pollId': second,
              'title': '这周排哪几天？',
            },
          ]),
        ];
      BridgeEnvelope? pending;
      wire.other = (request) {
        if (request.name == activityPollBallot) pending = request;
      };
      tester.view.physicalSize = const Size(1600, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        scopedApp(
          OrganizationActivityPage(
            title: 'Fixture',
            session: wire.session,
            target: target,
          ),
          InteractionSuite.standard,
        ),
      );
      await tester.pumpAndSettle();
      final shelf = find.byKey(const ValueKey('shelf:$second'));
      expect(shelf, findsOneWidget);
      final change = inside(shelf, find.text('改选'));
      await reveal(tester, change);
      await tester.tap(change);
      await tester.pumpAndSettle();
      // Tick the sixth option, which is not a leader.
      final sixth = inside(
        shelf,
        find.descendant(
          of: find.byKey(const ValueKey('poll-option:option-5')),
          matching: find.byType(Checkbox),
        ),
      );
      await reveal(tester, sixth);
      await tester.tap(sixth);
      await tester.pumpAndSettle();

      // Shrink until the full grid could no longer fit the shelf.
      tester.view.physicalSize = const Size(1600, 620);
      await tester.pumpAndSettle();

      expect(inside(shelf, find.text('还有 5 个选项 · 点开看')), findsNothing);
      for (final (index, label) in [(1, '派罗货运'), (5, '新人带飞')]) {
        final option = inside(
          shelf,
          find.byKey(ValueKey('poll-option:option-$index')),
        );
        await expectPaintedText(tester, option, label);
        expect(
          tester
              .widget<Checkbox>(
                find.descendant(of: option, matching: find.byType(Checkbox)),
              )
              .value,
          isTrue,
        );
      }
      final confirm = inside(shelf, find.text('确定'));
      await reveal(tester, confirm);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(
        (pending?.payload['command'] as Map)['optionIds'],
        unorderedEquals(['option-1', 'option-5']),
      );
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(wire.session.close);
    },
  );
}
