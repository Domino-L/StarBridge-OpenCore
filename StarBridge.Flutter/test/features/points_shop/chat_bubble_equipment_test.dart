import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/chat_bubble_appearance/bridge_chat_bubble_appearance.dart';
import 'package:starbridge_flutter/features/chat_bubble_appearance/chat_bubble_equipment.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

import '../daily_sign/daily_sign_fakes.dart';

const read = BridgeChatBubbleAppearance.readCapability;
const equip = BridgeChatBubbleAppearance.equipCapability;
const verdict = 'bubble.verdict';
const nightfall = 'bubble.nightfall-signal';

Map<String, Object?> selection(String? itemId, int version) => {
  'schemaVersion': 1,
  'slot': 'chat_bubble',
  'itemId': itemId,
  'version': version,
};

Map<String, Object?> equipped(String? itemId, int version) => {
  'schemaVersion': 1,
  'slots': [selection(itemId, version)],
};

Future<void> _readCompleted(
  WidgetTester tester,
  List<BridgeEnvelope> responses, {
  required int count,
}) async {
  await tester.pump();
  expect(responses.where((request) => request.name == read), hasLength(count));
}

Future<void> _sendChange(DailySignTestHost host, String itemId, int version) =>
    host.pair.host.send(
      BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'event',
        name: 'appearance.changed',
        sessionGeneration: 1,
        sequence: 1,
        payload: selection(itemId, version),
      ),
    );

