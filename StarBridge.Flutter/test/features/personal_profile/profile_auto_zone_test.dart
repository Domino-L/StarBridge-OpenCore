import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/preferences/device_preference_file.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:starbridge_flutter/features/personal_profile/bridge_local_personal_profile.dart';
import 'package:starbridge_flutter/features/personal_profile/bridge_personal_profile_adapter.dart';
import 'package:starbridge_flutter/features/personal_profile/bridge_profile_auto_zone.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_editor.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_module.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_auto_zone.dart';
import 'package:starbridge_flutter/features/settings/in_memory_sync_privacy_adapter.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/features/settings/privacy_settings_page.dart';
import 'package:starbridge_flutter/features/settings/sync_privacy_module.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

import '../settings/local_privacy_page_test.dart'
    show MemoryPrivacy, app, viewport;
import 'local_personal_profile_test.dart' show SavedHangar;
import 'personal_profile_auto_import_bridge_fixture.dart';

class _ZoneConnection extends AutoImportPageConnection {
  String zone = 'America/Regina';
  VoidCallback? beforeDispatch;

  @override
  Future<void> send(BridgeEnvelope request) async {
    if (request.name == 'host.getLocalTimeZone') {
      requests.add(request);
      stream.add(
        BridgeEnvelope.fromJson({
          'protocolVersion': 1,
          'messageType': 'response',
          'name': request.name,
          'correlationId': request.correlationId,
          'sessionGeneration': generation,
          'status': 'ok',
          'payload': {'timeZoneId': zone},
        }),
      );
      return;
    }
    if (request.name == 'account.getCurrent' && pageReads > 0) {
      beforeDispatch?.call();
    }
    await super.send(request);
  }
}

class _Fixture {
  _Fixture({DevicePreferenceFile? store}) {
    connection.eligibleGroup = null;
    session.acceptHostCapabilities(['personalProfile.presentation.write.v1']);
    controller = ProfileAutoZone(
      localZone: bridge.localZone,
      synchronize: bridge.synchronize,
      store: store,
    );
    addTearDown(() async {
      controller.dispose();
      await session.close();
    });
  }
  final connection = _ZoneConnection();
  late final session = BridgeClientSession(
    connection: connection,
    sessionGeneration: 7,
  );
  late final bridge = BridgeProfileAutoZone(session);
  late final ProfileAutoZone controller;
}

