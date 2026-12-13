import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/overlay_workspace_en_strings.dart';
import 'package:starbridge_flutter/app/localization/overlay_workspace_zh_cn_strings.dart';
import 'package:starbridge_flutter/app/localization/overlay_workspace_zh_tw_strings.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_rules.dart';

void main() {
  // The appearance center shows 'overlay.workspace.appearance.transition.<skin>'
  // for every visor look; a missing entry shows the raw key (夜幕之声, 12-02).
  test(
    'every visor appearance names its bound startup effect in three languages',
    () {
      expect(overlayVisorAppearances, isNotEmpty);
      for (final skin in overlayVisorAppearances) {
        final key = 'overlay.workspace.appearance.transition.$skin';
        for (final (name, table) in [
          ('zh-CN', overlayWorkspaceZhCn),
          ('zh-TW', overlayWorkspaceZhTw),
          ('en', overlayWorkspaceEn),
        ]) {
          expect(table[key], isNotNull, reason: '$name lacks $key');
          expect(
            table[key]!.trim(),
            isNotEmpty,
            reason: '$name has an empty $key',
          );
        }
      }
    },
  );
}
