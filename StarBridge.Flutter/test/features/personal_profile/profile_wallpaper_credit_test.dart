import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/legal/cig_fankit_notice.dart';
import 'package:starbridge_flutter/features/personal_profile/in_memory_personal_profile_adapter.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_module.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_page.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_wallpaper_catalog.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_credit.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_decoration.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_download_backdrop.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_packs.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_picker.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import 'profile_wallpaper_packs_test.dart'
    show createWallpaperFile, FakeWallpaperPacks, wallpaperProfileSnapshot;

const _officialId = 'w180';
const _fanKitId = 'formation-flight';
const _creditText = '© CIG · RSI 官网';
const _fixture = 'test/features/personal_profile/fixtures/wallpapers/w180.jpg';

Widget _app(Widget child) => scopedApp(child, InteractionSuite.values.first);

Future<void> _pumpUntilFound(WidgetTester tester, Finder finder) async {
  for (var frame = 0; frame < 40 && finder.evaluate().isEmpty; frame++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  expect(finder, findsOneWidget);
}

void main() {
  test('credit uses the attribution of the wallpaper actually drawn', () {
    expect(showsWallpaperCredit(_officialId), isTrue);
    expect(showsWallpaperCredit('w54'), isTrue);
    expect(showsWallpaperCredit(_fanKitId), isFalse);
    expect(
      showsWallpaperCredit(PersonalProfileWallpaperCatalog.pageDefaultId),
      isFalse,
    );
    expect(showsWallpaperCredit(_officialId, fallbackDrawn: true), isFalse);
    expect(
      showsWallpaperCredit(PersonalProfileWallpaperCatalog.noneId),
      isFalse,
    );
  });

  testWidgets('thumbnail credits official pictures while selected or hovered', (
    tester,
  ) async {
    Future<void> show({required bool selected, String id = _officialId}) async {
      await tester.pumpWidget(
        _app(
          SizedBox(
            width: 154,
            height: 87,
            child: ProfileWallpaperCreditThumbnail(
              id: id,
              selected: selected,
              child: const ColoredBox(color: Colors.black),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final text = find.text(_creditText);
    await show(selected: true);
    expect(text, findsOneWidget);
    await show(selected: false);
    expect(text, findsNothing);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    final thumbnail = find.byType(ProfileWallpaperCreditThumbnail);
    await mouse.moveTo(tester.getCenter(thumbnail));
    await tester.pump();
    expect(text, findsOneWidget);

    await show(selected: true, id: _fanKitId);
    expect(text, findsNothing);
    await show(selected: false);
    expect(text, findsOneWidget);
    await mouse.moveTo(Offset.zero);
    await tester.pump();
    expect(text, findsNothing);
  });

  testWidgets('clearance is reserved only when the visible credit needs it', (
    tester,
  ) async {
    const contentKey = Key('clearance-content');
    Future<double> contentHeight(double width, {required bool shown}) async {
      await tester.pumpWidget(
        _app(
          SizedBox(
            width: width,
            height: 100,
            child: ProfileWallpaperCreditClearance(
              shown: shown,
              contentMaxWidth: 300,
              child: const SizedBox.expand(key: contentKey),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return tester.getSize(find.byKey(contentKey)).height;
    }

    expect(
      await contentHeight(400, shown: true),
      100 - ProfileWallpaperCreditClearance.stripHeight,
    );
    expect(await contentHeight(700, shown: true), 100);
    expect(await contentHeight(400, shown: false), 100);
  });

  for (final visitor in [false, true]) {
    testWidgets('profile credit follows the wallpaper for visitor=$visitor', (
      tester,
    ) async {
      final fixture = createWallpaperFile();
      final module = createPersonalProfileModule(
        InMemoryPersonalProfileAdapter(initial: wallpaperProfileSnapshot),
      );
      addTearDown(module.dispose);
      unawaited(module.initialize());

      final pending = Completer<WallpaperImageStatus>();
      Future<void> show(WallpaperImageLookup lookup) async {
        await tester.pumpWidget(
          _app(
            PersonalProfilePage(
              module: module,
              isVisitor: visitor,
              wallpaperLookup: lookup,
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      final credit = find.byKey(const Key('profile-wallpaper-credit'));
      final fallback = find.byKey(const Key('profile-wallpaper-fallback'));
      await show((_) => pending.future);
      expect(credit, findsNothing);

      pending.complete(
        WallpaperImageStatus('local', localPath: fixture),
      );
      await _pumpUntilFound(tester, credit);
      await tester.pumpAndSettle();
      expect(find.text(_creditText), findsOneWidget);
      final stack = tester.getRect(
        find.byKey(const Key('profile-page-wallpaper-stack')),
      );
      expect(
        tester.getRect(credit).bottomRight,
        stack.bottomRight - const Offset(18, 8),
      );
      expect(
        tester.getRect(find.byType(SingleChildScrollView).first).bottom,
        lessThanOrEqualTo(tester.getRect(credit).top),
      );

      await show(
        (_) async => WallpaperImageStatus(
          'withdrawn',
          localPath: fixture,
          thumbnailPath: fixture,
        ),
      );
      expect(fallback, findsOneWidget);
      expect(credit, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('an undecodable backdrop never reports credit', (tester) async {
    final reports = <bool>[];
    const invalidImage =
        'test/features/personal_profile/fixtures/wallpapers/manifest-snapshot.json';
    await tester.pumpWidget(
      _app(
        DownloadableProfileBackdrop(
          id: _officialId,
          visitor: false,
          lookup: (_) async => const WallpaperImageStatus(
            'local',
            localPath: invalidImage,
          ),
          onCredit: reports.add,
        ),
      ),
    );
    await tester.pump();
    expect(reports, [false]);

    await _pumpUntilFound(
      tester,
      find.byKey(const Key('profile-wallpaper-fallback')),
    );
    expect(reports, [false]);
    expect(find.byKey(const Key('profile-wallpaper-local')), findsNothing);
  });

  testWidgets('an open picker drops a withdrawn picture on port change', (
    tester,
  ) async {
    final port = FakeWallpaperPacks()
      ..catalog = [
        const ProfileWallpaperPack('p01', 'Free', [_officialId, 'w54']),
      ];
    addTearDown(port.events.close);
    await tester.pumpWidget(
      _app(
        ProfileWallpaperScope(
          port: port,
          child: const ProfileWallpaperPickerDialog(
            selectedId: _officialId,
            currentId: _officialId,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final withdrawn = find.byKey(const Key('profile-wallpaper-choice-w54'));
    expect(withdrawn, findsOneWidget);

    port.catalog = [
      const ProfileWallpaperPack('p01', 'Free', [_officialId]),
    ];
    port.events.add(null);
    await tester.pumpAndSettle();
    expect(withdrawn, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('port change withdraws the open backdrop and picker thumbnail', (
    tester,
  ) async {
    final fixture = createWallpaperFile();
    final port = FakeWallpaperPacks()
      ..statuses[_officialId] = WallpaperImageStatus(
        'local',
        localPath: fixture,
        thumbnailPath: fixture,
      );
    addTearDown(port.events.close);
    final reports = <bool>[];
    await tester.pumpWidget(
      _app(
        ProfileWallpaperScope(
          port: port,
          child: Column(
            children: [
              Expanded(
                child: DownloadableProfileBackdrop(
                  id: _officialId,
                  visitor: false,
                  onCredit: reports.add,
                ),
              ),
              const SizedBox(
                width: 154,
                height: 87,
                child: WallpaperPickerThumbnail(id: _officialId, selected: true),
              ),
            ],
          ),
        ),
      ),
    );
    final credit = find.text(_creditText);
    final backdrop = find.byKey(const Key('profile-wallpaper-local'));
    await _pumpUntilFound(tester, credit);
    await _pumpUntilFound(
      tester,
      find.descendant(
        of: backdrop,
        matching: find.byWidgetPredicate((w) => w is RawImage && w.image != null),
      ),
    );
    expect(reports, [false, true]);

    final stale = Completer<WallpaperImageStatus>();
    port.pending[_officialId] = stale.future;
    port.events.add(null);
    await tester.pump();
    expect(credit, findsOneWidget, reason: 'pending re-read keeps verified credit');
    expect(find.byType(ProfileWallpaperCreditThumbnail), findsOneWidget);
    port
      ..pending.remove(_officialId)
      ..statuses[_officialId] = WallpaperImageStatus(
        'withdrawn',
        localPath: fixture,
        thumbnailPath: fixture,
      );
    port.events.add(null);
    await tester.pumpAndSettle();
    stale.complete(
      WallpaperImageStatus('local', thumbnailPath: fixture),
    );
    await tester.pumpAndSettle();
    expect(credit, findsNothing);
    expect(backdrop, findsNothing);
    expect(find.byKey(const Key('profile-wallpaper-fallback')), findsOneWidget);
    expect(reports, [false, true, false]);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final (hasPacks, width) in [(true, 700.0), (false, 700.0), (false, 360.0)]) {
    testWidgets('picker shows ownership with packs=$hasPacks at width=$width', (
      tester,
    ) async {
      final port = FakeWallpaperPacks();
      addTearDown(port.events.close);
      if (hasPacks) {
        port
          ..owned = const ProfileWallpaperUnlocks({_officialId})
          ..catalog = [
            const ProfileWallpaperPack('p01', 'Free', [_officialId]),
          ]
          ..statuses[_officialId] = const WallpaperImageStatus(
            'withdrawn',
            thumbnailPath: _fixture,
          );
      }
      await tester.binding.setSurfaceSize(Size(width, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        _app(
          ProfileWallpaperScope(
            port: port,
            child: const ProfileWallpaperPickerDialog(
              selectedId: _officialId,
              currentId: _officialId,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final footer = find.byKey(const Key('profile-wallpaper-disclaimer'));
      if (hasPacks) {
        expect(
          find.byKey(const Key('profile-wallpaper-choice-w180')),
          findsOneWidget,
        );
        expect(find.text(_creditText), findsNothing);
      }
      expect(find.byType(ProfileWallpaperOwnershipLine), findsOneWidget);
      expect(footer, findsOneWidget);
      final notice = find.descendant(
        of: footer,
        matching: find.byType(CigFankitNoticeButton),
      );
      final ownership = find.descendant(
        of: footer,
        matching: find.textContaining('Cloud Imperium Rights'),
      );
      expect(notice, findsOneWidget);
      expect(ownership, findsOneWidget);
      if (width < ProfileWallpaperOwnershipLine.rowWidthNeeded) {
        expect(
          tester.getTopLeft(notice).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(ownership).dy),
        );
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
