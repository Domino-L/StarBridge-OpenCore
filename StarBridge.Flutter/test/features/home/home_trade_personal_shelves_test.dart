import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/routing/local_records_entry.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/features/home/home_live_data.dart';
import 'package:starbridge_flutter/features/home/home_page.dart';
import 'package:starbridge_flutter/features/home/home_shelf_data.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';

import 'home_test_fixture.dart';

/// H5: 交易 (my listings, user D127/D128) and 我的 (favourite ships, game
/// time), plus the signs-row rules and the read-only motion scope.
void main() {
  testWidgets('trade: trades in progress lead in blue, the title counts '
      'contacts from the attention total, a card opens 我的挂单', (tester) async {
    final home = _Home(tester)
      ..market.value = 2
      ..listings.rows = [
        _listing('a', 'P4-AR 步枪'),
        _listing('b', '量子燃料', buying: true),
        _listing('c', '卡特拉斯黑 涂装', ongoing: true),
      ];
    await home.show();

    expect(homeKey('home-shelf-trade'), findsOneWidget);
    expect(find.text('2 人联系你'), findsOneWidget);
    expect(find.textContaining('在卖 2 单 · 求购 1 单'), findsOneWidget);
    expect(_inTrade(find.textContaining('一共')), findsNothing);
    final first = tester.getTopLeft(homeKey('home-shelf-card-listing-c')).dx;
    expect(
      tester.getTopLeft(homeKey('home-shelf-card-listing-a')).dx,
      greaterThan(first),
    );
    expect(
      find.descendant(
        of: homeKey('home-shelf-card-listing-c'),
        matching: homeKey('home-shelf-highlight'),
      ),
      findsOneWidget,
    );
    expect(find.text('有交易进行中'), findsOneWidget);
    expect(
      find.descendant(
        of: homeKey('home-shelf-card-listing-b'),
        matching: find.textContaining('求购', findRichText: true),
      ),
      findsOneWidget,
    );
    expect(tester.getSize(homeKey('home-shelf-card-listing-a')).width, 300);

    await tester.tap(homeKey('home-shelf-card-listing-a'));
    expect(home.listings.opened, 1);
    await home.close();
  });

  testWidgets('trade: no contacts shows only the counts; no listings is one '
      'line', (tester) async {
    final home = _Home(tester)..listings.rows = [_listing('a', '医疗床 S1')];
    await home.show();
    expect(find.textContaining('人联系你'), findsNothing);
    expect(find.textContaining('在卖 1 单'), findsOneWidget);

    home.listings
      ..rows = []
      ..notify();
    await tester.pump();
    expect(homeKey('home-shelf-empty-trade'), findsOneWidget);
    expect(find.text('你还没有在挂的单'), findsOneWidget);
    await home.close();
  });

  for (final (name, setUp) in <(String, void Function(_Home))>[
    ('local mode', (h) => h.kind.value = HomeAccountKind.local),
    ('a legacy account', (h) => h.kind.value = HomeAccountKind.legacy),
    ('no listings capability', (h) => h.listings.available = false),
    ('listings never read', (h) => h.listings.rows = null),
  ]) {
    testWidgets('trade row is left out for $name', (tester) async {
      final home = _Home(tester)..listings.rows = [_listing('a', 'x')];
      setUp(home);
      await home.show();
      expect(homeKey('home-shelf-trade'), findsNothing);
      await home.close();
    });
  }

  testWidgets('listings are read once when the shelves come into view and '
      'not again within a minute; local mode never reads', (tester) async {
    final home = _Home(tester)..listings.rows = [];
    await home.show();
    expect(home.listings.reads, 1);
    final page = homeScroll(tester, 'home-page-scroll', Axis.vertical);
    page.position.jumpTo(0);
    await tester.pump();
    page.position.jumpTo(300);
    await tester.pump();
    await tester.pump();
    expect(home.listings.reads, 1);
    await home.close();

    final local = _Home(tester)
      ..kind.value = HomeAccountKind.local
      ..listings.rows = [];
    await local.show();
    expect(local.listings.reads, 0);
    await local.close();
  });

  testWidgets('personal: 航行手记 leads the row and opens the journal, with '
      'or without other cards', (tester) async {
    final home = _Home(tester)..journal = true;
    await home.show();
    expect(homeKey('home-shelf-personal'), findsOneWidget);
    await tester.tap(homeKey('home-shelf-card-journal'));
    expect(home.route, localRecordsRoute);

    home.ships.value = [(id: 'cutlass', asset: '', name: (_) => '卡特拉斯黑')];
    await tester.pump();
    expect(
      tester.getTopLeft(homeKey('home-shelf-card-journal')).dx,
      lessThan(tester.getTopLeft(homeKey('home-shelf-card-ship-cutlass')).dx),
    );
    await home.close();
  });

  testWidgets('personal (D1017): with 航行手记 the game time rides inside its '
      'card and has no card of its own; the tools card opens the journal', (
    tester,
  ) async {
    final home = _Home(tester)
      ..journal = true
      ..playtime.value = (hours: 1284, account: true);
    await home.show();
    Finder inJournal(Finder finder) => find.descendant(
      of: homeKey('home-shelf-card-journal'),
      matching: finder,
    );

    expect(homeKey('home-shelf-card-playtime'), findsNothing);
    expect(inJournal(find.text('1,284')), findsOneWidget);
    expect(inJournal(find.text('小时 · 账号累计')), findsOneWidget);

    home.playtime.value = (hours: 12, account: false);
    await tester.pump();
    expect(inJournal(find.text('小时 · 这台电脑记录的')), findsOneWidget);

    home.playtime.value = null;
    await tester.pump();
    expect(homeKey('home-playtime-hours'), findsNothing);
    expect(homeKey('home-playtime-empty'), findsNothing);
    expect(inJournal(find.text('去过哪、开过哪些船、每天玩了多久')), findsOneWidget);

    await tester.tap(homeKey('home-shelf-card-journal'));
    expect(home.route, localRecordsRoute);

    final tools = homeKey('home-shelf-card-records');
    await tester.ensureVisible(tools);
    await tester.pump();
    expect(
      find.descendant(of: tools, matching: find.text('航行手记（实验功能）')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: tools, matching: find.text('游戏记录')),
      findsNothing,
    );
    await tester.tap(tools);
    expect(home.route, localRecordsRoute);
    await home.close();
  });

  testWidgets('personal (D1017): without 航行手记 the game time card and the '
      'game records tool stay as they were', (tester) async {
    final home = _Home(tester)..playtime.value = (hours: 1284, account: true);
    await home.show();
    expect(homeKey('home-shelf-card-journal'), findsNothing);
    expect(homeKey('home-shelf-card-playtime'), findsOneWidget);

    final tools = homeKey('home-shelf-card-records');
    await tester.ensureVisible(tools);
    await tester.pump();
    expect(
      find.descendant(of: tools, matching: find.text('游戏记录')),
      findsOneWidget,
    );
    await tester.tap(tools);
    expect(home.route, '/settings/account');
    await home.close();
  });

  testWidgets('personal: favourite ships are 420 wide, game time says '
      'where its number comes from', (tester) async {
    final home = _Home(tester)
      ..ships.value = [(id: 'cutlass', asset: '', name: (_) => '卡特拉斯黑')]
      ..playtime.value = (hours: 1284, account: true);
    await home.show();

    expect(homeKey('home-shelf-personal'), findsOneWidget);
    expect(tester.getSize(homeKey('home-shelf-card-ship-cutlass')).width, 420);
    expect(tester.getSize(homeKey('home-shelf-card-playtime')).width, 300);
    expect(find.text('卡特拉斯黑'), findsOneWidget);
    expect(find.text('1,284'), findsOneWidget);
    expect(find.text('小时 · 账号累计'), findsOneWidget);

    home.playtime.value = (hours: 12, account: false);
    await tester.pump();
    expect(find.text('小时 · 这台电脑记录的'), findsOneWidget);

    home.playtime.value = null;
    await tester.pump();
    expect(homeKey('home-playtime-empty'), findsOneWidget);

    await tester.tap(homeKey('home-shelf-card-ship-cutlass'));
    expect(home.route, '/profile');
    await home.close();
  });

  testWidgets('the signs row draws no blue edge and no "有事" count; cards '
      'read the motion scope', (tester) async {
    final still = <bool>[];
    final home = _Home(tester)
      ..extra = [
        HomeShelfData(
          id: HomeShelfId.signs,
          cardWidth: 146,
          cardHeight: 156,
          onOpenAll: () {},
          cards: [
            HomeShelfCard(
              id: 'rare',
              important: true,
              builder: (context) {
                still.add(HomeShelfMotion.of(context));
                return const Text('金签');
              },
            ),
          ],
        ),
      ];
    await home.show();
    expect(
      find.descendant(
        of: homeKey('home-shelf-card-rare'),
        matching: homeKey('home-shelf-highlight'),
      ),
      findsNothing,
    );
    expect(find.textContaining('件有事'), findsNothing);
    expect(still.last, isFalse);

    home.game.value = true;
    await tester.pump();
    expect(still.last, isTrue);
    await home.close();
  });

  testWidgets('trade (R1 P1-1): with no contacts the title never falls back '
      'to counting trades in progress; no stray separator', (tester) async {
    final home = _Home(tester)
      ..listings.rows = [_listing('a', '卡特拉斯黑', ongoing: true)];
    await home.show();
    expect(find.textContaining('件有事'), findsNothing);
    expect(find.textContaining('人联系你'), findsNothing);
    expect(find.text('有交易进行中'), findsOneWidget);

    home.market.value = 2;
    home.listings
      ..rows = []
      ..notify();
    await tester.pump();
    expect(find.text('2 人联系你'), findsOneWidget);
    expect(_inTrade(find.textContaining(' · ')), findsNothing);
    await home.close();
  });

  testWidgets('trade (R1 P2-3): a swap says 交换 and shows no price', (
    tester,
  ) async {
    final home = _Home(tester)
      ..listings.rows = [
        _listing('a', 'P4-AR'),
        _listing('s', '换一把枪', swap: true),
      ];
    await home.show();
    expect(
      find.descendant(
        of: homeKey('home-shelf-card-listing-s'),
        matching: find.textContaining('交换', findRichText: true),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('在卖 1 单 · 交换 1 单'), findsOneWidget);
    expect(
      find.descendant(
        of: homeKey('home-shelf-card-listing-s'),
        matching: find.textContaining('aUEC'),
      ),
      findsNothing,
    );
    await home.close();
  });

  testWidgets('listings (R1 P2-1): an account without an SCM sign-in does '
      'not read; signing in reads at once', (tester) async {
    final home = _Home(tester)
      ..kind.value = HomeAccountKind.legacy
      ..listings.rows = [];
    await home.show();
    expect(home.listings.reads, 0);
    home.kind.value = HomeAccountKind.scm;
    await tester.pump();
    await tester.pump();
    expect(home.listings.reads, 1);
    home.kind.value = HomeAccountKind.linked;
    await tester.pump();
    await tester.pump();
    expect(home.listings.reads, 2, reason: 'a new account reads again');
    await home.close();
  });
}

Finder _inTrade(Finder finder) =>
    find.descendant(of: homeKey('home-shelf-trade'), matching: finder);

HomeListing _listing(
  String id,
  String name, {
  bool buying = false,
  bool swap = false,
  bool ongoing = false,
}) => (
  id: id,
  name: name,
  buying: buying,
  swap: swap,
  ongoing: ongoing,
  price: (_) => '12,000',
);

final class _Listings extends ChangeNotifier implements HomeListings {
  @override
  bool available = true;
  @override
  List<HomeListing>? rows;
  int reads = 0, opened = 0;

  void notify() => notifyListeners();

  @override
  Future<void> refresh() async => reads++;

  @override
  void open(BuildContext context) => opened++;
}

class _Home {
  _Home(this.tester) {
    setHomeTestSize(tester, const Size(1500, 1800));
    rooms = PartyRoomsModule(TestHomeRooms());
    data = HomeLiveData(
      accountKind: () => kind.value,
      accountChanges: kind,
      marketAttention: market,
      listings: listings,
      favoriteShips: ships,
      playtime: playtime,
    );
    addTearDown(() {
      kind.dispose();
      market.dispose();
      listings.dispose();
      ships.dispose();
      playtime.dispose();
      game.dispose();
      rooms.dispose();
    });
  }

  final WidgetTester tester;
  final kind = ValueNotifier(HomeAccountKind.scm);
  final market = ValueNotifier(0);
  final listings = _Listings();
  final ships = ValueNotifier<List<HomeFavoriteShip>>(const []);
  final playtime = ValueNotifier<HomePlaytime?>(null);
  final game = ValueNotifier(false);
  final chrome = InMemoryShellChrome();
  late final PartyRoomsModule rooms;
  late final HomeLiveData data;
  List<HomeShelfData> extra = const [];
  String? route;
  // Whether this computer's records, and so the journal, are open to use.
  bool journal = false;

  Future<void> show() async {
    await tester.pumpWidget(
      homeTestApp(
        LocalRecordsEntryScope(
          available: journal,
          child: HomePage(
            chrome: chrome,
            rooms: rooms,
            liveData: data,
            gameInForeground: game,
            scene: const ColoredBox(color: Colors.black),
            additionalShelves: extra,
          ),
        ),
        onOpen: (value) => route = value,
      ),
    );
    await tester.pump();
    final position = homeScroll(
      tester,
      'home-page-scroll',
      Axis.vertical,
    ).position;
    // The first screen fills the window; show every shelf at once.
    position.jumpTo(position.maxScrollExtent);
    await tester.pump();
    await tester.pump();
  }

  Future<void> close() async => tester.pumpWidget(const SizedBox.shrink());
}
