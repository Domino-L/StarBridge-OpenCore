import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_workspace.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_page_relay.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_profile_view.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_workspace_controller.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_segmented_control.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_read_failure.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_decoration.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_download_backdrop.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_packs.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_settings.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_unlock_notice.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/window/menu_bridge_relay.dart';

import '../../_support/restricted_files.dart';

import 'local_personal_profile_test.dart' show Harness, edit;

const _fixtures = 'test/features/personal_profile/fixtures/wallpapers';

typedef _FakeWallpaperPacks = FakeWallpaperPacks;
const wallpaperProfileSnapshot = _menuOwner;

void main() {
  testWidgets(
    'visitor shows matching blurred thumbnail before full image fades in',
    (tester) async {
      final port = _FakeWallpaperPacks()
        ..statuses['w180'] = const WallpaperImageStatus(
          'downloading',
          thumbnailPath: '$_fixtures/w180.jpg',
        );
      await tester.pumpWidget(
        _app(
          ProfileWallpaperScope(
            port: port,
            child: const DownloadableProfileBackdrop(id: 'w180', visitor: true),
          ),
          bundle: _WallpaperBundle(),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('profile-wallpaper-thumbnail')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('profile-wallpaper-fallback')), findsNothing);
      port.statuses['w180'] = const WallpaperImageStatus(
        'local',
        localPath: '$_fixtures/w180.jpg',
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      final fade = tester.widget<TweenAnimationBuilder<double>>(
        find.byKey(const Key('profile-wallpaper-fade')),
      );
      expect(fade.duration, const Duration(milliseconds: 300));
      expect(port.ownerReads, 0);
      expect(port.unlockReads, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'existing original is immediate and an unknown ID uses the page default',
    (tester) async {
      final port = _FakeWallpaperPacks()
        ..statuses['w180'] = const WallpaperImageStatus(
          'local',
          localPath: '$_fixtures/w180.jpg',
        );
      final bundle = _WallpaperBundle();
      Future<void> show(String id) async {
        await tester.pumpWidget(
          _app(
            ProfileWallpaperScope(
              port: port,
              child: DownloadableProfileBackdrop(id: id, visitor: false),
            ),
            bundle: bundle,
          ),
        );
        await tester.pumpAndSettle();
      }

      await show('w180');
      expect(find.byKey(const Key('profile-wallpaper-local')), findsOneWidget);
      expect(find.byKey(const Key('profile-wallpaper-fade')), findsNothing);
      await show('w999');
      expect(
        find.byKey(const Key('profile-wallpaper-fallback')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('profile-wallpaper-local')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  restrictedTestWidgets(
    'menu owner displays the verified original without rendering the page default',
    (tester) async {
      const channel = MethodChannel('test/menu-wallpaper');
      final relay = MenuPageRelay(channel)
        ..update(opening: 1, wanted: true, enabled: true);
      addTearDown(relay.dispose);
      final response = Completer<String>();
      final requests = <BridgeEnvelope>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'bridgeRelay');
        final args = call.arguments as Map;
        if (args['action'] == 'hello') {
          return jsonEncode({
            'generation': 1,
            'relay': 1,
            'capabilities': ['wallpapers.imageStatus'],
          });
        }
        expect(args['action'], 'request');
        requests.add(
          BridgeEnvelope.fromJson(
            (jsonDecode(args['payload'] as String) as Map)
                .cast<String, Object?>(),
          ),
        );
        return response.future;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final controller = MenuWorkspaceController(
        scope: Object(),
        panels: [
          MenuPanelSpec(
            id: 'p1',
            initialBounds: const Rect.fromLTWH(12, 12, 740, 550),
          ),
        ],
      )..open('p1');
      addTearDown(controller.dispose);
      final bundle = _WallpaperBundle();
      await tester.pumpWidget(
        _app(
          MenuBridgeWorkspace(
            controller: controller,
            profiles: const {
              'p1': MenuProfileView('ready', snapshot: _menuOwner),
            },
            selfProfileIds: const {'p1'},
            ownerWallpaperLookup: relay.readOwnerWallpaper,
            onRefresh: (_) {},
          ),
          bundle: bundle,
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('profile-wallpaper-w180')), findsOneWidget);
      expect(bundle.defaultReads, 0);
      expect(find.byKey(const Key('profile-wallpaper-fallback')), findsNothing);
      final request = requests.single;
      expect(request.name, 'wallpapers.imageStatus');
      expect(request.payload, {
        'schemaVersion': 1,
        'imageId': 'w180',
        'audience': 'owner',
      });
      expect(request.accountContext, isNull);
      expect(MenuBridgeRelay.requests, contains(request.name));
      expect(
        MenuBridgeRelay.requests.where(
          (name) => name.startsWith('wallpapers.'),
        ),
        [request.name],
      );

      // W1 returns an absolute path in production.
      final localPath = File('$_fixtures/w180.jpg').absolute.path;
      response.complete(
        jsonEncode(
          BridgeEnvelope(
            protocolVersion: request.protocolVersion,
            messageType: 'response',
            name: request.name,
            correlationId: request.correlationId,
            sessionGeneration: request.sessionGeneration,
            status: 'ok',
            payload: {
              'schemaVersion': 1,
              'result': {'state': 'local', 'localPath': localPath},
            },
          ).toJson(),
        ),
      );

      final local = find.byKey(const Key('profile-wallpaper-local'));
      final raw = find.descendant(of: local, matching: find.byType(RawImage));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('profile-wallpaper-fallback')), findsNothing);
      for (var frame = 0; frame < 40; frame++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          find.byKey(const Key('profile-wallpaper-fallback')),
          findsNothing,
        );
        expect(bundle.defaultReads, 0);
        if (raw.evaluate().isNotEmpty &&
            tester.widget<RawImage>(raw).image != null) {
          break;
        }
      }
      expect(raw, findsOneWidget);
      expect(tester.widget<RawImage>(raw).image, isNotNull);
      final rendered = tester.widget<Image>(
        find.descendant(of: local, matching: find.byType(Image)),
      );
      final provider = rendered.image as ResizeImage;
      expect((provider.imageProvider as FileImage).file.path, localPath);
      expect(find.byKey(const Key('profile-wallpaper-fade')), findsNothing);
      expect(requests, hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
    },
    kind: 'sample',
    path: '$_fixtures/w180.jpg',
  );

  for (final state in ['thumbnailOnly', 'failed']) {
    testWidgets(
      'page waits for $state before falling back to the page default',
      (tester) async {
        final result = Completer<WallpaperImageStatus>();
        final port = _FakeWallpaperPacks()..pending['w180'] = result.future;
        final reported = <bool>[];
        final bundle = _WallpaperBundle();
        await tester.pumpWidget(
          _app(
            ProfileWallpaperScope(
              port: port,
              child: DownloadableProfileBackdrop(
                id: 'w180',
                visitor: false,
                onFallback: reported.add,
              ),
            ),
            bundle: bundle,
          ),
        );
        for (var frame = 0; frame < 3; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(
            find.byKey(const Key('profile-wallpaper-fallback')),
            findsNothing,
          );
          expect(
            find.byKey(const Key('profile-wallpaper-thumbnail')),
            findsNothing,
          );
          expect(bundle.defaultReads, 0);
          expect(bundle.thumbnailReads, 0);
        }
        expect(reported, [false]);
        result.complete(WallpaperImageStatus(state));
        await tester.pumpAndSettle();
        final fallback = find.byKey(const Key('profile-wallpaper-fallback'));
        expect(fallback, findsOneWidget);
        // The page shows the Fan Kit notice for the drawn default (W2 R2 item 5, D60).
        expect(reported, [false, true]);
        final image = tester.widget<Image>(
          find.descendant(of: fallback, matching: find.byType(Image)),
        );
        expect(
          (image.image as ResizeImage).imageProvider,
          isA<AssetImage>().having(
            (image) => image.assetName,
            'asset name',
            'assets/profile-wallpapers/sc-4k-exterior-3.jpg',
          ),
        );
        expect(
          find.byKey(const Key('profile-wallpaper-thumbnail')),
          findsNothing,
        );
        expect(bundle.thumbnailReads, 0);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('decoration never renders a rejected bundled thumbnail', (
    tester,
  ) async {
    final pending = Completer<WallpaperImageStatus>();
    final port = _FakeWallpaperPacks()
      ..catalog = [
        const ProfileWallpaperPack('v5-stanton', 'Stanton', ['w180']),
      ]
      ..pending['w180'] = pending.future;
    final bundle = _WallpaperBundle();
    await tester.pumpWidget(
      _app(
        ProfileWallpaperDecoration(
          port: port,
          currentId: 'none',
          selectedId: 'none',
          legacy: const SizedBox.shrink(),
        ),
        bundle: bundle,
      ),
    );
    await tester.pumpAndSettle();
    final choice = find.byKey(const Key('profile-wallpaper-choice-w180'));
    final image = find.descendant(of: choice, matching: find.byType(Image));
    expect(choice, findsOneWidget);
    expect(image, findsNothing);
    expect(port.ownerReads, 1);
    pending.complete(const WallpaperImageStatus('thumbnailOnly'));
    await tester.pumpAndSettle();
    expect(image, findsNothing);
    expect(bundle.thumbnailReads, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'decoration sorts free and unlocked packs and protects the active image',
    (tester) async {
      final port = _FakeWallpaperPacks()
        ..catalog = [
          const ProfileWallpaperPack('v5-stanton', 'Stanton', ['w180']),
          const ProfileWallpaperPack('p01', 'Free', ['w54', 'w121']),
          const ProfileWallpaperPack('p09', 'Carrack', ['w31']),
        ]
        ..owned = const ProfileWallpaperUnlocks({'w31'})
        ..packStatuses['p01'] = (
          downloadedBytes: 0,
          totalBytes: 100,
          inUse: false,
        )
        ..packStatuses['p09'] = (
          downloadedBytes: 40,
          totalBytes: 100,
          inUse: false,
        );
      await tester.binding.setSurfaceSize(const Size(1280, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final selected = <String>[];
      await tester.pumpWidget(
        _app(
          ProfileWallpaperDecoration(
            port: port,
            currentId: 'w31',
            selectedId: 'w31',
            legacy: const SizedBox.shrink(),
            onUse: selected.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final list = tester.widget<ListView>(
        find.byKey(const Key('profile-wallpaper-pack-list')),
      );
      final cards = (list.childrenDelegate as SliverChildListDelegate).children
          .whereType<Card>()
          .map((card) => card.key)
          .toList();
      expect(cards, [
        const Key('profile-wallpaper-pack-p01'),
        const Key('profile-wallpaper-pack-p09'),
        const Key('profile-wallpaper-pack-v5-stanton'),
      ]);
      expect(find.text('正在使用'), findsWidgets);
      expect(
        tester
            .widget<OutlinedButton>(
              find.byKey(const Key('profile-wallpaper-delete-p09')),
            )
            .onPressed,
        isNull,
      );
      expect(find.text('完成「巡礼斯坦顿」后可用'), findsOneWidget);
      // Unlocked but not fully downloaded: say so (scheduler 11-23).
      expect(
        find.byKey(const Key('profile-wallpaper-unlocked-download-p09')),
        findsOneWidget,
      );
      expect(find.text('已解锁，点下载'), findsOneWidget);
      expect(
        find.byKey(const Key('profile-wallpaper-unlocked-download-p01')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('profile-wallpaper-unlocked-download-v5-stanton')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('profile-wallpaper-target-w180')),
        findsNothing,
      );
      await tester.tap(find.byKey(const Key('profile-wallpaper-target-w54')));
      expect(selected, ['w54']);
      await tester.tap(find.byKey(const Key('profile-wallpaper-download-p01')));
      await tester.pump();
      expect(port.commands, ['download:p01']);
      port.packStatuses['p01'] = (
        downloadedBytes: 100,
        totalBytes: 100,
        inUse: false,
      );
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      await tester.tap(find.byKey(const Key('profile-wallpaper-delete-p01')));
      expect(port.commands, ['download:p01', 'delete:p01']);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('owner can retry a failed download or open disk cleanup', (
    tester,
  ) async {
    final port = _FakeWallpaperPacks()
      ..catalog = [
        const ProfileWallpaperPack('p01', 'Free', ['w121']),
      ]
      ..statuses['w54'] = const WallpaperImageStatus(
        'failed',
        error: 'wallpaper.network',
      );
    await tester.pumpWidget(
      _app(
        ProfileWallpaperDecoration(
          port: port,
          currentId: 'w54',
          selectedId: 'w54',
          legacy: const SizedBox.shrink(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('原图下载失败，点此重试。'));
    expect(port.commands, ['retry:w54']);
    port.statuses['w54'] = const WallpaperImageStatus(
      'failed',
      error: 'wallpaper.disk_full',
      requiredMb: 12,
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.text('磁盘空间不足，背景原图暂时无法下载（还需要约 12 MB）'), findsOneWidget);
    await tester.tap(find.text('去清理已下载的背景包'));
    await tester.pump();
    expect(find.text('显示所有背景包'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  // User 11-23 (build111): one source failing never blanks the panel.
  testWidgets(
    'an unreadable or missing manifest still lists built-ins with its own retry',
    (tester) async {
      final port = _FakeWallpaperPacks()..packsError = StateError('manifest');
      for (final id in ['w31', 'w121']) {
        port.statuses[id] = const WallpaperImageStatus(
          'local',
          localPath: 'verified.jpg',
          readyForUse: true,
        );
      }
      final selected = <String>[];
      await tester.binding.setSurfaceSize(const Size(1280, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        _app(
          ProfileWallpaperDecoration(
            port: port,
            currentId: 'w31',
            selectedId: 'w121',
            legacy: const SizedBox(key: Key('legacy-grid')),
            onUse: selected.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final notice = find.byKey(
        const Key('profile-wallpaper-packs-unavailable'),
      );
      expect(notice, findsOneWidget);
      expect(find.text('背景包暂时无法下载，先列出内置背景。'), findsOneWidget);
      expect(find.text('暂时无法完成，请重试。'), findsNothing);
      expect(find.byKey(const Key('legacy-grid')), findsOneWidget);
      // The downloaded pictures in use or chosen stay listed and usable.
      expect(find.text('本机已有'), findsOneWidget);
      expect(
        find.byKey(const Key('profile-wallpaper-local-w31')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('profile-wallpaper-local-w121')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('profile-wallpaper-target-w121')));
      expect(selected, ['w121']);
      expect(port.unlockReads, 0);

      // No verified manifest yet (build111): same list and notice.
      port.packsError = null;
      await tester.tap(
        find.byKey(const Key('profile-wallpaper-packs-unavailable-retry')),
      );
      await tester.pumpAndSettle();
      expect(port.packReads, 2);
      expect(notice, findsOneWidget);
      expect(find.byKey(const Key('legacy-grid')), findsOneWidget);

      // The manifest arrives: the pack list replaces the notice.
      port.catalog = [
        const ProfileWallpaperPack('p01', 'Free', ['w54', 'w121']),
      ];
      await tester.tap(
        find.byKey(const Key('profile-wallpaper-packs-unavailable-retry')),
      );
      await tester.pumpAndSettle();
      expect(port.packReads, 3);
      expect(notice, findsNothing);
      expect(find.byKey(const Key('legacy-grid')), findsNothing);
      expect(
        find.byKey(const Key('profile-wallpaper-pack-p01')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  // User 11-24 (build112): a preview build has no download sites. The panel
  // says the packs come with the full release and offers no retry.
  testWidgets(
    'a build without download sites says packs come later, no retry',
    (tester) async {
      final port = _FakeWallpaperPacks()
        ..packsError = const ProfileWallpaperPacksNotConfigured();
      port.statuses['w31'] = const WallpaperImageStatus(
        'local',
        localPath: 'verified.jpg',
        readyForUse: true,
      );
      await tester.binding.setSurfaceSize(const Size(1280, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        _app(
          ProfileWallpaperDecoration(
            port: port,
            currentId: 'w31',
            selectedId: 'w31',
            legacy: const SizedBox(key: Key('legacy-grid')),
            onUse: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('profile-wallpaper-packs-coming')),
        findsOneWidget,
      );
      expect(find.text('背景包会在正式版提供，先列出内置背景。'), findsOneWidget);
      expect(
        find.byKey(const Key('profile-wallpaper-packs-coming-retry')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('profile-wallpaper-packs-unavailable')),
        findsNothing,
      );
      expect(find.text('背景包暂时无法下载，先列出内置背景。'), findsNothing);
      expect(find.byKey(const Key('legacy-grid')), findsOneWidget);
      expect(
        find.byKey(const Key('profile-wallpaper-local-w31')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final (locale, text) in const [
    (Locale('zh', 'TW'), '背景包會在正式版提供，先列出內建背景。'),
    (
      Locale('en', 'US'),
      'Wallpaper packs come with the full release. Built-in wallpapers are listed below.',
    ),
  ]) {
    test('the coming-later notice in $locale', () {
      expect(
        AppStrings.resolve(locale).text('profile.wallpaper.packsComing'),
        text,
      );
    });
  }

  testWidgets('unreadable unlocks keep the packs and retry only the unlocks', (
    tester,
  ) async {
    final port = _FakeWallpaperPacks()
      ..catalog = [
        const ProfileWallpaperPack('p01', 'Free', ['w54', 'w121']),
        const ProfileWallpaperPack('p09', 'Carrack', ['w31']),
      ]
      ..unlocksError = StateError('unlocks');
    await tester.binding.setSurfaceSize(const Size(1280, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      _app(
        ProfileWallpaperDecoration(
          port: port,
          currentId: 'none',
          selectedId: 'none',
          legacy: const SizedBox(key: Key('legacy-grid')),
          onUse: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    final notice = find.byKey(
      const Key('profile-wallpaper-unlocks-unavailable'),
    );
    expect(notice, findsOneWidget);
    expect(find.text('解锁记录暂时读不到，已解锁的背景可能显示为锁住。'), findsOneWidget);
    expect(find.byKey(const Key('profile-wallpaper-pack-p09')), findsOneWidget);
    expect(
      find.byKey(const Key('profile-wallpaper-target-w54')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('profile-wallpaper-target-w31')), findsNothing);
    expect(port.unlockReads, 1);
    expect(port.packReads, 1);

    port
      ..unlocksError = null
      ..owned = const ProfileWallpaperUnlocks({'w31'});
    await tester.tap(
      find.byKey(const Key('profile-wallpaper-unlocks-unavailable-retry')),
    );
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
    expect(
      find.byKey(const Key('profile-wallpaper-target-w31')),
      findsOneWidget,
    );
    expect(port.unlockReads, 2);
    expect(port.packReads, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a line without download sites is not shown (D793)', (
    tester,
  ) async {
    final port = _FakeWallpaperPacks()
      ..preferences = (line: 'jp', autoDownloadUnlocked: true)
      ..lines = {'hk'};
    await tester.pumpWidget(_app(ProfileWallpaperSettings(port: port)));
    await tester.pumpAndSettle();
    final control = tester.widget<StarBridgeSegmentedControl<String>>(
      find.byType(StarBridgeSegmentedControl<String>),
    );
    expect(control.value, 'auto', reason: 'a saved Japan line runs as auto');
    expect(
      [for (final segment in control.segments) segment.value],
      ['auto', 'hk'],
    );
    expect(find.text('日本'), findsNothing);
    expect(find.text('日本线路已停用'), findsNothing);
    expect(port.saves, 0);
    expect(port.preferences.line, 'jp', reason: 'the saved choice is kept');
    await tester.tap(find.text('香港'));
    await tester.pumpAndSettle();
    expect(port.preferences, (line: 'hk', autoDownloadUnlocked: true));
  });

  testWidgets('a build without download sites shows no download group', (
    tester,
  ) async {
    final port = _FakeWallpaperPacks()..lines = <String>{};
    await tester.pumpWidget(_app(ProfileWallpaperSettings(port: port)));
    await tester.pumpAndSettle();
    expect(find.byType(StarBridgeSegmentedControl<String>), findsNothing);
    expect(find.byKey(const Key('settings-wallpaper-auto-pack')), findsNothing);
    expect(find.text('此版本不提供背景下载'), findsNothing);
  });

  testWidgets('an older Host offers every line without a reason', (
    tester,
  ) async {
    final port = _FakeWallpaperPacks()
      ..preferences = (line: 'jp', autoDownloadUnlocked: true);
    await tester.pumpWidget(_app(ProfileWallpaperSettings(port: port)));
    await tester.pumpAndSettle();
    final control = tester.widget<StarBridgeSegmentedControl<String>>(
      find.byType(StarBridgeSegmentedControl<String>),
    );
    expect(control.value, 'jp');
    expect(control.segments.every((segment) => segment.enabled), isTrue);
    expect(find.text('日本线路已停用'), findsNothing);
  });

  testWidgets(
    'automatic pack download starts enabled and preserves the selected line',
    (tester) async {
      final port = _FakeWallpaperPacks();
      await tester.pumpWidget(_app(ProfileWallpaperSettings(port: port)));
      await tester.pumpAndSettle();
      final toggle = find.byKey(const Key('settings-wallpaper-auto-pack'));
      expect(tester.widget<StarBridgeSwitch>(toggle).value, isTrue);
      expect(port.preferences, (line: 'auto', autoDownloadUnlocked: true));
      await tester.tap(find.text('香港'));
      await tester.pumpAndSettle();
      expect(port.preferences, (line: 'hk', autoDownloadUnlocked: true));
      await tester.tap(
        find.descendant(of: toggle, matching: find.byType(Switch)),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<StarBridgeSwitch>(toggle).value, isFalse);
      expect(port.preferences, (line: 'hk', autoDownloadUnlocked: false));
    },
  );

  testWidgets(
    'confirmed unlock prompts once, queues a pack, and opens decorations',
    (tester) async {
      final port = _FakeWallpaperPacks()
        ..owned = const ProfileWallpaperUnlocks({})
        ..catalog = [
          const ProfileWallpaperPack('v5-stanton', 'Stanton', ['w180']),
        ];
      addTearDown(port.events.close);
      await tester.pumpWidget(
        _app(
          ProfileWallpaperScope(
            port: port,
            child: ProfileWallpaperUnlockNotice(
              currentWallpaper: () => 'none',
              child: const SizedBox.shrink(),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.textContaining('新背景已解锁'), findsNothing);
      port.owned = const ProfileWallpaperUnlocks({'w180'});
      port.events.add(null);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('新背景已解锁'), findsOneWidget);
      expect(port.commands, ['newlyUnlocked:v5-stanton']);
      port.events.add(null);
      await tester.pump();
      expect(port.commands, ['newlyUnlocked:v5-stanton']);
      await tester.tap(find.text('装饰'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.byKey(const Key('profile-wallpaper-pack-list')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'prepareUse must confirm verification before the existing save is sent',
    () async {
      final h = Harness();
      addTearDown(h.close);
      h.session.acceptHostCapabilities([
        'account.callSign',
        'wallpapers.manifest',
      ]);
      final profile = await h.port.read();
      final draft = edit(
        profile,
        callSign: profile.callSign,
        wallpaperId: 'w180',
      );
      h.connection.wallpaperReady = false;
      final failed = await h.port.save(draft);
      expect(failed.failureKey, 'profile.wallpaper.verifyFailed');
      expect(
        h.connection.requests.where(
          (r) => r.name == 'personalProfile.localSave',
        ),
        isEmpty,
      );
      h.connection.wallpaperReady = true;
      expect(
        (await h.port.save(draft)).outcome,
        PersonalProfileActionOutcome.completed,
      );
      expect(
        h.connection.requests
            .map((r) => r.name)
            .where(
              (name) =>
                  name == 'wallpapers.prepareUse' ||
                  name == 'personalProfile.localSave',
            ),
        [
          'wallpapers.prepareUse',
          'wallpapers.prepareUse',
          'personalProfile.localSave',
        ],
      );
    },
  );

  test('locked write errors have dedicated copy in all three languages', () {
    const error = BridgeRemoteException('PERSONAL_PROFILE_BACKGROUND_LOCKED');
    expect(profileSaveFailureKey(error), 'profile.wallpaper.locked');
    expect(profilePageSaveFailureKey(error), 'profile.wallpaper.locked');
    for (final locale in AppStrings.supportedLocales) {
      final strings = AppStrings.resolve(locale);
      for (final key in [
        'locked',
        'failed',
        'diskFull',
        'clear',
        'autoPack',
        'manualUnavailable',
        'route',
        'auto',
        'hk',
        'jp',
        'unlocked',
        'journeyStanton',
        'ownCarrack',
      ]) {
        expect(
          strings.text('profile.wallpaper.$key'),
          isNot('profile.wallpaper.$key'),
        );
      }
    }
  });

  test('test catalog entries never imply an account unlock', () {
    final wire = jsonDecode(
      File('$_fixtures/manifest-snapshot.json').readAsStringSync(),
    ) as Map;
    final packs = <ProfileWallpaperPack>[
      for (final row in (wire['packs'] as List).cast<Map>())
        ProfileWallpaperPack(row['id'] as String, row['nameKey'] as String, [
          for (final image in (row['images'] as List).cast<Map>())
            image['id'] as String,
        ]),
    ];
    expect(orderedProfileWallpaperPacks(packs, null).first.id, 'p01');
    expect(canSelectProfileWallpaper('w180', null), isFalse);
    expect(
      canSelectProfileWallpaper(
        'w180',
        const ProfileWallpaperUnlocks({'w180'}),
      ),
      isTrue,
    );
  });
}

const _menuOwner = PersonalProfileSnapshot.available(
  allowEditing: false,
  callSign: 'Wallpaper pilot',
  gameHandle: '',
  about: '',
  avatarStyle: 0,
  wallpaperId: 'w180',
  visibility: PersonalProfileVisibility.everyone,
  presenceIntent: PersonalProfilePresenceIntent.none,
  affiliations: [],
  availabilityWindows: [],
  timeZoneLabel: '',
  gameplayMinutes: null,
  activityRhythm: PersonalProfileActivityRhythm.casual,
  roles: [],
  participationInterests: [],
  supportCapabilities: [],
  shipWishlist: [],
  favoriteShips: [],
  hangarSummary: PersonalProfileHangarSummary.empty(),
  moduleLayout: [],
);

Widget _app(Widget child, {AssetBundle? bundle}) {
  const locale = Locale('zh', 'CN');
  return MaterialApp(
    locale: locale,
    supportedLocales: AppStrings.supportedLocales,
    localizationsDelegates: const [
      AppStringsDelegate(),
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: buildStarBridgeTheme(
      StyleRegistry()
          .resolve(FutureRestraintStyle.id, AppearanceMode.dark)
          .tokens,
      locale,
    ),
    home: Scaffold(
      body: bundle == null
          ? child
          : DefaultAssetBundle(bundle: bundle, child: child),
    ),
  );
}

final class _WallpaperBundle extends CachingAssetBundle {
  static const _defaultPath = 'assets/profile-wallpapers/sc-4k-exterior-3.jpg';
  static const _thumbnail = 'assets/profile-wallpapers/thumbs/w180.jpg';
  int defaultReads = 0, thumbnailReads = 0;

  @override
  Future<ByteData> load(String key) {
    if (key == 'AssetManifest.bin') {
      return SynchronousFuture(
        const StandardMessageCodec().encodeMessage({
          _defaultPath: [
            {'asset': _defaultPath},
          ],
          _thumbnail: [
            {'asset': _thumbnail},
          ],
        })!,
      );
    }
    if (key == _defaultPath) defaultReads++;
    if (key == _thumbnail) thumbnailReads++;
    if (key == _defaultPath || key == _thumbnail) {
      return SynchronousFuture(
        ByteData.sublistView(
          File('$_fixtures/${key.split('/').last}').readAsBytesSync(),
        ),
      );
    }
    return rootBundle.load(key);
  }
}

final class FakeWallpaperPacks implements ProfileWallpaperPacks {
  List<ProfileWallpaperPack> catalog = [];
  ProfileWallpaperUnlocks? owned;
  final statuses = <String, WallpaperImageStatus>{};
  final pending = <String, Future<WallpaperImageStatus>>{};
  final packStatuses = <String, WallpaperPackStatus>{};
  final commands = <String>[];
  final events = StreamController<void>.broadcast();
  int ownerReads = 0, unlockReads = 0;
  WallpaperPreferences preferences = (line: 'auto', autoDownloadUnlocked: true);

  @override
  bool get available => true;
  @override
  int get generation => 1;
  @override
  Stream<void> get changes => events.stream;
  Object? packsError, unlocksError;
  int packReads = 0;
  Future<List<ProfileWallpaperPack>> Function()? readPacks;
  @override
  Future<List<ProfileWallpaperPack>> packs() async {
    packReads++;
    if (readPacks case final read?) return read();
    if (packsError case final error?) throw error;
    return catalog;
  }

  @override
  Future<ProfileWallpaperUnlocks?> unlocks() async {
    unlockReads++;
    if (unlocksError case final error?) throw error;
    return owned;
  }

  @override
  Future<WallpaperImageStatus> image(String id, {required bool visitor}) async {
    if (!visitor) ownerReads++;
    final held = pending[id];
    if (held != null) return held;
    return statuses[id] ?? const WallpaperImageStatus('unknown');
  }

  @override
  Future<WallpaperImageStatus> downloadImage(
    String id, {
    required bool visitor,
  }) => image(id, visitor: visitor);
  @override
  Future<WallpaperPackStatus> pack(String id) async =>
      packStatuses[id] ?? (downloadedBytes: 0, totalBytes: 100, inUse: false);
  @override
  Future<void> downloadPack(String id, {bool newlyUnlocked = false}) async =>
      commands.add('${newlyUnlocked ? 'newlyUnlocked' : 'download'}:$id');
  @override
  Future<void> deletePack(String id) async => commands.add('delete:$id');
  @override
  Future<void> retry(String id) async => commands.add('retry:$id');
  Set<String>? lines;
  int saves = 0;
  @override
  Future<WallpaperSettings> settings() async =>
      (saved: preferences, lines: lines);
  @override
  Future<WallpaperSettings> saveSettings(WallpaperPreferences settings) async {
    saves++;
    return (saved: preferences = settings, lines: lines);
  }
}
