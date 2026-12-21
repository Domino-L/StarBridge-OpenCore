import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_select_field.dart';
import 'package:starbridge_flutter/design_system/scrolling/starbridge_scroll_behavior.dart';

Finder hallCard(String id) => find.byWidgetPredicate(
  (widget) =>
      widget.key == Key('achievement-hall-item-$id') ||
      widget.key == Key('achievement-hall-locked-item-$id'),
);

List<String> hallCardIds() => find
    .byWidgetPredicate((widget) {
      final key = widget.key;
      return key is ValueKey<String> &&
          (key.value.startsWith('achievement-hall-item-') ||
              key.value.startsWith('achievement-hall-locked-item-'));
    })
    .evaluate()
    .map(
      (e) => (e.widget.key as ValueKey<String>).value.replaceFirst(
        RegExp(r'^achievement-hall-(locked-)?item-'),
        '',
      ),
    )
    .toList();

FocusNode hallFocus(WidgetTester tester, Finder control) {
  for (final element
      in find
          .descendant(
            of: control,
            matching: find.byType(Focus),
            matchRoot: true,
          )
          .evaluate()) {
    final node = (element.widget as Focus).focusNode;
    if (node != null && !node.skipTraversal && node.canRequestFocus) {
      return node;
    }
  }
  throw StateError('No traversable focus under $control');
}

Future<void> chooseHallOption(
  WidgetTester tester,
  String controlId,
  String label,
) async {
  final control = find.byKey(Key(controlId));
  if (tester.widget(control) is StarBridgeSelectField) {
    await tester.ensureVisible(control);
    await tester.tap(control);
    await tester.pumpAndSettle();
    // The open menu's item. The hall's own heading can show the same word
    // (全部) beside the menu, so look only inside the menu.
    await tester.tap(
      find
          .descendant(
            of: find.byType(StarBridgeMenuScrollView),
            matching: find.text(label),
          )
          .last,
    );
  } else {
    await tester.tap(find.descendant(of: control, matching: find.text(label)));
  }
  await tester.pumpAndSettle();
}

// The hall builds only the cards in view; these walk it from the top.
ScrollPosition _hallPosition(WidgetTester tester) => tester
    .widget<CustomScrollView>(find.byType(CustomScrollView).first)
    .controller!
    .position;

/// Every card of the shown hall, in order. Leaves the scroll where it was.
Future<List<String>> allHallCardIds(
  WidgetTester tester, {
  VoidCallback? onStep,
}) async {
  if (find.byType(CustomScrollView).evaluate().isEmpty) return hallCardIds();
  final position = _hallPosition(tester);
  final start = position.pixels;
  final ids = <String>{};
  position.jumpTo(0);
  await tester.pump();
  while (true) {
    ids.addAll(hallCardIds());
    onStep?.call();
    if (position.pixels >= position.maxScrollExtent) break;
    position.jumpTo(
      (position.pixels + 200).clamp(0.0, position.maxScrollExtent),
    );
    await tester.pump();
  }
  position.jumpTo(start.clamp(0.0, position.maxScrollExtent));
  await tester.pump();
  return ids.toList();
}

/// Scrolls until [card] is built, then brings it into view.
Future<void> showHallCard(WidgetTester tester, Finder card) async {
  if (card.evaluate().isEmpty) {
    final position = _hallPosition(tester);
    position.jumpTo(0);
    await tester.pump();
    while (card.evaluate().isEmpty &&
        position.pixels < position.maxScrollExtent) {
      position.jumpTo(
        (position.pixels + 200).clamp(0.0, position.maxScrollExtent),
      );
      await tester.pump();
    }
  }
  await tester.ensureVisible(card);
  await tester.pumpAndSettle();
}
