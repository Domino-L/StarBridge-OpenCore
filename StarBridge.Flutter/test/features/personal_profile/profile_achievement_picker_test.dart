import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/achievements/achievement_art.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_port.dart';
import 'package:starbridge_flutter/features/achievements/achievement_hall_object.dart';
import 'package:starbridge_flutter/features/achievements/achievement_points.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_achievement_showcase.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_showcases.dart';

import '../friends/social_layout_test.dart' show chatVisualFile, loadFonts;
import 'profile_picker_test_support.dart' show carry, drop;

const _limit = PersonalProfileShowcases.maximumAchievements;
const _first = 'first-entry';
const _contract = 'contract-first';
const _boundary = Key('picker-capture');
bool get _captureEnabled =>
    (Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'] ?? '').isNotEmpty;

Finder _control(String suffix) =>
    find.byKey(Key('profile-achievement-picker-$suffix'));
Finder _tile(String id) => find.byKey(Key('profile-achievement-pick-$id'));
Finder _number(String id, int order) =>
    find.descendant(of: _tile(id), matching: find.text('$order'));

/// The open-source export has no achievement card art. Any asset the bundle
/// cannot serve under assets/achievements/ is answered with a solid-colour PNG
/// made here, so these tests check picker behaviour, not the private pictures.
class _FallbackArtBundle extends PlatformAssetBundle {
  static final _png = _solidPng(8, 8, 0x3A, 0x6E, 0x9E);

  @override
  Future<ByteData> load(String key) async {
    try {
      return await super.load(key);
    } catch (_) {
      if (!key.startsWith('assets/achievements/')) rethrow;
      return ByteData.sublistView(_png);
    }
  }

  @override
  Future<ui.ImmutableBuffer> loadBuffer(String key) async {
    try {
      return await super.loadBuffer(key);
    } catch (_) {
      if (!key.startsWith('assets/achievements/')) rethrow;
      return ui.ImmutableBuffer.fromUint8List(_png);
    }
  }
}

final _fallbackArt = _FallbackArtBundle();

Uint8List _solidPng(int width, int height, int r, int g, int b) {
  final raw = BytesBuilder();
  for (var y = 0; y < height; y++) {
    raw.addByte(0);
    for (var x = 0; x < width; x++) {
      raw.add([r, g, b]);
    }
  }
  final out = BytesBuilder()..add([137, 80, 78, 71, 13, 10, 26, 10]);
  void chunk(String type, List<int> data) {
    final body = [...ascii.encode(type), ...data];
    out
      ..add(_u32(data.length))
      ..add(body)
      ..add(_u32(_crc32(body)));
  }

  chunk('IHDR', [..._u32(width), ..._u32(height), 8, 2, 0, 0, 0]);
  chunk('IDAT', zlib.encode(raw.takeBytes()));
  chunk('IEND', const []);
  return out.takeBytes();
}

List<int> _u32(int v) => [v >> 24 & 255, v >> 16 & 255, v >> 8 & 255, v & 255];

int _crc32(List<int> bytes) {
  var crc = 0xFFFFFFFF;
  for (final byte in bytes) {
    crc ^= byte;
    for (var i = 0; i < 8; i++) {
      crc = crc & 1 == 1 ? (crc >> 1) ^ 0xEDB88320 : crc >> 1;
    }
  }
  return crc ^ 0xFFFFFFFF;
}

String _slotId(WidgetTester tester, int index) => tester
    .widget<AchievementArt>(
      find.descendant(
        of: _control('slot-$index'),
        matching: find.byType(AchievementArt),
      ),
    )
    .definition
    .id;

Future<void> _tap(WidgetTester tester, Finder target) async {
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<({Future<List<String>?> result})> _open(
  WidgetTester tester, {
  List<String> earned = const [_first, _contract, 'journey-lorville'],
  List<String> selected = const [],
  Locale locale = const Locale('zh', 'CN'),
  AppearanceMode mode = AppearanceMode.dark,
  Size size = const Size(1200, 800),
  ValueChanged<String>? onNavigate,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  const origin = Key('profile-origin');
  await tester.pumpWidget(
    MaterialApp(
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
        bundle: _fallbackArt,
        child: RepaintBoundary(key: _boundary, child: child),
      ),
      home: Scaffold(
        body: Actions(
          actions: {
            if (onNavigate != null)
              OpenDestinationIntent: CallbackAction<OpenDestinationIntent>(
                onInvoke: (intent) {
                  onNavigate(intent.route);
                  return null;
                },
              ),
          },
          child: const SizedBox(key: origin),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final context = tester.element(find.byKey(origin));
  if (_captureEnabled && earned.isNotEmpty) {
    // Image decoding uses real time. Finish before capturing the grid.
    await tester.runAsync(
      () => Future.wait([
        for (final d in achievementCatalog.where(
          (d) => earned.contains(d.id),
        )) ...[
          precacheImage(AssetImage(d.earnedAsset), context),
          if (d.earnedDetailAsset case final detail?)
            precacheImage(AssetImage(detail), context),
        ],
      ]),
    );
  }
  if (!context.mounted) {
    fail('Profile was disposed before opening the picker');
  }
  final result = showProfileAchievementPicker(
    context,
    collection: AchievementCollection(
      generation: 1,
      status: AchievementCollectionStatus.ready,
      catalog: achievementCatalog,
      earnedAt: {
        for (var i = 0; i < earned.length; i++)
          earned[i]: DateTime(2026, 11, 15).subtract(Duration(days: i)),
      },
    ),
    selected: selected,
  );
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('profile-achievement-picker')), findsOneWidget);
  return (result: result);
}

Future<void> _capture(WidgetTester tester, String name) async {
  if (!_captureEnabled) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_boundary),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = chatVisualFile('picker-$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

void main() {
  setUpAll(() async {
    await loadFonts();
    // flutter_tester does not discover the Windows zh-TW system fallback.
    if (!Platform.isWindows) return;
    final loader = FontLoader(
      FutureRestraintStyle.typography.traditionalChineseFamily,
    );
    for (final name in ['msjh.ttc', 'msjhbd.ttc']) {
      final font = File('C:/Windows/Fonts/$name');
      if (await font.exists()) {
        loader.addFont(font.readAsBytes().then(ByteData.sublistView));
      }
    }
    await loader.load();
  });
  final all = [for (final d in achievementCatalog) d.id];

  for (final mode in [AppearanceMode.light, AppearanceMode.dark]) {
    testWidgets('tier word wears its tier colour in $mode (D920)', (
      tester,
    ) async {
      await _open(tester, mode: mode);
      final definition = achievementCatalog.firstWhere((d) => d.id == _first);
      final finish = AchievementHallObject.finishFor(
        achievementQuality(definition),
      );
      final rich = tester.widget<Text>(
        find.byKey(const Key('profile-achievement-pick-tier-$_first')),
      );
      final tier = (rich.textSpan! as TextSpan).children!.first as TextSpan;
      expect(
        tier.style!.color,
        mode == AppearanceMode.light ? finish.ink : finish.frame,
      );
    });
  }

  testWidgets('earned contract totals can be selected for the showcase', (
    tester,
  ) async {
    const ids = [
      'contract-total-10',
      'contract-total-50',
      'contract-total-100',
      'contract-total-500',
    ];
    final dialog = await _open(tester, earned: ids);
    for (final id in ids) {
      expect(_tile(id), findsOneWidget);
    }
    await _tap(tester, _tile(ids.last));
    expect(_slotId(tester, 0), ids.last);
    await _tap(tester, _control('apply'));
    expect(await dialog.result, [ids.last]);
  });

  testWidgets('recent earned tiles keep their slots until removed', (
    tester,
  ) async {
    final dialog = await _open(tester, earned: [_contract, _first]);
    expect(
      tester.getTopLeft(_tile(_contract)).dx,
      lessThan(tester.getTopLeft(_tile(_first)).dx),
    );
    expect(_tile('journey-lorville'), findsNothing);
    final date = MaterialLocalizations.of(tester.element(_tile(_contract)))
        .formatShortMonthDay(DateTime(2026, 11, 15));
    expect(
      find.descendant(
        of: _tile(_contract),
        matching: find.textContaining(date),
      ),
      findsOneWidget,
    );
    expect(find.text('0 / $_limit'), findsOneWidget);
    await _tap(tester, _tile(_first));
    expect(_number(_first, 1), findsOneWidget);
    await _tap(tester, _tile(_contract));
    expect(_number(_contract, 2), findsOneWidget);
    await _tap(tester, _tile(_first));
    expect(_number(_first, 1), findsOneWidget);
    await _tap(tester, _control('slot-0'));
    await _tap(tester, _control('slot-remove-0'));
    expect(_number(_first, 1), findsNothing);
    expect(_number(_contract, 2), findsOneWidget);
    expect(find.text('保存时会按顺序往前排'), findsOneWidget);
    await tester.dragFrom(
      tester.getCenter(_control('slot-1')),
      const Offset(-360, 0),
    );
    await tester.pumpAndSettle();
    expect(find.text('0 / $_limit'), findsOneWidget);
    expect(find.text('保存时会按顺序往前排'), findsNothing);
    await _tap(tester, _control('apply'));
    expect(await dialog.result, isEmpty);
  });

  testWidgets(
    'removing from preview leaves a gap until save returns immutable order',
    (tester) async {
      final dialog = await _open(tester, earned: all);
      await _tap(tester, _tile(_contract));
      await _tap(tester, _tile('contract-tsg-lead'));
      await _tap(tester, _tile(_first));
      expect(_slotId(tester, 0), _contract);
      await _tap(tester, _control('slot-1'));
      await _tap(tester, _control('slot-remove-1'));
      expect(_slotId(tester, 2), _first);
      expect(_number(_first, 3), findsOneWidget);
      expect(find.text('2 / $_limit'), findsOneWidget);
      expect(find.text('保存时会按顺序往前排'), findsOneWidget);
      await _capture(tester, 'ordered');
      await _tap(tester, _control('apply'));
      final saved = await dialog.result;
      expect(saved, [_contract, _first]);
      expect(() => saved!.add('another'), throwsUnsupportedError);
    },
  );

  testWidgets(
    'drag highlights slot five and save returns only slots 1, 2 and 5',
    (tester) async {
      const third = 'journey-lorville';
      final dialog = await _open(tester, selected: [_contract, _first]);
      final drag = await carry(tester, _tile(third), _control('slot-4'));
      expect(_control('target-4'), findsOneWidget);
      expect(_control('target-2'), findsNothing);
      await drop(tester, drag);
      for (final i in [2, 3]) {
        expect(
          find.descendant(
            of: _control('slot-$i'),
            matching: find.text('${i + 1}'),
          ),
          findsOneWidget,
        );
      }
      expect(_slotId(tester, 4), third);
      expect(find.text('3 / $_limit'), findsOneWidget);
      await _tap(tester, _control('apply'));
      final saved = await dialog.result;
      expect(saved, [_contract, _first, third]);
      expect(() => saved!.clear(), throwsUnsupportedError);
    },
  );

  for (final (locale, message) in [
    (const Locale('zh', 'CN'), '保存时会按顺序往前排'),
    (const Locale('zh', 'TW'), '儲存時會按順序往前排'),
    (const Locale('en', 'US'), 'Gaps close when you save.'),
  ]) {
    testWidgets('empty hero stays empty until saving in $locale', (
      tester,
    ) async {
      final dialog = await _open(
        tester,
        locale: locale,
        selected: [_first, _contract, 'journey-lorville'],
      );
      expect(find.text(message), findsNothing);
      final hero = _control('slot-0');
      await _tap(tester, hero);
      await _tap(tester, _control('slot-remove-0'));
      expect(
        find.descendant(of: hero, matching: find.byType(AchievementArt)),
        findsNothing,
      );
      expect(
        find.descendant(of: hero, matching: find.text('1')),
        findsOneWidget,
      );
      expect(_slotId(tester, 1), _contract);
      expect(find.text(message), findsOneWidget);
      expect(
        tester.getTopLeft(find.text(message)).dy,
        greaterThan(tester.getBottomLeft(hero).dy),
      );
      await _tap(tester, _control('apply'));
      expect(await dialog.result, [_contract, 'journey-lorville']);
    });
  }

  testWidgets(
    'legacy series resolves to highest earned level and deduplicates',
    (tester) async {
      final dialog = await _open(
        tester,
        earned: ['hangar-home-1', 'hangar-home-3', _first],
        selected: [
          'hangar-home',
          'hangar-home-3',
          'hangar-home-2',
          'hangar-home-1',
        ],
      );
      expect(_slotId(tester, 0), 'hangar-home-3');
      expect(_number('hangar-home-3', 1), findsOneWidget);
      await _tap(tester, _control('apply'));
      expect(await dialog.result, ['hangar-home-3', 'hangar-home-1']);
    },
  );

  testWidgets('search and groups intersect without clearing hidden picks', (
    tester,
  ) async {
    final dialog = await _open(tester);
    await _tap(tester, _tile(_first));
    await _tap(tester, _control('group-contract'));
    expect(_tile(_first), findsNothing);
    expect(_tile(_contract), findsOneWidget);
    await tester.enterText(_control('search'), '  初入  ');
    await tester.pumpAndSettle();
    expect(find.text('没有找到“初入”'), findsOneWidget);
    expect(find.text('换个关键词，或者选“全部”。'), findsOneWidget);
    await _capture(tester, 'no-match');
    expect(_slotId(tester, 0), _first);
    await _tap(tester, _control('group-all'));
    expect(_number(_first, 1), findsOneWidget);
    expect(_tile(_contract), findsNothing);
    await _tap(tester, _control('cancel'));
    expect(await dialog.result, isNull);
  });

  for (final locale in [const Locale('zh', 'TW'), const Locale('en', 'US')]) {
    testWidgets('search uses the localized display name in $locale', (
      tester,
    ) async {
      await _open(tester, locale: locale);
      final name = AppStrings.resolve(locale)
          .text('achievements.contractFirst.name');
      expect(find.text(name), findsOneWidget);
      await tester.enterText(_control('search'), name.toUpperCase());
      await tester.pumpAndSettle();
      expect(_tile(_contract), findsOneWidget);
      expect(_tile(_first), findsNothing);
      await _tap(tester, _control('cancel'));
    });
  }

  testWidgets('empty collection offers navigation through the original shell', (
    tester,
  ) async {
    String? route;
    final dialog = await _open(
      tester,
      earned: [],
      onNavigate: (value) => route = value,
    );
    expect(find.text('还没有获得成就'), findsOneWidget);
    expect(_control('search'), findsNothing);
    await _capture(tester, 'empty');
    await _tap(tester, find.text('打开成就页'));
    expect(route, '/achievements');
    expect(await dialog.result, isNull);
  });

  testWidgets('no navigation button without a shell action', (tester) async {
    await _open(tester, earned: []);
    expect(find.text('获得第一个成就后，就能把它摆进展柜。'), findsOneWidget);
    expect(find.text('打开成就页'), findsNothing);
    await _tap(tester, _control('cancel'));
  });

  for (final mode in AppearanceMode.values) {
    for (final locale in AppStrings.supportedLocales) {
      testWidgets('800x600 $mode $locale keeps full state and actions usable', (
        tester,
      ) async {
        final selected = all.skip(1).take(_limit).toList();
        final dialog = await _open(
          tester,
          mode: mode,
          locale: locale,
          size: const Size(800, 600),
          earned: all,
          selected: selected,
        );
        final hint = find.text(
          AppStrings.resolve(locale).text('profile.achievements.full'),
        );
        expect(hint, findsOneWidget);
        expect(tester.widget<InkWell>(_tile(_first)).onTap, isNull);
        await tester.tap(_tile(_first));
        await tester.pumpAndSettle();
        expect(_number(_first, 1), findsNothing);
        expect(_slotId(tester, 0), selected.first);
        expect(_control('cancel').hitTestable(), findsOneWidget);
        expect(_control('apply').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _capture(tester, 'full-${mode.name}-$locale');
        await _tap(tester, _control('slot-${_limit - 1}'));
        await _tap(tester, _control('slot-remove-${_limit - 1}'));
        expect(hint, findsNothing);
        await _tap(tester, _tile(_first));
        expect(_number(_first, _limit), findsOneWidget);
        expect(hint, findsOneWidget);
        await _tap(tester, _control('apply'));
        expect(await dialog.result, [...selected.take(_limit - 1), _first]);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
