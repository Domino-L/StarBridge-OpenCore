import 'package:flutter/material.dart';

import '../localization/global_quiet_strings.dart';
import 'global_quiet_ui.dart';

List<PopupMenuEntry<String>> globalQuietMenuItems(
  GlobalQuietCopy copy, {
  bool showSettings = false,
  bool showTurnOff = false,
}) => [
  for (final item in [...globalQuietPresets, 'custom'])
    PopupMenuItem(value: item, child: Text(copy.text(item))),
  if (showSettings)
    PopupMenuItem(
      value: 'scheduleLink',
      child: Text(copy.text('scheduleLink')),
    ),
  if (showTurnOff) ...[
    const PopupMenuDivider(),
    PopupMenuItem(value: 'close', child: Text(copy.text('close'))),
  ],
];
