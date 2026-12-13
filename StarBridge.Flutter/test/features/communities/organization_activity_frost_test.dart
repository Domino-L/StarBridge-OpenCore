import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/surfaces/light_visual_text.dart';
import 'package:starbridge_flutter/features/common/organization_activity_frost.dart';
import 'package:starbridge_flutter/features/common/organization_activity_layout.dart';
import 'package:starbridge_flutter/features/common/organization_poll_view.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';

import '../../_support/organization_poll_fixture.dart';
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

import 'package:starbridge_flutter/features/common/organization_holo_art.dart';
import 'package:starbridge_flutter/shared/remote_image.dart';
import 'package:starbridge_flutter/shared/remote_image_disk_cache.dart';
import 'package:starbridge_flutter/shared/remote_image_loader.dart';

Uint8List _newPixel() => base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

class _Lease implements RemoteImageDiskLease {
  @override
  RemoteImageDiskSnapshot get snapshot => RemoteImageDiskSnapshot(
    bytes: _newPixel(),
    storedAt: DateTime.utc(2026),
    freshUntil: DateTime.utc(2026, 1, 2),
    maxAgeSeconds: 300,
    noCache: false,
    mustRevalidate: false,
  );
  @override
  Future<void> reject() async {}
  @override
  Future<void> close() async {}
  @override
  Future<void> store(RemoteImageDiskSnapshot value) async {
    fail('Cached variants must not be generated again');
  }
}

class _Cache implements RemoteImageDiskCache {
  final started = Completer<void>();
  final release = Completer<void>();
  final keys = <String>[];
  final kinds = <RemoteImageResourceKind>{};
  @override
  Future<RemoteImageDiskLease> open(
    String source, {
    required int maxBytes,
    required bool followRedirects,
    required RemoteImageResourceKind kind,
  }) async {
    // flutter_test's expect() refuses to run while runAsync or pump is
    // pending, and the product would swallow that error, so check afterwards.
    kinds.add(kind);
    keys.add(source);
    if (keys.length == 2) started.complete();
    await release.future;
    return _Lease();
  }
}

class _EmptyLease implements RemoteImageDiskLease {
  RemoteImageDiskSnapshot? stored;
  @override
  RemoteImageDiskSnapshot? get snapshot => stored;
  @override
  Future<void> reject() async {}
  @override
  Future<void> close() async {}
  @override
  Future<void> store(RemoteImageDiskSnapshot value) async => stored = value;
}

class _EmptyCache implements RemoteImageDiskCache {
  final leases = <String, _EmptyLease>{};
  final opened = <String>[];
  final started = Completer<void>();
  final release = Completer<void>();

  @override
  Future<RemoteImageDiskLease> open(
    String source, {
    required int maxBytes,
    required bool followRedirects,
    required RemoteImageResourceKind kind,
  }) async {
    opened.add(source);
    if (opened.length == 2) started.complete();
    await release.future;
    return leases.putIfAbsent(source, _EmptyLease.new);
  }
}

Widget _emptyDirectory(int _) => const SizedBox.shrink();

