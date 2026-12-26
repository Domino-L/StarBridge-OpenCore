import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/home/home_shelf_data.dart';
import 'package:starbridge_flutter/features/home/home_shelf_preferences.dart';

import '../../support/data_root_fixture.dart';

void main() {
  late Directory root;
  const owner = 'account-a';
  const mine = HomeShelfLayout(hidden: {HomeShelfId.trade});
  const theirs = HomeShelfLayout(hidden: {HomeShelfId.social});

  test('cardOrder round-trips and survives row moves, hide and show', () {
    const layout = HomeShelfLayout(
      cardOrder: {
        'today': ['official-status', 'future', 'executive-hangar'],
      },
    );
    final changed = layout
        .swap(HomeShelfId.today, HomeShelfId.tools)
        .hide(HomeShelfId.today)
        .show([HomeShelfId.today]);
    final loaded = HomeShelfLayout.decode(changed.encode());
    expect(loaded.cardOrder, layout.cardOrder);
    expect(loaded.order.first, HomeShelfId.tools);
    expect(loaded.hidden, isEmpty);
  });

  test('legacy and malformed cardOrder keep usable row preferences', () {
    for (final value in [
      null,
      42,
      [],
      {'today': 'bad'},
      {
        'bogus': ['x'],
      },
    ]) {
      final layout = HomeShelfLayout.decode(
        jsonEncode({
          'order': ['social'],
          'hidden': ['tools'],
          'cardOrder': ?value,
        }),
      );
      expect(layout.order.first, HomeShelfId.social);
      expect(layout.hidden, {HomeShelfId.tools});
      expect(layout.cardOrder, isEmpty);
    }
  });

  test(
    'cardOrder drops invalid and duplicate IDs and limits length and count',
    () {
      final ids = ['x' * 64, for (var i = 1; i < 36; i++) 'card-$i'];
      final layout = HomeShelfLayout.decode(
        jsonEncode({
          'cardOrder': {
            'today': [
              null,
              false,
              {},
              12,
              '',
              ' ',
              'x' * 65,
              ids.first,
              ...ids,
            ],
          },
        }),
      );
      expect(layout.cardOrder['today'], ids.take(32));
    },
  );

  test('absent cards keep their slots and new cards follow saved cards', () {
    HomeShelfCard card(String id) =>
        HomeShelfCard(id: id, builder: (_) => const SizedBox());
    final hangar = card('executive-hangar');
    final status = card('official-status');
    final rally = card('rally');
    final pair = HomeShelfData.today(hangar: hangar, status: status);
    final all = HomeShelfData.today(
      hangar: hangar,
      status: status,
      rally: rally,
    );
    const layout = HomeShelfLayout(
      cardOrder: {
        'today': ['official-status', 'future', 'rally'],
      },
    );
    expect(HomeShelfLayout.decode('{}').cardsFor(all), [hangar, status, rally]);
    expect(layout.cardsFor(all), [status, rally, hangar]);
    expect(layout.swapCards(all, status.id, hangar.id), same(layout));
    expect(layout.cardsFor(pair), [status, hangar]);
    final moved = layout.swapCards(pair, status.id, hangar.id);
    expect(moved.cardsFor(pair), [hangar, status]);
    expect(moved.cardOrder['today'], [
      hangar.id,
      'future',
      rally.id,
      status.id,
    ]);
    expect(moved.cardsFor(all), [hangar, rally, status]);
  });

  test('old Updates order inserts news beside status until explicitly moved', () {
    HomeShelfCard card(String id) =>
        HomeShelfCard(id: id, builder: (_) => const SizedBox());
    final shelf = HomeShelfData.today(
      hangar: card('executive-hangar'),
      status: card('official-status'),
      news: card('game-news'),
    );
    final old = HomeShelfLayout.decode(
      '{"cardOrder":{"today":["official-status","rally","executive-hangar"]}}',
    );
    expect(old.cardsFor(shelf).map((c) => c.id), [
      'official-status', 'game-news', 'executive-hangar',
    ]);
    final moved = old.swapCards(shelf, 'game-news', 'executive-hangar');
    final saved = HomeShelfLayout.decode(moved.encode());
    expect(saved.cardOrder['today'], [
      'official-status', 'executive-hangar', 'rally', 'game-news',
    ]);
    expect(saved.cardsFor(shelf).last.id, 'game-news');
  });

  test('a full unknown list still leaves space to move visible cards', () {
    final layout = HomeShelfLayout(
      cardOrder: {
        'today': [for (var i = 0; i < 32; i++) 'unknown-$i'],
      },
    );
    final shelf = HomeShelfData.today(
      hangar: HomeShelfCard(id: 'a', builder: (_) => const SizedBox()),
      status: HomeShelfCard(id: 'b', builder: (_) => const SizedBox()),
    );
    final moved = HomeShelfLayout.decode(
      layout.swapCards(shelf, 'a', 'b').encode(),
    );
    expect(moved.cardOrder['today'], hasLength(32));
    expect(moved.cardsFor(shelf).map((card) => card.id), ['b', 'a']);
  });

  test('home shelves carry the owner file and preserve conflict checks in the data root', () async {
    final f = DataRootFixture();
    addTearDown(f.dispose);
    final directory = f.oldDirectory('ui-home-shelves');
    await FileHomeShelfStore(directory).write(owner, mine);
    final store = FileHomeShelfStore(directory, dataRoot: f.resolver);
    expect((await store.read(owner)).hidden, mine.hidden);
    f.select();
    expect((await store.read(owner)).hidden, mine.hidden);
    await store.write(owner, theirs);
    expect(
      (await FileHomeShelfStore(directory).read(owner)).hidden,
      mine.hidden,
    );
    expect((await store.read(owner)).hidden, theirs.hidden);
  });

  setUp(() async {
    root = await Directory.systemTemp.createTemp('home-shelves-test-');
  });
  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  File only() => root.listSync().whereType<File>().single;

  test('oversize UTF-8 card orders cannot replace the saved layout', () async {
    final store = FileHomeShelfStore(root);
    await store.write(owner, mine);
    final huge = HomeShelfLayout(
      cardOrder: {
        'today': [for (var i = 0; i < 32; i++) '${'星' * 60}$i'],
      },
    );
    await expectLater(
      store.write(owner, huge),
      throwsA(isA<FileSystemException>()),
    );
    expect(only().readAsStringSync(), mine.encode());
    only().writeAsStringSync('${theirs.encode()}${' ' * 4096}');
    expect((await store.read(owner)).hidden, isEmpty);
  });

  test('a write is refused when another copy saved after our read', () async {
    final first = FileHomeShelfStore(root);
    final second = FileHomeShelfStore(root);
    await first.read(owner);
    await second.read(owner);
    await second.write(owner, theirs);

    await expectLater(
      first.write(owner, mine),
      throwsA(isA<HomeShelfFileChanged>()),
    );
    expect(only().readAsStringSync(), theirs.encode());
    // Refused again until a read sees their content.
    await expectLater(
      first.write(owner, mine),
      throwsA(isA<HomeShelfFileChanged>()),
    );

    expect((await first.read(owner)).hidden, theirs.hidden);
    await first.write(owner, mine);
    expect(only().readAsStringSync(), mine.encode());
  });

  test('a half-written file completed before our write is kept', () async {
    final store = FileHomeShelfStore(root);
    await store.read(owner);
    await store.write(owner, const HomeShelfLayout());
    final file = only();
    file.writeAsStringSync('{"order":["tod');

    final fresh = FileHomeShelfStore(root);
    await expectLater(fresh.read(owner), throwsFormatException);
    file.writeAsStringSync(theirs.encode());

    await expectLater(
      fresh.write(owner, mine),
      throwsA(isA<HomeShelfFileChanged>()),
    );
    expect(file.readAsStringSync(), theirs.encode());
  });

  test('a damaged file that stays damaged is replaced', () async {
    final store = FileHomeShelfStore(root);
    await store.read(owner);
    await store.write(owner, const HomeShelfLayout());
    only().writeAsStringSync('not json');

    final fresh = FileHomeShelfStore(root);
    await expectLater(fresh.read(owner), throwsFormatException);
    await fresh.write(owner, mine);
    expect(only().readAsStringSync(), mine.encode());
  });

  test('writes leave no temporary files behind', () async {
    final store = FileHomeShelfStore(root);
    await store.read(owner);
    await store.write(owner, mine);
    await store.write(owner, theirs);
    expect(root.listSync().whereType<File>(), hasLength(1));
    expect((await store.read(owner)).hidden, theirs.hidden);
  });
}
