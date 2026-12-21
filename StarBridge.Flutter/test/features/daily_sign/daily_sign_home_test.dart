import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/app_home_data.dart';
import 'package:starbridge_flutter/app/feature_registry.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/account/account_module.dart';
import 'package:starbridge_flutter/features/daily_sign/daily_sign_controller.dart';
import 'package:starbridge_flutter/features/daily_sign/daily_sign_wordbook.dart';
import 'package:starbridge_flutter/features/home/home_live_data.dart';
import 'package:starbridge_flutter/features/home/home_page.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_module.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_rally.dart';
import 'package:starbridge_flutter/features/overlay_settings/in_memory_overlay_settings_adapter.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_settings_module.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';
import 'package:starbridge_flutter/platform/bridge/daily_sign_bridge_models.dart';

import '../friends/social_layout_test.dart' show loadFonts;
import '../home/home_test_fixture.dart';
import 'daily_sign_fakes.dart';

const _card = Key('home-shelf-card-daily-sign');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadFonts();
    // Widget tests cannot depend on the desktop's installed CJK family.
    await (FontLoader(
      'Microsoft JhengHei UI',
    )..addFont(rootBundle.load('assets/fonts/SourceHanSansCN-VF.ttf'))).load();
  });

  for (final (locale, language) in [
    (const Locale('zh', 'CN'), 0),
    (const Locale('zh', 'TW'), 1),
    (const Locale('en'), 2),
  ]) {
    testWithSignWords('production home contains the longest sign copy in $locale', (
      tester,
    ) async {
      final words = await preloadSignWords(tester);
      final committed = _longestSign(words, language);
      final display = DailySignPresentation(
        DailySign.decode(committed)!,
        words,
        words,
        language,
      );
      setHomeTestSize(tester, const Size(1600, 900));
      final host = DailySignTestHost(
        (request) => fakeReply(
          sign: request.name == 'dailySign.draw' ? committed : null,
        ),
      );
      final sources = SignHomeSources(host);
      final rooms = PartyRoomsModule(TestHomeRooms());
      final registry = sources.registry(rooms);
      try {
        await mountSignHome(
          tester,
          registry,
          locale,
          sources.data,
          DailySignPhase.ready,
        );
        final card = find.byKey(_card);
        expect(
          find.descendant(of: homeKey('home-shelf-social'), matching: card),
          findsOneWidget,
        );
        _expectSize(tester, card, 420, 300);
        tester.view.physicalSize = const Size(1280, 900);
        await tester.pumpAndSettle();
        _expectSize(tester, card, 357, 255);

        await tester.tap(find.text(['抽一支', '抽一支', 'Draw a sign'][language]));
        await _settle(
          tester,
          'the drawn sign',
          () => _phase(sources.data) == DailySignPhase.shown,
          actual: () => '${_phase(sources.data)}',
        );
        await tester.pumpAndSettle();
        _expectSize(tester, card, 357, 214.2);
        _expectCopyInside(tester, card, display);

        tester.view.physicalSize = const Size(1600, 900);
        await tester.pumpAndSettle();
        _expectSize(tester, card, 420, 252);
        _expectCopyInside(tester, card, display);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        registry.dispose();
        rooms.dispose();
        sources.dispose();
        await tester.runAsync(host.close);
      }
    });
  }

  testWithSignWords('first rooms visit selects the tag after the directory loads', (
    tester,
  ) async {
    await preloadSignWords(tester);
    setHomeTestSize(tester, const Size(1600, 900));
    final host = DailySignTestHost((_) => fakeReply(sign: fakeSign()));
    final sources = SignHomeSources(host);
    final roomPort = _PendingRooms();
    final rooms = PartyRoomsModule(roomPort);
    final registry = sources.registry(rooms);
    final routes = <String>[];
    try {
      await mountSignHome(
        tester,
        registry,
        const Locale('en'),
        sources.data,
        DailySignPhase.shown,
        onOpen: (route) {
          routes.add(route);
          rooms.enter();
        },
      );
      expect(rooms.directory, isNull);
      await tester.tap(find.text('View full sign ›'));
      await tester.pumpAndSettle();
      final link = find.text('Party rooms ›');
      await tester.ensureVisible(link);
      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(routes, ['/rooms']);
      expect(rooms.selectedRoomId, isNull);
      expect(roomPort.reads, 1);

      roomPort.pending.complete(
        RoomReadResult(
          RoomReadState.ready,
          directory: RoomDirectory(
            rooms: [_room('first'), _room('tagged', tagged: true)],
            serverTime: DateTime.utc(2030),
          ),
        ),
      );
      await tester.pump();
      expect(rooms.selectedRoomId, 'tagged');
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      registry.dispose();
      rooms.dispose();
      sources.dispose();
      await tester.runAsync(host.close);
    }
  });

  testWithSignWords(
    'retiring home releases its sign before same-session recreation',
    (tester) async {
      await preloadSignWords(tester);
      final host = DailySignTestHost(
        (_) => fakeReply(sign: fakeSign(), serverClock: '15:59:59'),
      );
      final sources = SignHomeSources(host);
      final rooms = PartyRoomsModule(TestHomeRooms());
      final first = sources.registry(rooms);
      FeatureRegistry? rebuilt;
      int reads() => host.seen.where((e) => e.name == 'dailySign.read').length;
      try {
        await _settle(
          tester,
          'the first read',
          () => appHomeDailySignNickname(sources.data)?.value != null,
          actual: () => 'reads=${reads()} ${_phase(sources.data)}',
        );
        expect(reads(), 1);
        final original = appHomeDailySignNickname(sources.data)!;
        expect(original.value, isNotNull);
        first.dispose();
        expect(appHomeDailySignNickname(sources.data), isNull);
        await tester.pump(const Duration(seconds: 1));
        expect(reads(), 1);
        expect(host.session.isClosed, isFalse);

        rebuilt = sources.registry(rooms);
        await _settle(
          tester,
          'the recreated read',
          () => reads() == 2 && _phase(sources.data) == DailySignPhase.shown,
          actual: () => 'reads=${reads()} ${_phase(sources.data)}',
        );
        expect(reads(), 2);
        expect(appHomeDailySignNickname(sources.data), isNot(same(original)));
        unawaited(host.accountChanged(2));
        sources.account.projection.value = sources.account.projection.value
            .copyWith(generation: 2);
        await _settle(
          tester,
          'the generation-2 read',
          () =>
              reads() == 3 &&
              appHomeDailySignNickname(sources.data)?.value != null,
          actual: () => 'reads=${reads()} ${_phase(sources.data)}',
        );
        expect(reads(), 3);
        expect(appHomeDailySignNickname(sources.data)?.value, isNotNull);
      } finally {
        rebuilt?.dispose();
        first.dispose();
        rooms.dispose();
        sources.dispose();
        await tester.runAsync(host.close);
      }
    },
  );

  // Home-line review: the feature can be built after its borrowed session
  // closed. Attaching then must not construct a controller (whose session
  // subscriptions a closed session refuses); the home just has no card.
  testWidgets('attaching after the session closed builds no daily sign', (
    tester,
  ) async {
    final host = DailySignTestHost((_) => fakeReply(sign: fakeSign()));
    final sources = SignHomeSources(host);
    final rooms = PartyRoomsModule(TestHomeRooms());
    FeatureRegistry? registry;
    try {
      await tester.runAsync(host.session.close);
      registry = sources.registry(rooms);
      expect(appHomeDailySignController(sources.data), isNull);
      expect(appHomeDailySignNickname(sources.data), isNull);
      expect(host.seen.where((e) => e.name.startsWith('dailySign.')), isEmpty);
    } finally {
      registry?.dispose();
      rooms.dispose();
      sources.dispose();
      await tester.runAsync(host.close);
    }
  });

  // R2 P3: a borrowed session can close while the home registration is still
  // alive. The card hides and stops all I/O, and the listenable the home page
  // holds stays usable until the registration itself is disposed.
  testWithSignWords('session closing first keeps the home registration usable', (
    tester,
  ) async {
    await preloadSignWords(tester);
    // The Beijing reset is one second away, well inside the window below.
    final host = DailySignTestHost(
      (_) => fakeReply(sign: fakeSign(), serverClock: '15:59:59'),
    );
    final sources = SignHomeSources(host);
    final rooms = PartyRoomsModule(TestHomeRooms());
    final registry = sources.registry(rooms);
    try {
      await _settle(
        tester,
        'the first read',
        () => _phase(sources.data) == DailySignPhase.shown,
        actual: () => '${_phase(sources.data)}',
      );
      final controller = appHomeDailySignController(sources.data)!;
      expect(controller.hasArmedTimers, isTrue);
      final requests = host.seen.length;

      await tester.runAsync(host.session.close);
      // Checked before any time passes: a surviving 1 s reset timer would
      // otherwise fire during the pump below and hide the leak.
      expect(controller.hasArmedTimers, isFalse);
      await tester.pump(const Duration(minutes: 2));
      expect(controller.phase, DailySignPhase.hidden);
      expect(appHomeDailySignNickname(sources.data)?.value, isNull);
      expect(
        identical(appHomeDailySignController(sources.data), controller),
        isTrue,
      );

      // A page mounted again listens to the same controller: must not assert.
      void listener() {}
      controller.addListener(listener);
      controller.removeListener(listener);
      final nickname = appHomeDailySignNickname(sources.data)!;
      nickname.addListener(listener);
      nickname.removeListener(listener);
      expect(host.seen.length, requests, reason: 'no request after close');
    } finally {
      registry.dispose();
      rooms.dispose();
      sources.dispose();
      await tester.runAsync(host.close);
    }
  });
}

