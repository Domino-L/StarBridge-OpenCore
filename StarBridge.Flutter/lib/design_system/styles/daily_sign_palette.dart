import 'package:flutter/material.dart';

abstract final class DailySignPalette {
  static const text = Color(0xFFEDF3F7);
  static const muted = Color(0xFFA3B2BC);
  static const dim = Color(0xFF8796A2);
  static const blue = Color(0xFF4CB2F5);
  static const blueInk = Color(0xFF071925);
  static const good = Color(0xFF3ED59A);
  static const warning = Color(0xFFF5B544);
  static const failure = Color(0xFFF26D6D);
  static const rail = Color(0xFF060B11);
  static const dialog = Color(0xFF101922);
  static const ink = Color(0xFF080D14);
  static const fakeError = Color(0xFFC8262A);
  static const fakeTitle = Color(0xFF3A0C0E);
  static const line = Color(0x42DCEBF8);
  static const marker = Color(0xFFEEF8FF);

  static const rarities = {
    'iron': Color(0xFF9AA4AE),
    'copper': Color(0xFF4CC38A),
    'silver': Color(0xFF4F9FE0),
    'platinum': Color(0xFFA874E8),
    'gold': Color(0xFFE8B84A),
    'quantum': Color(0xFFE8574F),
  };
  static Color rarity(String? key) => rarities[key] ?? muted;
}
