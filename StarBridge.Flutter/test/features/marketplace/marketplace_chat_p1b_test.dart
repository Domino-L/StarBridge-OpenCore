import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_attention.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_read_state.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_read_feedback.dart';

import 'marketplace_chat_catchup_test.dart' show CatchUpPort;
import 'marketplace_trades_test.dart' show TradesPort;

class _Port extends CatchUpPort {
  final errors = <String, Object>{};
  Completer<MarketRow>? focusGate;

  @override
  Future<MarketRow> chat(String op, [MarketRow input = const {}]) async {
    if (errors[op] case final error?) {
      calls.add((op, input));
      throw error;
    }
    if (op == 'focus' && focusGate != null) {
      calls.add((op, input));
      return focusGate!.future;
    }
    if (op == 'read') {
      calls.add((op, input));
      return {'confirmed': true};
    }
    return super.chat(op, input);
  }
}

MarketplaceChatController _chat(_Port port) {
  final chat = MarketplaceChatController(port);
  addTearDown(chat.dispose);
  addTearDown(() => unawaited(port.pushes.close()));
  addTearDown(() => chat.setVisible(false));
  return chat;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('P1B recovering owner change resets and reloads without a view', (
    tester,
  ) async {
    final port = _Port()..addThrough(25);
    final chat = _chat(port);
    final market = MarketplaceController(TradesPort());
    final attention = MarketplaceAttention(market, chat);
    addTearDown(market.dispose);
    addTearDown(attention.dispose);
    attention.follow(
      signedIn: true,
      owner: 1,
      phase: TradeChatAccountPhase.ready,
    );
    await chat.loadConversations();
    await chat.open('p1');
    attention.follow(
      signedIn: false,
      owner: 1,
      phase: TradeChatAccountPhase.recovering,
    );
    final gate = port.listGate = Completer<MarketRow>();
    final lists = port.count('conversations');
    final histories = port.count('history');
    attention.follow(
      signedIn: true,
      owner: 2,
      phase: TradeChatAccountPhase.ready,
    );
    expect(chat.conversations, isEmpty);
    expect(chat.thread, isEmpty);
    expect(chat.openRef, isNull);
    await _settle(tester);
    expect(port.count('conversations'), lists + 1);
    port.listGate = null;
    gate.complete({
      'rows': [
        {'ref': 'new-owner', 'unread': 0},
      ],
    });
    await _settle(tester);
    // A later view phase update must not cause a duplicate recovery read.
    chat.updateAccountPhase(TradeChatAccountPhase.ready);
    attention.follow(
      signedIn: true,
      owner: 2,
      phase: TradeChatAccountPhase.ready,
    );
    await _settle(tester);
    expect(chat.conversations.single['ref'], 'new-owner');
    expect(chat.thread, isEmpty);
    expect(port.count('conversations'), lists + 1);
    expect(port.count('history'), histories);
  });

  for (final plainSwitch in [false, true]) {
    testWidgets('P1B no automatic reload for plainSwitch=$plainSwitch', (
      tester,
    ) async {
      final port = _Port();
      final chat = _chat(port);
      final market = MarketplaceController(TradesPort());
      final attention = MarketplaceAttention(market, chat);
      addTearDown(market.dispose);
      addTearDown(attention.dispose);
      attention.follow(
        signedIn: plainSwitch,
        owner: 1,
        phase: plainSwitch
            ? TradeChatAccountPhase.ready
            : TradeChatAccountPhase.unavailable,
      );
      attention.follow(
        signedIn: true,
        owner: 2,
        phase: TradeChatAccountPhase.ready,
      );
      await _settle(tester);
      expect(port.calls, isEmpty);
    });
  }

  testWidgets('P1B listeners see loaded thread while focus is pending', (
    tester,
  ) async {
    final port = _Port()..addThrough(25);
    final chat = _chat(port);
    chat.setVisible(true);
    final focus = port.focusGate = Completer<MarketRow>();
    var sawThread = false;
    chat.addListener(() {
      if (!chat.threadLoading && chat.thread.isNotEmpty) sawThread = true;
    });
    final pending = chat.open('p1');
    await _settle(tester);
    expect(port.count('focus'), 1);
    expect(focus.isCompleted, isFalse);
    expect(sawThread, isTrue);
    focus.complete({});
    await pending;
    chat.setVisible(false);
  });

  for (final code in [
    'ordinary',
    'account.credential_temporarily_unavailable',
    'marketplace.authorization_refused',
  ]) {
    testWidgets('P1B focus error $code preserves read policy', (tester) async {
      final port = _Port()..addThrough(25);
      port.errors['focus'] = code == 'ordinary'
          ? StateError('fixture focus failed')
          : MarketplaceTradeError(code);
      final chat = _chat(port);
      chat.setVisible(true);
      chat.conversations = [
        {'ref': 'p1', 'unread': 3},
      ];
      await chat.open('p1');
      expect(port.count('read'), 0);
      if (code == 'ordinary') chat.activity.userActivity();
      await _settle(tester);
      expect(port.count('read'), code == 'ordinary' ? 1 : 0);
      port.errors.clear();
      await chat.catchUp();
      if (code == 'account.credential_temporarily_unavailable') {
        expect(port.count('focus'), 2);
      } else {
        expect(port.count('focus'), 1);
      }
      expect(
        port.count('conversations'),
        code == 'marketplace.authorization_refused' ? 0 : 1,
      );
      chat.setVisible(false);
    });
  }

  testWidgets('P1B ordinary first history failure restores periodic reads', (
    tester,
  ) async {
    final port = _Port()..addThrough(25);
    final chat = _chat(port);
    chat.setVisible(true);
    port.errors['conversations'] = const MarketplaceTradeError(
      'marketplace.authorization_refused',
    );
    await chat.catchUp(); // Stops the existing periodic timer.
    port.errors.clear();
    port.errors['history'] = StateError('fixture history failed');
    await chat.open('p1'); // Explicit open clears the block, but history fails.
    expect(chat.threadFailed, isTrue);
    port.errors.clear();
    final lists = port.count('conversations');
    await tester.pump(MarketplaceChatController.reconciliationInterval);
    await _settle(tester);
    expect(port.count('conversations'), lists + 1);
    expect(chat.thread, isNotEmpty);
    chat.setVisible(false);
  });

  for (final (locale, wording) in [
    (const Locale('zh', 'CN'), '请先登录，再重试。'),
    (const Locale('zh', 'TW'), '請先登入，再重試。'),
    (const Locale('en', 'US'), 'Sign in and try again.'),
  ]) {
    testWidgets('P1B authorization refusal keeps sign-in wording $locale', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          supportedLocales: AppStrings.supportedLocales,
          localizationsDelegates: const [
            AppStringsDelegate(),
            ...GlobalMaterialLocalizations.delegates,
          ],
          home: Builder(
            builder: (context) {
              final original = marketReadFailureText(
                context,
                'history',
                'marketplace.sign_in_required',
              );
              final refused = marketReadFailureText(
                context,
                'history',
                'marketplace.authorization_refused',
              );
              expect(refused, original);
              expect(refused, contains(wording));
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
    });
  }
}
