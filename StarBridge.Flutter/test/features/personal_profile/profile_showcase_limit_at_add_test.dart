import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_menu_anchor.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_editor.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_favorite_modules.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_layout.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_local_projection.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_module_grid.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance.dart';
import 'package:starbridge_flutter/features/points_shop/points_intro_store.dart';
import 'package:starbridge_flutter/features/points_shop/points_scope.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_controller.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_feature.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';

import '../friends/social_layout_test.dart' show loadFonts;
import '../points_shop/points_shop_fake_port.dart';

const _locale = Locale('zh', 'CN');
const _captureDir = String.fromEnvironment('PROFILE_LIMIT_CAPTURE_DIR');
const _boundaryKey = Key('profile-limit-capture');
const _addId = ProfileFavoriteModules.addAction;
const _limitId = ProfileFavoriteModules.limitNotice;
const _unlockId = ProfileFavoriteModules.unlockAction;
const _ship = 'test-ship';
final _anchor = find.byKey(const Key('profile-add-module-anchor'));
final _warning = find.byKey(const Key('profile-showcase-over-limit'));
final _cleanup = find.byKey(const Key('profile-showcase-remove-empty'));

class _Slots extends ValueNotifier<int?> implements PointsSlotTotals {
  _Slots(super.value);

  int refreshes = 0;

  @override
  Listenable get changes => this;

  @override
  int? totalOf(String itemId) {
    if (itemId == achievementShowcaseSlotItemId) return null;
    expect(itemId, favoriteShowcaseSlotItemId);
    return value;
  }

  @override
  void refresh() => refreshes++;
}

class _Balance extends ValueNotifier<PointsBalanceState>
    implements PointsBalanceSource {
  _Balance(super.value);

  @override
  ValueNotifier<PointsBalanceState> get state => this;
}

List<PersonalProfileModuleLayoutItem> _layout(
  int count, {
  bool withShip = false,
}) => PersonalProfileLayout.normalize([
  for (var i = 0; i < count; i++)
    PersonalProfileModuleLayoutItem(
      moduleId: i == 0
          ? PersonalProfileModuleIds.favoriteShips
          : 'favorite-ships-$i',
      size: PersonalProfileModuleSize.three,
      position: i * 3,
      isVisible: true,
      favoriteShipIds: withShip && i == count - 1 ? [_ship] : const [],
    ),
]);

class _Fixture {
  final focus = PointsShopFocus();
  final routes = <String>[];
  late List<PersonalProfileModuleLayoutItem> draft;
  PersonalProfileEdit? savedEdit;

