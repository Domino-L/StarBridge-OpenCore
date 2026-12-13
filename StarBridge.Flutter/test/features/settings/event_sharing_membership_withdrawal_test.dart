import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_checkbox_tile.dart';
import 'package:starbridge_flutter/features/settings/event_scope_editor.dart';
import 'package:starbridge_flutter/features/settings/event_sharing_controller.dart';
import 'package:starbridge_flutter/features/settings/event_sharing_page.dart';
import 'package:starbridge_flutter/features/settings/privacy_page_drafts.dart';

import 'event_sharing_controller_test.dart' show Harness;
import 'local_privacy_page_test.dart' show app, viewport;

void main() {
  for (final refreshFirst in [false, true]) {
    for (final rejoin in [false, true]) {
      for (final addition in [false, true]) {
        testWidgets(
          'CONSENT-STATE #26: room withdrawal survives unrelated membership '
          '${rejoin ? "rejoin" : "departure"} '
          '(refreshFirst=$refreshFirst, addition=$addition)',
          (tester) async {
            viewport(tester, const Size(1280, 900));
            final h = Harness();
            final drafts = PrivacyPageDrafts();
            const on = EventSharingChoice(enabled: true, selectedTypes: 47);
            try {
              await h.controller.refresh();
              expect(
                await h.controller.saveChoices({
                  null: on,
                  if (!addition) 'B': on,
                }),
                isTrue,
              );
              await tester.pumpWidget(
                app(
                  PrivacyDraftScope(
                    drafts: drafts,
                    child: EventSharingPage(session: h.session),
                  ),
                ),
              );
              await tester.pumpAndSettle();
              void toggle(String scope, bool enabled) => tester
                  .widget<StarBridgeCheckboxTile>(
                    find.byKey(
                      Key('privacy-scope-event-$scope-audience-events-enabled'),
                    ),
                  )
                  .onChanged!(enabled);
              toggle('room', false);
              if (addition) toggle('B', true);
              void changeMembership() {
                if (rejoin) {
                  h.joinedAt = '2026-12-05T00:00:00Z';
                } else {
                  h.codes.remove('B');
                }
              }

              if (refreshFirst) {
                changeMembership();
                await tester.pump(const Duration(seconds: 15));
                await tester.pumpAndSettle();
              }
              eventExplicitSave[h.session] = (_, choices, save) async {
                if (!refreshFirst) changeMembership();
                return save((_) {}, () => true);
              };
              final saving = drafts.save();
              await tester.pumpAndSettle();
              final saved = await saving;
              expect(
                h.writes,
                hasLength(2),
                reason: 'The withdrawal must reach eventSharing.save.',
              );
              final payload = h.writes.last.payload;
              expect(payload['expectedRevision'], 1);
              final settings = payload['settings'] as Map;
              expect((settings['room'] as Map)['enabled'], isFalse);
              expect(
                (settings['communities'] as List).cast<Map>().where(
                  (row) => row['code'] == 'B',
                ),
                isEmpty,
              );
              expect(payload['publicationEnabled'], isFalse);
              expect(
                saved,
                !addition,
                reason: 'A stale addition is rejected after withdrawal.',
              );
              if (!addition) expect(drafts.dirty, isFalse);
            } finally {
              eventExplicitSave[h.session] = null;
              await tester.pumpWidget(const SizedBox.shrink());
              drafts.dispose();
              await tester.runAsync(h.close);
            }
          },
        );
      }
    }
  }
}
