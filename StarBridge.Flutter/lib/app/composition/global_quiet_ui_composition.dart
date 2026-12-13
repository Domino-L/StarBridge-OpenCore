import 'package:flutter/widgets.dart';

import '../global_quiet/global_quiet_source.dart';
import '../global_quiet/global_quiet_ui.dart';

Widget composeGlobalQuietSettingsScope({
  required GlobalQuietSource source,
  required Widget child,
}) => GlobalQuietUiScope(source: source, child: child);
