// Real privacy v2 page in the product settings shell; synthetic local ports only.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/settings/direct_message_privacy_module.dart';
import 'package:starbridge_flutter/features/settings/friend_request_privacy_module.dart';
import 'package:starbridge_flutter/features/settings/in_memory_sync_privacy_adapter.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_settings.dart';
import 'package:starbridge_flutter/features/settings/privacy_settings_page.dart';
import 'package:starbridge_flutter/features/settings/privacy_v2_scope.dart';
import 'package:starbridge_flutter/features/settings/recently_played_privacy_module.dart';
import 'package:starbridge_flutter/features/settings/settings_models.dart';
import 'package:starbridge_flutter/features/settings/settings_page.dart';
import 'package:starbridge_flutter/features/settings/sync_privacy_module.dart';

import '../_support/visual_output_dir.dart';
import '../features/friends/social_layout_test.dart' show loadFonts;
import '../features/settings/local_privacy_page_test.dart' show MemoryPrivacy;
import 'settings_v2_kit.dart' show pumpV2, v2Root;

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _capture(WidgetTester tester, String name) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(v2Root),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      final file = File('${visualOutputDir('privacy-0742')}/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

// Capture-only preview: without a visual directory there is nothing to
// write, so the group is skipped with a reason instead of failing full runs.
final _visualSkip =
    (Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'] ?? '').isEmpty
    ? 'STARBRIDGE_TEST_VISUAL_DIR 未设置，跳过预览截图'
    : null;

void main() {
  setUpAll(loadFonts);
  group('privacy v2 real shadows', skip: _visualSkip, () {
    for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
      final tag = mode == AppearanceMode.dark ? 'dark' : 'light';
      testWidgets('privacy v2 real shadows $tag default pending failed', (
        tester,
      ) async {
        debugDisableShadows = false;
        final port = MemoryPrivacy()
          ..snapshot = LocalPrivacySnapshot(
            revision: 4,
            settings: LocalPrivacySettings.editorDefaults,
          );
        final local = LocalPrivacyController(port);
        final sync = createSyncPrivacyModule(
          InMemorySyncPrivacyAdapter.forReview(),
        );
        final pending = Completer<LocalPrivacySnapshot>();
        // Connected social settings, so 联系与发现 shows its normal state.
        final direct = DirectMessagePrivacyModule(_DirectPort());
        final friend = FriendRequestPrivacyModule(_FriendPort());
        final recent = RecentlyPlayedPrivacyModule(_RecentPort());
        try {
          await sync.initialize();
          await tester.runAsync(
            () => Future.wait([
              direct.initialize(),
              friend.initialize(),
              recent.initialize(),
            ]),
          );
          await pumpV2(
            tester,
            SettingsPage(
              initialSection: SettingsSection.syncPrivacy,
              accountAndIdentityBuilder: (_) => const SizedBox(),
              generalDataBuilder: (_) => const SizedBox(),
              syncPrivacyBuilder: (_) => PrivacySettingsPage(
                localPrivacy: local,
                syncPrivacy: sync,
                directMessagePrivacy: direct,
                friendRequestPrivacy: friend,
                recentlyPlayedPrivacy: recent,
              ),
              notificationsBuilder: (_) => const SizedBox(),
            ),
            mode: mode,
            size: const Size(1280, 1000),
          );
          await _frames(tester);
          expect(port.writes, 0);
          await _capture(tester, '$tag-default');

          final queue = tester
              .widget<PrivacyV2Scope>(find.byType(PrivacyV2Scope))
              .queue;
          port.pendingSave = pending;
          await tester.tap(find.byKey(const Key('privacy-live-sharing')));
          await _frames(tester);
          expect(port.writes, 1);
          expect(queue.pending('privacy-live-sharing'), isTrue);
          expect(find.text('正在保存…'), findsWidgets);
          await _capture(tester, '$tag-pending');

          pending.completeError(StateError('synthetic preview write refused'));
          await _frames(tester);
          await queue.settled;
          expect(queue.busy, isFalse);
          expect(queue.errors, contains('live'));
          expect(local.savedSettings!.publicationEnabled, isTrue);
          expect(find.text('未能确认保存，已恢复原来的选项。'), findsOneWidget);
          await _capture(tester, '$tag-failed');
          expect(tester.takeException(), isNull);
        } finally {
          if (!pending.isCompleted) pending.complete(port.snapshot);
          await _frames(tester);
          await tester.pumpWidget(const SizedBox.shrink());
          await _frames(tester);
          local.dispose();
          sync.dispose();
          direct.dispose();
          friend.dispose();
          recent.dispose();
          // Restore in the body: Flutter checks this before addTearDown runs.
          debugDisableShadows = true;
        }
      });
    }
  });
}

class _DirectPort implements DirectMessagePrivacyPort {
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<DirectMessagePrivacySnapshot> read() async =>
      DirectMessagePrivacySnapshot.available(
        allowStrangerDirectMessages: false,
        updatedAt: null,
      );
  @override
  Future<DirectMessagePrivacyWriteResult> save(bool next) async =>
      DirectMessagePrivacyWriteResult.completed(
        DirectMessagePrivacySnapshot.available(
          allowStrangerDirectMessages: next,
          updatedAt: null,
        ),
      );
  @override
  Future<void> close() async {}
}

class _FriendPort implements FriendRequestPrivacyPort {
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<FriendRequestPrivacySnapshot> read() async =>
      FriendRequestPrivacySnapshot.available(
        allowFriendRequests: true,
        updatedAt: null,
      );
  @override
  Future<FriendRequestPrivacyWriteResult> save(bool next) async =>
      FriendRequestPrivacyWriteResult.completed(
        FriendRequestPrivacySnapshot.available(
          allowFriendRequests: next,
          updatedAt: null,
        ),
      );
  @override
  Future<void> close() async {}
}

class _RecentPort implements RecentlyPlayedPrivacyPort {
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<RecentlyPlayedPrivacySnapshot> read() async =>
      RecentlyPlayedPrivacySnapshot.available(
        enabled: true,
        enabledAt: null,
        disabledAt: null,
        revision: 1,
      );
  @override
  Future<RecentlyPlayedPrivacyWriteResult> save(
    bool next,
    int revision,
  ) async => RecentlyPlayedPrivacyWriteResult.completed(
    RecentlyPlayedPrivacySnapshot.available(
      enabled: next,
      enabledAt: null,
      disabledAt: null,
      revision: revision + 1,
    ),
  );
  @override
  Future<void> close() async {}
}
