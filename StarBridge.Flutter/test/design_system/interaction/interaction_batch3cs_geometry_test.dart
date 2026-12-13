import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';
import 'package:starbridge_flutter/app/legal/cig_fankit_notice.dart';
import 'package:starbridge_flutter/design_system/icons/icon_semantic.dart';
import 'package:starbridge_flutter/design_system/icons/starbridge_icon.dart';

import '../../features/friends/social_layout_test.dart' show loadFonts;
import 'interaction_batch3i_test.dart' show scopedApp;

Future<void> checkGeometry(
  WidgetTester t,
  InteractionSuite suite, {
  Locale locale = const Locale('zh', 'CN'),
  double scale = 2,
  double width = 160,
  TextDirection direction = TextDirection.ltr,
}) async {
  await t.pumpWidget(
    scopedApp(
      Builder(
        builder: (context) => Localizations.override(
          context: context,
          locale: locale,
          child: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: Directionality(
                textDirection: direction,
                child: Center(
                  child: SizedBox(
                    width: width,
                    child: const Align(
                      alignment: Alignment.centerLeft,
                      child: CigFankitNoticeButton(key: Key('geometry')),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      suite,
    ),
  );
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);

  final control = find.byKey(const Key('geometry'));
  final text = find.descendant(of: control, matching: find.byType(Text));
  final icon = find.descendant(
    of: control,
    matching: find.byType(StarBridgeIcon),
  );
  expect(text, findsOneWidget);
  expect(icon, findsOneWidget);

  final buttonRect = t.getRect(control);
  final textRect = t.getRect(text);
  final iconRect = t.getRect(icon);
  expect(buttonRect.width, lessThanOrEqualTo(width));
  expect(buttonRect.expandToInclude(textRect), buttonRect);
  expect(buttonRect.expandToInclude(iconRect), buttonRect);
  if (direction == TextDirection.rtl) {
    expect(iconRect.left, greaterThanOrEqualTo(textRect.right));
  } else {
    expect(iconRect.right, lessThanOrEqualTo(textRect.left));
  }
  await t.pumpWidget(const SizedBox());
}

void main() {
  setUpAll(loadFonts);
  for (final suite in InteractionSuite.values) {
    for (final locale in [
      const Locale('zh', 'CN'),
      const Locale('zh', 'TW'),
      const Locale('en', 'US'),
    ]) {
      for (final scale in [1.0, 2.0]) {
        for (final width in [160.0, 360.0]) {
          testWidgets(
            'notice geometry $suite $locale text=$scale width=$width',
            (t) async {
              await checkGeometry(
                t,
                suite,
                locale: locale,
                scale: scale,
                width: width,
              );
            },
          );
        }
      }
    }
    testWidgets('notice geometry $suite RTL places icon on the right', (
      t,
    ) async {
      await checkGeometry(t, suite, direction: TextDirection.rtl);
    });
    testWidgets('notice $suite close retains original native hit geometry', (
      t,
    ) async {
      await t.pumpWidget(
        scopedApp(
          Center(
            child: IconButton(
              key: const Key('native-close'),
              onPressed: () {},
              icon: const StarBridgeIcon(StarBridgeIconSemantic.windowClose),
            ),
          ),
          suite,
        ),
      );
      await t.pumpAndSettle();
      final expected = t.getSize(find.byKey(const Key('native-close')));
      await t.pumpWidget(
        scopedApp(
          const Center(child: CigFankitNoticeButton(key: Key('open'))),
          suite,
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('open')));
      await t.pumpAndSettle();
      expect(
        t.getSize(find.byKey(const Key('cig-fankit-notice-close'))),
        expected,
      );
      await t.pumpWidget(const SizedBox());
    });
  }
}
