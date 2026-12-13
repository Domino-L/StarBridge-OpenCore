import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../design_system/interaction/interaction_batch3cz_actions_test.dart'
    show fire;

Future<void> hitRow(WidgetTester t, String input, String id) async {
  final target = find.byKey(Key(id));
  if (input != 'keyboard') return fire(t, input, id);
  final ink = find.descendant(of: target, matching: find.byType(InkWell));
  if (ink.evaluate().isNotEmpty &&
      t.widget<InkWell>(ink.first).focusNode != null) {
    t.widget<InkWell>(ink.first).focusNode!.requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    return;
  }
  final focus = t
      .widget<FocusableActionDetector>(
        find
            .descendant(
              of: target,
              matching: find.byType(FocusableActionDetector),
            )
            .first,
      )
      .focusNode!;
  focus.requestFocus();
  await t.pump();
  await t.sendKeyEvent(LogicalKeyboardKey.enter);
}
