import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/settings/privacy_bridge_editors.dart';

import 'event_sharing_controller_test.dart' show Harness;

void main() {
  test('leaving waits for the event queue without a page draft', () async {
    final h = Harness();
    await h.ready();
    final editors = PrivacyBridgeEditors(h.session, null)..acquire();
    await editors.events.refresh();
    final gate = Completer<String?>();
    var writes = 0, disposed = false;
    editors.events.changes.change((value) => value, () {
      writes++;
      return gate.future;
    });
    editors.release(Future<void>.value(), () => disposed = true);
    await Future<void>.delayed(Duration.zero);
    expect(writes, 1);
    expect(disposed, isFalse);
    gate.complete(null);
    await editors.editorsSettled;
    await Future<void>.delayed(Duration.zero);
    expect(disposed, isTrue);
    await h.close();
  });

  test(
    're-entry observes the same queue and supersedes the old release',
    () async {
      final h = Harness();
      await h.ready();
      final editors = PrivacyBridgeEditors(h.session, null)..acquire();
      await editors.events.refresh();
      final original = editors.events;
      final gate = Completer<String?>();
      var oldRelease = false, finalRelease = false;
      editors.events.changes.change((value) => value, () => gate.future);
      editors.release(Future<void>.value(), () => oldRelease = true);
      editors.acquire();
      expect(editors.events, same(original));
      expect(editors.savingEditors, isTrue);
      gate.complete(null);
      await editors.editorsSettled;
      await Future<void>.delayed(Duration.zero);
      expect(oldRelease, isFalse);
      expect(editors.savingEditors, isFalse);
      editors.release(Future<void>.value(), () => finalRelease = true);
      await Future<void>.delayed(Duration.zero);
      expect(finalRelease, isTrue);
      await h.close();
    },
  );
}
