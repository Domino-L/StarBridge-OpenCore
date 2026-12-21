import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/account_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

import 'account_staged_read_test.dart' show StagedProfileHost;

const _path = String.fromEnvironment('STARBRIDGE_STAGED_PROFILE_WIRE');
const _first = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAAB';
const _second = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAIAAAAC';

void main() {
  // The top bar reads the RSI avatar once per sign-in. When the Host later
  // sees a different RSI image (for example while reading the profile page),
  // it announces account.avatarChanged; the top bar must follow, or the two
  // places show different pictures for the same account until sign-out.
  testWidgets('account.avatarChanged makes the top bar read the avatar again', (
    tester,
  ) async {
    final fixture = await tester.runAsync(
      () async =>
          jsonDecode(await File(_path).readAsString()) as Map<String, dynamic>,
    );
    final h = StagedProfileHost(fixture!);
    h.session.acceptHostCapabilities([
      ...h.session.hostCapabilities,
      'account.avatar.read',
    ]);
    Map<String, Object?> avatar(String image) => {
      'schemaVersion': 1,
      'imageData': image,
      'callSign': 'Current pilot',
    };
    h.extraReplies['account.readAvatar'] = avatar(_first);
    final chrome = AccountShellChrome(
      base: InMemoryShellChrome(
        initial: InMemoryShellChrome.connectedProjection,
      ),
      account: h.module,
    );
    try {
      await h.module.initialize();
      await h.preparation.prepareNextRead();
      await tester.pump();
      expect(chrome.projection.value.accountAvatarImageData, _first);
      int reads() =>
          h.names.where((name) => name == 'account.readAvatar').length;
      expect(reads(), 1);

      h.extraReplies['account.readAvatar'] = avatar(_second);
      await tester.runAsync(
        () => h.pair.host.send(
          BridgeEnvelope(
            protocolVersion: 1,
            messageType: 'event',
            name: 'account.avatarChanged',
            sessionGeneration: 7,
            sequence: 1,
            payload: const {'schemaVersion': 1},
          ),
        ),
      );
      await tester.pump();
      for (var i = 0; i < 4; i++) {
        await h.preparation.prepareNextRead();
        await tester.pump();
      }
      expect(reads(), 2, reason: 'one more avatar read, not a loop');
      expect(chrome.projection.value.accountAvatarImageData, _second);
      expect(h.module.projection.value.profile?.avatarImageData, _second);
    } finally {
      chrome.dispose();
      await tester.runAsync(h.close);
    }
  }, skip: _path.isEmpty);
}
