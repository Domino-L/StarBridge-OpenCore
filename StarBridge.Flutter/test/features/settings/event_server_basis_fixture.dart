import 'event_frozen_intent_fixture.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/runtime/community_join_pending_store.dart';
import 'package:starbridge_flutter/app/runtime/community_sharing_recovery.dart';
import 'package:starbridge_flutter/features/settings/community_sharing.dart';
import 'package:starbridge_flutter/features/settings/event_scope_editor.dart';
import 'package:starbridge_flutter/features/settings/event_sharing_controller.dart';

import 'event_sharing_workspace_fixture.dart';

import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_settings.dart';
import 'package:starbridge_flutter/features/settings/privacy_page_drafts.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

import 'community_sharing_test.dart' show SharingFixture;

import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_connection.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import 'local_privacy_page_test.dart' show app, viewport;

const _on = EventSharingChoice(enabled: true, selectedTypes: 47);
const _remote = EventSharingChoice(enabled: true, selectedTypes: 32);
const _off = EventSharingChoice(enabled: false, selectedTypes: 47);

class BasisFixture {
  final h = BasisHarness();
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
    joinedAt: BasisHarness.joined,
  );
  final b = CommunitySharingTarget(
    code: 'B',
    name: 'B',
    joinedAt: BasisHarness.joined,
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

final class BasisHarness {
  BasisHarness({
    Future<void> Function(BridgeEnvelope, BridgeConnection)? onFriendRequest,
  }) {
    final pair = InMemoryBridgeConnection.createPair();
    connection = pair.host;
    session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 4,
    );
    session.acceptHostCapabilities([
      'eventSharing.settings',
      if (onFriendRequest != null) 'friendSharing.settings',
    ]);
    subscription = connection.incoming.listen((request) {
      if (intercept != null) {
        unawaited(intercept!(request));
        return;
      }
      if (onFriendRequest != null &&
          request.name.startsWith('friendSharing.')) {
        unawaited(onFriendRequest(request, connection));
      } else {
        unawaited(reply(request));
      }
    });
    controller = EventSharingController(session);
  }
  static const joined = '2026-09-01T00:00:00.1234567+00:00';
  String joinedAt = joined;
  final codes = ['A', 'B'];
  String subject = 'synthetic-owner';
  String publicationState = 'inactive';
  bool failSave = false;
  String failCode = 'events.write_unconfirmed';
  int revisionStep = 1;
  Future<void> Function()? beforeSave;
  Future<void> Function()? beforeTargetsReply;
  late final BridgeConnection connection;
  late final BridgeClientSession session;
  late final StreamSubscription<BridgeEnvelope> subscription;
  late final EventSharingController controller;
  Future<void> Function(BridgeEnvelope)? intercept;
  final writes = <BridgeEnvelope>[];
  Map<String, Object?> snapshot = {
    'schemaVersion': 1,
    'revision': 0,
    'operationId': null,
    'appliedAt': null,
    'publicationEnabled': false,
    'settings': null,
  };
  Future<void> reply(BridgeEnvelope request) async {
    if (request.name == 'eventSharing.save') {
      writes.add(request);
      await beforeSave?.call();
      if (!failSave) {
        snapshot = {
          'schemaVersion': 1,
          'revision':
              (request.payload['expectedRevision'] as int) + revisionStep,
          'operationId': request.payload['operationId'],
          'appliedAt': DateTime.now().toUtc().toIso8601String(),
          'publicationEnabled': request.payload['publicationEnabled'],
          'settings': request.payload['settings'],
        };
      }
    }
    final failed = request.name == 'eventSharing.save' && failSave;
    final response = BridgeEnvelope(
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
      status: failed ? 'error' : 'ok',
      error: failed
          ? BridgeErrorBody(
              code: failCode,
              message: 'fixture',
              retryable: false,
            )
          : null,
      payload: request.name == 'account.getCurrent'
          ? {'schemaVersion': 1, 'state': 'signedIn'}
          : request.name == 'privacy.communityTargets'
          ? {
              'schemaVersion': 2,
              'primaryFleetCode': null,
              'communities': [
                for (final code in codes)
                  {'code': code, 'name': code, 'joinedAt': joinedAt},
              ],
            }
          : {
              'snapshot': snapshot,
              'state': publicationState,
              'widening': 'available',
            },
    );
    if (request.name == 'privacy.communityTargets') {
      await beforeTargetsReply?.call();
    }
    await connection.send(response);
  }

  Future<void> ready() async {
    for (var i = 0; i < 100 && !controller.canEdit; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(controller.canEdit, isTrue, reason: controller.error);
  }

  Future<void> close() async {
    controller.dispose();
    await subscription.cancel();
    await session.close();
    await connection.close();
  }
}

// The transport has one listener for its entire lifetime. Attachment only
// changes dispatch, so blocked reads cannot stop other requests from arriving.
class BasisHost {
  BasisHost(this.h);
  final BasisHarness h;
  Future<void> Function()? beforeRead;
  void Function()? beforeSave;
  final requests = <BridgeEnvelope>[];
  int conflicts = 0;

  static Future<BasisHost> attach(BasisHarness h) async {
    await h.controller.refresh();
    final host = BasisHost(h);
    h.intercept = host.reply;
    return host;
  }

  bool widens(Map<String, Object?> desired) {
    if (desired['publicationEnabled'] != true) return false;
    final d = desired['settings'] as Map;
    final c = h.snapshot['publicationEnabled'] == true
        ? h.snapshot['settings'] as Map?
        : null;
    int bits(Object? value) => value is Map
        ? EventSharingChoice.fromJson(value.cast()).effectiveTypes
        : 0;
    if (bits(d['room']) & ~bits(c?['room']) != 0) return true;
    for (final row in d['communities'] as List) {
      final old = (c?['communities'] as List? ?? [])
          .where(
            (old) =>
                (old['code'] as String).toLowerCase() ==
                    (row['code'] as String).toLowerCase() &&
                old['joinedAt'] == row['joinedAt'],
          )
          .firstOrNull;
      if (bits(row['choice']) & ~bits(old?['choice']) != 0) return true;
    }
    return false;
  }

  Future<void> reply(BridgeEnvelope request) async {
    if (request.name == 'eventSharing.read') await beforeRead?.call();
    if (request.name == 'eventSharing.save') {
      requests.add(request);
      beforeSave?.call();
      final p = request.payload;
      if (p['expectedRevision'] != h.snapshot['revision'] ||
          p['basisRevision'] != h.snapshot['revision'] && widens(p)) {
        conflicts++;
        await h.connection.send(
          BridgeEnvelope(
            protocolVersion: 1,
            messageType: 'response',
            name: request.name,
            correlationId: request.correlationId,
            sessionGeneration: request.sessionGeneration,
            accountContext: request.accountContext,
            status: 'error',
            error: const BridgeErrorBody(
              code: 'events.conflict',
              message: 'basis stale',
              retryable: false,
            ),
            payload: const {},
          ),
        );
        return;
      }
    }
    await h.reply(request);
  }
}
