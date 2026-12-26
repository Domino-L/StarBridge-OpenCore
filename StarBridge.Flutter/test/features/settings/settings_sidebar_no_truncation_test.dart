import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/shell/shell_layout_mode.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/settings/settings_models.dart';
import 'package:starbridge_flutter/features/settings/settings_page.dart';

import 'package:starbridge_interaction/starbridge_interaction.dart'
    show SuitePressable;

import '../friends/social_layout_test.dart' show loadFonts;
import 'settings_entry_test.dart' show app;

Widget _empty(BuildContext context) => const SizedBox.shrink();

Widget _settings(BuildContext context) {
  final width = MediaQuery.sizeOf(context).width;
  final mode = ShellLayoutResolver.resolve(width);
  return Padding(
    padding: EdgeInsets.only(
      left: mode.navigationWidth(context.tokens.density),
    ),
    child: SettingsPage(
      initialSection: SettingsSection.diagnostics,
      accountAndIdentityBuilder: _empty,
      generalDataBuilder: _empty,
      personalizationBuilder: _empty,
      syncPrivacyBuilder: _empty,
      notificationsBuilder: _empty,
      dataRecordsBuilder: _empty,
      screenReadingBuilder: _empty,
      diagnosticsBuilder: _empty,
      helpSupportBuilder: _empty,
      searchResultsBuilder: (_, _, _) => const SizedBox.shrink(),
    ),
  );
}

Finder _item(SettingsSection section) =>
    find.byKey(Key('settings-section-${section.name}'));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  for (final locale in AppStrings.supportedLocales) {
    for (final width in [1040.0, 1280.0]) {
      testWidgets('$locale at $width: all settings labels fit', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 800);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        await tester.pumpWidget(
          app(Builder(builder: _settings), locale, GlobalKey()),
        );
        await tester.pumpAndSettle();
        final strings = AppStrings.of(
          tester.element(find.byType(SettingsPage)),
        );
        expect(strings.locale, locale);
        expect(
          visibleSettingsSections,
          unorderedEquals(SettingsSection.values),
        );
        final failures = <String>[];

        void check(SettingsSection section, {required bool selected}) {
          expect(
            tester.widget<SuitePressable>(_item(section)).semanticSelected,
            selected,
          );
          final label = strings.text(section.labelKey);
          final text = find.descendant(
            of: _item(section),
            matching: find.text(label),
          );
          final paragraph = tester.renderObject<RenderParagraph>(text);
          final available = paragraph.constraints.maxWidth;
          final needed = paragraph.getMaxIntrinsicWidth(double.infinity);
          if (paragraph.didExceedMaxLines || needed > available) {
            failures.add(
              '$locale ${section.labelKey} "$label" selected=$selected '
              'needs ${needed.toStringAsFixed(2)} px, available $available px',
            );
          }
        }

        // The selected label uses weight 600. Check both states for each row.
        for (final section in visibleSettingsSections) {
          check(section, selected: section == SettingsSection.diagnostics);
        }
        for (final section in visibleSettingsSections) {
          if (section == SettingsSection.diagnostics) continue;
          await tester.tap(_item(section));
          await tester.pumpAndSettle();
          check(section, selected: true);
          if (section == visibleSettingsSections.first) {
            check(SettingsSection.diagnostics, selected: false);
          }
        }
        expect(failures, isEmpty, reason: failures.join('\n'));
      });
    }
  }
}
