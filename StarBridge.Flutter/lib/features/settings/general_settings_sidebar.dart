import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../app/shell/navigation_sidebar_preference.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import 'v2/settings_layout.dart';

class GeneralSettingsSidebar extends StatelessWidget {
  const GeneralSettingsSidebar({super.key});

  @override
  Widget build(BuildContext context) {
    final preference = NavigationSidebarPreferenceScope.maybeOf(context);
    if (preference == null) return const SizedBox.shrink();
    final label = AppStrings.of(context).text('settings.sidebarHoverPeek');
    return ValueListenableBuilder<bool>(
      valueListenable: preference.hoverPeek,
      builder: (context, value, _) => SettingsRow(
        id: 'general-sidebar-hover-peek',
        title: label,
        hint: AppStrings.of(context).text('settings.sidebarHoverPeek.hint'),
        trailing: StarBridgeSwitch(
          controlKey: const Key('general-sidebar-hover-peek'),
          value: value,
          label: label,
          onChanged: (value) => unawaited(preference.setHoverPeek(value)),
        ),
      ),
    );
  }
}
