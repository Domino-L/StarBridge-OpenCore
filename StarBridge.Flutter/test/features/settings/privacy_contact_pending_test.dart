import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:starbridge_flutter/features/settings/friend_request_privacy_module.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/features/settings/in_memory_sync_privacy_adapter.dart';
import 'package:starbridge_flutter/features/settings/privacy_settings_page.dart';
import 'package:starbridge_flutter/features/settings/sync_privacy_module.dart';
import 'package:starbridge_flutter/features/settings/v2/settings_layout.dart';

import 'local_privacy_page_test.dart' show MemoryPrivacy, app, viewport;

void main() {
  for (final failAfterLeaving in [false, true]) {
    testWidgets(
      'contact pending coalesces; failure survives leaving=$failAfterLeaving',
      (tester) async {
        viewport(tester, const Size(1280, 1000));
        final local = LocalPrivacyController(MemoryPrivacy());
        final sync = createSyncPrivacyModule(
          InMemorySyncPrivacyAdapter.forReview(),
        );
        final port = _HeldFriends();
        final friends = FriendRequestPrivacyModule(port);
        addTearDown(local.dispose);
        addTearDown(sync.dispose);
        addTearDown(friends.dispose);
        Widget page() => app(
          PrivacySettingsPage(
            localPrivacy: local,
            syncPrivacy: sync,
            friendRequestPrivacy: friends,
          ),
        );
        await tester.pumpWidget(page());
        await tester.pumpAndSettle();
        final target = find.byKey(settingsRowKey('privacy-friend-requests'));
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pump();
        expect(port.sent, [false]);
        expect(
          find.byKey(const Key('friend-request-privacy-saving')),
          findsOneWidget,
        );
        if (failAfterLeaving) {
          await tester.pumpWidget(const SizedBox.shrink());
          port.reject = true;
        } else {
          for (var i = 0; i < 3; i++) {
            await tester.tap(target);
            await tester.pump();
          }
          expect(port.sent, [false]);
        }
        port.gate.complete();
        await tester.pumpAndSettle();
        if (failAfterLeaving) {
          await tester.pumpWidget(page());
          await tester.pumpAndSettle();
          final contact = find.ancestor(
            of: target,
            matching: find.byType(SettingsGroup),
          );
          final failure = AppStrings.of(tester.element(target))
              .text('settings.privacy.friendRequests.writeFailed');
          expect(tester.widget<SettingsGroup>(contact).footnote, failure);
          expect(
            find.descendant(of: contact, matching: find.text(failure)),
            findsWidgets,
          );
          expect(port.sent, [false]);
          expect(port.value, isTrue);
        } else {
          expect(port.sent, [false, true]);
          expect(port.value, isTrue);
        }
        final control = tester.widget<StarBridgeSwitch>(
          find.byWidgetPredicate(
            (w) =>
                w is StarBridgeSwitch &&
                w.controlKey ==
                    const Key('privacy-friend-requests-authoritative'),
          ),
        );
        expect(control.value, isTrue);
        expect(find.byKey(const Key('privacy-save')), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  }
}

class _HeldFriends implements FriendRequestPrivacyPort {
  final gate = Completer<void>();
  final sent = <bool>[];
  bool value = true;
  bool reject = false;
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<FriendRequestPrivacySnapshot> read() async =>
      FriendRequestPrivacySnapshot.available(
        allowFriendRequests: value,
        updatedAt: null,
      );
  @override
  Future<FriendRequestPrivacyWriteResult> save(bool next) async {
    sent.add(next);
    if (sent.length == 1) await gate.future;
    if (reject) {
      return const FriendRequestPrivacyWriteResult.rejected(
        FriendRequestPrivacyFailure.writeFailed,
      );
    }
    value = next;
    return FriendRequestPrivacyWriteResult.completed(await read());
  }

  @override
  Future<void> close() async {}
}
