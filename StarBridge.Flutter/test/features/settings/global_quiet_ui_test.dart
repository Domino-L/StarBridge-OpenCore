import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/shell/widgets/global_quiet_top_bar.dart';
import 'package:starbridge_flutter/app/tray/tray_global_quiet_actions.dart';
import 'package:starbridge_flutter/app/tray/tray_quick_panel.dart';
import 'package:starbridge_flutter/app/tray/tray_quiet_row.dart';
import 'package:starbridge_flutter/app/tray/tray_surface_snapshot.dart';
import 'package:starbridge_flutter/design_system/brand/brand_lockup_spec.dart';
import 'package:starbridge_flutter/app/global_quiet/global_quiet_custom_dialog.dart';
import 'package:starbridge_flutter/features/settings/global_quiet_settings_section.dart';
import 'package:starbridge_flutter/features/settings/v2/settings_layout.dart';
import 'package:starbridge_flutter/app/global_quiet/global_quiet_source.dart';
import 'package:starbridge_flutter/app/global_quiet/global_quiet_ui.dart';
import 'package:starbridge_flutter/app/routing/notification_settings_route.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import '../../_support/visual_output_dir.dart';
import '../friends/social_layout_test.dart' show loadFonts, size;

import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';

import '../../shared/clock_field_test.dart' show pickClock;

const _visualKey = Key('dnd-visual');

