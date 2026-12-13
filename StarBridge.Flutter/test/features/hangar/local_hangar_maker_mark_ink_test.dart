// D301 (user 11-26 "都调"): marks anchored to a corner sit on their ink, and
// wordmarks that size balancing left small show one step larger on the wall.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_manufacturers.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_page.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_port.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_wall_card.dart';

class _Port implements LocalHangarPort {
  _Port(this.snapshot);
  final LocalHangarSnapshot snapshot;
  @override
  Future<LocalHangarSnapshot> read() async => snapshot;
  @override
  Future<LocalHangarSnapshot> save(
    String operationId,
    int expectedRevision, {
    bool confirmEmpty = false,
  }) async => snapshot;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _themed(Widget child) => MaterialApp(
  locale: const Locale('zh', 'CN'),
  supportedLocales: AppStrings.supportedLocales,
  localizationsDelegates: const [
    AppStringsDelegate(),
    ...GlobalMaterialLocalizations.delegates,
  ],
  theme: buildStarBridgeTheme(
    FutureRestraintStyle.resolve(AppearanceMode.light),
    const Locale('zh', 'CN'),
  ),
  home: Scaffold(body: child),
);

void main() {
  tearDown(() => LocalHangarMakerLogos.instance.debugUse(const {}));

  test('the wide set is the wordmarks size balancing left small', () {
    expect(
      {
        for (final maker in LocalHangarManufacturers.all)
          if (maker.wideMark) maker.key,
      },
      {'argo', 'drake', 'mirai', 'misc', 'rsi', 'tumbril'},
    );
  });

  // The table must follow the files; the private bundle carries them, public
  // source does not, so the check runs only where they are present.
  testWidgets('markGap matches the band below each private mark', (
    tester,
  ) async {
    final dir = Directory('../StarBridge.Desktop/Data/ManufacturerLogos');
    if (!dir.existsSync()) return;
    await tester.runAsync(() async {
      for (final maker in LocalHangarManufacturers.all.where((m) => m.logo)) {
        final file = File('${dir.path}/catalog-maker-${maker.key}-mono.png');
        if (!file.existsSync()) continue;
        final codec = await ui.instantiateImageCodec(file.readAsBytesSync());
        final image = (await codec.getNextFrame()).image;
        final rgba = (await image.toByteData())!;
        var lowest = -1;
        for (var y = image.height - 1; y >= 0 && lowest < 0; y--) {
          for (var x = 0; x < image.width; x++) {
            if (rgba.getUint8((y * image.width + x) * 4 + 3) > 16) {
              lowest = y;
              break;
            }
          }
        }
        final rows = image.height - 1 - lowest;
        expect(
          (maker.markGap * image.height - rows).abs(),
          lessThanOrEqualTo(1),
          reason: maker.key,
        );
        image.dispose();
      }
    });
  });

  testWidgets('a corner mark moves down by its gap; a centred one does not', (
    tester,
  ) async {
    final argo = LocalHangarManufacturers.find('Argo Astronautics')!;
    LocalHangarMakerLogos.instance.debugUse({
      LocalHangarMakerLogos.asset(argo.key),
    });
    await tester.pumpWidget(
      _themed(
        Row(
          children: [
            LocalHangarMakerMark(
              key: const Key('corner'),
              maker: argo,
              height: 42,
              maxWidth: 210,
              onArt: true,
              inkBottom: true,
            ),
            LocalHangarMakerMark(
              key: const Key('inline'),
              maker: argo,
              height: 28,
              maxWidth: 74,
              onArt: true,
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    final shift = tester.widget<FractionalTranslation>(
      find.descendant(
        of: find.byKey(const Key('corner')),
        matching: find.byType(FractionalTranslation),
      ),
    );
    expect(shift.translation, Offset(0, argo.markGap));
    expect(
      find.descendant(
        of: find.byKey(const Key('inline')),
        matching: find.byType(FractionalTranslation),
      ),
      findsNothing,
    );
  });

  testWidgets('the wall card shows a wide wordmark one step larger', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    LocalHangarMakerLogos.instance.debugUse({
      for (final key in ['argo', 'anvil']) LocalHangarMakerLogos.asset(key),
    });
    await tester.pumpWidget(
      _themed(
        LocalHangarPage(
          port: _Port(
            const LocalHangarSnapshot(
              revision: 1,
              ships: [
                LocalHangarShip(
                  id: 'mole',
                  title: 'MOLE',
                  manufacturer: 'Argo Astronautics',
                  size: 'medium',
                ),
                LocalHangarShip(
                  id: 'carrack',
                  title: 'Carrack',
                  manufacturer: 'Anvil Aerospace',
                  size: 'medium',
                ),
              ],
            ),
          ),
          onRead: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    final marks = tester
        .widgetList<LocalHangarMakerMark>(find.byType(LocalHangarMakerMark))
        .where((mark) => mark.onArt && mark.inkBottom)
        .toList();
    final byMaker = {for (final mark in marks) mark.maker!.key: mark};
    expect(byMaker['argo']!.height, 28);
    expect(byMaker['argo']!.maxWidth, 88);
    expect(byMaker['anvil']!.height, 22);
    expect(byMaker['anvil']!.maxWidth, 70);
  });
}
