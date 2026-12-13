import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_page_relay.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_relay_read_retry.dart';
import 'package:starbridge_flutter/features/communities/communities_port.dart';
import 'package:starbridge_flutter/features/communities/menu_directory_failure_policy.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

void main() {
  const channel = MethodChannel('test/read-retry');
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late MenuPageRelay relay;
  late MenuRelayReadRetry retry;
  var reads = 0, needed = true;
  final timers = <Timer>[];

  Future<void> start(WidgetTester tester) async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if ((call.arguments as Map)['action'] == 'hello') {
        return jsonEncode({
          'generation': 3,
          'online': true,
          'relay': 'fixture',
          'capabilities': <String>[],
        });
      }
      return null;
    });
    relay = MenuPageRelay(channel)
      ..update(opening: 1, wanted: true, enabled: true);
    unawaited(relay.connect());
    await tester.pump();
    reads = 0;
    needed = true;
    retry = MenuRelayReadRetry(
      relay,
      needed: () => needed,
      retry: () async {
        reads++;
      },
    );
    timers.clear();
    runZoned(
      () => retry.setVisible(true),
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) {
          final timer = parent.createTimer(zone, duration, callback);
          timers.add(timer);
          return timer;
        },
      ),
    );
    expect(relay.allowsOnlineTraffic, isTrue);
  }

  void stop() {
    retry.dispose();
    relay.dispose();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  }

  testWidgets('one-shot backoff is 2 4 8 16 30 and capped at 30', (
    tester,
  ) async {
    await start(tester);
    try {
      for (final seconds in [2, 4, 8, 16, 30, 30]) {
        final before = reads;
        await tester.pump(Duration(seconds: seconds - 1));
        expect(reads, before);
        await tester.pump(const Duration(seconds: 1));
        expect(reads, before + 1);
      }
      needed = false;
      retry.sync();
      expect(retry.pending, isFalse);
      expect(timers.where((timer) => timer.isActive), isEmpty);
      await tester.pump(const Duration(minutes: 2));
      expect(reads, 6);
    } finally {
      stop();
    }
  });

  for (final hiddenBy in ['page', 'menu']) {
    testWidgets('$hiddenBy hidden cancels immediately and resets delay', (
      tester,
    ) async {
      await start(tester);
      try {
        await tester.pump(const Duration(seconds: 2));
        final captured = retry.captureScope();
        if (hiddenBy == 'page') {
          retry.setVisible(false);
        } else {
          relay.update(opening: 1, wanted: false, enabled: true);
        }
        expect(retry.pending, isFalse);
        expect(timers.where((timer) => timer.isActive), isEmpty);
        expect(captured(), isFalse);
        await tester.pump(const Duration(minutes: 2));
        expect(reads, 1);
        relay.update(opening: 1, wanted: true, enabled: true);
        retry.setVisible(true);
        await tester.pump(const Duration(seconds: 1));
        expect(reads, 1);
        await tester.pump(const Duration(seconds: 1));
        expect(reads, 2);
      } finally {
        stop();
      }
    });
  }

  testWidgets('online gate prevents a read; recovery retains first delay', (
    tester,
  ) async {
    await start(tester);
    try {
      void online(bool value) => relay.accept({
        'opening': 1,
        'payload': jsonEncode({
          'kind': 'state',
          'generation': 3,
          'online': value,
        }),
      });
      await tester.pump(const Duration(seconds: 2));
      expect(reads, 1); // The next delay has advanced to four seconds.
      expect(retry.pending, isTrue);
      final captured = retry.captureScope();
      online(false);
      expect(retry.pending, isFalse);
      expect(captured(), isFalse);
      expect(timers.where((timer) => timer.isActive), isEmpty);
      await tester.pump(const Duration(seconds: 40));
      expect(reads, 1);
      online(true);
      expect(retry.pending, isTrue); // Relay notification alone re-syncs.
      await tester.pump(const Duration(milliseconds: 1999));
      expect(reads, 1);
      await tester.pump(const Duration(milliseconds: 1));
      expect(reads, 2);
    } finally {
      stop();
    }
  });

  testWidgets('context reset and opening fence retire captured timers', (
    tester,
  ) async {
    await start(tester);
    try {
      final captured = retry.captureScope();
      retry.reset();
      expect(captured(), isFalse);
      expect(retry.pending, isFalse);
      await tester.pump(const Duration(seconds: 40));
      expect(reads, 0);
      retry.sync();
      relay.update(opening: 2, wanted: true, enabled: true);
      await tester.pump(const Duration(seconds: 40));
      expect(reads, 0);
      expect(retry.pending, isFalse);
    } finally {
      stop();
    }
  });

  testWidgets('dispose leaves no timer or late callback', (tester) async {
    await start(tester);
    retry.dispose();
    expect(retry.pending, isFalse);
    expect(timers.where((timer) => timer.isActive), isEmpty);
    await tester.pump(const Duration(minutes: 2));
    expect(reads, 0);
    relay.dispose();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  test('account permanent errors never retry even when wrapped', () {
    for (final error in <Object>[
      const BridgeFormatException('Unsupported account schema'),
      const FormatException('Missing account state'),
      StateError('Invalid account state'),
      const BridgeRemoteException('account.permission_denied', retryable: true),
      const BridgeRemoteException('official_fleet.read_forbidden'),
      const BridgeRemoteException('bridge.host_error'),
      const BridgeClientException(
        'bridge.protocol_incompatible',
        retryable: true,
      ),
    ]) {
      expect(
        MenuDirectoryFailurePolicy.retries(error, accountRead: true),
        isFalse,
      );
      expect(
        MenuDirectoryFailurePolicy.retries(MenuAccountReadFailure(error)),
        isFalse,
      );
    }
    expect(
      MenuDirectoryFailurePolicy.retries(
        const BridgeRemoteException('account.service_busy', retryable: true),
        accountRead: true,
      ),
      isTrue,
    );
    expect(
      MenuDirectoryFailurePolicy.retries(
        const BridgeRemoteException('account.service_busy'),
        accountRead: true,
      ),
      isFalse,
    );
  });

  test('menu classification excludes closed stale and permanent failures', () {
    expect(
      MenuDirectoryFailurePolicy.retries(
        const CommunityFailure.beforeDispatch('unavailable', reason: 'closed'),
      ),
      isFalse,
    );
    expect(
      MenuDirectoryFailurePolicy.retries(
        const CommunityFailure.beforeDispatch(
          'unavailable',
          reason: 'accountError',
        ),
      ),
      isTrue,
    );
    for (final code in [
      'bridge.mode_changing',
      'bridge.timeout',
      'bridge.disconnected',
      'bridge.account_context_required',
      'bridge.cancelled',
    ]) {
      expect(
        MenuDirectoryFailurePolicy.retries(BridgeClientException(code)),
        isTrue,
      );
    }
    expect(
      MenuDirectoryFailurePolicy.retries(
        const BridgeClientException('bridge.stale_generation'),
      ),
      isFalse,
    );
    expect(
      MenuDirectoryFailurePolicy.retries(
        const BridgeClientException('bridge.host_error'),
        accountRead: true,
      ),
      isTrue,
    );
    expect(
      MenuDirectoryFailurePolicy.retries(
        const BridgeClientException('socialSpaces.forbidden'),
      ),
      isFalse,
    );
  });
}
