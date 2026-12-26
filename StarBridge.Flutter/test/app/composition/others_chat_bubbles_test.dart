// D393/D400: other people's chat messages show the bubble they equipped. The
// lookup answers self from the equipment and asks the Host for everyone else
// by the references the surfaces already hold; a failure stays standard and
// is not asked again for a minute.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/chat_bubble_composition.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_chat_bubble_feed.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_comms_session.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_comms_view.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/chat_bubble_appearance/bridge_chat_bubble_appearance.dart';
import 'package:starbridge_flutter/features/chat_bubble_appearance/bridge_others_chat_bubbles.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skin_source.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_connection.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import '../menu_overlay/menu_comms_session_test.dart' show Port, page, peer;

const _owner = BridgeAccountContext(
  environment: 'test',
  authority: 'scm',
  subject: 'bubble-fixture',
);
String _spaceRef(int index) => index.toRadixString(16).padLeft(32, 'a');

const _peer = '0123456789abcdef0123456789abcdef';

final class _Host {
  _Host({bool advertised = true}) {
    final pair = InMemoryBridgeConnection.createPair();
    host = pair.host;
    session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 4,
    );
    session.acceptHostCapabilities([
      if (advertised) BridgeOthersChatBubbles.capability,
    ]);
    _requests = host.incoming.listen(_answer);
  }

  late final BridgeConnection host;
  late final BridgeClientSession session;
  late final StreamSubscription<BridgeEnvelope> _requests;
  final reads = <List<String>>[];
  int owners = 0;
  bool fail = false;
  final equipped = <String, (String, int)>{
    _spaceRef(7): ('bubble.verdict', 3),
    _peer: ('bubble.nightshade', 5),
  };

  void _answer(BridgeEnvelope request) {
    if (request.name == 'bridge.cancel') return;
    if (request.name == 'account.getCurrent') {
      owners++;
      _reply(request, {'schemaVersion': 1, 'state': 'signedIn'});
      return;
    }
    // The menu feed also reads the signed-in user's own look; this fake has
    // none, so it stays standard and only the partner item is under test.
    if (request.name == BridgeChatBubbleAppearance.readCapability) {
      _reply(request, null, error: 'appearance.unavailable');
      return;
    }
    expectSync(request.name, BridgeOthersChatBubbles.capability);
    expectSync(request.accountContext?.subject, _owner.subject);
    expectSync(request.payload.keys.toSet(), {'schemaVersion', 'refs'});
    final refs = (request.payload['refs'] as List).cast<String>();
    expectSync(refs.length, inInclusiveRange(1, 50));
    reads.add(refs);
    if (fail) {
      _reply(request, null, error: 'appearance.unavailable');
      return;
    }
    _reply(request, {
      'schemaVersion': 1,
      'items': [
        for (final ref in refs)
          if (equipped[ref] case (final item, final version))
            {'ref': ref, 'itemId': item, 'version': version},
      ],
    });
  }

  void _reply(BridgeEnvelope request, Object? payload, {String? error}) {
    unawaited(
      host.send(
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: request.name,
          correlationId: request.correlationId,
          sessionGeneration: request.sessionGeneration,
          accountContext: _owner,
          status: error == null ? 'ok' : 'error',
          error: error == null
              ? null
              : BridgeErrorBody(
                  code: error,
                  message: 'Fixture error',
                  retryable: true,
                ),
          payload: (payload as Map<String, Object?>?) ?? {'schemaVersion': 1},
        ),
      ),
    );
  }

  Future<void> close() async {
    await _requests.cancel();
    await session.close();
  }
}

const _signedIn = AccountProjection(
  sessionState: AccountSessionState.signedIn,
  operation: AccountOperation.none,
  generation: 1,
  profileFreshness: AccountProfileFreshness.live,
  identity: AccountIdentityProjection.unavailable(),
  compatibility: AccountCompatibilityProjection.unavailable(),
  localeOptions: [],
  timeZoneOptions: [],
);

