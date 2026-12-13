import 'package:flutter/material.dart';

abstract final class OrganizationActivityPalette {
  /// Scan line of the member-row presence flash (TODO 42); same value as before.
  static const presenceScanLight = Color(0xFFAAE4FF);

  static const selectedTrack = Color(0xFF173348);
  static const dialogFill = Color(0xFF1B2831);
  static const dialogBorder = Color(0xFF4C616E);
  static const fieldFill = Color(0xFF111920);
  static const divider = Color(0xFF26333C);
  static const disabledButtonFill = Color(0xFF24323C);
  static const onAccent = Color(0xFF071925);
  static const frostShade = Color(0xFF05090E);
  static const eventListRule = Color(0x24DCEBF8);
  static const eventCurrentRule = Color(0x2EDCEBF8);
  static const eventClockLight = Color(0xFFEEF8FF);
  static const eventHistoryTab = Color(0xFF4CB2F5);
  static const eventClockGlow = LinearGradient(
    begin: Alignment.bottomCenter,
    end: Alignment.topCenter,
    colors: [eventHistoryTab, Color(0xFF8FD0FB)],
  );
  static const eventDisabledFill = Color(0xE624323C);
  static const pollLeaderBorder = Color(0xFFEEF8FF);
  static const pollFirstBandRule = Color(0x80EEF8FF);
  static const pollLeaderWash = LinearGradient(
    colors: [Color(0x8C05090E), Color(0x3305090E)],
  );

  static const neutral = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xFF070C12), Color(0xFF0B141C)],
  );
}
