import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:starbridge_flutter/features/settings/event_scope_editor.dart';

import 'package:starbridge_flutter/features/settings/event_sharing_page.dart';
import 'package:starbridge_flutter/features/settings/game_id_visibility_controller.dart';
import 'package:starbridge_flutter/features/settings/game_id_visibility_setting.dart';
import 'package:starbridge_flutter/features/settings/privacy_page_drafts.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

import 'event_sharing_controller_test.dart' show Harness;
import 'game_id_visibility_test.dart' as game;
import 'local_privacy_page_test.dart' show app, viewport;

EventScopeEditor eventEditor(WidgetTester t, String scope) => t
    .widgetList<EventScopeEditor>(find.byType(EventScopeEditor))
    .singleWhere((editor) => editor.scopeKey == 'event-$scope');

StarBridgeSwitch gameSwitch(WidgetTester t, String place) =>
    t.widget<StarBridgeSwitch>(
      find
          .ancestor(
            of: find.byKey(Key('game-id-$place')),
            matching: find.byType(StarBridgeSwitch),
          )
          .first,
    );

Future<void> mountEvent(
  WidgetTester t,
  Harness h, {
  bool enabled = true,
  bool organization = false,
}) async {
  viewport(t, const Size(1280, 1500));
  await h.controller.refresh();
  await t.pumpWidget(
    app(
      Column(
        children: [
          Expanded(
            child: EventSharingPage(
              session: h.session,
              controllerFactory: () => h.controller,
              enabled: enabled,
            ),
          ),
          if (organization)
            EventSharingPage(
              session: h.session,
              controllerFactory: () => h.controller,
              organization: h.controller.targets!.communities.first,
            ),
        ],
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> mountGame(
  WidgetTester t,
  game.Fixture h,
  GameIdVisibilityController c, {
  bool enabled = true,
}) async {
  viewport(t, const Size(1280, 1200));
  await t.pumpWidget(
    app(
      GameIdVisibilitySetting(
        session: h.session,
        controllerFactory: () => c,
        enabled: enabled,
      ),
    ),
  );
  await t.pumpAndSettle();
}

class _CallsignFixture extends game.Fixture {
  @override
  Future<void> reply(BridgeEnvelope request) async {
    if (request.name != 'gameIdVisibility.saveCallsign') {
      return super.reply(request);
    }
    writes.add(request);
    if (saveGate != null) await saveGate!.future;
    if (!this.fail) {
      snapshot = {
        ...snapshot,
        'revision': (snapshot['revision'] as int) + 1,
        'callsign': request.payload['callsign'],
      };
    }
    await connection.send(
      BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'response',
        name: request.name,
        correlationId: request.correlationId,
        sessionGeneration: request.sessionGeneration,
        accountContext: BridgeAccountContext(
          environment: 'test',
          authority: 'scm',
          subject: subject,
        ),
        status: this.fail ? 'error' : 'ok',
        error: this.fail
            ? BridgeErrorBody(
                code: failCode,
                message: 'fixture',
                retryable: false,
              )
            : null,
        payload: snapshot,
      ),
    );
  }
}

void main() {
  testWidgets('event gesture saves one CAS without a page draft', (t) async {
    final h = Harness();
    final drafts = PrivacyPageDrafts();
    try {
      await mountEvent(t, h);
      eventEditor(t, 'room').onChanged((c) => c.copyWith(enabled: true));
      await t.pumpAndSettle();
      expect(h.writes, hasLength(1));
      expect(h.writes.single.payload['expectedRevision'], 0);
      expect((h.writes.single.payload['settings'] as Map)['room'], {
        'enabled': true,
        'selectedTypes': 47,
      });
      expect(
        (h.writes.single.payload['settings'] as Map)['communities'],
        isEmpty,
      );
      expect(drafts.dirty, isFalse);
      expect(h.controller.changes.busy, isFalse);
      expect(
        t.widget<Text>(find.byKey(const Key('event-sharing-status'))).data,
        '',
      );
    } finally {
      await t.pumpWidget(const SizedBox());
      drafts.dispose();
      await t.runAsync(h.close);
    }
  });

  testWidgets('room and organization gestures share one serialized queue', (
    t,
  ) async {
    final h = Harness();
    final gate = Completer<void>();
    try {
      await mountEvent(t, h, organization: true);
      h.beforeSave = () => gate.future;
      eventEditor(t, 'room').onChanged((c) => c.copyWith(enabled: true));
      eventEditor(
        t,
        'A',
      ).onChanged((c) => c.copyWith(enabled: true, selectedTypes: 1));
      await t.pumpAndSettle();
      expect(h.writes, hasLength(1));
      expect(h.controller.changes.busy, isTrue);
      expect(find.text('正在保存…'), findsWidgets);
      gate.complete();
      await t.pumpAndSettle();
      expect(h.writes, hasLength(2));
      expect(h.writes.map((w) => w.payload['expectedRevision']), [0, 1]);
      expect(h.controller.choice(null).enabled, isTrue);
      expect(h.controller.choice('A').effectiveTypes, 1);
      expect(h.controller.changes.errorKey, isNull);
    } finally {
      if (!gate.isCompleted) gate.complete();
      await t.pumpAndSettle();
      await t.pumpWidget(const SizedBox());
      await t.runAsync(h.close);
    }
  });

  testWidgets('event failure reverts the control and shows its reason', (
    t,
  ) async {
    final h = Harness();
    try {
      await mountEvent(t, h);
      h.failSave = true;
      h.failCode = 'privacy_local.sharing_paused';
      eventEditor(t, 'room').onChanged((c) => c.copyWith(enabled: true));
      await t.pumpAndSettle();
      expect(h.writes, hasLength(1));
      expect(eventEditor(t, 'room').choice.enabled, isFalse);
      expect(h.controller.changes.errorKey, 'privacy.sharingBlocked.paused');
      expect(find.byKey(const Key('event-sharing-status')), findsOneWidget);
      expect(
        t.widget<Text>(find.byKey(const Key('event-sharing-status'))).data,
        isNotEmpty,
      );
    } finally {
      await t.pumpWidget(const SizedBox());
      await t.runAsync(h.close);
    }
  });

  testWidgets('event conflict reloads and retains settlement copy', (t) async {
    final h = Harness();
    try {
      await mountEvent(t, h);
      h.failSave = true;
      h.failCode = 'events.conflict';
      h.beforeSave = () async {
        h.snapshot = {
          ...h.snapshot,
          'revision': 7,
          'operationId': 'a' * 32,
          'appliedAt': '2026-12-11T00:00:00Z',
          'publicationEnabled': false,
          'settings': {
            'room': const EventSharingChoice(
              enabled: false,
              selectedTypes: 1,
            ).toJson(),
            'communities': <Object>[],
          },
        };
      };
      eventEditor(t, 'room').onChanged((c) => c.copyWith(enabled: true));
      await t.pumpAndSettle();
      expect(h.controller.snapshot!['revision'], 7);
      expect(eventEditor(t, 'room').choice.enabled, isFalse);
      expect(
        h.controller.changes.errorKey,
        'settings.privacy.events.settlementConflict',
      );
      expect(find.text('部分共享因其他设备的改动没有生效，请确认后再保存'), findsOneWidget);
    } finally {
      await t.pumpWidget(const SizedBox());
      await t.runAsync(h.close);
    }
  });

  testWidgets(
    'first event suggestion asks before writing; cancel writes nothing',
    (t) async {
      final h = Harness();
      try {
        await mountEvent(t, h);
        await t.tap(find.byKey(const Key('event-sharing-adopt-suggestion')));
        await t.pumpAndSettle();
        expect(
          find.byKey(const Key('privacy-sharing-suggestion-dialog')),
          findsOneWidget,
        );
        expect(h.writes, isEmpty);
        await t.tap(find.byKey(const Key('privacy-sharing-suggestion-cancel')));
        await t.pumpAndSettle();
        expect(h.writes, isEmpty);
        await t.tap(find.byKey(const Key('event-sharing-adopt-suggestion')));
        await t.pumpAndSettle();
        await t.tap(
          find.byKey(const Key('privacy-sharing-suggestion-confirm')),
        );
        await t.pumpAndSettle();
        expect(h.writes, hasLength(1));
        final settings = h.writes.single.payload['settings'] as Map;
        expect(settings['room'], {'enabled': true, 'selectedTypes': 47});
        expect(
          (settings['communities'] as List).map((r) => (r as Map)['joinedAt']),
          [Harness.joined, Harness.joined],
        );
      } finally {
        await t.pumpWidget(const SizedBox());
        await t.runAsync(h.close);
      }
    },
  );

  testWidgets('master off greys event controls with the existing reason', (
    t,
  ) async {
    final h = Harness();
    try {
      await mountEvent(t, h, enabled: false);
      expect(eventEditor(t, 'room').canEdit, isFalse);
      expect(h.writes, isEmpty);
    } finally {
      await t.pumpWidget(const SizedBox());
      await t.runAsync(h.close);
    }
  });

  testWidgets(
    'game ID gesture writes once using its existing revisioned request',
    (t) async {
      final h = game.Fixture();
      final c = GameIdVisibilityController(h.session);
      try {
        await mountGame(t, h, c);
        gameSwitch(t, 'room').onChanged!(false);
        await t.pumpAndSettle();
        expect(h.writes, hasLength(1));
        expect(h.writes.single.payload, {
          'schemaVersion': 1,
          'expectedRevision': 0,
          'identityStamp': 'a' * 64,
          'locations': 13,
        });
        expect(gameSwitch(t, 'room').value, isFalse);
        expect(
          t.widget<Text>(find.byKey(const Key('game-id-status'))).data,
          '',
        );
      } finally {
        await t.pumpWidget(const SizedBox());
        c.dispose();
        await t.runAsync(h.close);
      }
    },
  );

  testWidgets('two rapid game ID gestures produce two serial writes', (
    t,
  ) async {
    final h = game.Fixture();
    final c = GameIdVisibilityController(h.session);
    final gate = Completer<void>();
    try {
      await mountGame(t, h, c);
      h.saveGate = gate;
      gameSwitch(t, 'organization').onChanged!(false);
      gameSwitch(t, 'room').onChanged!(false);
      await t.pumpAndSettle();
      expect(h.writes, hasLength(1));
      expect(c.changes.value(c.locations), 12);
      gate.complete();
      await t.pumpAndSettle();
      expect(h.writes, hasLength(2));
      expect(h.writes.map((w) => w.payload['expectedRevision']), [0, 1]);
      expect(h.writes.map((w) => w.payload['locations']), [14, 12]);
      expect(c.locations, 12);
    } finally {
      if (!gate.isCompleted) gate.complete();
      await t.pumpAndSettle();
      await t.pumpWidget(const SizedBox());
      c.dispose();
      await t.runAsync(h.close);
    }
  });

  testWidgets(
    'game ID conflict reverts, reloads and reports the existing reason',
    (t) async {
      final h = game.Fixture();
      final c = GameIdVisibilityController(h.session);
      try {
        await mountGame(t, h, c);
        h.fail = true;
        h.snapshot = {...h.snapshot, 'revision': 7, 'locations': 15};
        gameSwitch(t, 'organization').onChanged!(false);
        await t.pumpAndSettle();
        expect(c.snapshot!['revision'], 7);
        expect(gameSwitch(t, 'organization').value, isTrue);
        expect(c.changes.errorKey, 'settings.privacy.gameId.callsignConflict');
        expect(
          t.widget<Text>(find.byKey(const Key('game-id-status'))).data,
          isNotEmpty,
        );
        expect(h.writes, hasLength(1));
      } finally {
        await t.pumpWidget(const SizedBox());
        c.dispose();
        await t.runAsync(h.close);
      }
    },
  );

  testWidgets('master off greys all game ID locations and gives its reason', (
    t,
  ) async {
    final h = game.Fixture();
    final c = GameIdVisibilityController(h.session);
    try {
      await mountGame(t, h, c, enabled: false);
      for (final place in ['organization', 'room', 'friends', 'profile']) {
        expect(gameSwitch(t, place).onChanged, isNull);
      }
      expect(h.writes, isEmpty);
      expect(find.text('对外共享已暂停，恢复后才能共享（设置 › 隐私与共享）'), findsOneWidget);
    } finally {
      await t.pumpWidget(const SizedBox());
      c.dispose();
      await t.runAsync(h.close);
    }
  });
  testWidgets(
    'ordinary game ID failure reverts and keeps its reason after refresh',
    (t) async {
      final h = game.Fixture()..failCode = 'gameId.write_failed';
      final c = GameIdVisibilityController(h.session);
      try {
        await mountGame(t, h, c);
        h.fail = true;
        gameSwitch(t, 'room').onChanged!(false);
        await t.pumpAndSettle();
        expect(gameSwitch(t, 'room').value, isTrue);
        expect(c.changes.errorKey, 'settings.privacy.gameId.unavailable');
        expect(
          t.widget<Text>(find.byKey(const Key('game-id-status'))).data,
          isNotEmpty,
        );
        expect(h.writes, hasLength(1));
      } finally {
        await t.pumpWidget(const SizedBox());
        c.dispose();
        await t.runAsync(h.close);
      }
    },
  );

  testWidgets(
    'valid callsign changes save in the same editor queue without a button',
    (t) async {
      final h = _CallsignFixture();
      h.snapshot = {...h.snapshot, 'callsign': 'OldName', 'mirror': 'synced'};
      final c = GameIdVisibilityController(h.session);
      final gate = Completer<void>();
      try {
        await mountGame(t, h, c);
        h.saveGate = gate;
        final field = find.byKey(const Key('game-id-callsign-field'));
        await t.enterText(field, 'NewName');
        await t.pumpAndSettle();
        expect(h.writes, isEmpty);
        await t.testTextInput.receiveAction(TextInputAction.done);
        await t.pumpAndSettle();
        expect(h.writes, hasLength(1));
        await t.enterText(field, 'NextName');
        t.widget<TextField>(field).focusNode!.unfocus();
        await t.pumpAndSettle();
        expect(find.byKey(const Key('game-id-callsign-save')), findsNothing);
        expect(h.writes, hasLength(1));
        gate.complete();
        await t.pumpAndSettle();
        expect(h.writes, hasLength(2));
        expect(h.writes.map((w) => w.payload['callsign']), [
          'NewName',
          'NextName',
        ]);
        expect(h.writes.map((w) => w.payload['expectedRevision']), [0, 1]);
        expect(c.callsign, 'NextName');
      } finally {
        if (!gate.isCompleted) gate.complete();
        await t.pumpAndSettle();
        await t.pumpWidget(const SizedBox());
        c.dispose();
        await t.runAsync(h.close);
      }
    },
  );

  testWidgets(
    'failed callsign change restores the confirmed text and reports its reason',
    (t) async {
      final h = _CallsignFixture()..failCode = 'callsign.write_failed';
      h.snapshot = {...h.snapshot, 'callsign': 'OldName', 'mirror': 'synced'};
      final c = GameIdVisibilityController(h.session);
      try {
        await mountGame(t, h, c);
        h.fail = true;
        final field = find.byKey(const Key('game-id-callsign-field'));
        await t.enterText(field, 'NewName');
        await t.testTextInput.receiveAction(TextInputAction.done);
        await t.pumpAndSettle();
        expect(t.widget<TextField>(field).controller!.text, 'OldName');
        expect(
          c.changes.errorKey,
          'settings.privacy.gameId.callsignUnavailable',
        );
        expect(h.writes, hasLength(1));
      } finally {
        await t.pumpWidget(const SizedBox());
        c.dispose();
        await t.runAsync(h.close);
      }
    },
  );
}
