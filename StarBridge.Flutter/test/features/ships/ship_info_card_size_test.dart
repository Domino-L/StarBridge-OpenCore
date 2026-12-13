// 0.7.4: the ship info card grows with the window (SHIP-INFO-CARD-UPGRADE-074).
// Real-page captures only with --dart-define=SHIP_CARD_CAPTURE_DIR=<dir>; the
// rest of the file is a normal test. Fixture: the in-memory review profile and
// a fixture specification, never product data.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/styles/hangar_wall_palette.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_manufacturers.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_wall_card.dart';
import 'package:starbridge_flutter/features/personal_profile/in_memory_personal_profile_adapter.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_favorite_ships.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/features/ships/ship_info_art_cap.dart';
import 'package:starbridge_flutter/features/ships/ship_info_card.dart';
import 'package:starbridge_flutter/features/ships/ship_info_view.dart';
import 'package:starbridge_flutter/features/ships/ship_info_card_parts.dart';
import 'package:starbridge_flutter/shared/ships/scm_ship_thumbnail.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../_support/restricted_files.dart';

const _dir = String.fromEnvironment('SHIP_CARD_CAPTURE_DIR');
const _hero = Key('profile-ship-data-hero');
const _specs = Key('ship-info-specifications');
const _price = Key('ship-info-price');
const _cellKeys = [
  'length',
  'crew',
  'cargo',
  'flight.speed.scm',
  'dps',
  'shield.hp',
];

const _fields = [
  ('length', '126.5', 'm'),
  ('width', '76.5', 'm'),
  ('height', '30', 'm'),
  ('crew', '4–6', '人'),
  ('seats', '6', ''),
  ('cargo', '456', 'SCU'),
  ('flight.speed.scm', '170', 'm/s'),
  ('flight.speed.max', '980', 'm/s'),
  ('dps.pilotDps', '110.5', 'DPS'),
  ('dps.turretDps', '1250.8', 'DPS'),
  ('shield.hp', '62000', 'HP'),
];

Map<String, Object?> _specification(String model) => {
  'state': 'ready',
  'modelName': model,
  'dataVersion': 'fixture-4',
  'groups': [
    {
      'key': 'overview',
      'fields': [
        for (final (key, value, unit) in _fields)
          {'key': key, 'value': value, 'unit': unit},
      ],
    },
  ],
};

Widget _app(PersonalProfileShipSummary ship) => RepaintBoundary(
  key: const Key('ship-card-capture'),
  child: ShipThumbnailScope(
    read: (_) async => null,
    specifications: _specification,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        AppStringsDelegate(),
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: buildStarBridgeTheme(
        FutureRestraintStyle.resolve(AppearanceMode.dark)
            .withReducedMotion(true),
        const Locale('zh', 'CN'),
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showProfileShipDataDialog(
                context,
                ship,
                source: InteractionSource.keyboard,
              ),
              child: const Text('Open fixture'),
            ),
          ),
        ),
      ),
    ),
  ),
);

/// Stands in for an SCM remote image: decoded only when the test says so.
class _RemoteArt extends ImageProvider<_RemoteArt> {
  final arrived = Completer<ui.Image>();

  @override
  Future<_RemoteArt> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_RemoteArt key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(
        arrived.future.then((image) => ImageInfo(image: image)),
      );
}

