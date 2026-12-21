import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_dialog.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_port.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_favorite_dialog.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';

const previewSize = Size(1280, 840);
const zh = Locale('zh', 'CN');
const boundary = Key('profile-picker-boundary');
const fullShips = ['carrack', 'black', 'vulture', 'zeus'];
const origin = Key('picker-origin');
final visualRoot = Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'];
final visualEnabled = visualRoot?.isNotEmpty == true;
final earned = [for (final d in achievementCatalog.take(18)) d.id];
AchievementCollection collection() => AchievementCollection(
  generation: 1,
  status: AchievementCollectionStatus.ready,
  catalog: achievementCatalog,
  earnedAt: {
    for (final (i, id) in earned.indexed)
      id: DateTime(2026, 11, 20).subtract(Duration(days: i)),
  },
);

PersonalProfileShipSummary ship(
  String id,
  String cn,
  String en,
  String maker,
  String photo, {
  bool former = false,
  String? nickname,
  String? model,
  String? tw,
}) => PersonalProfileShipSummary(
  identity: PersonalProfileShipIdentity(
    runtimeId: id,
    englishName: en,
    simplifiedChineseName: cn,
    traditionalChineseName: tw ?? cn,
    nickname: nickname,
    catalogId: model ?? id,
  ),
  manufacturer: maker,
  imageAsset: 'assets/ships/catalog-$photo',
  formerlyOwned: former,
  roleKey: '',
  crewLabel: '',
  sizeKey: '',
  valueLabel: '',
);

final fleet = [
  ship('carrack', '克拉克', 'Carrack', 'Anvil', 'carrack.png'),
  ship(
    'black',
    '弯刀黑',
    'Cutlass Black',
    'Drake',
    'cutlass-black.jpg',
    tw: '彎刀黑',
  ),
  ship('vulture', '秃鹫', 'Vulture', 'Drake', 'vulture.jpg', former: true),
  ship('zeus', '宙斯 Mk II MR', 'Zeus Mk II MR', 'RSI', 'zeus-mk-ii-mr.jpg'),
  ship('gladius', '短剑', 'Gladius', 'Aegis', 'gladius.jpg'),
  ship('arrow', '箭矢', 'Arrow', 'Anvil', 'arrow.jpg'),
  ship('red', '弯刀红', 'Cutlass Red', 'Drake', 'cutlass-red.jpg'),
  ship('titan', '复仇者泰坦', 'Avenger Titan', 'Aegis', 'avenger-titan.jpg'),
  ship('prospector', '勘探者', 'Prospector', 'MISC', 'prospector.jpg'),
  ship('corsair', '海盗船', 'Corsair', 'Drake', 'corsair.jpg'),
  ship(
    'long',
    '克拉克远征版（含双鱼座）',
    'Anvil Carrack Expedition w/ C8X Pisces Expedition',
    'Anvil',
    'carrack-expedition-w-c8x.jpg',
  ),
  ship('400i', '400i', '400i', 'Origin', '400i.jpg'),
  ship(
    'blue',
    '弯刀蓝',
    'Cutlass Blue',
    'Drake',
    'cutlass-blue.jpg',
    nickname: '归途',
  ),
  ship('again', '克拉克', 'Carrack', 'Anvil', 'carrack.png', model: 'carrack'),
];

// Load only this fixture's ship pictures from the worktree's optional local
// media. No asset installation, catalog transport or generated substitutes.
class _PreviewBundle extends CachingAssetBundle {
  final files = {
    for (final item in fleet)
      item.imageAsset: File(
        '../private-media/extras/StarBridge.Flutter/${item.imageAsset}',
      ),
  };
  @override
  Future<ByteData> load(String key) {
    final file = files[key];
    if (file != null && file.existsSync()) {
      return Future.value(ByteData.sublistView(file.readAsBytesSync()));
    }
    return rootBundle.load(key);
  }
}