void main() {
  setUpAll(loadFonts);
  testWidgets('settings writes the owning Host fields and renders a schedule', (
    tester,
  ) async {
    final host = _QuietHost();
    await _mount(
      tester,
      GlobalQuietSettingsSection(source: host.source),
      width: 620,
    );
    expect(find.text('免打扰'), findsOneWidget);
    expect(
      find.text('开启后，新消息不会发出提示音、弹出通知或闪烁任务栏。消息照常接收，免打扰结束时汇总提醒一次。'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('quiet-toggle')), findsOneWidget);
    await _tap(tester, _switchRow('quiet-toggle'));
    expect(host.last.name, 'notificationDnd.turnOn');
    expect(host.last.payload, {'schemaVersion': 1});
    await _tap(tester, find.text('2 小时'));
    expect(host.last.name, 'notificationDnd.save');
    expect(host.last.payload, {
      'schemaVersion': 1,
      'expectedRevision': 1,
      'defaultDuration': {'kind': 'hours2'},
      'schedules': [],
      'rallyException': false,
    });
    await _tap(tester, find.byKey(const Key('quiet-add')));
    final schedule = (host.last.payload['schedules'] as List).single as Map;
    final id = schedule['id'];
    expect(host.last.payload['expectedRevision'], 2);
    expect(schedule, {
      'id': id,
      'start': '23:00',
      'end': '08:00',
      'days': [1, 2, 3, 4, 5, 6, 7],
    });
    await _tap(tester, find.byKey(ValueKey('quiet-$id-day-7')));
    expect((host.last.payload['schedules'] as List).single, {
      ...schedule,
      'days': [1, 2, 3, 4, 5, 6],
    });
    await _tap(tester, _switchRow('quiet-rally'));
    expect(host.last.payload['rallyException'], true);
    expect(host.last.payload['defaultDuration'], {'kind': 'hours2'});
    await _capture(tester, 'dnd-settings-dark.png');
    await _tap(tester, find.byKey(ValueKey('quiet-remove-$id')));
    expect(host.last.payload['schedules'], isEmpty);
    await _tap(tester, _switchRow('quiet-toggle'));
    expect(host.last.name, 'notificationDnd.turnOff');
    expect(host.last.payload, {'schemaVersion': 1});
    await host.dispose(tester);
  });

  testWidgets('settings hides the full section without DND capability', (
    tester,
  ) async {
    final host = _QuietHost(supported: false);
    await _mount(tester, GlobalQuietSettingsSection(source: host.source));
    expect(find.byKey(const Key('global-quiet-settings')), findsNothing);
    expect(find.text('免打扰'), findsNothing);
    expect(find.byKey(const Key('quiet-toggle')), findsNothing);
    expect(host.requests, isEmpty);
    await host.dispose(tester);
  });

  testWidgets('settings toggle falls back from a legacy deadline default', (
    tester,
  ) async {
    final host = _QuietHost()..duration = _expiredDefault;
    await _mount(tester, GlobalQuietSettingsSection(source: host.source));
    expect(host.source.value.defaultDuration.toWire(), _expiredDefault);
    await _tap(tester, _switchRow('quiet-toggle'));
    expect(host.last.name, 'notificationDnd.turnOn');
    expect(host.last.payload['duration'], {'kind': 'hours1'});
    await host.dispose(tester);
  });

  testWidgets('tray start uses a duration when the default is a deadline', (
    tester,
  ) async {
    final host = _QuietHost()..duration = _expiredDefault;
    await _mount(
      tester,
      TrayQuietRow(
        active: false,
        until: null,
        onStart: (duration, remember) => runTrayGlobalQuietAction(host.source, {
          'action': 'quietOn',
          if (duration != null) 'duration': duration.toWire(),
          'remember': remember,
        }, null),
        onOff: () async {},
        onSettings: () async {},
      ),
      width: 336,
    );
    expect(host.source.value.defaultDuration.toWire(), _expiredDefault);
    await _tap(tester, find.byKey(const Key('tray-quiet-menu')));
    await _tap(tester, find.text('按默认时长开启'));
    expect(host.last.name, 'notificationDnd.turnOn');
    expect(host.last.payload['duration'], {'kind': 'hours1'});
    await host.dispose(tester);
  });

  testWidgets('failed custom save keeps the entered duration for retry', (
    tester,
  ) async {
    final host = _QuietHost()..nextSaveError = 'write_failed';
    await _mount(tester, GlobalQuietSettingsSection(source: host.source));
    await _tap(tester, find.text('自定义…'));
    final hours = find.byKey(const Key('quiet-hours'));
    await pickClock(tester, 'quiet', 'hours', 5);
    await _tap(tester, find.byKey(const Key('quiet-confirm')));
    expect(host.last.payload['defaultDuration'], {
      'kind': 'minutes',
      'minutes': 300,
    });
    expect(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.text('未能更新免打扰，请重试。'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: hours, matching: find.text('05')),
      findsOneWidget,
    );
    await _tap(tester, find.byKey(const Key('quiet-confirm')));
    expect(host.source.value.defaultDuration.minutes, 300);
    expect(hours, findsNothing);
    await host.dispose(tester);
  });

  for (final (locale, from, to, back, ok) in [
    (const Locale('zh', 'CN'), '开始时间', '结束时间', '返回', '确定'),
    (const Locale('zh', 'TW'), '開始時間', '結束時間', '返回', '確定'),
    (const Locale('en'), 'Start time', 'End time', 'Back', 'OK'),
  ]) {
    testWidgets(
      'schedule picker preserves exact minutes and cancels: $locale',
      (tester) async {
        final host = _QuietHost()
          ..schedules = [
            {..._schedule, 'start': '23:07', 'end': '08:22'},
          ];
        await _mount(
          tester,
          GlobalQuietSettingsSection(source: host.source),
          locale: locale,
        );
        final saves = host.requests.where(
          (request) => request.name == 'notificationDnd.save',
        );
        for (final (time, title) in [('23:07', from), ('08:22', to)]) {
          await _tap(tester, find.text(time));
          final dialog = find.byType(Dialog);
          expect(
            find.descendant(of: dialog, matching: find.text(title)),
            findsOneWidget,
          );
          expect(
            find.descendant(of: dialog, matching: find.text(ok)),
            findsOneWidget,
          );
          await _tap(
            tester,
            find.byKey(const Key('time-picker-minute-control')),
          );
          await _tap(
            tester,
            find.byKey(const ValueKey<Object>(('time-picker-minute', 30))),
          );
          await _tap(
            tester,
            find.descendant(of: dialog, matching: find.text(back)),
          );
          expect(saves, isEmpty);
          expect(host.source.value.schedules.single.start, '23:07');
          expect(host.source.value.schedules.single.end, '08:22');
        }
        for (final time in ['23:07', '08:22']) {
          await _tap(tester, find.text(time));
          await _tap(tester, find.byKey(const Key('time-picker-confirm')));
          expect(host.source.value.schedules.single.start, '23:07');
          expect(host.source.value.schedules.single.end, '08:22');
        }
        expect(saves, hasLength(2));
        expect((saves.last.payload['schedules'] as List).single, {
          ..._schedule,
          'start': '23:07',
          'end': '08:22',
        });
        // Any minute can be set again, not only kept (23:00 back to 23:07).
        for (final (minute, start) in [(0, '23:00'), (7, '23:07')]) {
          await _tap(
            tester,
            find.text(host.source.value.schedules.single.start),
          );
          await pickClock(tester, 'time-picker', 'minute', minute);
          await _tap(tester, find.byKey(const Key('time-picker-confirm')));
          expect(host.source.value.schedules.single.start, start);
        }
        await host.dispose(tester);
      },
    );
  }
  testWidgets('schedule time survives a refreshed row and a write conflict', (
    tester,
  ) async {
    final host = _QuietHost()..schedules = [_schedule];
    await _mount(tester, GlobalQuietSettingsSection(source: host.source));
    final picker = await _openScheduleStart(tester);
    host
      ..revision = 2
      ..schedules = [
        {..._schedule, 'end': '09:00'},
      ]
      ..nextSaveError = 'write_conflict';
    await _refreshHost(tester, host);
    await _tap(tester, find.byKey(const Key('time-picker-confirm')));
    expect(picker, findsNothing);
    final saves = host.requests.where(
      (request) => request.name == 'notificationDnd.save',
    );
    expect(saves, hasLength(1));
    expect(saves.single.payload['expectedRevision'], 2);
    expect(saves.single.payload['schedules'], [
      {..._schedule, 'start': '22:30', 'end': '09:00'},
    ]);
    expect(find.text('设置已在别处更改，请重试。'), findsOneWidget);
    expect(find.textContaining('22:30'), findsOneWidget);
    await _tap(tester, find.text('重试'));
    expect(saves, hasLength(2));
    expect(saves.last.payload['expectedRevision'], 3);
    expect(host.source.value.schedules.single.start, '22:30');
    expect(host.source.value.schedules.single.end, '09:00');
    expect(host.source.value.schedules.single.days, [1, 2]);
    expect(find.text('重试'), findsNothing);
    await host.dispose(tester);
  });

  testWidgets('replacing source while choosing time discards the old result', (
    tester,
  ) async {
    final oldHost = _QuietHost()..schedules = [_schedule];
    final newHost = _QuietHost()..schedules = [_schedule];
    final current = ValueNotifier(oldHost.source);
    addTearDown(current.dispose);
    await _mount(
      tester,
      ValueListenableBuilder<GlobalQuietSource>(
        valueListenable: current,
        builder: (context, source, _) =>
            GlobalQuietSettingsSection(source: source),
      ),
    );
    final picker = await _openScheduleStart(tester);
    current.value = newHost.source;
    await tester.pumpAndSettle();
    expect(picker, findsOneWidget);
    await _tap(tester, find.byKey(const Key('time-picker-confirm')));
    expect(picker, findsNothing);
    expect(find.textContaining('22:30'), findsNothing);
    expect(find.text('设置已在别处更改，请重试。'), findsNothing);
    expect(find.text('重试'), findsNothing);
    expect(newHost.source.value.schedules.single.start, '23:00');
    expect(
      [
        ...oldHost.requests,
        ...newHost.requests,
      ].where((request) => request.name == 'notificationDnd.save'),
      isEmpty,
    );
    await _tap(tester, find.text('23:00'));
    expect(picker, findsOneWidget);
    await _tap(tester, find.byKey(const Key('time-picker-confirm')));
    expect(newHost.last.name, 'notificationDnd.save');
    await newHost.dispose(tester);
    await oldHost.dispose(tester);
  });

  testWidgets('schedule removed while choosing time reports the change', (
    tester,
  ) async {
    final host = _QuietHost()..schedules = [_schedule];
    await _mount(tester, GlobalQuietSettingsSection(source: host.source));
    final picker = await _openScheduleStart(tester);
    host
      ..revision = 2
      ..schedules = [];
    await _refreshHost(tester, host);
    await _tap(tester, find.byKey(const Key('time-picker-confirm')));
    expect(picker, findsNothing);
    expect(find.text('设置已在别处更改，请重试。'), findsOneWidget);
    expect(
      host.requests.where((request) => request.name == 'notificationDnd.save'),
      isEmpty,
    );
    await host.dispose(tester);
  });

  testWidgets(
    'custom duration crosses midnight and remembers the new default',
    (tester) async {
      final host = _QuietHost();
      final now = DateTime(2026, 11, 26, 23, 30);
      GlobalQuietSelection? selected;
      await _mount(
        tester,
        GlobalQuietCustomForm(
          now: () => now,
          onCancel: () {},
          onConfirm: (choice) => selected = choice,
        ),
        width: 360,
      );
      expect(find.text('到 明天 02:30 自动关闭'), findsOneWidget);
      await _capture(tester, 'dnd-custom-dialog-dark.png');
      await _tap(tester, _switchRow('quiet-remember'));
      await _tap(tester, find.byKey(const Key('quiet-confirm')));
      expect(selected!.deadline(now), DateTime(2026, 11, 27, 2, 30));
      final activation = selected!.activate(host.source);
      await tester.pump();
      await activation;
      final writes = host.requests
          .where((item) => item.name != 'notificationDnd.read')
          .toList();
      expect(writes.map((item) => item.name), [
        'notificationDnd.save',
        'notificationDnd.turnOn',
      ]);
      expect(writes.first.payload['defaultDuration'], {
        'kind': 'minutes',
        'minutes': 180,
      });
      expect(writes.last.payload['duration'], {
        'kind': 'minutes',
        'minutes': 180,
      });
      await host.dispose(tester);
    },
  );

  testWidgets('custom tomorrow uses the selected wall-clock day and time', (
    tester,
  ) async {
    final now = DateTime(2026, 11, 26, 20, 20);
    GlobalQuietSelection? selected;
    await _mount(
      tester,
      GlobalQuietCustomForm(
        initial: const GlobalQuietDuration.until(time: '07:30', day: 'today'),
        now: () => now,
        onCancel: () {},
        onConfirm: (choice) => selected = choice,
      ),
      width: 360,
    );
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('quiet-confirm')))
          .onPressed,
      isNull,
    );
    await _tap(tester, find.text('按时长'));
    await _tap(tester, _switchRow('quiet-remember'));
    await _tap(tester, find.text('到某个时间'));
    await _tap(tester, find.text('明天'));
    expect(find.text('到 明天 07:30 自动关闭 · 11 小时 10 分'), findsOneWidget);
    expect(find.byKey(const Key('quiet-remember')), findsNothing);
    expect(find.text('只有按时长才能设为默认。'), findsOneWidget);
    await _capture(tester, 'dnd-custom-dialog-until-dark.png');
    // Picked from the shared hour and minute lists, never typed (D955).
    expect(find.byType(TextField), findsNothing);
    await pickClock(tester, 'quiet-deadline', 'hour', 8);
    await pickClock(tester, 'quiet-deadline', 'minute', 45);
    expect(find.text('到 明天 08:45 自动关闭 · 12 小时 25 分'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('quiet-confirm')));
    expect(selected!.duration.toWire(), {
      'kind': 'until',
      'time': '08:45',
      'day': 'tomorrow',
    });
    expect(selected!.deadline(now), DateTime(2026, 11, 27, 8, 45));
    expect(selected!.remember, isFalse);
  });

  testWidgets('tray renders both states and dispatches settings and turnOff', (
    tester,
  ) async {
    final host = _QuietHost();
    final until = DateTime.now().add(const Duration(hours: 2, minutes: 10));
    const logoKey = Key('dnd-tray-logo');
    String? route;
    Future<void> action(String command) =>
        runTrayGlobalQuietAction(host.source, {'action': command}, () async {
          route = notificationSettingsRoute;
        });
    Widget panel(bool active) => TrayQuickPanel(
      state: const TrayQuickPanelState(overlay: TrayOverlayState.enabled),
      onDismiss: () {},
      onOpen: () async {},
      onExit: () async {},
      logoKey: logoKey,
      quietRow: TrayQuietRow(
        active: active,
        until: active ? until : null,
        onStart: (duration, remember) => runTrayGlobalQuietAction(host.source, {
          'action': 'quietOn',
          if (duration != null) 'duration': duration.toWire(),
          'remember': remember,
        }, null),
        onOff: () => action('quietOff'),
        onSettings: () => action('quietSettings'),
      ),
    );
    await _mount(tester, const SizedBox(), width: 336);
    final context = tester.element(find.byKey(_visualKey));
    final brand = BrandLockupResolver.resolve(
      locale: Localizations.localeOf(context),
      surfaceBrightness: Theme.of(context).brightness,
      scale: BrandLockupScale.navigationExpanded,
    );
    await tester.runAsync(() async {
      await Future.wait([
        precacheImage(AssetImage(brand.markAsset), context),
        if (brand.wordmarkAsset case final asset?)
          precacheImage(AssetImage(asset), context),
        precacheImage(const AssetImage(ScmLockupGeometry.assetPath), context),
      ]);
    });
    await _mount(tester, panel(false), width: 336);
    expect(find.byKey(const Key('tray-quiet-menu')), findsOneWidget);
    expect(find.byKey(const Key('tray-quiet-off')), findsNothing);
    expect(find.byKey(logoKey), findsOneWidget);
    await _capture(tester, 'dnd-tray-off-dark.png');
    await _tap(tester, find.byKey(const Key('tray-quiet-menu')));
    await _tap(tester, find.text('每天定时…'));
    expect(route, notificationSettingsRoute);
    await _tap(tester, find.byKey(const Key('tray-quiet-menu')));
    await _tap(tester, find.text('1 小时'));
    expect(host.last.name, 'notificationDnd.turnOn');
    expect(host.last.payload['duration'], {'kind': 'hours1'});
    final snapshot = TraySurfaceSnapshot(
      scope: 4,
      state: const TrayQuickPanelState(),
      quietAvailable: true,
      quietActive: true,
      quietUntil: until,
      quietTooltip: '免打扰中',
    );
    expect(
      TraySurfaceSnapshot.parse(snapshot.toMap()).quietUntil,
      until.toUtc(),
    );
    await _mount(tester, panel(true), width: 336);
    expect(find.text('免打扰中'), findsOneWidget);
    expect(find.textContaining('剩 '), findsOneWidget);
    expect(find.byKey(logoKey), findsOneWidget);
    await _capture(tester, 'dnd-tray-on-dark.png');
    await _tap(tester, find.byKey(const Key('tray-quiet-off')));
    expect(host.last.name, 'notificationDnd.turnOff');
    await host.dispose(tester);
  });

  testWidgets('top bar opens the shared menu and turns quiet off', (
    tester,
  ) async {
    final host = _QuietHost();
    host.setEvaluation('manual', DateTime(2026, 11, 26, 23, 30));
    await _mount(
      tester,
      Align(
        alignment: Alignment.centerRight,
        child: GlobalQuietTopBar(source: host.source),
      ),
      width: 360,
    );
    await tester.tap(find.byKey(const Key('global-quiet-top-bar')));
    await tester.pumpAndSettle();
    // 反馈 10: the shared StarBridge menu, not a Material popup.
    expect(find.byType(PopupMenuItem<String>), findsNothing);
    expect(
      find.byKey(const ValueKey<Object>('global-quiet-custom')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey<Object>('global-quiet-close')));
    await tester.pumpAndSettle();
    expect(host.last.name, 'notificationDnd.turnOff');
    await host.dispose(tester);
  });

  testWidgets('top bar reflects scheduled and manual state, then expires', (
    tester,
  ) async {
    final host = _QuietHost();
    final until = DateTime(2026, 11, 26, 23, 30);
    host.setEvaluation('manual', until);
    await _mount(
      tester,
      Align(
        alignment: Alignment.centerRight,
        child: GlobalQuietTopBar(source: host.source),
      ),
      width: 360,
    );
    expect(find.text('免打扰 · 到 23:30'), findsOneWidget);
    await _capture(tester, 'dnd-topbar-dark.png');
    host.setEvaluation('schedule', until);
    final refresh = host.source.refresh();
    await tester.pump();
    await refresh;
    expect(host.source.value.reason, GlobalQuietReason.schedule);
    await tester.pumpAndSettle();
    expect(find.text('免打扰 · 定时到 23:30'), findsOneWidget);
    host.now = until;
    host.source.checkExpiry();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('global-quiet-top-bar')), findsNothing);
    await host.dispose(tester);
  });
}

