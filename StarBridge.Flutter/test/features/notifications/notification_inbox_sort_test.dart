import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

void main() {
  for (final sameTime in [false, true]) {
    test(
      'D650 ignores legacy contract rows and sorts remaining receipts: $sameTime',
      () async {
        final pair = InMemoryBridgeConnection.createPair();
        final session = BridgeClientSession(
          connection: pair.client,
          sessionGeneration: 1,
        );
        session.acceptHostCapabilities(['notificationInbox.read']);
        const owner = BridgeAccountContext(
          environment: 'test',
          authority: 'starbridge-relay-test',
          subject: 'test',
        );
        final dates = [
          '2026-08-14T00:00:00Z',
          sameTime ? '2026-08-14T00:00:00Z' : '2026-08-01T00:00:00Z',
          '2026-12-02T00:00:00Z',
        ];
        final reads = <BridgeEnvelope>[];
        var badCount = false;
        final subscription = pair.host.incoming.listen((request) {
          if (request.name == 'notificationInbox.read') reads.add(request);
          pair.host.send(
            BridgeEnvelope(
              protocolVersion: 1,
              messageType: 'response',
              name: request.name,
              correlationId: request.correlationId,
              sessionGeneration: 1,
              accountContext: owner,
              status: 'ok',
              payload: request.name == 'account.getCurrent'
                  ? {'schemaVersion': 1, 'state': 'legacySignedIn'}
                  : {
                      'schemaVersion': 1,
                      'unreadCount': badCount ? 3 : 2,
                      'items': [
                        // Category alone is sufficient, even for an invalid old row.
                        {
                          'category': 'contractCollaboration',
                          'source': 'remote',
                        },
                        for (var i = 0; i < dates.length; i++)
                          {
                            'reference': ['a', 'b', 'c'][i] * 32,
                            'category': i == 2
                                ? 'contractCollaboration'
                                : 'system',
                            'priority': 'normal',
                            'title': 'Notice $i',
                            'body': 'Fixture',
                            'createdAt': dates[i],
                            'read': i == 2,
                            'actionTarget': '',
                            'actionLabel': '',
                            'isAvailable': i != 2,
                            if (i == 2) ...{
                              'source': 'local',
                              'contractKind': 'ContractShareAccepted',
                              'contractCount': 1,
                              'displayName': 'Fixture pilot',
                            },
                          },
                      ],
                    },
            ),
          );
        });
        final controller = NotificationInboxController(session);
        addTearDown(() async {
          controller.dispose();
          await subscription.cancel();
          await session.close();
          await pair.host.close();
        });
        expect(await controller.refresh(), isTrue);
        expect(controller.items.map((item) => item.reference), [
          'a' * 32,
          'b' * 32,
        ]);
        expect(controller.items.map((item) => item.created), [
          DateTime.parse(dates[0]),
          DateTime.parse(dates[1]),
        ]);
        expect(
          controller.items.every(
            (item) => item.category != 'contractCollaboration',
          ),
          isTrue,
        );
        expect(controller.skippedItems, 0);
        expect(controller.error, isNull);
        expect(controller.unread.value, 2);
        expect(reads.single.payload['includeSources'], isTrue);
        badCount = true;
        // The Host count check still rejects a mismatched page.
        expect(await controller.refresh(), isFalse);
      },
    );
  }
}