void main() {
  for (final state in ['ok', 'notLive', 'missing', 'error']) {
    testWidgets('initial appearance read: $state', (tester) async {
      final responses = <BridgeEnvelope>[];
      final host = DailySignTestHost(
        (_) => state == 'notLive' ? {'state': 'notLive'} : equipped(verdict, 7),
        onResponseSent: responses.add,
        bridgeError: (request) => request.name == read && state == 'error'
            ? const BridgeErrorBody(
                code: 'appearance.unavailable',
                message: 'offline',
                retryable: false,
              )
            : null,
      );
      addTearDown(host.close);
      host.session.acceptHostCapabilities([
        if (state != 'missing') read,
        equip,
      ]);
      final equipment = ChatBubbleEquipment(
        BridgeChatBubbleAppearance(host.session),
      );
      addTearDown(equipment.dispose);
      equipment.setAccount('first');
      await _readCompleted(
        tester,
        responses,
        count: state == 'missing' ? 0 : 1,
      );
      expect(equipment.canEquip, state == 'ok');
      expect(
        equipment.selection,
        state == 'ok'
            ? (itemId: verdict, version: 7)
            : (itemId: null, version: null),
      );
      equipment.setAccount('first');
      await _readCompleted(
        tester,
        responses,
        count: state == 'missing' ? 0 : 1,
      );
      expect(
        host.seen.where((request) => request.name == read),
        hasLength(state == 'missing' ? 0 : 1),
      );
      // A failed read waits for a retry; signing out cancels it.
      equipment.setAccount(null);
      await tester.pump(const Duration(minutes: 2));
      expect(
        host.seen.where((request) => request.name == read),
        hasLength(state == 'missing' ? 0 : 1),
      );
    });
  }

  testWidgets('a failed first read is retried until the switch works', (
    tester,
  ) async {
    var failures = 2;
    final responses = <BridgeEnvelope>[];
    final host = DailySignTestHost(
      (_) => equipped(verdict, 3),
      onResponseSent: responses.add,
      bridgeError: (request) => request.name == read && failures-- > 0
          ? const BridgeErrorBody(
              code: 'appearance.unavailable',
              message: 'restoring',
              retryable: true,
            )
          : null,
    );
    addTearDown(host.close);
    host.session.acceptHostCapabilities([read, equip]);
    final equipment = ChatBubbleEquipment(
      BridgeChatBubbleAppearance(host.session),
    );
    addTearDown(equipment.dispose);
    equipment.setAccount('first');
    await _readCompleted(tester, responses, count: 1);
    expect(equipment.canEquip, isFalse);
    await tester.pump(const Duration(seconds: 2));
    await _readCompleted(tester, responses, count: 2);
    expect(equipment.canEquip, isFalse);
    await tester.pump(const Duration(seconds: 5));
    await _readCompleted(tester, responses, count: 3);
    expect(equipment.canEquip, isTrue);
    expect(equipment.selection, (itemId: verdict, version: 3));
    await tester.pump(const Duration(minutes: 2));
    await _readCompleted(tester, responses, count: 3);
  });

  testWidgets('account change discards an older pending read', (tester) async {
    final delayed = Completer<Map<String, Object?>>();
    final arrived = Completer<void>();
    final responses = <BridgeEnvelope>[];
    final host = DailySignTestHost((_) {
      if (arrived.isCompleted) return equipped(nightfall, 1);
      arrived.complete();
      return delayed.future;
    }, onResponseSent: responses.add);
    addTearDown(host.close);
    host.session.acceptHostCapabilities([read, equip]);
    final equipment = ChatBubbleEquipment(
      BridgeChatBubbleAppearance(host.session),
    );
    addTearDown(equipment.dispose);
    equipment.setAccount('first');
    await arrived.future;
    equipment.setAccount('second');
    expect(equipment.selection.itemId, isNull);
    await _readCompleted(tester, responses, count: 1);
    expect(equipment.selection, (itemId: nightfall, version: 1));
    delayed.complete(equipped(verdict, 90));
    await _readCompleted(tester, responses, count: 2);
    expect(equipment.selection, (itemId: nightfall, version: 1));
  });

  testWidgets('a same-generation change wins over a delayed initial read', (
    tester,
  ) async {
    final arrived = Completer<void>();
    final delayed = Completer<Map<String, Object?>>();
    final responses = <BridgeEnvelope>[];
    final host = DailySignTestHost((_) {
      arrived.complete();
      return delayed.future;
    }, onResponseSent: responses.add);
    addTearDown(host.close);
    host.session.acceptHostCapabilities([read, equip]);
    final equipment = ChatBubbleEquipment(
      BridgeChatBubbleAppearance(host.session),
    );
    addTearDown(equipment.dispose);
    equipment.setAccount('first');
    await arrived.future;
    final published = Completer<void>();
    equipment.addListener(() {
      if (!published.isCompleted && equipment.selection.version == 8) {
        published.complete();
      }
    });
    await _sendChange(host, nightfall, 8);
    await published.future;
    expect(equipment.selection, (itemId: nightfall, version: 8));
    delayed.complete(equipped(verdict, 7));
    await _readCompleted(tester, responses, count: 1);
    expect(equipment.selection, (itemId: nightfall, version: 8));
  });

  testWidgets(
    'equip retries with one id and a later click after failure uses a new id',
    (tester) async {
      var writeCount = 0;
      final responses = <BridgeEnvelope>[];
      final host = DailySignTestHost(
        (request) => request.name == read
            ? equipped(null, 1)
            : selection(request.payload['itemId'] as String?, 2),
        onResponseSent: responses.add,
        bridgeError: (request) {
          if (request.name != equip || ++writeCount > 2) return null;
          return BridgeErrorBody(
            code: 'appearance.unavailable',
            message: 'Synthetic equipment failure',
            retryable: writeCount == 1,
          );
        },
      );
      addTearDown(host.close);
      host.session.acceptHostCapabilities([read, equip]);
      final equipment = ChatBubbleEquipment(
        BridgeChatBubbleAppearance(host.session),
      );
      addTearDown(equipment.dispose);
      equipment.setAccount('first');
      await _readCompleted(tester, responses, count: 1);
      expect(await equipment.equip(verdict), ChatBubbleEquipResult.unavailable);
      expect(equipment.busy, isFalse);
      expect(equipment.selection, (itemId: null, version: 1));
      final writes = host.seen
          .where((request) => request.name == equip)
          .toList();
      expect(writes, hasLength(2));
      expect(
        writes.first.payload['requestId'],
        writes.last.payload['requestId'],
      );
      expect(await equipment.equip(verdict), ChatBubbleEquipResult.equipped);
      expect(equipment.selection, (itemId: verdict, version: 2));
      expect(host.seen.where((request) => request.name == equip), hasLength(3));
      expect(
        host.seen.last.payload['requestId'],
        isNot(writes.first.payload['requestId']),
      );
    },
  );

  for (final (code, result) in [
    ('not_owned', ChatBubbleEquipResult.notOwned),
    ('unknown_item', ChatBubbleEquipResult.unknownItem),
  ]) {
    testWidgets('equipment rejection $code preserves the current selection', (
      tester,
    ) async {
      final responses = <BridgeEnvelope>[];
      final host = DailySignTestHost(
        (request) => request.name == read
            ? equipped(nightfall, 3)
            : {'schemaVersion': 1, 'rejected': code},
        onResponseSent: responses.add,
      );
      addTearDown(host.close);
      host.session.acceptHostCapabilities([read, equip]);
      final equipment = ChatBubbleEquipment(
        BridgeChatBubbleAppearance(host.session),
      );
      addTearDown(equipment.dispose);
      equipment.setAccount('first');
      await _readCompleted(tester, responses, count: 1);
      expect(await equipment.equip(verdict), result);
      expect(equipment.selection, (itemId: nightfall, version: 3));
    });
  }
}
