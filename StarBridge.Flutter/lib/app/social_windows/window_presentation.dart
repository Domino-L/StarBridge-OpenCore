import 'package:flutter/material.dart';

import '../../design_system/style_registry.dart';
import '../../design_system/theme/theme_builder.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../preferences/app_preferences.dart';
import '../localization/app_strings.dart';

/// Native opening chrome uses the same effective presentation as the engine.
Map<String, Object?> encodeWindowFrame(
  AppPreferences preferences,
  String kind,
) {
  final presentation = WindowPresentation(
    encodeWindowPresentation(preferences),
  );
  final tokens = presentation.tokens;
  final strings = AppStrings.resolve(preferences.locale);
  return {
    'background': tokens.surfaces.raised.fill.toARGB32(),
    'border': tokens.surfaces.windowFrame.toARGB32(),
    'caption': tokens.surfaces.chrome.fill.toARGB32(),
    'captionLine': tokens.surfaces.chrome.border.toARGB32(),
    'titleColor': tokens.colors.textSecondary.toARGB32(),
    'title': strings.text(switch (kind) {
      'messages' => 'socialWindow.chatTitle',
      'notifications' => 'navigation.notifications',
      _ => 'navigation.friends',
    }),
  };
}

/// Only presentation preferences cross the engine boundary, never account data.
Map<String, Object?> encodeWindowPresentation(AppPreferences preferences) => {
  'appearanceMode': preferences.appearanceMode.name,
  'designStyleId': preferences.designStyleId,
  'locale': preferences.locale.toLanguageTag(),
  'reduceMotion': preferences.motionPreference == MotionPreference.reduce,
  'interactionStyle': preferences.interactionStyle.name,
  'performanceMode': preferences.performanceMode,
};

class WindowPresentation {
  const WindowPresentation([this.values = const {}]);
  factory WindowPresentation.decode(Object? value) =>
      WindowPresentation(value is Map ? value : const {});
  final Map values;
  bool get reduceMotion => values['reduceMotion'] == true;

  /// The user's performance mode (off unless the main window says on).
  bool get performanceMode => values['performanceMode'] == true;
  // No style yet (the main window has not sent one) means the 0.7.3 default.
  InteractionSuite get interactionSuite => interactionSuiteFromName(
    values['interactionStyle'] is String
        ? values['interactionStyle'] as String
        : InteractionStyle.scan.name,
  );
  Locale get locale => switch (values['locale']) {
    'en-US' || 'en' => const Locale('en', 'US'),
    'zh-TW' => const Locale('zh', 'TW'),
    _ => const Locale('zh', 'CN'),
  };
  StarBridgeTokens get tokens => StyleRegistry()
      .resolve(
        values['designStyleId'] is String
            ? values['designStyleId'] as String
            : AppPreferences.defaults.designStyleId,
        values['appearanceMode'] == 'light'
            ? AppearanceMode.light
            : AppearanceMode.dark,
      )
      .tokens
      .withReducedMotion(reduceMotion);
  ThemeData get theme =>
      buildStarBridgeTheme(tokens, locale, interactionSuite: interactionSuite);
}
