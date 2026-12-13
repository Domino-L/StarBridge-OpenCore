import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_appearance_preview_page.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_models.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_module.dart';

import '../friends/social_layout_test.dart' show app, size;
import 'overlay_appearance_preview_page_test.dart'
    show Workspace, Preview, appearance;

// The actual module notifier -> page -> live session -> port chain. This
// deliberately checks delivery, not whether an installed Host admits a skin.
void main() {
  const changes = <String, Object>{
    'hologram': 'Below',
    'lightbox': 'Lettering',
    'lettering': '夜幕之声测试',
    'beatSource': 'Kick',
    'sensitivity': 'Low',
    'titleBeat': 'Shake',
    'audioSource': 'AllAudio',
  };
  for (final entry in changes.entries) {
    testWidgets('live preview immediately receives Nightfall ${entry.key}', (
      tester,
    ) async {
      size(tester, const Size(1280, 900));
      final storage = Workspace(
        appearances: [
          appearance('NightfallSignal').copyWith(isAvailable: true),
        ],
      );
      final module = OverlayWorkspaceModule(storage);
      final port = Preview();
      await module.initialize();
      await tester.pumpWidget(
        app(
          OverlayAppearancePreviewPage(
            module: module,
            port: port,
            appearanceId: 'NightfallSignal',
          ),
        ),
      );
      await tester.pumpAndSettle();
      final options = const OverlayAppearanceOptions.empty().withProfile(
        OverlayAppearanceOptions.nightfallProfileId,
        {
          'version': 1,
          'values': {entry.key: entry.value},
        },
      );
      module.updateAppearanceOptions(options);
      await tester.pump();
      expect(port.opens, hasLength(1));
      expect(port.closes, 0);
      expect(port.updates.last.options, options);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      module.dispose();
    });
  }

  for (final skin in ['Visor', 'NightShadow', 'Verdict', 'NightfallSignal']) {
    for (final setting in <String, Object>{
      'visorModuleAtmosphere': true,
      'visorSize': 'Large',
      'visorTilt': 30.0,
      'visorViewingDistance': 1500.0,
      'visorChatPlate': true,
      'visorMembersAutoWidth': true,
      'visorMembersWidth': 400.0,
      'visorMembersHeight': 500.0,
      'visorEventsAutoWidth': true,
      'visorEventsWidth': 400.0,
      'visorChatAutoWidth': true,
      'visorChatWidth': 400.0,
    }.entries) {
      testWidgets('live preview immediately receives $skin ${setting.key}', (
        tester,
      ) async {
        size(tester, const Size(1280, 900));
        final module = OverlayWorkspaceModule(
          Workspace(
            appearances: [appearance(skin).copyWith(isAvailable: true)],
          ),
        );
        final port = Preview();
        await module.initialize();
        await tester.pumpWidget(
          app(
            OverlayAppearancePreviewPage(
              module: module,
              port: port,
              appearanceId: skin,
            ),
          ),
        );
        await tester.pumpAndSettle();
        module.updateSetting(setting.key, setting.value);
        await tester.pump();
        expect(port.updates.last.settings[setting.key], setting.value);
        expect(port.opens, hasLength(1));
        expect(port.closes, 0);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        module.dispose();
      });
    }
  }
}
