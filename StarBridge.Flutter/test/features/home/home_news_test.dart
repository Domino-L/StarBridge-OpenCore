import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/components/starbridge_page_state.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/features/home/home_feed_read.dart';
import 'package:starbridge_flutter/features/home/home_live_data.dart';
import 'package:starbridge_flutter/features/home/home_live_session.dart';
import 'package:starbridge_flutter/features/home/home_news.dart';
import 'package:starbridge_flutter/features/home/home_news_card.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_connection.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

import '../friends/social_layout_test.dart' show loadFonts;
import 'home_test_fixture.dart';

final _date = DateTime(2026, 12, 11, 23, 59).toUtc();
final _items = [
  HomeNewsItem('a', '舰船' * 60, 'patch-notes', _date),
  HomeNewsItem('b', 'Second', 'weekly', _date),
  HomeNewsItem('c', 'Third', 'twitch-drops', _date),
  HomeNewsItem('d', 'Fourth', 'future', _date),
  HomeNewsItem('e', 'Fifth', 'official-article', _date),
];
final _ok = HomeNews(HomeNewsState.ok, _items);

class _Connection implements BridgeConnection {
  final messages = StreamController<BridgeEnvelope>();
  final calls = <BridgeEnvelope>[];

  @override
  Stream<BridgeEnvelope> get incoming => messages.stream;

  @override
  Future<void> close() async => messages.close();

  @override
  Future<void> send(BridgeEnvelope envelope) async {
    calls.add(envelope);
    messages.add(
      BridgeEnvelope(
        protocolVersion: envelope.protocolVersion,
        messageType: 'response',
        name: envelope.name,
        correlationId: envelope.correlationId,
        sessionGeneration: envelope.sessionGeneration,
        status: 'ok',
        payload: envelope.name == 'home.news'
            ? {'state': 'ok', 'items': []}
            : {'schemaVersion': 1, 'opened': true},
      ),
    );
  }
}

class _Port extends ChangeNotifier implements HomeNewsPort {
  @override
  Listenable get changes => this;
  @override
  bool online = true;
  final reads = <String>[];
  final opens = <String>[];
  final sources = <String>[];
  bool opened = true;
  Future<HomeNews> Function() reply = () async => _ok;

  void connect(bool value) {
    online = value;
    notifyListeners();
  }

  @override
  Future<HomeNews> read(String lang) {
    reads.add(lang);
    return reply();
  }

  @override
  Future<bool> open(String id) async {
    opens.add(id);
    return opened;
  }

  @override
  Future<bool> openSource(String lang) async {
    sources.add(lang);
    return opened;
  }
}

Future<HomeNewsController> _mount(
  WidgetTester tester,
  _Port port, {
  Locale locale = const Locale('zh', 'CN'),
  double scale = 1,
}) async {
  final controller = HomeNewsController(port)
    ..setActive(true, languageCode: locale.languageCode);
  addTearDown(port.dispose);
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    homeTestApp(
      SizedBox(
        width: 420 * scale,
        height: 252 * scale,
        child: Builder(
          builder: (context) =>
              HomeNewsCard(controller, text: AppStrings.of(context).text),
        ),
      ),
      locale: locale,
      reduceMotion: true,
    ),
  );
  await tester.pump();
  return controller;
}

