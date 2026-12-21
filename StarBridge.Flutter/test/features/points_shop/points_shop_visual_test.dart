import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_packs.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_page.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_presentation.dart';

import '../friends/social_layout_test.dart' show size, loadFonts;
import '../personal_profile/profile_wallpaper_packs_test.dart'
    show FakeWallpaperPacks;
import 'points_chat_bubbles_test.dart' show bubbleShopApp, bubbleTestHost;
import 'points_shop_capacity_fixture.dart';
import 'points_shop_fake_port.dart';

/// Wallpaper thumbnails on disk: STARBRIDGE_WALLPAPER_THUMBS (the pack
/// thumbnails) or the installed profile thumbnails.
final _thumbDir =
    Platform.environment['STARBRIDGE_WALLPAPER_THUMBS']?.trim().isNotEmpty ==
        true
    ? Platform.environment['STARBRIDGE_WALLPAPER_THUMBS']!.trim()
    : 'assets/profile-wallpapers/thumbs';
final _thumbIds = Directory(_thumbDir).existsSync()
    ? ([
        for (final f in Directory(_thumbDir).listSync().whereType<File>())
          if (f.path.endsWith('.jpg'))
            f.uri.pathSegments.last.replaceAll('.jpg', ''),
      ]..sort())
    : const <String>[];

/// A local catalog only. The actual shop owns layout, interaction and routes.
List<PointsCatalogItem> _items(int count, {int orisonPrice = 2000}) {
  final places = pointsItemPresentations.keys.where(
    (id) => id.startsWith('wallpapers.') && !id.startsWith(shipPackPrefix),
  );
  final sets = {
    'wallpapers.far-stars',
    'wallpapers.new-babbage',
    'wallpapers.orison',
    ...places,
    ...pointsItemPresentations.keys.where(
      (id) => id.startsWith(shipPackPrefix),
    ),
    ...capacityItems()
        .where((item) => item.id.startsWith(shipPackPrefix))
        .map((item) => item.id),
  }.take(count - 16);
  return [
    const PointsCatalogItem(
      id: 'visor.nightfall-signal',
      kind: PointsItemKind.visor,
      price: 11000,
    ),
    const PointsCatalogItem(
      id: 'visor.nightshade-v2',
      kind: PointsItemKind.visor,
      price: 7000,
    ),
    verdict,
    for (final id in pointsItemPresentations.keys.where(
      (id) => id.startsWith('bubble.'),
    ))
      PointsCatalogItem(id: id, kind: PointsItemKind.chatBubble, price: 5000),
    for (final (i, id) in sets.indexed)
      PointsCatalogItem(
        id: id,
        kind: PointsItemKind.background,
        price: i == 0
            ? 1000
            : i == 2
            ? orisonPrice
            : 1200 + (i % 5) * 300,
        regularPrice: i == 0 ? 2000 : null,
        owned: id == 'wallpapers.lorville' || i >= 40 && i % 6 == 1,
        wallpapers: [
          for (
            var j = 0;
            j <
                (i == 0
                    ? 11
                    : i == 2
                    ? 10
                    : 3);
            j++
          )
            _thumbIds.isEmpty
                ? 'w${50 + (i * 11 + j) % 40}'
                : _thumbIds[(i * 11 + j) % _thumbIds.length],
        ],
      ),
    showcase,
    const PointsCatalogItem(
      id: achievementShowcaseSlotItemId,
      kind: PointsItemKind.slot,
      free: 1,
      max: 5,
      priceSteps: [PointsPriceStep(2, 5, 600)],
    ),
    const PointsCatalogItem(
      id: 'celebration.g1',
      kind: PointsItemKind.celebration,
      price: 1200,
    ),
  ];
}

Future<void> _images(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.pump(const Duration(milliseconds: 500));
    final elements = find.byType(Image).evaluate().toList();
    await tester.runAsync(() async {
      await Future.wait([
        for (final e in elements)
          precacheImage((e.widget as Image).image, e, onError: (_, _) {}),
      ]).timeout(const Duration(seconds: 8), onTimeout: () => []);
    });
  }
  await tester.pump(const Duration(milliseconds: 500));
}

Future<void> precacheFile(ImageProvider provider) {
  final done = Completer<void>();
  final stream = provider.resolve(ImageConfiguration.empty);
  late final ImageStreamListener listener;
  listener = ImageStreamListener(
    (_, _) {
      stream.removeListener(listener);
      if (!done.isCompleted) done.complete();
    },
    onError: (_, _) {
      stream.removeListener(listener);
      if (!done.isCompleted) done.complete();
    },
  );
  stream.addListener(listener);
  return done.future;
}

