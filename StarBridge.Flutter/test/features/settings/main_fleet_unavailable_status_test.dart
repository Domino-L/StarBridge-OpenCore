// 0.7.4.3: the main fleet sharing page says "update" only when the Host lacks
// privacy.officialFleetScopes; a supported Host whose scope is unavailable says
// the settings could not be loaded.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/settings/community_sharing.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_port.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_settings.dart';
import 'package:starbridge_flutter/features/settings/official_runtime_privacy_port.dart';
import 'package:starbridge_flutter/features/settings/organization_privacy_pane.dart';

import '../friends/social_layout_test.dart' show app, loadFonts, size;

class _Privacy
    implements
        LocalPrivacyPort,
        CommunitySharingPort,
        OfficialRuntimePrivacyPort {
  _Privacy({required this.supported});
  final bool supported;
  int officialReads = 0;
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  bool get communitySharingSupported => true;
  @override
  bool get officialRuntimePrivacySupported => supported;
  @override
  Stream<void> get officialRuntimePrivacyInvalidations => const Stream.empty();
  @override
  Future<LocalPrivacySnapshot> read() async => LocalPrivacySnapshot(
    revision: 1,
    savedAt: DateTime.utc(2026, 1, 1),
    settings: LocalPrivacySettings.editorDefaults,
  );
  @override
  Future<CommunitySharingTargets> readCommunityTargets() async =>
      CommunitySharingTargets(communities: []);
  @override
  Future<OfficialRuntimePrivacySnapshot> readOfficialRuntimePrivacy() async {
    officialReads++;
    return const OfficialRuntimePrivacySnapshot(
      state: 'unavailable',
      revision: 1,
      fields: 0,
      savedFields: 0,
      savedForCurrentSource: false,
      canSave: false,
      canCancel: false,
    );
  }

  @override
  Future<LocalPrivacySnapshot> save(LocalPrivacySettings settings) async =>
      throw StateError('Test must not save');
  @override
  Future<OfficialRuntimePrivacySaveReceipt> saveOfficialRuntimePrivacy({
    required OfficialRuntimePrivacySnapshot scope,
    required int expectedRevision,
    required int fields,
    required bool cancelSavedScope,
    OfficialFleetAudience? audience,
    bool ownChoice = false,
  }) async => throw StateError('Test must not save');
  @override
  Future<void> close() async {}
}

void main() {
  setUpAll(loadFonts);

  for (final (supported, shown, hidden) in [
    (false, '需要更新星海舰桥后使用', '暂时无法读取主舰队共享设置'),
    (true, '暂时无法读取主舰队共享设置', '需要更新星海舰桥后使用'),
  ]) {
    testWidgets(
      'main fleet empty fields: Host capability $supported shows $shown',
      (tester) async {
        size(tester, const Size(1440, 900));
        final port = _Privacy(supported: supported);
        final privacy = LocalPrivacyController(port);
        addTearDown(privacy.dispose);
        await tester.pumpWidget(
          app(OrganizationPrivacyPane(controller: privacy, mainFleet: true)),
        );
        await tester.pumpAndSettle();
        expect(find.text(shown), findsWidgets);
        expect(find.text(hidden), findsNothing);
        if (supported) expect(port.officialReads, greaterThan(0));
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