Future<DailySignWordbook> preloadSignWords(
  WidgetTester tester, {
  bool withShips = true,
}) async {
  final words = await tester.runAsync(() async {
    final book = await rootBundle.loadString(signWordbookAsset);
    // Warm the cached ship table on real time too (a load started later on the
    // fake clock never resolves). The real table is restricted data kept off
    // the repository, so the bundle serves the two-ship test sample instead.
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMessageHandler('flutter/assets', (message) async {
      final key = utf8.decode(message!.buffer.asUint8List());
      return key == shipTableAsset
          ? (withShips
                ? ByteData.sublistView(File(shipTableSample).readAsBytesSync())
                : null)
          : null;
    });
    try {
      rootBundle.evict(shipTableAsset);
      await rootBundle.loadString(shipTableAsset);
    } on FlutterError {
      if (withShips) rethrow;
    } finally {
      messenger.setMockMessageHandler('flutter/assets', null);
    }
    return DailySignWordbook.decode(jsonDecode(book) as Map<String, Object?>);
  });
  return words!;
}

Future<void> mountSignHome(
  WidgetTester tester,
  FeatureRegistry registry,
  Locale locale,
  HomeLiveData data,
  DailySignPhase target, {
  ValueChanged<String>? onOpen,
  bool reduceMotion = true,
  ValueNotifier<HomeLiveData>? liveData,
}) async {
  await tester.pumpWidget(
    homeTestApp(
      Builder(
        builder: (context) {
          final page = registry.home.buildDestination(context);
          if (liveData == null) return page;
          final home = page as HomePage;
          return ValueListenableBuilder<HomeLiveData>(
            valueListenable: liveData,
            builder: (_, data, _) => HomePage(
              chrome: home.chrome,
              rooms: home.rooms,
              presence: home.presence,
              shelfStore: home.shelfStore,
              dailySign: home.dailySign,
              coreSpaces: home.coreSpaces,
              liveData: data,
            ),
          );
        },
      ),
      locale: locale,
      reduceMotion: reduceMotion,
      onOpen: onOpen,
    ),
  );
  await _settle(
    tester,
    'the first daily sign read to reach $target',
    () => _phase(data) == target,
    actual: () => '${_phase(data)}',
  );
  await tester.tap(homeKey('home-scroll-hint'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(_card));
  await tester.pumpAndSettle();
}

DailySignPhase? _phase(HomeLiveData data) =>
    appHomeDailySignController(data)?.phase;

// The wordbook and ship assets resolve on real time, which the fake test clock
// never advances. Give real turns, pumping between each, until the expected
// state is reached; on timeout report where the card actually stopped.
Future<void> _settle(
  WidgetTester tester,
  String what,
  bool Function() reached, {
  String Function()? actual,
}) async {
  final deadline = DateTime.now().add(const Duration(seconds: 20));
  while (true) {
    await tester.pump();
    if (reached()) return;
    if (DateTime.now().isAfter(deadline)) {
      fail(
        'Timed out waiting for $what; card is ${actual?.call() ?? 'unknown'}.',
      );
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
  }
}

void _expectSize(
  WidgetTester tester,
  Finder card,
  double width,
  double height,
) {
  expect(card, findsOneWidget);
  final size = tester.getSize(card);
  expect(size.width, closeTo(width, .01));
  expect(size.height, closeTo(height, .01));
}

void _expectCopyInside(
  WidgetTester tester,
  Finder card,
  DailySignPresentation view,
) {
  final cardBounds = tester.getRect(card).inflate(.5);
  for (final text in [
    view.nickname!,
    view.sign.good.map(view.action).join(' · '),
    view.sign.bad.map(view.action).join(' · '),
    dailySignItemLine(view.items),
  ]) {
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: card,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is RichText && widget.text.toPlainText().contains(text),
        ),
      ),
    );
    expect(paragraph.didExceedMaxLines, isFalse, reason: text);
    final plain = paragraph.text.toPlainText();
    final start = plain.indexOf(text);
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: start, extentOffset: start + text.length),
    );
    expect(boxes, isNotEmpty, reason: text);
    for (final box in boxes) {
      expect(
        cardBounds.contains(paragraph.localToGlobal(box.toRect().topLeft)),
        isTrue,
        reason: text,
      );
      expect(
        cardBounds.contains(paragraph.localToGlobal(box.toRect().bottomRight)),
        isTrue,
        reason: text,
      );
    }
  }
}

