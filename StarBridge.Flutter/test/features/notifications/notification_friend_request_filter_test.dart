import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

/// D574/D581: friend requests remind only inside friends. The inbox keeps
/// them (and other social notices) as records that never count in the bell.
void main() {
  test('friend notices are inbox records outside the bell count', () async {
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
    Map<String, Object?> row(String ref, String category, String target) => {
      'reference': ref * 32,
      'category': category,
      'priority': 'action_required',
      'title': '$category $target',
      'body': 'Fixture',
      'createdAt': '2026-09-15T00:00:00Z',
      'read': false,
      'actionTarget': target,
      'actionLabel': '',
      'isAvailable': true,
    };
    final subscription = pair.host.incoming.listen((r) {
      pair.host.send(
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: r.name,
          correlationId: r.correlationId,
          sessionGeneration: 1,
          accountContext: owner,
          status: 'ok',
          payload: r.name == 'account.getCurrent'
              ? {'schemaVersion': 1, 'state': 'legacySignedIn'}
              : {
                  'schemaVersion': 1,
                  'unreadCount': 6,
                  'items': [
                    row('a', 'social', 'friend_requests'),
                    row('b', 'social', ''),
                    row('c', 'fleet', 'fleet_applications'),
                    row('d', 'room', 'room_invitations'),
                    row('e', 'trade', 'marketplace_trade'),
                    row('f', 'tradeChat', 'marketplace_chat'),
                  ],
                },
        ),
      );
    });
    final c = NotificationInboxController(
      session,
      now: () => DateTime.utc(2026, 1, 1),
    );
    addTearDown(() async {
      c.dispose();
      await subscription.cancel();
      await session.close();
      await pair.host.close();
    });
    expect(await c.refresh(), isTrue);
    // D581: listed as history, counted only where the inbox owns the kind.
    // D580: room invitations belong to rooms and are not listed.
    expect(c.items.map((x) => x.target), [
      'friend_requests',
      '',
      'fleet_applications',
      'marketplace_trade',
      'marketplace_chat',
    ]);
    expect(c.unread.value, 1);
    expect(
      c.items.where(NotificationInboxController.reminds).map((x) => x.target),
      ['fleet_applications'],
    );
  });
}
