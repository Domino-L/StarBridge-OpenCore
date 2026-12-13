import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_passive_count.dart';
import 'package:starbridge_flutter/features/common/organization_holo_deck.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_holo_counts.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_holo_paint.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_holo_timeline.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

// 0.7.4 TODO 42 R1: the main-fleet header counts up from 0 only on the full
// entry; afterwards live changes use the passive count and never count up
// again. The quick entry shows the real values from its first frame.

List<OrganizationHoloStat> _stats(int online) => [
  const OrganizationHoloStat('Members', 40),
  OrganizationHoloStat('Online', online, accent: true),
  const OrganizationHoloStat('In game', 3),
];

Widget _header(OfficialFleetHoloTimeline timeline, int online) => scopedApp(
  Scaffold(
    body: Align(
      alignment: Alignment.topLeft,
      child: OfficialFleetHoloStats(
        stats: _stats(online),
        readouts: const [],
        readoutsKey: null,
        timeline: timeline,
        narrow: false,
      ),
    ),
  ),
  InteractionSuite.rail,
);

Finder _passive(int value) => find.byWidgetPredicate(
  (widget) => widget is StarBridgePassiveCount && widget.value == value,
);

void main() {
  testWidgets('full entry counts up from 0; later changes only use the '
      'passive count', (tester) async {
    final controller = AnimationController(
      vsync: const TestVSync(),
      duration: const Duration(milliseconds: officialFleetHoloFullMs),
    );
    final timeline = OfficialFleetHoloTimeline(controller, quick: false);
    addTearDown(() {
      timeline.dispose();
      controller.dispose();
    });
    await tester.pumpWidget(_header(timeline, 12));
    // Localizations load first; the entry controller has not started.
    await tester.pump();
    expect(find.text('0'), findsNWidgets(3), reason: 'counting starts at 0');
    expect(find.byType(StarBridgePassiveCount), findsNothing);
    controller.forward();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1500));
    expect(find.byType(StarBridgePassiveCount), findsNothing);
    expect(find.text('40'), findsNothing, reason: 'still counting');
    await tester.pumpAndSettle();
    expect(_passive(40), findsOneWidget);
    expect(_passive(12), findsOneWidget);
    expect(_passive(3), findsOneWidget);

    await tester.pumpWidget(_header(timeline, 13));
    expect(_passive(13), findsOneWidget, reason: 'no new count-up');
    expect(find.text('0'), findsNothing);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(StarBridgePassiveCount), findsNWidgets(3));
    expect(find.text('0'), findsNothing);
    await tester.pumpAndSettle();
  });

  testWidgets('quick entry shows the real values from the first frame', (
    tester,
  ) async {
    final controller = AnimationController(
      vsync: const TestVSync(),
      duration: const Duration(milliseconds: officialFleetHoloQuickMs),
    );
    final timeline = OfficialFleetHoloTimeline(controller, quick: true);
    addTearDown(() {
      timeline.dispose();
      controller.dispose();
    });
    await tester.pumpWidget(_header(timeline, 12));
    // Localizations load first; the entry controller has not started.
    await tester.pump();
    expect(_passive(40), findsOneWidget);
    expect(_passive(12), findsOneWidget);
    expect(_passive(3), findsOneWidget);
    expect(find.text('0'), findsNothing);
    controller.forward();
    await tester.pumpAndSettle();
  });
}
