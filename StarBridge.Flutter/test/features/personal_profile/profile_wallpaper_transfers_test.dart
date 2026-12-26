import 'package:flutter/material.dart';
import 'package:starbridge_flutter/features/settings/wallpaper_storage_row.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/icons/standard_icon.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_decoration.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_packs.dart';

import '../friends/social_layout_test.dart' show app;
import 'profile_wallpaper_packs_test.dart' show FakeWallpaperPacks;

const _ready = WallpaperImageStatus('local', readyForUse: true);
Finder _tile(String id) => find.byKey(Key('profile-wallpaper-choice-$id'));

void main() {
  late FakeWallpaperPacks port;
  late List<String> chosen;
  Future<void> showPicker(WidgetTester tester) async {
    chosen = [];
    port = FakeWallpaperPacks()
      ..catalog = const [
        ProfileWallpaperPack('p', 'p', ['w40', 'w54']),
      ]
      ..owned = const ProfileWallpaperUnlocks({'w40'})
      ..packStatuses['p'] = (downloadedBytes: 40, totalBytes: 100, inUse: false)
      ..statuses['w40'] = const WallpaperImageStatus('thumbnailOnly')
      ..statuses['w54'] = const WallpaperImageStatus('thumbnailOnly');
    addTearDown(port.events.close);
    await tester.pumpWidget(
      app(
        ProfileWallpaperDecoration(
          port: port,
          currentId: 'none',
          selectedId: 'none',
          legacy: const SizedBox.shrink(),
          onUse: chosen.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('tap queues once across groups, then uses the requested image', (
    tester,
  ) async {
    await showPicker(tester);
    expect(
      find.descendant(of: _tile('w40'), matching: find.byType(StandardIcon)),
      findsNothing,
    );
    await tester.tap(_tile('w40'));
    await tester.pumpAndSettle();
    expect(find.text('40%'), findsNothing);
    expect(find.text('正在下载 · 40%'), findsNWidgets(2));
    await tester.tap(_tile('w54'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: _tile('w54'), matching: find.text('已选择，准备好后自动换上')),
      findsOneWidget,
    );
    expect(port.commands, ['download:p']);
    expect(chosen, isEmpty);
    port.statuses['w54'] = _ready;
    port.packStatuses['p'] = (
      downloadedBytes: 100,
      totalBytes: 100,
      inUse: false,
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(chosen, ['w54']);
    expect(
      find.descendant(
        of: _tile('w54'),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('single-pack groups show retry details only in each header', (
    tester,
  ) async {
    await showPicker(tester);
    await tester.tap(_tile('w40'));
    await tester.pumpAndSettle();
    port.statuses['w54'] = const WallpaperImageStatus(
      'failed',
      error: 'wallpaper.network',
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('下载失败 · 网络连接失败'), findsNWidgets(2));
    expect(find.text('重试'), findsNWidgets(2));
    for (final id in ['w40', 'w54']) {
      expect(
        find.descendant(of: _tile(id), matching: find.text('重试')),
        findsNothing,
      );
      expect(
        find.descendant(of: _tile(id), matching: find.textContaining('网络连接失败')),
        findsNothing,
      );
    }
    expect(chosen, isEmpty);
    port.statuses['w40'] = _ready;
    port.statuses['w54'] = _ready;
    await tester.tap(find.text('重试').first);
    await tester.pumpAndSettle();
    expect(port.commands, ['download:p', 'retry:w54', 'download:p']);
    expect(chosen, ['w40']);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
    'group failure stays in the header while another pack downloads',
    (tester) async {
      await showPicker(tester);
      port.catalog = const [
        ProfileWallpaperPack('p', 'p', ['w54', 'w121']),
        ProfileWallpaperPack('q', 'q', ['w29']),
      ];
      port.packStatuses['q'] = (
        downloadedBytes: 60,
        totalBytes: 300,
        inUse: false,
      );
      port.statuses['w121'] = const WallpaperImageStatus('thumbnailOnly');
      port.statuses['w29'] = const WallpaperImageStatus(
        'failed',
        error: 'wallpaper.network',
      );
      port.events.add(null);
      await tester.pumpAndSettle();
      expect(find.text('下载失败 · 网络连接失败'), findsOneWidget);
      expect(
        find.descendant(of: _tile('w29'), matching: find.text('网络连接失败')),
        findsNothing,
      );
      expect(
        find.descendant(of: _tile('w29'), matching: find.text('重试')),
        findsNothing,
      );
      await tester.tap(_tile('w54'));
      await tester.pumpAndSettle();
      expect(find.text('下载失败 · 网络连接失败'), findsOneWidget);
      expect(find.text('40%'), findsNothing);
      expect(
        find.descendant(of: _tile('w29'), matching: find.text('重试')),
        findsNothing,
      );
      port.statuses['w54'] = _ready;
      port.statuses['w121'] = _ready;
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('下载失败 · 网络连接失败'), findsOneWidget);
      await tester.tap(
        find.byKey(
          const Key('wallpaper-group-retry-profile.wallpaper.freePack-true'),
        ),
      );
      await tester.pumpAndSettle();
      expect(port.commands, ['download:p', 'retry:w29', 'download:q']);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('ready thumbnail accepts pointer, Enter and Space', (
    tester,
  ) async {
    await showPicker(tester);
    port.statuses['w40'] = _ready;
    port.events.add(null);
    await tester.pumpAndSettle();
    await tester.tap(_tile('w40'));
    await tester.pumpAndSettle();
    final target = find.byKey(const Key('profile-wallpaper-target-w40'));
    final focus = find.descendant(of: target, matching: find.byType(Focus));
    Focus.of(
      tester.element(
        find.descendant(of: focus.last, matching: find.byType(SizedBox)).last,
      ),
    ).requestFocus();
    await tester.pump();
    for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }
    expect(chosen, ['w40', 'w40', 'w40']);
    expect(port.commands, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('settings clears cached packs and protects packs in use', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await showPicker(tester);
    port.catalog = [
      ...port.catalog,
      const ProfileWallpaperPack('q', 'q', ['w121']),
      const ProfileWallpaperPack('used', 'used', ['w29']),
    ];
    port.packStatuses['q'] = (
      downloadedBytes: 100,
      totalBytes: 100,
      inUse: false,
    );
    port.packStatuses['used'] = (
      downloadedBytes: 100,
      totalBytes: 100,
      inUse: true,
    );
    port.events.add(null);
    await tester.pumpAndSettle();
    await tester.pumpWidget(app(WallpaperStorageRow(port: port)));
    await tester.pumpAndSettle();
    expect(find.text('个人页背景'), findsOneWidget);
    await tester.tap(find.byKey(const Key('wallpaper-storage-clear')));
    await tester.pumpAndSettle();
    expect(port.commands, ['delete:p', 'delete:q']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('two rows of an owned group expand and collapse', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await showPicker(tester);
    final ids = [for (var i = 200; i < 221; i++) 'w$i'];
    port.catalog = [ProfileWallpaperPack('long', 'long', ids)];
    port.owned = ProfileWallpaperUnlocks(ids.toSet());
    port.events.add(null);
    await tester.pumpAndSettle();
    final expand = find.byKey(const Key('expand-profile.wallpaper.other-true'));
    expect(_tile(ids.last), findsNothing);
    await tester.tap(expand);
    await tester.pumpAndSettle();
    expect(_tile(ids.last), findsOneWidget);
    await tester.tap(expand);
    await tester.pumpAndSettle();
    expect(_tile(ids.last), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('earlier pack completion cannot override a newer choice', (
    tester,
  ) async {
    await showPicker(tester);
    port.catalog = [
      ...port.catalog,
      const ProfileWallpaperPack('q', 'q', ['w121']),
    ];
    port.statuses['w121'] = _ready;
    port.events.add(null);
    await tester.pumpAndSettle();
    await tester.tap(_tile('w40'));
    await tester.pumpAndSettle();
    await tester.tap(_tile('w121'));
    await tester.pumpAndSettle();
    expect(chosen, ['w121']);
    port.statuses['w40'] = _ready;
    port.statuses['w54'] = _ready;
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(chosen, ['w121']);
    expect(port.commands, ['download:p']);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