Widget _cardWith(
  Widget hero, {
  String manufacturer = '',
  AppearanceMode mode = AppearanceMode.dark,
}) => MaterialApp(
  locale: const Locale('zh', 'CN'),
  supportedLocales: AppStrings.supportedLocales,
  localizationsDelegates: const [
    AppStringsDelegate(),
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  theme: buildStarBridgeTheme(
    FutureRestraintStyle.resolve(mode).withReducedMotion(true),
    const Locale('zh', 'CN'),
  ),
  home: Scaffold(
    body: ShipInfoDialog(
      child: ShipInfoCard(
        view: ShipInfoView(
          name: 'Fixture',
          model: 'Fixture',
          manufacturer: manufacturer,
          hero: hero,
          heroKey: _hero,
        ),
      ),
    ),
  ),
);

Size _frame(WidgetTester tester) =>
    tester.getSize(find.byKey(const Key('ship-info-art-frame')));

bool _filled(WidgetTester tester) =>
    (tester
                .widget<DecoratedBox>(
                  find.byKey(const Key('ship-info-art-fill')),
                )
                .decoration
            as BoxDecoration)
        .gradient !=
    null;

Future<PersonalProfileShipSummary> _ship(WidgetTester tester) async {
  final snapshot = await tester.runAsync(
    InMemoryPersonalProfileAdapter.forReview(signedIn: true).read,
  );
  return snapshot!.favoriteShips.first;
}

Future<void> _open(WidgetTester tester, Size window) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = window;
  await tester.pumpWidget(_app(await _ship(tester)));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Open fixture'));
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

Size _card(WidgetTester tester) => tester.getSize(find.byType(ShipInfoCard));

Future<void> _fonts(WidgetTester tester) => tester.runAsync(() async {
  for (final font in {
    'Source Sans 3': 'assets/fonts/SourceSans3VF-Upright.ttf',
    'Saira': 'assets/fonts/Saira-VF.ttf',
    'Rajdhani': 'assets/fonts/Rajdhani-SemiBold.ttf',
    'Source Han Sans CN': 'assets/fonts/SourceHanSansCN-VF.ttf',
    'Source Code Pro': 'assets/fonts/SourceCodeVF-Upright.ttf',
    'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
  }.entries) {
    await (FontLoader(font.key)..addFont(rootBundle.load(font.value))).load();
  }
});

Future<void> _shot(WidgetTester tester, String name) =>
    tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const Key('ship-card-capture')),
      );
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(_dir).create(recursive: true);
      await File('$_dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });

void main() {
  tearDown(() {
    final view =
        TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
    view.resetPhysicalSize();
    view.resetDevicePixelRatio();
  });

  test('the width grows from 760 to about two thirds of the window', () {
    expect(shipInfoCardWidth(800), 760);
    expect(shipInfoCardWidth(792), 760);
    expect(shipInfoCardWidth(560), 560 - 32, reason: 'never wider than it');
    expect(shipInfoCardWidth(20), 0);
    expect(shipInfoCardWidth(1100), 760);
    expect(shipInfoCardWidth(1440), closeTo(1440 * .65, .01));
    expect(shipInfoCardWidth(1920), closeTo(1920 * .65, .01));
    expect(shipInfoCardWidth(3840), shipInfoCardMaxWidth);
    expect(shipInfoCardMaxHeight(700), 760);
    expect(shipInfoCardMaxHeight(1440), closeTo(1440 * .86, .01));
  });

  testWidgets('the ship info card uses the on-art color in light mode', (
    tester,
  ) async {
    final logos = LocalHangarMakerLogos.instance
      ..debugUse({LocalHangarMakerLogos.asset('banu')});
    addTearDown(() => logos.debugUse(const {}));
    await tester.pumpWidget(
      _cardWith(
        const SizedBox(),
        manufacturer: 'Banu',
        mode: AppearanceMode.light,
      ),
    );
    await tester.pumpAndSettle();
    final mark = find.descendant(
      of: find.byType(ShipInfoCard),
      matching: find.byType(LocalHangarMakerMark),
    );
    final filter = tester.widget<ColorFiltered>(
      find.descendant(of: mark, matching: find.byType(ColorFiltered)),
    );
    expect(
      filter.colorFilter,
      const ColorFilter.mode(HangarWallPalette.onArt, BlendMode.srcIn),
    );
  });

  test('six cells stay in one row while they fit, else 3 + 3', () {
    expect(shipInfoSpecColumns(6, 728), 6);
    expect(shipInfoSpecColumns(6, 6 * shipInfoSpecMinCellWidth), 6);
    expect(shipInfoSpecColumns(6, 6 * shipInfoSpecMinCellWidth - 1), 3);
    expect(shipInfoSpecColumns(6, 350), 3);
    expect(shipInfoSpecColumns(6, 300), 2);
    expect(shipInfoSpecColumns(6, 230), 2);
    expect(shipInfoSpecColumns(6, 200), 1);
    expect(shipInfoSpecColumns(5, 400), 3);
    expect(shipInfoSpecColumns(1, 50), 1);
  });

  testWidgets('at 1440 the card is wider, the art taller, one spec row', (
    tester,
  ) async {
    await _open(tester, const Size(1440, 900));
    final card = _card(tester);
    expect(card.width, closeTo(1440 * .65, .5));
    expect(
      tester.getSize(find.byKey(_hero)).height,
      closeTo(card.width / 2.4, .5),
    );
    final tops = {
      for (final key in _cellKeys)
        tester.getTopLeft(find.byKey(Key('ship-info-spec-$key'))).dy,
    };
    expect(tops, hasLength(1), reason: 'one row');
    for (final text in tester.widgetList<Text>(
      find.descendant(of: find.byKey(_specs), matching: find.byType(Text)),
    )) {
      expect(
        text.overflow == TextOverflow.ellipsis && text.maxLines == 1,
        isFalse,
      );
    }
    expect(tester.takeException(), isNull);
  });

  test('art is drawn at most twice its pixels (D200)', () {
    const box = Size(936, 390);
    expect(
      shipInfoArtCappedSize(const Size(165, 165), box),
      const Size(330, 330),
    );
    expect(
      shipInfoArtCappedSize(const Size(400, 200), const Size(1280, 533)),
      const Size(800, 400),
    );
    expect(
      shipInfoArtCappedSize(const Size(1000, 100), box),
      const Size(936, 200),
    );
    // Covering needs at most 2x: the art fills the frame as before.
    expect(shipInfoArtCappedSize(const Size(468, 195), box), isNull);
    expect(shipInfoArtCappedSize(const Size(1920, 1080), box), isNull);
    expect(shipInfoArtCappedSize(null, box), isNull);
    expect(shipInfoArtCappedSize(Size.zero, box), isNull);
  });

  restrictedTestWidgets('small art stops at twice its pixels over a dark fill', (
    tester,
  ) async {
    await _open(tester, const Size(2560, 1440));
    final hero = tester.getSize(find.byKey(_hero));
    expect(hero.width, shipInfoCardMaxWidth);
    // The review Carrack art is 165 x 165.
    expect(
      tester.getSize(find.byKey(const Key('ship-info-art-frame'))),
      const Size(330, 330),
    );
    final fill = tester.widget<DecoratedBox>(
      find.byKey(const Key('ship-info-art-fill')),
    );
    expect((fill.decoration as BoxDecoration).gradient, isNotNull);
    expect(tester.getSize(find.byKey(const Key('ship-info-art-fill'))), hero);
    expect(tester.takeException(), isNull);
  }, kind: 'media', path: 'assets/ships/carrack.png');

  testWidgets('a small remote image fills until decoded, then stops at 2x', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    final art = _RemoteArt();
    await tester.pumpWidget(_cardWith(Image(image: art, fit: BoxFit.cover)));
    await tester.pump();
    final hero = tester.getSize(find.byKey(_hero));
    expect(_frame(tester), hero, reason: 'not decoded yet: fills as before');
    expect(_filled(tester), isFalse);
    final image = await tester.runAsync(
      () => createTestImage(width: 64, height: 48),
    );
    art.arrived.complete(image!);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(_frame(tester), const Size(128, 96));
    expect(_filled(tester), isTrue);
    expect(tester.getSize(find.byKey(_hero)), hero, reason: 'same frame');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a shared photo drawn as a raw image is capped too', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    final image = await tester.runAsync(
      () => createTestImage(width: 80, height: 60),
    );
    await tester.pumpWidget(
      _cardWith(RawImage(image: image, fit: BoxFit.cover)),
    );
    await tester.pumpAndSettle();
    expect(_frame(tester), const Size(160, 120));
    expect(_filled(tester), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('large art still covers the whole frame', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    final image = await tester.runAsync(
      () => createTestImage(width: 1920, height: 1080),
    );
    await tester.pumpWidget(
      _cardWith(RawImage(image: image, fit: BoxFit.cover)),
    );
    await tester.pumpAndSettle();
    expect(_frame(tester), tester.getSize(find.byKey(_hero)));
    expect(_filled(tester), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a 800 window keeps today\'s 760 card', (tester) async {
    await _open(tester, const Size(800, 900));
    expect(_card(tester).width, 760);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a narrow window wraps the specs into even rows', (tester) async {
    await _open(tester, const Size(560, 900));
    expect(_card(tester).width, 560 - 32);
    final tops = [
      for (final key in _cellKeys)
        tester.getTopLeft(find.byKey(Key('ship-info-spec-$key'))).dy,
    ];
    expect(tops.toSet(), hasLength(2));
    expect(tops.where((top) => top == tops.first), hasLength(3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a short window scrolls the content, the footer stays', (
    tester,
  ) async {
    await _open(tester, const Size(1440, 480));
    final footer = tester.getTopLeft(find.byKey(_price));
    final heroBefore = tester.getTopLeft(find.byKey(_hero));
    await tester.drag(find.byKey(_hero), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byKey(_hero)).dy, lessThan(heroBefore.dy));
    expect(tester.getTopLeft(find.byKey(_price)), footer);
    expect(tester.takeException(), isNull);
  });

  testWidgets('capture the ship info card at three window sizes', (
    tester,
  ) async {
    if (_dir.isEmpty) return;
    await _fonts(tester);
    for (final (name, window) in const [
      ('1440', Size(1440, 900)),
      ('2560', Size(2560, 1440)),
      ('narrow-560', Size(560, 900)),
    ]) {
      await tester.pumpWidget(const SizedBox.shrink());
      await _open(tester, window);
      await _shot(tester, 'ship-card-$name');
    }
    expect(tester.takeException(), isNull);
  });
}
