import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_select_form_field.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_nightfall_settings.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_models.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_module.dart';

import '../friends/social_layout_test.dart' show app, size;
import 'overlay_appearance_preview_page_test.dart' show Workspace, appearance;

void main() {
  testWidgets('Nightfall settings follow the chosen appearance and save', (
    tester,
  ) async {
    size(tester, const Size(1000, 1000));
    final port = Workspace(
      appearances: [
        for (final id in ['Visor', 'NightfallSignal', 'NightShadow'])
          appearance(id).copyWith(isAvailable: true),
      ],
    );
    final module = OverlayWorkspaceModule(port);
    addTearDown(module.dispose);
    await module.initialize();
    await tester.pumpWidget(
      app(
        ValueListenableBuilder(
          valueListenable: module.projection,
          builder: (_, _, _) => SingleChildScrollView(
            child: OverlayNightfallSettings(module: module),
          ),
        ),
      ),
    );
    Future<void> settleSave() async {
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
    }

    final group = find.byKey(const Key('overlay-nightfall-settings'));
    expect(group, findsNothing);
    module.updateSetting('skin', 'NightfallSignal');
    await settleSave();
    expect(group, findsOneWidget);
    final audio = tester.widget<StarBridgeSelectFormField<String>>(
      find.byKey(const Key('overlay-nightfall-audioSource')),
    );
    expect(audio.initialValue, 'Media');
    audio.onChanged!('Game');
    await settleSave();

    final lettering = find.byKey(const Key('overlay-nightfall-lettering'));
    await tester.enterText(lettering, '夜幕之声测试甲乙');
    await settleSave();
    Map saved() =>
        port.mutations.last.appearanceOptions!.profile(
              OverlayAppearanceOptions.nightfallProfileId,
            )!['values']
            as Map;
    expect(saved(), containsPair('audioSource', 'Game'));
    expect(saved(), containsPair('lettering', '夜幕之声测试'));
    await tester.enterText(lettering, '');
    await settleSave();
    expect(saved(), containsPair('lettering', '夜幕之声'));

    module.updateSetting('skin', 'NightShadow');
    await settleSave();
    expect(group, findsNothing);
    module.updateSetting('skin', 'NightfallSignal');
    await settleSave();
    expect(group, findsOneWidget);
    expect(
      tester
          .widget<StarBridgeSelectFormField<String>>(
            find.byKey(const Key('overlay-nightfall-audioSource')),
          )
          .initialValue,
      'Game',
    );
  });
}
