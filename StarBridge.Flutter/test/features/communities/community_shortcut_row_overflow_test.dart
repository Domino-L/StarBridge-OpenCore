import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/communities/community_directory_models.dart';
import 'package:starbridge_flutter/features/communities/community_shortcut_row.dart';

/// 12-06 red-white stripe report: a joined-organization row must never
/// overflow, collapsed or open, whatever the name, status or unread count.
/// A RenderFlex overflow is reported as a test failure, so every pump below
/// would fail on one.
void main() {
  const names = [
    'A',
    '星海舰桥',
    '星海舰桥星海舰桥星海舰桥星海舰桥官方主舰队',
    'Harbor Interstellar Special Operations and Logistics Group',
  ];
  // Sidebar host widths: below the rail, the 60 px rail, the narrow open
  // widths a host could give, and the 224 px open sidebar.
  const widths = [40.0, 48.0, 60.0, 100.0, 120.0, 168.0, 224.0];

  for (final iconOnly in [true, false]) {
    testWidgets('org row never overflows (iconOnly: $iconOnly)', (
      tester,
    ) async {
      const locale = Locale('zh', 'CN');
      for (final name in names) {
        for (final width in widths) {
          for (final (unread, muted, presence) in [
            (0, false, null),
            (9, true, (inGame: 0, online: 2)),
            (128, false, (inGame: 12, online: 340)),
          ]) {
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
                home: Scaffold(
                  body: Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: width,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: CommunityShortcutRow(
                          // A fresh row each time: Flutter reports an overflow
                          // once per render object.
                          key: ValueKey('$name $width $unread'),
                          community: CommunityCard(name: name, targetRef: 'x'),
                          iconOnly: iconOnly,
                          selected: true,
                          unread: unread,
                          muted: muted,
                          presence: presence,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pump();
            expect(
              tester.takeException(),
              isNull,
              reason: '$name at $width px, unread $unread',
            );
          }
        }
      }
    });
  }
}
