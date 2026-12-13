import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/home/home_shelf_data.dart';
import 'package:starbridge_flutter/features/home/home_shelf_preferences.dart';

import '../../support/data_root_fixture.dart';

void main() {
  late Directory root;
  const owner = 'account-a';
  const mine = HomeShelfLayout(hidden: {HomeShelfId.trade});
  const theirs = HomeShelfLayout(hidden: {HomeShelfId.social});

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
