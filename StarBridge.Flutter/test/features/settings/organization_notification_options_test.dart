import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/icons/standard_icon.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/common/organization_settings_layout.dart';
import 'package:starbridge_flutter/features/settings/bridge_notification_sources.dart';
import 'package:starbridge_flutter/features/settings/notification_editor_frame.dart';
import 'package:starbridge_flutter/features/settings/notification_organization_controls.dart';
import 'package:starbridge_flutter/features/settings/notification_organization_options.dart';
import 'package:starbridge_flutter/features/settings/notification_settings_models.dart';
import 'package:starbridge_flutter/features/settings/notification_organization_preset.dart';
import 'package:starbridge_flutter/features/settings/notification_sources_connected_panel.dart';
import 'package:starbridge_flutter/features/settings/organization_notification_leave_guard.dart';
import 'package:starbridge_flutter/features/settings/organization_notification_pane.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import '../friends/social_layout_test.dart' show app, loadFonts, size;

import 'organization_notification_finders.dart';

part 'organization_notification_bridge_cases.dart';
part 'organization_notification_preset_cases.dart';

final _community = 'organization:${'a' * 64}';
final _official = 'officialFleet:${'b' * 64}';
NotificationSourceRule _rule(String key, {bool official = false}) =>
    NotificationSourceRule(
      sourceRef: key,
      kind: official
          ? NotificationSourceKind.officialFleet
          : NotificationSourceKind.community,
      displayName: 'Synthetic',
      contextLabel: '',
      mode: NotificationSourceMode.normal,
      organizationCode: official ? null : 'SYNTHETIC',
    );

class _Port implements OrganizationNotificationSourcesPort {
  NotificationSourcesValue value = NotificationSourcesValue(0, [
    _rule(_community),
    _rule(_official, official: true),
  ], supportsOrganizationOptions: true);
  final events = StreamController<void>.broadcast();
  final writes = <Map<String, NotificationOrganizationOptions>>[];
  Object? readFailure, saveFailure;
  int reads = 0;
  @override
  Stream<void> get invalidations => events.stream;
  @override
  Future<NotificationSourcesValue> read() async {
    reads++;
    if (readFailure case final error?) throw error;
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
    writes.add(Map.of(options));
    if (saveFailure case final error?) throw error;
    return value = NotificationSourcesValue(original.revision + 1, [
      for (final source in original.sources)
        source.copyWith(
          mode: modes[source.sourceRef],
          organizationOptions: options[source.sourceRef],
        ),
    ], supportsOrganizationOptions: true);
  }

  @override
  void dispose() {}
}

