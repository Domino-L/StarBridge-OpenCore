import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/features/tools/key_bindings_page.dart';
import 'package:starbridge_flutter/features/tools/key_bindings_port.dart';

import '../friends/social_layout_test.dart' show loadFonts;

final class _Port implements KeyBindingsPort {
  @override
  Future<void> saveView(KeyBindingsView view) async {}
  @override
  Future<KeyBindingsSnapshot> read(
    String channel,
    String language, {
    String? localization,
  }) async => KeyBindingsSnapshot(state: 'notInstalled', channel: channel);
}

void main() {
  setUpAll(loadFonts);

  // 816 is the narrowest page: a 1040 px window with the 224 px sidebar.
  // At 740 the label moves above its choices.
  for (final locale in const [
    Locale('zh', 'CN'),
    Locale('zh', 'TW'),
    Locale('en'),
  ]) {
    for (final width in const [740.0, 816.0]) {
      testWidgets('every key bindings choice shows at $width ($locale)', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            locale: locale,
            supportedLocales: AppStrings.supportedLocales,
            localizationsDelegates: const [
              AppStringsDelegate(),
              ...GlobalMaterialLocalizations.delegates,
            ],
            theme: buildStarBridgeTheme(
              FutureRestraintStyle.resolve(AppearanceMode.dark),
              locale,
            ),
            home: Scaffold(body: KeyBindingsPage(port: _Port())),
          ),
        );
        await tester.pumpAndSettle();
        for (final id in const ['layer', 'size']) {
          final row = find.byKey(Key('key-bindings-$id'));
          final scroll = tester.state<ScrollableState>(
            find.descendant(of: row, matching: find.byType(Scrollable)).first,
          );
          expect(scroll.position.maxScrollExtent, 0, reason: id);
          expect(tester.getRect(row).right, lessThanOrEqualTo(width - 20));
        }
        if (locale.languageCode == 'en') {
          expect(find.bySemanticsLabel('75%, about 84 keys'), findsOneWidget);
        }
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
