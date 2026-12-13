import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/controls/semantic_action_style.dart';
import '../../design_system/interaction/starbridge_menu_entry.dart';
import '../../design_system/interaction/starbridge_timed_snack_bar.dart';

/// "Copy callsign" / "Copy @handle" for a profile header right-click (the
/// owner's own page has no visitor actions). Same copy and clipboard as the
/// visitor "⋯" menu.
List<StarBridgeMenuEntry> personalProfileCopyMenuEntries(
  BuildContext context, {
  required String callsign,
  required String gameHandle,
}) {
  final strings = AppStrings.of(context);
  final handle = gameHandle.trim().replaceFirst(RegExp(r'^@'), '');
  StarBridgeMenuEntry copy(String id, String key, String value) {
    final label = strings.text('profile.visitor.actions.$key');
    return StarBridgeMenuEntry(
      id: id,
      controlKey: ValueKey('profile-header-$id'),
      label: label,
      group: 'info',
      onActivate: (_) => unawaited(_copyToClipboard(context, value)),
      child: Text(label),
    );
  }

  return [
    if (callsign.trim().isNotEmpty)
      copy('copy-callsign', 'copyCallsign', callsign.trim()),
    if (handle.isNotEmpty) copy('copy-handle', 'copyHandle', '@$handle'),
  ];
}

Future<bool> _copyToClipboard(BuildContext context, String text) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final strings = AppStrings.of(context);
  var copied = true;
  try {
    await Clipboard.setData(ClipboardData(text: text));
  } on Object {
    copied = false;
  }
  messenger?.showSnackBar(
    starBridgeTimedSnackBar(
      tone: copied ? ActionTone.info : ActionTone.danger,
      content: Text(
        strings.text(
          'profile.visitor.actions.${copied ? 'copied' : 'copyFailed'}',
        ),
      ),
    ),
  );
  return copied;
}
