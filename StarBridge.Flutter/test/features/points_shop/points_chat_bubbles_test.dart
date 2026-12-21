import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/chat_bubble_composition.dart';
import 'package:starbridge_flutter/features/chat_bubble_appearance/bridge_chat_bubble_appearance.dart'
    show ChatBubbleEquipResult;
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/chat_bubble_appearance/chat_bubble_equipment.dart';
import 'package:starbridge_flutter/features/party_rooms/room_chat_module.dart';
import 'package:starbridge_flutter/features/party_rooms/room_chat_panel.dart';
import 'package:starbridge_flutter/features/direct_messages/chat_message_bubble.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_controller.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_page.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_tabs.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_wire.dart';
import 'package:starbridge_flutter/features/settings/chat_bubble_setting.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/host/host_capability_refresh.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../daily_sign/daily_sign_fakes.dart';
import '../friends/social_layout_test.dart' show size;
import '../party_rooms/room_chat_test.dart' show ChatPort;
import 'chat_bubble_equipment_test.dart' as appearance;
import 'points_shop_fake_port.dart';

const _owned = 'bubble.nightfall-signal';
const _offer = 'bubble.verdict';
const _account = AccountProjection(
  sessionState: AccountSessionState.signedIn,
  operation: AccountOperation.none,
  generation: 1,
  profileFreshness: AccountProfileFreshness.live,
  identity: AccountIdentityProjection.unavailable(),
  compatibility: AccountCompatibilityProjection.unavailable(),
  localeOptions: [],
  timeZoneOptions: [],
);

DailySignTestHost bubbleTestHost({
  bool supported = true,
  String? itemId,
  FutureOr<Map<String, Object?>> Function()? ready,
  BridgeErrorBody? Function(BridgeEnvelope)? bridgeError,
}) =>
    DailySignTestHost(
        (request) => switch (request.name) {
          'host.ready' when ready != null => ready(),
          appearance.read => appearance.equipped(itemId, 1),
          appearance.equip => appearance.selection(
            request.payload['itemId'] as String?,
            request.payload['itemId'] == null ? 3 : 2,
          ),
          'points.readOwned' => {
            'schemaVersion': 1,
            'items': [
              {'itemId': _owned, 'source': 'redeem'},
            ],
          },
          _ => throw StateError('Unexpected operation ${request.name}'),
        },
        supported: false,
        bridgeError: bridgeError,
      )
      ..session.acceptHostCapabilities([
        if (supported) ...[appearance.read, appearance.equip],
        'points.readOwned',
      ]);

Widget _app(DailySignTestHost host, Widget child) => bubbleShopApp(host, child);

Widget bubbleShopApp(
  DailySignTestHost host,
  Widget child, {
  bool light = false,
}) => scopedApp(
  Scaffold(
    body: AppChatBubbleSkins(
      account: const AlwaysStoppedAnimation(_account),
      session: host.session,
      child: child,
    ),
  ),
  InteractionSuite.standard,
  light: light,
);

