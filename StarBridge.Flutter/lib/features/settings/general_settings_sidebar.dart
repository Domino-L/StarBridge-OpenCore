import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../app/shell/navigation_sidebar_preference.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import '../../design_system/tokens/starbridge_tokens.dart';

class GeneralSettingsSidebar extends StatelessWidget {
  const GeneralSettingsSidebar({super.key});

  @override
  Widget build(BuildContext context) {
    final preference = NavigationSidebarPreferenceScope.maybeOf(context);
    if (preference == null) return const SizedBox.shrink();
    final label = AppStrings.of(context).text('settings.sidebarHoverPeek');
    return ValueListenableBuilder<bool>(
      valueListenable: preference.hoverPeek,
      builder: (context, value, _) => Row(
        children: [
          Expanded(
            child: Text(label, style: Theme.of(context).textTheme.titleMedium),
          ),
          SizedBox(width: context.tokens.space.md),
          StarBridgeSwitch(
            controlKey: const Key('general-sidebar-hover-peek'),
            value: value,
            label: label,
            onChanged: (value) => unawaited(preference.setHoverPeek(value)),
          ),
        ],
      ),
    );
  }
}