void main() {
  setUpAll(loadFonts);

  test('fromWire skips malformed rows and preserves future kinds', () {
    final row = {
      'id': 'one',
      'title': 'Title',
      'kind': 'future',
      'date': _date.toIso8601String(),
    };
    final news = HomeNews.fromWire({
      'state': 'stale',
      'items': [
        null,
        1,
        {},
        {...row, 'id': 4},
        {...row, 'kind': 'x/y'},
        {...row, 'date': 'bad'},
        {...row, 'title': ' '},
        {...row, 'title': 'break\nline'},
        row,
        row,
      ],
    });
    expect(news.state, HomeNewsState.stale);
    expect(news.items.single.kind, 'future');
    expect(news.items.single.date, _date);
    expect(HomeNews.fromWire({}).state, HomeNewsState.unavailable);
    expect(
      HomeNews.fromWire({'state': 'offline'}).state,
      HomeNewsState.offline,
    );
  });

  test('bridge gates capabilities and sends only language or ID', () async {
    final connection = _Connection();
    final session = BridgeClientSession(
      connection: connection,
      sessionGeneration: 1,
    );
    addTearDown(session.close);
    final news = BridgeHomeNews(session, null);
    expect((await news.read('zh')).state, HomeNewsState.offline);
    expect(await news.open('a'), isFalse);
    expect(connection.calls, isEmpty);
    session.acceptHostCapabilities([
      'home.news',
      'home.openNews',
      'home.openNewsSource',
    ]);
    expect((await news.read('en')).state, HomeNewsState.ok);
    expect(await news.open('a'), isTrue);
    expect(await news.openSource('en'), isTrue);
    expect(connection.calls.map((call) => call.payload), [
      {'lang': 'en'},
      {'id': 'a'},
      {'lang': 'en'},
    ]);
    expect(
      connection.calls.every((call) => call.accountContext == null),
      isTrue,
    );
  });

  testWidgets('15 minutes from completion, no flicker, hide and reconnect', (
    t,
  ) async {
    final pending = Completer<HomeNews>();
    final port = _Port()..reply = () => pending.future;
    final controller = HomeNewsController(port);
    expect(port.reads, isEmpty);
    controller.setActive(true);
    await t.pump(const Duration(minutes: 16));
    expect(port.reads, ['zh']);
    pending.complete(_ok);
    await t.pump();
    final next = Completer<HomeNews>();
    port.reply = () => next.future;
    await t.pump(const Duration(minutes: 14, seconds: 59));
    expect(port.reads, hasLength(1));
    await t.pump(const Duration(seconds: 1));
    expect(port.reads, hasLength(2));
    expect(controller.value, same(_ok));
    controller.setActive(true, languageCode: 'en');
    expect(port.reads.last, 'en');
    next.complete(_ok);
    await t.pump();
    controller.setActive(false);
    await t.pump(const Duration(hours: 1));
    expect(port.reads, hasLength(3));
    port.connect(false);
    controller.setActive(true);
    expect(controller.value.state, HomeNewsState.offline);
    expect(port.reads, hasLength(3));
    port.connect(true);
    await t.pump();
    expect(port.reads, ['zh', 'zh', 'en', 'en']);
    controller.dispose();
    port.dispose();
  });

  testWidgets('host offline is asked again soon and keeps the card still', (
    t,
  ) async {
    final port = _Port()
      ..reply = () async => const HomeNews(HomeNewsState.offline);
    final controller = HomeNewsController(port)..setActive(true);
    await t.pump();
    expect(controller.value.state, HomeNewsState.offline);
    final seen = <HomeNewsState>[];
    controller.addListener(() => seen.add(controller.value.state));
    port.reply = () async => const HomeNews(HomeNewsState.unavailable);
    await t.pump(const Duration(seconds: 29));
    expect(port.reads, hasLength(1));
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(port.reads, hasLength(2));
    port.reply = () async => _ok;
    await t.pump(const Duration(minutes: 15));
    await t.pump();
    expect(seen, [HomeNewsState.unavailable, HomeNewsState.ok]);
    port.reply = () async => const HomeNews(HomeNewsState.unavailable);
    await t.pump(const Duration(minutes: 15));
    await t.pump();
    expect(controller.value.state, HomeNewsState.stale);
    expect(controller.value.items, same(_ok.items));
    controller.dispose();
    port.dispose();
  });

  test(
    'an account change asks once more, other failures are not offline',
    () async {
      var calls = 0;
      final reply = BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'response',
        name: 'home.news',
        correlationId: 'a',
        sessionGeneration: 2,
        status: 'ok',
        payload: const {'state': 'ok'},
      );
      expect(
        await readHomeFeed(() async {
          if (calls++ == 0) throw const BridgeStaleGenerationException(1, 2);
          return reply;
        }),
        {'state': 'ok'},
      );
      expect(calls, 2);
      calls = 0;
      Future<BridgeEnvelope> stale() async {
        calls++;
        throw const BridgeStaleGenerationException(1, 2);
      }

      expect(await readHomeFeed(stale), isNull);
      expect(calls, 2);
      calls = 0;
      expect(
        await readHomeFeed(() async {
          calls++;
          throw const BridgeDisconnectedException();
        }),
        isNull,
      );
      expect(calls, 1);
    },
  );

  for (final locale in AppStrings.supportedLocales) {
    for (final scale in [1.0, .85]) {
      testWidgets('failed news keeps a real-size button, $locale x$scale', (
        t,
      ) async {
        final port = _Port()
          ..reply = () async => const HomeNews(HomeNewsState.unavailable);
        final controller = await _mount(t, port, locale: locale, scale: scale);
        await t.pumpAndSettle();
        expectReadableHomeCardState(t);
        controller.setActive(false);
      }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
    }
  }

  testWidgets(
    'home visibility and locale own reads, late replies are ignored',
    (t) async {
      final port = _Port();
      final pending = Completer<HomeNews>();
      port.reply = () => pending.future;
      final rooms = PartyRoomsModule(TestHomeRooms());
      final metrics = ValueNotifier<ScrollMetrics?>(null);
      final data = HomeLiveData(
        accountKind: () => HomeAccountKind.local,
        news: port,
      );
      HomeNewsController? current;
      Future<void> show(bool active, Locale locale) async {
        await t.pumpWidget(
          homeTestApp(
            HomeLiveSession(
              data: data,
              rooms: rooms,
              active: active,
              shown: active,
              scrollMetrics: metrics,
              builder: (_, _, _, _, _, news) {
                current = news;
                return const SizedBox();
              },
            ),
            locale: locale,
          ),
        );
        await t.pumpAndSettle();
      }

      await show(false, const Locale('zh', 'CN'));
      expect(port.reads, isEmpty);
      await show(true, const Locale('zh', 'TW'));
      expect(port.reads, ['zh']);
      port.reply = () async => _ok;
      await show(true, const Locale('en', 'US'));
      pending.complete(const HomeNews(HomeNewsState.unavailable));
      await t.pump();
      expect(current!.value, same(_ok));
      await show(false, const Locale('zh', 'CN'));
      await t.pump(const Duration(minutes: 16));
      expect(port.reads, ['zh', 'en']);
      await t.pumpWidget(const SizedBox());
      rooms.dispose();
      metrics.dispose();
      port.dispose();
    },
  );

  for (final (locale, title, source, patch, weekly, drops, other, date) in [
    (
      const Locale('zh', 'CN'),
      '游戏新闻',
      '百科新闻 ›',
      '版本更新说明',
      '每周简报',
      'Twitch 掉宝',
      '新闻',
      '12-11',
    ),
    (
      const Locale('zh', 'TW'),
      '遊戲新聞',
      '百科新聞 ›',
      '版本更新說明',
      '每週簡報',
      'Twitch 掉寶',
      '新聞',
      '12-11',
    ),
    (
      const Locale('en', 'US'),
      'Game news',
      'RSI Comm-Link ›',
      'Patch notes',
      'This Week',
      'Twitch drops',
      'News',
      'Dec 11',
    ),
  ]) {
    testWidgets('four entries, local date, title and source in $locale', (
      t,
    ) async {
      final port = _Port()
        ..reply = () async => HomeNews(HomeNewsState.stale, _items);
      final controller = await _mount(t, port, locale: locale);
      expect(t.getSize(find.byType(HomeNewsCard)), const Size(420, 252));
      expect(find.text(title), findsOneWidget);
      for (final kind in [patch, weekly, drops, other]) {
        expect(find.text('$kind · $date'), findsOneWidget);
      }
      expect(find.text('Fifth'), findsNothing);
      expect(
        t.widget<Text>(find.text(_items.first.title)).overflow,
        TextOverflow.ellipsis,
      );
      expect(t.takeException(), isNull);
      await t.tap(find.text('Second'));
      await t.tap(find.text(source));
      expect(port.opens, ['b']);
      expect(port.sources, [locale.languageCode == 'en' ? 'en' : 'zh']);
      controller.setActive(false);
    });
  }

  testWidgets('keyboard reaches the source and the first news row', (t) async {
    final port = _Port();
    final controller = await _mount(t, port);
    for (var index = 0; index < 2; index++) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
    }
    expect(port.sources, ['zh']);
    expect(port.opens, ['a']);
    controller.setActive(false);
  });

  testWidgets('compact card fits and reports browser failure', (t) async {
    final port = _Port()..opened = false;
    final controller = await _mount(t, port, scale: .85);
    expect(t.takeException(), isNull);
    await t.tap(find.text('百科新闻 ›'));
    await t.pumpAndSettle();
    expect(find.textContaining('news.citizenwiki.cn'), findsOneWidget);
    controller.setActive(false);
  });

  testWidgets('news states fill the card and only failure offers retry', (
    t,
  ) async {
    final pending = Completer<HomeNews>();
    final port = _Port()..reply = () => pending.future;
    final controller = await _mount(t, port);
    final card = find.byType(HomeNewsCard);
    expect(t.getSize(card), const Size(420, 252));
    expect(find.text('游戏新闻'), findsOneWidget);
    expect(find.byKey(const Key('page-state-loading')), findsOneWidget);
    expect(find.text('暂时没有新闻'), findsNothing);
    expect(find.text('重试'), findsNothing);

    void check(StarBridgePageStateKind kind, String message) {
      final state = t.widget<StarBridgePageState>(
        find.byType(StarBridgePageState),
      );
      expect(state.kind, kind);
      expect(state.size, StarBridgePageStateSize.page);
      expect(
        t.getCenter(find.text(message)).dx,
        closeTo(t.getCenter(card).dx, 0.01),
      );
      expect(t.takeException(), isNull);
    }

    pending.complete(const HomeNews(HomeNewsState.unavailable));
    await t.pumpAndSettle();
    check(StarBridgePageStateKind.failed, '暂时取不到新闻');
    final retry = find.byKey(const Key('page-state-failed-action'));
    expect(t.getCenter(retry).dx, closeTo(t.getCenter(card).dx, 0.01));
    expect(
      t
          .widget<StarBridgeActionButton>(find.byType(StarBridgeActionButton))
          .kind,
      StarBridgeActionKind.secondary,
    );
    port.reply = () async => const HomeNews(HomeNewsState.ok);
    await t.tap(find.text('重试'));
    await t.pumpAndSettle();
    expect(port.reads, ['zh', 'zh']);
    check(StarBridgePageStateKind.empty, '暂时没有新闻');
    expect(find.text('重试'), findsNothing);

    port.connect(false);
    await t.pumpAndSettle();
    check(StarBridgePageStateKind.empty, '离线中，联网后显示新闻');
    expect(find.text('重试'), findsNothing);
    expect(find.text('百科新闻 ›'), findsNothing);
    expect(port.reads, hasLength(2));
    controller.setActive(false);
  });
}
