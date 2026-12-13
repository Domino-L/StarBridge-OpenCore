import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/communities/bridge_communities.dart';
import 'package:starbridge_flutter/features/communities/communities_port.dart';
import 'package:starbridge_flutter/features/communities/menu_directory_failure_policy.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';

import 'bridge_communities_test.dart' show CommunityHarness;

void main() {
  for (final reason in [
    'capability',
    'accountError',
    'accountUnavailable',
    'scopeChanged',
    'mode',
    'bridge',
  ]) {
    test('pre-dispatch $reason retries only while current', () {
      var current = true;
      final policy = MenuDirectoryFailurePolicy((_, _, _, _) {}, () => current);
      final failure = CommunityFailure.beforeDispatch(
        'unavailable',
        reason: reason,
      );
      expect(policy.classify(failure)?.code, 'readTransient');
      current = false;
      expect(policy.classify(failure)?.code, 'identityUnavailable');
      expect(policy.classify(const CommunityFailure('unavailable')), isNull);
    });
  }

  test('a non-retryable remote account error stays unavailable', () async {
    final host = CommunityHarness(
      capabilities: ['communities.read'],
      errors: {'account.getCurrent': 'bridge.host_error'},
    );
    addTearDown(host.close);
    final records = <(String, String, String)>[];
    final port = BridgeCommunities(
      host.session,
      onRelayedDirectoryFailure: (code, stage, elapsed, reason) {
        records.add((code, stage, reason));
      },
    );
    addTearDown(port.close);
    await expectLater(
      port.read(view: 'discover', query: ''),
      throwsA(
        isA<CommunityFailure>().having((e) => e.code, 'code', 'unavailable'),
      ),
    );
    expect(records, [('unknown', 'host', 'host')]);
  });

  test('a closed transport keeps unavailable and reports closed', () async {
    final host = CommunityHarness();
    addTearDown(host.close);
    final records = <(String, String, String)>[];
    final port = BridgeCommunities(
      host.session,
      onRelayedDirectoryFailure: (code, stage, elapsed, reason) {
        records.add((code, stage, reason));
      },
    );
    await port.close();
    await expectLater(
      port.read(view: 'discover', query: ''),
      throwsA(
        isA<CommunityFailure>().having((e) => e.code, 'code', 'unavailable'),
      ),
    );
    expect(records, [('unavailable', 'relay', 'closed')]);
    expect(host.requests, isEmpty);
  });

  for (final scenario in ['capability', 'accountUnavailable', 'bridge']) {
    test('menu reports the $scenario reason before classifying', () async {
      final host = CommunityHarness(
        capabilities: scenario == 'capability' ? [] : ['communities.read'],
        accountState: scenario == 'accountUnavailable'
            ? 'credentialTemporarilyUnavailable'
            : null,
        errors: scenario == 'bridge'
            ? {'account.getCurrent': 'bridge.timeout'}
            : {},
      );
      addTearDown(host.close);
      final records = <(String, String, String)>[];
      final port = BridgeCommunities(
        host.session,
        onRelayedDirectoryFailure: (code, stage, elapsed, reason) {
          records.add((code, stage, reason));
        },
      );
      addTearDown(port.close);
      await expectLater(
        port.read(view: 'discover', query: ''),
        throwsA(
          isA<CommunityFailure>().having(
            (e) => e.code,
            'code',
            'readTransient',
          ),
        ),
      );
      expect(records, [
        (
          scenario == 'bridge' ? 'bridge.timeout' : 'unavailable',
          'relay',
          scenario,
        ),
      ]);
      await expectLater(
        port.sendRequest('communities.workspace', const {}),
        throwsA(
          isA<CommunityFailure>().having((e) => e.code, 'code', 'unavailable'),
        ),
      );
    });
  }

  test('bridge, host, mode and parse reasons stay sanitized', () {
    final reasons = <String>[];
    final policy = MenuDirectoryFailurePolicy(
      (_, _, _, reason) => reasons.add(reason),
      () => true,
    );
    policy.reportBridge(const BridgeClientException('bridge.timeout'));
    policy.reportBridge(const BridgeClientException('bridge.mode_changing'));
    policy.reportBridge(const BridgeRemoteException('communities.notAllowed'));
    policy.report('communities.dataInvalid', 'parse');
    expect(reasons, ['bridge', 'mode', 'host', 'parse']);
  });
}
