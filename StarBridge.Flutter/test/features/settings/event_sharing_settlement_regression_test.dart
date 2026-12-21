import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/runtime/community_join_pending_store.dart';
import 'package:starbridge_flutter/app/runtime/community_sharing_recovery.dart';
import 'package:starbridge_flutter/features/settings/community_sharing.dart';
import 'package:starbridge_flutter/features/settings/event_scope_editor.dart';
import 'package:starbridge_flutter/features/settings/event_sharing_controller.dart';

import 'event_sharing_workspace_fixture.dart';
import 'event_frozen_intent_fixture.dart';

import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_settings.dart';
import 'package:starbridge_flutter/features/settings/privacy_page_drafts.dart';
import 'package:starbridge_flutter/features/settings/privacy_publication_port.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_checkbox_tile.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

import '../../app/community_sharing_flow_test.dart' as join_flow;
import 'event_server_basis_fixture.dart';

import 'community_sharing_test.dart'
    show SharingFixture, target, membershipTime;
import 'event_sharing_controller_test.dart' show Harness;
import 'local_privacy_page_test.dart' show app, viewport;

const _on = EventSharingChoice(enabled: true, selectedTypes: 47);
const _remote = EventSharingChoice(enabled: true, selectedTypes: 32);
const _off = EventSharingChoice(enabled: false, selectedTypes: 47);
const _message = '部分共享因其他设备的改动没有生效，请确认后再保存';

void main() {
  _ninthReview();
  _eighthReview();
  _fifthReview();
  _serverBasisReview();
  testWidgets(
    'CONSENT-STATE #24: R5 B receipt cannot advance the unedited A basis',
    (t) async {
      final f = _Fixture();
      try {
        await f.mount(t);
        f.edit(t, 'A', (c) => c.copyWith(selectedTypes: 43));
        await t.pumpAndSettle();
        f.remoteA();
        expect(await f.h.controller.saveChoices({'B': _off}), isTrue);
        expect(f.h.writes, hasLength(1));
        final save = f.intent.submit();
        await t.pumpAndSettle();
        expect(await save, isFalse);
        expect(f.h.writes, hasLength(1));
        expect(f.actualA, _remote);
        expect(f.recovery.hasRetry(f.membership), isFalse);
        expect(f.recovery.pendingChoice(f.membership)?.events, isNull);
      } finally {
        await f.close(t);
      }
    },
  );

  testWidgets(
    'CONSENT-STATE #26: R6a conflict shows actual values and invalidates retries',
    (t) async {
      final f = _Fixture();
      try {
        await f.mount(t);
        f.edit(t, 'A', (c) => c.copyWith(selectedTypes: 43));
        await t.pumpAndSettle();
        f.seedRefusal();
        f.remoteA();
        final save = f.intent.submit();
        await t.pumpAndSettle();
        expect(await save, isFalse);
        expect(find.text(_message), findsWidgets);
        expect(f.editor(t, 'A').choice, _remote);
        expect(f.h.writes, isEmpty);
        await t.pump(const Duration(seconds: 6));
        await t.pumpAndSettle();
        expect(f.h.writes, isEmpty);
        expect(f.recovery.hasRetry(f.membership), isFalse);
        expect(f.recovery.pendingChoice(f.membership)?.events, isNull);
        f.edit(t, 'A', (c) => c.copyWith(enabled: false));
        await t.pumpAndSettle();
        expect(find.text(_message), findsNothing);
      } finally {
        await f.close(t);
      }
    },
  );

  testWidgets(
    'CONSENT-STATE #26/#24: R6b remote change still permits one closing write',
    (t) async {
      final f = _Fixture();
      try {
        await f.mount(t);
        f.edit(t, 'A', (c) => c.copyWith(enabled: false));
        await t.pumpAndSettle();
        f.seedRefusal();
        f.remoteA();
        final save = f.intent.submit();
        await t.pumpAndSettle();
        expect(await save, isTrue);
        expect(f.actualA.effectiveTypes, 0);
        expect(f.h.writes, hasLength(1));
        await t.pump(const Duration(seconds: 6));
        await t.pumpAndSettle();
        expect(f.h.writes, hasLength(1));
        expect(f.recovery.hasRetry(f.membership), isFalse);
        expect(f.recovery.pendingChoice(f.membership)?.events, isNull);
      } finally {
        await f.close(t);
      }
    },
  );
}

class _Fixture {
  final h = Harness();
  final drafts = PrivacyPageDrafts();
  final intent = FrozenEventIntentFixture();
  late final privacy = LocalPrivacyController(port);
  late final port = SharingFixture()
    ..targets = CommunitySharingTargets(communities: [a, b])
    ..settings = LocalPrivacySettings.editorDefaults.copyWith(
      communities: [a.choice(), b.choice()],
    );
  final a = CommunitySharingTarget(
    code: 'A',
    name: 'A',
    joinedAt: Harness.joined,
  );
  final b = CommunitySharingTarget(
    code: 'B',
    name: 'B',
    joinedAt: Harness.joined,
  );
  (String, String) get membership => communityJoinMembership(a);
  late final recovery = CommunitySharingRecovery(
    privacy: privacy,
    ready: () => true,
    hangarSharing: null,
    accountKey: () => 'fixture-owner',
    pendingStore: null,
    eventController: h.controller,
    readOwner: () async => 'fixture-owner',
    acceptOwner: (owner) => owner == 'fixture-owner',
    currentOwner: () => 'fixture-owner',
    sessionGeneration: () => h.session.activeGeneration,
    isDisposed: () => false,
    promptMembership: () => null,
    onChanged: () {},
    defaultAllowed: (_) => true,
  );

