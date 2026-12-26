import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_first_sharing_choice.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/features/settings/privacy_publication_port.dart';

import 'local_privacy_page_test.dart' show app;
import 'official_runtime_privacy_test.dart' show OfficialPrivacyFixture;

void main() {
  testWidgets(
    'JOIN-SHARING FIX6: fleet page preserves manually disabled room settings',
    (tester) async {
      final port = OfficialPrivacyFixture()
        ..choiceRequired = true
        ..firstUseRequired = false
        ..publicationStatusError = 'privacy_publication.consent_required'
        ..applyReceipt = const PrivacyPublicationView(
          'inactive',
          revision: 2,
          errorCode: 'privacy_publication.consent_required',
        );
      port.settings = port.settings.copyWith(
        roomFields: 0,
        roomAllMembersCanView: false,
      );
      final model = LocalPrivacyController(port);
      addTearDown(model.dispose);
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

      expect(port.savedFields, 15);
      expect(port.calls, isNot(contains('localSave')));
      expect(port.applies, 1);
      expect(port.lastFirstOfficialDefault, isTrue);
      expect(model.draft!.roomFields, 0);
      expect(model.draft!.roomAllMembersCanView, isFalse);
      expect(
        find.byKey(const Key('official-fleet-sharing-default-applied')),
        findsNothing,
      );
    },
  );
}
