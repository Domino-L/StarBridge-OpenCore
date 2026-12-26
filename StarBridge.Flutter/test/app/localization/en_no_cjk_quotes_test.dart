import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_rally.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_rally_views.dart';
import 'package:starbridge_flutter/app/localization/app_strings_en.dart';
import 'package:starbridge_flutter/app/localization/profile_wallpaper_strings.dart';
import 'package:starbridge_flutter/app/localization/quote_title.dart';
import 'package:starbridge_flutter/platform/host/desktop_notification_port.dart';

import 'zh_tw_runtime_copy.dart';
import 'zh_tw_source_copy.dart';

final _now = DateTime.utc(2026, 12, 18, 12);

class _Rally extends OfficialFleetRallyController {
  _Rally({required this.ended, required this.member})
    : super(const UnavailableOfficialFleetRallyPort(), now: () => _now);

  final desktop = _Desktop();

  void announce() => notifyListeners();

  final bool ended;
  final bool member;

  @override
  bool get canStart => !member;

  @override
  bool get canRespond => member && !ended;

  @override
  String get fleetName => 'Test Fleet';

  @override
  late final OfficialFleetRally current = OfficialFleetRally(
    rallyId: 'a' * 32,
    text: 'Meet at New Babbage',
    minutes: 30,
    startedAt: _now.subtract(const Duration(minutes: 10)),
    expiresAt: _now.add(const Duration(minutes: 20)),
    state: ended ? 'ended' : 'active',
    coming: 6,
    cannot: 2,
    pending: 4,
  );
}

Widget _app(Locale locale, AppearanceMode mode, _Rally controller) =>
    MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: locale,
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        AppStringsDelegate(),
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: buildStarBridgeTheme(FutureRestraintStyle.resolve(mode), locale),
      home: Scaffold(
        body: Center(
          child: controller.member
              ? OfficialFleetRallyNotice(
                  controller: controller,
                  desktop: controller.desktop,
                )
              : OfficialFleetRallyStrip(controller: controller),
        ),
      ),
    );

class _Desktop implements DesktopNotificationPort {
  String? message;

  @override
  Future<bool> show(
    String title,
    String message, {
    bool test = false,
    String? ticket,
  }) async {
    this.message = message;
    return true;
  }

  @override
  Future<void> clear() async {}
}

void main() {
  const en = Locale('en', 'US');
  const cn = Locale('zh', 'CN');
  const tw = Locale('zh', 'TW');
  final corner = RegExp('[「」『』]');

  test('English catalog and feature tables have no corner quotes', () {
    final errors = <String>[];
    void check(String key, String value) {
      if (corner.hasMatch(value)) errors.add('$key = $value');
    }

    englishAppStrings.forEach(check);
    profileWallpaperCopy.forEach((key, labels) => check(key, labels.$3));
    final strings = AppStrings.resolve(en);
    for (final (key, value) in runtimeCopy(strings)) {
      check(key, value);
    }
    // Also cover private tables whose keys are only available in source.
    traditionalSourceCopy(
      english: check,
      visit: (path, name, data) {
        for (final (key, value) in lookupCopy(strings, path, name, data)) {
          check(key, value);
        }
      },
    );
    expect(errors, isEmpty, reason: errors.join('\n'));
  });

  test('quoteTitle uses the locale and preserves already quoted titles', () {
    expect(quoteTitle(en, 'x'), '“x”');
    expect(quoteTitle(cn, 'x'), '「x」');
    expect(quoteTitle(tw, 'x'), '「x」');
    for (final locale in [en, cn, tw]) {
      for (final title in ['「x」', '“x”']) {
        expect(quoteTitle(locale, title), title);
      }
    }
  });

  for (final locale in [en, cn, tw]) {
    final expected = locale == en
        ? '“Meet at New Babbage”'
        : '「Meet at New Babbage」';
    for (final page in ['notice', 'live', 'ended']) {
      testWidgets('rally $page uses $locale quotes', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1800, 480);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final controller = _Rally(
          ended: page == 'ended',
          member: page == 'notice',
        );
        addTearDown(controller.dispose);
        await tester.pumpWidget(_app(locale, AppearanceMode.dark, controller));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 800));
        expect(find.text(expected), findsOneWidget);
        if (locale == en) expect(find.textContaining(corner), findsNothing);
        if (controller.member) {
          controller.announce();
          await tester.pump();
          expect(controller.desktop.message, startsWith('$expected · '));
          if (locale == en) {
            expect(controller.desktop.message, isNot(matches(corner)));
          }
        }
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}
