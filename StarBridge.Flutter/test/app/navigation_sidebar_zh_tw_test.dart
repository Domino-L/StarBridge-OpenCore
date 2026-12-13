import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/shell/navigation_sidebar_preference.dart';
import 'package:starbridge_flutter/app/shell/shell_layout_mode.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_collapse_button.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';

/// D636：繁体侧栏按钮文字和语义标签跟随收起、展开状态。
void main() {
  testWidgets('繁體：側欄按鈕顯示繁體文字，不露鍵名', (tester) async {
    const locale = Locale('zh', 'TW');
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 720);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        supportedLocales: AppStrings.supportedLocales,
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
        home: Material(
          child: NavigationSidebarPreferenceScope(
            preference: NavigationSidebarPreference(null),
            child: ShellNavigationLayout(
              builder: (context, mode) => Column(
                children: [
                  NavigationSidebarControls(
                    iconsOnly: mode == ShellLayoutMode.iconOnly,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    String label() => tester
        .widget<SuitePressable>(find.byKey(const Key('navigation-collapse')))
        .semanticLabel!;
    expect(label(), '收合側欄');
    expect(find.text('收合側欄'), findsOneWidget);

    await tester.tap(find.byKey(const Key('navigation-collapse')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(label(), '展開側欄');
    expect(find.text('收合側欄'), findsNothing);
    expect(find.text('展開側欄'), findsNothing);

    expect(find.textContaining('navigation.'), findsNothing);
    expect(find.textContaining('settings.'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
