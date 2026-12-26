import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/tools/mission_records_port.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/design_system/controls/semantic_action_style.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/features/home/home_live_data.dart';
import 'package:starbridge_flutter/features/home/home_page.dart';
import 'package:starbridge_flutter/features/home/home_shelf_data.dart';
import 'package:starbridge_flutter/features/home/home_tools_shelf.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_rally.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_rally_views.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';
import 'package:starbridge_flutter/features/tools/cached_exec_hangar.dart';
import 'package:starbridge_flutter/features/tools/exec_hangar_page.dart';
import 'package:starbridge_flutter/features/tools/exec_hangar_port.dart';
import 'package:starbridge_flutter/features/tools/key_bindings_port.dart';
import 'package:starbridge_flutter/features/tools/tools_feature.dart';
import 'package:starbridge_flutter/features/tools/tools_page.dart';
import 'package:starbridge_flutter/features/tools/tools_snapshot_cache.dart';

import '../../design_system/interaction/snack_bar_test_support.dart';
import '../tools/mission_records_samples.dart';
import '../tools/terminal_fixtures.dart';
import 'home_test_fixture.dart';

void main() {
  for (final account in HomeAccountKind.values) {
    testWidgets('Today and trading status for ${account.name}', (tester) async {
      final fixture = _Home(tester, kind: account);
      await fixture.show();
      expect(homeKey('home-shelf-today'), findsOneWidget);
      final status = homeKey('home-shelf-card-official-status');
      expect(status, findsOneWidget);
      final news = homeKey('home-shelf-card-game-news');
      expect(tester.getSize(news), const Size(420, 252));
      expect(
        tester.getTopLeft(news).dx,
        greaterThan(tester.getTopLeft(status).dx),
      );
      expect(homeKey('home-shelf-card-executive-hangar'), findsOneWidget);
      expect(homeKey('home-shelf-card-rally'), findsNothing);
      expect(homeKey('home-shelf-card-current-room'), findsNothing);
      expect(homeKey('home-shelf-tools'), findsOneWidget);
      expect(fixture.todayHeight, 252);
      final tools = homeScroll(tester, 'home-carousel-tools', Axis.horizontal);
      tools.position.jumpTo(tools.position.maxScrollExtent);
      await tester.pump();
      expect(
        find.text(
          account == HomeAccountKind.legacy ? '要用 SCM 账号登录' : '看看大家在卖什么',
        ),
        findsOneWidget,
      );
      await fixture.close();
    });
  }

  testWidgets(
    'Updates keeps hangar, status, news and rally in order',
    (tester) async {
      final fixture = _Home(tester, wide: true)..roomsPort.room = _sampleRoom;
      fixture.rallyPort.rally = fixture.newRally();
      fixture.rally.bind('officialFleet:7');
      fixture.sign.value = (card: _signCard, drawn: false);
      await fixture.show();
      final row = homeScroll(tester, 'home-carousel-today', Axis.horizontal);
      expect(row.position.pixels, 0);
      final ordered = ['executive-hangar', 'official-status', 'game-news', 'rally'];
      for (var index = 1; index < ordered.length; index++) {
        expect(
          tester.getTopLeft(homeKey('home-shelf-card-${ordered[index]}')).dx,
          greaterThan(
            tester
                .getTopLeft(homeKey('home-shelf-card-${ordered[index - 1]}'))
                .dx,
          ),
        );
      }
      expect(find.text('1 件要紧的'), findsOneWidget);
      expect(tester.getSize(homeKey('home-shelf-card-rally')).width, 420);
      expect(
        find.descendant(
          of: homeKey('home-shelf-social'),
          matching: homeKey('home-shelf-card-daily-sign'),
        ),
        findsOneWidget,
      );
      expect(homeKey('home-shelf-card-current-room'), findsNothing);
      await tester.tap(
        find.descendant(
          of: homeKey('home-shelf-card-rally'),
          matching: find.text('马上到'),
        ),
      );
      await tester.pump();
      expect(fixture.rally.current!.answer, OfficialFleetRallyAnswer.coming);
      expect(find.text('8 人马上到 · 2 人来不了'), findsOneWidget);
      await tester.pumpWidget(
        homeTestApp(OfficialFleetRallyStrip(controller: fixture.rally)),
      );
      await tester.pump();
      final fleetAnswer = tester
          .widgetList<StarBridgeActionButton>(
            find.byType(StarBridgeActionButton),
          )
          .singleWhere(
            (button) =>
                button.controlKey ==
                const Key('official-fleet-rally-answer-coming'),
          );
      expect(fleetAnswer.kind, StarBridgeActionKind.primary);
      fixture.rally.bind(null);
      await fixture.close();
    },
  );

  testWidgets('Today rally response failure shows a four-second error readout', (
    tester,
  ) async {
    final fixture = _Home(tester, wide: true);
    fixture.rallyPort
      ..rally = fixture.newRally()
      ..rejectResponse = true;
    fixture.rally.bind('officialFleet:7');
    await fixture.show();
    await tester.tap(
      find.descendant(
        of: homeKey('home-shelf-card-rally'),
        matching: find.text('马上到'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('召集暂时不可用，请稍后再试。'), findsOneWidget);
    await expectTimedReadout(tester, tone: ActionTone.danger);
    fixture.rally.bind(null);
    await fixture.close();
  });

  testWidgets('Tools room shortcut shows a four-second informational readout', (
    tester,
  ) async {
    final fixture = _Home(tester)..roomsPort.room = _sampleRoom;
    await fixture.rooms.refresh();
    await tester.pumpWidget(
      homeTestApp(
        Builder(builder: (context) {
          final card = homeToolsShelf(context, fixture.rooms, compact: false)
              .cards.singleWhere((card) => card.id == 'room');
          return TextButton(onPressed: card.onOpen, child: const Text('Room'));
        }),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Room'));
    await tester.pumpAndSettle();
    expect(find.text('你已经在一个房间里'), findsOneWidget);
    await expectTimedReadout(tester, tone: ActionTone.info);
    await fixture.close();
  });

  for (final mode in ['animated', 'reduced', 'game in front']) {
    testWidgets(
      'drawing a Social sign preserves shelf heights with motion $mode',
      (tester) async {
        final fixture = _Home(tester)..reduceMotion = mode == 'reduced';
        fixture.sign.value = (card: _signCard, drawn: false);
        await fixture.show();
        if (mode == 'game in front') {
          fixture.game.value = true;
          await tester.pump();
        }
        Size signSize() =>
            tester.getSize(homeKey('home-shelf-card-daily-sign'));
        // The sign keeps its 动态 size (D926): 420 x 300 until the draw,
        // then 252 high; the row eases down with it unless motion is off.
        expect(signSize(), const Size(420, 300));
        expect(fixture.todayHeight, 252);
        final toolsY = tester.getTopLeft(homeKey('home-shelf-tools')).dy;
        fixture.sign.value = (card: _signCard, drawn: true);
        await tester.pump();
        if (mode == 'animated') {
          await tester.pump(const Duration(milliseconds: 150));
          expect(fixture.todayHeight, 252);
          final height = signSize().height;
          expect(height, lessThan(300));
          expect(height, greaterThan(252));
          await tester.pump(const Duration(milliseconds: 150));
        }
        expect(fixture.todayHeight, 252);
        expect(signSize(), const Size(420, 252));
        expect(tester.getTopLeft(homeKey('home-shelf-tools')).dy, toolsY);
        await fixture.close();
        await fixture.show();
        expect(fixture.todayHeight, 252);
        await fixture.close();
      },
    );
  }

  testWidgets('clocks stop away from the foreground and catch up on return', (
    tester,
  ) async {
    final fixture = _Home(tester);
    fixture.rallyPort.rally = fixture.newRally(
      duration: const Duration(seconds: 10),
    );
    fixture.rally.bind('officialFleet:7');
    await fixture.show();
    expect(find.text('00:10'), findsOneWidget);
    expect(find.text('00:47:00'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('00:09'), findsOneWidget);
    expect(find.text('00:46:59'), findsOneWidget);
    fixture.game.value = true;
    await tester.pump();
    await tester.pump(const Duration(seconds: 11));
    expect(find.text('00:09'), findsOneWidget);
    expect(find.text('00:46:59'), findsOneWidget);
    fixture.game.value = false;
    await tester.pump();
    await tester.pump();
    expect(homeKey('home-shelf-card-rally'), findsNothing);
    expect(find.text('00:46:48'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('00:46:48'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();
    expect(find.text('00:46:46'), findsOneWidget);
    fixture.rally.bind(null);
    await fixture.close();
  });

  testWidgets('leaving stops clocks at once; the first screen idles shelves', (
    tester,
  ) async {
    final fixture = _Home(tester);
    await fixture.show();
    expect(find.text('00:47:00'), findsOneWidget);
    // No frame in between (a minimised window draws none), across the
    // closing boundary: the clock must already be stopped, so no read.
    final hangarReads = fixture.hangarPort.reads;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(minutes: 48));
    expect(fixture.hangarPort.reads, hangarReads);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();
    expect(fixture.hangarPort.reads, hangarReads + 1);

    final scroll = homeScroll(tester, 'home-page-scroll', Axis.vertical);
    final reads = fixture.roomsPort.reads;
    scroll.position.jumpTo(0);
    await tester.pump();
    await tester.pump();
    fixture.market.value = 5;
    await tester.pump(const Duration(seconds: 61));
    expect(fixture.roomsPort.reads, reads);
    expect(find.text('5 件要你处理', skipOffstage: false), findsNothing);
    scroll.position.jumpTo(540.0.clamp(0.0, scroll.position.maxScrollExtent));
    await tester.pump();
    await tester.pump();
    expect(find.text('5 件要你处理'), findsOneWidget);
    await fixture.close();
  });

  testWidgets('room refresh is foreground-only and at least 30 seconds apart', (
    tester,
  ) async {
    final fixture = _Home(tester);
    await fixture.show();
    expect(fixture.roomsPort.reads, 1);
    await tester.pump(const Duration(seconds: 29));
    expect(fixture.roomsPort.reads, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(fixture.roomsPort.reads, 2);
    fixture.visible.value = false;
    await tester.pump();
    await tester.pump(const Duration(seconds: 30));
    expect(fixture.roomsPort.reads, 2);
    fixture.visible.value = true;
    await tester.pump();
    expect(fixture.roomsPort.reads, 3);
    fixture.game.value = true;
    await tester.pump();
    await tester.pump(const Duration(seconds: 30));
    expect(fixture.roomsPort.reads, 3);
    await fixture.close();
  });

  testWidgets('hangar failure and retry update the very same tools cache', (
    tester,
  ) async {
    final fixture = _Home(tester);
    fixture.hangarPort.failed = true;
    await fixture.show();
    final today = homeKey('home-shelf-card-executive-hangar');
    Finder inToday(String label) =>
        find.descendant(of: today, matching: find.text(label));
    expect(inToday('暂不可用'), findsOneWidget);
    expect(find.text('暂不可用'), findsNWidgets(2));
    fixture.hangarPort.failed = false;
    await tester.tap(inToday('重试'));
    await tester.pump();
    expect(fixture.hangarPort.reads, 2);
    expect(inToday('开启中'), findsOneWidget);
    expect(find.text('开启中 · 还剩 47 分'), findsOneWidget);
    final tools = createToolsFeatures(sharedHangar: fixture.hangar);
    final context = tester.element(today);
    final landing =
        tools
                .singleWhere((feature) => feature.route == '/tools')
                .buildDestination(context)
            as ToolsPage;
    final detail =
        tools
                .singleWhere((feature) => feature.route == '/tools/exec-hangar')
                .buildDestination(context)
            as ExecHangarPage;
    expect(landing.hangar, same(fixture.hangar));
    expect(detail.port, same(fixture.hangar));
    fixture.hangarPort.open = false;
    await fixture.hangar.read();
    await tester.pump();
    expect(inToday('关闭中'), findsOneWidget);
    expect(inToday('02:10:00'), findsOneWidget);
    expect(find.text('关闭中 · 还有 2 小时 10 分开'), findsOneWidget);
    expect(
      inToday('接下来还会开 ${fixture.hangarPort.upcomingLabels}'),
      findsOneWidget,
    );
    await tester.tap(inToday('关闭中'));
    expect(fixture.route, '/tools/exec-hangar');
    for (final feature in tools) {
      feature.onDispose?.call();
    }
    await fixture.close();
  });

  testWidgets(
    'eight tool cards show live values and fall back as sources retire',
    (tester) async {
      final fixture = _Home(tester, wide: true, withRecords: true)
        ..roomsPort.room = _sampleRoom;
      fixture.snapshots
        ..accept('blueprints.page', const {}, const {'total': 1420}, false)
        ..acceptKeys(
          const KeyBindingsSnapshot(
            state: 'ok',
            channel: 'LIVE',
            maps: [
              KeyBindingMap('flight', [
                KeyBindingAction('gear', [
                  KeyBindingEntry(
                    device: 'keyboardMouse',
                    instance: 0,
                    input: 'A',
                    customized: true,
                  ),
                  KeyBindingEntry(
                    device: 'keyboardMouse',
                    instance: 0,
                    input: 'B',
                    customized: false,
                  ),
                  KeyBindingEntry(
                    device: 'joystick',
                    instance: 0,
                    input: '',
                    customized: true,
                  ),
                ]),
              ]),
            ],
          ),
        );
      fixture.market.value = 5;
      fixture.overlay.value = (enabled: true, shortcut: 'Ctrl+G');
      fixture.totalHours.value = 1280;
      await fixture.show();
      void line(String id, String text) => expect(
        find.descendant(
          of: homeKey('home-shelf-card-$id'),
          matching: find.text(text),
        ),
        findsOneWidget,
      );
      line('hangar', '开启中 · 还剩 47 分');
      line('missions', '你做过 128 个任务');
      line('blueprints', '收录 1,420 张蓝图');
      line('keyBindings', '你有 1 个自定义键位');
      line('marketplace', '5 件要你处理');
      line('room', '你在房间里');
      line('overlay', '开着 · 按 Ctrl+G 呼出');
      line('records', '累计 1,280 小时');

      fixture.overlay.value = (enabled: false, shortcut: 'Ctrl+G');
      await tester.pump();
      line('overlay', '关闭中');
      fixture.snapshots
        ..retire()
        ..acceptKeys(
          const KeyBindingsSnapshot(state: 'noFile', channel: 'LIVE'),
        );
      fixture.recordsPort?.retire();
      fixture.roomsPort.room = null;
      await fixture.rooms.refresh();
      fixture.market.value = 0;
      fixture.totalHours.value = null;
      fixture.overlay.value = null;
      await tester.pump();
      line('missions', '查找游戏里的任务');
      line('blueprints', '查找制作蓝图');
      line('keyBindings', '查看你的键位');
      line('marketplace', '看看大家在卖什么');
      line('room', '找人一起玩');
      line('overlay', '调整游戏里的浮层');
      line('records', '看看你的游戏记录');
      await fixture.close();
    },
  );

  for (final (locale, expected) in [
    (const Locale('zh', 'TW'), '開啟中 · 還剩 47 分'),
    (const Locale('en'), 'Open · 47 min left'),
  ]) {
    testWidgets('hangar tool status follows ${locale.toLanguageTag()}', (
      tester,
    ) async {
      final fixture = _Home(tester);
      await fixture.show(locale: locale);
      expect(find.text(expected), findsOneWidget);
      await fixture.close();
    });
  }

  // A session that closed before the home was built (sign-out, reconnect,
  // exit) cannot register a records port; the home asks once at most and
  // never again while it is disposed (activity line report, 11-24).
  testWidgets('a records port that cannot be created is not asked for again '
      'on dispose', (tester) async {
    var calls = 0;
    final fixture = _Home(
      tester,
      records: () {
        calls++;
        throw StateError('session closed');
      },
    );
    await fixture.show(jump: false);
    tester.takeException();
    expect(calls, 1);
    await fixture.close();
    expect(tester.takeException(), isNull, reason: 'dispose asked again');
    expect(calls, 1);
  });
}

class _Home {
  _Home(
    this.tester, {
    HomeAccountKind kind = HomeAccountKind.scm,
    bool wide = false,
    bool withRecords = false,
    MissionRecordsPort Function()? records,
  }) : kind = ValueNotifier(kind) {
    setHomeTestSize(tester, Size(wide ? 2180 : 1500, 570));
    epoch = now();
    rooms = PartyRoomsModule(roomsPort, now: now);
    rally = OfficialFleetRallyController(rallyPort, now: now);
    hangar = CachedExecHangar(
      hangarPort,
      wallNow: now,
      elapsed: () => now().difference(epoch),
    );
    data = HomeLiveData(
      accountKind: () => this.kind.value,
      accountChanges: this.kind,
      rally: rally,
      hangar: hangar,
      tools: snapshots,
      marketAttention: market,
      overlayChanges: overlay,
      readOverlay: () => overlay.value,
      totalHours: totalHours,
      createMissionRecords: records ?? (withRecords
          ? () {
              final port = RecordsPort();
              port.summary = {
                'groups': [record(count: 128)],
                'importAvailable': true,
              };
              return recordsPort = port;
            }
          : null),
    );
    addTearDown(() {
      sign.dispose();
      game.dispose();
      visible.dispose();
      snapshots.dispose();
      market.dispose();
      totalHours.dispose();
      overlay.dispose();
      this.kind.dispose();
      rally.dispose();
      hangar.dispose();
      rooms.dispose();
    });
  }

  final WidgetTester tester;
  final ValueNotifier<HomeAccountKind> kind;
  final visible = ValueNotifier(true);
  final game = ValueNotifier(false);
  final sign = ValueNotifier<HomeDailySign?>(null);
  final snapshots = ToolsSnapshotCache();
  final market = ValueNotifier(0);
  final totalHours = ValueNotifier<int?>(null);
  final overlay = ValueNotifier<HomeOverlayStatus?>(null);
  RecordsPort? recordsPort;
  final rallyPort = _RallyPort();
  final hangarPort = _HangarPort();
  final roomsPort = _RoomsPort();
  final chrome = InMemoryShellChrome();
  late final DateTime epoch;
  late final PartyRoomsModule rooms;
  late final OfficialFleetRallyController rally;
  late final CachedExecHangar hangar;
  late final HomeLiveData data;
  bool reduceMotion = false;
  String? route;

  DateTime now() => tester.binding.clock.now().toUtc();
  OfficialFleetRally newRally({
    Duration duration = const Duration(minutes: 4),
  }) => OfficialFleetRally(
    rallyId: 'a' * 32,
    text: '去派罗集合',
    minutes: duration.inMinutes,
    startedAt: now(),
    expiresAt: now().add(duration),
    state: 'active',
    coming: 7,
    cannot: 2,
    pending: 4,
  );

  double get todayHeight =>
      tester.getSize(homeKey('home-carousel-today')).height;

  Future<void> show({
    Locale locale = const Locale('zh', 'CN'),
    bool jump = true,
  }) async {
    await tester.pumpWidget(
      homeTestApp(
        ValueListenableBuilder<bool>(
          valueListenable: visible,
          builder: (context, active, _) => TickerMode(
            enabled: active,
            child: HomePage(
              chrome: chrome,
              rooms: rooms,
              liveData: data,
              dailySign: sign,
              gameInForeground: game,
              scene: const ColoredBox(color: Colors.black),
              additionalShelves: [
                if (kind.value != HomeAccountKind.local)
                  fakeHomeShelf(HomeShelfId.social, count: 1),
              ],
            ),
          ),
        ),
        reduceMotion: reduceMotion,
        locale: locale,
        onOpen: (value) => route = value,
      ),
    );
    await tester.pump();
    if (!jump) return;
    // Jump without advancing either business clock.
    final position = homeScroll(
      tester,
      'home-page-scroll',
      Axis.vertical,
    ).position;
    position.jumpTo(540.0.clamp(0.0, position.maxScrollExtent));
    await tester.pump();
    await tester.pump();
  }

  Future<void> close() async => tester.pumpWidget(const SizedBox.shrink());
}

final _signCard = HomeShelfCard(
  id: 'daily-sign',
  builder: (_) => const Text('今日签'),
);

final _sampleRoom = PartyRoom(
  id: 'test-room',
  title: '派罗争夺区车队',
  goal: '',
  capacity: 6,
  isPublic: true,
  eligibility: '',
  admissionMode: '',
  passwordRequired: false,
  voice: '',
  language: '',
  expiresAt: DateTime.utc(2100),
  recruitmentClosesAt: null,
  viewerIsHost: false,
  members: const [
    RoomMember(
      callsign: '甲',
      gameId: '',
      isHost: true,
      presence: '',
      location: '',
      ship: '',
      shard: '',
    ),
    RoomMember(
      callsign: '乙',
      gameId: '',
      isHost: false,
      presence: '',
      location: '',
      ship: '',
      shard: '',
      isSelf: true,
    ),
  ],
);

class _RoomsPort extends TestHomeRooms {
  PartyRoom? room;
  @override
  Future<RoomReadResult> read() async {
    reads++;
    return RoomReadResult(
      RoomReadState.ready,
      directory: RoomDirectory(
        rooms: [?room],
        currentRoomId: room?.id,
        serverTime: DateTime.utc(2026),
      ),
    );
  }
}

class _RallyPort implements OfficialFleetRallyPort {
  OfficialFleetRally? rally;
  bool rejectResponse = false;
  @override
  bool get available => true;
  @override
  Future<OfficialFleetRallySnapshot> read(
    String sourceRef, {
    required bool online,
  }) async => OfficialFleetRallySnapshot(onlineCount: 12, rally: rally);
  @override
  Future<OfficialFleetRallyEligibility> eligibility(String sourceRef) async =>
      OfficialFleetRallyEligibility.none;
  @override
  Future<OfficialFleetRallySnapshot> respond(
    String sourceRef,
    String rallyId,
    OfficialFleetRallyAnswer answer,
  ) async {
    if (rejectResponse) throw const OfficialFleetRallyFailure('unavailable');
    final previous = rally!;
    rally = OfficialFleetRally(
      rallyId: rallyId,
      text: previous.text,
      minutes: previous.minutes,
      startedAt: previous.startedAt,
      expiresAt: previous.expiresAt,
      state: previous.state,
      coming: previous.coming + 1,
      cannot: previous.cannot,
      pending: previous.pending == null ? null : previous.pending! - 1,
      answer: answer,
    );
    return read(sourceRef, online: true);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _HangarPort extends TerminalHangarPort {
  bool open = true, failed = false;
  int reads = 0;

  List<DateTime> get openings => [
    now.add(const Duration(minutes: 130)),
    now.add(const Duration(minutes: 310)),
    now.add(const Duration(minutes: 520)),
  ];
  String get upcomingLabels => openings
      .map((time) {
        final local = time.toLocal();
        return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
      })
      .join(' · ');

  @override
  Future<ExecHangarSnapshot> read({bool refresh = false}) async {
    reads++;
    if (failed) throw StateError('Unavailable');
    return ExecHangarSnapshot(
      revision: 1,
      reminders: const ExecHangarReminders(),
      now: now,
      reliable: true,
      refreshFailed: false,
      deliveryState: 'ready',
      phases: [
        ExecHangarPhase(
          now,
          open ? now.add(const Duration(minutes: 47)) : openings.first,
          open,
          open ? 3 : 0,
          open ? 1 : 4,
        ),
      ],
      windows: [
        if (open) ExecHangarWindow(now, now.add(const Duration(minutes: 47))),
        for (final time in openings)
          ExecHangarWindow(time, time.add(const Duration(minutes: 10))),
      ],
    );
  }
}
