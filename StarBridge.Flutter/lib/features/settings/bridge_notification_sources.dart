import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../platform/bridge/bridge_account_access.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';
import 'notification_settings_models.dart';
import 'notification_organization_options.dart';

final _deliveryEpochs = Expando<ValueNotifier<int>>();
ValueNotifier<int> notificationSourceDeliveryEpoch(
  BridgeClientSession session,
) => _deliveryEpochs[session] ??= ValueNotifier(0);

class NotificationSourcesValue {
  NotificationSourcesValue(
    this.revision,
    List<NotificationSourceRule> sources, {
    this.supportsOrganizationOptions = false,
  }) : sources = List.unmodifiable(sources);
  final int revision;
  final bool supportsOrganizationOptions;
  final List<NotificationSourceRule> sources;
  Map<String, NotificationSourceMode> get modes => {
    for (final source in sources) source.sourceRef: source.mode,
  };
}

abstract interface class OrganizationNotificationSourcesPort
    implements NotificationSourcesPort {
  Future<NotificationSourcesValue> saveOrganizationOptions(
    NotificationSourcesValue original,
    Map<String, NotificationSourceMode> modes,
    Map<String, NotificationOrganizationOptions> options,
  );
}

abstract interface class NotificationSourcesPort {
  Stream<void> get invalidations;
  Future<NotificationSourcesValue> read();
  Future<NotificationSourcesValue> save(
    NotificationSourcesValue original,
    Map<String, NotificationSourceMode> modes,
  );
  void dispose();
}

/// The Host owns membership, identities and storage; Flutter only holds an
/// expiring editor lease. Uncertain saves reuse their operation identifier.
class BridgeNotificationSources implements OrganizationNotificationSourcesPort {
  BridgeNotificationSources(this.session) {
    _events = session.events.listen((event) {
      if (event.name == 'account.changed' ||
          event.name == 'bootstrap.invalidated') {
        _epoch++;
        _owner = null;
        _value = null;
        _pending.clear();
        _invalidations.add(null);
      }
    });
  }
  final BridgeClientSession session;
  late final StreamSubscription<BridgeEnvelope> _events;
  final _invalidations = StreamController<void>.broadcast();
  final _pending = <String, String>{};
  final _random = Random.secure();
  BridgeAccountContext? _owner;
  NotificationSourcesValue? _value;
  int _epoch = 0;
  int? _generation;
  int _schemaVersion = 1;
  bool get _supportsV2 =>
      session.hostCapabilities.contains('notificationPolicies.readV2') &&
      session.hostCapabilities.contains('notificationPolicies.saveV2');
  bool get _supportsV3 =>
      session.hostCapabilities.contains('notificationPolicies.readV3') &&
      session.hostCapabilities.contains('notificationPolicies.saveV3');
  bool _closed = false;
  @override
  Stream<void> get invalidations => _invalidations.stream;
  void _check(int epoch, int generation) {
    if (_closed || epoch != _epoch || generation != session.activeGeneration) {
      throw const BridgeClientException('notificationPolicies.account_changed');
    }
  }

  @override
  Future<NotificationSourcesValue> read() async {
    final epoch = _epoch;
    final account = await session.request(
      'account.getCurrent',
      payload: const {'schemaVersion': 1},
    );
    _check(epoch, account.sessionGeneration);
    if (!hasRelayAccount(account)) {
      throw const BridgeClientException('account.signed_out');
    }
    final version = _supportsV3
        ? 3
        : _supportsV2
        ? 2
        : 1;
    final response = await session.request(
      version == 3
          ? 'notificationPolicies.readV3'
          : version == 2
          ? 'notificationPolicies.readV2'
          : 'notificationPolicies.read',
      accountContext: account.accountContext,
      payload: {'schemaVersion': version},
    );
    _check(epoch, account.sessionGeneration);
    final value = parse(response.payload, schemaVersion: version);
    _schemaVersion = version;
    _owner = account.accountContext;
    _generation = account.sessionGeneration;
    _pending.clear();
    _value = value;
    return value;
  }

  @override
  Future<NotificationSourcesValue> save(
    NotificationSourcesValue original,
    Map<String, NotificationSourceMode> modes,
  ) => saveOrganizationOptions(original, modes, const {});

