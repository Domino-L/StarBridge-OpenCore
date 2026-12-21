import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/settings/event_scope_editor.dart';

import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/features/settings/privacy_publication_port.dart';
import 'package:starbridge_flutter/features/settings/sharing_consent_view.dart';

import 'community_sharing_test.dart' show SharingFixture;
import 'event_sharing_controller_test.dart' show Harness;
import 'event_sharing_workspace_fixture.dart';
import 'local_privacy_page_test.dart' show app, viewport;

EventScopeEditor editor(WidgetTester t, String scope) => t
    .widgetList<EventScopeEditor>(find.byType(EventScopeEditor))
    .singleWhere((e) => e.scopeKey == 'event-$scope');

void main() {
  for (final code in [
    'privacy_publication.consent_required',
    'privacy_local.sharing_paused',
    'privacy_local.invisible',
  ]) {
    testWidgets('$code preserves the existing gate before an instant write', (
      t,
    ) async {
      viewport(t, const Size(1280, 1500));
      final h = Harness();
      final privacy = LocalPrivacyController(SharingFixture());
      privacy.publicationView = PrivacyPublicationView(
        'inactive',
        errorCode: code,
      );
      sharingConsentViews[h.session] = SharingConsentView(privacy);
      try {
        await h.controller.refresh();
        await h.controller.saveChoices({
          'A': const EventSharingChoice(enabled: true, selectedTypes: 1),
        });
        await t.pumpWidget(app(EventSharingTestWorkspace(session: h.session)));
        await t.pumpAndSettle();
        final room = editor(t, 'room'), organization = editor(t, 'A');
        expect(room.blockedKey, sharingBlockedKey(code));
        expect(room.canEdit, code == 'privacy_publication.consent_required');
        expect(
          organization.canEdit,
          code == 'privacy_publication.consent_required',
        );
        expect(h.writes, hasLength(1));
      } finally {
        await t.pumpWidget(const SizedBox());
        privacy.dispose();
        await t.runAsync(h.close);
      }
    });
  }

  for (final scope in ['room', 'A']) {
    for (final enabled in [false, true]) {
      for (final changeType in [false, true]) {
        testWidgets(
          'instant $scope enabled=$enabled type=$changeType preserves other scopes',
          (t) async {
            viewport(t, const Size(1280, 1500));
            final h = Harness();
            try {
              await t.pumpWidget(
                app(EventSharingTestWorkspace(session: h.session)),
              );
              await t.pumpAndSettle();
              expect(h.writes, isEmpty);
              editor(t, scope).onChanged((c) => c.copyWith(enabled: true));
              await t.pumpAndSettle();
              if (changeType) {
                editor(t, scope).onChanged(
                  (c) => c.copyWith(selectedTypes: c.selectedTypes & ~4),
                );
                await t.pumpAndSettle();
              }
              if (!enabled) {
                editor(t, scope).onChanged((c) => c.copyWith(enabled: false));
                await t.pumpAndSettle();
              }
              final count = 1 + (changeType ? 1 : 0) + (!enabled ? 1 : 0);
              expect(h.writes, hasLength(count));
              final payload = h.writes.last.payload;
              expect(payload['expectedRevision'], count - 1);
              expect(payload['publicationEnabled'], enabled);
              final settings = payload['settings'] as Map;
              final mask = changeType ? 43 : 47;
              expect(settings['room'], {
                'enabled': scope == 'room' && enabled,
                'selectedTypes': scope == 'room' ? mask : 47,
              });
              expect(settings['communities'], [
                if (scope == 'A')
                  {
                    'code': 'A',
                    'joinedAt': Harness.joined,
                    'choice': {'enabled': enabled, 'selectedTypes': mask},
                  },
              ]);
              expect(editor(t, 'B').choice.effectiveTypes, 0);
            } finally {
              await t.pumpWidget(const SizedBox());
              await t.runAsync(h.close);
            }
          },
        );
      }
    }
  }

  testWidgets(
    'same-frame room and organization edits remain independent writes',
    (t) async {
      viewport(t, const Size(1280, 1500));
      final h = Harness();
      try {
        await t.pumpWidget(app(EventSharingTestWorkspace(session: h.session)));
        await t.pumpAndSettle();
        editor(t, 'room').onChanged((c) => c.copyWith(enabled: true));
        editor(t, 'A').onChanged((c) => c.copyWith(enabled: true));
        await t.pumpAndSettle();
        editor(t, 'room').onChanged((c) => c.copyWith(enabled: false));
        editor(
          t,
          'A',
        ).onChanged((c) => c.copyWith(selectedTypes: c.selectedTypes & ~4));
        await t.pumpAndSettle();
        expect(h.writes, hasLength(4));
        expect(h.writes.map((w) => w.payload['expectedRevision']), [
          0,
          1,
          2,
          3,
        ]);
        expect((h.writes.last.payload['settings'] as Map)['room'], {
          'enabled': false,
          'selectedTypes': 47,
        });
        expect(
          editor(t, 'A').choice,
          const EventSharingChoice(enabled: true, selectedTypes: 43),
        );
      } finally {
        await t.pumpWidget(const SizedBox());
        await t.runAsync(h.close);
      }
    },
  );
}
