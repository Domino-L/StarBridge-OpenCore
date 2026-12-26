import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_visor_switch_notice.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_models.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_module.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_page.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_port.dart';

import '../friends/social_layout_test.dart' show app, size, loadFonts, capture;
import 'overlay_appearance_preview_page_test.dart' show Workspace;

// The one-time lines on the overlay settings page. The 0.7.3 upgrade line is gone since 0.7.5.1 (D87).
final class _Port implements OverlayWorkspacePort, OverlayVisorNoticePort {
  _Port({this.nightShadow = false});
  final _base = Workspace();
  bool nightShadow;
  int nightShadowDismissals = 0;
  void Function()? onDismiss;

  @override
  Future<OverlayWorkspaceSnapshot> read() async {
    final s = _base.snapshot;
    return OverlayWorkspaceSnapshot.available(
      revision: s.revision!,
      storageState: s.storageState!,
      activePresetId: s.activePresetId!,
      renderMode: s.renderMode!,
      appearances: s.appearances,
      hotkey: s.hotkey!,
      settings: s.settings!,
      layout: s.layout,
      presets: s.presets,
      appearanceOptionsEnabled: s.appearanceOptionsEnabled,
      appearanceConfigurations: s.appearanceConfigurations,
      appearanceOptions: s.appearanceOptions,
      nightShadowNotice: nightShadow,
    );
  }

  int failNightShadowDismissals = 0;

  @override
  Future<void> dismissNightShadowNotice() async {
    if (failNightShadowDismissals > 0) {
      failNightShadowDismissals--;
      throw StateError('host unavailable');
    }
    onDismiss?.call();
    nightShadowDismissals++;
    nightShadow = false;
  }

  @override
  Future<OverlayWorkspaceWriteResult> apply(
    OverlayWorkspaceMutation mutation, {
    required int expectedRevision,
  }) => _base.apply(mutation, expectedRevision: expectedRevision);

  @override
  Future<OverlayRuntimeSnapshot> executeRuntime(
    OverlayRuntimeAction action, {
    required String language,
    OverlayWorkspaceRuntimeDraft? draft,
  }) => _base.executeRuntime(action, language: language, draft: draft);

  @override
  Future<void> close() async {}
}

void main() {
  for (final save in [true, false]) {
    final after = save ? 'saving' : 'discarding';
    test('with unsaved edits the close waits for $after', () async {
      final port = _Port(nightShadow: true);
      final module = OverlayWorkspaceModule(port);
      await module.initialize();
      var idleAtConfirm = true;
      port.onDismiss = () => idleAtConfirm =
          !module.projection.value.dirty && !module.projection.value.busy;
      final notice =
          module.projection.value.settings!.values['showNotice'] == true;
      module.updateSetting('showNotice', !notice);
      expect(module.projection.value.dirty, isTrue);
      module.visorNotice.closeNightShadow();
      await Future<void>.delayed(Duration.zero);
      expect(module.visorNotice.nightShadowVisible.value, isFalse);
      if (save) {
        expect(await module.save(), isTrue);
      } else {
        module.discardChanges();
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(
        port.nightShadowDismissals,
        1,
        reason: 'the confirmation is not lost',
      );
      expect(idleAtConfirm, isTrue, reason: 'never races a pending save');
      module.dispose();

      final later = OverlayWorkspaceModule(port);
      await later.initialize();
      expect(
        later.visorNotice.nightShadowVisible.value,
        isFalse,
        reason: 'not again',
      );
      later.dispose();
    });
  }

  testWidgets('no line without a notice; the upgrade line never comes back', (
    tester,
  ) async {
    await tester.runAsync(loadFonts);
    size(tester, const Size(1440, 900));
    final port = _Port();
    final module = OverlayWorkspaceModule(port);
    await module.initialize();
    await tester.pumpWidget(app(OverlayWorkspacePage(module: module)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('overlay-settings-dock')), findsOneWidget);
    expect(find.textContaining('设置已恢复默认'), findsNothing);
    expect(find.byKey(const Key('overlay-nightshade-notice')), findsNothing);
    expect(port.nightShadowDismissals, 0);
    await tester.pumpWidget(const SizedBox());
    module.dispose();
  });

  // 0.7.4 W5 (effects spec 12): the earlier 夜影 users see "夜影已更新为新样式" once.
  test('the 夜影 line: a read shows it, closing tells the Host once', () async {
    final port = _Port(nightShadow: true);
    final first = OverlayWorkspaceModule(port);
    await first.initialize();
    await Future<void>.delayed(Duration.zero);
    expect(first.visorNotice.nightShadowVisible.value, isTrue);
    expect(port.nightShadowDismissals, 0, reason: 'a read must not write');
    first.visorNotice.closeNightShadow();
    await Future<void>.delayed(Duration.zero);
    expect(first.visorNotice.nightShadowVisible.value, isFalse);
    expect(port.nightShadowDismissals, 1);
    first.dispose();

    final later = OverlayWorkspaceModule(port);
    await later.initialize();
    expect(later.visorNotice.nightShadowVisible.value, isFalse);
    later.visorNotice.closeNightShadow();
    await Future<void>.delayed(Duration.zero);
    expect(port.nightShadowDismissals, 1, reason: 'nothing to close');
    later.dispose();
  });

  test('R1 P2: a failed close of the 夜影 line is told again later', () async {
    final port = _Port(nightShadow: true)..failNightShadowDismissals = 1;
    final module = OverlayWorkspaceModule(port);
    await module.initialize();
    module.visorNotice.closeNightShadow();
    await Future<void>.delayed(Duration.zero);
    expect(port.nightShadowDismissals, 0, reason: 'the first try failed');
    final notice =
        module.projection.value.settings!.values['showNotice'] == true;
    module.updateSetting('showNotice', !notice);
    module.discardChanges();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(port.nightShadowDismissals, 1, reason: 'told again when idle');
    module.dispose();
  });

  testWidgets('the 夜影 line links to the appearance center, which ends it', (
    tester,
  ) async {
    await tester.runAsync(loadFonts);
    size(tester, const Size(1440, 900));
    final port = _Port(nightShadow: true);
    final module = OverlayWorkspaceModule(port);
    await module.initialize();
    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: app(OverlayWorkspacePage(module: module)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('overlay-nightshade-notice')), findsOneWidget);
    expect(find.text('夜影已更新为新样式。想换回面罩投影，可以在外观中心切换。'), findsOneWidget);
    await capture(tester, key, 'overlay-nightshade-notice');
    await tester.tap(find.byKey(const Key('overlay-nightshade-notice-open')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('overlay-appearance-center')), findsOneWidget);
    expect(port.nightShadowDismissals, 1);
    await tester.pumpWidget(const SizedBox());
    module.dispose();
  });
}
