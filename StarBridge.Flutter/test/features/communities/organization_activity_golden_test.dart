import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/product_features.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/common/organization_activity_page.dart';

import '../../_support/restricted_files.dart';
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show loadFonts, size;

void main() {
  final mode = menuOverlayEnabled ? 'menu-enabled' : 'menu-disabled';
  final golden = 'goldens/activity-shell-$mode.png';
  setUpAll(loadFonts);
  restrictedTestWidgets('activity shell approved baseline $mode', (tester) async {
    size(tester, const Size(1280, 700));
    const boundary = Key('activity-golden-boundary');
    await tester.pumpWidget(
      scopedApp(
        const RepaintBoundary(
          key: boundary,
          child: OrganizationActivityPage(title: '星海舰桥'),
        ),
        InteractionSuite.standard,
        reduce: true,
      ),
    );
    await tester.pumpAndSettle();
    await expectLater(find.byKey(boundary), matchesGoldenFile(golden));
  }, kind: 'golden', path: 'test/features/communities/$golden');

  // D204: without the activity methods the page keeps its layout, with the
  // poll and schedule rows marked "coming soon" and no today's-sign row.
  final placeholder = 'goldens/activity-placeholder-$mode.png';
  restrictedTestWidgets('activity placeholders approved baseline $mode', (tester) async {
    size(tester, const Size(1280, 700));
    const boundary = Key('activity-placeholder-boundary');
    await tester.pumpWidget(
      scopedApp(
        RepaintBoundary(
          key: boundary,
          child: OrganizationActivityPage(
            title: 'Fixture Fleet',
            announcement: (
              title: '本周六晚上八点舰队合照',
              body: '在新巴贝奇停机坪集合，穿舰队涂装。',
              attribution: '指挥官 · 11月22日',
              open: () {},
            ),
            history: () {},
          ),
        ),
        InteractionSuite.standard,
        reduce: true,
      ),
    );
    await tester.pumpAndSettle();
    await expectLater(
      find.byKey(boundary),
      matchesGoldenFile(placeholder),
    );
  }, kind: 'golden', path: 'test/features/communities/$placeholder');
}