void main() {
  test('sign-in and zone changes edit only the fresh schedule group', () async {
    final f = _Fixture();
    final c = f.connection;
    c.pageFields.addAll({
      'availabilityTimeZoneId': 'Asia/Tokyo',
      'activityRhythm': '周末为主',
      'showOnlineTime': false,
      'onlineTimeStart': '20:10',
      'onlineTimeEnd': '23:40',
      'availabilityWindows': [
        {
          'days': [6, 0],
          'startTime': '20:10',
          'endTime': '23:40',
        },
      ],
    });
    // The page keeps what is saved, so compare with what it held before.
    final before = {...c.pageFields};
    f.controller.accountChanged(7);
    await f.controller.initialize();
    expect(f.controller.enabled, isTrue);
    expect(c.writtenGroups, [
      ['schedule'],
    ]);
    expect(c.writes.single.payload['expectedRevision'], 7);
    final fields = c.writes.single.payload['content'] as Map;
    for (final entry in before.entries) {
      expect(
        fields[entry.key],
        entry.key == 'availabilityTimeZoneId' ? c.zone : entry.value,
      );
    }
    expect(c.localSaveCount, 0);
    await f.controller.refresh();
    expect(c.pageReads, 1);
    // Another device already saved the new zone: nothing is left to send.
    c
      ..zone = 'Asia/Tokyo'
      ..pageFields['availabilityTimeZoneId'] = 'Asia/Tokyo'
      ..pageRevision += 1;
    await f.controller.refresh();
    expect(c.pageReads, 2);
    expect(c.writes, hasLength(1));
    // Otherwise the new zone is saved, again with nothing but the schedule.
    c.zone = 'Europe/Berlin';
    await f.controller.refresh();
    expect(c.writtenGroups, [
      ['schedule'],
      ['schedule'],
    ]);
    final next = c.writes.last.payload['content'] as Map;
    for (final entry in before.entries) {
      expect(
        next[entry.key],
        entry.key == 'availabilityTimeZoneId' ? c.zone : entry.value,
      );
    }
  });

  test(
    'signed out and persisted OFF never read or write the profile',
    () async {
      final dir = await Directory.current.createTemp('zone-test-');
      addTearDown(() => dir.delete(recursive: true));
      final store = DevicePreferenceFile(File('${dir.path}/switch'));
      final f = _Fixture(store: store);
      await f.controller.initialize();
      expect(f.connection.requests, isEmpty);
      await f.controller.setEnabled(false);
      f.controller.accountChanged(7);
      await f.controller.refresh();
      expect(f.connection.requests, isEmpty);
      final reopened = _Fixture(store: store);
      reopened.controller.accountChanged(7);
      await reopened.controller.initialize();
      expect(reopened.controller.enabled, isFalse);
      expect(reopened.connection.requests, isEmpty);
      await reopened.controller.setEnabled(true);
      expect(reopened.connection.writes, hasLength(1));
    },
  );

  test(
    'inherited origin disables the switch without converting the group',
    () async {
      final f = _Fixture();
      f.connection.groupOrigins['schedule'] = 'linkedLegacy';
      f.controller.accountChanged(7);
      await f.controller.initialize();
      expect(f.controller.inherited, isTrue);
      expect(f.controller.onChanged, isNull);
      await f.controller.setEnabled(false);
      expect(f.controller.enabled, isTrue);
      expect(f.connection.writes, isEmpty);
    },
  );

  test('editor opening during account recheck defers until a fresh read after close', () async {
    final f = _Fixture();
    final c = f.connection;
    c.beforeDispatch = () {
      c.beforeDispatch = null;
      f.controller.scheduleChanged((editing: true, inherited: false));
    };
    f.controller.accountChanged(7);
    await f.controller.initialize();
    await f.controller.refresh();
    expect(c.writes, isEmpty);
    expect(c.pageReads, 1);
    c.pageFields['activityRhythm'] = '稳定活跃';
    c.pageRevision++;
    f.controller.scheduleChanged((editing: false, inherited: false));
    await Future<void>.delayed(Duration.zero);
    expect(c.pageReads, 2);
    expect(c.writes.single.payload['expectedRevision'], 8);
    expect(
      (c.writes.single.payload['content'] as Map)['activityRhythm'],
      '稳定活跃',
    );
  });

  test(
    'lossy group is silent until a new trigger, old servers are skipped',
    () async {
      final f = _Fixture();
      f.connection
        ..rejectedGroup = 'schedule'
        ..lossyField = 'availabilityTimeZoneId';
      f.controller.accountChanged(7);
      await f.controller.initialize();
      await Future<void>.delayed(Duration.zero);
      expect(f.connection.writes, hasLength(1));
      f.connection.versioned = false;
      await f.controller.refresh();
      expect(f.connection.pageReads, 2);
      expect(f.connection.writes, hasLength(1));
    },
  );

  test('parked editing lease holds a zone change until editing ends', () async {
    final f = _Fixture();
    final module = createPersonalProfileModule(
      BridgeLocalPersonalProfile(
        f.session,
        remote: BridgePersonalProfileAdapter(f.session),
        hangar: SavedHangar.new,
      ),
    );
    addTearDown(module.dispose);
    final state = (module as ProfileScheduleSource).scheduleState;
    state.addListener(() => f.controller.scheduleChanged(state.value));
    await module.initialize();
    final editor = module as PersonalProfileEditingSession;
    expect(editor.beginEditing(), isTrue);
    f.controller.accountChanged(7);
    await f.controller.initialize();
    await f.controller.refresh();
    expect(f.connection.writes, isEmpty);
    f.connection.zone = 'Asia/Shanghai';
    editor.endEditing();
    await Future<void>.delayed(Duration.zero);
    final content = f.connection.writes.single.payload['content'] as Map;
    expect(content['availabilityTimeZoneId'], 'Asia/Shanghai');
  });

  test('sign out cancels a waiting local zone read', () async {
    final zone = Completer<String>();
    var calls = 0;
    final controller = ProfileAutoZone(
      localZone: () => zone.future,
      synchronize: (_, _, _) async {
        calls++;
        return false;
      },
    );
    addTearDown(controller.dispose);
    controller.accountChanged(7);
    final pending = controller.initialize();
    await Future<void>.delayed(Duration.zero);
    controller.accountChanged(null);
    zone.complete('Asia/Tokyo');
    await pending;
    expect(calls, 0);
  });

  testWidgets(
    'profile and privacy share the device switch and inherited reason',
    (tester) async {
      viewport(tester, const Size(2200, 2200));
      final f = _Fixture();
      await f.controller.initialize();
      final profile = createPersonalProfileModule(
        BridgeLocalPersonalProfile(
          f.session,
          remote: BridgePersonalProfileAdapter(f.session),
          hangar: SavedHangar.new,
        ),
      );
      addTearDown(profile.dispose);
      final state = (profile as ProfileScheduleSource).scheduleState;
      state.addListener(() => f.controller.scheduleChanged(state.value));
      await profile.initialize();
      final projection = profile.projection.value;
      final local = LocalPrivacyController(MemoryPrivacy());
      final sync = createSyncPrivacyModule(
        InMemorySyncPrivacyAdapter.forReview(),
      );
      addTearDown(local.dispose);
      addTearDown(sync.dispose);
      await tester.pumpWidget(
        app(
          ProfileAutoZoneScope(
            notifier: f.controller,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    child: PersonalProfileEditorPanel(
                      projection: projection,
                      onSave: profile.save,
                      onCancel: () {},
                      onSaved: () {},
                      moduleLayout: projection.moduleLayout,
                      onWallpaperChanged: (_) {},
                    ),
                  ),
                ),
                Expanded(
                  child: PrivacySettingsPage(
                    localPrivacy: local,
                    syncPrivacy: sync,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('profile-schedule-editor')));
      await tester.pumpAndSettle();
      StarBridgeSwitch control(String id) => tester.widget<StarBridgeSwitch>(
        find.byWidgetPredicate(
          (w) => w is StarBridgeSwitch && w.controlKey == Key(id),
        ),
      );
      const editor = 'profile-schedule-auto-zone',
          settings = 'privacy-auto-zone';
      expect(control(editor).value, isTrue);
      expect(control(settings).value, isTrue);
      control(editor).onChanged!(false);
      await tester.pumpAndSettle();
      expect(control(settings).value, isFalse);
      control(settings).onChanged!(true);
      await tester.pumpAndSettle();
      expect(control(editor).value, isTrue);
      f.connection.groupOrigins['schedule'] = 'linkedLegacy';
      await profile.refresh();
      await tester.pumpAndSettle();
      expect(control(editor).onChanged, isNull);
      expect(control(settings).onChanged, isNull);
      expect(find.text('游玩时段正在沿用星际市场资料，改成自己填写后才能自动设置。'), findsNWidgets(2));
      expect(f.connection.writes, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
