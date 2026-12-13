import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/official_fleet/in_memory_official_fleet_adapter.dart';
import 'package:starbridge_flutter/features/official_fleet/in_memory_official_fleet_members_adapter.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_module.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_page.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_rally.dart';
import 'package:starbridge_flutter/features/official_fleet/unavailable_official_fleet_overview_adapter.dart';
import 'package:starbridge_flutter/features/official_fleet/unavailable_official_fleet_ships_adapter.dart';

import '../../app/menu_overlay/menu_read_timers.dart';
import '../../support/text_fit_assertions.dart';

class _RallyPort implements OfficialFleetRallyPort {
  int reads = 0;
  @override
  bool get available => true;
  @override
  Future<OfficialFleetRallySnapshot> read(
    String sourceRef, {
    required bool online,
  }) async {
    reads++;
    return const OfficialFleetRallySnapshot(onlineCount: 1);
  }

  @override
  Future<OfficialFleetRallyEligibility> eligibility(String sourceRef) async =>
      OfficialFleetRallyEligibility.none;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
    'client rally keeps its cadence on any page (only the menu pauses it)',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final timers = MenuReadTimers();
      await runZoned(() async {
        final port = _RallyPort();
        final module = createOfficialFleetModule(
          InMemoryOfficialFleetAdapter.forReview(signedIn: true),
          UnavailableOfficialFleetOverviewAdapter(),
          InMemoryOfficialFleetMembersAdapter.forReview(),
          UnavailableOfficialFleetShipsAdapter(),
          rally: OfficialFleetRallyController(port),
        );
        final visible = ValueNotifier(true);
        try {
          unawaited(module.initialize());
          await tester.pump();
          await tester.pumpWidget(
            textFitApp(
              ValueListenableBuilder<bool>(
                valueListenable: visible,
                builder: (_, value, _) => TickerMode(
                  enabled: value,
                  child: OfficialFleetPage(module: module),
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump();
          final reads = port.reads;
          await tester.pump(const Duration(seconds: 14));
          expect(port.reads, reads);
          await tester.pump(const Duration(seconds: 1));
          expect(port.reads, reads + 1);
          expect(
            timers.activeBetween(
              const Duration(minutes: 5),
              const Duration(minutes: 5),
            ),
            hasLength(1),
          );
          // The shell banner and the online count need the rally read on
          // every page, so hiding the client page does not stop it.
          visible.value = false;
          await tester.pump();
          final hiddenReads = port.reads;
          await tester.pump(const Duration(seconds: 15));
          expect(port.reads, hiddenReads + 1);
        } finally {
          await tester.pumpWidget(const SizedBox());
          module.dispose();
          visible.dispose();
        }
      }, zoneSpecification: timers.zone);
    },
  );
}