const _expiredDefault = {'kind': 'until', 'time': '07:30', 'day': 'today'};
const _schedule = {
  'id': 'evening',
  'start': '23:00',
  'end': '08:00',
  'days': [1, 2],
};

Future<Finder> _openScheduleStart(WidgetTester tester) async {
  await _tap(tester, find.text('23:00'));
  final picker = find.byKey(const Key('time-picker-dialog'));
  await _tap(tester, find.byKey(const Key('time-picker-hour-control')));
  await _tap(
    tester,
    find.byKey(const ValueKey<Object>(('time-picker-hour', 22))),
  );
  await _tap(tester, find.byKey(const Key('time-picker-minute-control')));
  await _tap(
    tester,
    find.byKey(const ValueKey<Object>(('time-picker-minute', 30))),
  );
  return picker;
}

Future<void> _refreshHost(WidgetTester tester, _QuietHost host) async {
  final refreshed = host.source.refresh();
  await tester.pump();
  await refreshed;
  await tester.pumpAndSettle();
}

// The trailing switch is decorative; the whole row receives the pointer.
// Dialog switches are ListTiles; the settings card uses the page's
// SettingsRow (unified with the other cards, 11-26).
Finder _switchRow(String key) {
  final control = find.byKey(ValueKey(key));
  final tile = find.ancestor(of: control, matching: find.byType(ListTile));
  if (tile.evaluate().isNotEmpty) return tile;
  return find.ancestor(of: control, matching: find.byType(SettingsRow));
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target.hitTestable());
  await tester.pumpAndSettle();
}

