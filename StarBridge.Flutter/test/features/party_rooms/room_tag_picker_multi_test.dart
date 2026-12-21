// D964 (user 12-14): main gameplay tags are multi-select. A click on a name
// selects it without dropping other main tags; opening another branch keeps
// the earlier picks; a child replaces only its own ancestor; the fourth
// gameplay path is refused with the limit message.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/party_rooms/room_tag_catalog.dart';
import 'package:starbridge_flutter/features/party_rooms/room_tag_picker.dart';

import '../../_support/official_fleet_motion_helpers.dart';

void main() {
  testWidgets('several main tags stay selected together', (tester) async {
    size(tester, const Size(1280, 800));
    Set<String>? result;
    await tester.pumpWidget(
      scopedApp(
        Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () async => result = await showRoomTagPicker(
                context,
                options: RoomTagCatalog.exampleOptions,
                selected: const {},
              ),
              child: const Text('open'),
            ),
          ),
        ),
        InteractionSuite.standard,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    double? top;
    Future<void> pick(String id) async {
      final row = find.byKey(ValueKey('browse-tag-$id'));
      if (id == 'combat') top ??= tester.getRect(row).top;
      // The rows never jump as chips appear.
      if (id == 'combat') expect(tester.getRect(row).top, top);
      await tester.tap(row);
      await tester.pumpAndSettle();
    }

    await pick('combat');
    await pick('industry');
    // The first main tag survives opening a second branch.
    expect(find.textContaining('· 2'), findsOneWidget);
    // A child replaces its own ancestor only: combat → PVE, industry stays.
    await pick('combat');
    expect(find.textContaining('· 1'), findsOneWidget);
    await pick('pve');
    await pick('logistics');
    expect(find.textContaining('· 3'), findsOneWidget);
    // D980 A: a parent whose child is picked carries a small marker; a row
    // that is itself picked does not.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('browse-inside-combat')),
        matching: find.text('已选下级 1'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('browse-inside-industry')), findsNothing);
    // A fourth gameplay path is refused; the three stay.
    await pick('support');
    expect(find.textContaining('· 3'), findsOneWidget);

    await tester.tap(find.byKey(const Key('room-tags-confirm')));
    await tester.pumpAndSettle();
    expect(result, {'industry', 'pve', 'logistics'});
  });
}
