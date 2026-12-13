import 'package:flutter/material.dart';

import '../../features/settings/data_location_copy.dart';
import '../../design_system/controls/semantic_action_style.dart';
import '../../design_system/interaction/starbridge_timed_snack_bar.dart';

/// Presentation only: result acknowledgement/retry remain in the runtime.
ScaffoldFeatureController<SnackBar, SnackBarClosedReason>?
showStorageMigrationResult(
  BuildContext context,
  String state, {
  String? refusalCode,
}) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(
  starBridgeTimedSnackBar(
    tone: state == 'migrated' ? ActionTone.success : ActionTone.danger,
    content: Text(
      dataLocationCopy(
        context,
        state == 'migrated'
            ? 'migrationCompleted'
            : switch (refusalCode) {
                'use-settings-migration' => 'migrationUseSettings',
                'source-unavailable' => 'migrationSourceUnavailable',
                'too-large' => 'migrationTooLarge',
                'invalid-pending' => 'migrationInvalidPending',
                'too-slow' => 'migrationTooSlow',
                'preflight-timeout' => 'migrationPreflightTimeout',
                _ => 'migrationFailed',
              },
      ),
    ),
  ),
);
