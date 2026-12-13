import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/interaction/panel_dialog_scope.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_favorite_dialog.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_favorite_modules.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_layout.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_module_grid.dart';

import 'local_personal_profile_test.dart' show Harness, edit, shipA, shipB;

/// ROOT-NAVIGATOR-REMOVEROUTE-AUDIT-074 #2: inside a panel (PanelDialogScope)
/// the ship selection lives in the panel's own navigator. A refreshed
/// projection or a page that goes away must close it there, not through the
/// root navigator.
void main() {
  for (final change in ['projection', 'unmount']) {
    testWidgets('a panel ship selection closes on $change', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 1400);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final h = Harness();
      addTearDown(h.close);
      late PersonalProfileSnapshot snapshot;
      await tester.runAsync(() async {
        await h.port.save(edit(await h.port.read(), ids: [shipA, shipB]));
        snapshot = await h.port.read();
      });
      var projection = PersonalProfileProjection.fromSnapshot(snapshot);
      var layout = PersonalProfileLayout.normalize([
        for (final item in ProfileFavoriteModules.add(projection.moduleLayout))
          if (item.moduleId == 'favorite-ships')
            item.copyWith(favoriteShipIds: [shipA])
          else if (item.moduleId == 'favorite-ships-1')
            item.copyWith(favoriteShipIds: [shipB])
          else
            item.copyWith(isVisible: false, position: -1),
      ]);
      var shown = true;
      late StateSetter update;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh', 'CN'),
          supportedLocales: AppStrings.supportedLocales,
          localizationsDelegates: const [
            AppStringsDelegate(),
            ...GlobalMaterialLocalizations.delegates,
          ],
          theme: buildStarBridgeTheme(
            FutureRestraintStyle.resolve(
              AppearanceMode.dark,
            ).withReducedMotion(true),
            const Locale('zh', 'CN'),
          ),
          home: Scaffold(
            body: Navigator(
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (_) => PanelDialogScope(
                  child: StatefulBuilder(
                    builder: (context, setState) {
                      update = setState;
                      return shown
                          ? SingleChildScrollView(
                              child: PersonalProfileModuleGrid(
                                projection: projection,
                                visitorView: false,
                                editing: true,
                                layout: layout,
                                onLayoutChanged: (value) =>
                                    setState(() => layout = value),
                              ),
                            )
                          : const SizedBox();
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final control = find.byKey(
        const Key('profile-module-edit-favorite-ships-1'),
      );
      await tester.ensureVisible(control);
      await tester.tap(control);
      await tester.pumpAndSettle();
      expect(find.byType(ProfileFavoriteDialog), findsOneWidget);
      update(() {
        if (change == 'projection') {
          projection = projection.copyWith(callSign: 'Changed account');
        } else {
          shown = false;
        }
      });
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(ProfileFavoriteDialog), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