void main() {
  final catalog = parsePointsCatalog({
    'items': [
      {'id': _owned, 'kind': 'chat_bubble', 'price': 3500},
      {
        'id': _offer,
        'kind': 'chat_bubble',
        'price': 4000,
        'regularPrice': 5000,
        'pricePeriod': 'bundle',
        'motion': 'animated',
      },
      {'id': 'visor.verdict-v2', 'kind': 'visor_appearance', 'price': 7000},
    ],
    'bundles': {
      'verdict': ['visor.verdict-v2', _offer],
    },
    'bundleDiscount': 1000,
  });

  testWidgets(
    'D441 lists Nightfall Signal and names its matching bubble visor',
    (tester) async {
      size(tester, const Size(1600, 1000));
      const visor = 'visor.nightfall-signal';
      final host = bubbleTestHost();
      addTearDown(host.close);
      final port = FakePointsShopPort()
        ..summaryRead = const PointsReadOk(
          PointsSummary(balance: 16000, earnedTotal: 16000, spentTotal: 0),
        )
        ..catalogRead = PointsReadOk(
          parsePointsCatalog({
            'items': [
              {
                'id': 'visor.verdict-v2',
                'kind': 'visor_appearance',
                'price': 7000,
              },
              {'id': visor, 'kind': 'visor_appearance', 'price': 11000},
              {'id': _owned, 'kind': 'chat_bubble', 'price': 3500},
            ],
            'bundles': {
              'nightfall-signal': [visor, _owned],
            },
          }),
        );
      final controller = PointsShopController(port);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _app(host, PointsShopPage(controller: controller, onUse: (_, _, _) {})),
      );
      await tester.pumpAndSettle();

      final card = find.byKey(const Key('points-card-$visor'));
      expect(
        find.descendant(of: card, matching: find.text('夜幕之声')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.text('11,000')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('points-tab-chatBubble')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('points-card-$_owned')));
      await tester.pumpAndSettle();
      expect(find.text('同套面罩：夜幕之声'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'bubble shelf shows bundle pricing, previews locally, and equips after redemption',
    (tester) async {
      size(tester, const Size(1260, 900));
      final host = bubbleTestHost();
      addTearDown(host.close);
      final port = FakePointsShopPort()
        ..catalogRead = PointsReadOk(catalog)
        ..ownedRead = const PointsReadOk([
          PointsOwnedItem(itemId: _owned, source: 'redeem'),
        ])
        ..redeemAnswers.add(const PointsRedeemed(price: 4000, balance: 4450));
      final controller = PointsShopController(port);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _app(
          host,
          PointsShopPage(
            controller: controller,
            onUse: (_, _, _) => fail('Bubble should equip in the shop'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('points-tab-chatBubble')));
      await tester.pumpAndSettle();
      expect(find.text('聊天气泡'), findsWidgets);
      expect(find.text('−20%'), findsOneWidget);
      expect(find.text('5,000'), findsOneWidget);
      final strike = find.byKey(const Key('points-offer-strike'));
      expect(
        tester.widget<Text>(strike).style!.decoration,
        TextDecoration.lineThrough,
      );
      final before = host.seen.length;
      await tester.tap(find.byKey(const Key('points-card-$_offer')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('points-shop-detail')), findsOneWidget);
      expect(find.text('套装 −1000'), findsOneWidget);
      expect(find.text('同套面罩：裁决'), findsOneWidget);
      expect(host.seen, hasLength(before));
      await tester.tap(find.byKey(const Key('points-redeem-confirm-action')));
      await tester.pumpAndSettle();
      expect(find.text('立即装备'), findsOneWidget);
      await tester.tap(find.byKey(const Key('points-success-use')));
      await tester.pumpAndSettle();
      expect(
        host.seen
            .where((request) => request.name == appearance.equip)
            .single
            .payload['itemId'],
        _offer,
      );
      expect(port.redeemCalls.single.$3, 4000);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('owned bubble equips directly from details', (tester) async {
    size(tester, const Size(1260, 900));
    final host = bubbleTestHost();
    addTearDown(host.close);
    final port = FakePointsShopPort()
      ..catalogRead = PointsReadOk(catalog)
      ..ownedRead = const PointsReadOk([
        PointsOwnedItem(itemId: _owned, source: 'redeem'),
      ]);
    final controller = PointsShopController(port);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _app(
        host,
        PointsShopPage(
          controller: controller,
          onUse: (_, _, _) => fail('Expected equip'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('points-card-$_owned')));
    await tester.pumpAndSettle();
    expect(find.text('当前余额'), findsNothing);
    await tester.tap(find.text('立即装备'));
    await tester.pumpAndSettle();
    expect(
      host.seen
          .where((e) => e.name == appearance.equip)
          .single
          .payload['itemId'],
      _owned,
    );
    expect(port.redeemCalls, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('equipping and resetting update only the local room message', (
    tester,
  ) async {
    final host = bubbleTestHost();
    addTearDown(host.close);
    final port = ChatPort()
      ..reading = (_, _) async => RoomChatPage(
        [
          RoomChatMessage(
            sequence: 1,
            id: 'self',
            sender: 'Me',
            text: 'Mine in the room',
            time: DateTime.utc(2026),
            isSelf: true,
            userRef: 'wire-self',
          ),
          RoomChatMessage(
            sequence: 2,
            id: 'other',
            sender: 'Friend',
            text: 'Theirs in the room',
            time: DateTime.utc(2026),
            userRef: 'wire-other',
          ),
        ],
        2,
        false,
      );
    final module = RoomChatModule(port)..setRoom('test-room');
    Finder bubble(String text) => find.ancestor(
      of: find.text(text),
      matching: find.byType(ChatMessageBubble),
    );
    final own = bubble('Mine in the room');
    final other = bubble('Theirs in the room');
    try {
      await tester.pumpWidget(
        _app(
          host,
          Column(
            children: [
              const ChatBubbleSetting(),
              Expanded(child: RoomChatPanel(module: module)),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('默认气泡'), findsOneWidget);
      expect(
        find.byKey(const Key('chat-bubble-setting-$_owned')),
        findsOneWidget,
      );
      expect(tester.widget<ChatMessageBubble>(own).skin, isNull);
      await tester.tap(find.byKey(const Key('chat-bubble-setting-$_owned')));
      await tester.pumpAndSettle();
      expect(
        host.seen
            .where((request) => request.name == appearance.equip)
            .single
            .payload['itemId'],
        _owned,
      );
      expect(tester.widget<ChatMessageBubble>(own).skin, isNotNull);
      expect(tester.widget<ChatMessageBubble>(other).skin, isNull);
      final equipment = ChatBubbleEquipmentScope.maybeOf(tester.element(own))!;
      expect(await equipment.equip(null), ChatBubbleEquipResult.equipped);
      await tester.pumpAndSettle();
      final writes = host.seen
          .where((request) => request.name == appearance.equip)
          .toList();
      expect(writes, hasLength(2));
      expect(writes.last.payload, containsPair('itemId', null));
      expect(equipment.selection.itemId, isNull);
      expect(tester.widget<ChatMessageBubble>(own).skin, isNull);
      expect(tester.widget<ChatMessageBubble>(other).skin, isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      module.dispose();
    }
  });

  testWidgets('legacy catalog hides the bubble tab and removal selects All', (
    tester,
  ) async {
    size(tester, const Size(1260, 900));
    final legacy = parsePointsCatalog({
      'items': [
        {'id': 'visor.verdict-v2', 'kind': 'visor_appearance', 'price': 7000},
      ],
    });
    final port = FakePointsShopPort()..catalogRead = PointsReadOk(legacy);
    final controller = PointsShopController(port);
    addTearDown(controller.dispose);
    final host = bubbleTestHost();
    addTearDown(host.close);
    await tester.pumpWidget(
      _app(host, PointsShopPage(controller: controller, onUse: (_, _, _) {})),
    );
    await tester.pumpAndSettle();
    final bubbleTab = find.byKey(const Key('points-tab-chatBubble'));
    final tabs = find.byType(PointsShopTabs);
    expect(bubbleTab, findsNothing);
    expect(tester.widget<PointsShopTabs>(tabs).selected, isNull);

    port.catalogRead = PointsReadOk(catalog);
    await controller.refresh();
    await tester.pumpAndSettle();
    await tester.tap(bubbleTab);
    await tester.pumpAndSettle();
    expect(
      tester.widget<PointsShopTabs>(tabs).selected,
      PointsItemKind.chatBubble,
    );

    port.catalogRead = PointsReadOk(legacy);
    await controller.refresh();
    await tester.pumpAndSettle();
    expect(bubbleTab, findsNothing);
    expect(tester.widget<PointsShopTabs>(tabs).selected, isNull);
    expect(find.byKey(const Key('points-card-$_offer')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final timesOut in [false, true]) {
    final failure = timesOut ? 'timeout' : 'error';
    testWidgets(
      'mode change retires appearance actions through Ready $failure',
      (tester) async {
        size(tester, const Size(1260, 1100));
        const base = ['host.lifecycle', 'account.read'];
        const capabilities = [
          ...base,
          'points.readOwned',
          appearance.read,
          appearance.equip,
        ];
        const ready = {
          'ready': true,
          'hostInstanceId': 'synthetic-host',
          'hostCapabilities': capabilities,
        };
        final lateReady = Completer<Map<String, Object?>>();
        var readyRequests = 0;
        final host = bubbleTestHost(
          ready: () =>
              ++readyRequests == 1 && timesOut ? lateReady.future : ready,
          bridgeError: (request) =>
              request.name == 'host.ready' && readyRequests == 1 && !timesOut
              ? const BridgeErrorBody(
                  code: 'host.unavailable',
                  message: 'Synthetic Ready failure',
                  retryable: true,
                )
              : null,
        );
        addTearDown(host.close);
        final session = host.session..acceptHostCapabilities(capabilities);
        final refresh = HostCapabilityRefresh(session, 'synthetic-host', base);
        addTearDown(refresh.close);
        final port = FakePointsShopPort()
          ..catalogRead = PointsReadOk(catalog)
          ..ownedRead = const PointsReadOk([
            PointsOwnedItem(itemId: _owned, source: 'redeem'),
          ])
          ..redeemAnswers.add(const PointsRedeemed(price: 4000, balance: 4450));
        final controller = PointsShopController(port);
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          _app(
            host,
            Column(
              children: [
                const ChatBubbleSetting(),
                Expanded(
                  child: PointsShopPage(
                    controller: controller,
                    onUse: (_, _, _) => fail('Bubble should equip in the shop'),
                  ),
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('points-tab-chatBubble')));
        await tester.pumpAndSettle();
        final setting = find.byKey(
          const Key('chat-bubble-setting-default'),
          skipOffstage: false,
        );
        final equipNow = find.text('立即装备');
        expect(setting, findsOneWidget);
        await tester.tap(find.byKey(const Key('points-card-$_offer')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('points-redeem-confirm-action')));
        await tester.pumpAndSettle();
        expect(equipNow, findsOneWidget);

        final offline = Completer<bool>();
        final switching = session.runConnectionModeChange(() => offline.future);
        expect(session.hostCapabilities, base.toSet());
        await tester.pumpAndSettle();
        expect(session.connectionModeChanging, isTrue);
        expect(readyRequests, 0);
        expect(setting, findsNothing);
        expect(equipNow, findsNothing);

        offline.complete(true);
        await tester.pump();
        expect(readyRequests, 1);
        if (timesOut) await tester.pump(const Duration(seconds: 16));
        expect(await switching, isTrue);
        if (timesOut) lateReady.complete(ready);
        await tester.pumpAndSettle();
        expect(session.hostCapabilities, base.toSet());
        expect(setting, findsNothing);
        expect(equipNow, findsNothing);

        await refresh.refresh();
        await tester.pumpAndSettle();
        expect(readyRequests, 2);
        expect(setting, findsOneWidget);
        expect(equipNow, findsOneWidget);
        await tester.tap(find.byKey(const Key('points-success-use')));
        await tester.pumpAndSettle();
        expect(
          host.seen
              .where((request) => request.name == appearance.equip)
              .single
              .payload['itemId'],
          _offer,
        );
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('settings is hidden without appearance capability', (
    tester,
  ) async {
    final host = bubbleTestHost(supported: false);
    addTearDown(host.close);
    await tester.pumpWidget(_app(host, const ChatBubbleSetting()));
    await tester.pumpAndSettle();
    expect(find.text('聊天气泡'), findsNothing);
    expect(host.seen, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