void main() {
  final dir = Platform.environment['STARBRIDGE_TEST_VISUAL_DIR']?.trim() ?? '';
  if (dir.isEmpty) {
    test('shop captures require STARBRIDGE_TEST_VISUAL_DIR', () {}, skip: true);
    return;
  }
  setUpAll(loadFonts);
  for (final light in [false, true]) {
    final theme = light ? 'light' : 'dark';
    for (final (width, count, state, id) in <(int, int, String, String?)>[
      for (final w in [1280, 900])
        for (final n in [56, 100])
          for (final page in ['all', 'backgrounds']) (w, n, page, null),
      (1280, 56, 'set-discount', 'wallpapers.far-stars'),
      (900, 56, 'set-discount', 'wallpapers.far-stars'),
      (1280, 56, 'visor-short', 'visor.nightfall-signal'),
      (1280, 56, 'bubble-owned', 'bubble.carbon'),
      (1280, 56, 'slot-nth', achievementShowcaseSlotItemId),
      (1280, 56, 'price-changed', 'wallpapers.orison'),
    ]) {
      final name = 'shop-$count-$width-$state-$theme';
      testWidgets(name, timeout: const Timeout(Duration(minutes: 2)), (
        tester,
      ) async {
        final original = debugDisableShadows;
        debugDisableShadows = false;
        try {
          size(tester, Size(width.toDouble(), 900));
          final key = GlobalKey();
          final items = _items(count);
          expect(items, hasLength(count));
          final packs = FakeWallpaperPacks();
          addTearDown(packs.events.close);
          for (final id in items.expand((e) => e.wallpapers)) {
            final file = File('$_thumbDir/$id.jpg');
            if (file.existsSync()) {
              packs.statuses[id] = WallpaperImageStatus(
                'ready',
                thumbnailPath: file.absolute.path,
                readyForUse: true,
              );
            }
          }
          PointsReadOk<PointsCatalog> catalog(List<PointsCatalogItem> list) =>
              PointsReadOk(
                PointsCatalog(
                  quality: const {},
                  milestones: const {},
                  items: list,
                ),
              );
          // File thumbnails only decode outside fake async: warm the cache
          // with the provider the thumbnail widget asks for.
          imageCache.maximumSizeBytes = 1 << 30;
          await tester.runAsync(() async {
            await Future.wait([
              for (final status in packs.statuses.values)
                precacheFile(
                  ResizeImage(
                    FileImage(File(status.thumbnailPath!)),
                    width: 640,
                  ),
                ),
            ]).timeout(const Duration(seconds: 30), onTimeout: () => []);
          });
          final port = FakePointsShopPort()
            ..catalogRead = catalog(items)
            ..ownedRead = const PointsReadOk([
              PointsOwnedItem(itemId: 'bubble.carbon', source: 'redeem'),
              PointsOwnedItem(itemId: 'visor.nightshade-v2', source: 'redeem'),
              PointsOwnedItem(itemId: 'celebration.g1', source: 'redeem'),
            ]);
          final shop = CapacityShop(port);
          addTearDown(shop.dispose);
          final host = bubbleTestHost();
          addTearDown(host.close);
          await tester.pumpWidget(
            RepaintBoundary(
              key: key,
              child: DefaultAssetBundle(
                bundle: shopArtBundle(),
                child: bubbleShopApp(
                  host,
                  ProfileWallpaperScope(
                    port: packs,
                    child: PointsShopPage(controller: shop, onUse: (_, _, _) {}),
                  ),
                  light: light,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          if (state == 'backgrounds') {
            await tester.tap(shopKey('tab-background'));
            await tester.pumpAndSettle();
          }
          if (id != null) {
            final card = shopKey('card-$id');
            if (card.hitTestable().evaluate().isEmpty) {
              await tester.scrollUntilVisible(
                card,
                320,
                scrollable: find
                    .descendant(
                      of: shopKey('shop-shelves'),
                      matching: find.byType(Scrollable),
                    )
                    .first,
              );
              await tester.pumpAndSettle();
            }
            await tester.tap(card);
            await tester.pumpAndSettle();
            expect(shopKey('shop-detail'), findsOneWidget);
            if (state == 'price-changed') {
              port.catalogRead = catalog(_items(count, orisonPrice: 2400));
              port.redeemAnswers.add(
                const PointsRedeemRejected(PointsRedeemCode.priceChanged),
              );
              await tester.tap(shopKey('redeem-confirm-action'));
              await tester.pumpAndSettle();
              expect(find.text('兑换 2,400 点'), findsOneWidget);
            }
            if (state == 'bubble-owned') {
              expect(find.text('立即装备'), findsOneWidget);
            }
          }
          await _images(tester);
          expect(tester.takeException(), isNull);
          await tester.runAsync(() async {
            final boundary =
                key.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await boundary.toImage();
            try {
              final data = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              final file = File('$dir/$name.png');
              await file.parent.create(recursive: true);
              await file.writeAsBytes(data!.buffer.asUint8List());
            } finally {
              image.dispose();
            }
          });
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(seconds: 1));
        } finally {
          // Reset inside the body: invariants are checked before tear-downs.
          debugDisableShadows = original;
        }
      });
    }
  }
}