  Future<void> mount(WidgetTester t) async {
    viewport(t, const Size(1280, 900));
    await h.controller.refresh();
    await h.controller.saveChoices({'A': _on, 'B': _on});
    h.writes.clear();
    await privacy.refresh();
    await privacy.refreshCommunityTargets();
    eventExplicitSave[h.session] = recovery.saveExplicitEvents;
    await t.pumpWidget(
      app(
        PrivacyDraftScope(
          drafts: drafts,
          child: EventSharingTestWorkspace(session: h.session),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  EventScopeEditor editor(WidgetTester t, String code) => t
      .widgetList<EventScopeEditor>(find.byType(EventScopeEditor))
      .singleWhere((e) => e.scopeKey == 'event-$code');

  void edit(WidgetTester t, String code, EventSharingChoiceEdit change) =>
      intent.capture(t, code, change);

  void seedRefusal() {
    recovery.rememberPending(
      'fixture-owner',
      a,
      const PendingJoinChoice(events: _off, explicitEvents: true),
    );
    // Defer does not send; the explicit lane must invalidate this real timer.
    recovery.saveEvents('fixture-owner', a, _off, defer: true);
    expect(recovery.hasRetry(membership), isTrue);
  }

  void remoteA() {
    final settings = h.snapshot['settings'] as Map;
    h.snapshot = {
      ...h.snapshot,
      'revision': (h.snapshot['revision'] as int) + 1,
      'settings': {
        ...settings,
        'communities': [
          for (final row in settings['communities'] as List)
            {...row as Map, if (row['code'] == 'A') 'choice': _remote.toJson()},
        ],
      },
    };
  }

  EventSharingChoice get actualA => EventSharingChoice.fromJson(
    (((h.snapshot['settings'] as Map)['communities'] as List)
                .cast<Map>()
                .singleWhere((r) => r['code'] == 'A')['choice']
            as Map)
        .cast(),
  );

  Future<void> close(WidgetTester t) async {
    eventExplicitSave[h.session] = null;
    recovery.dispose();
    await t.pumpWidget(const SizedBox.shrink());
    drafts.dispose();
    privacy.dispose();
    await t.runAsync(h.close);
    await port.close();
  }
}

void _fifthReview() {
  testWidgets(
    'CONSENT-STATE #26/#24: R8 refresh keeps each edited scope basis',
    (t) async {
      final f = _Fixture();
      try {
        await f.mount(t);
        f.edit(t, 'A', (c) => c.copyWith(selectedTypes: 43));
        await t.pumpAndSettle();
        f.remoteA();
        await t.pump(const Duration(seconds: 16));
        await t.pumpAndSettle();
        f.edit(t, 'B', (c) => c.copyWith(enabled: false));
        final save = f.intent.submit();
        await t.pumpAndSettle();
        expect(await save, isFalse);
        expect(f.actualA.effectiveTypes, 32);
        expect(f.editor(t, 'B').choice.effectiveTypes, 0);
        expect(find.text(_message), findsWidgets);
      } finally {
        await f.close(t);
      }
    },
  );

  testWidgets(
    'CONSENT-STATE #26: R9 host conflict clears journal and restart retries',
    (t) async {
      final f = _Fixture();
      final directory = Directory(
        '${Directory.current.path}/_cx-r9-${DateTime.now().microsecondsSinceEpoch}',
      )..createSync();
      final store = CommunityJoinPendingStore(
        File('${directory.path}/pending.json'),
      );
      final recovery = _journalRecovery(f, store);
      try {
        await f.mount(t);
        EventSaveOutcome? outcome;
        eventExplicitSave[f.h.session] = (owner, choices, save) async {
          outcome = await recovery.saveExplicitEvents(owner, choices, save);
          return outcome!;
        };
        recovery.rememberPending(
          'fixture-owner',
          f.a,
          const PendingJoinChoice(events: _off, explicitEvents: true),
        );
        await recovery.saveEvents('fixture-owner', f.a, _off, defer: true);
        f.edit(t, 'A', (c) => c.copyWith(enabled: false));
        f.h.beforeSave = () async {
          f.remoteA();
        };
        f.h.failSave = true;
        f.h.failCode = 'events.conflict';
        final save = f.intent.submit();
        await t.pumpAndSettle();
        expect(await save, isFalse);
        expect(outcome, EventSaveOutcome.conflict);
        expect(find.text(_message), findsWidgets);
        expect(f.editor(t, 'A').choice, _remote);
        expect(recovery.hasRetry(f.membership), isFalse);
        expect(recovery.pendingChoice(f.membership)?.events, isNull);
        expect(store.read('fixture-owner'), isEmpty);
        final attempts = f.h.writes.length;
        recovery.dispose();
        final restarted = _journalRecovery(f, store);
        try {
          await restarted.restore('fixture-owner');
          await t.pump(const Duration(seconds: 16));
          await t.pumpAndSettle();
          expect(f.h.writes, hasLength(attempts));
          expect(f.actualA, _remote);
        } finally {
          restarted.dispose();
        }
      } finally {
        recovery.dispose();
        await f.close(t);
        directory.deleteSync(recursive: true);
      }
    },
  );

  testWidgets(
    'CONSENT-STATE #26: R9b known conflict survives unavailable owner read',
    (t) async {
      final f = _Fixture();
      final directory = Directory(
        '${Directory.current.path}/_cx-r9b-${DateTime.now().microsecondsSinceEpoch}',
      )..createSync();
      final store = CommunityJoinPendingStore(
        File('${directory.path}/pending.json'),
      );
      var unavailable = false;
      final recovery = _journalRecovery(
        f,
        store,
        readOwner: () async => unavailable ? null : 'fixture-owner',
      );
      try {
        await f.mount(t);
        eventExplicitSave[f.h.session] = recovery.saveExplicitEvents;
        recovery.rememberPending(
          'fixture-owner',
          f.a,
          const PendingJoinChoice(events: _off, explicitEvents: true),
        );
        f.h.beforeSave = () async {
          f.remoteA();
          unavailable = true;
        };
        f.h.failSave = true;
        f.h.failCode = 'events.conflict';
        expect(
          await f.h.controller.saveChoicesOutcome({'A': _off}),
          EventSaveOutcome.conflict,
        );
        expect(recovery.pendingChoice(f.membership)?.events, isNull);
        expect(recovery.hasRetry(f.membership), isFalse);
        expect(store.read('fixture-owner'), isEmpty);
      } finally {
        recovery.dispose();
        await f.close(t);
        directory.deleteSync(recursive: true);
      }
    },
  );

  testWidgets(
    'CONSENT-STATE #26/#24: R9c failed intersection retries only the narrowed choice',
    (t) async {
      final f = _Fixture();
      try {
        await f.mount(t);
        f.edit(t, 'A', (c) => c.copyWith(selectedTypes: 11));
        await t.pumpAndSettle();
        f.remoteA();
        f.h.failSave = true;
        final save = f.intent.submit();
        await t.pumpAndSettle();
        expect(await save, isFalse);
        expect(find.text(_message), findsWidgets);
        expect(f.editor(t, 'A').choice, _remote);
        expect(
          f.recovery.pendingChoice(f.membership)?.events?.effectiveTypes,
          0,
        );
        f.h.failSave = false;
        await t.pump(const Duration(seconds: 6));
        await t.pumpAndSettle();
        expect(f.actualA.effectiveTypes, 0);
        expect(f.h.writes, hasLength(2));
        expect(f.recovery.pendingChoice(f.membership)?.events, isNull);
      } finally {
        await f.close(t);
      }
    },
  );

  testWidgets(
    'CONSENT-STATE #28: R10 positive recovery retains original membership',
    (t) async {
      final f = _Fixture();
      try {
        await f.mount(t);
        f.recovery.rememberPending(
          'fixture-owner',
          f.a,
          const PendingJoinChoice(events: _on, explicitEvents: true),
        );
        f.h.joinedAt = '2026-10-01T00:00:00Z';
        expect(await f.recovery.saveEvents('fixture-owner', f.a, _on), isFalse);
        expect(f.h.writes, isEmpty);
        expect(f.recovery.pendingChoice(f.membership)?.events, isNull);
        expect(f.recovery.hasRetry(f.membership), isFalse);
      } finally {
        await f.close(t);
      }
    },
  );

  testWidgets(
    'CONSENT-STATE #24/#26: R11 invalidated A preserves queued B withdrawal',
    (t) async {
      final f = _Fixture();
      final entered = Completer<void>();
      final release = Completer<void>();
      try {
        await f.mount(t);
        eventExplicitSave[f.h.session] = (owner, choices, save) => f.recovery
            .saveExplicitEvents(owner, choices, (observe, current) async {
              if (!entered.isCompleted) {
                entered.complete();
                await release.future;
              }
              return save(observe, current);
            });
        final first = f.h.controller.saveChoicesOutcome({
          'A': const EventSharingChoice(enabled: true, selectedTypes: 43),
        });
        await entered.future;
        final second = f.h.controller.saveChoicesOutcome({'A': _on, 'B': _off});
        f.remoteA();
        release.complete();
        expect(await first, EventSaveOutcome.conflict);
        expect(await second, EventSaveOutcome.conflict);
        expect(f.actualA, _remote);
        expect(f.h.controller.choice('B').effectiveTypes, 0);
        expect(f.h.writes, hasLength(1));
        expect(f.recovery.hasRetry(f.membership), isFalse);
      } finally {
        if (!release.isCompleted) release.complete();
        await f.close(t);
      }
    },
  );
}

CommunitySharingRecovery _journalRecovery(
  _Fixture f,
  CommunityJoinPendingStore store, {
  Future<String?> Function()? readOwner,
}) => CommunitySharingRecovery(
  privacy: f.privacy,
  ready: () => true,
  hangarSharing: null,
  accountKey: () => 'fixture-owner',
  pendingStore: store,
  eventController: f.h.controller,
  readOwner: readOwner ?? () async => 'fixture-owner',
  acceptOwner: (owner) => owner == 'fixture-owner',
  currentOwner: () => 'fixture-owner',
  sessionGeneration: () => f.h.session.activeGeneration,
  isDisposed: () => false,
  promptMembership: () => null,
  onChanged: () {},
  defaultAllowed: (_) => true,
);

CommunitySharingRecovery _basisJournalRecovery(
  BasisFixture f,
  CommunityJoinPendingStore store, {
  Future<String?> Function()? readOwner,
}) => CommunitySharingRecovery(
  privacy: f.privacy,
  ready: () => true,
  hangarSharing: null,
  accountKey: () => 'fixture-owner',
  pendingStore: store,
  eventController: f.h.controller,
  readOwner: readOwner ?? () async => 'fixture-owner',
  acceptOwner: (owner) => owner == 'fixture-owner',
  currentOwner: () => 'fixture-owner',
  sessionGeneration: () => f.h.session.activeGeneration,
  isDisposed: () => false,
  promptMembership: () => null,
  onChanged: () {},
  defaultAllowed: (_) => true,
);

void _serverBasisReview() {
  testWidgets(
    'F1: revision-zero scope sends basis 0 and host conflict writes only intersection',
    (t) async {
      final f = BasisFixture();
      final host = await BasisHost.attach(f.h);
      try {
        viewport(t, const Size(1280, 900));
        await f.privacy.refresh();
        await f.privacy.refreshCommunityTargets();
        eventExplicitSave[f.h.session] = f.recovery.saveExplicitEvents;
        await t.pumpWidget(
          app(
            PrivacyDraftScope(
              drafts: f.drafts,
              child: EventSharingTestWorkspace(session: f.h.session),
            ),
          ),
        );
        await t.pumpAndSettle();
        f.edit(t, 'A', (c) => c.copyWith(enabled: true));
        await t.pumpAndSettle();
        f.h.snapshot = {
          'schemaVersion': 1,
          'revision': 1,
          'operationId': '11111111111111111111111111111111',
          'appliedAt': '2026-12-05T00:00:00Z',
          'publicationEnabled': true,
          'settings': {
            'room': _on.toJson(),
            'communities': [
              for (final code in ['A', 'B'])
                {
                  'code': code,
                  'joinedAt': Harness.joined,
                  'choice': _off.toJson(),
                },
            ],
          },
        };
        await t.pump(const Duration(seconds: 16));
        await t.pumpAndSettle();
        f.edit(t, 'room', (c) => c.copyWith(enabled: false));
        final saving = f.intent.submit();
        await t.pumpAndSettle();
        expect(await saving, isFalse);
        expect(host.requests.first.payload['basisRevision'], 0);
        expect(host.conflicts, 1);
        expect(host.requests.last.payload['basisRevision'], 1);
        expect(f.actualA.effectiveTypes, 0);
        expect(f.editor(t, 'room').choice.effectiveTypes, 0);
        expect(f.editor(t, 'A').choice.effectiveTypes, 0);
        expect(find.text(_message), findsWidgets);
      } finally {
        await f.close(t);
      }
    },
  );

  testWidgets(
    'F2: conflict deletes matching journal before blocked read and restart sends nothing',
    (t) async {
      final f = BasisFixture();
      final directory = Directory(
        '${Directory.current.path}/_cx-f2-${DateTime.now().microsecondsSinceEpoch}',
      )..createSync();
      final store = CommunityJoinPendingStore(
        File('${directory.path}/pending.json'),
      );
      final recovery = _basisJournalRecovery(f, store);
      final entered = Completer<void>(), release = Completer<void>();
      BasisHost? host;
      try {
        await f.mount(t);
        host = await BasisHost.attach(f.h);
        final server = host;
        eventExplicitSave[f.h.session] = recovery.saveExplicitEvents;
        recovery.rememberPending(
          'fixture-owner',
          f.a,
          const PendingJoinChoice(events: _off, explicitEvents: true),
        );
        f.edit(t, 'A', (c) => c.copyWith(enabled: false));
        server.beforeSave = () {
          server.beforeSave = null;
          f.remoteA();
          server.beforeRead = () async {
            if (!entered.isCompleted) entered.complete();
            await release.future;
          };
        };
        final saving = f.intent.submit();
        // Bound entry to readback to one second, well below the 15s bridge timeout.
        for (var i = 0; i < 100 && !entered.isCompleted; i++) {
          await t.pump(const Duration(milliseconds: 10));
        }
        expect(entered.isCompleted, isTrue);
        expect(server.requests.single.payload['basisRevision'], 1);
        expect(store.read('fixture-owner'), isEmpty);
        final restarted = _basisJournalRecovery(f, store);
        try {
          await restarted.restore('fixture-owner');
          await t.pump(const Duration(seconds: 6));
          expect(server.requests, hasLength(1));
        } finally {
          restarted.dispose();
        }
        // Assert restart safety first, then deliberately expire the blocked read.
        await t.pump(const Duration(seconds: 16));
        server.beforeRead = null;
        release.complete();
        await t.pumpAndSettle();
        expect(await saving, isFalse);
        // The blocked readback outlived the bridge timeout while the app was
        // restarted, so there is no authoritative value to intersect with:
        // nothing is written blind and the remote choice stands.
        expect(server.requests, hasLength(1));
        expect(f.actualA.effectiveTypes, 32);
        expect(find.text(_message), findsWidgets);
        expect(store.read('fixture-owner'), isEmpty);
      } finally {
        if (!release.isCompleted) release.complete();
        recovery.dispose();

        await f.close(t);
        directory.deleteSync(recursive: true);
      }
    },
  );

  testWidgets(
    'F3: positive restart waits for confirmation and unknown basis is null',
    (t) async {
      final f = BasisFixture();
      final directory = Directory(
        '${Directory.current.path}/_cx-f3-${DateTime.now().microsecondsSinceEpoch}',
      )..createSync();
      final store = CommunityJoinPendingStore(
        File('${directory.path}/pending.json'),
      );
      final recovery = _basisJournalRecovery(f, store);
      BasisHost? host;
      try {
        await f.mount(t);
        await f.h.controller.saveChoices({'A': _off});
        host = await BasisHost.attach(f.h);
        store.replace('fixture-owner', {
          f.membership: const PendingJoinChoice(events: _on, automatic: true),
        });
        await recovery.restore('fixture-owner');
        await t.pump(const Duration(seconds: 6));
        expect(host.requests, isEmpty);
        expect(recovery.isRecovered(f.membership), isTrue);
        // Probe the real recovered request path: the enforcing host rejects null widening.
        expect(
          await f.h.controller.saveChoicesOutcome(
            {'A': _on},
            recoveredWithoutBasis: true,
            retryCurrent: () => true,
            originalMemberships: {'A': Harness.joined},
          ),
          EventSaveOutcome.conflict,
        );
        expect(
          host.requests.single.payload.containsKey('basisRevision'),
          isTrue,
        );
        expect(host.requests.single.payload['basisRevision'], isNull);
        expect(host.conflicts, 1);
        expect(f.actualA.effectiveTypes, 0);
        // Rule A: a disk-restored pending item never adopts the current
        // revision as its basis, so it cannot widen on its own.
        expect(await recovery.saveEvents('fixture-owner', f.a, _on), isFalse);
        expect(host.requests.last.payload['basisRevision'], isNull);
        expect(host.conflicts, 2);
        expect(f.actualA.effectiveTypes, 0);
        expect(store.read('fixture-owner'), isEmpty);
      } finally {
        recovery.dispose();

        await f.close(t);
        directory.deleteSync(recursive: true);
      }
    },
  );

  testWidgets(
    'F4: join dialog preserves captured null basis and presents conflict readback',
    (t) async {
      viewport(t, const Size(1280, 1200));
      final events = BasisHarness()..joinedAt = membershipTime;
      events.codes
        ..clear()
        ..addAll(['A', 'B']);
      final host = await BasisHost.attach(events);
      var failRead = true;
      events.intercept = (request) async {
        if (failRead && request.name == 'eventSharing.read') {
          await events.connection.send(
            BridgeEnvelope(
              protocolVersion: 1,
              messageType: 'response',
              name: request.name,
              correlationId: request.correlationId,
              sessionGeneration: request.sessionGeneration,
              status: 'error',
              payload: const {},
              error: const BridgeErrorBody(
                code: 'events.read_failed',
                message: 'fixture',
                retryable: false,
              ),
            ),
          );
        } else {
          await host.reply(request);
        }
      };
      final flow = await join_flow.Harness.create(
        t,
        eventSession: events.session,
      );
      try {
        flow.port.targets = CommunitySharingTargets(
          primaryFleetCode: 'A',
          communities: [target('A'), target('B')],
        );
        await flow.controller.refresh();
        await flow.settle(t);
        expect(
          find.byKey(const Key('community-sharing-dialog')),
          findsOneWidget,
        );
        expect(
          t
              .widget<StarBridgeCheckboxTile>(
                find.byKey(const Key('community-sharing-events')),
              )
              .value,
          isTrue,
        );
        // Another device closes B; the real flow controller polls while the
        // original confirmation remains open with its positive preselection.
        failRead = false;
        events.snapshot = {
          'schemaVersion': 1,
          'revision': 2,
          'operationId': '22222222222222222222222222222222',
          'appliedAt': '2026-12-06T00:00:00Z',
          'publicationEnabled': true,
          'settings': {
            'room': _off.toJson(),
            'communities': [
              for (final code in ['A', 'B'])
                {
                  'code': code,
                  'joinedAt': membershipTime,
                  'choice': _off.toJson(),
                },
            ],
          },
        };
        await t.pump(const Duration(seconds: 16));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('community-sharing-confirm')));
        await flow.settle(t);
        expect(
          host.requests.first.payload.containsKey('basisRevision'),
          isTrue,
        );
        expect(host.requests.first.payload['basisRevision'], isNull);
        expect(host.conflicts, 1);
        expect(find.text(_message), findsWidgets);
        expect(
          t
              .widget<StarBridgeCheckboxTile>(
                find.byKey(const Key('community-sharing-events')),
              )
              .value,
          isFalse,
        );
        final rows =
            (events.snapshot['settings'] as Map)['communities'] as List;
        expect(
          EventSharingChoice.fromJson(
            (rows.cast<Map>().singleWhere((row) => row['code'] == 'B')['choice']
                    as Map)
                .cast(),
          ).effectiveTypes,
          0,
        );
        // A later widening is a fresh confirmation of the displayed revision.
        await t.ensureVisible(
          find.byKey(const Key('community-sharing-events')),
        );
        await t.tap(find.byKey(const Key('community-sharing-events')));
        await t.pump();
        await t.tap(find.byKey(const Key('community-sharing-confirm')));
        await flow.settle(t);
        expect(host.requests.last.payload['basisRevision'], 2);
        expect(host.conflicts, 1);
      } finally {
        await flow.dispose(t);
        await t.runAsync(events.close);
        await flow.port.close();
      }
    },
  );
}

void _eighthReview() {
  testWidgets(
    'F6: recovered positive review keeps null basis and conflict readback requires fresh consent',
    (t) async {
      viewport(t, const Size(1280, 1200));
      final directory = Directory(
        '${Directory.current.path}/_cx-f6-${DateTime.now().microsecondsSinceEpoch}',
      )..createSync();
      final store = CommunityJoinPendingStore(
        File('${directory.path}/pending.json'),
      );
      final events = BasisHarness()..joinedAt = membershipTime;
      final owner = jsonEncode(
        const BridgeAccountContext(
          environment: 'test',
          authority: 'scm',
          subject: 'synthetic-owner',
        ).toJson(),
      );
      store.replace(owner, {
        ('b', membershipTime): const PendingJoinChoice(
          events: _on,
          explicitEvents: true,
        ),
      });
      events.snapshot = {
        'schemaVersion': 1,
        'revision': 2,
        'operationId': '22222222222222222222222222222222',
        'appliedAt': '2026-12-06T00:00:00Z',
        'publicationEnabled': true,
        'settings': {
          'room': _off.toJson(),
          'communities': [
            for (final code in ['A', 'B'])
              {
                'code': code,
                'joinedAt': membershipTime,
                'choice': _off.toJson(),
              },
          ],
        },
      };
      final host = await BasisHost.attach(events);
      final flow = await join_flow.Harness.create(
        t,
        eventSession: events.session,
        pendingStore: store,
      );
      try {
        flow.port.targets = CommunitySharingTargets(
          primaryFleetCode: 'A',
          communities: [target('A'), target('B')],
        );
        flow.port.settings = flow.port.settings.copyWith(
          communities: [target('A').choice(), target('B').choice()],
        );
        await flow.controller.refresh();
        await flow.settle(t);
        expect(host.requests, isEmpty);
        flow.controller.requestCommunityConfirmation!.call();
        await flow.settle(t);
        expect(
          t
              .widget<StarBridgeCheckboxTile>(
                find.byKey(const Key('community-sharing-events')),
              )
              .value,
          isTrue,
        );
        await t.tap(find.byKey(const Key('community-sharing-confirm')));
        await flow.settle(t);
        expect(
          host.requests.first.payload.containsKey('basisRevision'),
          isTrue,
        );
        expect(host.requests.first.payload['basisRevision'], isNull);
        expect(host.conflicts, 1);
        expect(events.writes, isEmpty);
        expect(find.text(_message), findsWidgets);
        expect(
          t
              .widget<StarBridgeCheckboxTile>(
                find.byKey(const Key('community-sharing-events')),
              )
              .value,
          isFalse,
        );
        final rows =
            (events.snapshot['settings'] as Map)['communities'] as List;
        expect(
          (rows.cast<Map>().singleWhere((r) => r['code'] == 'B')['choice']
              as Map)['enabled'],
          isFalse,
        );
        await t.ensureVisible(
          find.byKey(const Key('community-sharing-events')),
        );
        await t.tap(find.byKey(const Key('community-sharing-events')));
        await t.pump();
        await t.tap(find.byKey(const Key('community-sharing-confirm')));
        await flow.settle(t);
        expect(host.requests.last.payload['basisRevision'], 2);
        expect(host.conflicts, 1);
        expect(events.writes, hasLength(1));
      } finally {
        await flow.dispose(t);
        await t.runAsync(events.close);
        await flow.port.close();
        directory.deleteSync(recursive: true);
      }
    },
  );

  testWidgets(
    'F7: narrowing one scope preserves authoritative publication and every untouched scope',
    (t) async {
      final f = BasisFixture();
      try {
        await f.mount(t);
        final host = await BasisHost.attach(f.h);
        for (final enabled in [false, true]) {
          f.h.snapshot = {
            ...f.h.snapshot,
            'revision': (f.h.snapshot['revision'] as int) + 1,
            'publicationEnabled': enabled,
            'settings': {
              'room': _on.toJson(),
              'communities': [
                {
                  'code': 'A',
                  'joinedAt': BasisHarness.joined,
                  'choice': _on.toJson(),
                },
                {
                  'code': 'B',
                  'joinedAt': BasisHarness.joined,
                  'choice': _off.toJson(),
                },
              ],
            },
          };
          await f.h.controller.refresh();
          final before = f.h.snapshot['settings'] as Map;
          expect(f.h.controller.choice('A').enabled, enabled);
          expect(
            await f.h.controller.saveChoicesOutcome({null: _off}),
            EventSaveOutcome.saved,
          );
          final payload = host.requests.last.payload;
          expect(payload['publicationEnabled'], enabled);
          expect(
            (payload['settings'] as Map)['communities'],
            before['communities'],
          );
          expect((payload['settings'] as Map)['room'], _off.toJson());
          expect(f.h.snapshot['publicationEnabled'], enabled);
          expect(host.conflicts, 0);
        }
        // Rule B's only exception: when every scope is off after this save, the
        // global switch closes with it (narrowing is always allowed).
        expect(
          await f.h.controller.saveChoicesOutcome({'A': _off}),
          EventSaveOutcome.saved,
        );
        expect(host.requests.last.payload['publicationEnabled'], isFalse);
        // Fresh manual activation must not revive dormant grants in other scopes.
        f.h.snapshot = {
          ...f.h.snapshot,
          'publicationEnabled': false,
          'revision': (f.h.snapshot['revision'] as int) + 1,
          'settings': {
            'room': _on.toJson(),
            'communities': [
              {
                'code': 'A',
                'joinedAt': BasisHarness.joined,
                'choice': _on.toJson(),
              },
              {
                'code': 'B',
                'joinedAt': BasisHarness.joined,
                'choice': _off.toJson(),
              },
            ],
          },
        };
        await f.h.controller.refresh();
        expect(
          await f.h.controller.saveChoicesOutcome({'B': _on}),
          EventSaveOutcome.saved,
        );
        expect(f.h.snapshot['publicationEnabled'], isTrue);
        expect(f.h.controller.choice(null).effectiveTypes, 0);
        expect(f.h.controller.choice('A').effectiveTypes, 0);
        expect(f.h.controller.choice('B'), _on);
        // Same-snapshot rule: the server changes after the client's snapshot.
        // The CAS on the stale revision fails and the stale copied values
        // (publication on, A off) never land.
        final conflictsBefore = host.conflicts;
        final requestsBefore = host.requests.length;
        final staleRevision = f.h.snapshot['revision'] as int;
        host.beforeSave = () {
          host.beforeSave = null;
          f.h.snapshot = {
            ...f.h.snapshot,
            'publicationEnabled': false,
            'revision': staleRevision + 1,
            'settings': {
              'room': _off.toJson(),
              'communities': [
                {
                  'code': 'A',
                  'joinedAt': BasisHarness.joined,
                  'choice': _on.toJson(),
                },
                {
                  'code': 'B',
                  'joinedAt': BasisHarness.joined,
                  'choice': _on.toJson(),
                },
              ],
            },
          };
        };
        await f.h.controller.saveChoicesOutcome({'B': _off});
        final sent = host.requests.skip(requestsBefore).toList();
        expect(sent.first.payload['expectedRevision'], staleRevision);
        expect(host.conflicts, conflictsBefore + 1);
        for (final later in sent.skip(1)) {
          expect(later.payload['expectedRevision'], isNot(staleRevision));
        }
        expect(f.h.snapshot['publicationEnabled'], isFalse);
        final communities =
            (f.h.snapshot['settings'] as Map)['communities'] as List;
        expect((communities.first as Map)['choice'], _on.toJson());
      } finally {
        await f.close(t);
      }
    },
  );
}

class _DefaultBasisPrivacyFixture extends SharingFixture {
  @override
  Future<PrivacyPublicationView> publication(
    String action, {
    int? revision,
    bool firstOfficialDefault = false,
  }) async => PrivacyPublicationView(
    publicationState,
    revision: this.revision,
    firstUseRequired: false,
  );
}

void _ninthReview() {
  testWidgets(
    'F8: Host prunes the last grant, save closes publication and later defaults do not write',
    (t) async {
      final f = BasisFixture();
      try {
        await f.mount(t);
        f.h.snapshot = {
          ...f.h.snapshot,
          'publicationEnabled': true,
          'settings': {
            'room': _on.toJson(),
            'communities': [
              {
                'code': 'A',
                'joinedAt': BasisHarness.joined,
                'choice': _on.toJson(),
              },
              {
                'code': 'B',
                'joinedAt': BasisHarness.joined,
                'choice': _off.toJson(),
              },
            ],
          },
        };
        await f.h.controller.refresh();
        final host = await BasisHost.attach(f.h);
        final saves = <BridgeEnvelope>[];
        f.h.intercept = (request) async {
          if (request.name != 'eventSharing.save') return host.reply(request);
          saves.add(request);
          // Departure is between the editor read and Host verification, with no
          // event revision advance. The real Host prunes A and closes the switch.
          expect(request.payload['expectedRevision'], f.h.snapshot['revision']);
          expect(request.payload['publicationEnabled'], isTrue);
          f.h.codes.remove('A');
          final sent = request.payload['settings'] as Map;
          final rows = (sent['communities'] as List)
              .where((row) => row['code'] != 'A')
              .toList();
          f.h.snapshot = {
            ...f.h.snapshot,
            'revision': (request.payload['expectedRevision'] as int) + 1,
            'operationId': request.payload['operationId'],
            'publicationEnabled': false,
            'settings': {'room': sent['room'], 'communities': rows},
          };
          await f.h.connection.send(
            BridgeEnvelope(
              protocolVersion: 1,
              messageType: 'response',
              name: request.name,
              correlationId: request.correlationId,
              sessionGeneration: request.sessionGeneration,
              accountContext: request.accountContext,
              status: 'ok',
              payload: {
                'snapshot': f.h.snapshot,
                'state': 'inactive',
                'widening': 'available',
              },
            ),
          );
        };
        expect(
          await f.h.controller.saveChoicesOutcome({null: _off}),
          EventSaveOutcome.saved,
        );
        expect(f.h.controller.snapshot!['publicationEnabled'], isFalse);
        expect(f.h.controller.error, isNull);
        f.h.codes.add('C');
        final c = CommunitySharingTarget(
          code: 'C',
          name: 'C',
          joinedAt: BasisHarness.joined,
        );
        expect(
          await f.h.controller.saveJoinedCommunityChoice(
            c,
            _on,
            preserveExisting: true,
            basisRevision: f.h.snapshot['revision'] as int,
          ),
          isTrue,
        );
        expect(saves, hasLength(1));
        expect(f.h.controller.hasCommunityChoice(c), isFalse);
        expect(f.h.snapshot['publicationEnabled'], isFalse);
      } finally {
        await f.close(t);
      }
    },
  );

  for (final missingRow in [false, true]) {
    testWidgets(
      'F9: event directory follows privacy directory; ${missingRow ? "missing row" : "new membership"} captures a non-null basis before admission',
      (t) async {
        final events = BasisHarness()..joinedAt = membershipTime;
        events.codes
          ..clear()
          ..add('A');
        events.snapshot = {
          'schemaVersion': 1,
          'revision': 3,
          'operationId': '33333333333333333333333333333333',
          'appliedAt': '2026-12-06T00:00:00Z',
          'publicationEnabled': true,
          'settings': {
            'room': _on.toJson(),
            'communities': [
              {'code': 'A', 'joinedAt': membershipTime, 'choice': _on.toJson()},
            ],
          },
        };
        final host = await BasisHost.attach(events);
        final flow = await join_flow.Harness.create(
          t,
          eventSession: events.session,
          fixture: _DefaultBasisPrivacyFixture(),
        );
        try {
          flow.port.targets = CommunitySharingTargets(
            communities: [target('A')],
          );
          await flow.controller.refresh();
          await flow.settle(t);
          expect(host.requests, isEmpty);
          final joined = DateTime.now()
              .toUtc()
              .add(const Duration(seconds: 1))
              .toIso8601String();
          final b = CommunitySharingTarget(
            code: 'B',
            name: 'B',
            joinedAt: joined,
          );
          flow.port.targets = CommunitySharingTargets(
            communities: [target('A'), b],
          );
          if (missingRow) {
            flow.port.settings = flow.port.settings.copyWith(
              communities: [
                target('A').choice(fields: 1),
                b.choice(fields: 15),
              ],
            );
          }
          // The flow's event controller still has only A. Its next directory read
          // is also stale in the missing-row path, while privacy already sees B.
          var staleDirectory = missingRow;
          events.intercept = (request) async {
            if (request.name == 'privacy.communityTargets') {
              if (staleDirectory) {
                staleDirectory = false;
              } else {
                await events.connection.send(
                  BridgeEnvelope(
                    protocolVersion: 1,
                    messageType: 'response',
                    name: request.name,
                    correlationId: request.correlationId,
                    sessionGeneration: request.sessionGeneration,
                    accountContext: request.accountContext,
                    status: 'ok',
                    payload: {
                      'schemaVersion': 2,
                      'primaryFleetCode': null,
                      'communities': [
                        {'code': 'A', 'name': 'A', 'joinedAt': membershipTime},
                        {'code': 'B', 'name': 'B', 'joinedAt': joined},
                      ],
                    },
                  ),
                );
                return;
              }
            }
            await host.reply(request);
          };
          flow.memberships.value++;
          await t.pump(const Duration(milliseconds: 100));
          await flow.settle(t);
          final write = host.requests.single.payload;
          expect(write['basisRevision'], 3);
          expect(write['expectedRevision'], 3);
          expect(write['publicationEnabled'], isTrue);
          expect(host.conflicts, 0);
          final rows =
              (events.snapshot['settings'] as Map)['communities'] as List;
          expect(rows.where((row) => row['code'] == 'A').single, {
            'code': 'A',
            'joinedAt': membershipTime,
            'choice': _on.toJson(),
          });
          expect(
            rows.where((row) => row['code'] == 'B').single['choice'],
            _on.toJson(),
          );
          flow.memberships.value++;
          await t.pump(const Duration(milliseconds: 100));
          await flow.settle(t);
          expect(host.requests, hasLength(1));
        } finally {
          await flow.dispose(t);
          await t.runAsync(events.close);
          await flow.port.close();
        }
      },
    );
  }
}
