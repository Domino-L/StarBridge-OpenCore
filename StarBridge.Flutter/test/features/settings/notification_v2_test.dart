import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/preferences/chat_flash_preference.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_select_form_field.dart';
import 'package:starbridge_flutter/features/settings/bridge_notification_sources.dart';
import 'package:starbridge_flutter/features/settings/in_memory_notification_settings_adapter.dart';
import 'package:starbridge_flutter/features/settings/notification_audio_controller.dart';
import 'package:starbridge_flutter/features/settings/notification_editor_frame.dart';
import 'package:starbridge_flutter/features/settings/notification_organization_options.dart';
import 'package:starbridge_flutter/features/settings/notification_organization_preset.dart';
import 'package:starbridge_flutter/features/settings/notification_save_queue.dart';
import 'package:starbridge_flutter/features/settings/notification_settings_models.dart';
import 'package:starbridge_flutter/features/settings/notification_settings_module.dart';
import 'package:starbridge_flutter/features/settings/notification_settings_page.dart';
import 'package:starbridge_flutter/features/settings/notification_settings_port.dart';
import 'package:starbridge_flutter/features/settings/notification_sources_connected_panel.dart';
import 'package:starbridge_flutter/features/settings/v2/settings_layout.dart';

import '../../_support/organization_activity_wire.dart';
import '../friends/social_layout_test.dart' show app, size, loadFonts;
import 'notification_audio_test.dart' show AudioFake;
import 'organization_notification_finders.dart';

List<NotificationSourceRule> _rules(int n) => List.generate(
  n,
  (i) => NotificationSourceRule(
    sourceRef: 's$i',
    kind: i == 97
        ? NotificationSourceKind.room
        : i == 98
        ? NotificationSourceKind.operation
        : NotificationSourceKind.community,
    displayName: '示例组织 ${i.toString().padLeft(3, '0')}',
    contextLabel: i == 97
        ? '当前房间'
        : i == 98
        ? '当前行动'
        : '',
    mode: i < 7
        ? NotificationSourceMode.importantOnly
        : i < 13
        ? NotificationSourceMode.doNotDisturb
        : NotificationSourceMode.normal,
  ),
);

class _HeldPort implements NotificationSettingsPort {
  final initial = InMemoryNotificationSettingsAdapter.forReview().current;
  final writes =
      <
        (
          NotificationSettingsValue,
          int,
          Completer<NotificationSettingsWriteResult>,
        )
      >[];
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<NotificationSettingsSnapshot> read() async => initial;
  @override
  Future<NotificationSettingsWriteResult> update(
    NotificationSettingsValue settings, {
    required int expectedRevision,
  }) {
    final gate = Completer<NotificationSettingsWriteResult>();
    writes.add((settings, expectedRevision, gate));
    return gate.future;
  }

  void finish({bool fail = false}) {
    final (value, revision, gate) = writes.last;
    gate.complete(
      fail
          ? const NotificationSettingsWriteResult.failed(
              NotificationSettingsFailure.writeFailed,
            )
          : NotificationSettingsWriteResult.completed(
              NotificationSettingsSnapshot.available(
                settings: value,
                revision: revision + 1,
              ),
            ),
    );
  }

  @override
  Future<void> close() async {}
}

class _Sources implements OrganizationNotificationSourcesPort {
  var current = NotificationSourcesValue(
    0,
    _rules(100),
    supportsOrganizationOptions: true,
  );
  int writes = 0;
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<NotificationSourcesValue> read() async => current;
  @override
  Future<NotificationSourcesValue> save(
    NotificationSourcesValue original,
    Map<String, NotificationSourceMode> modes,
  ) => throw StateError('Expected organisation options');
  @override
  Future<NotificationSourcesValue> saveOrganizationOptions(
    NotificationSourcesValue original,
    Map<String, NotificationSourceMode> modes,
    Map<String, NotificationOrganizationOptions> options,
  ) async {
    expect(original, same(current));
    writes++;
    return current = NotificationSourcesValue(original.revision + 1, [
      for (final rule in original.sources)
        rule.copyWith(
          mode: modes[rule.sourceRef],
          organizationOptions: options[rule.sourceRef],
        ),
    ], supportsOrganizationOptions: true);
  }