  Future<void> mount(
    WidgetTester tester, {
    required int saved,
    List<PersonalProfileModuleLayoutItem>? initialDraft,
    _Slots? slots,
    PointsShopController? controller,
    bool shopAvailable = true,
    bool rejectSave = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 1400);
    addTearDown(tester.view.reset);
    addTearDown(focus.dispose);
    if (slots != null) addTearDown(slots.dispose);
    final balance = _Balance(
      shopAvailable
          ? const PointsBalanceKnown(800)
          : const PointsBalanceHidden(),
    );
    addTearDown(balance.dispose);
    final storedLayout = _layout(saved);
    final remote = PersonalProfileSnapshot.available(
      callSign: 'Pilot',
      gameHandle: 'Pilot',
      about: '',
      avatarStyle: 0,
      wallpaperId: 'none',
      visibility: PersonalProfileVisibility.onlyMe,
      presenceIntent: PersonalProfilePresenceIntent.none,
      affiliations: const [],
      availabilityWindows: const [],
      timeZoneLabel: '',
      gameplayMinutes: null,
      activityRhythm: PersonalProfileActivityRhythm.casual,
      roles: const [],
      participationInterests: const [],
      supportCapabilities: const [],
      shipWishlist: const [],
      favoriteShips: const [],
      hangarSummary: const PersonalProfileHangarSummary.empty(),
      moduleLayout: storedLayout,
    );
    var projection = PersonalProfileProjection.fromSnapshot(
      projectLocalProfile(remote, null, null, null),
    );
    draft = initialDraft ?? storedLayout;
    final editor = Scaffold(
      body: SingleChildScrollView(
        child: StatefulBuilder(
          builder: (context, setState) {
            void change(List<PersonalProfileModuleLayoutItem> layout) =>
                setState(() => draft = layout);
            return Column(
              children: [
                PersonalProfileModuleGrid(
                  projection: projection,
                  visitorView: false,
                  editing: true,
                  layout: draft,
                  onLayoutChanged: change,
                ),
                PersonalProfileEditorPanel(
                  projection: projection,
                  moduleLayout: draft,
                  onLayoutChanged: change,
                  onSave: (edit) async {
                    savedEdit = edit;
                    if (rejectSave) {
                      const key = 'profile.ships.showcaseFull';
                      setState(
                        () => projection = projection.copyWith(failureKey: key),
                      );
                      return const PersonalProfileActionResult(
                        PersonalProfileActionOutcome.rejected,
                        failureKey: key,
                      );
                    }
                    return const PersonalProfileActionResult(
                      PersonalProfileActionOutcome.completed,
                    );
                  },
                  onSaved: () {},
                  onCancel: () {},
                  onWallpaperChanged: (_) {},
                ),
              ],
            );
          },
        ),
      ),
    );
    Widget shopScope = editor;
    if (controller != null) {
      final enabled = ValueNotifier(true);
      addTearDown(enabled.dispose);
      final feature = createPointsShopFeature(
        controller,
        balance: balance,
        focus: focus,
        enabled: enabled,
        intro: InMemoryPointsIntroStore(),
        onUse: (_, _, _) {},
        onDispose: () {},
      );
      shopScope = feature.appScopeBuilder!(editor);
    } else if (slots != null) {
      shopScope = PointsScope(
        balance: balance,
        focus: focus,
        slots: slots,
        child: editor,
      );
    }
    await tester.pumpWidget(
      RepaintBoundary(
        key: _boundaryKey,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: _locale,
          supportedLocales: AppStrings.supportedLocales,
          localizationsDelegates: const [
            AppStringsDelegate(),
            ...GlobalMaterialLocalizations.delegates,
          ],
          theme: buildStarBridgeTheme(
            FutureRestraintStyle.resolve(AppearanceMode.dark)
                .withReducedMotion(true),
            _locale,
          ),
          home: Actions(
            actions: {
              OpenDestinationIntent: CallbackAction<OpenDestinationIntent>(
                onInvoke: (intent) {
                  routes.add(intent.route);
                  return null;
                },
              ),
            },
            child: shopScope,
          ),
        ),
      ),
    );
    await _frames(tester);
  }
}

Future<void> _frames(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  expect(finder.hitTestable(), findsOneWidget);
  await tester.tap(finder);
  await _frames(tester);
}

/// Writes the area around the add-module menu to [_captureDir] (board
/// preview); does nothing without the dart-define.
Future<void> _capture(WidgetTester tester, String name) async {
  if (_captureDir.isEmpty) return;
  final capture = find.byKey(_boundaryKey);
  final boundary = tester.renderObject<RenderRepaintBoundary>(capture);
  final area = tester
      .getRect(_anchor)
      .expandToInclude(tester.getRect(_row(_unlockId)))
      .expandToInclude(tester.getRect(_row(_limitId)))
      .inflate(160)
      .expandToInclude(tester.getRect(_anchor).translate(-640, 0));
  final crop = Rect.fromLTRB(
    area.left.floorToDouble(),
    area.top.floorToDouble(),
    area.right.ceilToDouble(),
    area.bottom.ceilToDouble(),
  ).intersect(Offset.zero & boundary.size);
  await tester.runAsync(() async {
    final page = await boundary.toImage();
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder)
        .drawImageRect(page, crop, Offset.zero & crop.size, ui.Paint());
    final picture = recorder.endRecording();
    final image = await picture.toImage(
      crop.width.toInt(),
      crop.height.toInt(),
    );
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = await Directory(_captureDir).create(recursive: true);
    await File.fromUri(dir.uri.resolve('$name.png'))
        .writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
    picture.dispose();
    page.dispose();
  });
}

