import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_card_wallpaper.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_download_backdrop.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_packs.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_unlock_notice.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_art.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';

import '../friends/social_layout_test.dart' show app;
import 'profile_wallpaper_packs_test.dart' show FakeWallpaperPacks;

void main() {
  const thumb = 'test/features/personal_profile/fixtures/wallpapers/w180.jpg';
  Widget notice(FakeWallpaperPacks port) => app(
    ProfileWallpaperScope(
      port: port,
      child: ProfileWallpaperUnlockNotice(
        currentWallpaper: () => 'none',
        child: const SizedBox.shrink(),
      ),
    ),
  );

  testWidgets('only skipped candidates retry on the next observation', (tester) async {
    final port = FakeWallpaperPacks()
      ..owned = const ProfileWallpaperUnlocks({'w93'})
      ..skipped = {'w93'}
      ..catalog = const [
        ProfileWallpaperPack('mixed', 'mixed', ['w93', 'w54']),
      ];
    addTearDown(port.events.close);
    await tester.pumpWidget(notice(port));
    await tester.pumpAndSettle();
    expect(port.candidates['mixed'], ['w93', 'w54']);
    port.skipped.clear();
    port.events.add(null);
    await tester.pumpAndSettle();
    expect(port.candidates['mixed'], ['w93']);
    port.events.add(null);
    await tester.pumpAndSettle();
    expect(port.commands, ['automatic:mixed', 'automatic:mixed']);
  });

  testWidgets('first owned read filters mixed images once without a notice', (
    tester,
  ) async {
    final port = FakeWallpaperPacks()
      ..owned = const ProfileWallpaperUnlocks({'w93'})
      ..catalog = const [
        ProfileWallpaperPack('mixed', 'mixed', ['w93', 'w94', 'w54']),
      ];
    addTearDown(port.events.close);
    await tester.pumpWidget(notice(port));
    await tester.pumpAndSettle();
    expect(port.candidates['mixed'], ['w93', 'w54']);
    expect(find.byType(SnackBar), findsNothing);
    await port.deletePack('mixed');
    port.events.add(null);
    await tester.pumpAndSettle();
    expect(port.commands, ['automatic:mixed', 'delete:mixed']);
  });

  testWidgets('disabled preference blocks public and redeemed candidates', (
    tester,
  ) async {
    final port = FakeWallpaperPacks()
      ..preferences = (line: 'auto', autoDownloadUnlocked: false)
      ..owned = const ProfileWallpaperUnlocks({'w93'})
      ..catalog = const [
        ProfileWallpaperPack('mixed', 'mixed', ['sc-4k-exterior-3', 'w93', 'w54']),
      ];
    addTearDown(port.events.close);
    await tester.pumpWidget(notice(port));
    await tester.pumpAndSettle();
    await ProfileWallpaperRefresh.redeemed(port, ['w93']);
    expect(port.commands, isEmpty);
  });

  testWidgets('generation change drops a pending catalog read', (tester) async {
    final pending = Completer<List<ProfileWallpaperPack>>();
    final port = FakeWallpaperPacks()
      ..owned = const ProfileWallpaperUnlocks({'w93'})
      ..readPacks = () => pending.future;
    addTearDown(port.events.close);
    await tester.pumpWidget(notice(port));
    // Localizations load first; let the old-generation read start.
    await tester.pump();
    expect(port.packReads, 1);
    port.generation++;
    pending.complete(const [ProfileWallpaperPack('old', 'old', ['w93'])]);
    await tester.pumpAndSettle();
    expect(port.commands, isEmpty);
  });

  testWidgets('hidden backdrop stops polling and resumes once', (tester) async {
    final port = FakeWallpaperPacks()
      ..statuses['w93'] = const WallpaperImageStatus('downloading');
    addTearDown(port.events.close);
    await tester.pumpWidget(app(ProfileWallpaperScope(
      port: port,
      child: const DownloadableProfileBackdrop(id: 'w93', visitor: false),
    )));
    await tester.pumpAndSettle();
    final reads = port.ownerReads;
    expect(reads, greaterThan(0));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    try {
      await tester.pump(const Duration(seconds: 12));
      expect(port.ownerReads, reads);
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
    await tester.pump();
    expect(port.ownerReads, reads + 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final visitor in [true, false]) {
    testWidgets('legacy placeholder to original visitor=$visitor', (
      tester,
    ) async {
      final port = FakeWallpaperPacks()
        ..statuses['sc-21'] = const WallpaperImageStatus(
          'thumbnailOnly',
          thumbnailPath: thumb,
        );
      addTearDown(port.events.close);
      await tester.pumpWidget(
        app(
          ProfileWallpaperScope(
            port: port,
            child: DownloadableProfileBackdrop(id: 'sc-21', visitor: visitor),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(port.downloadReads, visitor ? 1 : 0);
      expect(find.byType(ImageFiltered), findsOneWidget);
      port.statuses['sc-21'] = const WallpaperImageStatus(
        'local',
        localPath: thumb,
        readyForUse: true,
      );
      port.events.add(null);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('profile-wallpaper-local')), findsOneWidget);
      expect(find.byKey(const Key('profile-wallpaper-fade')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets('a late visitor read never replaces the next offline default', (
    tester,
  ) async {
    final pending = Completer<WallpaperImageStatus>();
    final port = FakeWallpaperPacks()..pending['sc-21'] = pending.future;
    addTearDown(port.events.close);
    Widget page(String id) => app(
      ProfileWallpaperScope(
        port: port,
        child: DownloadableProfileBackdrop(id: id, visitor: true),
      ),
    );
    await tester.pumpWidget(page('sc-21'));
    await tester.pumpWidget(page('sc-38'));
    pending.complete(const WallpaperImageStatus('local', localPath: thumb));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('profile-wallpaper-fallback')), findsOneWidget);
    expect(find.byKey(const Key('profile-wallpaper-local')), findsNothing);
    expect(port.downloadReads, 0);
  });
  testWidgets('hover card only reads verified legacy preview', (tester) async {
    final port = FakeWallpaperPacks()
      ..statuses['sc-21'] = const WallpaperImageStatus(
        'thumbnailOnly',
        thumbnailPath: thumb,
      );
    addTearDown(port.events.close);
    await tester.pumpWidget(
      app(
        ProfileWallpaperScope(
          port: port,
          child: const ProfileCardWallpaper(id: 'sc-21', visitor: true),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final files = tester
        .widgetList<Image>(find.byType(Image))
        .map((image) => image.image)
        .whereType<ResizeImage>()
        .map((image) => image.imageProvider)
        .whereType<FileImage>();
    expect(files.single.file.path, thumb);
    expect(port.ownerReads, 0);
    expect(port.downloadReads, 0);
    expect(port.commands, isEmpty);
  });
  testWidgets(
    'default and free packs queue once without unlocks, redemption queues the matching set',
    (tester) async {
      final port = FakeWallpaperPacks()
        ..catalog = const [
          ProfileWallpaperPack('default', 'default', ['sc-4k-exterior-3']),
          ProfileWallpaperPack('free', 'free', ['sc-21', 'w54']),
          ProfileWallpaperPack('paid', 'paid', ['sc-02', 'sc-03']),
        ];
      addTearDown(port.events.close);
      await tester.pumpWidget(
        app(
          ProfileWallpaperScope(
            port: port,
            child: ProfileWallpaperUnlockNotice(
              currentWallpaper: () => 'none',
              child: const SizedBox.shrink(),
            ),
          ),
        ),
      );
      port.events.add(null);
      await tester.pumpAndSettle();
      expect(port.commands, ['automatic:default', 'automatic:free']);
      port.owned = const ProfileWallpaperUnlocks({'sc-02', 'sc-03'});
      await ProfileWallpaperRefresh.redeemed(port, ['sc-02', 'sc-03']);
      expect(port.commands, [
        'automatic:default',
        'automatic:free',
        'automatic:paid',
      ]);
    },
  );
  testWidgets('celebration image fails to a flat color', (tester) async {
    await tester.pumpWidget(
      app(
        const PointsItemArt(
          item: PointsCatalogItem(
            id: 'fixture',
            kind: PointsItemKind.celebration,
            price: 10,
          ),
        ),
      ),
    );
    await tester.pump();
    final image = tester.widget<Image>(find.byType(Image));
    final fallback = image.errorBuilder!(
      tester.element(find.byType(Image)),
      StateError('missing'),
      null,
    );
    expect(fallback, isA<ColoredBox>());
    expect(fallback.key, const Key('celebration-flat-background'));
  });
}
