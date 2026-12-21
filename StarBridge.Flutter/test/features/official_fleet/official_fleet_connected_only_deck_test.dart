import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/organization_holo_deck.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_holo_deck.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_models.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_overview_models.dart';

import 'polish_evidence_refresh_test.dart' show app;

const _fleet = OfficialFleetSummary(
  sourceRef: 'officialFleet:7',
  sid: 'TESTFLT',
  name: 'Test Fleet',
  officialRankName: 'Officer',
  officialRankValue: 2,
);

OfficialFleetOverviewProjection _overview({required bool connectedOnly}) =>
    OfficialFleetOverviewProjection.fromSnapshot(
      OfficialFleetOverviewSnapshot.available(
        announcement: null,
        metrics: OfficialFleetOverviewMetrics(
          officialMemberCount: connectedOnly ? 0 : 1286,
          sharedRequestableShipCount: connectedOnly ? 0 : 24,
          visibleOnlineCount: 12,
          visibleInGameCount: 6,
          connectedOnly: connectedOnly,
        ),
        tasks: const [],
        observedAtUtc: DateTime.utc(2026, 9, 1, 12),
      ),
    );

void main() {
  test('the r54 list never knows the RSI total or the requestable ships', () {
    final connected = _overview(connectedOnly: true).metrics!;
    expect(connected.rsiMemberCount, isNull);
    expect(connected.requestableShipCount, isNull);
    final full = _overview(connectedOnly: false).metrics!;
    expect(full.rsiMemberCount, 1286);
    expect(full.requestableShipCount, 24);
  });

  for (final connectedOnly in [true, false]) {
    testWidgets('deck counts; connectedOnly $connectedOnly', (tester) async {
      late OrganizationHoloDeck deck;
      await tester.pumpWidget(
        app(
          Builder(
            builder: (context) {
              deck = officialFleetHoloDeck(
                context,
                fleet: _fleet,
                overview: _overview(connectedOnly: connectedOnly),
              );
              return const SizedBox();
            },
          ),
        ),
      );
      await tester.pump(); // localizations load first
      final stats = {for (final stat in deck.stats) stat.label: stat.value};
      // Before the member page reads anything, the overview's r54 counts
      // show; a connected-only overview never shows "官网成员 0".
      expect(stats['可见在线'], 12);
      expect(stats['游戏中'], 6);
      if (connectedOnly) {
        expect(stats.containsKey('官网成员'), isFalse);
      } else {
        expect(stats['官网成员'], 1286);
      }
    });
  }
}
