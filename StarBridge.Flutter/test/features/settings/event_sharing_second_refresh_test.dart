import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/settings/event_scope_editor.dart';
import 'package:starbridge_flutter/features/settings/event_sharing_controller.dart';
import 'package:starbridge_flutter/features/settings/event_sharing_page.dart';
import 'package:starbridge_flutter/features/settings/privacy_page_drafts.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_connection.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import 'local_privacy_page_test.dart' show app, viewport;

const _on = EventSharingChoice(enabled: true, selectedTypes: 47);

void main() {
  for (final revisionChanges in [false, true]) {
    testWidgets(
      'CONSENT-STATE #26: second refresh rejects old A=43 draft after '
      'remote A=32 and B departure (revisionChanges=$revisionChanges)',
      (tester) async {
        await _exercise(
          tester,
          initial: {'A': _on, 'B': _on},
          scope: 'A',
          edit: (choice) => choice.copyWith(selectedTypes: 43),
          duringRead: (h) {
            final settings = h.snapshot['settings'] as Map;
            h.snapshot = {
              ...h.snapshot,
              if (revisionChanges) 'revision': 2,
              'settings': {
                ...settings,
                'communities': [
                  for (final row in settings['communities'] as List)
                    if (row['code'] == 'A')
                      {
                        ...row as Map,
                        'choice': _on.copyWith(selectedTypes: 32).toJson(),
                      }
                    else
                      row,
                ],
              },
            };
            h.codes.remove('B');
          },
          verify: (h, drafts, saved) {
            expect(saved, isFalse);
            expect(h.writes, hasLength(1), reason: 'No stale draft write.');
            final rows = (h.snapshot['settings'] as Map)['communities'] as List;
            expect(
              (rows.first as Map)['choice'],
              _on.copyWith(selectedTypes: 32).toJson(),
            );
            expect(
              drafts.conflict('event-choices'),
              PrivacyDraftConflict.savedElsewhere,
            );
          },
        );
      },
    );
  }

  for (final rejoin in [false, true]) {
    testWidgets(
      'CONSENT-STATE #28: second refresh rejects pure room expansion after '
      'displayed membership ${rejoin ? "rejoin" : "departure"}',
      (tester) async {
        await _exercise(
          tester,
          initial: {'A': _on},
          scope: 'room',
          edit: (choice) => choice.copyWith(enabled: true),
          duringRead: (h) {
            if (rejoin) {
              h.joinedAt = '2026-12-05T00:00:00Z';
            } else {
              h.codes.remove('B');
            }
          },
          verify: (h, drafts, saved) {
            expect(saved, isFalse);
            expect(h.writes, hasLength(1), reason: 'Expansion must not write.');
            expect(
              drafts.conflict('event-choices'),
              PrivacyDraftConflict.membershipsChanged,
            );
          },
        );
      },
    );
  }

  testWidgets(
    'CONSENT-STATE #26/#28: last scope closes with same-operation receipt '
    'after B departure and host row pruning',
    (tester) async {
      await _exercise(
        tester,
        initial: {null: _on},
        scope: 'room',
        edit: (choice) => choice.copyWith(enabled: false),
        duringRead: (h) => h.codes.remove('B'),
        pruneClosedRows: true,
        verify: (h, drafts, saved) {
          expect(saved, isTrue);
          expect(drafts.dirty, isFalse);
          expect(h.writes, hasLength(2));
          expect(h.snapshot['publicationEnabled'], isFalse);
          expect(
            h.snapshot['operationId'],
            h.writes.last.payload['operationId'],
          );
          expect((h.snapshot['settings'] as Map)['communities'], isEmpty);
        },
      );
    },
  );
}

Future<void> _exercise(
  WidgetTester tester, {
  required Map<String?, EventSharingChoice> initial,
  required String scope,
  required EventSharingChoiceEdit edit,
  required void Function(_RefreshHarness) duringRead,
  required void Function(_RefreshHarness, PrivacyPageDrafts, bool) verify,
  bool pruneClosedRows = false,
}) async {
  viewport(tester, const Size(1280, 900));
  final h = _RefreshHarness();
  final drafts = PrivacyPageDrafts();
  var wrapped = false;
  var refreshed = false;
  try {
    await h.controller.refresh();
    expect(await h.controller.saveChoices(initial), isTrue);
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
        .widgetList<EventScopeEditor>(find.byType(EventScopeEditor))
        .singleWhere((editor) => editor.scopeKey == 'event-$scope')
        .onChanged(edit);
    await tester.pumpAndSettle();
    expect(drafts.dirty, isTrue);
    eventExplicitSave[h.session] = (_, choices, save) async {
      wrapped = true;
      // The page has passed its baseline checks. Mutate only when the
      // controller actually requests its second settings read.
      h.onRead = () {
        refreshed = true;
        duringRead(h);
      };
      h.pruneClosedRows = pruneClosedRows;
      return save((_) {}, () => true);
    };
    final saving = drafts.save();
    await tester.pumpAndSettle();
    final saved = await saving;
    expect(wrapped, isTrue);
    expect(refreshed, isTrue);
    verify(h, drafts, saved);
  } finally {
    eventExplicitSave[h.session] = null;
    await tester.pumpWidget(const SizedBox.shrink());
    drafts.dispose();
    await tester.runAsync(h.close);
  }
}

class _RefreshHarness {
  _RefreshHarness() {
    final pair = InMemoryBridgeConnection.createPair();
    connection = pair.host;
    session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 4,
    );
    session.acceptHostCapabilities(['eventSharing.settings']);
    subscription = connection.incoming.listen((request) {
      unawaited(reply(request));
    });
    controller = EventSharingController(session);
  }

  late final BridgeConnection connection;
  late final BridgeClientSession session;
  late final EventSharingController controller;
  late final StreamSubscription<BridgeEnvelope> subscription;
  final codes = ['A', 'B'];
  String joinedAt = '2026-09-01T00:00:00.1234567+00:00';
  final writes = <BridgeEnvelope>[];
  Map<String, Object?> snapshot = {
    'schemaVersion': 1,
    'revision': 0,
    'operationId': null,
    'appliedAt': null,
    'publicationEnabled': false,
    'settings': null,
  };
  void Function()? onRead;
  bool pruneClosedRows = false;

  Future<void> reply(BridgeEnvelope request) async {
    if (request.name == 'eventSharing.read') {
      final change = onRead;
      onRead = null;
      change?.call();
    }
    if (request.name == 'eventSharing.save') {
      writes.add(request);
      final settings = request.payload['settings'] as Map;
      snapshot = {
        'schemaVersion': 1,
        'revision': (request.payload['expectedRevision'] as int) + 1,
        'operationId': request.payload['operationId'],
        'appliedAt': '2026-12-05T00:00:00Z',
        'publicationEnabled': request.payload['publicationEnabled'],
        // Simulate host normalization of disabled rows after membership checks.
        'settings': {
          ...settings,
          if (pruneClosedRows) 'communities': <Object>[],
        },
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
          subject: 'synthetic-owner',
        ),
        status: 'ok',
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
                'state': 'inactive',
                'widening': 'available',
              },
      ),
    );
  }

  Future<void> close() async {
    controller.dispose();
    await subscription.cancel();
    await session.close();
    await connection.close();
  }
}
