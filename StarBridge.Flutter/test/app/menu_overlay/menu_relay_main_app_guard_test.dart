import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/official_fleet/bridge_official_fleet_adapter.dart';
import 'package:starbridge_flutter/features/social_spaces/bridge_social_spaces.dart';
import 'package:starbridge_flutter/features/social_spaces/social_spaces_controller.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

void main() {
  for (final accountFailure in [true, false]) {
    for (final code in [
      'bridge.mode_changing',
      'bridge.account_context_required',
      'bridge.cancelled',
      'bridge.host_error',
      'bridge.timeout',
    ]) {
      test(
        'main fleet/groups/rooms preserve $code at account=$accountFailure',
        () async {
          final pair = InMemoryBridgeConnection.createPair();
          final session =
              BridgeClientSession(connection: pair.client, sessionGeneration: 3)
                ..acceptHostCapabilities({
                  'account.getCurrent',
                  'officialFleet.getCurrent',
                  BridgeSocialSpaces.capability,
                });
          const owner = BridgeAccountContext(
            environment: 'test',
            authority: 'test',
            subject: 'fixture',
          );
          var reads = 0;
          final subscription = pair.host.incoming.listen((request) {
            if (request.name == 'bridge.cancel') return;
            reads++;
            final fail = accountFailure || request.name != 'account.getCurrent';
            unawaited(
              pair.host.send(
                BridgeEnvelope(
                  protocolVersion: 1,
                  messageType: 'response',
                  name: request.name,
                  correlationId: request.correlationId,
                  sessionGeneration: 3,
                  accountContext: owner,
                  status: fail ? 'error' : 'ok',
                  payload: fail
                      ? const {}
                      : const {'schemaVersion': 1, 'state': 'signedIn'},
                  error: fail
                      ? BridgeErrorBody(
                          code: code,
                          message: 'Fixture',
                          retryable: true,
                        )
                      : null,
                ),
              ),
            );
          });
          final fleet = BridgeOfficialFleetAdapter(session);
          try {
            final snapshot = await fleet.read();
            expect(
              snapshot.failureKey,
              code == 'bridge.timeout'
                  ? 'officialFleet.error.transient'
                  : 'officialFleet.error.unavailable',
            );
            expect(snapshot.transientFailure, code == 'bridge.timeout');
            expect(fleet.menuReadNeedsRetry, isFalse);
            for (final kind in SocialSpaceKind.values) {
              final bridge = BridgeSocialSpaces(session);
              try {
                await bridge.list(kind);
                fail('Expected a fixture error');
              } on BridgeClientException catch (error) {
                expect(error.code, code);
                expect(socialSpaceError(error), 'unavailable');
              }
              expect(bridge.menuListNeedsRetry, isFalse);
            }
            expect(reads, accountFailure ? 3 : 6);
          } finally {
            await fleet.close();
            await session.close();
            await subscription.cancel();
            await pair.host.close();
          }
        },
      );
    }
  }
}