  @override
  void dispose() {}
}

Finder key(String id) => find.byKey(Key(id));
Future<void> tap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pump();
  await t.tap(target);
  await t.pump();
}

Future<InMemoryNotificationSettingsAdapter> mount(
  WidgetTester t,
  int count,
) async {
  size(t, const Size(1140, 930));
  final adapter = InMemoryNotificationSettingsAdapter(
    initial: NotificationSettingsSnapshot.available(
      settings: NotificationSettingsValue.reviewDefaults(
        sourceRules: _rules(count),
      ),
      revision: 5,
    ),
  );
  final module = createNotificationSettingsModule(adapter);
  addTearDown(module.dispose);
  await module.initialize();
  await t.pumpWidget(app(NotificationSettingsPage(module: module)));
  await t.pumpAndSettle();
  return adapter;
}

void main() {
  setUpAll(loadFonts);
  for (final fail in [false, true]) {
    testWidgets(
      'immediate write, rollback and leave while pending (failure $fail)',
      (t) async {
        size(t, const Size(1050, 980));
        final port = _HeldPort();
        final module = createNotificationSettingsModule(port);
        addTearDown(module.dispose);
        await module.initialize();
        await t.pumpWidget(app(NotificationSettingsPage(module: module)));
        await t.pumpAndSettle();
        expect(await confirmNotificationLeave(module), isTrue);
        expect(find.byType(NotificationDraftScope), findsNothing);
        expect(key('notification-save'), findsNothing);
        expect(key('notification-discard'), findsNothing);
        final windows = key('notification-channel-windows');
        StarBridgeSwitch control() => t.widget<StarBridgeSwitch>(
          find
              .ancestor(of: windows, matching: find.byType(StarBridgeSwitch))
              .first,
        );
        await tap(t, windows);
        expect(port.writes, hasLength(1));
        expect(control().value, isFalse);
        expect(control().onChanged, isNull);
        expect(
          module.projection.value.settings!.channels.windowsDesktopEnabled,
          isTrue,
        );
        var left = false;
        final leaving = confirmNotificationLeave(module)
          ..then((_) {
            left = true;
          });
        await t.pump();
        expect(left, isFalse);
        expect(key('notification-leave-dialog'), findsNothing);
        port.finish(fail: fail);
        await t.pumpAndSettle();
        expect(await leaving, isTrue);
        expect(control().value, fail);
        expect(control().onChanged, isNotNull);
        expect(module.projection.value.revision, fail ? 11 : 12);
        expect(
          key('notification-failure-retry'),
          fail ? findsOneWidget : findsNothing,
        );
        expect(await confirmNotificationLeave(module), isTrue);
        expect(port.writes, hasLength(1));
      },
    );
    testWidgets(
      'queued changes use the last confirmed value and revision (failure $fail)',
      (t) async {
        size(t, const Size(1050, 980));
        final port = _HeldPort();
        final module = createNotificationSettingsModule(port);
        addTearDown(module.dispose);
        await module.initialize();
        await t.pumpWidget(app(NotificationSettingsPage(module: module)));
        await t.pumpAndSettle();
        await tap(t, key('notification-channel-windows'));
        await tap(t, key('notification-channel-overlay'));
        expect(port.writes, hasLength(1));
        port.finish(fail: fail);
        await t.pump();
        expect(port.writes, hasLength(2));
        expect(port.writes.last.$2, fail ? 11 : 12);
        expect(port.writes.last.$1.channels.windowsDesktopEnabled, fail);
        expect(port.writes.last.$1.channels.overlayEnabled, isFalse);
        port.finish();
        await t.pumpAndSettle();
        expect(module.projection.value.revision, fail ? 12 : 13);
        expect(
          key('notification-failure-retry'),
          fail ? findsOneWidget : findsNothing,
        );
      },
    );
  }

  testWidgets(
    'a failed immediate select restores both the field and the receipt',
    (t) async {
      final adapter = await mount(t, 0);
      adapter.failNextUpdate = true;
      await tap(t, key('notification-preview-control'));
      await t.pumpAndSettle();
      for (final mode in NotificationPreviewMode.values) {
        expect(key('notification-preview-${mode.name}'), findsWidgets);
      }
      await tap(t, key('notification-preview-hiddenDetails').last);
      await t.pumpAndSettle();
      final state = t.state<FormFieldState<NotificationPreviewMode>>(
        find.byType(StarBridgeSelectFormField<NotificationPreviewMode>),
      );
      expect(state.value, NotificationPreviewMode.sourceOnly);
      expect(adapter.current.settings!.previewMode, state.value);
      expect(adapter.current.revision, 5);
      expect(key('notification-failure-retry'), findsOneWidget);
      await tap(t, key('notification-failure-retry'));
      await t.pumpAndSettle();
      expect(key('notification-failure-retry'), findsNothing);
    },
  );

  testWidgets('a transport exception unblocks the next independent write', (
    t,
  ) async {
    final port = _HeldPort();
    final module = createNotificationSettingsModule(port);
    addTearDown(module.dispose);
    await module.initialize();
    await t.pumpWidget(app(NotificationSettingsPage(module: module)));
    await t.pumpAndSettle();
    await tap(t, key('notification-channel-windows'));
    port.writes.single.$3.completeError(StateError('offline'));
    await t.pumpAndSettle();
    expect(module.projection.value.canEdit, isTrue);
    expect(
      module.projection.value.settings!.channels.windowsDesktopEnabled,
      isTrue,
    );
    expect(key('notification-failure-retry'), findsOneWidget);
    await tap(t, key('notification-channel-overlay'));
    expect(port.writes, hasLength(2));
    port.finish();
    await t.pumpAndSettle();
    expect(module.projection.value.revision, 12);
    expect(key('notification-failure-retry'), findsNothing);
  });

  testWidgets(
    'narrow layout keeps all seven normal sources accessible from summary',
    (t) async {
      final adapter = await mount(t, 7);
      t.view.physicalSize = const Size(390, 760);
      await t.pumpAndSettle();
      await tap(t, key('notification-sources-all'));
      await t.pumpAndSettle();
      await tap(t, key('notification-sources-bulk-normal'));
      await t.pumpAndSettle();
      expect(adapter.current.revision, 6);
      expect(find.text('已单独设置 0'), findsOneWidget);
      await tap(t, find.text('返回提醒'));
      await t.pumpAndSettle();
      expect(find.text('7 个 · 0 个单独设置 · 0 个免打扰'), findsOneWidget);
      expect(key('notification-sources-more'), findsNothing);
      expect(key('notification-source-mode-s0'), findsNothing);
      await tap(t, key('notification-sources-all'));
      await t.pumpAndSettle();
      expect(key('notification-source-mode-s6'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
  for (final count in [0, 6, 7]) {
    testWidgets('inline sources at threshold $count', (t) async {
      await mount(t, count);
      expect(
        key('notification-sources-all'),
        count > 6 ? findsOneWidget : findsNothing,
      );
      for (var i = 0; i < count; i++) {
        expect(
          key('notification-source-mode-s$i'),
          count > 6 && i >= 4 ? findsNothing : findsOneWidget,
        );
      }
      expect(
        key('notification-sources-more'),
        count > 6 ? findsOneWidget : findsNothing,
      );
    });
  }
  testWidgets(
    '100 sources, search by name or kind, filters, paging and a single visible-page write',
    (t) async {
      final adapter = await mount(t, 100);
      expect(find.text('100 个 · 7 个单独设置 · 6 个免打扰'), findsOneWidget);
      expect(find.text('还有 9 个单独设置的来源'), findsOneWidget);
      expect(key('notification-source-mode-s3'), findsOneWidget);
      expect(key('notification-source-mode-s4'), findsNothing);
      await tap(t, key('notification-sources-more'));
      await t.pumpAndSettle();
      expect(find.text('按来源设置提醒'), findsOneWidget);
      expect(find.text('1 / 10'), findsOneWidget);
      final search = key('notification-sources-search');
      for (final (text, index) in [('组织 065', 65), ('房间', 97), ('行动', 98)]) {
        await t.enterText(search, text);
        await t.pumpAndSettle();
        expect(key('notification-source-mode-s$index'), findsOneWidget);
        expect(find.text('第 1–1 个，共 1 个'), findsOneWidget);
      }
      await t.enterText(search, '不存在');
      await t.pumpAndSettle();
      expect(find.text('没有符合条件的来源'), findsOneWidget);
      await t.enterText(search, '');
      await t.pumpAndSettle();
      await tap(t, find.text('已单独设置 13'));
      await t.pumpAndSettle();
      expect(find.text('1 / 2'), findsOneWidget);
      await tap(t, key('notification-sources-next'));
      await t.pumpAndSettle();
      expect(find.text('第 11–13 个，共 13 个'), findsOneWidget);
      await tap(t, key('notification-sources-bulk-normal'));
      await t.pumpAndSettle();
      expect(adapter.current.revision, 6);
      expect(find.text('1 / 1'), findsOneWidget);
      expect(find.text('已单独设置 10'), findsOneWidget);
      await tap(t, find.text('全部 100'));
      await t.pumpAndSettle();
      await tap(t, key('notification-sources-next'));
      await t.pumpAndSettle();
      expect(find.text('2 / 10'), findsOneWidget);
      await tap(t, key('notification-sources-bulk-importantOnly'));
      await t.pumpAndSettle();
      expect(adapter.current.revision, 7);
      final result = adapter.current.settings!.sourceRules;
      for (var i = 0; i < 100; i++) {
        expect(
          result[i].mode,
          i >= 10 && i < 20
              ? NotificationSourceMode.importantOnly
              : _rules(100)[i].mode,
        );
      }
      await tap(t, key('notification-sources-prev'));
      await t.pumpAndSettle();
      expect(find.text('1 / 10'), findsOneWidget);
      await t.enterText(search, '组织 065');
      await t.pumpAndSettle();
      await tap(t, find.text('返回提醒'));
      await t.pumpAndSettle();
      expect(find.text('100 个 · 17 个单独设置 · 3 个免打扰'), findsOneWidget);
      await tap(t, key('notification-sources-all'));
      await t.pumpAndSettle();
      expect(find.text('按来源设置提醒'), findsOneWidget);
      expect(find.text('1 / 10'), findsOneWidget);
      expect(t.widget<TextField>(search).controller?.text ?? '', isEmpty);
    },
  );

  testWidgets(
    'bulk important re-enables community tasks even when the mode already matches',
    (t) async {
      size(t, const Size(1150, 960));
      const options = NotificationOrganizationOptions(
        tasks: false,
        activity: NotificationChatMode.enabled,
        quietEnabled: true,
        startMinute: 1200,
      );
      final port = _Sources()
        ..current = NotificationSourcesValue(0, [
          _rules(1).single.copyWith(organizationOptions: options),
        ], supportsOrganizationOptions: true);
      await t.pumpWidget(
        app(
          NotificationSaveFrame(
            owner: port,
            child: NotificationSourcesConnectedPanel(
              port: port,
              expanded: true,
              onOpen: (_) {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(
        port.current.sources.single.mode,
        NotificationSourceMode.importantOnly,
      );
      expect(selectedPreset(t, 's0'), OrganizationPreset.off);
      final important = key('notification-sources-bulk-importantOnly');
      await tapOrganizationControl(t, important);
      expect(port.writes, 1);
      expect(
        port.current.sources.single.organizationOptions,
        options.copyWith(tasks: true),
      );
      expect(selectedPreset(t, 's0'), OrganizationPreset.custom);
      expect(switchValue(t, 's0', 'tasks'), isTrue);
      await tapOrganizationControl(t, important);
      expect(port.writes, 1);
    },
  );

  testWidgets(
    'connected organisation controls stay reachable and survive bulk mode changes',
    (t) async {
      size(t, const Size(1150, 960));
      final port = _Sources();
      await t.pumpWidget(
        app(
          NotificationSaveFrame(
            owner: port,
            child: NotificationSourcesConnectedPanel(
              port: port,
              expanded: true,
              onOpen: (_) {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(selectedPreset(t, 's0'), OrganizationPreset.custom);
      expect(key('notification-source-mode-s0'), findsNothing);
      expect(organizationSegment('s0', '仅关键变化'), findsNothing);
      await tap(
        t,
        find.descendant(
          of: key('notification-source-options-s0'),
          matching: find.text('组织提醒选项'),
        ),
      );
      await t.pumpAndSettle();
      for (final id in [
        'organization-chat',
        'organization-announcement',
        'organization-tasks',
        'organization-quiet',
      ]) {
        expect(key('$id-s0'), findsOneWidget);
      }
      expect(switchValue(t, 's0', 'chat'), isFalse);
      expect(switchValue(t, 's0', 'announcement'), isFalse);
      expect(switchValue(t, 's0', 'tasks'), isTrue);
      expect(key('organization-quiet-start-s0'), findsNothing);
      expect(key('organization-quiet-end-s0'), findsNothing);
      await tapOrganizationControl(t, organizationSwitch('s0', 'quiet'));
      await t.pumpAndSettle();
      expect(port.writes, 1);
      expect(key('organization-quiet-start-s0'), findsOneWidget);
      expect(key('organization-quiet-end-s0'), findsOneWidget);
      expect(
        port.current.sources.first.organizationOptions.quietEnabled,
        isTrue,
      );
      await tap(t, key('notification-sources-bulk-doNotDisturb'));
      await t.pumpAndSettle();
      expect(port.writes, 2);
      expect(
        port.current.sources.first.organizationOptions.quietEnabled,
        isTrue,
      );
      expect(
        port.current.sources
            .take(10)
            .every((r) => r.mode == NotificationSourceMode.doNotDisturb),
        isTrue,
      );
      expect(port.current.sources[13].mode, NotificationSourceMode.normal);
      expect(selectedPreset(t, 's0'), OrganizationPreset.off);
      for (final field in ['quiet', 'quiet-start', 'quiet-end']) {
        expect(key('organization-$field-s0'), findsNothing);
      }
      // From a muted row, turning on only chat leaves tasks explicitly off.
      await tapOrganizationControl(t, organizationSwitch('s0', 'chat'));
      expect(port.current.sources.first.organizationOptions.tasks, isFalse);
      expect(selectedPreset(t, 's0'), OrganizationPreset.custom);
      await tapOrganizationControl(
        t,
        key('notification-sources-bulk-importantOnly'),
      );
      expect(port.writes, 4);
      final first = port.current.sources.first;
      expect(first.mode, NotificationSourceMode.importantOnly);
      expect(first.organizationOptions.tasks, isTrue);
      expect(switchValue(t, 's0', 'tasks'), isTrue);
      expect(switchValue(t, 's0', 'chat'), isFalse);
      expect(switchValue(t, 's0', 'announcement'), isFalse);
      await tapOrganizationControl(t, key('notification-sources-bulk-normal'));
      expect(port.writes, 5);
      expect(selectedPreset(t, 's0'), OrganizationPreset.all);
      for (final row in port.current.sources.take(10)) {
        expect(row.mode, NotificationSourceMode.normal);
        expect(row.organizationOptions.chat, NotificationChatMode.enabled);
        expect(
          row.organizationOptions.announcement,
          NotificationChatMode.enabled,
        );
        expect(row.organizationOptions.tasks, isTrue);
      }
      expect(
        port.current.sources.first.organizationOptions.quietEnabled,
        isTrue,
      );
      expect(
        port.current.sources[10].mode,
        NotificationSourceMode.doNotDisturb,
      );
      await tapOrganizationControl(t, organizationSegment('s0', '免打扰'));
      expect(port.writes, 6);
      expect(
        port.current.sources.first.mode,
        NotificationSourceMode.doNotDisturb,
      );
      expect(port.current.sources[1].mode, NotificationSourceMode.normal);
    },
  );

  testWidgets('v2 groups and existing controls are reachable by key', (
    t,
  ) async {
    size(t, const Size(1180, 900));
    final wire = ActivityWire(eventCapability: true);
    wire.session.acceptHostCapabilities([
      ...wire.session.hostCapabilities,
      'notificationSettings.previewRally',
    ]);
    final flash = ChatFlashPreference(null);
    final audio = NotificationAudioController(AudioFake());
    await audio.refresh();
    final value = NotificationSettingsValue(
      channels: NotificationChannelSettings.newDevice().copyWith(
        sound: const NotificationSoundSettings(
          availability: NotificationSoundAvailability.available,
          enabled: true,
        ),
      ),
      rallyAlertsAvailable: true,
      rallyHotkeys: defaultRallyHotkeys,
      sourceRules: _rules(1),
      previewMode: NotificationPreviewMode.sourceOnly,
      playerActivity: PlayerActivityNotificationSettings.migratedDefault()
          .copyWith(enabled: true, includeOfficialFleet: true),
      continuousPlay: ContinuousPlayReminderSettings.migratedDefault(),
    );
    final module = createNotificationSettingsModule(
      InMemoryNotificationSettingsAdapter(
        initial: NotificationSettingsSnapshot.available(
          settings: value,
          revision: 1,
        ),
      ),
    );
    addTearDown(() async {
      module.dispose();
      audio.dispose();
      flash.dispose();
      await wire.session.close();
    });
    await module.initialize();
    await t.pumpWidget(
      app(
        NotificationSettingsPage(
          module: module,
          chatFlash: flash,
          session: wire.session,
          audio: audio,
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(
      t
          .widgetList<SettingsGroup>(find.byType(SettingsGroup))
          .take(5)
          .map((group) => group.title),
      ['提醒方式', '提示音', '按来源', '成就', '玩家动态'],
    );
    for (final id in [
      'achievement-card',
      'achievement-sound',
      'achievement-position',
      'notification-channel-windows',
      'notification-channel-direct-message',
      'notification-channel-trade',
      'notification-channel-overlay',
      'notification-desktop-position',
      'notification-preview-control',
      'notification-preview-example',
      'notification-test-button',
      'notification-channel-rally',
      'rally-hotkey-accept',
      'rally-hotkey-decline',
      'rally-hotkey-defaults',
      'notification-rally-preview',
      'audio-enabled',
      'audio-volume',
      'audio-preview',
      'audio-preview-invite',
      'audio-preview-message',
      'audio-stop',
      'notification-source-mode-s0',
      'player-activity-card-preview',
      'notification-player-activity-enabled',
      for (final id in [
        'fleet',
        'official-fleet',
        'friends',
        'room',
        'online',
        'offline',
        'game-start',
        'game-stop',
        'background-only',
        'reduce-in-game',
      ])
        'notification-activity-$id',
      'notification-play-enabled',
      'notification-play-first',
      'notification-play-repeat',
      'notification-chat-flash',
      'notification-event-reminders',
    ]) {
      expect(key(id), findsOneWidget, reason: id);
      await t.ensureVisible(key(id));
      await t.pump();
      expect(
        t.getRect(key(id)).overlaps(const Rect.fromLTWH(0, 0, 1180, 900)),
        isTrue,
        reason: id,
      );
    }
    await tap(t, key('notification-event-reminders'));
    await t.pumpAndSettle();
    expect(
      module.projection.value.settings!.channels.eventRemindersEnabled,
      isFalse,
    );
    await t.pumpWidget(app(NotificationSettingsPage(module: module)));
    await t.pumpAndSettle();
    expect(key('notification-channel-sound'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
