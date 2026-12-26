import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/icons/starbridge_icon.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/features/points_shop/points_redeem_success_art.dart';
import 'package:starbridge_flutter/features/points_shop/points_redeem_success_card.dart';
import 'package:starbridge_flutter/features/points_shop/points_redeem_success_effect.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_wire.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance.dart';
import 'package:starbridge_flutter/features/points_shop/points_scope.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_art.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_controller.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_page.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_presentation.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_rail.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../_support/restricted_files.dart';
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;

import 'package:starbridge_flutter/features/points_shop/points_background_art.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_packs.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_decoration.dart';

import 'points_private_media_bundle.dart';
import 'points_shop_fake_port.dart';

final class _Balance implements PointsBalanceSource {
  @override
  final ValueNotifier<PointsBalanceState> state = ValueNotifier(
    const PointsBalanceKnown(8450),
  );
}

const _visor = Key('points-card-visor.verdict-v2');
const _showcaseCard = Key('points-card-slot.favorite-showcase');
const _highlight = Key('points-highlight-slot.favorite-showcase');

Future<PointsShopFocus> _mount(
  WidgetTester tester,
  Size window,
  FakePointsShopPort port, {
  bool still = false,
  InteractionSuite suite = InteractionSuite.standard,
  DateTime Function()? now,
  PointsShopController? shopController,
  PointsItemAction? onWearNow,
  PointsItemAction? onUse,
  void Function(PointsShopController)? onController,
  AssetBundle? mediaBundle,
}) async {
  size(tester, window);
  final controller = shopController ?? PointsShopController(port);
  onController?.call(controller);
  final focus = PointsShopFocus();
  final balance = _Balance();
  addTearDown(() {
    focus.dispose();
    controller.dispose();
    balance.state.dispose();
  });
  await tester.pumpWidget(
    DefaultAssetBundle(
      bundle: mediaBundle ?? PrivateMediaBundle(present: false),
      child: scopedApp(
        Scaffold(
          body: MediaQuery(
            data: MediaQueryData(size: window, disableAnimations: still),
            child: PointsScope(
              balance: balance,
              focus: focus,
              child: PointsShopPage(
                controller: controller,
                onUse: onUse ?? (_, _, _) {},
                onWearNow: onWearNow,
                now: now ?? DateTime.now,
              ),
            ),
          ),
        ),
        suite,
        reduce: still,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return focus;
}

final _success = find.byKey(const Key('points-redeem-success'));
final _successUse = find.byKey(const Key('points-success-use'));

PointsRedeemSuccessPainter _successFrame(WidgetTester tester) =>
    tester
            .widget<CustomPaint>(
              find.descendant(
                of: _success,
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is CustomPaint &&
                      widget.painter is PointsRedeemSuccessPainter,
                ),
              ),
            )
            .painter!
        as PointsRedeemSuccessPainter;

Future<void> _confirmRedeem(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('points-redeem-confirm-action')));
  await tester.pump();
  await tester.pump();
}

Future<void> _redeemItem(WidgetTester tester, PointsCatalogItem item) async {
  final redeem = find.byKey(Key('points-card-${item.id}'));
  await tester.ensureVisible(redeem);
  await tester.tap(redeem);
  await tester.pumpAndSettle();
  await _confirmRedeem(tester);
}

class _RecordingController extends PointsShopController {
  _RecordingController(super.port);

  int calls = 0;

  @override
  Future<PointsRedeemOutcome> redeem(PointsCatalogItem item, int price) {
    calls++;
    return super.redeem(item, price);
  }
}

