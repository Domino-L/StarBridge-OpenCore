
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_port.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_presentation.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_wall_card.dart';

import '../friends/social_layout_test.dart' show loadFonts;

// The wall sizes every cell from a formula and never measures the cards, so the
// formula has to hold the real text with the real fonts.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  for (final locale in const [Locale('zh', 'CN'), Locale('en')]) {
    for (final compact in [false, true]) {
      for (final scale in [1.0, 1.25, 1.5]) {
        testWidgets(
          'wall card fits its cell: $locale compact=$compact text=$scale',
          (tester) async {
            tester.view.devicePixelRatio = 1;
            tester.view.physicalSize = const Size(1280, 620);
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);
            const ship = LocalHangarShip(
              id: 'catalog-m60',
              title: 'M60',
              cn: '起源 M60 截击机',
              manufacturer: 'Origin Jumpworks',
              catalogId: 'catalog-m60',
              category: 'combat',
              sizeClass: 'small',
              deliveryStatus: 'flyable',
              priceUsd: 110,
            );
            for (final width in <double>[210, 233.5, 320]) {
              await tester.pumpWidget(
                MaterialApp(
                  locale: locale,
                  supportedLocales: [locale],
                  localizationsDelegates: const [
                    AppStringsDelegate(),
                    GlobalMaterialLocalizations.delegate,
                    GlobalWidgetsLocalizations.delegate,
                    GlobalCupertinoLocalizations.delegate,
                  ],
                  theme: buildStarBridgeTheme(
                    FutureRestraintStyle.resolve(AppearanceMode.dark),
                    locale,
                  ),
                  home: Scaffold(
                    body: Builder(
                      builder: (context) => MediaQuery(
                        data: MediaQuery.of(context)
                            .copyWith(textScaler: TextScaler.linear(scale)),
                        child: Builder(
                          builder: (context) {
                            final m = LocalHangarWallMetrics.of(
                              context,
                              width: width,
                              compact: compact,
                            );
                            return Center(
                              child: SizedBox(
                                width: m.cellWidth,
                                height: m.extent,
                                child: LocalHangarWallCard(
                                  item: const LocalHangarPresentation(
                                    ship: ship,
                                    category: 'combat',
                                    sizeClass: 'small',
                                    deliveryStatus: 'flyable',
                                    priceUsd: 110,
                                    catalogId: 'catalog-m60',
                                  ),
                                  metrics: m,
                                  showMaker: true,
                                  markOnImage: false,
                                  instanceIndex: 1,
                                  instanceCount: 1,
                                  former: false,
                                  cacheKey: 'fit',
                                  onOpen: () {},
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              );
              await tester.pump();
              expect(tester.takeException(), isNull, reason: 'width $width');
            }
          },
        );
      }
    }
  }
}
