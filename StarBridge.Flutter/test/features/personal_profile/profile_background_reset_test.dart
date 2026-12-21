import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/menu_profile_page.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_profile_view.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/personal_profile/bridge_local_personal_profile.dart';
import 'package:starbridge_flutter/features/personal_profile/bridge_personal_profile_adapter.dart';
import 'package:starbridge_flutter/features/personal_profile/in_memory_personal_profile_adapter.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_module.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_page.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance.dart';
import 'package:starbridge_flutter/features/points_shop/points_scope.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';

import '../friends/social_layout_test.dart' show app, loadFonts;
import 'local_personal_profile_test.dart' show SavedHangar;
import 'personal_profile_auto_import_bridge_fixture.dart';

const _reset = {'previousWallpaperId': 'w50', 'setId': 'wallpapers.orison'};
const _zh = '你正在用的背景现在按套在点数商店出售，已换回默认背景。';
const _tw = '你正在用的背景現在按套在點數商店出售，已換回預設背景。';
const _en =
    'Your background is now sold as a full set in the points shop, so it has been switched back to the default.';
const _boundary = Key('reset-profile-capture');

PersonalProfileSnapshot _read({Object? reset = _reset, bool editable = true}) =>
    parsePersonalProfileSnapshot({
      'schemaVersion': 1,
      'editable': editable,
      'profile': {
        'revision': 9,
        'wallpaperId': 'none',
        'backgroundReset': ?reset,
        'visibility': 'public',
        'identity': {'callSign': 'Aster Lin', 'gameHandle': 'Aster-Lin'},
        'content': {
          'introduction': '偏爱远征、运输与多人协作。通常在 Stanton 活动。',
          'skilledRoles': ['驾驶员'],
          'availabilityTimeZoneId': 'UTC+08:00',
        },
      },
    });

class _Balance implements PointsBalanceSource {
  @override
  final ValueNotifier<PointsBalanceState> state = ValueNotifier(
    const PointsBalanceKnown(100),
  );
}

