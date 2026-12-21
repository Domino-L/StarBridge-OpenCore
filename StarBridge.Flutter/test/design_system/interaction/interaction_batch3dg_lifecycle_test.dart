import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/settings/help_support_live_content.dart';
import 'package:starbridge_flutter/features/settings/help_support_settings_page.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../features/friends/social_layout_test.dart' show loadFonts, size;
import 'interaction_batch3dg_actions_test.dart'
    show HelpMotionPort, fireHelpRow;
import 'interaction_batch3cz_actions_test.dart' show fire;
import 'interaction_batch3i_test.dart' show scopedApp;

const editing = TextEditingValue(
  text: 'pending draft',
  selection: TextSelection(baseOffset: 2, extentOffset: 7),
  composing: TextRange(start: 1, end: 8),
);

void main() {
  setUpAll(loadFonts);
  for (final suite in InteractionSuite.values) {
    for (final input in ['pointer', 'keyboard']) {
      for (final within in [true, false]) {
        for (final success in [true, false]) {
          testWidgets(
            '$suite $input receipt success=$success before-dialog-close=$within preserves native lifetime',
            (t) async {
              size(t, const Size(1400, 1100));
              final port = HelpMotionPort();
              await t.pumpWidget(
                scopedApp(HelpSupportSettingsPage(port: port), suite),
              );
              await t.pumpAndSettle();
              await fireHelpRow(t, input, 'help-write-feedback');
              await t.pumpAndSettle();
              final message = t
                  .widget<TextField>(
                    find.byKey(const Key('help-feedback-message')),
                  )
                  .controller!;
              final contact = t
                  .widget<TextField>(
                    find.byKey(const Key('help-feedback-contact')),
                  )
                  .controller!;
              contact.text = ' fixture ';
              await t.enterText(
                find.byKey(const Key('help-feedback-message')),
                editing.text,
              );
              message.value = editing;
              await t.pump();
              final original = t.state(find.byType(HelpSupportFeedbackForm));
              await t.ensureVisible(
                find.byKey(const Key('help-feedback-send')),
              );
              await t.tap(find.byKey(const Key('help-feedback-send')));
              await t.pump();
              expect(port.drafts, [('fixture', editing.text)]);
              // The native disabled TextField finalizes IME composition when the
              // original owner enters busy. Preserve the resulting full value.
              final submitted = message.value;
              if (!within) {
                await fire(t, input, 'help-dialog-close');
                await t.pumpAndSettle();
                expect(original.mounted, isFalse);
              } else {
                expect(original.mounted, isTrue);
              }
              if (success) {
                port.sends.single.complete();
              } else {
                port.sends.single.completeError(StateError('uncertain'));
              }
              await t.pump();
              if (within && success) {
                expect(message.text, isEmpty);
                expect(message.value.composing, TextRange.empty);
              } else {
                expect(message.value, submitted);
              }
              final receiptValue = message.value;
              await t.pumpAndSettle();
              if (within) {
                await fire(t, input, 'help-dialog-close');
                await t.pumpAndSettle();
              }
              await fireHelpRow(t, input, 'help-write-feedback');
              await t.pumpAndSettle();
              expect(
                t
                    .widget<TextField>(
                      find.byKey(const Key('help-feedback-message')),
                    )
                    .controller,
                same(message),
              );
              expect(message.value, receiptValue);
              expect(port.sends, hasLength(1));
              expect(t.takeException(), isNull);
              await t.pumpWidget(const SizedBox());
            },
          );
        }
      }
    }
    testWidgets(
      '$suite rapid leave-return has distinct retired views and no invisible input',
      (t) async {
        size(t, const Size(1400, 1100));
        final port = HelpMotionPort();
        await t.pumpWidget(
          scopedApp(HelpSupportSettingsPage(port: port), suite),
        );
        await t.pumpAndSettle();
        await fireHelpRow(t, 'keyboard', 'help-write-feedback');
        await t.pumpAndSettle();
        await t.enterText(
          find.byKey(const Key('help-feedback-message')),
          'retained',
        );
        final old = t.state(find.byType(HelpSupportFeedbackForm));
        await fire(t, 'keyboard', 'help-dialog-close');
        await t.pumpAndSettle();
        expect(find.byType(HelpSupportFeedbackForm), findsNothing);
        await fireHelpRow(t, 'pointer', 'help-write-feedback');
        await t.pumpAndSettle();
        expect(old.mounted, isFalse);
        expect(find.byType(HelpSupportFeedbackForm), findsOneWidget);
        expect(
          t
              .widget<TextField>(find.byKey(const Key('help-feedback-message')))
              .controller!
              .text,
          'retained',
        );
        expect(port.sends, isEmpty);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      },
    );
  }
}
