import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/legal/cig_fankit_notice.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';

void main() {
  test('required CIG Fankit notice is bundled without rewriting', () {
    final noticeFile = File('assets/legal/CIG-FANKIT-NOTICE.txt');
    expect(noticeFile.existsSync(), isTrue);
    final normalizedNotice = noticeFile.readAsStringSync().replaceAll(
      RegExp(r'\s+'),
      ' ',
    );
    expect(normalizedNotice, contains(CigFankitLegalNotice.requiredEnglish));

    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('assets/legal/'));
  });

  for (final (locale, watermark, treatment, source, owners) in const [
    (
      Locale('zh', 'CN'),
      '商标水印',
      '单色处理',
      '这 18 家厂商的标志均取自 RSI 官网公开活动页，经过单色处理，均不在 Fan Kit 素材包内',
      '商标归各自权利人',
    ),
    (
      Locale('zh', 'TW'),
      '商標浮水印',
      '單色處理',
      '這 18 家廠商的標誌均取自 RSI 官網公開活動頁，經過單色處理，均不在 Fan Kit 素材包內',
      '商標歸各自權利人',
    ),
    (
      Locale('en'),
      'trademark watermarks',
      'rendered in monochrome',
      'All 18 marks come from a public event page on the official RSI website and are rendered in monochrome. They are outside the Fan Kit.',
      'Trademarks belong to their respective owners',
    ),
  ]) {
    testWidgets(
      'notice discloses maker mark treatment and sources in $locale',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            locale: locale,
            theme: buildStarBridgeTheme(
              FutureRestraintStyle.resolve(AppearanceMode.dark),
              locale,
            ),
            supportedLocales: [locale],
            localizationsDelegates: const [
              AppStringsDelegate(),
              ...GlobalMaterialLocalizations.delegates,
            ],
            home: const Scaffold(
              body: SingleChildScrollView(child: CigFankitNoticeContent()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final treatmentText = tester.widget<Text>(
          find.textContaining(watermark),
        );
        expect(treatmentText.data, contains(treatment));
        final sourceText = tester.widget<Text>(find.textContaining(source));
        expect(sourceText.data, contains(owners));
      },
    );
  }
}
