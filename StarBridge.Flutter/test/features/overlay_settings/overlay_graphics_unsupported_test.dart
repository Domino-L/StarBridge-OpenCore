import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences_projection.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/tray/tray_application_binding.dart';
import 'package:starbridge_flutter/app/tray/tray_quick_panel.dart';
import 'package:starbridge_flutter/app/tray/tray_surface_snapshot.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_tooltip.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_settings_models.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_settings_module.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_settings_port.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_editor_state.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_fullscreen.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_models.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_module.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_port.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_runtime_card.dart';

import '../../app/tray_quick_panel_test.dart' as tray;
import '../../app/tray_surface_test.dart' show native;
import '../friends/social_layout_test.dart' show app, size;
import 'overlay_appearance_preview_page_test.dart' show Workspace;

const trayGraphicsReason = {
  'zh-CN': '显卡不支持游戏内浮层',
  'zh-TW': '顯示卡不支援遊戲內浮層',
  'en': 'Graphics card not supported',
};
const graphicsReasonKey = 'overlay.runtime.graphicsUnsupportedDescription';
OverlayRuntimeSnapshot graphicsRuntime({
  String state = 'failed',
  String code = 'overlay.graphics_unsupported',
}) => OverlayRuntimeSnapshot(
  windowState: state,
  isVisible: state == 'open',
  appliedRevision: 1,
  hotkeyState: 'unavailable',
  followGameState: 'waitingForGame',
  requestedSkin: 'Default',
  effectiveSkin: 'Default',
  usedFallbackSkin: false,
  failureCode: code,
  retryable: code != 'overlay.graphics_unsupported',
);

// Reuse the existing public workspace fake for settings, layout and mutations.
// Only runtime responses need a graphics-failure variant.
class GraphicsRuntimePort implements OverlayWorkspacePort {
  final fixture = Workspace();
  OverlayRuntimeSnapshot runtime = graphicsRuntime();
  final actions = <OverlayRuntimeAction>[];
  Completer<OverlayRuntimeSnapshot>? pendingRead;
  @override
  Future<OverlayWorkspaceSnapshot> read() => fixture.read();
  @override
  Future<OverlayWorkspaceWriteResult> apply(
    OverlayWorkspaceMutation mutation, {
    required int expectedRevision,
  }) => fixture.apply(mutation, expectedRevision: expectedRevision);
  @override
  Future<OverlayRuntimeSnapshot> executeRuntime(
    OverlayRuntimeAction action, {
    required String language,
    OverlayWorkspaceRuntimeDraft? draft,
  }) async {
    actions.add(action);
    if (action == OverlayRuntimeAction.getState && pendingRead != null) {
      return pendingRead!.future;
    }
    return runtime;
  }
  @override
  Future<void> close() => fixture.close();
}

StarBridgeActionButton runtimeButton(WidgetTester tester, String key) =>
    tester.widget<StarBridgeActionButton>(find.byWidgetPredicate(
      (w) => w is StarBridgeActionButton &&
          (w.key == Key(key) || w.controlKey == Key(key)),
    ));

