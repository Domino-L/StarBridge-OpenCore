part of 'organization_notification_options_test.dart';

Map<String, Object?> _wire(
  int version, {
  NotificationChatMode chat = NotificationChatMode.inherit,
  NotificationChatMode announcement = NotificationChatMode.disabled,
  bool tasks = true,
}) => {
  'schemaVersion': version,
  'revision': 0,
  'roomMode': 'normal',
  'friendMode': 'normal',
  'directMessageMode': 'normal',
  'sources': [
    {
      'sourceRef': _community,
      'kind': 'community',
      'displayName': 'Synthetic',
      'organizationCode': 'SYNTHETIC',
      'mode': 'normal',
      if (version == 3)
        ...NotificationOrganizationOptions(
          chat: chat,
          announcement: announcement,
          tasks: tasks,
          quietEnabled: true,
        ).toWire(),
    },
  ],
};

void _notificationBridgeTests() {
  test('announcement missing follows source mode and all explicit choices round trip', () {
    final defaults = const NotificationOrganizationOptions();
    expect(defaults.announcement, NotificationChatMode.inherit);
    expect(defaults.chat, NotificationChatMode.enabled);
    expect(defaults.tasks, isTrue);
    expect(defaults.activity, NotificationChatMode.disabled);
    final missing = NotificationOrganizationOptions.parse({
      ...defaults.toWire(),
      'typeRules': <Object>[],
    });
    expect(missing.announcement, NotificationChatMode.inherit);
    expect(missing.chat, NotificationChatMode.enabled);
    expect(
      (missing.toWire()['typeRules'] as List)
          .where((t) => t['type'] == 'announcement')
          .single['mode'],
      'inherit',
    );
    for (final mode in NotificationChatMode.values) {
      final draft = defaults.copyWith(announcement: mode);
      expect(NotificationOrganizationOptions.parse(draft.toWire()), draft);
      expect(draft == defaults, mode == NotificationChatMode.inherit);
      expect(
        BridgeNotificationSources.parse(
          _wire(3, announcement: mode),
          schemaVersion: 3,
        ).sources.last.organizationOptions.announcement,
        mode,
      );
    }
  });
  for (final mode in NotificationChatMode.values) {
    test('v3 reads and writes chat option ${mode.name}', () {
      final options = BridgeNotificationSources.parse(
        _wire(3, chat: mode),
        schemaVersion: 3,
      ).sources.last.organizationOptions;
      expect(options.chat, mode);
      expect(options.quietEnabled, isTrue);
      expect(NotificationOrganizationOptions.parse(options.toWire()), options);
      expect(options.copyWith(chat: mode), options);
    });
  }
  for (final version in [1, 2]) {
    test(
      'old bridge v$version retains inherit and disabled schedule defaults',
      () {
        final value = BridgeNotificationSources.parse(
          _wire(version),
          schemaVersion: version,
        );
        expect(value.supportsOrganizationOptions, isFalse);
        expect(
          value.sources.last.organizationOptions,
          const NotificationOrganizationOptions(),
        );
      },
    );
  }
  test('invalid time and duplicate or unknown types fail closed', () {
    for (final options in [
      const NotificationOrganizationOptions(startMinute: 480, endMinute: 480),
      const NotificationOrganizationOptions(startMinute: -1),
      const NotificationOrganizationOptions(endMinute: 1440),
    ]) {
      expect(options.valid, isFalse);
      expect(
        () => NotificationOrganizationOptions.parse(options.toWire()),
        throwsFormatException,
      );
    }
    for (final types in [
      [
        {'type': 'chat', 'mode': 'inherit'},
        {'type': 'chat', 'mode': 'disabled'},
      ],
      [
        {'type': 'unknown', 'mode': 'disabled'},
      ],
      [
        {'type': 'chat', 'mode': 'unknown'},
      ],
    ]) {
      expect(
        () => NotificationOrganizationOptions.parse({
          ...const NotificationOrganizationOptions().toWire(),
          'typeRules': types,
        }),
        throwsFormatException,
      );
    }
  });
  test(
    'v3 negotiates both capabilities and keeps the extended receipt',
    () async {
      final pair = InMemoryBridgeConnection.createPair();
      final session = BridgeClientSession(
        connection: pair.client,
        sessionGeneration: 1,
      );
      session.acceptHostCapabilities([
        'notificationPolicies.readV3',
        'notificationPolicies.saveV3',
      ]);
      const owner = BridgeAccountContext(
        environment: 'fixture',
        authority: 'fixture',
        subject: 'synthetic',
      );
      final requests = <BridgeEnvelope>[];
      final subscription = pair.host.incoming.listen((request) {
        requests.add(request);
        final saving = request.name == 'notificationPolicies.saveV3';
        unawaited(
          pair.host.send(
            BridgeEnvelope(
              protocolVersion: 1,
              messageType: 'response',
              name: request.name,
              correlationId: request.correlationId,
              sessionGeneration: 1,
              accountContext: owner,
              status: 'ok',
              payload: request.name == 'account.getCurrent'
                  ? {'schemaVersion': 1, 'state': 'signedIn'}
                  : {
                      ..._wire(
                        3,
                        tasks: !saving,
                        chat: saving
                            ? NotificationChatMode.disabled
                            : NotificationChatMode.inherit,
                        announcement: saving
                            ? NotificationChatMode.enabled
                            : NotificationChatMode.disabled,
                      ),
                      if (saving) 'revision': 1,
                      if (saving) 'operationId': request.payload['operationId'],
                    },
            ),
          ),
        );
      });
      final port = BridgeNotificationSources(session);
      addTearDown(() async {
        port.dispose();
        await subscription.cancel();
        await session.close();
        await pair.host.close();
      });
      final original = await port.read();
      expect(requests.last.name, 'notificationPolicies.readV3');
      final next = await port.saveOrganizationOptions(
        original,
        original.modes,
        {
          _community: original.sources.last.organizationOptions.copyWith(
            tasks: false,
            chat: NotificationChatMode.disabled,
            announcement: NotificationChatMode.enabled,
          ),
        },
      );
      expect(requests.last.name, 'notificationPolicies.saveV3');
      final rows = requests.last.payload['rules'] as List;
      expect(
        rows.singleWhere((r) => r['sourceRef'] == _community)['tasks'],
        isFalse,
      );
      expect(rows.where((r) => r.containsKey('tasks')), hasLength(1));
      expect(next.sources.last.organizationOptions.tasks, isFalse);
      expect(
        next.sources.last.organizationOptions.chat,
        NotificationChatMode.disabled,
      );
      expect(next.supportsOrganizationOptions, isTrue);
      expect(
        next.sources.last.organizationOptions.announcement,
        NotificationChatMode.enabled,
      );
      session.acceptHostCapabilities(['notificationPolicies.readV3']);
      final before = requests.length;
      await expectLater(
        port.save(next, next.modes),
        throwsA(isA<BridgeClientException>()),
      );
      expect(requests.length, before);
    },
  );
}
