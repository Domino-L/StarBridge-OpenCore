import 'package:flutter/painting.dart';

import '../../../design_system/tokens/starbridge_tokens.dart';
import '../../localization/app_strings.dart';
import '../../presence/manual_presence.dart';
import 'shell_chrome_projection.dart';

String gamePresenceLabel(AppStrings strings, ShellChromeProjection projection) {
  final base = strings.text(projection.gamePresenceKey);
  final version = projection.gameVersion;
  return projection.gamePresence == GamePresenceState.running && version != null
      ? '$base · $version'
      : base;
}

String displayPresenceLabel(
  AppStrings strings,
  ShellChromeProjection projection,
) {
  return projection.displayPresenceKey == 'presence.inGame'
      ? gamePresenceLabel(strings, projection)
      : strings.text(projection.displayPresenceKey);
}

/// The signed-in user's own presence dot and line, shared by the top-bar menu
/// and the own mini card.
String ownPresenceKey(
  ShellChromeProjection projection,
  ManualPresenceController? manual, {
  required bool offline,
}) => offline
    ? 'presence.offline'
    : manual?.selfKey ?? projection.displayPresenceKey;

String ownStatusLine(
  AppStrings strings,
  ShellChromeProjection projection, {
  required bool offline,
}) {
  final issue = projection.accountIssue;
  if (offline && issue == null) return strings.text('presence.offline');
  if (issue != null) return strings.text(issue.titleKey);
  return '${strings.text(projection.presenceKey)} · '
      '${gamePresenceLabel(strings, projection)}';
}

/// The text colour of an account problem, shared with the own mini card.
Color connectionIssueColor(
  StarBridgeTokens tokens,
  ConnectionIssueProjection issue,
) => switch (issue.state) {
  ConnectionVisualState.normal => tokens.colors.textSecondary,
  ConnectionVisualState.pending => tokens.colors.info,
  ConnectionVisualState.limited ||
  ConnectionVisualState.stale => tokens.colors.warning,
  ConnectionVisualState.disconnected => tokens.colors.danger,
};