  @override
  Future<NotificationSourcesValue> saveOrganizationOptions(
    NotificationSourcesValue original,
    Map<String, NotificationSourceMode> modes,
    Map<String, NotificationOrganizationOptions> options,
  ) async {
    if (!identical(original, _value) ||
        _owner == null ||
        _generation == null ||
        _schemaVersion == 2 && !_supportsV2 ||
        _schemaVersion == 3 && !_supportsV3 ||
        options.isNotEmpty && _schemaVersion != 3 ||
        options.entries.any(
          (e) =>
              !e.value.valid ||
              !original.sources.any(
                (s) =>
                    s.sourceRef == e.key &&
                    (s.kind == NotificationSourceKind.community ||
                        s.kind == NotificationSourceKind.officialFleet),
              ),
        ) ||
        modes.length != original.sources.length ||
        original.sources.any((s) => !modes.containsKey(s.sourceRef))) {
      throw const BridgeClientException('notificationPolicies.stale_editor');
    }
    final epoch = _epoch, generation = _generation!;
    _check(epoch, generation);
    final keys = modes.keys.toList()..sort();
    final rules = [
      for (final key in keys)
        {
          'sourceRef': key,
          'mode': modes[key]!.name,
          // Mode-only edits omit all organization fields, including tasks.
          if (_schemaVersion == 3) ...?options[key]?.toWire(),
        },
    ];
    final signature = jsonEncode(rules);
    final operation = _pending.putIfAbsent(
      signature,
      () => List.generate(
        16,
        (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join(),
    );
    notificationSourceDeliveryEpoch(session).value++;
    final response = await session.request(
      _schemaVersion == 3
          ? 'notificationPolicies.saveV3'
          : _schemaVersion == 2
          ? 'notificationPolicies.saveV2'
          : 'notificationPolicies.save',
      accountContext: _owner,
      payload: {
        'schemaVersion': _schemaVersion,
        'expectedRevision': original.revision,
        'operationId': operation,
        'rules': rules,
      },
    );
    _check(epoch, generation);
    final next = parse(response.payload, schemaVersion: _schemaVersion);
    if (next.revision != original.revision + 1 ||
        response.payload['operationId'] != operation ||
        keys.any((key) => next.modes[key] != modes[key]) ||
        options.entries.any(
          (e) => !next.sources.any(
            (s) => s.sourceRef == e.key && s.organizationOptions == e.value,
          ),
        )) {
      throw const BridgeFormatException('Invalid source rule receipt.');
    }
    final codes = {
      for (final source in original.sources)
        source.sourceRef: source.organizationCode,
    };
    final held = NotificationSourcesValue(next.revision, [
      for (final source in next.sources)
        source.copyWith(organizationCode: codes[source.sourceRef]),
    ], supportsOrganizationOptions: next.supportsOrganizationOptions);
    _value = held;
    _pending.clear();
    return held;
  }

  static NotificationSourcesValue parse(
    Map<String, Object?> body, {
    int schemaVersion = 1,
  }) {
    NotificationSourceMode mode(Object? value) =>
        NotificationSourceMode.values.firstWhere(
          (m) => m.name == value,
          orElse: () =>
              throw const BridgeFormatException('Invalid source mode.'),
        );
    final revision = body['revision'], raw = body['sources'];
    if ((schemaVersion < 1 || schemaVersion > 3) ||
        body['schemaVersion'] != schemaVersion ||
        revision is! int ||
        revision < 0 ||
        raw is! List ||
        raw.length > (schemaVersion >= 2 ? 65 : 64)) {
      throw const BridgeFormatException('Invalid source rules.');
    }
    final sources = <NotificationSourceRule>[
      for (final entry in [
        ('room', NotificationSourceKind.room, 'roomMode'),
        ('friends', NotificationSourceKind.friends, 'friendMode'),
        (
          'directMessages',
          NotificationSourceKind.directMessages,
          'directMessageMode',
        ),
        // D389: SCM Core group invitations have their own mode.
        if (body.containsKey('groupMode'))
          ('groups', NotificationSourceKind.room, 'groupMode'),
        // D413: SCM Core group and room chat messages (default on).
        if (body.containsKey('spaceMessageMode'))
          ('spaceMessages', NotificationSourceKind.room, 'spaceMessageMode'),
      ])
        NotificationSourceRule(
          sourceRef: entry.$1,
          kind: entry.$2,
          displayName: '',
          contextLabel: '',
          mode: mode(body[entry.$3]),
        ),
    ];
    final seen = <String>{};
    var communities = 0, officials = 0;
    for (final row in raw) {
      final official =
          schemaVersion >= 2 && row is Map && row['kind'] == 'officialFleet';
      if (row is! Map ||
          row['sourceRef'] is! String ||
          !RegExp(
            official
                ? r'^officialFleet:[a-f0-9]{64}$'
                : r'^organization:[a-f0-9]{64}$',
          ).hasMatch(row['sourceRef'] as String) ||
          !seen.add(row['sourceRef'] as String) ||
          (!official && row['kind'] != 'community') ||
          row['displayName'] is! String ||
          (row['displayName'] as String).trim().isEmpty ||
          (row['logoImageData'] != null && row['logoImageData'] is! String) ||
          (row['organizationCode'] != null &&
              row['organizationCode'] is! String)) {
        throw const BridgeFormatException('Invalid organization source.');
      }
      if (official ? ++officials > 1 : ++communities > 64) {
        throw const BridgeFormatException('Invalid organization source bound.');
      }
      sources.add(
        NotificationSourceRule(
          sourceRef: row['sourceRef'] as String,
          kind: official
              ? NotificationSourceKind.officialFleet
              : NotificationSourceKind.community,
          displayName: row['displayName'] as String,
          contextLabel: '',
          mode: mode(row['mode']),
          logoImageData: row['logoImageData'] as String?,
          organizationCode: row['organizationCode'] as String?,
          organizationOptions: schemaVersion == 3
              ? NotificationOrganizationOptions.parse(row)
              : const NotificationOrganizationOptions(),
        ),
      );
    }
    return NotificationSourcesValue(
      revision,
      sources,
      supportsOrganizationOptions: schemaVersion == 3,
    );
  }

  @override
  void dispose() {
    _closed = true;
    _epoch++;
    _owner = null;
    _value = null;
    _pending.clear();
    _events.cancel();
    _invalidations.close();
  }
}
