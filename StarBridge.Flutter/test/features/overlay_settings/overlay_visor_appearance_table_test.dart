import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_appearance_table.dart';

void main() {
  test('visor appearance table matches the shared C# contract', () {
    final expected = jsonDecode(
      File('../contracts/overlay-visor-appearance-table.json').readAsStringSync(),
    );
    final actual = [
      for (final entry in overlayAppearanceTable)
        {
          'id': entry.id,
          'itemId': entry.itemId,
          'entitlement': entry.entitlement,
          'savedSkin': entry.savedSkin,
          'renderKind': entry.renderKind,
          'cardImage': entry.cardImage,
          'hoverAnimation': entry.hoverAnimation,
          'noticeKey': entry.noticeKey,
          'hasAppearanceSettings': entry.hasAppearanceSettings,
          'locksTheme': entry.locksTheme,
          'mediaOptional': entry.mediaOptional,
        },
    ];
    expect(actual, expected);
  });
}
