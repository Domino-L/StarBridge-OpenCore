import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/sign_in_mode_refresh.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/onboarding/bridge_connection_mode_adapter.dart';
import 'package:starbridge_flutter/features/onboarding/connection_mode_controller.dart';
import 'package:starbridge_flutter/features/onboarding/connection_mode_port.dart';

ConnectionModeSnapshot _mode(String state) => ConnectionModeWire.parse({
  'schemaVersion': 1,
  'revision': 4,
  'state': state,
  'activeMode': state == 'online'
      ? 'online'
      : ['local', 'offline', 'signInRequired'].contains(state)
      ? 'local'
      : null,
  'publicationSuspended': [
    'local',
    'offline',
    'signInRequired',
  ].contains(state),
  'canEnterOffline': state == 'online',
}, 7);

class _Port implements ConnectionModePort {
  @override
  bool supported = true;
  final events = StreamController<void>.broadcast(sync: true);
  @override
  Stream<void> get invalidations => events.stream;
  ConnectionModeSnapshot current = _mode('signInRequired');
  int reads = 0;
  @override
  Future<ConnectionModeSnapshot> read() async {
    reads++;
    return current;
  }

  @override
  Future<ConnectionModeSnapshot> enterOffline(int revision) =>
      throw StateError('No mode write in this test.');
}

const _signedOut = AccountProjection(
  sessionState: AccountSessionState.signedOut,
  operation: AccountOperation.none,
  generation: 1,
  profileFreshness: AccountProfileFreshness.unavailable,
  identity: AccountIdentityProjection.unavailable(),
  compatibility: AccountCompatibilityProjection.unavailable(),
  localeOptions: [],
  timeZoneOptions: [],
);

Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late _Port port;
  late ConnectionModeController mode;
  late ValueNotifier<AccountProjection> account;

  setUp(() async {
    port = _Port();
    mode = ConnectionModeController(port);
    account = ValueNotifier(_signedOut);
    bindSignInModeRefresh(account, mode);
    await mode.refresh();
    expect(mode.allowsOnlineTraffic, isFalse);
  });

  tearDown(() {
    mode.dispose();
    account.dispose();
  });

  test('a finished account-page sign-in reads the online mode once', () async {
    account.value = _signedOut.copyWith(operation: AccountOperation.signingIn);
    // account.changed during install: the mode is not online yet.
    port.events.add(null);
    await _settle();
    expect(mode.allowsOnlineTraffic, isFalse);
    final before = port.reads;

    // The host answers sign-in only after recording the online mode.
    port.current = _mode('online');
    account.value = _signedOut.copyWith(
      sessionState: AccountSessionState.signedIn,
      operation: AccountOperation.none,
    );
    await _settle();
    expect(port.reads, before + 1);
    expect(mode.allowsOnlineTraffic, isTrue);

    // Later account updates do not read again.
    account.value = account.value.copyWith(generation: 2);
    await _settle();
    expect(port.reads, before + 1);
  });

  test(
    'a sign-in that passes through a loading generation still reads',
    () async {
      port.current = _mode('online');
      final before = port.reads;
      account.value = _signedOut.copyWith(
        operation: AccountOperation.signingIn,
      );
      account.value = _signedOut.copyWith(
        sessionState: AccountSessionState.loading,
      );
      await _settle();
      expect(port.reads, before);
      account.value = _signedOut.copyWith(
        sessionState: AccountSessionState.signedIn,
      );
      await _settle();
      expect(port.reads, before + 1);
      expect(mode.allowsOnlineTraffic, isTrue);
    },
  );

  test('no read without a finished sign-in', () async {
    final before = port.reads;
    port.current = _mode('online');
    account.value = _signedOut.copyWith(
      sessionState: AccountSessionState.signedIn,
    );
    account.value = _signedOut.copyWith(operation: AccountOperation.signingIn);
    account.value = _signedOut; // cancelled or failed sign-in
    await _settle();
    expect(port.reads, before);
  });

  test('no read when the mode already allows online traffic', () async {
    port.current = _mode('online');
    await mode.refresh();
    final before = port.reads;
    account.value = _signedOut.copyWith(operation: AccountOperation.signingIn);
    account.value = _signedOut.copyWith(
      sessionState: AccountSessionState.signedIn,
    );
    await _settle();
    expect(port.reads, before);
  });
}
