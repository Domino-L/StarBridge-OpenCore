import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/features/account/account_port.dart';
import 'package:starbridge_flutter/features/account/account_login_browser_link.dart';
import 'package:starbridge_flutter/features/account/bridge_account_adapter.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

const link =
    'https://authorize.invalid/authorize?state=fixture-state&code_challenge=fixture';

final class _Port implements AccountPort, AccountLoginBrowserLinkProvider {
  final source = InMemoryAccountAdapter();
  final gate = Completer<bool>();
  @override
  final AccountLoginBrowserLink loginBrowserLink = AccountLoginBrowserLink();
  @override
  Stream<AccountInvalidation> get invalidations => source.invalidations;
  @override
  Future<AccountPortResult> read() => source.read();
  @override
  Future<AccountPortResult> execute(AccountPortCommand command) async {
    if (command is BeginAccountLogin) {
      loginBrowserLink.begin(0, 'fixture-login');
      loginBrowserLink.value = link;
      try {
        return await gate.future
            ? await source.execute(command)
            : AccountPortResult.cancelled((await source.read()).snapshot!);
      } finally {
        loginBrowserLink.clear('fixture-login');
      }
    }
    if (command is CancelAccountLogin) {
      loginBrowserLink.clear('fixture-login');
      gate.complete(false);
      return AccountPortResult.cancelled((await source.read()).snapshot!);
    }
    return source.execute(command);
  }

  @override
  Future<void> close() async {
    loginBrowserLink.dispose();
    await source.close();
  }
}

void main() {
  for (final oldError in ['account.login_cancelled', 'fixture.failed']) {
    testWidgets('late adapter completion preserves next attempt: $oldError', (
      tester,
    ) async {
      final pair = InMemoryBridgeConnection.createPair();
      final session = BridgeClientSession(
        connection: pair.client,
        sessionGeneration: 7,
      );
      final adapter = BridgeAccountAdapter(session);
      final requests = <BridgeEnvelope>[];
      final subscription = pair.host.incoming.listen(requests.add);
      addTearDown(() async {
        await adapter.close();
        await session.close();
        await subscription.cancel();
        await pair.host.close();
      });
      var sequence = 0;
      Future<void> publish(BridgeEnvelope request, String? url) async {
        await pair.host.send(
          BridgeEnvelope(
            protocolVersion: 1,
            messageType: 'event',
            name: 'account.loginBrowserFallback',
            sessionGeneration: 7,
            sequence: ++sequence,
            payload: {
              'schemaVersion': 1,
              'attemptId': request.correlationId,
              'authorizationUrl': url,
            },
          ),
        );
        await tester.pump();
      }

      Future<void> fail(BridgeEnvelope request, String code) async {
        await pair.host.send(
          BridgeEnvelope(
            protocolVersion: 1,
            messageType: 'response',
            name: request.name,
            correlationId: request.correlationId,
            sessionGeneration: 7,
            status: code == 'account.login_cancelled' ? 'cancelled' : 'error',
            payload: const {},
            error: BridgeErrorBody(
              code: code,
              message: 'Fixture',
              retryable: false,
            ),
          ),
        );
        await tester.pump();
      }

      final a = adapter.execute(const BeginAccountLogin());
      await tester.pump();
      final requestA = requests.single;
      final b = adapter.execute(const BeginAccountLogin());
      await tester.pump();
      final requestB = requests.last;
      expect(requestB.correlationId, isNot(requestA.correlationId));
      await publish(requestA, link);
      expect(adapter.loginBrowserLink.value, isNull);
      await publish(requestB, '$link&attempt=B');
      expect(adapter.loginBrowserLink.value, '$link&attempt=B');
      await fail(requestA, oldError);
      await a;
      expect(adapter.loginBrowserLink.value, '$link&attempt=B');
      await publish(requestA, null);
      expect(adapter.loginBrowserLink.value, '$link&attempt=B');
      await fail(requestB, 'account.login_cancelled');
      await b;
      expect(adapter.loginBrowserLink.value, isNull);
    });
  }
  for (final success in [true, false]) {
    testWidgets('browser link copies exactly and hides: success=$success', (
      tester,
    ) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final port = _Port();
      final composition = AppComposition.forTest(
        windowChrome: InMemoryWindowChrome(),
        accountPort: port,
      );
      await tester.pumpWidget(StarBridgeApp(composition: composition));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('account-command')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('account-menu-account-and-identity')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('account-login')));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('没能自动打开浏览器。复制下面的链接，在任意浏览器里打开即可完成登录。'), findsOneWidget);
      expect(
        find.byKey(const Key('account-login-browser-link')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('account-login-copy-link')));
      await tester.pump();
      expect(copied, link);
      expect(find.text('已复制'), findsOneWidget);
      if (success) {
        port.gate.complete(true);
      } else {
        await tester.tap(find.byKey(const Key('account-cancel-login')));
      }
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byKey(const Key('account-login-copy-link')), findsNothing);
      expect(port.loginBrowserLink.value, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  test('fallback events outside an active generation are ignored and clearing retires the link', () {
    final state = AccountLoginBrowserLink();
    addTearDown(state.dispose);
    BridgeEnvelope event(int generation, String? url) => BridgeEnvelope(
      protocolVersion: 1,
      messageType: 'event',
      name: 'account.loginBrowserFallback',
      sessionGeneration: generation,
      sequence: 1,
      payload: {
        'schemaVersion': 1,
        'attemptId': 'attempt-A',
        'authorizationUrl': url,
      },
    );
    state.observe(event(7, link));
    expect(state.value, isNull);
    state.begin(7, 'attempt-A');
    state.observe(event(6, link));
    expect(state.value, isNull);
    state.observe(event(7, link));
    expect(state.value, link);
    state.observe(event(7, null));
    expect(state.value, isNull);
    state.clear('attempt-A');
    state.observe(event(7, link));
    expect(state.value, isNull);
  });
  test('same generation retry ignores old publish, clear and completion', () {
    final state = AccountLoginBrowserLink();
    addTearDown(state.dispose);
    BridgeEnvelope event(String attemptId, String? url) => BridgeEnvelope(
      protocolVersion: 1,
      messageType: 'event',
      name: 'account.loginBrowserFallback',
      sessionGeneration: 7,
      sequence: 1,
      payload: {
        'schemaVersion': 1,
        'attemptId': attemptId,
        'authorizationUrl': url,
      },
    );
    state.begin(7, 'attempt-A');
    state.observe(event('attempt-A', link));
    state.clear('attempt-A');
    state.begin(7, 'attempt-B');
    state.observe(event('attempt-A', link));
    expect(state.value, isNull);
    state.observe(event('attempt-A', null));
    state.observe(event('attempt-B', '$link&attempt=B'));
    expect(state.value, '$link&attempt=B');
    state.observe(event('attempt-A', null));
    expect(state.value, '$link&attempt=B');
    // The finally/cancel callback of A must only retire A's ownership.
    state.clear('attempt-A');
    expect(state.value, '$link&attempt=B');
    expect(state.attemptId, 'attempt-B');
    state.observe(event('attempt-B', null));
    expect(state.value, isNull);
  });
}
