import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';
import 'package:starbridge_flutter/app/legal/cig_fankit_notice.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_wallpaper_catalog.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart' show scopedApp;

// D58 (user 11-23): the 182 newer pack pictures carry "CIG official release",
// the old 43 stay Fan Kit; the Fan Kit rule itself is unchanged.
void main() {
  test('enum names are the manifest attribution values', () {
    expect(PersonalProfileWallpaperAttribution.cigFankit.name, 'cigFankit');
    expect(
      PersonalProfileWallpaperAttribution.cigOfficialMedia.name,
      'cigOfficialMedia',
    );
  });

  test('notice follows the picture actually drawn', () {
    const catalog = PersonalProfileWallpaperCatalog.noticeFor;
    const fankit = PersonalProfileWallpaperAttribution.cigFankit;
    const official = PersonalProfileWallpaperAttribution.cigOfficialMedia;
    // w54 is one of the newer pictures (D58); the page default and the
    // stand-in are the old Fan Kit sc-4k-exterior-3 (D60).
    expect(catalog('w54'), official);
    expect(PersonalProfileWallpaperCatalog.pageDefaultId, 'sc-4k-exterior-3');
    expect(catalog('sc-4k-exterior-3'), fankit);
    expect(catalog('w180', fallbackDrawn: true), fankit);
    expect(catalog('w54', fallbackDrawn: true), fankit);
    // An old Fan Kit preset keeps its notice.
    expect(catalog('formation-flight'), fankit);
    // A newer W-numbered pack picture shows the official-release notice.
    expect(catalog('w180'), official);
    expect(catalog('w121'), official);
    expect(catalog('none'), PersonalProfileWallpaperAttribution.none);
  });

  testWidgets('official-release notice opens with the three-language text', (
    tester,
  ) async {
    const opener = Key('official-opener');
    await tester.pumpWidget(
      scopedApp(
        const Center(
          child: CigFankitNoticeButton(key: opener, officialMedia: true),
        ),
        InteractionSuite.values.first,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(opener));
    await tester.pumpAndSettle();
    final text = tester
        .widget<SelectableText>(find.byKey(const Key('cig-official-media-notice')))
        .data!;
    expect(text, contains('Cloud Imperium Games'));
    expect(text, contains('CIG'));
    expect(find.byType(CigOfficialMediaNoticeContent), findsOneWidget);
    expect(find.byType(CigFankitNoticeContent), findsNothing);
    expect(find.byKey(const Key('cig-fankit-required-notice')), findsNothing);
  });
}
