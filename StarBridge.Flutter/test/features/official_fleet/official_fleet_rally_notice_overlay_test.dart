import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/starbridge_shell.dart';
import 'package:starbridge_flutter/app/shell/widgets/shell_workspace_frame.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/features/official_fleet/in_memory_official_fleet_adapter.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_models.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_page.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_rally_notice_surface.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_rally.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

import '../../_support/visual_output_dir.dart';
import '../friends/social_layout_test.dart' show loadFonts;

const _source = 'officialFleet:61';
final _now = DateTime.utc(2026, 11, 23, 12);
final _notice = find.byKey(const ValueKey('official-fleet-rally-notice'));
final _later = find.byKey(const ValueKey('official-fleet-rally-notice-later'));
final _workspace = find.byType(ShellWorkspaceNavigator);

void main() {
  setUpAll(loadFonts);

  for (final appearance in [AppearanceMode.dark, AppearanceMode.light]) {
    testWidgets('rally floats over the fleet workspace in ${appearance.name}', (
      tester,
    ) async {
      final fixture = await _mount(tester, appearance);
      try {
        final before = tester.getRect(_workspace);
        final outside = [
          Offset(before.left + 4, before.top + 20),
          Offset(before.center.dx, before.top - 12),
        ];
        final hitBefore = outside
            .map((point) => tester.hitTestOnBinding(point).path.first.target)
            .toList();
        expect(_notice, findsNothing);
        await fixture.capture(tester, 'before');

        await fixture.publish(tester, 'a');
        final visible = tester.getRect(_notice);
        expect(visible.top, before.top);
        expect(visible.center.dx, before.center.dx);
        expect(visible.size, const Size(1380, 64));
        expect(tester.getRect(_workspace), before);
        expect(
          outside.map(
            (point) => tester.hitTestOnBinding(point).path.first.target,
          ),
          orderedEquals(hitBefore),
        );
        await fixture.capture(tester, 'visible');

        await tester.tap(_later);
        await tester.pumpAndSettle();
        expect(_notice, findsNothing);
        expect(tester.getRect(_workspace), before);
        await fixture.capture(tester, 'dismissed');

        await fixture.publish(tester, 'a');
        expect(_notice, findsNothing);
        await fixture.publish(tester, 'b');
        expect(_notice, findsOneWidget);
        expect(tester.getRect(_workspace), before);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });
  }

  testWidgets('system reduced motion leaves the notice static', (tester) async {
    tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(
      tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );
    final fixture = await _mount(tester, AppearanceMode.light);
    try {
      await fixture.publish(tester, 'a');
      await tester.pumpAndSettle();
      expect(_notice, findsOneWidget);
      expect(tester.binding.transientCallbackCount, 0);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('the sweep stops on focus loss and while the window is hidden', (
    tester,
  ) async {
    final fixture = await _mount(tester, AppearanceMode.dark);
    try {
      await fixture.publish(tester, 'a', minutes: 5);
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      await _lifecycle(tester, 'inactive');
      expect(tester.binding.transientCallbackCount, 0);
      await _lifecycle(tester, 'hidden');
      expect(tester.binding.transientCallbackCount, 0);
      await _lifecycle(tester, 'inactive');
      expect(tester.binding.transientCallbackCount, 0);

      await _lifecycle(tester, 'resumed');
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      expect(_notice, findsOneWidget);
    } finally {
      await _lifecycle(tester, 'resumed');
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  // R1: the five-minute pace and the expiry follow local time without any
  // controller notification (for example while rally reads keep failing).
  testWidgets(
    'local time switches the pace at five minutes and ends the notice',
    (tester) async {
      var clock = _now;
      final fixture = await _mount(
        tester,
        AppearanceMode.dark,
        now: () => clock,
      );
      try {
        await fixture.publish(tester, 'a', minutes: 6);
        bool urgent() => tester
            .widget<OfficialFleetRallyNoticeSurface>(
              find.byType(OfficialFleetRallyNoticeSurface),
            )
            .urgent;
        expect(urgent(), isFalse);

        clock = clock.add(const Duration(seconds: 61));
        await tester.pump(const Duration(seconds: 61));
        expect(_notice, findsOneWidget);
        expect(urgent(), isTrue);

        clock = _now.add(const Duration(minutes: 6, seconds: 1));
        await tester.pump(const Duration(minutes: 5));
        await tester.pump();
        expect(_notice, findsNothing);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );
}

Future<void> _lifecycle(WidgetTester tester, String state) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/lifecycle',
    const StringCodec().encodeMessage('AppLifecycleState.$state'),
    (_) {},
  );
  await tester.pump();
}

Future<_Fixture> _mount(
  WidgetTester tester,
  AppearanceMode appearance, {
  DateTime Function()? now,
}) async {
  tester.view.physicalSize = const Size(2560, 1392);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await _lifecycle(tester, 'resumed');
  final port = _RallyPort();
  final rally = OfficialFleetRallyController(port, now: now ?? () => _now);
  final composition = AppComposition.forTest(
    windowChrome: InMemoryWindowChrome(),
    shellChrome: InMemoryShellChrome(
      initial: InMemoryShellChrome.connectedProjection,
    ),
    accountPort: InMemoryAccountAdapter.forReview(AccountReviewState.signedIn),
    preferences: InMemoryAppPreferences(
      initial: AppPreferences.defaults.copyWith(
        appearanceMode: appearance,
        interactionStyle: InteractionStyle.standard,
      ),
    ),
    officialFleetPort: InMemoryOfficialFleetAdapter(
      initial: OfficialFleetSnapshot.available(
        fleet: const OfficialFleetSummary(
          sourceRef: _source,
          sid: 'FIXTURE074',
          name: '合成主舰队',
          officialRankName: 'Member',
          officialRankValue: 0,
        ),
        freshness: OfficialFleetFreshness.live,
        observedAtUtc: _now,
      ),
    ),
    officialFleetRally: rally,
  );
  final boundary = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: boundary,
      child: StarBridgeApp(
        composition: composition,
        canPresentIdentityPrompt: () => false,
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('/fleet')));
  await tester.pumpAndSettle();
  expect(find.byType(StarBridgeShell), findsOneWidget);
  expect(find.byType(OfficialFleetPage), findsOneWidget);
  expect(rally.sourceRef, _source);
  return _Fixture(port, rally, boundary, appearance);
}

class _Fixture {
  const _Fixture(this.port, this.rally, this.boundary, this.appearance);
  final _RallyPort port;
  final OfficialFleetRallyController rally;
  final GlobalKey boundary;
  final AppearanceMode appearance;

  Future<void> publish(
    WidgetTester tester,
    String id, {
    int minutes = 24,
  }) async {
    port.active = OfficialFleetRally(
      rallyId: id * 32,
      text: '请在新巴贝奇集合，准备出发。',
      minutes: minutes,
      startedAt: _now,
      expiresAt: _now.add(Duration(minutes: minutes)),
      state: 'active',
      coming: 1,
      cannot: 0,
      pending: 4,
    );
    await rally.refresh();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 520));
    await tester.pump(const Duration(milliseconds: 700));
  }

  Future<void> capture(WidgetTester tester, String phase) async {
    final root = Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'];
    if (root == null || root.isEmpty) return;
    await tester.runAsync(() async {
      final directory = Directory(
        visualOutputDir('cx-074-rally-notice-overlay'),
      );
      await directory.create(recursive: true);
      final render =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await render.toImage();
      try {
        final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        await File('${directory.path}/${appearance.name}-$phase.png')
            .writeAsBytes(bytes.buffer.asUint8List());
      } finally {
        image.dispose();
      }
    });
  }
}

class _RallyPort implements OfficialFleetRallyPort {
  OfficialFleetRally? active;

  @override
  bool get available => true;

  @override
  Future<OfficialFleetRallySnapshot> read(
    String sourceRef, {
    required bool online,
  }) async => OfficialFleetRallySnapshot(onlineCount: 5, rally: active);

  @override
  Future<OfficialFleetRallyEligibility> eligibility(String sourceRef) async =>
      OfficialFleetRallyEligibility.none;

  @override
  Future<OfficialFleetRallySnapshot> start(
    String sourceRef, {
    required String operationId,
    required String text,
    required int minutes,
  }) => throw UnimplementedError();

  @override
  Future<OfficialFleetRallySnapshot> respond(
    String sourceRef,
    String rallyId,
    OfficialFleetRallyAnswer answer,
  ) => throw UnimplementedError();

  @override
  Future<OfficialFleetRallySnapshot> end(String sourceRef, String rallyId) =>
      throw UnimplementedError();
}
