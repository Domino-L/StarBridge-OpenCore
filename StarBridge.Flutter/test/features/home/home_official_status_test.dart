import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/appearance/holiday_boundary_clock.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/features/home/home_live_data.dart';
import 'package:starbridge_flutter/features/home/home_official_status.dart';
import 'package:starbridge_flutter/features/home/home_page.dart';
import 'package:starbridge_flutter/features/home/home_status_card.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';
import 'package:starbridge_flutter/platform/window/native_viewport_visibility.dart';

import 'home_test_fixture.dart';

class _Port extends ChangeNotifier implements OfficialStatusPort {
  @override
  Listenable get changes => this;
  @override
  bool online = true;
  int reads = 0, opens = 0;
  Future<OfficialStatus> Function() reply = () async => _ok;
  @override
  Future<OfficialStatus> read() {
    reads++;
    return reply();
  }

  @override
  Future<bool> openPage() async {
    opens++;
    return true;
  }
}

final _ok = OfficialStatus.fromWire({
  'state': 'ok',
  'services': [
    for (final key in OfficialService.values)
      {'key': key.name, 'status': 'operational'},
  ],
  'updatedAt': DateTime(2026, 12, 2, 8, 5).toUtc().toIso8601String(),
  'fetchedAt': '2026-12-02T09:00:00Z',
});

Future<HomeStatusController> _card(WidgetTester tester, _Port port) async {
  final controller = HomeStatusController(port)..setActive(true);
  addTearDown(port.dispose);
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    homeTestApp(
      SizedBox(width: 300, height: 252, child: HomeStatusCard(controller)),
      reduceMotion: true,
    ),
  );
  await tester.pump();
  return controller;
}

