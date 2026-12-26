import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/features/communities/communities_module.dart';
import 'package:starbridge_flutter/features/official_fleet/in_memory_official_fleet_adapter.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';
import 'package:starbridge_flutter/shared/relay_services.dart';

import '../communities/community_image_test_support.dart'
    show settleCommunityImages;
import '../friends/social_layout_test.dart' show loadFonts;

const _size = Size(1440, 900);
const _languages = [
  ('zh-CN', Locale('zh', 'CN')),
  ('zh-TW', Locale('zh', 'TW')),
  ('en', Locale('en')),
];

/// The sidebar knows two joined organizations; the directory answers with an
/// ordinary 410 that carries no agreed code when [refused].
final class _Organizations implements CommunitiesPort {
  _Organizations(this.locale, {required this.refused});
  final Locale locale;
  final bool refused;
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<CommunityDirectory> read({
    required String view,
    required String query,
    String? after,
    String? filters,
  }) async {
    if (refused && view != 'mine') throw const CommunityFailure('unavailable');
    final names = locale.languageCode == 'en'
        ? ['Polaris Explorers', 'Long Haul Cargo']
        : locale.countryCode == 'TW'
        ? ['北辰探索隊', '遠航運輸團']
        : ['北辰探索队', '远航运输团'];
    return CommunityDirectory(view, query, [
      for (var i = 0; i < names.length; i++)
        CommunityCard(
          targetRef: 'group$i',
          organizationRef: 'group$i',
          name: names[i],
          memberCount: 16 + i,
          relationship: 'member',
        ),
    ]);
  }

  @override
  Future<String> execute(String action, String targetRef) async => 'rejected';
  @override
  Future<void> close() async {}
}

void _moved(RelayService service, {String? note}) => relayServices.apply(
  {for (final s in RelayService.values) s.name: 'normal'},
  null,
  moved: [service.name],
  checkUpdate: () => _moved(service, note: 'up-to-date'),
  note: note,
);

void main() {
  final folder = Platform.environment['STARBRIDGE_RELAY_MIGRATED_VISUAL_DIR'];
  if (folder == null || folder.isEmpty) return;
  setUpAll(() async {
    await loadFonts();
    for (final (family, files) in const [
      ('Segoe UI', ['segoeui.ttf']),
      ('Segoe UI Symbol', ['seguisym.ttf']),
      ('Microsoft YaHei UI', ['msyh.ttc', 'msyhbd.ttc']),
      ('Microsoft JhengHei UI', ['msjh.ttc', 'msjhbd.ttc']),
    ]) {
      final loader = FontLoader(family);
      for (final file in files) {
        loader.addFont(
          File(
            'C:/Windows/Fonts/$file',
          ).readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
        );
      }
      await loader.load();
    }
  });
  tearDown(relayServices.reset);

  void picture(
    String name,
    Locale locale, {
    required String route,
    RelayService? moved,
    bool press = false,
  }) => testWidgets('Moved service picture $name', (tester) async {
    tester.view.physicalSize = _size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final shadows = debugDisableShadows;
    debugDisableShadows = false;
    try {
      final boundary = GlobalKey();
      // The test engine thins some JhengHei strokes at 1x; Windows does not.
      final scale = locale.countryCode == 'TW' ? 2.0 : 1.0;
      final composition = AppComposition.forTest(
        windowChrome: InMemoryWindowChrome(),
        communitiesPortFactory: () =>
            _Organizations(locale, refused: moved == null),
        officialFleetPort: InMemoryOfficialFleetAdapter.forReview(
          signedIn: true,
        ),
        shellChrome: InMemoryShellChrome(
          initial: InMemoryShellChrome.connectedProjection,
        ),
        preferences: InMemoryAppPreferences(
          initial: AppPreferences.defaults.copyWith(
            appearanceMode: AppearanceMode.dark,
            interactionStyle: InteractionStyle.standard,
            locale: locale,
          ),
        ),
        accountPort: InMemoryAccountAdapter.forReview(
          AccountReviewState.signedIn,
        ),
      );
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: StarBridgeApp(
            composition: composition,
            canPresentIdentityPrompt: () => false,
          ),
        ),
      );
      await settleCommunityImages(tester);
      if (moved != null) _moved(moved);
      await tester.tap(find.byKey(ValueKey(route)));
      await settleCommunityImages(tester);
      if (press) {
        await tester.tap(find.byKey(const Key('page-state-failed-action')));
        await settleCommunityImages(tester);
        expect(find.text('暂时还没有可用的更新，请稍后再试。'), findsOneWidget);
      }
      expect(
        find.byKey(ValueKey('relay-migrated-${moved?.name}')),
        moved == null ? findsNothing : findsOneWidget,
      );
      await tester.runAsync(() async {
        final render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await render.toImage(pixelRatio: scale);
        expect(
          Size(image.width.toDouble(), image.height.toDouble()),
          _size * scale,
        );
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await Directory(folder).create(recursive: true);
        await File(
          '$folder/$name.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    } finally {
      debugDisableShadows = shadows;
    }
  });

  for (final (tag, locale) in _languages) {
    picture(
      'communities-moved-$tag',
      locale,
      route: '/communities',
      moved: RelayService.organizations,
    );
    picture(
      'main-fleet-moved-$tag',
      locale,
      route: '/fleet',
      moved: RelayService.officialFleet,
    );
  }
  picture(
    'communities-before-zh-CN',
    const Locale('zh', 'CN'),
    route: '/communities',
  );
  picture(
    'communities-no-update-yet-zh-CN',
    const Locale('zh', 'CN'),
    route: '/communities',
    moved: RelayService.organizations,
    press: true,
  );
}
