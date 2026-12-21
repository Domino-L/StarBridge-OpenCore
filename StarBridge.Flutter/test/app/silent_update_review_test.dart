import 'dart:async';

import 'package:flutter/services.dart';
import 'package:starbridge_flutter/platform/lifecycle/method_channel_application_lifecycle.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart';
import 'package:starbridge_flutter/app/runtime/automatic_update_guard.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_contracts_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/shared/draft_flush.dart';

class _Contracts implements MarketplaceContractsPort {
  final response = Completer<MarketRow>();
  int writes = 0;
  @override
  bool get contractsSupported => true;
  @override
  Future<MarketRow> contracts(String operation, [MarketRow input = const {}]) {
    writes++;
    return response.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  nativeExitReviewTests();
  tearDown(() {
    AutomaticUpdateGuard.instance.invalidate();
    AutomaticUpdateGuard.instance.finishExit();
  });

  test(
    'contract inFlight prevents handoff even after controller disposal',
    () async {
      final port = _Contracts();
      final controller = MarketplaceContractsController(port);
      final write = controller.act('create', {
        'contract': {'title': 'fixture'},
      });
      expect(port.writes, 1);
      controller.dispose();
      var handoffs = 0;
      await AutomaticUpdateGuard.instance.onExit(() async {
        handoffs++;
      });
      expect(handoffs, 0);
      port.response.complete({'confirmed': false});
      await write;
    },
  );

  test('all marketplace writes freeze through the exit window', () async {
    final guard = AutomaticUpdateGuard.instance;
    final handoff = Completer<void>();
    final exit = guard.onExit(() => handoff.future);
    var writes = 0;
    expect(
      await guard.write(false, () async {
        writes++;
        return true;
      }),
      isFalse,
    );
    final port = _Contracts();
    final controller = MarketplaceContractsController(port);
    expect(await controller.act('create'), isFalse);
    expect(port.writes, 0);
    expect(writes, 0);
    handoff.complete();
    await exit;
    expect(
      await guard.write(false, () async {
        writes++;
        return true;
      }),
      isFalse,
    );
    guard.finishExit();
    expect(
      await guard.write(false, () async {
        writes++;
        return true;
      }),
      isTrue,
    );
    expect(writes, 1);
    controller.dispose();
  });

  test(
    'a live registered state change revokes the current exit round',
    () async {
      final guard = AutomaticUpdateGuard.instance;
      final dirty = ValueNotifier(false);
      final release = guard.register(() => dirty.value, changes: dirty);
      var revoked = 0;
      await guard.onExit(
        () async {},
        revoke: () {
          revoked++;
        },
      );
      dirty.value = true;
      expect(revoked, 1);
      release();
      dirty.dispose();
    },
  );
  test('silent handoff and its revocation need no signed-in account', () {
    for (final name in [
      'applicationUpdates.silentHandoff',
      'applicationUpdates.revokeSilentHandoff',
    ]) {
      expect(
        () => BridgeRequestPolicy.requireAccountContext(name, null),
        returnsNormally,
        reason: name,
      );
    }
  });

  test('draft edits revoke an acknowledged handoff once', () async {
    final guard = AutomaticUpdateGuard.instance;
    var revoked = 0;
    await guard.onExit(
      () async {},
      revoke: () {
        revoked++;
      },
    );
    DraftFlushRegistry.edited();
    DraftFlushRegistry.edited();
    expect(revoked, 1);
  });

  test('draft edits revoke while the helper receipt is pending', () async {
    final guard = AutomaticUpdateGuard.instance;
    final handoff = Completer<void>();
    var revoked = 0;
    final exit = guard.onExit(
      () => handoff.future,
      revoke: () {
        revoked++;
      },
    );
    DraftFlushRegistry.edited();
    expect(revoked, 1);
    handoff.complete();
    await exit;
  });
}

void nativeExitReviewTests() {
  test(
    'timeout revocation reaches native even without a surviving Host',
    () async {
      const channel = MethodChannel('starbridge/application-lifecycle');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return null;
      });
      try {
        await silentUpdateOnExit(null);
        DraftFlushRegistry.edited();
        await Future<void>.delayed(Duration.zero);
        expect(calls, contains('revokeSilentUpdate'));
      } finally {
        messenger.setMockMethodCallHandler(channel, null);
      }
    },
  );
  test(
    'tray draft confirmation precedes the independent update stage',
    () async {
      const channel = MethodChannel('starbridge/application-lifecycle');
      const codec = StandardMethodCodec();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'beginSilentUpdate',
      );
      final lifecycle = MethodChannelApplicationLifecycle();
      final draft = Completer<bool>();
      var updates = 0;
      lifecycle.confirmFullExit = () => draft.future;
      lifecycle.silentUpdate = () =>
          AutomaticUpdateGuard.instance.onExit(() async {
            updates++;
          });
      Future<Object?> native(String method, [Object? arguments]) async {
        final response = Completer<ByteData?>();
        // ignore: deprecated_member_use
        await messenger.handlePlatformMessage(
          channel.name,
          codec.encodeMethodCall(MethodCall(method, arguments)),
          response.complete,
        );
        return codec.decodeEnvelope(
          (await response.future.timeout(const Duration(seconds: 1)))!,
        );
      }

      try {
        final saving = native('fullExitRequested');
        await Future<void>.delayed(Duration.zero);
        expect(updates, 0);
        draft.complete(true);
        expect(await saving, isTrue);
        expect(updates, 0);
        await native('silentUpdateRequested');
        expect(updates, 1);
        expect(lifecycle.exitCommitted, isTrue);
        expect(AutomaticUpdateGuard.instance.exitPending, isTrue);
        await native('draftExitVoided', {'epoch': 123});
        expect(lifecycle.exitCommitted, isFalse);
        expect(AutomaticUpdateGuard.instance.exitPending, isFalse);
      } finally {
        lifecycle.dispose();
        messenger.setMockMethodCallHandler(channel, null);
      }
    },
  );
  for (final committed in [true, false]) {
    test(
      'normal exit keeps writes frozen only when committed=$committed',
      () async {
        const channel = MethodChannel('starbridge/application-lifecycle');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (_) async => committed);
        final lifecycle = MethodChannelApplicationLifecycle();
        try {
          await AutomaticUpdateGuard.instance.onExit(() async {});
          await lifecycle.exitApplication();
          expect(lifecycle.exitCommitted, committed);
          expect(AutomaticUpdateGuard.instance.exitPending, committed);
        } finally {
          lifecycle.dispose();
          messenger.setMockMethodCallHandler(channel, null);
        }
      },
    );
  }
}