StarBridgeActionButton _saveRemove(WidgetTester tester) =>
    tester.widget<StarBridgeActionButton>(
      find.ancestor(
        of: find.byKey(const Key('profile-showcase-save-remove-empty')),
        matching: find.byType(StarBridgeActionButton),
      ),
    );

Finder _row(String id) =>
    find.byKey(ValueKey<Object>(('profile-add-module', id)));

StarBridgeMenuEntry? _entry(WidgetTester tester, String id) => tester
    .widget<StarBridgeMenuAnchor>(
      find.ancestor(of: _anchor, matching: find.byType(StarBridgeMenuAnchor)),
    )
    .entries
    .where((entry) => entry.id == ('profile-add-module', id))
    .firstOrNull;

void main() {
  setUpAll(loadFonts);
  testWidgets(
    'achievement slots use free plus bought, remove and focus the exact item',
    (tester) async {
      final fixture = _Fixture();
      final port = FakePointsShopPort()
        ..catalogRead = const PointsReadOk(
          PointsCatalog(
            quality: {},
            milestones: {},
            items: [
              showcase,
              PointsCatalogItem(
                id: achievementShowcaseSlotItemId,
                kind: PointsItemKind.slot,
                free: 1,
                max: 5,
                priceSteps: [
                  PointsPriceStep(2, 2, 450),
                  PointsPriceStep(3, 3, 900),
                ],
              ),
            ],
          ),
        );
      final controller = PointsShopController(port);
      addTearDown(controller.dispose);
      await fixture.mount(tester, saved: 1, controller: controller);
      await _tap(tester, _anchor);
      await _tap(tester, _row('achievements'));
      expect(
        find.byKey(const Key('profile-achievement-limit')),
        findsOneWidget,
      );
      await _tap(tester, find.byKey(const Key('profile-achievement-unlock')));
      expect(fixture.focus.value, achievementShowcaseSlotItemId);
      expect(fixture.routes, ['/points-shop']);
      port.ownedRead = const PointsReadOk([
        PointsOwnedItem(
          itemId: achievementShowcaseSlotItemId,
          source: 'redeem',
          quantity: 1,
        ),
      ]);
      await controller.refreshOwned();
      await _frames(tester);
      expect(controller.slotTotal(achievementShowcaseSlotItemId), 2);
      expect(controller.stateFor(controller.catalog!.items.last).price, 900);
      expect(find.byKey(const Key('profile-achievement-limit')), findsNothing);
      await _tap(tester, _anchor);
      await _tap(tester, _row('achievements-2'));
      expect(
        fixture.draft.any(
          (item) => item.moduleId == 'achievements-2' && item.isVisible,
        ),
        isTrue,
      );
      await _tap(
        tester,
        find.byKey(const Key('profile-module-remove-achievements-2')),
      );
      expect(
        fixture.draft.any((item) => item.moduleId == 'achievements-2'),
        isFalse,
      );
    },
  );

  testWidgets('owned limit disables adding and opens the focused exchange', (
    tester,
  ) async {
    final fixture = _Fixture();
    final slots = _Slots(1);
    await fixture.mount(tester, saved: 1, slots: slots);
    await _tap(tester, _anchor);
    expect(_entry(tester, _addId), isNull);
    expect(_entry(tester, _limitId)!.onActivate, isNull);
    expect(find.text('最爱舰船展柜已用满（可用 1 个）'), findsOneWidget);
    expect(find.text('去兑换展柜'), findsOneWidget);
    await _capture(tester, 'limit-menu-owned-1');
    await _tap(tester, _row(_unlockId));
    expect(fixture.focus.value, favoriteShowcaseSlotItemId);
    expect(fixture.routes, ['/points-shop']);
    expect(slots.refreshes, 1);
  });

  testWidgets('a new account with no showcases cannot add one', (tester) async {
    // HK counts only the ledger: free 0 + bought, so no saved showcases and
    // an empty ledger mean nothing can be added before an exchange.
    final fixture = _Fixture();
    await fixture.mount(tester, saved: 0, slots: _Slots(0));
    expect(_warning, findsNothing);
    await _tap(tester, _anchor);
    expect(_entry(tester, _addId), isNull);
    expect(_entry(tester, _limitId)!.onActivate, isNull);
    expect(find.text('最爱舰船展柜已用满（可用 0 个）'), findsOneWidget);
    expect(_entry(tester, _unlockId)!.onActivate, isNotNull);
    await _capture(tester, 'limit-menu-new-account');
  });

  testWidgets('an unavailable shop leaves only the owned limit row', (
    tester,
  ) async {
    await _Fixture().mount(
      tester,
      saved: 1,
      slots: _Slots(1),
      shopAvailable: false,
    );
    await _tap(tester, _anchor);
    expect(_entry(tester, _limitId)!.onActivate, isNull);
    expect(find.text('最爱舰船展柜已用满（可用 1 个）'), findsOneWidget);
    expect(_entry(tester, _unlockId), isNull);
  });

  testWidgets('adding fills capacity and hiding frees it again', (
    tester,
  ) async {
    final fixture = _Fixture();
    await fixture.mount(tester, saved: 2, slots: _Slots(3));
    await _tap(tester, _anchor);
    await _tap(tester, _row(_addId));
    expect(ProfileFavoriteModules.visibleCount(fixture.draft), 3);
    await _tap(tester, _anchor);
    expect(_entry(tester, _addId), isNull);
    expect(_entry(tester, _limitId)!.onActivate, isNull);
    await _tap(tester, _anchor);
    await _tap(
      tester,
      find.byKey(const Key('profile-module-remove-favorite-ships-2')),
    );
    expect(ProfileFavoriteModules.visibleCount(fixture.draft), 2);
    await _tap(tester, _anchor);
    await _tap(tester, _row(_addId));
    expect(ProfileFavoriteModules.visibleCount(fixture.draft), 3);
    expect(ProfileFavoriteModules.count(fixture.draft), 3);
  });

  for (final (name, useScope, total) in [
    ('five owned', true, 5),
    ('unknown total', true, null),
    ('no points scope', false, null),
  ]) {
    testWidgets(
      '$name allows a fifth showcase and then shows the fixed limit',
      (tester) async {
        final fixture = _Fixture();
        await fixture.mount(
          tester,
          saved: 4,
          slots: useScope ? _Slots(total) : null,
        );
        await _tap(tester, _anchor);
        await _tap(tester, _row(_addId));
        await _tap(tester, _anchor);
        expect(_entry(tester, _addId), isNull);
        expect(_entry(tester, _limitId)!.onActivate, isNull);
        expect(find.text('最爱舰船展柜最多 5 个'), findsOneWidget);
        expect(_entry(tester, _unlockId), isNull);
        expect(_warning, findsNothing);
      },
    );
  }

  testWidgets('a saved page above its ledger count can still save unchanged', (
    tester,
  ) async {
    final fixture = _Fixture();
    await fixture.mount(tester, saved: 3, slots: _Slots(1));
    // max(ledger 1, saved 3): every saved showcase stays on the page.
    for (final id in [
      'favorite-ships',
      'favorite-ships-1',
      'favorite-ships-2',
    ]) {
      expect(find.byKey(Key('profile-module-$id')), findsOneWidget);
    }
    expect(_warning, findsNothing);
    await _tap(tester, _anchor);
    expect(_entry(tester, _addId), isNull);
    expect(find.text('最爱舰船展柜已用满（可用 3 个）'), findsOneWidget);
    await _tap(tester, _anchor);
    await _tap(tester, find.byKey(const Key('profile-save')));
    expect(
      ProfileFavoriteModules.visibleCount(fixture.savedEdit!.moduleLayout),
      3,
    );
  });

  testWidgets(
    'cleaning an over-limit draft keeps the saved and populated showcases',
    (tester) async {
      final fixture = _Fixture();
      await fixture.mount(
        tester,
        saved: 1,
        initialDraft: _layout(5, withShip: true),
        slots: _Slots(1),
      );
      expect(find.textContaining('多了 4 个最爱舰船展柜'), findsOneWidget);
      expect(
        find.byKey(const Key('profile-showcase-over-limit-unlock')),
        findsOneWidget,
      );
      await _tap(tester, _cleanup);
      expect(find.textContaining('多了 1 个最爱舰船展柜'), findsOneWidget);
      expect(_cleanup, findsNothing);
      expect(
        fixture.draft
            .where((item) => PersonalProfileModuleIds.isFavorite(item.moduleId))
            .map((item) => item.moduleId),
        [PersonalProfileModuleIds.favoriteShips, 'favorite-ships-4'],
      );
      expect(
        fixture.draft
            .singleWhere((item) => item.moduleId == 'favorite-ships-4')
            .favoriteShipIds,
        [_ship],
      );
    },
  );

  testWidgets(
    'a save rejection without a ledger shows cleanup but keeps it disabled',
    (tester) async {
      final fixture = _Fixture();
      final slots = _Slots(null);
      await fixture.mount(
        tester,
        saved: 1,
        initialDraft: _layout(2),
        slots: slots,
        rejectSave: true,
      );
      final before = slots.refreshes;
      await _tap(tester, find.byKey(const Key('profile-save')));
      expect(find.byKey(const Key('profile-showcase-unlock')), findsOneWidget);
      expect(slots.refreshes, before + 1);
      expect(_saveRemove(tester).onActivate, isNull);
      expect(ProfileFavoriteModules.visibleCount(fixture.draft), 2);
    },
  );

  testWidgets(
    'a save rejection rereads the ledger and removes only the real excess',
    (tester) async {
      // R1 P2: saved 1, the client still allows 5, HK allows 3, draft 4.
      final fixture = _Fixture();
      final slots = _Slots(null);
      await fixture.mount(
        tester,
        saved: 1,
        initialDraft: _layout(4),
        slots: slots,
        rejectSave: true,
      );
      await _tap(tester, find.byKey(const Key('profile-save')));
      expect(_saveRemove(tester).onActivate, isNull);
      slots.value = 3;
      await _frames(tester);
      expect(_saveRemove(tester).onActivate, isNotNull);
      await _tap(
        tester,
        find.byKey(const Key('profile-showcase-save-remove-empty')),
      );
      expect(ProfileFavoriteModules.visibleCount(fixture.draft), 3);
    },
  );

  testWidgets('an updated ledger enables adding without reopening the editor', (
    tester,
  ) async {
    final fixture = _Fixture();
    final port = FakePointsShopPort();
    final controller = PointsShopController(port);
    addTearDown(controller.dispose);
    await fixture.mount(tester, saved: 1, controller: controller);
    await _tap(tester, _anchor);
    expect(_entry(tester, _addId), isNull);
    await _tap(tester, _anchor);
    port.ownedRead = const PointsReadOk([
      PointsOwnedItem(
        itemId: favoriteShowcaseSlotItemId,
        source: 'redeem',
        quantity: 2,
        total: 2,
      ),
    ]);
    port.redeemAnswers.add(const PointsRedeemed(balance: 7450, price: 1000));
    expect(await controller.redeem(showcase, 1000), isA<PointsRedeemed>());
    await _frames(tester);
    await _tap(tester, _anchor);
    expect(_entry(tester, _addId)!.onActivate, isNotNull);
    expect(_entry(tester, _limitId), isNull);
  });
}