void main() {
  // Same real fonts as tray_quick_panel_test.dart: the default test font is wider
  // than Source Sans and overflows the narrow tray in English.
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final font in {
      'Source Sans 3': 'assets/fonts/SourceSans3VF-Upright.ttf',
      'Saira': 'assets/fonts/Saira-VF.ttf',
      'Rajdhani': 'assets/fonts/Rajdhani-SemiBold.ttf',
      'Source Han Sans CN': 'assets/fonts/SourceHanSansCN-VF.ttf',
      'Source Code Pro': 'assets/fonts/SourceCodeVF-Upright.ttf',
    }.entries) {
      await (FontLoader(font.key)..addFont(rootBundle.load(font.value))).load();
    }
  });
  test('graphics unsupported requires both failed state and exact code', () {
    expect(graphicsRuntime().graphicsUnsupported, true);
    expect(graphicsRuntime(state: 'closed').graphicsUnsupported, false);
    expect(graphicsRuntime(code: 'overlay.runtime_open_failed')
        .graphicsUnsupported, false);
  });

  for (final compact in [false, true]) {
    testWidgets('unsupported card disables action (compact=$compact)', (tester) async {
      size(tester, const Size(1600, 1000));
      final port = GraphicsRuntimePort();
      final module = OverlayWorkspaceModule(port);
      addTearDown(module.dispose);
      await module.initialize();
      var calls = 0;
      await tester.pumpWidget(app(OverlayWorkspaceRuntimeCard(
        projection: module.projection.value,
        compact: compact,
        onAction: () => calls++,
      )));
      await tester.pumpAndSettle();
      final strings = AppStrings.resolve(const Locale('zh', 'CN'));
      expect(find.text(strings.text('overlay.runtime.graphicsUnsupported')), findsOneWidget);
      if (!compact) {
        expect(find.text(strings.text(graphicsReasonKey)), findsOneWidget);
      } else {
        expect(tester.widget<StarBridgeTooltip>(find.ancestor(
          of: find.text(strings.text('overlay.runtime.graphicsUnsupported')),
          matching: find.byType(StarBridgeTooltip),
        ).first).message, contains(strings.text(graphicsReasonKey)));
      }
      expect(runtimeButton(tester, 'overlay-runtime-action').onActivate, isNull);
      await tester.tap(find.byKey(const Key('overlay-runtime-action')));
      await tester.pump();
      expect(calls, 0);
    });
  }

  testWidgets('normal open failure still offers enabled Retry', (tester) async {
    size(tester, const Size(1600, 1000));
    final port = GraphicsRuntimePort()
      ..runtime = graphicsRuntime(code: 'overlay.runtime_open_failed');
    final module = OverlayWorkspaceModule(port);
    addTearDown(module.dispose);
    await module.initialize();
    var calls = 0;
    await tester.pumpWidget(app(OverlayWorkspaceRuntimeCard(
      projection: module.projection.value,
      onAction: () => calls++,
    )));
    await tester.pumpAndSettle();
    final strings = AppStrings.resolve(const Locale('zh', 'CN'));
    expect(find.text(strings.text('overlay.runtime.retryAction')), findsOneWidget);
    expect(runtimeButton(tester, 'overlay-runtime-action').onActivate, isNotNull);
    await tester.tap(find.byKey(const Key('overlay-runtime-action')));
    await tester.pumpAndSettle();
    expect(calls, 1);
  });

  testWidgets('fullscreen disables runtime action and shows graphics reason', (tester) async {
    size(tester, const Size(1800, 1200));
    final port = GraphicsRuntimePort();
    final module = OverlayWorkspaceModule(port);
    final editor = OverlayWorkspaceEditorState()..selectedKey = 'Notice';
    addTearDown(module.dispose);
    addTearDown(editor.dispose);
    await module.initialize();
    final baseline = List.of(port.actions);
    await tester.pumpWidget(app(OverlayWorkspaceFullscreenEditor(
      module: module, editor: editor,
    )));
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.resolve(const Locale('zh', 'CN'))
        .text(graphicsReasonKey)), findsOneWidget);
    expect(runtimeButton(tester, 'overlay-fullscreen-runtime-action').onActivate, isNull);
    expect(port.actions, baseline);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final locale in [const Locale('zh', 'CN'), const Locale('zh', 'TW'), const Locale('en')]) {
    testWidgets('tray switch disabled with matching card reason in $locale', (tester) async {
      // Real tray surface size (tray_quick_panel_test.dart narrow tray).
      tester.view.physicalSize = const Size(360, 540);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var calls = 0;
      const state = TrayQuickPanelState(
        overlay: TrayOverlayState.graphicsUnsupported,
      );
      // Round-trip through the real auxiliary-surface wire, too.
      final snapshot = TraySurfaceSnapshot.parse(
        const TraySurfaceSnapshot(scope: 1, state: state).toMap(),
      );
      await tester.pumpWidget(tray.app(TrayQuickPanel(
        state: snapshot.state,
        onDismiss: () {},
        onToggleOverlay: () async { calls++; },
        onOpen: () async {},
      ), locale: locale));
      await tester.pumpAndSettle();
      expect(tray.overlaySwitch(tester).onChanged, isNull);
      // The tray row is narrow: it uses its own short reason (tray_quick_panel_copy.dart).
      expect(find.text(trayGraphicsReason[locale.toLanguageTag()]!), findsOneWidget);
      await tester.tap(find.text(tray.overlaySwitch(tester).label));
      await tester.pump();
      expect(calls, 0);
    });
  }

  testWidgets('tray binding blocks native toggle without runtime execution', (tester) async {
    const channel = MethodChannel('starbridge/tray-primary');
    final snapshots = <Map<Object?, Object?>>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'configure') {
        snapshots.add(Map<Object?, Object?>.from(call.arguments as Map));
      }
      return null;
    });
    final preferences = ValueNotifier(AppPreferencesProjection(
      effective: AppPreferences.defaults,
      confirmed: null, revision: null, phase: AppPreferencesPhase.ready,
      operation: AppPreferencesOperation.idle, source: null, failure: null,
    ));
    final chrome = InMemoryShellChrome(initial: InMemoryShellChrome.connectedProjection);
    final port = GraphicsRuntimePort();
    final overlay = OverlaySettingsModule(_UnavailableSettings(), workspacePort: port);
    await overlay.workspace!.initialize();
    final binding = TrayApplicationBinding(
      preferences: preferences, chrome: chrome.projection, overlay: overlay,
      openOverlaySettings: () async {},
    );
    await tester.pumpAndSettle();
    final wire = snapshots.last;
    expect(wire['overlay'], 'graphicsUnsupported');
    expect(wire['canToggleOverlay'], false);
    final baseline = List.of(port.actions);
    await expectLater(native(tester.binding, channel.name, 'action', {
      'scope': wire['scope'], 'action': 'toggleOverlay',
    }), throwsA(isA<PlatformException>()));
    expect(port.actions, baseline);
    expect(port.actions, isNot(contains(OverlayRuntimeAction.retry)));
    binding.dispose();
    overlay.dispose();
    preferences.dispose();
    await tester.pump();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });
}

class _UnavailableSettings implements OverlaySettingsPort {
  @override
  Future<OverlaySettingsSnapshot> read() async => const OverlaySettingsSnapshot.unavailable();
  @override
  Future<OverlaySettingsWriteResult> update(
    OverlaySettingsValue settings, {required int expectedRevision}
  ) async => const OverlaySettingsWriteResult.failed(OverlaySettingsFailure.hostUnavailable);
  @override
  Future<void> close() async {}
}