void main() {
  testWidgets('primary publishes only the selected DM partner item', (
    tester,
  ) async {
    final host = _Host();
    addTearDown(host.close);
    final port = Port(), views = <Map<String, Object?>>[];
    final lease = MenuCommsSession(
      port,
      views.add,
      bubbles: MenuChatBubbleFeed(host.session),
    );
    final first = peer('A'), second = peer('B');
    host.equipped[first.ref] = ('bubble.carbon', 1);
    lease.show(true);
    port.directories.single.complete([first, second]);
    await tester.pump();
    final rows = MenuCommsView.parse(jsonEncode(views.last)).rows;
    lease.act('select', rows.singleWhere((r) => r.name == 'A').key);
    port.histories.last.reply.complete(page(first.ref));
    await tester.pump();
    expect(host.reads.single, [first.ref]);
    expect(views.last['partnerBubbleItem'], 'bubble.carbon');
    expect(jsonEncode(views.last), isNot(contains(first.ref)));

    final count = views.length;
    lease.act('select', rows.singleWhere((r) => r.name == 'B').key);
    port.histories.last.reply.complete(page(second.ref));
    await tester.pump();
    expect(host.reads.last, [second.ref]);
    expect(views.skip(count).every((v) => v['partnerBubbleItem'] == null), isTrue);
    // The session's periodic refresh must stop before the test ends.
    lease.dispose();
    await tester.pump();
  });

  test('without the capability nothing is asked', () async {
    final host = _Host(advertised: false);
    addTearDown(host.close);
    final others = BridgeOthersChatBubbles(host.session);
    expect(await others.read([_spaceRef(7)]), isEmpty);
    expect(host.reads, isEmpty);
    expect(host.owners, 0);
  });

  test('answers each asked ref: its bubble or the standard one', () async {
    final host = _Host();
    addTearDown(host.close);
    final others = BridgeOthersChatBubbles(host.session);
    final found = await others.read([
      _spaceRef(7),
      _peer,
      _spaceRef(8),
      '',
      'x' * 65,
    ]);
    expect(host.reads.single, [_spaceRef(7), _peer, _spaceRef(8)]);
    expect(found, {
      _spaceRef(7): (itemId: 'bubble.verdict', version: 3),
      _peer: (itemId: 'bubble.nightshade', version: 5),
      _spaceRef(8): (itemId: null, version: null),
    });
    await others.read([_spaceRef(9)]);
    expect(host.owners, 1, reason: 'the owner is read once per generation');
  });

  test('more than fifty refs take several Host requests', () async {
    final host = _Host();
    addTearDown(host.close);
    final others = BridgeOthersChatBubbles(host.session);
    final refs = [for (var i = 1; i <= 60; i++) _spaceRef(i)];
    final found = await others.read(refs);
    expect(host.reads.map((read) => read.length), [50, 10]);
    expect(found.length, 60);
    expect(found[_spaceRef(7)]?.itemId, 'bubble.verdict');
  });

  test('a failure stays standard and is not asked again for 60 s', () async {
    final host = _Host()..fail = true;
    addTearDown(host.close);
    var now = DateTime(2026, 11, 28, 12);
    final others = BridgeOthersChatBubbles(host.session, clock: () => now);
    expect(await others.read([_spaceRef(7)]), isEmpty);
    host.fail = false;
    now = now.add(const Duration(seconds: 59));
    expect(await others.read([_spaceRef(7)]), isEmpty);
    expect(host.reads.length, 1, reason: 'backed off');
    now = now.add(const Duration(seconds: 1));
    expect(await others.read([_spaceRef(7)]), {
      _spaceRef(7): (itemId: 'bubble.verdict', version: 3),
    });
    expect(host.reads.length, 2);

    host.fail = true;
    await others.read([_peer]);
    others.reset();
    host.fail = false;
    expect((await others.read([_peer]))[_peer]?.itemId, 'bubble.nightshade');
  });

  testWidgets('the app lookup asks the Host for others, never for self', (
    tester,
  ) async {
    final host = _Host();
    addTearDown(host.close);
    late ChatBubbleSkinSource source;
    String? selfRef;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: AppChatBubbleSkins(
          account: const AlwaysStoppedAnimation(_signedIn),
          session: host.session,
          resolve: (_, _) => null,
          child: Builder(
            builder: (context) {
              source = ChatBubbleSkinSourceScope.maybeOf(context)!;
              selfRef = ChatBubbleSkinSourceScope.selfOf(context);
              expect(OthersChatBubblesScope.find(context), isNotNull);
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    expect(selfRef, isNotNull);
    await tester.runAsync(() async {
      source
        ..enter(_spaceRef(7))
        ..enter(_peer)
        ..enter(_spaceRef(8))
        ..enter(selfRef!);
    });
    // The in-memory Host answers on the test clock; advance both clocks.
    for (var i = 0; i < 20 && source.itemFor(_peer).value == null; i++) {
      await tester.pump(const Duration(milliseconds: 10));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    expect(source.itemFor(_spaceRef(7)).value, 'bubble.verdict');
    expect(source.itemFor(_peer).value, 'bubble.nightshade');
    expect(source.itemFor(_spaceRef(8)).value, isNull);
    expect(host.reads.expand((read) => read), isNot(contains(selfRef)));
    expect(host.reads.length, 1, reason: 'one batched request');
  });
}