Future<BuildContext> mountPicker(
  WidgetTester t, {
  Size size = previewSize,
  AppearanceMode mode = AppearanceMode.dark,
  Locale locale = zh,
  Widget body = const SizedBox(key: origin),
  bool pictures = false,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.reset);
  final bundle = pictures ? _PreviewBundle() : rootBundle;
  await t.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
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
      builder: (_, child) => DefaultAssetBundle(
        bundle: bundle,
        child: RepaintBoundary(key: boundary, child: child),
      ),
      home: Scaffold(body: body),
    ),
  );
  await t.pumpAndSettle();
  return t.element(find.byType(Scaffold).first);
}

Future<({Future<List<String>?> result})> openShips(
  WidgetTester t, {
  List<String> selected = const [],
  int capacity = 4,
  Size size = previewSize,
  AppearanceMode mode = AppearanceMode.dark,
  Locale locale = zh,
  bool pictures = false,
  bool available = true,
  List<PersonalProfileShipSummary> retained = const [],
}) async {
  final context = await mountPicker(
    t,
    size: size,
    mode: mode,
    locale: locale,
    pictures: pictures,
  );
  if (!context.mounted) fail('Missing picker host');
  final result = showStarBridgeDialog<List<String>>(
    context,
    builder: (_) => ProfileFavoriteDialog(
      local: PersonalProfileLocalView(
        choices: available ? fleet : [],
        favoriteShipIds: selected,
        retainedChoices: retained,
        hangarAvailable: available,
        remoteAvailable: false,
      ),
      selected: selected,
      capacity: capacity,
      reserved: const {'gladius'},
    ),
  );
  await t.pumpAndSettle();
  return (result: result);
}

Finder keyed(String key) => find.byKey(Key(key));
Finder favorite(String suffix) => keyed('profile-favorite-$suffix');
Finder slot(int index) => favorite('slot-$index');
Finder achievement(String suffix) =>
    keyed('profile-achievement-picker-$suffix');
Finder medal(String id) => keyed('profile-achievement-pick-$id');

Future<void> tap(WidgetTester t, Finder target) async {
  expect(target.hitTestable(), findsOneWidget);
  await t.tap(target);
  await t.pumpAndSettle();
}

Future<TestGesture> carry(
  WidgetTester t,
  Finder source,
  Finder target, {
  Offset offset = Offset.zero,
}) async {
  final start = t.getCenter(source);
  final end = t.getCenter(target) + offset;
  final gesture = await t.startGesture(start, kind: PointerDeviceKind.mouse);
  await gesture.moveTo(Offset.lerp(start, end, .35)!);
  await t.pump();
  await gesture.moveTo(end);
  await t.pump();
  return gesture;
}

Future<void> drop(WidgetTester t, TestGesture gesture) async {
  await gesture.up();
  await gesture.removePointer();
  await t.pumpAndSettle();
}

Future<void> capturePicker(WidgetTester t, String name) async {
  if (!visualEnabled) return;
  // Allow real-time decoding of the exact ResizeImage sizes used by the cards.
  for (var i = 0; i < 3; i++) {
    await t.pump();
    final images = t.widgetList<Image>(find.byType(Image)).toList();
    final context = t.element(find.byKey(boundary));
    await t.runAsync(
      () => Future.wait([
        for (final image in images)
          precacheImage(image.image, context, onError: (_, _) {}),
      ]),
    );
  }
  await t.pump(const Duration(milliseconds: 60));
  expect(t.takeException(), isNull);
  final surface = t.renderObject<RenderRepaintBoundary>(find.byKey(boundary));
  await t.runAsync(() async {
    final image = await surface.toImage();
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('$visualRoot/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

Future<void> revealLastRow(WidgetTester t) async {
  final scroll = find
      .descendant(of: find.byType(GridView), matching: find.byType(Scrollable))
      .first;
  final position = t.state<ScrollableState>(scroll).position;
  position.jumpTo(position.maxScrollExtent);
  await t.pumpAndSettle();
}
