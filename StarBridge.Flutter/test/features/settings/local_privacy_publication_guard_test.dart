import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/settings/bridge_local_privacy.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_save.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_settings.dart';
import 'package:starbridge_flutter/features/settings/privacy_live_sharing_panel.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';

import 'bridge_local_privacy_test.dart' show PrivacyConnection;
import 'local_privacy_page_test.dart' show app;

void main() {
  const receipt = 1099511627776;
  late PrivacyConnection connection;
  late LocalPrivacyController controller;
  late ({int revision, Future<bool> Function() membershipCurrent}) authority;

  setUp(() async {
    connection = PrivacyConnection()
      ..revision = 7
      ..operation = 'a' * 32
      ..settings = LocalPrivacySettings.editorDefaults.toJson()
      ..publicationState = 'applied'
      ..guardReceipt = receipt
      ..firstUseRequired = false;
    final session = BridgeClientSession(
      connection: connection,
      sessionGeneration: 7,
    );
    session.acceptHostCapabilities([
      'privacy.local',
      'privacy.publication',
      'privacy.communityScopes',
    ]);
    controller = LocalPrivacyController(BridgeLocalPrivacy(session));
    addTearDown(() async {
      controller.dispose();
      await session.close();
    });

    await controller.refresh();
    final target = controller.communityTargets!.communities.single;
    controller.enableCommunityChoices();
    expect(controller.editCommunity(target.choice(fields: 15)), isTrue);
    authority = (
      revision: controller.revision,
      membershipCurrent: () async => true,
    );
  });

  test(
    'CONSENT-STATE #5: default save sends the applied revision and receipt',
    () async {
      expect(
        controller.confirmsPrivacyDefaultAuthority(authority.revision),
        isTrue,
      );
      final appliedRevision = controller.publicationView.revision;
      expect(appliedRevision, 7);
      expect(
        controller.publicationView.confirmsSharing(controller.revision),
        isTrue,
      );
      expect(
        await controller.save(
          onlyCommunity: 'A',
          refreshStatus: false,
          defaultAuthority: authority,
        ),
        isTrue,
      );
      expect(connection.saves.single.payload['expectedPublication'], {
        'applied': true,
        'revision': appliedRevision,
        'receipt': receipt,
      });
    },
  );

  testWidgets(
    'CONSENT-STATE #5: matching revision clears the publication pending label',
    (tester) async {
      final target = controller.communityTargets!.communities.single;
      connection.settings = LocalPrivacySettings.editorDefaults
          .copyWith(communities: [target.choice(fields: 15)])
          .toJson();
      await tester.runAsync(controller.refresh);

      await tester.pumpWidget(
        app(
          SingleChildScrollView(
            child: PrivacyLiveSharingPanel(controller: controller),
          ),
        ),
      );
      await tester.pump();
      final panel = find.byType(PrivacyLiveSharingPanel);
      final strings = AppStrings.of(tester.element(panel));
      expect(
        find.text(strings.text('privacy.scope.live.pending')),
        findsNothing,
      );
      expect(
        find.text(strings.text('privacy.scope.live.organizationPending')),
        findsNothing,
      );
      expect(
        find.text(strings.text('privacy.scope.live.applied')),
        findsOneWidget,
      );
    },
  );

  test('CONSENT-STATE #23: manual save omits the publication guard', () async {
    expect(
      await controller.save(onlyCommunity: 'A', refreshStatus: false),
      isTrue,
    );
    expect(
      connection.saves.single.payload.containsKey('expectedPublication'),
      isFalse,
    );
  });

  test(
    'CONSENT-STATE #29: queued default cannot adopt a refreshed receipt',
    () async {
      connection.guardReceipt = receipt + 1;
      final refreshing = controller.refreshPublication();
      final saving = controller.save(
        onlyCommunity: 'A',
        refreshStatus: false,
        defaultAuthority: authority,
      );
      await refreshing;
      expect(await saving, isFalse);
      expect(connection.saves, isEmpty);
      expect(
        controller.confirmsPrivacyDefaultAuthority(authority.revision),
        isTrue,
      );
      expect(
        await controller.save(
          onlyCommunity: 'A',
          refreshStatus: false,
          defaultAuthority: authority,
        ),
        isTrue,
      );
      expect(connection.saves.single.payload['expectedPublication'], {
        'applied': true,
        'revision': authority.revision,
        'receipt': receipt + 1,
      });
    },
  );

  test(
    'CONSENT-STATE #5: publication change skips default without error',
    () async {
      connection.saveError = 'privacy_local.publication_changed';
      final draft = controller.draft;
      expect(
        await controller.save(
          onlyCommunity: 'A',
          refreshStatus: false,
          defaultAuthority: authority,
        ),
        isFalse,
      );
      expect(connection.saves, hasLength(1));
      expect(controller.revision, authority.revision);
      expect(controller.status, LocalPrivacyStatus.ready);
      expect(controller.draft, same(draft));
      expect(controller.saving, isFalse);
      expect(controller.needsReload, isFalse);
      expect(controller.errorKey, isNull);
    },
  );
}
