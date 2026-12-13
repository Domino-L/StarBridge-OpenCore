import 'dart:async';

import 'package:starbridge_flutter/features/common/organization_activity_reader.dart';
import 'package:starbridge_flutter/platform/bridge/activity_protocol.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_connection.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

class ActivityWire implements BridgeConnection {
  ActivityWire({this.eventCapability = false});

  final bool eventCapability;
  final _incoming = StreamController<BridgeEnvelope>();
  final requests = <BridgeEnvelope>[];
  final reads = <BridgeEnvelope>[];
  final registrations = <BridgeEnvelope>[];
  final closes = <BridgeEnvelope>[];
  int _sequence = 0;
  int? connectionGeneration;
  String? blocked;
  String accountState = 'signedIn';
  int probes = 0;
  String? readError;
  int? retryAfterSeconds;
  bool holdRegistration = false;
  String? currentScope;
  OrganizationActivityTarget? currentTarget;
  bool hold = false;
  bool complete = true;
  List<Map<String, Object?>> organizations = const [];
  void Function(BridgeEnvelope)? other;
  Map<String, Object?>? Function(BridgeEnvelope)? readBody;

  late final session =
      BridgeClientSession(connection: this, sessionGeneration: 1)
        ..acceptHostCapabilities([
          if (eventCapability) activityEventsCapability,
          activityScopeMethod,
          activityReadMethod,
          'account.getCurrent',
          'communities.readActivityPermissions',
          'communities.saveActivityPermissions',
        ]);

  static BridgeAccountContext account(int generation) => BridgeAccountContext(
    environment: 'test',
    authority: 'test',
    subject: 'synthetic-$generation',
  );

  String get scope => 'scope-${registrations.length}';

  @override
  Stream<BridgeEnvelope> get incoming => _incoming.stream;

  @override
  Future<void> send(BridgeEnvelope request) async {
    if (request.messageType != 'request') return;
    requests.add(request);
    switch (request.name) {
      case 'account.getCurrent':
        reply(request, {
          'state': accountState,
        }, owner: account(request.sessionGeneration));
      case activityScopeMethod:
        if (request.payload.containsKey('scopeRef')) {
          closes.add(request);
          final matches = request.payload['scopeRef'] == currentScope;
          if (matches) {
            currentScope = null;
            currentTarget = null;
          }
          reply(request, {
            'closed': matches,
          }, error: matches ? null : 'activities.staleScope');
        } else {
          registrations.add(request);
          if (request.payload['openIntent'] == true) probes++;
          if (blocked != null && request.payload['openIntent'] != true) {
            reply(request, const {}, error: blocked);
            return;
          }
          blocked = null;
          currentScope = scope;
          currentTarget = (
            type: request.payload['scopeType'] as String,
            id: request.payload['scopeId'] as String,
          );
          if (!holdRegistration) reply(request, {'scopeRef': scope});
        }
      case activityReadMethod:
        reads.add(request);
        if (request.payload['scopeRef'] != currentScope) {
          finish(request, error: 'activities.staleScope');
        } else if (!hold) {
          finish(request, error: readError);
        }
      default:
        other?.call(request);
    }
  }

  void event(
    String name, {
    String? scopeRef,
    int? generation,
    int? activityGeneration,
  }) => _incoming.add(
    BridgeEnvelope(
      protocolVersion: 1,
      messageType: 'event',
      name: name,
      sessionGeneration: generation ?? session.activeGeneration,
      sequence: ++_sequence,
      payload: {
        'schemaVersion': 1,
        'scopeRef': ?scopeRef,
        'connectionGeneration': ?(activityGeneration ?? connectionGeneration),
      },
    ),
  );

  void finish(BridgeEnvelope request, {String? error}) => reply(
    request,
    readBody?.call(request) ??
        (error != null && retryAfterSeconds != null
            ? {'retryAfterSeconds': retryAfterSeconds}
            : {
                'complete': complete,
                'organizations': organizations,
                // A relay with schedules on says so on every main read. Follows the
                // session, so a test that grants the capability later still sees it.
                if (session.hostCapabilities.contains(activityEventsCapability))
                  'features': ['events'],
              }),
    error: error,
  );

  void reply(
    BridgeEnvelope request,
    Map<String, Object?> payload, {
    String? error,
    BridgeAccountContext? owner,
    int? activityGeneration,
    bool retryable = false,
  }) => _incoming.add(
    BridgeEnvelope(
      protocolVersion: 1,
      messageType: 'response',
      name: request.name,
      correlationId: request.correlationId,
      sessionGeneration: request.sessionGeneration,
      accountContext: owner ?? request.accountContext,
      status: error == null ? 'ok' : 'error',
      error: error == null
          ? null
          : BridgeErrorBody(
              code: error,
              message: 'Fixture',
              retryable: retryable,
            ),
      payload: {
        if (error == null) 'schemaVersion': 1,
        ...payload,
        if (request.name.startsWith('organizationActivities.') ||
            request.name == 'notificationInbox.resolveActivity')
          'connectionGeneration': ?(activityGeneration ?? connectionGeneration),
      },
    ),
  );

  @override
  Future<void> close() => _incoming.close();
}
