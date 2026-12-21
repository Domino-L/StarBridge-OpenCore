import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_checkbox_tile.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:starbridge_flutter/features/settings/privacy_sharing_suggestion.dart';
import 'package:starbridge_flutter/features/settings/privacy_page_drafts.dart';
import 'package:starbridge_flutter/features/settings/event_scope_editor.dart';

import 'event_sharing_workspace_fixture.dart';

import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/features/settings/privacy_publication_port.dart';
import 'package:starbridge_flutter/features/settings/sharing_consent_view.dart';

import 'community_sharing_test.dart' show SharingFixture;
import 'event_sharing_controller_test.dart' show Harness;
import 'local_privacy_page_test.dart' show app, viewport;

void main() {
  for (final widening in ['available', 'serverUpgradeRequired']) {
    for (final consentBlocked in [false, true]) {
      testWidgets(
        '$widening consent=$consentBlocked keeps withdrawal editable unless live sharing is paused',
        (tester) async {
          viewport(tester, const Size(1280, 1100));
          final h = Harness()..widening = widening;
          final privacy = LocalPrivacyController(SharingFixture());
          if (consentBlocked) {
            privacy.publicationView = PrivacyPublicationView(
              'inactive',
              errorCode: 'privacy_local.sharing_paused',
            );
            sharingConsentViews[h.session] = SharingConsentView(privacy);
          }
          await h.controller.refresh();
          await h.controller.saveChoices({
            'A': const EventSharingChoice(enabled: true, selectedTypes: 1),
          });
          await tester.pumpWidget(
            app(
              EventSharingTestWorkspace(session: h.session),
              locale: const Locale('en'),
            ),
          );
          await tester.pumpAndSettle();
          final blocked = consentBlocked || widening == 'serverUpgradeRequired';
          Finder audience(String scope) => find.descendant(
            of: find.byKey(
              Key('privacy-scope-event-$scope-audience-events-enabled'),
            ),
            matching: find.byType(StarBridgeSwitch),
          );
          expect(
            tester.widget<StarBridgeSwitch>(audience('room')).onChanged,
            blocked ? isNull : isNotNull,
          );
          expect(
            tester.widget<StarBridgeSwitch>(audience('A')).onChanged,
            consentBlocked ? isNull : isNotNull,
          );
          final roomEditor = tester.widget<EventScopeEditor>(
            find.byWidgetPredicate(
              (widget) =>
                  widget is EventScopeEditor && widget.scopeKey == 'event-room',
            ),
          );
          expect(
            roomEditor.blockedKey,
            consentBlocked
                ? 'privacy.sharingBlocked.paused'
                : widening == 'serverUpgradeRequired'
                ? 'settings.privacy.events.serverUpgradeRequired'
                : null,
          );
          Finder field(String id) => find.descendant(
            of: find.byKey(Key('privacy-scope-event-A-field-$id')),
            matching: find.byType(StarBridgeCheckboxTile),
          );
          expect(
            tester.widget<StarBridgeCheckboxTile>(field('presence')).onChanged,
            consentBlocked ? isNull : isNotNull,
          );
          expect(
            tester.widget<StarBridgeCheckboxTile>(field('life')).onChanged,
            blocked ? isNull : isNotNull,
          );
          final upgradeNotice = find.byKey(
            const Key('event-sharing-server-upgrade'),
          );
          expect(
            upgradeNotice,
            widening == 'serverUpgradeRequired' ? findsOneWidget : findsNothing,
          );
          if (consentBlocked) {
            expect(
              find.text(
                'Sharing is paused. Resume it in Settings › Privacy and sharing to share.',
              ),
              findsWidgets,
            );
          }
          await tester.pumpWidget(const SizedBox.shrink());
          privacy.dispose();
          await tester.runAsync(h.close);
        },
      );
    }
  }
  for (final widening in ['available', 'serverUpgradeRequired']) {
    testWidgets('$widening first-use suggestion follows capability', (
      tester,
    ) async {
      viewport(tester, const Size(1280, 1100));
      final h = Harness()..widening = widening;
      final drafts = PrivacyPageDrafts();
      await h.controller.refresh();
      await tester.pumpWidget(
        app(
          PrivacyDraftScope(
            drafts: drafts,
            child: EventSharingTestWorkspace(session: h.session),
          ),
          locale: const Locale('en'),
        ),
      );
      await tester.pumpAndSettle();
      final suggestion = tester.widget<PrivacySharingSuggestion>(
        find.byType(PrivacySharingSuggestion),
      );
      expect(suggestion.onAdopt, widening == 'available' ? isNotNull : isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      drafts.dispose();
      await tester.runAsync(h.close);
    });
  }
}
