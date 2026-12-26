import 'package:starbridge_flutter/design_system/icons/points_coin_mark.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:starbridge_flutter/design_system/styles/achievement_hall_palette.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_decoration.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_packs.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance.dart';
import 'package:starbridge_flutter/features/points_shop/points_scope.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';

import '../friends/social_layout_test.dart' show app;
import 'profile_wallpaper_packs_test.dart' show FakeWallpaperPacks;

class _Balance implements PointsBalanceSource {
  @override
  final ValueNotifier<PointsBalanceState> state = ValueNotifier(
    const PointsBalanceKnown(100),
  );
}

const _catalog = PointsCatalog(
  quality: {},
  milestones: {},
  items: [
    PointsCatalogItem(
      id: 'wallpapers.stanton',
      kind: PointsItemKind.background,
      price: 200,
      wallpapers: ['w50', 'w51', 'w52'],
    ),
    PointsCatalogItem(
      id: 'wallpapers.orison',
      kind: PointsItemKind.background,
      price: 80,
      regularPrice: 250,
      wallpapers: ['w50', 'w51'],
      owned: true,
    ),
  ],
);

void main() {
  for (final (locale, background, orison, free, other, owned, all) in [
    (const Locale('zh', 'CN'), '默认背景', '奥里森', '免费背景', '其他', '已拥有', '全部'),
    (const Locale('zh', 'TW'), '預設背景', '奧里森', '免費背景', '其他', '已擁有', '全部'),
    (
      const Locale('en'),
      'Default background',
      'Orison',
      'Free wallpapers',
      'Other',
      'Owned',
      'All',
    ),
  ]) {
    testWidgets('owned groups and partial redemption in $locale', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1280, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final port = FakeWallpaperPacks()
        ..statuses['w49'] = const WallpaperImageStatus(
          'local',
          readyForUse: true,
        )
        ..owned = const ProfileWallpaperUnlocks({'w53', 'w52', 'w50', 'w49'})
        ..catalog = const [
          ProfileWallpaperPack('a', 'a', [
            'w53',
            'w54',
            'w52',
            'w49',
            'w50',
            'w51',
            'w55',
          ]),
        ];
      final balance = _Balance();
      final focus = PointsShopFocus();
      addTearDown(balance.state.dispose);
      addTearDown(focus.dispose);
      addTearDown(port.events.close);
      final catalog = PointsCatalog(
        quality: {},
        milestones: {},
        items: [
          _catalog.items.first,
          const PointsCatalogItem(
            id: 'wallpapers.orison',
            kind: PointsItemKind.background,
            price: 80,
            wallpapers: ['w49', 'w50', 'w51'],
          ),
        ],
      );
      await tester.pumpWidget(
        app(
          Builder(
            builder: (context) => Localizations.override(
              context: context,
              locale: locale,
              child: PointsScope(
                balance: balance,
                focus: focus,
                readCatalog: () async => catalog,
                child: ProfileWallpaperDecoration(
                  port: port,
                  onUse: (_) {},
                  currentId: 'w50',
                  selectedId: 'w52',
                  defaultChoice: const SizedBox.expand(),
                  legacy: const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Finder group(String key) => find.byKey(ValueKey(key));
      Finder tile(String id) => find.byKey(Key('profile-wallpaper-choice-$id'));
      void checkOwned({bool show = false}) {
        expect(
          find.descendant(
            of: group('profile.background.none-true'),
            matching: find.text(owned),
          ),
          findsNothing,
        );
        final headers = [
          find
              .descendant(
                of: group('profile.background.none-true'),
                matching: find.text(background),
              )
              .first,
          find.text(orison).first,
          group('wallpapers.stanton-true'),
          find.text(free),
          find.text(other),
        ];
        for (var i = 1; i < headers.length; i++) {
          expect(
            tester.getTopLeft(headers[i]).dy,
            greaterThan(tester.getTopLeft(headers[i - 1]).dy),
          );
        }
        expect(
          tester.getTopLeft(tile('w49')).dx,
          lessThan(tester.getTopLeft(tile('w50')).dx),
        );
        expect(
          find.descendant(
            of: group('wallpapers.orison-true'),
            matching: find.text(owned),
          ),
          show ? findsOneWidget : findsNothing,
        );
        expect(
          find.descendant(
            of: group('profile.wallpaper.other-true'),
            matching: tile('w53'),
          ),
          findsOneWidget,
        );
      }

      checkOwned();
      expect(
        find.bySemanticsLabel(
          locale.languageCode == 'en' ? 'Use w49' : '使用 w49',
        ),
        findsOneWidget,
      );
      expect(find.text(orison), findsOneWidget);
      expect(find.textContaining('80'), findsNothing);
      expect(tile('w51'), findsNothing);
      expect(tile('w55'), findsNothing);
      await tester.tap(find.text(all));
      await tester.pumpAndSettle();
      checkOwned(show: true);
      final unavailable = locale.languageCode == 'en'
          ? 'Currently unavailable'
          : locale.countryCode == 'TW'
          ? '暫不提供'
          : '暂不提供';
      expect(find.bySemanticsLabel('$unavailable w55'), findsOneWidget);
      expect(find.text(orison), findsNWidgets(2));
      expect(
        find.descendant(
          of: group('wallpapers.orison-false'),
          matching: tile('w51'),
        ),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(tile('w51')).dy,
        greaterThan(tester.getTopLeft(tile('w53')).dy),
      );
      expect(
        tester.getTopLeft(tile('w55')).dy,
        greaterThan(tester.getTopLeft(tile('w51')).dy),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets(
    'one shop set spans downloads and repeated image IDs are unique',
    (tester) async {
      final port = FakeWallpaperPacks()
        ..catalog = const [
          ProfileWallpaperPack('first', 'first', ['w50']),
          ProfileWallpaperPack('second', 'second', ['w50', 'w51', 'w52']),
        ];
      final balance = _Balance();
      final focus = PointsShopFocus();
      addTearDown(balance.state.dispose);
      addTearDown(focus.dispose);
      addTearDown(port.events.close);
      await tester.pumpWidget(
        app(
          PointsScope(
            balance: balance,
            focus: focus,
            readCatalog: () async => _catalog,
            child: ProfileWallpaperDecoration(
              port: port,
              currentId: 'none',
              selectedId: 'none',
              legacy: const SizedBox.shrink(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('全部'));
      await tester.pumpAndSettle();
      expect(find.text('奥里森'), findsOneWidget);
      expect(find.text('斯坦顿星球与轨道'), findsOneWidget);
      for (final id in ['w50', 'w51']) {
        expect(find.byKey(Key('profile-wallpaper-choice-$id')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('wallpapers.orison-false')),
            matching: find.text(id),
          ),
          findsOneWidget,
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('only locked wallpaper thumbnails use the locked art filter', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final packs = FakeWallpaperPacks()
      ..owned = const ProfileWallpaperUnlocks({'w53'})
      ..catalog = const [
        ProfileWallpaperPack('p04', 'Orison', ['w50', 'w55', 'w53', 'w54']),
      ];
    final balance = _Balance();
    final focus = PointsShopFocus();
    addTearDown(balance.state.dispose);
    addTearDown(focus.dispose);
    addTearDown(packs.events.close);
    await tester.pumpWidget(
      app(
        PointsScope(
          balance: balance,
          focus: focus,
          readCatalog: () async => _catalog,
          child: ProfileWallpaperDecoration(
            port: packs,
            currentId: 'none',
            selectedId: 'none',
            legacy: const SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();
    for (final id in ['w50', 'w55', 'w53', 'w54']) {
      final choice = find.byKey(Key('profile-wallpaper-choice-$id'));
      final thumbnail = find.descendant(
        of: choice,
        matching: find.byType(WallpaperPickerThumbnail),
      );
      expect(thumbnail, findsOneWidget);
      final filter = find.descendant(
        of: choice,
        matching: find.byType(ColorFiltered),
      );
      if (id == 'w50' || id == 'w55') {
        final widget = tester.widget<ColorFiltered>(filter);
        expect(widget.colorFilter, AchievementHallPalette.lockedArt);
        expect(widget.child, same(tester.widget(thumbnail)));
      } else {
        expect(filter, findsNothing);
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('management dialog keeps shell navigation below navigator', (
    tester,
  ) async {
    final port = FakeWallpaperPacks()
      ..catalog = const [
        ProfileWallpaperPack('p04', 'Orison', ['w50']),
      ];
    final balance = _Balance();
    final focus = PointsShopFocus();
    addTearDown(balance.state.dispose);
    addTearDown(focus.dispose);
    addTearDown(port.events.close);
    final routes = <String>[];
    await tester.pumpWidget(
      PointsScope(
        balance: balance,
        focus: focus,
        readCatalog: () async => _catalog,
        child: app(
          Actions(
            actions: {
              OpenDestinationIntent: CallbackAction<OpenDestinationIntent>(
                onInvoke: (intent) {
                  routes.add(intent.route);
                  return null;
                },
              ),
            },
            child: Builder(
              builder: (context) => TextButton(
                key: const Key('open-wallpaper-management'),
                onPressed: () => openProfileWallpaperManagement(
                  context,
                  port,
                  currentId: 'none',
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('open-wallpaper-management')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('profile-wallpaper-shop-wallpapers.orison')),
    );
    await tester.pumpAndSettle();
    expect(routes, [pointsShopRoute]);
    expect(focus.take(), 'wallpapers.orison');
    expect(find.byType(ProfileWallpaperDecoration), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final available in [true, false]) {
    testWidgets('one reason per offer, catalog readable: $available', (
      tester,
    ) async {
      final packs = FakeWallpaperPacks()
        ..statuses['w53'] = const WallpaperImageStatus(
          'local',
          readyForUse: true,
        )
        ..owned = const ProfileWallpaperUnlocks({'w53'})
        ..catalog = const [
          ProfileWallpaperPack('p04', 'Orison', [
            'w50',
            'w51',
            'w52',
            'w53',
            'w55',
            'w54',
          ]),
        ];
      final balance = _Balance();
      await tester.binding.setSurfaceSize(const Size(1280, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final focus = PointsShopFocus()..value = 'wallpapers.new-babbage';
      addTearDown(balance.state.dispose);
      addTearDown(focus.dispose);
      addTearDown(packs.events.close);
      final routes = <String>[];
      final selected = <String>[];
      var reads = 0;
      await tester.pumpWidget(
        app(
          PointsScope(
            balance: balance,
            focus: focus,
            readCatalog: () async {
              reads++;
              if (!available) throw StateError('offline');
              return _catalog;
            },
            child: Actions(
              actions: {
                OpenDestinationIntent: CallbackAction<OpenDestinationIntent>(
                  onInvoke: (intent) {
                    routes.add(intent.route);
                    return null;
                  },
                ),
              },
              child: ProfileWallpaperDecoration(
                port: packs,
                currentId: 'none',
                selectedId: 'none',
                onUse: selected.add,
                legacy: const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('全部'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(reads, 1);
      expect(find.byIcon(Icons.lock_outline), findsNWidgets(4));
      expect(find.text('使用'), findsNothing);
      await tester.tap(find.byKey(const Key('profile-wallpaper-target-w53')));
      expect(selected, ['w53']);
      expect(find.text('暂不提供'), available ? findsOneWidget : findsNothing);
      expect(
        find.text('在兑换商店兑换后可用'),
        available ? findsNothing : findsOneWidget,
      );
      if (available) {
        expect(find.text('奥里森'), findsOneWidget);
        expect(find.text('80'), findsOneWidget);
        expect(find.byType(PointsCoinMark), findsNWidgets(2));
        await tester.tapAt(
          tester.getCenter(
            find.byKey(const Key('profile-wallpaper-choice-w55')),
          ),
        );
        expect(routes, isEmpty);
        expect(selected, ['w53']);
      }
      final shop = find.widgetWithText(OutlinedButton, '去兑换商店');
      expect(shop, findsNWidgets(available ? 2 : 1));
      await tester.tap(find.byKey(const Key('profile-wallpaper-redeem-w50')));
      expect(packs.commands, isEmpty);
      expect(routes, [pointsShopRoute]);
      expect(focus.take(), available ? 'wallpapers.orison' : null);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