Future<void> _capture(WidgetTester tester, AppearanceMode mode) async {
  final root = Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'];
  if (root == null ||
      root.isEmpty ||
      const bool.fromEnvironment('STARBRIDGE_ENABLE_MENU_OVERLAY')) {
    return;
  }
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_boundary),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('$root/d918/profile-zh-CN-${mode.name}.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

void main() {
  setUpAll(loadFonts);

  test(
    'D918 reads bounded owner resets and ignores invalid or visitor notices',
    () {
      final reset = _read().backgroundReset!;
      expect(reset.previousWallpaperId, 'w50');
      expect(reset.setId, 'wallpapers.orison');
      expect(_read(editable: false).backgroundReset, isNull);
      for (final value in <Object?>[
        null,
        true,
        4,
        [],
        {},
        {'setId': 'wallpapers.orison'},
        {..._reset, 'setId': 34},
        {..._reset, 'previousWallpaperId': ' '},
        {..._reset, 'previousWallpaperId': 'w' * 81},
        {..._reset, 'setId': 'wallpapers.${'a' * 90}'},
        {..._reset, 'setId': 'other.orison'},
      ]) {
        final page = _read(reset: value);
        expect(page.backgroundReset, isNull);
        expect(page.callSign, 'Aster Lin');
      }
    },
  );

  testWidgets(
    'D918 menu owner notice survives projection but not a dismissal',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1120, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      expect(
        MenuProfileView.encode(_read(editable: false)),
        isNot(contains('backgroundReset')),
      );
      final wire = MenuProfileView.encodeSelf(_read());
      Future<void> render() async {
        final view = MenuProfileView.parse(wire);
        expect(view.ownerReset?.setId, 'wallpapers.orison');
        await tester.pumpWidget(
          app(MenuProfileWindowPage(view: view, onRefresh: () {})),
        );
        await tester.pumpAndSettle();
      }

      await render();
      expect(find.text(_zh), findsOneWidget);
      expect(find.byKey(const Key('profile-reset-shop')), findsNothing);
      await tester.tap(find.byKey(const Key('profile-reset-dismiss')));
      await render();
      expect(find.text(_zh), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final scenario in [
    'versioned',
    'legacy page',
    'write failure',
    'import readback',
    'already default',
  ]) {
    test('D918 local background reset, $scenario', () async {
      final connection = AutoImportPageConnection()
        ..firstBackgroundReset = _reset
        ..eligibleGroup = scenario == 'import readback'
            ? 'introduction'
            : 'wallpaper'
        ..versioned = scenario != 'legacy page'
        ..failSave = scenario == 'write failure';
      connection.content!['wallpaperId'] = scenario == 'already default'
          ? 'none'
          : 'w50';
      final session = BridgeClientSession(
        connection: connection,
        sessionGeneration: 7,
      );
      session.acceptHostCapabilities(['personalProfile.presentation.write.v1']);
      final port = BridgeLocalPersonalProfile(
        session,
        remote: BridgePersonalProfileAdapter(session),
        hangar: SavedHangar.new,
      );
      addTearDown(() async {
        await port.close();
        await session.close();
      });
      final snapshot = await port.read();
      expect(snapshot.wallpaperId, 'none');
      expect(snapshot.backgroundReset?.setId, 'wallpapers.orison');
      expect(connection.localSaveCount, scenario == 'already default' ? 0 : 1);
      expect(connection.content!['introduction'], 'Saved locally');
      expect(
        connection.writtenGroups,
        scenario == 'import readback'
            ? [
                ['introduction'],
              ]
            : isEmpty,
      );
      if (scenario != 'write failure') {
        expect(connection.content!['wallpaperId'], 'none');
        final next = await port.read();
        expect(next.backgroundReset, isNull);
        expect(next.wallpaperId, 'none');
      }
    });
  }

  for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
    for (final locale in AppStrings.supportedLocales) {
      testWidgets('D918 $locale $mode: show once and open the set', (
        tester,
      ) async {
        final oldShadows = debugDisableShadows;
        debugDisableShadows = false;
        try {
          final english = locale.languageCode == 'en';
          final chinese = locale.countryCode == 'CN';
          final message = english
              ? _en
              : chinese
              ? _zh
              : _tw;
          await tester.binding.setSurfaceSize(Size(chinese ? 1280 : 760, 840));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final module = createPersonalProfileModule(
            InMemoryPersonalProfileAdapter(initial: _read()),
          );
          addTearDown(module.dispose);
          await module.initialize();
          final balance = _Balance();
          final focus = PointsShopFocus();
          addTearDown(balance.state.dispose);
          addTearDown(focus.dispose);
          final destinations = <String>[];
          Future<void> render({bool navigate = true}) async {
            await tester.pumpWidget(
              MaterialApp(
                debugShowCheckedModeBanner: false,
                locale: locale,
                supportedLocales: AppStrings.supportedLocales,
                localizationsDelegates: const [
                  AppStringsDelegate(),
                  ...GlobalMaterialLocalizations.delegates,
                ],
                theme: buildStarBridgeTheme(
                  FutureRestraintStyle.resolve(mode).withReducedMotion(true),
                  locale,
                ),
                builder: (_, child) =>
                    RepaintBoundary(key: _boundary, child: child),
                home: Scaffold(
                  body: PointsScope(
                    balance: balance,
                    focus: focus,
                    child: Actions(
                      actions: {
                        if (navigate)
                          OpenDestinationIntent:
                              CallbackAction<OpenDestinationIntent>(
                                onInvoke: (intent) {
                                  destinations.add(intent.route);
                                  return null;
                                },
                              ),
                      },
                      child: PersonalProfilePage(module: module),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
          }

          final shop = find.text(english ? 'Open shop' : '去商店');
          await render(navigate: false);
          expect(find.text(message), findsOneWidget);
          expect(shop, findsNothing);
          balance.state.value = const PointsBalanceHidden();
          await render();
          expect(shop, findsNothing);
          balance.state.value = const PointsBalanceKnown(100);
          await render();
          expect(find.text(message), findsOneWidget);
          expect(shop, findsOneWidget);
          if (chinese) await _capture(tester, mode);
          await tester.tap(shop);
          await tester.pumpAndSettle();
          expect(destinations, [pointsShopRoute]);
          expect(focus.take(), _reset['setId']);
          await tester.pumpWidget(const SizedBox.shrink());
          await module.refresh();
          await render();
          expect(find.text(message), findsNothing);
          expect(shop, findsNothing);
          await tester.pumpWidget(const SizedBox.shrink());
        } finally {
          debugDisableShadows = oldShadows;
        }
      });
    }
  }
}
