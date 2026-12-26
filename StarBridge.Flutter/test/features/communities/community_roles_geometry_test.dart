import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/communities/community_roles_port.dart';

import 'community_roles_test.dart' show rolesPayload;
import 'community_settings_workspace_test.dart';
import '../friends/social_layout_test.dart' show loadFonts;

class _ManyRoles extends SettingsTestPort {
  @override
  Future<CommunityEditingRoles> readRoles({
    String? targetRef,
    String? editRef,
  }) async {
    final payload = rolesPayload();
    final list = payload['roles'] as List;
    final template = list.last as Map<String, Object?>;
    for (var i = 3; i < 32; i++) {
      list.add(<String, Object?>{
        ...template,
        'key': 'custom_role_$i',
        'sortOrder': i,
        'displayName': '角色$i',
      });
    }
    return CommunityEditingRoles.parse({...payload, 'targetRef': target});
  }
}

void main() {
  setUpAll(loadFonts);
  tearDown(() => debugDefaultTargetPlatformOverride = null);
  for (final width in [1280.0, 360.0]) {
    testWidgets('Windows roles list clears footer at $width', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        await openSettings(
          tester,
          size: Size(width, 800),
          testPort: _ManyRoles(),
        );
        await select(tester, 'roles', compact: width < 760);
        expect(find.text('成员角色'), findsNothing);
        final list = find.byKey(const Key('roles-list'));
        final footer = find.byKey(const Key('roles-footer'));
        final before = tester.getRect(footer);
        if (width < 760) {
          expect(
            tester.getTopLeft(find.byKey(const Key('roles-save'))).dy,
            greaterThan(
              tester.getTopLeft(find.byKey(const Key('roles-reload'))).dy,
            ),
          );
        }
        final scroll = tester.state<ScrollableState>(
          find.descendant(of: list, matching: find.byType(Scrollable)).first,
        );
        final clip = find.byKey(const Key('roles-viewport'));
        final actions = find.byKey(const Key('roles-actions'));
        void checkCards() {
          final viewport = tester.getRect(clip);
          expect(tester.widget<ClipRect>(clip).clipBehavior, Clip.hardEdge);
          expect(viewport, tester.getRect(list));
          expect(
            viewport.top,
            greaterThanOrEqualTo(tester.getRect(actions).bottom),
          );
          expect(viewport.bottom, lessThanOrEqualTo(before.top));
          expect(tester.getRect(footer), before);
          final tiles = find.descendant(
            of: list,
            matching: find.byType(ListTile),
          );
          var visible = 0;
          for (final tile in tiles.evaluate()) {
            // Ink must paint inside the clip, not on the workspace Material.
            final ink = tile.findAncestorWidgetOfExactType<Material>()!;
            expect(
              find.descendant(of: clip, matching: find.byWidget(ink)),
              findsOneWidget,
            );
            final card = tester
                .getRect(find.byWidget(tile.widget))
                .intersect(viewport);
            if (card.isEmpty) continue;
            visible++;
            expect(
              card.top,
              greaterThanOrEqualTo(tester.getRect(actions).bottom),
            );
            expect(card.bottom, lessThanOrEqualTo(before.top));
          }
          expect(visible, greaterThan(0));
        }

        expect(scroll.position.pixels, 0);
        checkCards();
        scroll.position.jumpTo(scroll.position.maxScrollExtent / 2);
        await tester.pumpAndSettle();
        expect(scroll.position.extentBefore, greaterThan(0));
        expect(scroll.position.extentAfter, greaterThan(0));
        checkCards();
        for (var i = 0; i < 8; i++) {
          scroll.position.jumpTo(scroll.position.maxScrollExtent);
          await tester.pumpAndSettle();
          if (scroll.position.extentAfter == 0 &&
              find
                  .byKey(const Key('role-custom_role_31'))
                  .evaluate()
                  .isNotEmpty) {
            break;
          }
        }
        expect(scroll.position.pixels, greaterThan(0));
        expect(scroll.position.extentAfter, 0);
        checkCards();
        final last = tester.getRect(
          find.byKey(const Key('role-custom_role_31')),
        );
        final view = tester.getRect(list);
        expect(last.top, greaterThanOrEqualTo(view.top));
        expect(last.bottom, lessThanOrEqualTo(view.bottom));
        expect(last.bottom, lessThanOrEqualTo(before.top));
        expect(tester.getRect(footer), before);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
}
