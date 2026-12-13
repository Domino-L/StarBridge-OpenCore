import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_dialog_owner.dart';
import '../../design_system/interaction/starbridge_alert_dialog.dart';

/// Ask the current composer before replacing its conversation.
Future<bool> confirmGroupDraftLeave(
  BuildContext context, {
  required bool Function() current,
  required void Function(StarBridgeDialogRoute<bool>) onRouteCreated,
}) async {
  String t(String key) => AppStrings.of(context).text('direct.send.$key');
  return await showStarBridgeDialog<bool>(
        context,
        onRouteCreated: onRouteCreated,
        builder: (context) => StarBridgeDialogOwnerGuard(
          isCurrent: current,
          child: StarBridgeAlertDialog(
            title: t('leaveTitle'),
            message: t('leaveBody'),
            actions: [
              StarBridgeDialogAction.close(
                controlKey: const ValueKey('group-leave-keep'),
                result: false,
                label: t('keep'),
              ),
              StarBridgeDialogAction.close(
                controlKey: const ValueKey('group-leave-discard'),
                result: true,
                label: t('discard'),
              ),
            ],
          ),
        ),
      ) ??
      false;
}