void main() {
  testWidgets('signed out shop gives the same reason as the profile', (
    tester,
  ) async {
    await _mount(
      tester,
      const Size(1280, 900),
      FakePointsShopPort()..summaryRead = const PointsSignedOut(),
      still: true,
    );
    final card = find.byKey(const Key('page-state-signedOut'));
    expect(card, findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.text('登录后可用')),
      findsWidgets,
    );
    expect(
      find.byKey(const Key('page-state-signedOut-action')),
      findsOneWidget,
    );
    expect(find.byType(PointsBackgroundArt), findsNothing);
  });
  testWidgets('legacy catalog omits the entire background shelf', (
    tester,
  ) async {
    await _mount(
      tester,
      const Size(1280, 900),
      FakePointsShopPort(),
      still: true,
    );
    expect(find.byKey(const Key('points-tab-background')), findsNothing);
    expect(find.byType(PointsBackgroundArt), findsNothing);
    expect(find.byKey(const Key('profile-wallpaper-disclaimer')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('D918 focuses a wallpaper set or falls back to backgrounds', (
    tester,
  ) async {
    final catalog = parsePointsCatalog({
      'items': [
        {
          'id': 'wallpapers.orison',
          'kind': 'wallpaper_set',
          'price': 1317,
          'wallpapers': ['w50'],
          'owned': false,
        },
      ],
    });
    final port = FakePointsShopPort()..catalogRead = PointsReadOk(catalog);
    late PointsShopController controller;
    final focus = await _mount(
      tester,
      const Size(1280, 900),
      port,
      still: true,
      onController: (value) => controller = value,
    );
    focus.value = 'wallpapers.unlisted';
    await tester.pumpAndSettle();
    expect(controller.lastTab, 'background');
    expect(find.text('舰船包'), findsOneWidget);
    focus.value = 'wallpapers.orison';
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('points-highlight-wallpapers.orison')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('points-shop-detail')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final hasThumbs in [true, false]) {
    testWidgets(
      hasThumbs
          ? 'wallpaper detail strip loads bundled thumbs for every frame'
          : 'missing detail strip thumb falls back to the same wallpaper',
      (tester) async {
        // The fourth frame is neither a card cover nor the initial large image.
        const ids = ['w50', 'w89', 'w108', 'w52'];
        final bundle = WallpaperCardBundle(hasThumbs: hasThumbs);
        final port = FakePointsShopPort()
          ..catalogRead = PointsReadOk(
            parsePointsCatalog({
              'items': [
                {
                  'id': 'wallpapers.orison',
                  'kind': 'wallpaper_set',
                  'price': 1317,
                  'wallpapers': ids,
                  'owned': false,
                },
              ],
            }),
          );
        await _mount(
          tester,
          const Size(1280, 1000),
          port,
          still: true,
          mediaBundle: bundle,
        );
        await tester.tap(find.byKey(const Key('points-tab-background')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('points-card-wallpapers.orison')));
        await tester.pumpAndSettle();

        for (final (i, id) in ids.indexed) {
          final frame = find.byKey(ValueKey('points-thumb-$i'));
          expect(frame, findsOneWidget);
          final path = 'assets/profile-wallpapers/thumbs/$id.jpg';
          expect(bundle.requestedThumbs, contains(path));
          final picker = find.descendant(
            of: frame,
            matching: find.byType(WallpaperPickerThumbnail),
          );
          if (!hasThumbs) {
            expect(tester.widget<WallpaperPickerThumbnail>(picker).id, id);
            continue;
          }
          expect(picker, findsNothing);
          final image = tester.widget<Image>(
            find.descendant(of: frame, matching: find.byType(Image)),
          );
          expect(image.fit, BoxFit.cover);
          final resized = image.image as ResizeImage;
          expect(resized.width, 640);
          expect((resized.imageProvider as AssetImage).assetName, path);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('missing card thumb falls back to the same wallpaper', (
    tester,
  ) async {
    final bundle = WallpaperCardBundle(hasThumbs: false);
    final catalog = parsePointsCatalog({
      'items': [
        {
          'id': 'wallpapers.orison',
          'kind': 'wallpaper_set',
          'price': 1317,
          'wallpapers': ['w50'],
          'owned': false,
        },
      ],
    });
    await tester.pumpWidget(
      DefaultAssetBundle(
        bundle: bundle,
        child: scopedApp(
          PointsBackgroundArt(item: catalog.items.single),
          InteractionSuite.standard,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      bundle.requestedThumbs,
      contains('assets/profile-wallpapers/thumbs/w50.jpg'),
    );
    final fallback = tester.widget<WallpaperPickerThumbnail>(
      find.byType(WallpaperPickerThumbnail),
    );
    expect(fallback.id, 'w50');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'wallpaper catalog pricing, ownership, thumbnails and redemption',
    (tester) async {
      final catalog = parsePointsCatalog({
        'items': [
          {
            'id': 'wallpapers.orison',
            'kind': 'wallpaper_set',
            'price': 1317,
            'regularPrice': 2200,
            'wallpapers': ['w50', 'w89', 'w108'],
            'owned': false,
            'discountCondition': {
              'kind': 'achievement',
              'ids': ['journey-orison'],
              'rate': 70,
              'met': true,
            },
          },
          {
            'id': 'wallpapers.lorville',
            'kind': 'wallpaper_set',
            'price': 2210,
            'wallpapers': ['w52'],
            'owned': false,
            'discountCondition': {
              'kind': 'achievement',
              'ids': ['journey-lorville', 'journey-grimhex'],
              'rate': 60,
              'met': false,
            },
          },
          {
            'id': 'wallpapers.ship.p09',
            'kind': 'wallpaper_set',
            'price': 2300,
            'wallpapers': ['w55'],
            'owned': true,
          },
          {
            'id': 'wallpapers.ship.p10',
            'kind': 'wallpaper_set',
            'price': 800,
            'wallpapers': ['w56'],
            'owned': false,
            'discountCondition': {
              'kind': 'ship',
              'ids': ['synthetic'],
              'rate': 50,
              'met': false,
            },
          },
        ],
      });
      final port = FakePointsShopPort()
        ..catalogRead = PointsReadOk(catalog)
        ..redeemAnswers.add(const PointsRedeemed(price: 1317, balance: 7133));
      await _mount(
        tester,
        const Size(1280, 1000),
        port,
        still: true,
        mediaBundle: WallpaperCardBundle(hasThumbs: true),
      );
      await tester.tap(find.byKey(const Key('points-tab-background')));
      await tester.pumpAndSettle();
      expect(find.text('地点套'), findsOneWidget);
      expect(find.text('舰船包'), findsOneWidget);
      expect(find.text('1,317'), findsOneWidget);
      expect(find.text('2,200'), findsOneWidget);
      expect(find.byKey(const ValueKey('points-offer-strike')), findsOneWidget);
      final covers = find.descendant(
        of: find.byType(PointsBackgroundArt),
        matching: find.byType(Image),
      );
      expect(covers, findsNWidgets(6));
      expect(
        tester.widgetList<Image>(covers).map((image) {
          expect(image.fit, BoxFit.cover);
          final resized = image.image as ResizeImage;
          expect(resized.width, 640);
          return (resized.imageProvider as AssetImage).assetName;
        }),
        unorderedEquals([
          for (final id in ['w50', 'w89', 'w108', 'w52', 'w55', 'w56'])
            'assets/profile-wallpapers/thumbs/$id.jpg',
        ]),
      );
      expect(find.byType(WallpaperPickerThumbnail), findsNothing);
      expect(
        find.byKey(const Key('profile-wallpaper-disclaimer')),
        findsOneWidget,
      );
      expect(freeProfileWallpapers, hasLength(10));
      for (final (id, hint) in [
        ('lorville', '到过罗威尔或六角湾享 6 折'),
        ('ship.p10', '机库拥有对应舰船享 5 折'),
      ]) {
        final card = find.byKey(Key('points-card-wallpapers.$id'));
        await tester.ensureVisible(card);
        await tester.tap(card);
        await tester.pumpAndSettle();
        expect(find.textContaining(hint), findsOneWidget);
        await tester.tap(find.byKey(const Key('points-redeem-cancel')));
        await tester.pumpAndSettle();
      }
      expect(
        find.descendant(
          of: find.byKey(const Key('points-card-wallpapers.ship.p09')),
          matching: find.text('已拥有'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await _redeemItem(tester, catalog.items.first);
      await tester.pumpAndSettle();
      expect(port.redeemCalls.single.$3, 1317);
      expect(_success, findsOneWidget);
    },
  );
  testWithShowcaseArt(
    'journey milestone labels the earn table and ledger entry',
    (tester) async {
      final base = exampleCatalog();
      final port = FakePointsShopPort()
        ..catalogRead = PointsReadOk(
          PointsCatalog(
            quality: base.quality,
            milestones: {...base.milestones, 'journey': 1725},
            items: base.items,
          ),
        );
      await _mount(tester, const Size(1440, 1000), port, still: true);
      final table = find.byType(PointsEarnTable);
      await tester.tap(find.byKey(const Key('points-earn')));
      await tester.pumpAndSettle();
      final strings = AppStrings.of(tester.element(table));
      final journey = strings.text('points.shop.journeyMilestone');
      final holiday = strings.text('points.shop.milestone');
      expect(
        find.descendant(of: table, matching: find.text(journey)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: table, matching: find.text('1,725')),
        findsOneWidget,
      );
      PointsEntry entry(String key) => PointsEntry(
        entryId: 1,
        kind: 'milestone',
        sourceKey: key,
        delta: 1725,
        balanceAfter: 1725,
        createdAt: DateTime.utc(2026, 11, 29),
      );
      expect(pointsEntryLabel(entry('milestone:journey'), strings), journey);
      expect(
        pointsEntryLabel(entry('milestone:scm-holiday'), strings),
        holiday,
      );
    },
  );

  test('controller refuses a direct redeem call without capability', () async {
    final port = FakePointsShopPort()..canRedeem = false;
    final controller = PointsShopController(port);
    addTearDown(controller.dispose);
    await controller.refresh();

    expect(
      await controller.redeem(verdict, 7000),
      isA<PointsRedeemUnreachable>().having(
        (result) => result.retryable,
        'retryable',
        isFalse,
      ),
    );
    expect(port.redeemCalls, isEmpty);
  });

  testWithShowcaseArt(
    'wide layout shows the visor card and opens records as a dialog',
    (tester) async {
      await _mount(tester, const Size(1600, 1000), FakePointsShopPort());
      expect(find.byKey(_visor), findsOneWidget);
      expect(find.byKey(const Key('points-shop-balance')), findsOneWidget);
      await tester.tap(find.byKey(const Key('points-all-records')));
      await tester.pumpAndSettle();
      final dialog = find.byKey(const Key('points-records-dialog'));
      expect(dialog, findsOneWidget);
      expect(
        find.descendant(of: dialog, matching: find.text('今日签')),
        findsWidgets,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final (window, button) in [
    (const Size(1600, 1000), 'points-all-records'),
    (const Size(700, 720), 'points-strip-records'),
  ]) {
    testWithShowcaseArt(
      'records keep the balance column clear of the scrollbar (${window.width})',
      (tester) async {
        await _mount(tester, window, FakePointsShopPort());
        await tester.tap(find.byKey(Key(button)));
        await tester.pumpAndSettle();
        final list = tester.getRect(find.byKey(const Key('points-records')));
        expect(list.left, greaterThanOrEqualTo(0));
        expect(list.right, lessThanOrEqualTo(window.width));
        final balances = find.descendant(
          of: find.byKey(const Key('points-records')),
          matching: find.textContaining('余额'),
        );
        expect(balances, findsWidgets);
        for (final element in balances.evaluate()) {
          final right = tester.getRect(find.byWidget(element.widget)).right;
          // Theme scrollbar is space.xs thick at the list's right edge.
          expect(right, lessThanOrEqualTo(list.right - 12));
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWithShowcaseArt(
    'narrow layout shows the summary strip above the shelves',
    (tester) async {
      final port = FakePointsShopPort()
        ..summaryRead = const PointsReadOk(
          PointsSummary(
            balance: 5200,
            earnedTotal: 5800,
            spentTotal: 600,
            scmBackfillPending: true,
          ),
        );
      await _mount(tester, const Size(700, 720), port);
      expect(find.byKey(const Key('points-shop-strip')), findsOneWidget);
      expect(find.byKey(const Key('points-shop-balance')), findsOneWidget);
      await tester.tap(find.byKey(_visor));
      await tester.pumpAndSettle();
      expect(find.text('还差 1,800 点'), findsNWidgets(2));
      expect(find.text('兑换后余额'), findsNothing);
      expect(
        tester
            .widget<StarBridgeActionButton>(
              find.byWidgetPredicate(
                (w) =>
                    w is StarBridgeActionButton &&
                    w.controlKey == const Key('points-redeem-confirm-action'),
              ),
            )
            .onActivate,
        isNull,
      );
      expect(port.redeemCalls, isEmpty);
      expect(find.text('老成就的点数正在补发'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final still in [false, true]) {
    testWithShowcaseArt(
      'focus reveals the filtered card and expires (still=$still)',
      (tester) async {
        final focus = await _mount(
          tester,
          const Size(800, 520),
          FakePointsShopPort(),
          still: still,
        );
        await tester.tap(find.byKey(const Key('points-tab-visor')));
        await tester.pumpAndSettle();
        expect(find.byKey(_showcaseCard), findsNothing);
        focus.value = showcase.id;
        await tester.pump(); // Consume the focus request after the frame.
        await tester.pump(); // Mount the slot and start its highlight timer.
        expect(find.byKey(_highlight), findsOneWidget);
        final lifetime = Duration(milliseconds: still ? 2000 : 1200);
        final expires = tester.binding.clock.fromNowBy(lifetime);
        await tester.pumpAndSettle(const Duration(milliseconds: 16));
        expect(focus.value, isNull);
        expect(find.byKey(_highlight), findsOneWidget);
        final viewport = tester.getRect(
          find.byKey(const Key('points-shop-shelves')),
        );
        expect(
          viewport.contains(tester.getCenter(find.byKey(_showcaseCard))),
          isTrue,
        );
        expect(find.byKey(const Key('points-shop-detail')), findsNothing);
        // Settling the scroll and other animations already advanced the clock.
        final remaining = expires.difference(tester.binding.clock.now());
        const tick = Duration(milliseconds: 1);
        await tester.pump(remaining - tick);
        expect(find.byKey(_highlight), findsOneWidget);
        await tester.pump(tick);
        expect(find.byKey(_highlight), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
  for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
    testWithShowcaseArt('Tab reaches the whole card and $key opens details', (
      tester,
    ) async {
      await _mount(tester, const Size(1600, 1000), FakePointsShopPort());
      final card = find.byKey(_visor);
      for (var i = 0; i < 24 && !Focus.of(tester.element(card)).hasFocus; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(Focus.of(tester.element(card)).hasFocus, isTrue);
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('points-shop-detail')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWithShowcaseArt(
    'page skips the controller when redeem capability retires in details',
    (tester) async {
      final port = FakePointsShopPort();
      final controller = _RecordingController(port);
      await _mount(
        tester,
        const Size(1600, 1000),
        port,
        shopController: controller,
      );

      await tester.tap(find.byKey(const Key('points-card-visor.verdict-v2')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('points-shop-detail')), findsOneWidget);
      port.canRedeem = false;
      await tester.tap(find.byKey(const Key('points-redeem-confirm-action')));
      await tester.pumpAndSettle();
      expect(controller.calls, 0);
      expect(port.redeemCalls, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Verdict details and success stay in dialogs', (
    tester,
  ) async {
    final port = FakePointsShopPort()
      ..redeemAnswers.add(const PointsRedeemed(price: 7000, balance: 1450));
    String? equipped;
    await _mount(
      tester,
      const Size(1600, 1000),
      port,
      mediaBundle: PrivateMediaBundle(present: true),
      onWearNow: (_, item, _) => equipped = item.id,
    );
    final context = tester.element(find.byType(PointsShopPage));
    await tester.runAsync(
      () => precacheImage(
        PointsShopArt.resolve('visor.verdict-v2.hero')!,
        context,
      ),
    );
    await tester.tap(find.byKey(const Key('points-card-visor.verdict-v2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('points-shop-detail')), findsOneWidget);
    expect(find.text('兑换后余额'), findsOneWidget);
    expect(port.redeemCalls, isEmpty);
    await _confirmRedeem(tester);
    expect(_success, findsOneWidget);
    expect(_successFrame(tester).frame, PointsRedeemSuccessFrame.verdict);
    expect(_successFrame(tester).progress, lessThan(1));
    final disabled = tester.widget<StarBridgeActionButton>(
      find.ancestor(
        of: _successUse,
        matching: find.byType(StarBridgeActionButton),
      ),
    );
    expect(disabled.onActivate, isNull);
    // Holding the skip press must not also close the card.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_success, findsOneWidget);
    expect(equipped, isNull);
    expect(_successFrame(tester).progress, 1);
    expect(find.byKey(const Key('redeem-success-promo')), findsOneWidget);
    expect(find.text('立即装备'), findsOneWidget);
    expect(port.redeemCalls.single.$3, 7000);
    await tester.tap(_successUse);
    await tester.pumpAndSettle();
    expect(equipped, verdict.id);
    expect(_success, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final still in [false, true]) {
    testWidgets('Nightshade success equips with reduced motion=$still', (
      tester,
    ) async {
      final port = FakePointsShopPort()
        ..catalogRead = const PointsReadOk(
          PointsCatalog(quality: {}, milestones: {}, items: [nightshade]),
        )
        ..redeemAnswers.add(const PointsRedeemed(price: 0, balance: 8450));
      String? equipped;
      await _mount(
        tester,
        const Size(1600, 1000),
        port,
        still: still,
        onWearNow: (_, item, _) => equipped = item.id,
      );
      await _redeemItem(tester, nightshade);
      expect(_success, findsOneWidget);
      final initial = _successFrame(tester);
      expect(initial.frame, PointsRedeemSuccessFrame.nightshade);
      if (still) {
        expect(initial.progress, 1);
      } else {
        expect(initial.progress, lessThan(1));
        await tester.pump(PointsRedeemSuccessCard.effectDuration);
      }
      expect(_successFrame(tester).progress, 1);
      expect(find.byKey(const Key('redeem-success-promo')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.tap(_successUse);
      await tester.pumpAndSettle();
      expect(equipped, nightshade.id);
      expect(_success, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('Nightfall Signal success plays its own frame and equips', (
    tester,
  ) async {
    const nightfall = PointsCatalogItem(
      id: 'visor.nightfall-signal',
      kind: PointsItemKind.visor,
      price: 0,
    );
    final port = FakePointsShopPort()
      ..catalogRead = const PointsReadOk(
        PointsCatalog(quality: {}, milestones: {}, items: [nightfall]),
      )
      ..redeemAnswers.add(const PointsRedeemed(price: 0, balance: 8450));
    String? equipped;
    await _mount(
      tester,
      const Size(1600, 1000),
      port,
      onWearNow: (_, item, _) => equipped = item.id,
    );
    await _redeemItem(tester, nightfall);
    expect(_success, findsOneWidget);
    expect(_successFrame(tester).frame, PointsRedeemSuccessFrame.nightfall);
    expect(_successFrame(tester).progress, lessThan(1));
    await tester.pump(PointsRedeemSuccessCard.effectDuration);
    expect(_successFrame(tester).progress, 1);
    expect(tester.takeException(), isNull);
    await tester.tap(_successUse);
    await tester.pumpAndSettle();
    expect(equipped, nightfall.id);
    expect(_success, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final item in [
    showcase,
    const PointsCatalogItem(
      id: 'bubble.nightfall-signal',
      kind: PointsItemKind.chatBubble,
      price: 3500,
    ),
  ]) {
    final register = item == showcase ? testWithShowcaseArt : testWidgets;
    register('standard success for ${item.id} has no artwork or icons', (
      tester,
    ) async {
      final port = FakePointsShopPort()
        ..catalogRead = PointsReadOk(
          PointsCatalog(quality: const {}, milestones: const {}, items: [item]),
        )
        ..redeemAnswers.add(const PointsRedeemed(price: 1000, balance: 7450));
      String? used;
      await _mount(
        tester,
        const Size(1600, 1000),
        port,
        onUse: (_, selected, _) => used = selected.id,
      );
      await _redeemItem(tester, item);
      expect(_success, findsOneWidget);
      expect(_successFrame(tester).frame, PointsRedeemSuccessFrame.standard);
      expect(_successFrame(tester).progress, 1);
      for (final type in [StarBridgeIcon, Icon, PointsRedeemSuccessArt]) {
        expect(
          find.descendant(of: _success, matching: find.byType(type)),
          findsNothing,
        );
      }
      if (item.kind == PointsItemKind.chatBubble) {
        expect(_successUse, findsNothing);
        expect(find.text('立即装备'), findsNothing);
        await tester.tap(find.byKey(const Key('points-success-close')));
      } else {
        await tester.tap(_successUse);
      }
      await tester.pumpAndSettle();
      expect(_success, findsNothing);
      expect(used, item.kind == PointsItemKind.slot ? item.id : null);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWithShowcaseArt('Escape closes a settled success card without using it', (
    tester,
  ) async {
    const item = showcase;
    final port = FakePointsShopPort()
      ..catalogRead = PointsReadOk(
        PointsCatalog(quality: const {}, milestones: const {}, items: [item]),
      )
      ..redeemAnswers.add(const PointsRedeemed(price: 1000, balance: 7450));
    String? used;
    await _mount(
      tester,
      const Size(1600, 1000),
      port,
      onUse: (_, selected, _) => used = selected.id,
    );
    await _redeemItem(tester, item);
    expect(_success, findsOneWidget);
    expect(_successFrame(tester).progress, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_success, findsNothing);
    expect(used, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Nightshade still opens details at 0 points', (tester) async {
    final base = exampleCatalog();
    final port = FakePointsShopPort()
      ..catalogRead = PointsReadOk(
        PointsCatalog(
          quality: base.quality,
          milestones: base.milestones,
          items: [nightshade],
        ),
      );
    await _mount(tester, const Size(1280, 850), port);
    expect(find.text('限时免费'), findsOneWidget);
    expect(find.text('7,000'), findsOneWidget);
    await tester.tap(find.byKey(const Key('points-card-visor.nightshade-v2')));
    await tester.pumpAndSettle();
    expect(find.text('限时免费，兑换后永久保留'), findsOneWidget);
    expect(port.redeemCalls, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final (price, regularPrice) in [(-1, 7000), (4900, -1)]) {
    testWidgets(
      'invalid prices hide offers and disable redemption ($price, $regularPrice)',
      (tester) async {
        final port = FakePointsShopPort()
          ..catalogRead = PointsReadOk(
            parsePointsCatalog({
              'items': [
                {
                  'id': verdict.id,
                  'kind': 'visor_appearance',
                  'price': price,
                  'regularPrice': regularPrice,
                  'pricePeriod': 'limited',
                },
              ],
            }),
          );
        await _mount(tester, const Size(1600, 1000), port);
        final redeem = find.byKey(Key('points-card-${verdict.id}'));
        expect(redeem, findsOneWidget);
        expect(find.text('-1'), findsNothing);
        expect(find.text('4,900'), findsNothing);
        expect(find.text('7,000'), findsNothing);
        expect(find.byKey(const Key('points-offer-strike')), findsNothing);
        expect(find.byKey(const Key('points-tab-discount')), findsNothing);
        await tester.tap(redeem, warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<StarBridgeActionButton>(
                find.byWidgetPredicate(
                  (w) =>
                      w is StarBridgeActionButton &&
                      w.controlKey == const Key('points-redeem-confirm-action'),
                ),
              )
              .onActivate,
          isNull,
        );
        expect(port.redeemCalls, isEmpty);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWithShowcaseArt(
    'slot backfill retains the owned and maximum slot counts',
    (tester) async {
      final port = FakePointsShopPort()
        ..summaryRead = const PointsReadOk(
          PointsSummary(
            balance: 8450,
            earnedTotal: 9050,
            spentTotal: 600,
            backfillPending: true,
          ),
        )
        ..redeemAnswers.add(
          const PointsRedeemRejected(PointsRedeemCode.backfillPending),
        );
      await _mount(tester, const Size(1600, 1000), port);
      await tester.tap(find.byKey(Key('points-card-${showcase.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('points-redeem-confirm-action')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_showcaseCard));
      await tester.pumpAndSettle();
      expect(find.text('老玩家的格子还在补发，稍后再试'), findsWidgets);
      expect(find.textContaining('已有 1 / 最多 5'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'default items are owned but never listed or counted in the shop',
    (tester) async {
      final port = FakePointsShopPort()
        ..catalogRead = const PointsReadOk(
          PointsCatalog(quality: {}, milestones: {}, items: [verdict, g1]),
        );
      late PointsShopController controller;
      await _mount(
        tester,
        const Size(1600, 1000),
        port,
        onController: (value) => controller = value,
      );
      String tabText(String key) => tester
          .widgetList<Text>(
            find.descendant(
              of: find.byKey(ValueKey(key)),
              matching: find.byType(Text),
            ),
          )
          .last
          .data!;

      expect(find.byKey(Key('points-card-${g1.id}')), findsNothing);
      expect(controller.shelves[PointsItemKind.visor], [verdict]);
      expect(tabText('points-tab-all'), '1');
      // D1178: the free celebration never shows in the shop, not even as an
      // empty category.
      expect(
        find.byKey(const ValueKey('points-tab-celebration')),
        findsNothing,
      );
      expect(controller.shelves[PointsItemKind.celebration], isEmpty);
      expect(controller.owns(g1), isTrue);
      // Owning it (everyone does) breaks nothing: 我的 opens without it and
      // without errors.
      await tester.tap(find.byKey(const ValueKey('points-tab-mine')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('points-mine')), findsOneWidget);
      expect(find.byKey(ValueKey('points-mine-strip-${g1.id}')), findsNothing);
      expect(find.text('刻光玻璃'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  restrictedTestWidgets(
    'discount and bubble tabs switch, and returning offers keep All selected',
    (tester) async {
      final port = FakePointsShopPort()
        ..catalogRead = PointsReadOk(
          parsePointsCatalog({
            'bundleDiscount': 1000,
            'items': [
              {
                'id': verdict.id,
                'kind': 'visor_appearance',
                'price': 4000,
                'regularPrice': 5000,
                'pricePeriod': 'bundle',
              },
              {
                'id': nightshade.id,
                'kind': 'visor_appearance',
                'price': 2100,
                'regularPrice': 3000,
                'pricePeriod': 'limited',
              },
              // A paid, non-discounted item that must stay on "All".
              {
                'id': favoriteShowcaseSlotItemId,
                'kind': 'showcase_slot',
                'price': 1200,
                'max': 5,
              },
              {
                'id': 'bubble.nightfall-signal',
                'kind': 'chat_bubble',
                'price': 3500,
              },
            ],
          }),
        );
      late PointsShopController controller;
      await _mount(
        tester,
        const Size(1600, 1000),
        port,
        onController: (value) => controller = value,
      );
      final discountTab = find.byKey(const Key('points-tab-discount'));
      final allTab = find.byKey(const Key('points-tab-all'));
      final bubbleTab = find.byKey(const Key('points-tab-chatBubble'));
      final bubble = find.byKey(
        const Key('points-card-bubble.nightfall-signal'),
      );
      final paid = find.byKey(
        const Key('points-card-$favoriteShowcaseSlotItemId'),
      );
      final shelves = find
          .descendant(
            of: find.byKey(const Key('points-shop-shelves')),
            matching: find.byType(Scrollable),
          )
          .first;
      // All builds rows lazily, with bubbles before showcase slots.
      Future<void> reveal(Finder card) async {
        await tester.scrollUntilVisible(card, 300, scrollable: shelves);
        await tester.pumpAndSettle();
        expect(card.hitTestable(), findsOneWidget);
      }

      expect(discountTab, findsOneWidget);
      expect(find.text('−20%'), findsOneWidget);
      expect(find.text('−30%'), findsOneWidget);
      await reveal(paid);
      await tester.tap(discountTab);
      await tester.pumpAndSettle();
      expect(paid, findsNothing);

      final discountedCard = find.byKey(Key('points-card-${nightshade.id}'));
      expect(bubble, findsNothing);
      await tester.tap(bubbleTab);
      await tester.pumpAndSettle();
      expect(bubble, findsOneWidget);
      expect(discountedCard, findsNothing);
      expect(paid, findsNothing);
      await tester.tap(discountTab);
      await tester.pumpAndSettle();
      expect(bubble, findsNothing);
      expect(discountedCard, findsOneWidget);

      final oldPrice = find.descendant(
        of: discountedCard,
        matching: find.text('3,000'),
      );
      final price = find.descendant(
        of: discountedCard,
        matching: find.text('2,100'),
      );
      expect(
        tester.getCenter(price).dx,
        lessThan(tester.getCenter(oldPrice).dx),
      );
      expect(
        tester.widget<Text>(oldPrice).style!.decoration,
        TextDecoration.lineThrough,
      );
      await tester.tap(discountedCard);
      await tester.pumpAndSettle();
      expect(find.text('兑换 2,100 点'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      port.ownedRead = const PointsReadOk([
        PointsOwnedItem(itemId: 'visor.verdict-v2', source: 'redeem'),
        PointsOwnedItem(itemId: 'visor.nightshade-v2', source: 'redeem'),
      ]);
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(discountTab, findsNothing);
      expect(allTab, findsOneWidget);
      expect(find.text('−20%'), findsNothing);
      expect(find.text('−30%'), findsNothing);
      await reveal(bubble);
      await reveal(paid);

      port.catalogRead = const PointsReadOk(
        PointsCatalog(
          quality: {},
          milestones: {},
          items: [
            PointsCatalogItem(
              id: favoriteShowcaseSlotItemId,
              kind: PointsItemKind.slot,
              price: 1200,
              max: 5,
            ),
            PointsCatalogItem(
              id: 'bubble.nightfall-signal',
              kind: PointsItemKind.chatBubble,
              price: 3500,
              regularPrice: 5000,
              pricePeriod: 'limited',
            ),
          ],
        ),
      );
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(discountTab, findsOneWidget);
      await reveal(bubble);
      await reveal(paid);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    kind: 'media',
    path: 'assets/profile-wallpapers/sc-4k-exterior-3.jpg',
  );

  testWidgets('detail countdown expires while the discount stays visible', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 12, 1);
    final port = FakePointsShopPort()
      ..catalogRead = PointsReadOk(
        parsePointsCatalog({
          'items': [
            {
              'id': verdict.id,
              'kind': 'visor_appearance',
              'price': 4900,
              'regularPrice': 7000,
              'pricePeriod': 'testPeriod',
              'discountLabelKey': 'discount.limited',
              'discountEndsAt': '2026-12-01T08:02:00+08:00',
            },
          ],
        }),
      );
    await _mount(tester, const Size(1600, 1000), port, now: () => now);
    await tester.tap(find.byKey(_visor));
    await tester.pumpAndSettle();
    expect(find.text('限时折扣 · 还剩 2 分钟'), findsOneWidget);
    now = now.add(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    expect(find.text('限时折扣 · 还剩 1 分钟'), findsOneWidget);
    now = now.add(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    expect(find.textContaining('还剩'), findsNothing);
    expect(find.text('−30%'), findsNWidgets(2));
    expect(find.text('4,900'), findsNWidgets(2));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Nightshade card fall back without private media', (tester) async {
    final shown = await pumpNightshadeCard(
      tester,
      PrivateMediaBundle(present: false),
    );
    final hero = find.byKey(const Key('points-card-visor.nightshade-v2'));
    // Hero falls back to the card art, which falls back to Visor.png.
    expect(
      find.descendant(of: hero, matching: find.byType(PointsItemArt)),
      findsOneWidget,
    );
    expect(shown, contains('assets/overlay-appearances/Visor.png'));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

Future<Iterable<String>> pumpNightshadeCard(
  WidgetTester tester,
  AssetBundle bundle,
) async {
  final base = exampleCatalog();
  final port = FakePointsShopPort()
    ..catalogRead = PointsReadOk(
      PointsCatalog(
        quality: base.quality,
        milestones: base.milestones,
        items: [nightshade],
      ),
    );
  await _mount(
    tester,
    const Size(1600, 1000),
    port,
    mediaBundle: bundle,
  );
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 200)),
  );
  await tester.pumpAndSettle();
  final hero = find.byKey(const Key('points-card-visor.nightshade-v2'));
  expect(hero, findsOneWidget);
  return tester
      .widgetList<Image>(
        find.descendant(of: hero, matching: find.byType(Image)),
      )
      .map((image) => image.image)
      .whereType<AssetImage>()
      .map((image) => image.assetName);
}