Map<String, Object?> _longestSign(DailySignWordbook words, int language) {
  List<String> longest(String prefix, int count) {
    final keys =
        words.entries.keys.where((key) => key.startsWith(prefix)).toList()
          ..sort(
            (a, b) => words
                .lookup(b, language)!
                .length
                .compareTo(words.lookup(a, language)!.length),
          );
    return keys.take(count).toList();
  }

  final sign = fakeSign();
  final outcome = sign['outcome']! as Map<String, Object?>;
  outcome['nickname'] = {
    'prefixKey': longest('nickname.prefix.', 1).single,
    'identityKey': longest('nickname.identity.', 1).single,
  };
  final actions = longest('action.', 7);
  outcome['good'] = [
    for (final key in actions.take(4)) {'key': key},
  ];
  outcome['bad'] = [
    for (final key in actions.skip(4)) {'key': key},
  ];
  outcome['itemKeys'] = longest('item.', 2);
  return sign;
}

final class SignHomeSources {
  SignHomeSources(
    DailySignTestHost host, {
    void Function(DailySignReply)? onDrawCommitted,
    OfficialFleetRallyController? rally,
  }) {
    fleet = SignHomeFleet(rally);
    data = createAppHomeData(
      account: account,
      fleet: fleet,
      overlay: overlay,
      marketAttention: null,
      session: host.session,
      mode: null,
      onDailySignDraw: onDrawCommitted,
    );
  }

