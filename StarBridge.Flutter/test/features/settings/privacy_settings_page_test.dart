import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:starbridge_flutter/features/settings/direct_message_privacy_module.dart';
import 'package:starbridge_flutter/features/settings/friend_request_privacy_module.dart';
import 'package:starbridge_flutter/features/settings/recently_played_privacy_module.dart';
import 'package:starbridge_flutter/features/settings/in_memory_sync_privacy_adapter.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_page.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_settings.dart';
import 'package:starbridge_flutter/features/settings/organization_privacy_group.dart';
import 'package:starbridge_flutter/features/settings/privacy_settings_page.dart';
import 'package:starbridge_flutter/features/settings/sync_privacy_module.dart';
import 'package:starbridge_flutter/features/settings/v2/settings_layout.dart';
import 'package:starbridge_flutter/features/settings/v2/settings_visibility_matrix.dart';

import 'local_privacy_page_test.dart' show MemoryPrivacy, app, viewport;

void main() {
  Finder switchRow(String id) => find.byWidgetPredicate(
    (w) => w is StarBridgeSwitch && w.controlKey == Key(id),
  );

  for (final field in ['presence', 'server', 'ship', 'location']) {
    testWidgets('matrix $field submits independently and persists on reopen', (
      tester,
    ) async {
      viewport(tester, const Size(1280, 1000));
      final port = MemoryPrivacy();
      final local = LocalPrivacyController(port);
      final adapter = InMemorySyncPrivacyAdapter.forReview();
      final sync = createSyncPrivacyModule(adapter);
      addTearDown(local.dispose);
      addTearDown(sync.dispose);
      Widget page() =>
          app(PrivacySettingsPage(localPrivacy: local, syncPrivacy: sync));
      await tester.pumpWidget(page());
      await tester.pumpAndSettle();
      final matrix = tester.widget<SettingsVisibilityMatrix>(
        find.byType(SettingsVisibilityMatrix),
      );
      final before = matrix.cell(field, 0) == VisibilityCell.on;
      matrix.onChanged!(field, 0, !before);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SettingsVisibilityMatrix>(
              find.byType(SettingsVisibilityMatrix),
            )
            .cell(field, 0),
        before ? VisibilityCell.off : VisibilityCell.on,
      );
      expect(find.byKey(const Key('privacy-save')), findsNothing);
      expect(find.byKey(const Key('privacy-discard')), findsNothing);
      expect(find.byKey(const Key('privacy-section-account')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pumpWidget(page());
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SettingsVisibilityMatrix>(
              find.byType(SettingsVisibilityMatrix),
            )
            .cell(field, 0),
        before ? VisibilityCell.off : VisibilityCell.on,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }

  testWidgets('master pending, leave mid-save, confirmed value retained', (
    tester,
  ) async {
    viewport(tester, const Size(1280, 1000));
    final port = MemoryPrivacy()
      ..pendingSave = Completer<LocalPrivacySnapshot>();
    final local = LocalPrivacyController(port);
    final sync = createSyncPrivacyModule(
      InMemorySyncPrivacyAdapter.forReview(),
    );
    addTearDown(local.dispose);
    addTearDown(sync.dispose);
    Widget page() =>
        app(PrivacySettingsPage(localPrivacy: local, syncPrivacy: sync));
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    await tester.tap(switchRow('privacy-live-sharing'));
    await tester.pump();
    expect(port.writes, 1);
    expect(local.saving, isTrue);
    expect(
      await confirmLocalPrivacyLeave(
        tester.element(find.byType(PrivacySettingsPage)),
        local,
      ),
      isTrue,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    final saved = LocalPrivacySettings.editorDefaults.copyWith(
      publicationEnabled: false,
    );
    port.snapshot = LocalPrivacySnapshot(revision: 1, settings: saved);
    port.pendingSave!.complete(port.snapshot);
    await tester.pumpAndSettle();
    expect(local.savedSettings!.publicationEnabled, isFalse);
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    final control = tester.widget<StarBridgeSwitch>(
      switchRow('privacy-live-sharing'),
    );
    expect(control.value, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('failed master rolls back with group reason and no save bar', (
    tester,
  ) async {
    viewport(tester, const Size(1280, 1000));
    final port = MemoryPrivacy()..failure = StateError('synthetic failure');
    final local = LocalPrivacyController(port);
    final sync = createSyncPrivacyModule(
      InMemorySyncPrivacyAdapter.forReview(),
    );
    addTearDown(local.dispose);
    addTearDown(sync.dispose);
    await tester.pumpWidget(
      app(PrivacySettingsPage(localPrivacy: local, syncPrivacy: sync)),
    );
    await tester.pumpAndSettle();
    await tester.tap(switchRow('privacy-live-sharing'));
    await tester.pumpAndSettle();
    expect(port.writes, 1);
    expect(local.draft!.publicationEnabled, isTrue);
    expect(local.dirty, isFalse);
    final groups = tester.widgetList<SettingsGroup>(find.byType(SettingsGroup));
    expect(groups.first.footnote, isNotEmpty);
    expect(find.byKey(const Key('privacy-save')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'unavailable fleet has a reason, organizations sit outside five More rows',
    (tester) async {
      viewport(tester, const Size(1280, 1000));
      final local = LocalPrivacyController(MemoryPrivacy());
      final sync = createSyncPrivacyModule(
        InMemorySyncPrivacyAdapter.forReview(),
      );
      addTearDown(local.dispose);
      addTearDown(sync.dispose);
      await tester.pumpWidget(
        app(PrivacySettingsPage(localPrivacy: local, syncPrivacy: sync)),
      );
      await tester.pumpAndSettle();
      final matrix = tester.widget<SettingsVisibilityMatrix>(
        find.byType(SettingsVisibilityMatrix),
      );
      for (final row in matrix.rows) {
        expect(matrix.cell(row.$1, 2), VisibilityCell.unavailable);
      }
      final group = tester
          .widgetList<SettingsGroup>(find.byType(SettingsGroup))
          .elementAt(1);
      expect(group.footnote, isNotEmpty);
      expect(find.byType(OrganizationPrivacyGroup), findsOneWidget);
      expect(
        tester.widget<SettingsMoreRows>(find.byType(SettingsMoreRows)).rows,
        hasLength(5),
      );
      for (final id in [
        'privacy-live-sharing',
        'privacy-matrix',
        'privacy-more',
      ]) {
        expect(find.byKey(settingsRowKey(id)), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  for (final field in ['friend', 'message', 'recent']) {
    testWidgets('$field contact switch submits immediately', (tester) async {
      viewport(tester, const Size(1280, 1000));
      final local = LocalPrivacyController(MemoryPrivacy());
      final sync = createSyncPrivacyModule(
        InMemorySyncPrivacyAdapter.forReview(),
      );
      final fp = MemoryFriendRequestPrivacy();
      final mp = MemoryDirectMessagePrivacy();
      final rp = MemoryRecentlyPlayedPrivacy();
      final friends = FriendRequestPrivacyModule(fp);
      final messages = DirectMessagePrivacyModule(mp);
      final recent = RecentlyPlayedPrivacyModule(rp);
      addTearDown(local.dispose);
      addTearDown(sync.dispose);
      addTearDown(friends.dispose);
      addTearDown(messages.dispose);
      addTearDown(recent.dispose);
      await tester.pumpWidget(
        app(
          PrivacySettingsPage(
            localPrivacy: local,
            syncPrivacy: sync,
            friendRequestPrivacy: friends,
            directMessagePrivacy: messages,
            recentlyPlayedPrivacy: recent,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final key = switch (field) {
        'friend' => 'privacy-friend-requests-authoritative',
        'message' => 'privacy-stranger-messages-authoritative',
        _ => 'privacy-recently-played-authoritative',
      };
      final before = switch (field) {
        'friend' => fp.value,
        'message' => mp.value,
        _ => rp.value,
      };
      final target = switchRow(key);
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
      final after = switch (field) {
        'friend' => fp.value,
        'message' => mp.value,
        _ => rp.value,
      };
      expect(after, !before);
      expect(find.byKey(const Key('privacy-save')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }
}

final class MemoryRecentlyPlayedPrivacy implements RecentlyPlayedPrivacyPort {
  bool value = true;
  DateTime? enabledAt;
  DateTime? disabledAt;
  int revision = 0;

  @override
  Stream<void> get invalidations => const Stream.empty();

  @override
  Future<RecentlyPlayedPrivacySnapshot> read() async =>
      RecentlyPlayedPrivacySnapshot.available(
        enabled: value,
        enabledAt: enabledAt,
        disabledAt: disabledAt,
        revision: revision,
      );

  @override
  Future<RecentlyPlayedPrivacyWriteResult> save(
    bool enabled,
    int expectedRevision,
  ) async {
    if (expectedRevision != revision) {
      return const RecentlyPlayedPrivacyWriteResult.rejected(
        RecentlyPlayedPrivacyFailure.writeConflict,
      );
    }
    value = enabled;
    revision++;
    if (enabled) {
      enabledAt = DateTime.utc(2026, 9, 12, 12);
    } else {
      disabledAt = DateTime.utc(2026, 9, 12, 12);
    }
    return RecentlyPlayedPrivacyWriteResult.completed(
      RecentlyPlayedPrivacySnapshot.available(
        enabled: value,
        enabledAt: enabledAt,
        disabledAt: disabledAt,
        revision: revision,
      ),
    );
  }

  @override
  Future<void> close() async {}
}

final class MemoryFriendRequestPrivacy implements FriendRequestPrivacyPort {
  bool value = true;
  DateTime? updatedAt;

  @override
  Stream<void> get invalidations => const Stream.empty();

  @override
  Future<FriendRequestPrivacySnapshot> read() async =>
      FriendRequestPrivacySnapshot.available(
        allowFriendRequests: value,
        updatedAt: updatedAt,
      );

  @override
  Future<FriendRequestPrivacyWriteResult> save(bool allowFriendRequests) async {
    value = allowFriendRequests;
    updatedAt = DateTime.utc(2026, 9, 12, 12);
    return FriendRequestPrivacyWriteResult.completed(
      FriendRequestPrivacySnapshot.available(
        allowFriendRequests: value,
        updatedAt: updatedAt,
      ),
    );
  }

  @override
  Future<void> close() async {}
}

final class MemoryDirectMessagePrivacy implements DirectMessagePrivacyPort {
  bool value = false;
  DateTime updatedAt = DateTime.utc(2026, 9, 12, 12);

  @override
  Stream<void> get invalidations => const Stream.empty();

  @override
  Future<DirectMessagePrivacySnapshot> read() async =>
      DirectMessagePrivacySnapshot.available(
        allowStrangerDirectMessages: value,
        updatedAt: updatedAt,
      );

  @override
  Future<DirectMessagePrivacyWriteResult> save(
    bool allowStrangerDirectMessages,
  ) async {
    value = allowStrangerDirectMessages;
    updatedAt = updatedAt.add(const Duration(seconds: 1));
    return DirectMessagePrivacyWriteResult.completed(
      DirectMessagePrivacySnapshot.available(
        allowStrangerDirectMessages: value,
        updatedAt: updatedAt,
      ),
    );
  }

  @override
  Future<void> close() async {}
}
