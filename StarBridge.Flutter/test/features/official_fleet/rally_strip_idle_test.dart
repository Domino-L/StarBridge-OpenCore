import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_rally.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_rally_views.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';

import '../tools/exec_hangar_test.dart' show app;

class _Port implements OfficialFleetRallyPort {
  @override
  bool get available => false;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Controller extends OfficialFleetRallyController {
  _Controller() : super(_Port());
  var time = DateTime.utc(2026, 12, 1, 12);
  @override
  OfficialFleetRally? get current => OfficialFleetRally(
    rallyId: 'a' * 32,
    text: 'Gather',
    minutes: 30,
    startedAt: DateTime.utc(2026, 12, 1, 12),
    expiresAt: DateTime.utc(2026, 12, 1, 12, 30),
    state: 'active',
    coming: 1,
    cannot: 0,
    pending: 0,
  );
  @override
  DateTime now() => time;
}

void main() {
  testWidgets(
    'strip keeps the same content until its displayed minute changes',
    (t) async {
      final controller = _Controller();
      await t.pumpWidget(
        app(
          OfficialFleetRallyStrip(controller: controller),
          const Locale('en'),
          AppearanceMode.dark,
        ),
      );
      await t.pumpAndSettle();
      final strip = find.byKey(const Key('official-fleet-rally-strip'));
      final before = t.widget(strip);
      controller.time = controller.time.add(const Duration(seconds: 20));
      await t.pump(const Duration(seconds: 20));
      expect(identical(t.widget(strip), before), isTrue);
      controller.time = controller.time.add(const Duration(seconds: 40));
      await t.pump(const Duration(seconds: 40));
      expect(identical(t.widget(strip), before), isFalse);
      controller.time = controller.time.add(const Duration(minutes: 30));
      await t.pump(const Duration(seconds: 20));
      expect(strip, findsNothing);
      await t.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );
}
