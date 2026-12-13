// C6: the rooms page and the in-game menu can show the same PARTY; only the
// last viewer to let go may deactivate it at the Host.
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/social_spaces/bridge_social_spaces.dart';
import 'package:starbridge_flutter/features/social_spaces/core_party_view_leases.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

void main() {
  late BridgeClientSession session;
  setUp(() {
    session = BridgeClientSession(
      connection: InMemoryBridgeConnection.createPair().client,
      sessionGeneration: 4,
    );
  });
  tearDown(() => session.close());

  const party = (kind: SocialSpaceKind.party, key: 'p1');
  const other = (kind: SocialSpaceKind.party, key: 'p2');
  const group = (kind: SocialSpaceKind.group, key: 'g1');
  final page = Object(), menu = Object();

  test('with both showing the room, only the last release deactivates', () {
    final leases = CorePartyViewLeases.of(session);
    leases
      ..hold(page, party)
      ..hold(menu, party);
    expect(
      leases.release(menu, party),
      isFalse,
      reason: 'The page still shows it',
    );
    expect(leases.held(party), isTrue);
    expect(leases.release(page, party), isTrue);
    expect(leases.held(party), isFalse);
  });

  test('a single viewer releases at once; repeats and other rooms do not '
      'confuse it', () {
    final leases = CorePartyViewLeases.of(session);
    leases
      ..hold(page, party)
      ..hold(page, party)
      ..hold(menu, other);
    expect(leases.release(page, party), isTrue);
    expect(leases.release(page, party), isTrue, reason: 'Nobody else shows it');
    expect(leases.held(other), isTrue);
    leases.hold(menu, party);
    expect(leases.held(other), isFalse, reason: 'A viewer shows one room');
    expect(leases.release(page, party), isFalse);
  });

  test('groups take no lease; one record per session', () {
    final leases = CorePartyViewLeases.of(session);
    leases.hold(page, group);
    expect(leases.held(group), isFalse);
    expect(leases.release(page, group), isFalse);
    expect(identical(CorePartyViewLeases.of(session), leases), isTrue);
  });
}