void main() {
  testWidgets(
    'loading keeps three rows, success shows local time and opens the fixed link',
    (tester) async {
      final pending = Completer<OfficialStatus>();
      final port = _Port()..reply = () => pending.future;
      final controller = await _card(tester, port);
      expect(find.text('官方状态'), findsOneWidget);
      expect(find.text('状态未知'), findsNWidgets(3));
      final start = tester.getTopLeft(find.text('持续宇宙'));
      pending.complete(_ok);
      await tester.pumpAndSettle();
      expect(find.text('运行正常'), findsNWidgets(3));
      expect(tester.getTopLeft(find.text('持续宇宙')), start);
      expect(find.text('08:05 更新'), findsOneWidget);
      expect(find.text('官方状态页 ›'), findsOneWidget);
      await tester.tap(find.text('官方状态页 ›'));
      expect(port.opens, 1);
      controller.setActive(false);
    },
  );

  for (final stale in [false, true]) {
    testWidgets(
      'partial services preserve order and fetched time, stale=$stale',
      (tester) async {
        final port = _Port()
          ..reply = () async => OfficialStatus.fromWire({
            'state': stale ? 'stale' : 'ok',
            'updatedAt': null,
            'fetchedAt': DateTime(2026, 10, 9, 22, 8).toUtc().toIso8601String(),
            'services': [
              {'key': 'arenaCommander', 'status': 'disrupted'},
              {'key': 'platform', 'status': 'maintenance'},
            ],
          });
        final controller = await _card(tester, port);
        expect(find.text('状态未知'), findsOneWidget);
        expect(
          tester.getCenter(find.text('维护中')).dy,
          lessThan(tester.getCenter(find.text('状态未知')).dy),
        );
        expect(
          tester.getCenter(find.text('服务中断')).dy,
          greaterThan(tester.getCenter(find.text('状态未知')).dy),
        );
        expect(find.text(stale ? '上次 22:08' : '22:08 更新'), findsOneWidget);
        controller.setActive(false);
      },
    );
  }

  testWidgets('unavailable offers one secondary retry', (tester) async {
    final port = _Port()
      ..reply = () async =>
          const OfficialStatus(OfficialStatusState.unavailable);
    final controller = await _card(tester, port);
    expect(find.text('暂时取不到官方状态'), findsOneWidget);
    expect(
      tester
          .widget<StarBridgeActionButton>(find.byType(StarBridgeActionButton))
          .kind,
      StarBridgeActionKind.secondary,
    );
    port.reply = () async => _ok;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(port.reads, 2);
    expect(find.text('运行正常'), findsNWidgets(3));
    controller.setActive(false);
  });

  testWidgets('offline shows only one line without a request', (tester) async {
    final port = _Port()..online = false;
    await _card(tester, port);
    expect(find.text('离线中，联网后显示官方状态'), findsOneWidget);
    expect(find.text('平台'), findsNothing);
    expect(port.reads, 0);
  });

  for (final (locale, label, countdown) in [
    (const Locale('zh', 'CN'), '动态', '距圣诞节 30 天'),
    (const Locale('zh', 'TW'), '動態', '距聖誕節 30 天'),
    (const Locale('en', 'US'), 'Updates', '30 days to Christmas'),
  ]) {
    testWidgets('signed out shows hangar, status and countdown in $locale', (
      tester,
    ) async {
      setHomeTestSize(tester, const Size(1450, 800));
      final rooms = PartyRoomsModule(TestHomeRooms());
      addTearDown(rooms.dispose);
      await tester.pumpWidget(
        homeTestApp(
          HomePage(
            chrome: InMemoryShellChrome(),
            rooms: rooms,
            scene: const SizedBox(),
            now: DateTime(2026, 11, 25),
          ),
          locale: locale,
          reduceMotion: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(countdown), findsOneWidget);
      expect(
        tester.getCenter(homeKey('home-hero-location')).dx,
        lessThan(tester.getCenter(find.text(countdown)).dx),
      );
      await tester.tap(homeKey('home-scroll-hint'));
      await tester.pumpAndSettle();
      expect(find.text(label), findsOneWidget);
      expect(
        tester.getSize(homeKey('home-shelf-card-official-status')),
        const Size(300, 252),
      );
      expect(
        tester.getTopLeft(homeKey('home-shelf-card-executive-hangar')).dx,
        lessThan(
          tester.getTopLeft(homeKey('home-shelf-card-official-status')).dx,
        ),
      );
    });
  }

  testWidgets('only foreground home reads at entry and every two minutes', (
    tester,
  ) async {
    final rooms = PartyRoomsModule(TestHomeRooms());
    final port = _Port();
    addTearDown(rooms.dispose);
    addTearDown(port.dispose);
    final data = HomeLiveData(
      accountKind: () => HomeAccountKind.local,
      officialStatus: port,
    );
    final chrome = InMemoryShellChrome();
    Future<void> show(bool active) async {
      await tester.pumpWidget(
        homeTestApp(
          NativeViewportScope(
            active: active,
            child: HomePage(
              chrome: chrome,
              rooms: rooms,
              liveData: data,
              scene: const SizedBox(),
            ),
          ),
          reduceMotion: true,
        ),
      );
      await tester.pump();
    }

    await show(false);
    await tester.pump(const Duration(minutes: 4));
    expect(port.reads, 0);
    await show(true);
    await tester.pump(const Duration(seconds: 119));
    expect(port.reads, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(port.reads, 2);
    await show(false);
    await tester.pump(const Duration(minutes: 5));
    expect(port.reads, 2);
    await show(true);
    expect(port.reads, 3);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump(const Duration(minutes: 4));
    expect(port.reads, 3);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'same holiday clock updates the hero at midnight without a theme change',
    (tester) async {
      final rooms = PartyRoomsModule(TestHomeRooms());
      addTearDown(rooms.dispose);
      var now = DateTime(2026, 11, 24, 23, 59, 59);
      final clock = HolidayBoundaryClock(trackCountdown: true, now: () => now);
      expect(clock.nextCheck, DateTime(2026, 11, 25));
      await tester.pumpWidget(
        homeTestApp(
          HolidayCountdownScope(
            notifier: clock,
            child: HomePage(
              chrome: InMemoryShellChrome(),
              rooms: rooms,
              scene: const SizedBox(),
            ),
          ),
          reduceMotion: true,
        ),
      );
      expect(homeKey('home-hero-holiday'), findsNothing);
      now = DateTime(2026, 11, 25);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('距圣诞节 30 天'), findsOneWidget);
      expect(clock.nextCheck, DateTime(2026, 11, 26));
      now = DateTime(2026, 12, 24);
      clock.wake();
      await tester.pump();
      expect(find.text('距圣诞节 1 天'), findsOneWidget);
      now = DateTime(2026, 12, 25);
      clock.wake();
      await tester.pump();
      expect(homeKey('home-hero-holiday'), findsNothing);
      now = DateTime(2026, 12, 26);
      clock.wake();
      await tester.pump();
      expect(find.text('距元旦 6 天'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      clock.dispose();
    },
  );
}
