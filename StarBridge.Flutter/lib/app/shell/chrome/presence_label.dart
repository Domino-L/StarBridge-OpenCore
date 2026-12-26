import 'package:flutter/widgets.dart';

import '../../../design_system/tokens/starbridge_tokens.dart';
import '../../localization/app_strings.dart';
import '../../presence/manual_presence.dart';
import '../../presence/manual_presence_widgets.dart';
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
    : manual == null
    ? projection.displayPresenceKey
    : ownShownPresenceKey(manual);

/// The visibility the account's app status gives way to: the confirmed
/// invisible one, or a change still being written, which must not read online
/// before it is confirmed. Null leaves the app and game state; offline,
/// unconfirmed and signed-out states keep saying what they are.
String? ownVisibilityKey(
  ShellChromeProjection projection,
  ManualPresenceController? manual,
) {
  if (manual == null ||
      !projection.accountSignedIn ||
      !const {
        'presence.online',
        'presence.away',
      }.contains(projection.presenceKey)) {
    return null;
  }
  if (manual.switching) return 'presence.unknown';
  return manual.selfKey == 'presence.invisible' ? 'presence.invisible' : null;
}

/// [ownStatusLine] for the signed-in user's own cards: an invisible user reads
/// only that, not the app or game state others cannot see either (D05).
String ownStatusText(
  BuildContext context,
  ShellChromeProjection projection,
  ManualPresenceController? manual, {
  required bool offline,
}) {
  final visibility = offline || projection.accountIssue != null
      ? null
      : ownVisibilityKey(projection, manual);
  return visibility != null
      ? manualPresenceText(context, visibility)
      : ownStatusLine(AppStrings.of(context), projection, offline: offline);
}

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
