import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_row.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_wallpaper_catalog.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_packs.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_picker.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import 'profile_wallpaper_packs_test.dart' show FakeWallpaperPacks;

void main() {
  testWidgets('the default background choice shows the page default picture', (
    tester,
  ) async {
    await tester.pumpWidget(
      scopedApp(
        const ProfileWallpaperPickerDialog(
          selectedId: PersonalProfileWallpaperCatalog.noneId,
          currentId: PersonalProfileWallpaperCatalog.noneId,
        ),
        InteractionSuite.values.first,
      ),
    );
    await tester.pumpAndSettle();
    final choice = find.byKey(
      const Key(
        'profile-wallpaper-choice-${PersonalProfileWallpaperCatalog.noneId}',
      ),
    );
    final image = tester.widget<Image>(
      find.descendant(of: choice, matching: find.byType(Image)),
    );
    final page = PersonalProfileWallpaperCatalog.resolve(
      PersonalProfileWallpaperCatalog.pageDefaultId,
    );
    final provider = (image.image as ResizeImage).imageProvider as AssetImage;
    expect(provider.assetName, page.assetPath);
    expect(image.alignment, page.focalAlignment);
    expect(
      find.descendant(of: choice, matching: find.text('默认背景')),
      findsOneWidget,
    );
  });

  for (final selected in ['none', 'w180']) {
    testWidgets('the pack list keeps the default picture, selected=$selected', (
      tester,
    ) async {
      final port = FakeWallpaperPacks()
        ..owned = const ProfileWallpaperUnlocks({'w180'})
        ..catalog = [
          const ProfileWallpaperPack('v5-stanton', 'Stanton', ['w180']),
        ];
      await tester.pumpWidget(
        scopedApp(
          ProfileWallpaperScope(
            port: port,
            child: ProfileWallpaperPickerDialog(
              selectedId: selected,
              currentId: 'none',
            ),
          ),
          InteractionSuite.values.first,
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('profile-wallpaper-pack-list')),
        findsOneWidget,
      );
      final choice = find.byKey(const Key('profile-wallpaper-choice-none'));
      final other = find.byKey(const Key('profile-wallpaper-choice-w180'));
      for (final tile in [choice, other]) {
        expect(tester.widget(tile), isA<SizedBox>());
        expect(
          find.descendant(of: tile, matching: find.byType(StarBridgeActionRow)),
          findsOneWidget,
        );
      }
      final label = find.descendant(of: choice, matching: find.text('默认背景'));
      expect(
        tester.getTopLeft(label).dy,
        greaterThanOrEqualTo(
          tester
              .getBottomLeft(
                find.descendant(of: choice, matching: find.byType(Image)),
              )
              .dy,
        ),
      );
      expect(
        find.descendant(of: choice, matching: find.text('使用中')),
        findsOneWidget,
      );
      final image = tester.widget<Image>(
        find.descendant(of: choice, matching: find.byType(Image)),
      );
      final page = PersonalProfileWallpaperCatalog.resolve(
        PersonalProfileWallpaperCatalog.pageDefaultId,
      );
      expect(
        ((image.image as ResizeImage).imageProvider as AssetImage).assetName,
        page.assetPath,
      );
      final row = tester.widget<StarBridgeActionRow>(
        find.descendant(of: choice, matching: find.byType(StarBridgeActionRow)),
      );
      expect(row.semanticSelected, selected == 'none');
      expect(
        tester.getTopLeft(choice).dx,
        tester
            .getTopLeft(find.byKey(const Key('profile-wallpaper-choice-w180')))
            .dx,
      );
      expect(
        find.descendant(of: choice, matching: find.text('默认背景')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    });
  }
}
