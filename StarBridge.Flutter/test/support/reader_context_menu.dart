import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import '../design_system/interaction/interaction_batch3b_test.dart'
    show exposedNodes;

/// Invoke the platform's named context action, independently of primary tap.
void readerContextMenu(WidgetTester tester, String label) {
  final matches = [
    for (final node in exposedNodes(tester))
      for (final id
          in node.getSemanticsData().customSemanticsActionIds ?? <int>[])
        if (CustomSemanticsAction.getAction(id)?.label == label) (node.id, id),
  ];
  expect(matches, hasLength(1));
  tester.binding.renderViews.single.owner!.semanticsOwner!.performAction(
    matches.single.$1,
    SemanticsAction.customAction,
    matches.single.$2,
  );
}
