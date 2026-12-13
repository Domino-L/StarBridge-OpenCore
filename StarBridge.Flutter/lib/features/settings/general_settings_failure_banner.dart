import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../app/preferences/app_preferences_store.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';

/// Message key for an app-preferences failure (general and screen-reading
/// settings share it, so one cause reads the same on both pages).
String generalSettingsFailureKey(AppPreferencesFailure? failure) =>
    switch (failure) {
      AppPreferencesFailure.hostUnavailable =>
        'settings.general.error.hostUnavailable',
      AppPreferencesFailure.timeout => 'settings.general.error.timeout',
      AppPreferencesFailure.invalidResponse =>
        'settings.general.error.invalidResponse',
      AppPreferencesFailure.invalidValue =>
        'settings.general.error.invalidValue',
      AppPreferencesFailure.recoveredDefaults =>
        'settings.general.error.recoveredDefaults',
      AppPreferencesFailure.readFailed => 'settings.general.error.readFailed',
      AppPreferencesFailure.saveFailed => 'settings.general.error.saveFailed',
      AppPreferencesFailure.revisionConflict =>
        'settings.general.error.revisionConflict',
      AppPreferencesFailure.outcomeUncertain =>
        'settings.general.error.outcomeUncertain',
      AppPreferencesFailure.startupRegistrationFailed =>
        'settings.general.error.startupRegistrationFailed',
      null => 'settings.general.error.unavailable',
    };

/// The settings save/read failure line, with retry while the store is unavailable.
class GeneralSettingsFailureBanner extends StatelessWidget {
  const GeneralSettingsFailureBanner({
    super.key,
    required this.failure,
    required this.messageKey,
    this.onRetry,
  });

  final AppPreferencesFailure failure;
  final String messageKey;
  final Future<bool> Function()? onRetry;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final isWarning = switch (failure) {
      AppPreferencesFailure.recoveredDefaults ||
      AppPreferencesFailure.revisionConflict ||
      AppPreferencesFailure.outcomeUncertain => true,
      _ => false,
    };
    final semanticColor = isWarning
        ? tokens.colors.warning
        : tokens.colors.danger;
    return Container(
      padding: EdgeInsets.all(tokens.space.sm),
      decoration: BoxDecoration(
        color: isWarning ? tokens.colors.warningSoft : tokens.colors.dangerSoft,
        border: Border.all(color: semanticColor, width: tokens.stroke.regular),
        borderRadius: tokens.shape.small,
      ),
      child: Row(
        children: [
          StarBridgeIcon(
            StarBridgeIconSemantic.warning,
            size: tokens.icons.medium,
            color: semanticColor,
          ),
          SizedBox(width: tokens.space.sm),
          Expanded(child: Text(AppStrings.of(context).text(messageKey))),
          if (onRetry != null) ...[
            SizedBox(width: tokens.space.sm),
            StarBridgeActionButton(
              controlKey: const Key('general-settings-retry'),
              onActivate: (_) async {
                await onRetry!();
              },
              child: Text(
                AppStrings.of(context).text('settings.general.retry'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
