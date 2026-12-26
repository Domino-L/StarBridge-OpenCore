import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_decoration.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_packs.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import 'profile_wallpaper_packs_test.dart' show FakeWallpaperPacks;

const _old = ProfileWallpaperPack('old', 'Free', ['w54']);
const _new = ProfileWallpaperPack('new', 'Free', ['w121']);

Widget _app(
  FakeWallpaperPacks port, {
  String current = 'none',
  String selected = 'none',
}) => scopedApp(
  ProfileWallpaperDecoration(
    port: port,
    currentId: current,
    selectedId: selected,
    legacy: const SizedBox.shrink(),
    onUse: (_) {},
  ),
  InteractionSuite.values.first,
);

Finder _pack(String id) => find.byKey(
  Key(
    id == 'new'
        ? 'profile-wallpaper-choice-w121'
        : 'profile-wallpaper-choice-w54',
  ),
);

void main() {
  testWidgets('hidden decoration stops polls and defers reload', (tester) async {
    final port = FakeWallpaperPacks()..catalog = [_old];
    addTearDown(port.events.close);
    await tester.pumpWidget(_app(port));
    await tester.pumpAndSettle();
    final reads = port.statusReads;
    expect(reads, greaterThan(0));
    final catalogs = port.packReads;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    try {
      port.events.add(null);
      await tester.pump();
      await tester.pump(const Duration(seconds: 12));
      expect(port.statusReads, reads);
      expect(port.packReads, catalogs);
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
    await tester.pumpAndSettle();
    expect(port.statusReads, greaterThan(reads));
    expect(port.packReads, catalogs + 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'redeeming reloads unlocks in the open picker for this port only',
    (tester) async {
      final port = FakeWallpaperPacks()
        ..catalog = [
          const ProfileWallpaperPack('p09', 'Ship', ['w55']),
        ];
      final other = FakeWallpaperPacks();
      addTearDown(port.events.close);
      addTearDown(other.events.close);
      await tester.pumpWidget(_app(port));
      await tester.pumpAndSettle();
      final label = find.byKey(const Key('profile-wallpaper-choice-w55'));
      expect(label, findsNothing);
      port.owned = const ProfileWallpaperUnlocks({'w55'});
      ProfileWallpaperRefresh.notify(other);
      await tester.pumpAndSettle();
      expect(port.unlockReads, 1);
      ProfileWallpaperRefresh.notify(port);
      await tester.pumpAndSettle();
      expect(port.unlockReads, 2);
      expect(label, findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('change during a failed first load still reads again', (
    tester,
  ) async {
    final first = Completer<List<ProfileWallpaperPack>>();
    final port = FakeWallpaperPacks();
    port.readPacks = () =>
        port.packReads == 1 ? first.future : Future.value([_new]);
    addTearDown(port.events.close);
    await tester.pumpWidget(_app(port));
    await tester.pump(); // localizations first, then the list
    port.events.add(null);
    await tester.pump();
    first.completeError(StateError('transient first read'));
    await tester.pumpAndSettle();
    expect(port.packReads, 2);
    expect(_pack('new'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('changes during first load coalesce into one fresh read', (
    tester,
  ) async {
    final first = Completer<List<ProfileWallpaperPack>>();
    final port = FakeWallpaperPacks()..catalog = [_new];
    port.readPacks = () =>
        port.packReads == 1 ? first.future : Future.value(port.catalog);
    addTearDown(port.events.close);
    await tester.pumpWidget(_app(port));
    await tester.pump(); // localizations first, then the list
    port.events.add(null);
    port.events.add(null);
    await tester.pump();
    expect(port.packReads, 1);
    first.complete([_old]);
    await tester.pumpAndSettle();
    expect(port.packReads, 2);
    expect(_pack('new'), findsOneWidget);
    expect(_pack('old'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('reloads serialize and discard a superseded reply', (
    tester,
  ) async {
    final port = FakeWallpaperPacks()..catalog = [_old];
    addTearDown(port.events.close);
    await tester.pumpWidget(_app(port));
    await tester.pumpAndSettle();
    final held = Completer<List<ProfileWallpaperPack>>();
    port.readPacks = () =>
        port.packReads == 2 ? held.future : Future.value([_new]);
    port.events.add(null);
    await tester.pump();
    for (var i = 0; i < 5; i++) {
      port.events.add(null);
    }
    await tester.pump();
    expect(port.packReads, 2, reason: 'only one read can be in flight');
    held.complete([_old]);
    await tester.pumpAndSettle();
    expect(port.packReads, 3);
    expect(_pack('new'), findsOneWidget);
    expect(_pack('old'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('failed reload retries at a bounded rate without another event', (
    tester,
  ) async {
    final port = FakeWallpaperPacks()..catalog = [_old];
    addTearDown(port.events.close);
    await tester.pumpWidget(_app(port));
    await tester.pumpAndSettle();
    port.packsError = StateError('transient');
    port.events.add(null);
    await tester.pumpAndSettle();
    expect(port.packReads, 2);
    expect(_pack('old'), findsOneWidget);
    port.events.add(null);
    await tester.pump(const Duration(seconds: 2));
    expect(port.packReads, 2);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(port.packReads, 3);
    port
      ..packsError = null
      ..catalog = [_new];
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(port.packReads, 4);
    expect(_pack('new'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
    expect(port.packReads, 4, reason: 'dispose cancels retries');
  });

  testWidgets('last withdrawal removes local choices and use actions', (
    tester,
  ) async {
    final port = FakeWallpaperPacks()..catalog = [_old];
    addTearDown(port.events.close);
    for (final id in ['w31', 'w121']) {
      port.statuses[id] = const WallpaperImageStatus(
        'local',
        localPath: 'verified.jpg',
        readyForUse: true,
      );
    }
    await tester.pumpWidget(_app(port, current: 'w31', selected: 'w121'));
    await tester.pumpAndSettle();
    port.catalog = [];
    port.events.add(null);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('profile-wallpaper-local-w31')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('profile-wallpaper-target-w121')),
      findsOneWidget,
    );
    port.statuses['w31'] = const WallpaperImageStatus(
      'withdrawn',
      localPath: 'verified.jpg',
      readyForUse: true,
    );
    port.statuses['w121'] = const WallpaperImageStatus(
      'local',
      localPath: 'verified.jpg',
    );
    port.events.add(null);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('profile-wallpaper-local-choices')),
      findsNothing,
    );
    expect(
      find.byKey(const Key('profile-wallpaper-target-w121')),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