  final account = SignHomeAccount();
  late final SignHomeFleet fleet;
  final overlay = OverlaySettingsModule(InMemoryOverlaySettingsAdapter());
  final chrome = InMemoryShellChrome();
  late final HomeLiveData data;

  FeatureRegistry registry(PartyRoomsModule rooms) =>
      FeatureRegistry([createAppHomeFeature(data, rooms, chrome, null)]);

  void dispose() {
    account.projection.dispose();
    fleet.rally.dispose();
    overlay.dispose();
  }
}

final class SignHomeAccount extends Fake implements AccountModule {
  @override
  final ValueNotifier<AccountProjection> projection = ValueNotifier(
    const AccountProjection.loading().copyWith(
      sessionState: AccountSessionState.signedIn,
      generation: 1,
    ),
  );
}

final class SignHomeFleet extends Fake implements OfficialFleetModule {
  SignHomeFleet(OfficialFleetRallyController? controller)
    : rally =
          controller ??
          OfficialFleetRallyController(
            const UnavailableOfficialFleetRallyPort(),
          );
  @override
  final OfficialFleetRallyController rally;
}

final class _PendingRooms implements PartyRoomsPort {
  final pending = Completer<RoomReadResult>();
  int reads = 0;

  @override
  Stream<void> get invalidations => const Stream.empty();

  @override
  Future<RoomReadResult> read() {
    reads++;
    return pending.future;
  }

  @override
  Future<void> close() async {}
}

PartyRoom _room(String id, {bool tagged = false}) => PartyRoom(
  id: id,
  title: id,
  goal: '',
  capacity: 4,
  isPublic: true,
  eligibility: '',
  admissionMode: '',
  passwordRequired: false,
  voice: '',
  language: '',
  expiresAt: DateTime.utc(2030, 1, 2),
  recruitmentClosesAt: null,
  viewerIsHost: false,
  members: const [],
  tags: [
    if (tagged)
      const RoomTag(id: 'pve_bounty', text: 'Bounty', isGameplay: true),
  ],
);