void main() {
  test(
    'the panel has three full-size shade gradients with the approved stops',
    () {
      expect(activityFrostShades, hasLength(3));
      expect(activityFrostShades.map((gradient) => gradient.stops), [
        [0, 460 / 1786, 760 / 1786],
        [0, 150 / 955],
        [700 / 955, 868 / 955, 880 / 955],
      ]);
    },
  );

  test('the plate uses the three-stop preview tint and lighter divider', () {
    final gradient = organizationActivityGlassGradient(const Size(1786, 955));
    expect(gradient.stops, [0, .35, 1]);
    expect(gradient.colors.map((color) => color.a), [.085, .03, .3]);
    expect(activityGlassShelfDividerColor.a, .2);
  });

  testWidgets('glass paints the highlighted top edge', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      scopedApp(
        const SizedBox(
          width: 1200,
          height: 700,
          child: OrganizationActivityLayout(
            title: '组织',
            art: null,
            clearStage: false,
            stage: SizedBox(),
            shelves: [],
            directory: _emptyDirectory,
          ),
        ),
        InteractionSuite.standard,
      ),
    );
    await tester.pump();
    final glass = find.byKey(const Key('activity-layout-wide'));
    expect(
      tester.renderObject(glass),
      paints..line(color: activityGlassTopColor),
    );
  });

  test(
    'poll and empty stage use full frost while quiet and clear stages do not',
    () {
      OrganizationActivityFrost frost({
        bool clear = false,
        bool half = false,
      }) => OrganizationActivityFrost(
        art: null,
        clearStage: clear,
        halfStage: half,
        stageClip: null,
      );
      expect(frost().usesFullStageFrost, isTrue);
      expect(frost(half: true).usesFullStageFrost, isFalse);
      expect(frost(clear: true).usesFullStageFrost, isFalse);
    },
  );

  testWidgets('only tied poll leaders expose the clear background', (
    tester,
  ) async {
    await tester.pumpWidget(
      scopedApp(
        Center(
          child: SizedBox(
            width: 550,
            child: OrganizationPollView(
              poll: samplePoll(count: 4, tie: true),
              now: DateTime.now(),
              shelf: true,
              leaderBackground: const ColoredBox(color: Colors.blue),
            ),
          ),
        ),
        InteractionSuite.standard,
      ),
    );
    await tester.pump();
    for (final i in [0, 1, 2]) {
      final tile = tester.widget<Container>(
        find.byKey(ValueKey('poll-option:option-$i')),
      );
      final border =
          (tile.foregroundDecoration! as BoxDecoration).border! as Border;
      expect(border.top.width, i < 2 ? 1.5 : 1);
      expect(
        find.byKey(ValueKey('poll-clear:option-$i')),
        i < 2 ? findsOneWidget : findsNothing,
      );
    }
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('tied stage bands expose the clear background without a frame', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1500, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      scopedApp(
        OrganizationActivityLayout(
          title: 'Fixture',
          art: null,
          clearStage: false,
          stageOwnsScroll: true,
          stage: OrganizationPollView(
            poll: samplePoll(count: 4, tie: true),
            now: DateTime.now(),
            leaderBackground: const ColoredBox(color: Colors.blue),
          ),
          shelves: const [],
          directory: (_) => const SizedBox(),
        ),
        InteractionSuite.standard,
      ),
    );
    // scopedApp builds its child on the next frame.
    await tester.pump();
    expect(find.byKey(const ValueKey('poll-clear:option-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('poll-clear:option-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('poll-clear:option-2')), findsNothing);
    final first = tester.getRect(
      find.byKey(const ValueKey('poll-clear:option-0')),
    );
    final second = tester.getRect(
      find.byKey(const ValueKey('poll-clear:option-1')),
    );
    expect(first.left, second.left);
    expect(first.right, greaterThan(second.right));
    final tile = tester.widget<Container>(
      find.byKey(const ValueKey('poll-option:option-0')),
    );
    expect((tile.foregroundDecoration! as BoxDecoration).border, isNull);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets(
    'backdrop prepares both variants from a miss and merges equal images',
    (tester) async {
      final pixel = _newPixel();
      final cache = _EmptyCache();
      final loader = RemoteImageLoader(diskCache: cache);
      await tester.pumpWidget(
        MaterialApp(
          home: RemoteImageScope(
            loader: loader,
            child: OrganizationActivityFrost.preload(
              art: OrganizationHoloArt.bytes(pixel),
              child: const Text('Workspace upper screen'),
            ),
          ),
        ),
      );
      expect(find.text('Workspace upper screen'), findsOneWidget);
      await _settle(tester, cache.started.future);
      // A different byte array has the same content and joins the first job.
      final copy = _newPixel();
      final concurrent = prepareOrganizationActivityFrost(copy, cache);
      // A hit in a separate cache waits for the copy's shared digest. Hold
      // the widget's job open until the concurrent caller has looked it up.
      final digestCache = _Cache()..release.complete();
      expect(
        await _settle(
          tester,
          prepareOrganizationActivityFrost(copy, digestCache),
        ),
        isNotNull,
      );
      expect(digestCache.kinds, {RemoteImageResourceKind.organization});
      cache.release.complete();
      final variants = await _settle(tester, concurrent);
      expect(variants, isNotNull);
      final images = variants!;
      expect(cache.opened, hasLength(2));
      expect(cache.leases.values.map((lease) => lease.stored?.bytes), [
        images.$1,
        images.$2,
      ]);
      expect(images.$1, isNot(orderedEquals(pixel)));
      expect(images.$2, isNot(orderedEquals(images.$1)));
      await tester.pumpWidget(const SizedBox.shrink());
      loader.dispose();
    },
  );

  testWidgets(
    'light visuals use 62 percent dimming before the two cached images',
    (tester) async {
      final pixel = _newPixel();
      final cache = _Cache();
      final loader = RemoteImageLoader(diskCache: cache);
      await tester.pumpWidget(
        MaterialApp(
          home: RemoteImageScope(
            loader: loader,
            child: LightVisualsFlag(
              light: true,
              child: OrganizationActivityFrost(
                art: OrganizationHoloArt.bytes(pixel),
                clearStage: false,
                stageClip: null,
                stackedStageEnd: 160,
              ),
            ),
          ),
        ),
      );
      final dim = find.byKey(const ValueKey('activity-dim-light'));
      expect(dim, findsNWidgets(2));
      expect(tester.widget<ColoredBox>(dim.first).color.a, closeTo(.62, .01));
      expect(find.byType(BackdropFilter), findsNothing);
      await _settle(tester, cache.started.future);
      final prepared = prepareOrganizationActivityFrost(pixel, cache);
      cache.release.complete();
      expect(await _settle(tester, prepared), isNotNull);
      await tester.pump();
      expect(cache.keys, [
        startsWith('activity-frost-v1:full:'),
        startsWith('activity-frost-v1:half:'),
      ]);
      expect(cache.kinds, {RemoteImageResourceKind.organization});
      expect(find.byType(Opacity), findsNWidgets(2));
      await tester.pumpWidget(const SizedBox.shrink());
      loader.dispose();
    },
  );
}

/// The widget starts its preparation during a pump, so its continuations run on
/// the test's fake clock while isolate and engine work completes in real time.
/// Alternate the two until [future] completes.
Future<T> _settle<T>(WidgetTester tester, Future<T> future) async {
  var done = false;
  late T value;
  Object? error;
  StackTrace? stack;
  future.then(
    (result) {
      value = result;
      done = true;
    },
    onError: (Object e, StackTrace s) {
      error = e;
      stack = s;
      done = true;
    },
  );
  for (var round = 0; round < 500 && !done; round++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  if (!done) fail('Frost preparation did not finish');
  if (error case final failure?) Error.throwWithStackTrace(failure, stack!);
  return value;
}
