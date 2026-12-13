import 'dart:ui';

/// First-open rectangles that 0.7.3 and 0.7.4 step 1 wrote into the layout for
/// windows the user never moved (they had no viewport-based default, so
/// exportLayout always persisted them). Restoring one of these exact values is
/// not a user choice; dropping it lets the window use its 0.7.4 size tier and
/// the session cascade. Any moved or resized window keeps its saved bounds.
/// Comms is absent on purpose: its live bounds are unchanged in 0.7.4.
const Map<String, Rect> menuToolRetiredDefaults = {
  'friends': Rect.fromLTWH(28, 112, 340, 550),
  'browser': Rect.fromLTWH(128, 132, 820, 560),
  'screenshot': Rect.fromLTWH(128, 132, 820, 560),
  'image': Rect.fromLTWH(128, 132, 820, 560),
  'execHangar': Rect.fromLTWH(128, 112, 680, 620),
  'rooms': Rect.fromLTWH(168, 132, 680, 550),
  'organizations': Rect.fromLTWH(168, 132, 900, 620),
  'settings': Rect.fromLTWH(128, 132, 820, 560),
};