Future<void> _mount(
  WidgetTester tester,
  Widget child, {
  double width = 460,
  Locale locale = const Locale('zh', 'CN'),
}) async {
  size(tester, const Size(800, 900));
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        AppStringsDelegate(),
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: buildStarBridgeTheme(
        StyleRegistry()
            .resolve(AppPreferences.defaults.designStyleId, AppearanceMode.dark)
            .tokens,
        locale,
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          child: Center(
            child: SizedBox(
              width: width + 16,
              child: RepaintBoundary(
                key: _visualKey,
                child: Builder(
                  builder: (context) => ColoredBox(
                    color: Theme.of(context).scaffoldBackgroundColor,
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: child,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _capture(WidgetTester tester, String filename) async {
  if (Platform.environment['STARBRIDGE_TEST_VISUAL_DIR']?.isNotEmpty != true &&
      const String.fromEnvironment('STARBRIDGE_TEST_VISUAL_DIR').isEmpty) {
    return;
  }
  final area = find.byKey(_visualKey);
  final boundary = tester.renderObject<RenderRepaintBoundary>(area);
  final written = await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      final out = File('${visualOutputDir('fix2')}/$filename');
      await out.parent.create(recursive: true);
      await out.writeAsBytes(bytes.buffer.asUint8List());
      return true;
    } finally {
      image.dispose();
    }
  });
  expect(written, isTrue);
}

class _QuietHost {
  _QuietHost({bool supported = true}) {
    if (supported) {
      session.acceptHostCapabilities([
        'notificationDnd.read',
        'notificationDnd.save',
        'notificationDnd.turnOn',
        'notificationDnd.turnOff',
      ]);
    }
    subscription = pair.host.incoming.listen((request) {
      requests.add(request);
      final error = request.name == 'notificationDnd.save'
          ? nextSaveError
          : null;
      if (error != null) {
        nextSaveError = null;
        if (error == 'write_conflict') {
          revision++;
          schedules = [
            {
              ..._schedule,
              'end': '09:00',
              'days': [1, 2],
            },
          ];
        }
        unawaited(
          pair.host.send(
            BridgeEnvelope(
              protocolVersion: 1,
              messageType: 'response',
              name: request.name,
              correlationId: request.correlationId,
              sessionGeneration: request.sessionGeneration,
              status: 'error',
              payload: const {},
              error: BridgeErrorBody(
                code: error,
                message: error,
                retryable: false,
              ),
            ),
          ),
        );
        return;
      }
      switch (request.name) {
        case 'notificationDnd.turnOn':
          revision++;
          setEvaluation('manual');
        case 'notificationDnd.turnOff':
          revision++;
          setEvaluation('none');
        case 'notificationDnd.save':
          revision++;
          duration = request.payload['defaultDuration']!;
          schedules = request.payload['schedules']!;
          rally = request.payload['rallyException'] == true;
      }
      unawaited(
        pair.host.send(
          BridgeEnvelope(
            protocolVersion: 1,
            messageType: 'response',
            name: request.name,
            correlationId: request.correlationId,
            sessionGeneration: request.sessionGeneration,
            status: 'ok',
            payload: {
              'schemaVersion': 1,
              'revision': revision,
              'current': evaluation,
              'rallyException': rally,
              'defaultDuration': duration,
              'schedules': schedules,
            },
          ),
        ),
      );
    });
    source = GlobalQuietSource(session, now: () => now);
    addTearDown(() async {
      await subscription.cancel();
      await session.close();
      await pair.host.close();
    });
  }

  final pair = InMemoryBridgeConnection.createPair();
  late final session = BridgeClientSession(
    connection: pair.client,
    sessionGeneration: 1,
  );
  late final StreamSubscription<BridgeEnvelope> subscription;
  late final GlobalQuietSource source;
  final requests = <BridgeEnvelope>[];
  BridgeEnvelope get last => requests.last;
  DateTime now = DateTime(2026, 11, 26, 20, 20);
  var revision = 0;
  var rally = false;
  String? nextSaveError;
  Object duration = {'kind': 'hours1'};
  Object schedules = [];
  Map<String, Object?> evaluation = {'active': false, 'reason': 'none'};

  void setEvaluation(String reason, [DateTime? until]) {
    evaluation = {
      'active': reason != 'none',
      'reason': reason,
      'untilUtc': until?.toUtc().toIso8601String(),
    };
  }

  Future<void> dispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    source.dispose();
  }
}
