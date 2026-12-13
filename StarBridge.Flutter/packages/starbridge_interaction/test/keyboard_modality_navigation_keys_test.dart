import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

/// 12-03 feedback 2/6/10: focus frames appear only for keyboard navigation.
/// A click clears them; Alt, Ctrl, Shift alone or Alt+Tab never bring them
/// back. Tab and the other navigation keys do.
void main() {
  Future<void> clickAway(WidgetTester t) async {
    await t.tapAt(const Offset(5, 5));
    await t.pump();
    expect(KeyboardModality.showsFocus, isFalse);
  }

  testWidgets('modifiers and Alt+Tab keep focus frames off after a click', (
    t,
  ) async {
    KeyboardModality.retain();
    addTearDown(KeyboardModality.release);
    await t.pumpWidget(const MaterialApp(home: SizedBox.expand()));

    await clickAway(t);
    for (final key in [
      LogicalKeyboardKey.altLeft,
      LogicalKeyboardKey.altRight,
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.shiftLeft,
      LogicalKeyboardKey.metaLeft,
    ]) {
      await t.sendKeyEvent(key);
      expect(KeyboardModality.showsFocus, isFalse, reason: '$key alone');
    }

    await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    expect(KeyboardModality.showsFocus, isFalse, reason: 'Alt+Tab');
  });

  testWidgets('Tab, Shift+Tab, arrows and shortcuts turn focus frames on', (
    t,
  ) async {
    KeyboardModality.retain();
    addTearDown(KeyboardModality.release);
    await t.pumpWidget(const MaterialApp(home: SizedBox.expand()));

    await clickAway(t);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    expect(KeyboardModality.showsFocus, isTrue);

    await clickAway(t);
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(KeyboardModality.showsFocus, isTrue);

    await clickAway(t);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(KeyboardModality.showsFocus, isTrue);

    // A letter shortcut may move focus too (Codex review P1-1).
    await clickAway(t);
    await t.sendKeyEvent(LogicalKeyboardKey.keyN);
    expect(KeyboardModality.showsFocus, isTrue);
  });
}
