import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_checkbox_tile.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:starbridge_flutter/features/settings/event_scope_editor.dart';
import 'package:starbridge_flutter/features/settings/event_sharing_controller.dart';
import 'package:starbridge_flutter/features/settings/event_sharing_page.dart';
import 'package:starbridge_flutter/features/settings/privacy_page_drafts.dart';
import 'package:starbridge_flutter/features/communities/community_logo.dart';
import 'package:starbridge_flutter/features/settings/sharing_consent_view.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/features/settings/privacy_publication_port.dart';

import 'community_sharing_test.dart' show SharingFixture;

import 'event_sharing_controller_test.dart' show Harness;
import 'local_privacy_page_test.dart' show app, viewport;

void main() {
  for (final (code, text) in [
    (
      'privacy_publication.consent_required',
      'No sharing permission yet. Confirm it in Settings › Privacy and sharing to share.',
    ),
    (
      'privacy_local.sharing_paused',
      'Sharing is paused. Resume it in Settings › Privacy and sharing to share.',
    ),
    ('privacy_local.invisible', "You're invisible. Go back online to share."),
  ]) {
    testWidgets(
      'CONSENT-STATE #39: $code disables expansion but permits refusal',
      (tester) async {
        viewport(tester, const Size(1280, 900));
        final h = Harness();
        final privacy = LocalPrivacyController(SharingFixture());
        privacy.publicationView = PrivacyPublicationView(
          'inactive',
          errorCode: code,
        );
        sharingConsentViews[h.session] = SharingConsentView(privacy);
        await h.controller.refresh();
        await h.controller.saveChoices({
          'A': const EventSharingChoice(enabled: true, selectedTypes: 1),
        });
        await tester.pumpWidget(
          app(EventSharingPage(session: h.session), locale: const Locale('en')),
        );
        await tester.pumpAndSettle();
        final enable = find.byKey(
          const Key('privacy-scope-event-room-audience-events-enabled'),
        );
        final close = find.byKey(
          const Key('privacy-scope-event-A-audience-events-enabled'),
        );
        expect(enable, findsOneWidget);
        expect(tester.widget<StarBridgeCheckboxTile>(enable).onChanged, isNull);
        expect(
          tester.widget<StarBridgeCheckboxTile>(close).onChanged,
          isNotNull,
        );
        expect(find.text(text), findsWidgets);
        await tester.pumpWidget(const SizedBox.shrink());
        privacy.dispose();
        await tester.runAsync(h.close);
      },
    );
  }

  testWidgets(
    'CONSENT-STATE #42: first organization save preserves fresh room choice',
    (tester) async {
      viewport(tester, const Size(1280, 900));
      final h = Harness();
      final drafts = PrivacyPageDrafts();
      eventExplicitSave[h.session] = (_, choices, save) async {
        h.snapshot = {
          'schemaVersion': 1,
          'revision': 1,
          'operationId': 'a' * 32,
          'appliedAt': '2026-12-04T00:00:00Z',
          'publicationEnabled': true,
          'settings': {
            'room': const EventSharingChoice(
              enabled: true,
              selectedTypes: 4,
            ).toJson(),
            'communities': <Object>[],
          },
        };
        return save((_) {}, () => true);
      };
      await tester.pumpWidget(
        app(
          PrivacyDraftScope(
            drafts: drafts,
            child: EventSharingPage(session: h.session),
          ),
        ),
      );
      await tester.pumpAndSettle();
      tester
          .widget<StarBridgeCheckboxTile>(
            find.byKey(
              const Key('privacy-scope-event-A-audience-events-enabled'),
            ),
          )
          .onChanged!(true);
      final saving = drafts.save();
      await tester.pumpAndSettle();
      await saving;
      expect((h.writes.last.payload['settings'] as Map)['room'], {
        'enabled': true,
        'selectedTypes': 4,
      });
      await tester.pumpWidget(const SizedBox.shrink());
      drafts.dispose();
      await tester.runAsync(h.close);
    },
  );
  testWidgets(
    'CONSENT-STATE #9: event draft preserves a refusal saved while queued',
    (tester) async {
      viewport(tester, const Size(1280, 650));
      final h = Harness();
      final drafts = PrivacyPageDrafts();
      const on = EventSharingChoice(enabled: true, selectedTypes: 47);
      const off = EventSharingChoice(enabled: false, selectedTypes: 47);
      try {
        await h.controller.refresh();
        expect(await h.controller.saveChoices({'A': on, 'B': on}), isTrue);
        eventExplicitSave[h.session] = (_, choices, save) async {
          final settings = h.snapshot['settings'] as Map;
          h.snapshot = {
            ...h.snapshot,
            'revision': 2,
            'settings': {
              'room': settings['room'],
              'communities': [
                for (final row in (settings['communities'] as List).cast<Map>())
                  {...row, if (row['code'] == 'B') 'choice': off.toJson()},
              ],
            },
          };
          return save((_) {}, () => true);
        };
        await tester.pumpWidget(
          app(
            PrivacyDraftScope(
              drafts: drafts,
              child: EventSharingPage(session: h.session),
            ),
          ),
        );
        await tester.pumpAndSettle();
        tester
            .widget<StarBridgeCheckboxTile>(
              find.byKey(
                const Key('privacy-scope-event-A-audience-events-enabled'),
              ),
            )
            .onChanged!(false);

        final saved = drafts.save();
        await tester.pumpAndSettle();
        expect(await saved, isTrue);
        expect(drafts.dirty, isFalse);
        expect(h.writes, hasLength(2));
        final payload = h.writes.last.payload;
        expect(payload['expectedRevision'], 2);
        final settings = payload['settings'] as Map;
        expect(settings['communities'], [
          for (final code in ['A', 'B'])
            {'code': code, 'joinedAt': Harness.joined, 'choice': off.toJson()},
        ]);
        expect(payload['publicationEnabled'], isFalse);
      } finally {
        eventExplicitSave[h.session] = null;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(h.close);
        drafts.dispose();
      }
    },
  );

  for (final closeRoom in [true, false]) {
    testWidgets(
      closeRoom
          ? 'same-frame room off then community ship off preserves both edits'
          : 'same-frame room ship off then room on preserves both edits',
      (tester) async {
        viewport(tester, const Size(1280, 650));
        final h = Harness();
        final drafts = PrivacyPageDrafts();
        try {
          await tester.pumpWidget(
            app(
              PrivacyDraftScope(
                drafts: drafts,
                child: EventSharingPage(session: h.session),
              ),
            ),
          );
          await tester.pumpAndSettle();
          StarBridgeCheckboxTile roomMaster() =>
              tester.widget<StarBridgeCheckboxTile>(
                find.byKey(
                  const Key('privacy-scope-event-room-audience-events-enabled'),
                ),
              );
          // JOIN-SHARING FIX3: 先打开要编辑的范围，再在同一帧提交子项与总开关草稿。
          roomMaster().onChanged!(true);
          final scope = closeRoom ? 'A' : 'room';
          StarBridgeCheckboxTile communityMaster() =>
              tester.widget<StarBridgeCheckboxTile>(
                find.byKey(
                  const Key('privacy-scope-event-A-audience-events-enabled'),
                ),
              );
          if (closeRoom) communityMaster().onChanged!(true);
          await tester.pumpAndSettle();
          final ship = tester.widget<StarBridgeSwitch>(
            find.byKey(Key('privacy-scope-event-$scope-field-ship')),
          );
          final master = roomMaster();
          expect(master.value, isTrue);
          expect(ship.value, isTrue);

          if (closeRoom) {
            master.onChanged!(false);
            ship.onChanged!(false);
            communityMaster().onChanged!(false);
          } else {
            master.onChanged!(false);
            ship.onChanged!(false);
            master.onChanged!(true);
          }

          final room = EventSharingChoice(
            enabled: !closeRoom,
            selectedTypes: closeRoom ? 47 : 43,
          );
          final communityA = EventSharingChoice(
            enabled: false,
            selectedTypes: closeRoom ? 43 : 47,
          );
          expect(
            drafts.value<Map<String?, EventSharingChoice>?>(
              'event-choices',
              null,
            ),
            {null: room, 'A': communityA, 'B': EventSharingChoice.unconfirmed},
          );
          expect(drafts.dirty, isTrue);
          expect(h.writes, isEmpty);

          final save = drafts.save();
          await tester.pumpAndSettle();
          expect(await save, isTrue);
          expect(drafts.dirty, isFalse);
          expect(h.writes, hasLength(1));
          final payload = h.writes.single.payload;
          expect(payload['expectedRevision'], 0);
          expect(payload['publicationEnabled'], !closeRoom);
          expect(payload['settings'], {
            'room': room.toJson(),
            'communities': [
              if (closeRoom)
                {
                  'code': 'A',
                  'joinedAt': Harness.joined,
                  'choice': communityA.toJson(),
                },
            ],
          });
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(h.close);
          drafts.dispose();
        }
      },
    );
  }

  for (final (scope, enabled, changeType) in [
    ('room', true, false),
    ('room', false, false),
    ('A', true, false),
    ('room', true, true),
    ('room', false, true),
    ('A', false, true),
  ]) {
    testWidgets(
      'first event save for $scope (enabled=$enabled, edit type=$changeType) leaves other scopes off',
      (tester) async {
        viewport(tester, const Size(1280, 650));
        final h = Harness();
        final drafts = PrivacyPageDrafts();
        await tester.pumpWidget(
          app(
            PrivacyDraftScope(
              drafts: drafts,
              child: EventSharingPage(session: h.session),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(h.writes, isEmpty);
        expect(drafts.dirty, isFalse);
        expect(
          find.byKey(const Key('event-sharing-adopt-suggestion')),
          findsOneWidget,
        );
        final logos = tester.widgetList<CommunityLogo>(
          find.byType(CommunityLogo),
        );
        expect(logos.length, 2);
        expect(logos.every((logo) => !logo.framed && logo.size == 36), isTrue);
        final offscreen = find.byWidgetPredicate(
          (widget) =>
              widget is EventScopeEditor && widget.scopeKey == 'event-B',
        );
        expect(tester.getTopLeft(offscreen).dy, greaterThan(650));
        expect(
          tester
              .widgetList<EventScopeEditor>(find.byType(EventScopeEditor))
              .every((scope) => !scope.choice.enabled),
          isTrue,
        );
        Finder master(String scope) => find.byKey(
          Key('privacy-scope-event-$scope-audience-events-enabled'),
        );
        Finder type(String scope, String id) =>
            find.byKey(Key('privacy-scope-event-$scope-field-$id'));
        Future<void> toggle(Finder control) async {
          await tester.ensureVisible(control);
          await tester.pumpAndSettle();
          await tester.tap(control);
          await tester.pumpAndSettle();
        }

        void expectControls(String scope, bool enabled, int mask) {
          expect(
            tester.widget<StarBridgeCheckboxTile>(master(scope)).value,
            enabled,
          );
          for (final MapEntry(key: id, value: bit) in const {
            'presence': 1,
            'server': 2,
            'ship': 4,
            'location': 8,
            'life': 32,
          }.entries) {
            final control = tester.widget<StarBridgeSwitch>(type(scope, id));
            // JOIN-SHARING FIX3: 关闭时只改变显示，保存仍保留所选掩码。
            expect(
              control.value,
              enabled && mask & bit != 0,
              reason: '$scope $id',
            );
          }
        }

        for (final key in ['room', 'A', 'B']) {
          expectControls(key, false, 47);
        }
        final mask = changeType ? 43 : 47;
        await toggle(master(scope));
        if (changeType) {
          await toggle(type(scope, 'ship'));
        }
        expectControls(scope, true, mask);
        if (!enabled) await toggle(master(scope));
        expectControls(scope, enabled, mask);
        for (final key in ['room', 'A', 'B'].where((key) => key != scope)) {
          expectControls(key, false, 47);
        }
        expect(h.writes, isEmpty);
        expect(drafts.dirty, isTrue);
        final save = drafts.save();
        await tester.pumpAndSettle();
        expect(await save, isTrue);
        expect(h.writes.length, 1);
        final payload = h.writes.single.payload;
        expect(payload['expectedRevision'], 0);
        expect(payload['publicationEnabled'], enabled);
        final settings = payload['settings'] as Map;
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
        expectControls(scope, enabled, mask);
        if (!enabled) {
          expect(
            tester.widget<StarBridgeSwitch>(type(scope, 'ship')).onChanged,
            isNull,
          );
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(h.close);
        drafts.dispose();
      },
    );
  }
}
