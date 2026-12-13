import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_first_sharing_choice.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';

import 'local_privacy_page_test.dart' show app;
import 'official_runtime_privacy_test.dart' show OfficialPrivacyFixture;

void main() {
  testWidgets(
    'JOIN-SHARING FIX6: fleet page reloads a newer Host default without resaving',
    (tester) async {
      final port = OfficialPrivacyFixture()..choiceRequired = true;
      final model = LocalPrivacyController(port);
      addTearDown(model.dispose);
      await model.refresh();
      expect(model.officialScope?.choiceRequired, isTrue);

      port
        ..revision = port.revision + 1
        ..choiceRequired = false
        ..savedFields = 15;
      await tester.pumpWidget(
        app(
          OfficialFleetFirstSharingChoice(
            controller: model,
            sourceRef: 'officialFleet:7',
            child: const Text('fleet-content'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(model.revision, port.revision);
      expect(model.officialScope?.savedForCurrentSource, isTrue);
      expect(model.officialScope?.savedFields, 15);
      expect(port.calls, isNot(contains('officialSave')));
      expect(port.applies, 0);
    },
  );
}
