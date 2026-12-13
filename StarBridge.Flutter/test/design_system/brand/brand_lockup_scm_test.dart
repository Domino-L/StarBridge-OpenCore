import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/appearance/appearance_layers.dart';
import 'package:starbridge_flutter/design_system/appearance/appearance_scope.dart';
import 'package:starbridge_flutter/design_system/brand/brand_lockup.dart';
import 'package:starbridge_flutter/design_system/brand/brand_lockup_spec.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';

// 0.7.4 TODO 47 (user 11-21): the existing wordmarks stay as they are; only the
// official SCM wordmark is added. Wide sidebar: SCM on the left at the same
// visible height. Second width: SCM below at 0.25 body heights. Narrowest:
// star only. Wordmark074/lockup measures the visible glyphs, so these tests do
// too, with the ink boxes measured from the shipped PNGs (alpha > 8):
//   zh_hans 1850x400, ink x 40, y 34..367 (body = whole ink, 333)
//   en      1156x200, ink x 40, y 21..180 (body = capitals, top 129 rows)
//   scm      937x226, ink y 1..225
const _zh = (canvas: 400.0, left: 40.0, top: 34.0, body: 333.0);
const _en = (canvas: 200.0, left: 40.0, top: 21.0, body: 129.0);
const _scmCanvas = 226.0, _scmInkTop = 1.0, _scmInkRows = 224.0;

Future<void> _pump(
  WidgetTester tester, {
  required ScmLockupPlacement scm,
  AppearanceMode mode = AppearanceMode.dark,
  Locale locale = const Locale('zh', 'CN'),
  double width = 224,
  bool showWordmark = true,
}) async {
  await tester.pumpWidget(
    AppearanceScope(
      layers: AppearanceLayers.standard,
      child: MaterialApp(
        locale: locale,
        supportedLocales: AppStrings.supportedLocales,
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        theme: buildStarBridgeTheme(FutureRestraintStyle.resolve(mode), locale),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: Align(
                alignment: Alignment.centerLeft,
                child: BrandLockup(
                  scale: BrandLockupScale.navigationExpanded,
                  showWordmark: showWordmark,
                  scm: scm,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  // Decode the brand images for real (R2 note 5): without this the wordmark
  // box is zero wide and the geometry assertions could pass vacuously.
  await tester.runAsync(() async {
    for (final element in find.byType(Image).evaluate()) {
      await precacheImage((element.widget as Image).image, element);
    }
  });
  await tester.pumpAndSettle();
  for (final image in tester.renderObjectList<RenderImage>(find.byType(RawImage))) {
    expect(image.image, isNotNull, reason: 'every lockup image is decoded and painted');
  }
}

Image _scm(WidgetTester tester) =>
    tester.widget<Image>(find.byKey(const ValueKey('brand-lockup-scm')));

Finder _wordmark() => find.byWidgetPredicate((widget) =>
    widget is Image &&
    widget.image is AssetImage &&
    (widget.image as AssetImage).assetName.startsWith(
      'assets/brand/starbridge_wordmark_',
    ));

/// Visible SCM ink (box minus its transparent rows).
({double top, double height, double left}) _scmInk(WidgetTester tester) {
  final box = tester.getRect(find.byKey(const ValueKey('brand-lockup-scm')));
  final unit = box.height / _scmCanvas;
  return (top: box.top + _scmInkTop * unit, height: _scmInkRows * unit, left: box.left);
}

/// Visible wordmark body (glyphs for Chinese, capitals for English).
({double top, double body, double left}) _wordInk(
  WidgetTester tester,
  ({double canvas, double left, double top, double body}) ink,
) {
  final box = tester.getRect(_wordmark());
  final unit = box.height / ink.canvas;
  return (top: box.top + ink.top * unit, body: ink.body * unit, left: box.left + ink.left * unit);
}

void main() {
  testWidgets('no placement keeps the lockup exactly as before', (tester) async {
    await _pump(tester, scm: ScmLockupPlacement.none);
    expect(find.byKey(const ValueKey('brand-lockup-scm')), findsNothing);
    expect(find.byType(FittedBox), findsNothing);
    final word = tester.widget<Image>(_wordmark());
    expect(word.height, 22);
    expect(word.fit, BoxFit.contain);
  });

  testWidgets('star only when the wordmark is hidden', (tester) async {
    await _pump(tester, scm: ScmLockupPlacement.none, showWordmark: false, width: 72);
    expect(find.byKey(const ValueKey('brand-lockup-scm')), findsNothing);
    expect(_wordmark(), findsNothing);
  });

  for (final c in const [
    (locale: Locale('zh', 'CN'), asset: 'zh_hans', ink: _zh),
    (locale: Locale('en'), asset: '_en_', ink: _en),
  ]) {
    final lang = c.locale.languageCode;

    testWidgets('left: SCM matches the visible body height, 0.45 bodies apart ($lang)',
        (tester) async {
      await _pump(tester, scm: ScmLockupPlacement.left, locale: c.locale);
      expect((tester.widget<Image>(_wordmark()).image as AssetImage).assetName,
          contains(c.asset));
      final scm = _scmInk(tester);
      final word = _wordInk(tester, c.ink);
      expect(scm.height / word.body, moreOrLessEquals(1, epsilon: 0.01));
      expect(scm.top, moreOrLessEquals(word.top, epsilon: 0.3));
      final scmRight = tester.getRect(find.byKey(const ValueKey('brand-lockup-scm'))).right;
      expect((word.left - scmRight) / word.body, moreOrLessEquals(0.45, epsilon: 0.02));
      // The group fits the wide sidebar (scaled down together if needed).
      expect(tester.getRect(_wordmark()).right, lessThanOrEqualTo(224 + 0.5));
    });

    testWidgets('below: SCM is a quarter body, 0.15 under it, glyph aligned ($lang)',
        (tester) async {
      await _pump(tester, scm: ScmLockupPlacement.below, locale: c.locale, width: 168);
      expect((tester.widget<Image>(_wordmark()).image as AssetImage).assetName,
          contains(c.asset));
      final scm = _scmInk(tester);
      final word = _wordInk(tester, c.ink);
      expect(scm.left, moreOrLessEquals(word.left, epsilon: 0.3));
      expect(scm.height / word.body, moreOrLessEquals(0.25, epsilon: 0.01));
      expect((scm.top - (word.top + word.body)) / word.body,
          moreOrLessEquals(0.15, epsilon: 0.02));
      // The SCM ink stays inside the lockup's own box.
      final lockup = tester.getRect(find.byType(BrandLockup));
      expect(scm.top + scm.height, lessThanOrEqualTo(lockup.bottom + 0.5));
    });
  }

  testWidgets('SCM is only recoloured: dark and light surface tints', (tester) async {
    await _pump(tester, scm: ScmLockupPlacement.left, mode: AppearanceMode.dark);
    expect(_scm(tester).color, const Color(0xFF8B98A5));
    expect(_scm(tester).colorBlendMode, BlendMode.srcIn);
    expect((_scm(tester).image as AssetImage).assetName, 'assets/brand/scm_wordmark.png');
    await _pump(tester, scm: ScmLockupPlacement.below, mode: AppearanceMode.light, width: 168);
    expect(_scm(tester).color, const Color(0xFF5C6976));
  });
}