void main() {
  setUpAll(loadFonts);
  _notificationBridgeTests();
  _notificationPresetTests();
  test('preset labels are localized in three languages', () {
    for (final (locale, labels) in [
      (const Locale('zh', 'CN'), ['提醒', '免打扰', '自定义']),
      (const Locale('zh', 'TW'), ['提醒', '勿擾', '自訂']),
      (const Locale('en', 'US'), ['Notify', 'Do not disturb', 'Custom']),
    ]) {
      final strings = AppStrings.resolve(locale);
      expect([
        for (final preset in OrganizationPreset.values)
          strings.text('settings.notification.preset.${preset.name}'),
      ], labels);
    }
  });
  testWidgets('announcement switch edits the draft and round trips', (
    tester,
  ) async {
    size(tester, const Size(1100, 1500));
    OrganizationChoice draft = (
      mode: NotificationSourceMode.normal,
      options: const NotificationOrganizationOptions(),
    );
    await tester.pumpWidget(
      app(
        StatefulBuilder(
          builder: (context, setState) => NotificationOrganizationControls(
            sourceRef: _community,
            official: false,
            mode: draft.mode,
            value: draft.options,
            enabled: true,
            onChanged: (next) => setState(() => draft = next),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final selector = organizationSwitch(_community, 'announcement');
    expect(switchValue(tester, _community, 'announcement'), isTrue);
    for (final mode in [
      NotificationChatMode.disabled,
      NotificationChatMode.enabled,
    ]) {
      await tapOrganizationControl(tester, selector);
      expect(draft.mode, NotificationSourceMode.normal);
      expect(draft.options.announcement, mode);
      expect(
        NotificationOrganizationOptions.parse(draft.options.toWire()),
        draft.options,
      );
      expect(
        switchValue(tester, _community, 'announcement'),
        mode == NotificationChatMode.enabled,
      );
    }
    expect(tester.takeException(), isNull);
  });
  testWidgets('global read failure offers reload without editable sources', (
    tester,
  ) async {
    size(tester, const Size(1100, 1500));
    final port = _Port()..readFailure = StateError('synthetic read failure');
    addTearDown(port.events.close);
    await tester.pumpWidget(
      app(
        NotificationEditorFrame(
          owner: port,
          child: SingleChildScrollView(
            child: NotificationSourcesConnectedPanel(port: port),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('notification-sources-reload')),
      findsOneWidget,
    );
    expect(find.byType(NotificationOrganizationControls), findsNothing);
    port.readFailure = null;
    await tester.tap(find.byKey(const Key('notification-sources-reload')));
    await tester.pumpAndSettle();
    expect(find.byType(NotificationOrganizationControls), findsNWidgets(2));
    expect(port.reads, 2);
    expect(tester.takeException(), isNull);
  });
  for (final official in [false, true]) {
    testWidgets(
      'save failure retains editable organization draft official=$official',
      (tester) async {
        size(tester, const Size(1100, 1500));
        final port = _Port();
        addTearDown(port.events.close);
        await tester.pumpWidget(
          app(
            SingleChildScrollView(
              child: OrganizationNotificationPane(
                create: () => port,
                communityCode: official ? null : 'SYNTHETIC',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final source = official ? _official : _community;
        const draft = NotificationOrganizationOptions(
          chat: NotificationChatMode.enabled,
          announcement: NotificationChatMode.disabled,
          quietEnabled: true,
          startMinute: 123,
          endMinute: 456,
        );
        await tapOrganizationControl(
          tester,
          organizationSwitch(source, 'announcement'),
        );
        await tapOrganizationControl(
          tester,
          organizationSwitch(source, 'quiet'),
        );
        for (final (field, text) in [('start', '02:03'), ('end', '07:36')]) {
          await tester.enterText(
            find.byKey(Key('organization-quiet-$field-$source')),
            text,
          );
          await tester.pumpAndSettle();
        }
        expect(port.writes, isEmpty);
        const mode = NotificationSourceMode.normal;
        Future<void> save() => tapOrganizationControl(
          tester,
          find.byKey(const Key('organization-notification-save-options')),
        );

        for (final error in [
          const BridgeRemoteException('notificationPolicies.save_failed'),
        ]) {
          port.saveFailure = error;
          await save();
          expect(
            find.byKey(const Key('organization-notification-pane')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('organization-notification-retry')),
            findsNothing,
          );
          expect(
            find.text(
              AppStrings.resolve(const Locale('zh', 'CN'))
                  .text('settings.notification.error.writeFailed'),
            ),
            findsOneWidget,
          );
          final controls = tester.widget<NotificationOrganizationControls>(
            find.byType(NotificationOrganizationControls),
          );
          expect(controls.enabled, isTrue);
          expect(controls.value, draft);
          expect(controls.mode, mode);
          for (final (field, time) in [('start', '02:03'), ('end', '07:36')]) {
            final input = find.byKey(Key('organization-quiet-$field-$source'));
            expect(tester.widget<TextField>(input).controller!.text, time);
          }
        }
        port.saveFailure = null;
        await save();
        expect(
          find.text(
            AppStrings.resolve(const Locale('zh', 'CN'))
                .text('settings.notification.error.writeFailed'),
          ),
          findsNothing,
        );
        expect(port.reads, 1);
        final saved = tester.widget<NotificationOrganizationControls>(
          find.byType(NotificationOrganizationControls),
        );
        expect(saved.value, draft);
        expect(saved.mode, mode);
        expect(port.value.modes[source], mode);
        expect(port.writes, hasLength(2));
        expect(port.writes.last, port.writes.first);
        expect(port.writes.last[source], draft);
        expect(tester.takeException(), isNull);
      },
    );
    testWidgets('a failed preset stays unsaved official=$official', (
      tester,
    ) async {
      size(tester, const Size(1100, 1500));
      final port = _Port();
      addTearDown(port.events.close);
      await tester.pumpWidget(
        app(
          SingleChildScrollView(
            child: OrganizationNotificationPane(
              create: () => port,
              communityCode: official ? null : 'SYNTHETIC',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final source = official ? _official : _community;
      final failed = find.text(
        AppStrings.resolve(const Locale('zh', 'CN'))
            .text('settings.notification.error.writeFailed'),
      );
      Future<void> mute() =>
          tapOrganizationControl(tester, organizationSegment(source, '免打扰'));
      port.saveFailure = const BridgeRemoteException(
        'notificationPolicies.save_failed',
      );
      await mute();
      expect(failed, findsOneWidget);
      expect(selectedPreset(tester, source), OrganizationPreset.all);
      expect(port.value.modes[source], NotificationSourceMode.normal);
      expect(await confirmOrganizationNotificationLeave(), isTrue);
      port.saveFailure = null;
      await mute();
      expect(failed, findsNothing);
      expect(selectedPreset(tester, source), OrganizationPreset.off);
      expect(port.value.modes[source], NotificationSourceMode.doNotDisturb);
      expect(tester.takeException(), isNull);
    });
    testWidgets('read failure offers retry official=$official', (tester) async {
      size(tester, const Size(1100, 1500));
      final port = _Port()..readFailure = StateError('synthetic read failure');
      addTearDown(port.events.close);
      await tester.pumpWidget(
        app(
          SingleChildScrollView(
            child: OrganizationNotificationPane(
              create: () => port,
              communityCode: official ? null : 'SYNTHETIC',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('organization-notification-retry')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('organization-notification-pane')),
        findsNothing,
      );
      port.readFailure = null;
      await tester.tap(
        find.byKey(const Key('organization-notification-retry')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('organization-notification-pane')),
        findsOneWidget,
      );
      expect(port.reads, 2);
    });
  }
  testWidgets(
    'global save_failed retains editable draft until successful retry',
    (tester) async {
      size(tester, const Size(1100, 1500));
      final port = _Port()
        ..saveFailure = const BridgeRemoteException(
          'notificationPolicies.save_failed',
        );
      addTearDown(port.events.close);
      await tester.pumpWidget(
        app(
          NotificationEditorFrame(
            owner: port,
            child: SingleChildScrollView(
              child: NotificationSourcesConnectedPanel(port: port),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      var controls = tester.widget<NotificationOrganizationControls>(
        find.byType(NotificationOrganizationControls).first,
      );
      final draft = controls.value.copyWith(
        chat: NotificationChatMode.disabled,
        quietEnabled: true,
        startMinute: 123,
      );
      controls.onChanged((mode: controls.mode, options: draft));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('notification-save')));
      await tester.pumpAndSettle();
      controls = tester.widget<NotificationOrganizationControls>(
        find.byType(NotificationOrganizationControls).first,
      );
      expect(controls.enabled, isTrue);
      expect(controls.value, draft);
      expect(
        find.text(
          AppStrings.resolve(const Locale('zh', 'CN'))
              .text('settings.notification.error.writeFailed'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('notification-sources-reload')),
        findsNothing,
      );
      controls.onChanged((
        mode: controls.mode,
        options: draft.copyWith(endMinute: 456),
      ));
      await tester.pumpAndSettle();
      port.saveFailure = null;
      await tester.tap(find.byKey(const Key('notification-save')));
      await tester.pumpAndSettle();
      expect(port.writes, hasLength(2));
      expect(port.writes.last[_community], draft.copyWith(endMinute: 456));
      expect(port.reads, 1);
      expect(
        find.text(
          AppStrings.resolve(const Locale('zh', 'CN'))
              .text('settings.notification.error.writeFailed'),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );
  for (final failure in [
    StateError('unconfirmed'),
    const BridgeRemoteException('notificationPolicies.unconfirmed'),
  ]) {
    testWidgets('global uncertain write freezes options: $failure', (
      tester,
    ) async {
      size(tester, const Size(1100, 1500));
      final port = _Port()..saveFailure = failure;
      addTearDown(port.events.close);
      await tester.pumpWidget(
        app(
          NotificationEditorFrame(
            owner: port,
            child: SingleChildScrollView(
              child: NotificationSourcesConnectedPanel(port: port),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      NotificationOrganizationControls controls() =>
          tester.widget<NotificationOrganizationControls>(
            find.byType(NotificationOrganizationControls).first,
          );
      final staleChange = controls().onChanged;
      final draft = controls().value.copyWith(
        chat: NotificationChatMode.disabled,
        quietEnabled: true,
        startMinute: 123,
      );
      staleChange((mode: NotificationSourceMode.normal, options: draft));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('notification-save')));
      await tester.pumpAndSettle();
      expect(controls().enabled, isFalse);
      expect(controls().value, draft);
      expect(port.writes, hasLength(1));
      staleChange((
        mode: NotificationSourceMode.normal,
        options: draft.copyWith(endMinute: 456),
      ));
      await tester.pumpAndSettle();
      expect(controls().value, draft);
      expect(port.writes, hasLength(1));
      expect(port.reads, 1);
      expect(
        find.byKey(const Key('notification-sources-reload')),
        findsNothing,
      );
      port.saveFailure = null;
      await tester.tap(find.byKey(const Key('notification-save')));
      await tester.pumpAndSettle();
      expect(port.writes, hasLength(2));
      expect(port.writes.last, port.writes.first);
      expect(controls().enabled, isTrue);
      expect(controls().value, draft);
      expect(port.reads, 1);
      expect(tester.takeException(), isNull);
    });
  }
  test(
    'all new copy is present in three languages with correct activity source',
    () {
      for (final locale in AppStrings.supportedLocales) {
        final strings = AppStrings.resolve(locale);
        for (final key in [
          'summary',
          'chat',
          'announcement',
          'tasks',
          'quiet',
          'start',
          'end',
          'quietHint',
          'invalidTime',
          'rallyIndependent',
          'upgrade',
          'save',
        ]) {
          final full = 'settings.notification.organization.$key';
          expect(strings.text(full), isNot(full));
          expect(strings.text(full), isNot(contains('待确认')));
        }
        // TODO 75: community members and main fleet members are now separate switches.
        final label = strings.text(
          'settings.notification.activity.audience.organization',
        );
        expect(label, isNot(contains('RSI')));
        expect(label, isNot(contains('主舰队')));
        expect(
          strings.text('settings.notification.activity.audience.officialFleet'),
          anyOf('主舰队成员', '主艦隊成員', 'Main fleet members'),
        );
      }
    },
  );
  for (final official in [false, true]) {
    testWidgets(
      'expanded organization controls and scoped save official=$official',
      (tester) async {
        size(tester, const Size(1000, 1200));
        final port = _Port();
        addTearDown(port.events.close);
        await tester.pumpWidget(
          app(
            SingleChildScrollView(
              child: OrganizationNotificationPane(
                create: () => port,
                communityCode: official ? null : 'SYNTHETIC',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final controls = tester.widget<NotificationOrganizationControls>(
          find.byType(NotificationOrganizationControls),
        );
        expect(controls.official, official);
        final ref = controls.sourceRef;
        expect(find.byType(TextField), findsNothing);
        expect(find.text('每天定时不提醒'), findsOneWidget);
        expect(controls.value.announcement, NotificationChatMode.inherit);
        expect(switchValue(tester, ref, 'announcement'), isTrue);
        expect(switchValue(tester, ref, 'chat'), isTrue);
        expect(
          organizationSwitch(ref, 'tasks'),
          official ? findsNothing : findsOneWidget,
        );
        expect(selectedPreset(tester, ref), OrganizationPreset.all);
        expect(
          find.textContaining('Alt+8'),
          official ? findsOneWidget : findsNothing,
        );
        expect(find.byType(ExpansionTile), findsNothing);
        await tapOrganizationControl(
          tester,
          organizationSwitch(ref, 'announcement'),
        );
        expect(selectedPreset(tester, ref), OrganizationPreset.custom);
        await tapOrganizationControl(tester, organizationSwitch(ref, 'quiet'));
        expect(find.byType(TextField), findsNWidgets(2));
        expect(port.writes, isEmpty);
        await tester.ensureVisible(
          find.byKey(const Key('organization-notification-save-options')),
        );
        await tester.tap(
          find.byKey(const Key('organization-notification-save-options')),
        );
        await tester.pumpAndSettle();
        final key = official ? _official : _community;
        expect(port.writes.single.keys, [key]);
        expect(port.writes.single[key]!.chat, NotificationChatMode.enabled);
        expect(
          port.writes.single[key]!.announcement,
          NotificationChatMode.disabled,
        );
        expect(
          port.value.sources
              .singleWhere((s) => s.sourceRef != key)
              .organizationOptions,
          const NotificationOrganizationOptions(),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'global editor saves source mode and organization options in one revision',
    (tester) async {
      size(tester, const Size(1100, 1500));
      final port = _Port();
      addTearDown(port.events.close);
      await tester.pumpWidget(
        app(
          NotificationEditorFrame(
            owner: port,
            child: SingleChildScrollView(
              child: NotificationSourcesConnectedPanel(port: port),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tapOrganizationControl(
        tester,
        organizationSegment(_community, '免打扰'),
      );
      await tapOrganizationControl(
        tester,
        organizationSwitch(_official, 'quiet'),
      );
      for (final (field, time) in [('start', '02:00'), ('end', '04:00')]) {
        await tester.enterText(
          find.byKey(Key('organization-quiet-$field-$_official')),
          time,
        );
        await tester.pumpAndSettle();
      }
      expect(port.writes, isEmpty);
      final element = tester.element(
        find.byType(NotificationOrganizationControls).first,
      );
      expect(await NotificationDraftScope.of(element)!.save(), isTrue);
      await tester.pumpAndSettle();
      expect(port.writes, hasLength(1));
      expect(
        port.writes.single[_community]!.chat,
        NotificationChatMode.enabled,
      );
      expect(port.value.modes[_community], NotificationSourceMode.doNotDisturb);
      expect(port.value.modes[_official], NotificationSourceMode.normal);
      expect(port.writes.single[_official]!.startMinute, 120);
      expect(port.writes.single[_official]!.endMinute, 240);
      expect(
        port.writes.single[_community]!.announcement,
        NotificationChatMode.inherit,
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('invalid time remains editable and blocks organization save', (
    tester,
  ) async {
    size(tester, const Size(1000, 1200));
    final port = _Port();
    addTearDown(port.events.close);
    await tester.pumpWidget(
      app(
        SingleChildScrollView(
          child: OrganizationNotificationPane(
            create: () => port,
            communityCode: 'SYNTHETIC',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tapOrganizationControl(
      tester,
      organizationSwitch(_community, 'quiet'),
    );
    await tester.enterText(
      find.byKey(ValueKey('organization-quiet-start-$_community')),
      '25:00',
    );
    await tester.pumpAndSettle();
    expect(find.text('请填写 00:00–23:59 的时间，开始和结束不能相同。'), findsOneWidget);
    expect(port.writes, isEmpty);
    await tester.enterText(
      find.byKey(ValueKey('organization-quiet-start-$_community')),
      '23:59',
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<NotificationOrganizationControls>(
            find.byType(NotificationOrganizationControls),
          )
          .value
          .startMinute,
      1439,
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets('invalid global draft stays editable without sending a write', (
    tester,
  ) async {
    size(tester, const Size(1100, 1500));
    final port = _Port();
    addTearDown(port.events.close);
    await tester.pumpWidget(
      app(
        NotificationEditorFrame(
          owner: port,
          child: SingleChildScrollView(
            child: NotificationSourcesConnectedPanel(port: port),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    var controls = tester
        .widgetList<NotificationOrganizationControls>(
          find.byType(NotificationOrganizationControls),
        )
        .first;
    controls.onChanged((
      mode: controls.mode,
      options: controls.value.copyWith(startMinute: -1),
    ));
    await tester.pumpAndSettle();
    final scope = NotificationDraftScope.of(
      tester.element(find.byType(NotificationOrganizationControls).first),
    )!;
    expect(await scope.save(), isFalse);
    await tester.pumpAndSettle();
    expect(port.writes, isEmpty);
    controls = tester
        .widgetList<NotificationOrganizationControls>(
          find.byType(NotificationOrganizationControls),
        )
        .first;
    expect(controls.enabled, isTrue);
    controls.onChanged((
      mode: controls.mode,
      options: controls.value.copyWith(startMinute: 120),
    ));
    await tester.pumpAndSettle();
    expect(await scope.save(), isTrue);
    await tester.pumpAndSettle();
    expect(port.writes, hasLength(1));
    expect(tester.takeException(), isNull);
  });
  for (final selected in ['privacy', 'notifications']) {
    testWidgets('myself summary and section navigation on $selected', (
      tester,
    ) async {
      size(tester, const Size(1000, 1000));
      await tester.pumpWidget(
        app(
          OrganizationSettingsLayout(
            sections: [
              for (final id in ['privacy', 'notifications'])
                (
                  id: id,
                  icon: StandardIconSemantic.verifiedUser,
                  group: 'mineGroup',
                ),
            ],
            label: (key) => key,
            selected: selected,
            onSelected: (_) async {},
            content: const Text('existing-fields'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('organization-personal-result')),
        selected == 'privacy' ? findsNothing : findsOneWidget,
      );
      expect(find.text('existing-fields'), findsOneWidget);
      expect(find.byKey(ValueKey('settings-nav-$selected')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
