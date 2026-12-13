// The messages badge through the real entry (trading hall TODO 2): the
// production composition's /messages descriptor, rendered in the real top bar,
// counts SCM trade-chat unread. Menu overlay mode leaves the main window's top
// bar unchanged, so the same assertions run with the menu define on and off.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/product_features.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/shell_layout_mode.dart';
import 'package:starbridge_flutter/app/shell/widgets/attention_badge.dart';
import 'package:starbridge_flutter/app/shell/widgets/top_bar_actions.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

import '../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import 'message_reception_bridge_test.dart' show Host;

/// The product harness, with trade chat granted and its unread total answered.
class _TradeChatHost extends Host {
  _TradeChatHost() {
    session.acceptHostCapabilities([
      'directMessages.read',
      'marketplace.chat',
    ]);
  }

  int tradeUnread = 0;

  @override
  Future<void> reply(BridgeEnvelope r) {
    if (r.name != 'marketplace.chat') return super.reply(r);
    final operation = r.payload['operation'];
    return connection.send(
      BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'response',
        name: r.name,
        correlationId: r.correlationId,
        sessionGeneration: r.sessionGeneration,
        accountContext: const BridgeAccountContext(
          environment: 'test',
          authority: 'scm',
          subject: 'test-subject',
        ),
        status: 'ok',
        payload: {
          'schemaVersion': 1,
          'data': operation == 'unread'
              ? {'count': tradeUnread}
              : {'rows': const <Object?>[]},
        },
      ),
    );
  }
}

void main() {
  testWidgets(
    'the real /messages entry counts trade-chat unread (menu: $menuOverlayEnabled)',
    (tester) async {
      final host = _TradeChatHost();
      final preferences = InMemoryAppPreferences();
      final composition = AppComposition.forConnectedProduct(
        nativeHost: host,
        preferences: preferences,
        windowChrome: InMemoryWindowChrome(),
      );
      try {
        final trade = composition.tradeChat;
        expect(trade, isNotNull, reason: 'a native host composes trade chat');
        expect(trade!.supported, isTrue);
        final messages = composition.features.byRoute('/messages');
        expect(messages.attentionCount, isNotNull);
        await tester.pumpWidget(
          scopedApp(
            Scaffold(
              body: TopBarActions(
                descriptors: [messages],
                accountMenuDestinations: const [],
                projection: InMemoryShellChrome.disconnectedProjection,
                mode: ShellLayoutMode.compact,
                onSelect: (_) {},
                onAccountLogin: () {},
                onAccountLogout: () {},
                onAccountIssueAction: () {},
              ),
            ),
            InteractionSuite.scan,
          ),
        );
        final badge = find.byKey(const ValueKey('activity-messages'));
        int count() => badge.evaluate().isEmpty
            ? 0
            : tester.widget<AttentionBadge>(badge).count;
        // The fixture directory reports one unread direct message; the same
        // entry must show it before any trade unread arrives.
        await trade.loadUnread();
        await tester.pump();
        expect(messages.attentionCount!.value, 1);
        expect(count(), 1, reason: 'direct unread reaches the drawn badge');

        host.tradeUnread = 3;
        await trade.loadUnread();
        await tester.pump();
        expect(messages.attentionCount!.value, 4);
        expect(count(), 4, reason: 'trade unread adds to direct unread');

        host.tradeUnread = 0;
        await trade.loadUnread();
        await tester.pump();
        expect(count(), 1, reason: 'a cleared trade total leaves only direct unread');
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        composition.dispose();
        await tester.pump();
        await tester.runAsync(host.close);
        preferences.dispose();
        // Teardown schedules one zero-delay callback; let it run.
        await tester.pump(Duration.zero);
      }
      expect(tester.takeException(), isNull);
    },
  );
}
