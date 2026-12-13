import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/communities/communities_module.dart';
import 'package:starbridge_flutter/features/communities/community_workspace_controller.dart';
import 'package:starbridge_flutter/features/communities/community_workspace_port.dart';

import 'community_workspace_test.dart';

// build112 feedback: entering a joined organization briefly blanked its
// banner and logo while the same organization's reference was renewed.
void main() {
  Future<CommunityWorkspaceController> loaded(
    WorkspaceTestPort port,
    Uint8List bytes,
  ) async {
    port.reader = (target, _, _) async => CommunityWorkspace.parse(
      workspacePayload(target: target)..['hasLogo'] = true,
    );
    port.mediaReader = (offset, _) async => mediaChunk(bytes, offset);
    final model = CommunityWorkspaceController(port, 'a' * 32);
    await model.load();
    return model;
  }

  test(
    'same-organization renewal keeps the logo until the new read settles',
    () async {
      final port = WorkspaceTestPort();
      addTearDown(port.changes.close);
      final oldBytes = base64Decode('AQID'), newBytes = base64Decode('BAUG');
      final model = await loaded(port, oldBytes);
      addTearDown(model.dispose);
      expect(model.image('logo'), oldBytes);

      final pending = Completer<Map<String, Object?>>();
      var started = false;
      port.mediaReader = (_, _) {
        started = true;
        return pending.future;
      };
      final renewal = model.renewReference('c' * 32);
      for (var i = 0; i < 20 && !started; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(started, isTrue);
      expect(model.targetRef, 'c' * 32);
      expect(model.image('logo'), oldBytes, reason: 'no blank frame');

      pending.complete(mediaChunk(newBytes, 0));
      await renewal;
      expect(model.image('logo'), newBytes);
    },
  );

  test(
    'a renewed logo that is gone or fails is not kept from the old read',
    () async {
      final port = WorkspaceTestPort();
      addTearDown(port.changes.close);
      final model = await loaded(port, base64Decode('AQID'));
      addTearDown(model.dispose);
      port.mediaReader = (_, _) async =>
          throw const CommunityFailure('notFound');
      await model.renewReference('c' * 32);
      expect(model.error, isNull);
      expect(model.image('logo'), isNull);

      final removed = await loaded(port, base64Decode('AQID'));
      addTearDown(removed.dispose);
      port.reader = (target, _, _) async =>
          CommunityWorkspace.parse(workspacePayload(target: target));
      await removed.renewReference('c' * 32);
      expect(removed.image('logo'), isNull);
    },
  );

  test('pausing image maintenance still drops kept decorations', () async {
    final port = WorkspaceTestPort();
    addTearDown(port.changes.close);
    final model = await loaded(port, base64Decode('AQID'));
    addTearDown(model.dispose);
    final pending = Completer<Map<String, Object?>>();
    port.mediaReader = (_, _) => pending.future;
    unawaited(model.renewReference('c' * 32));
    await Future<void>.delayed(Duration.zero);
    model.setImageMaintenancePaused(true);
    expect(model.image('logo'), isNull);
    pending.completeError(const CommunityFailure('mediaRetired'));
  });
}
