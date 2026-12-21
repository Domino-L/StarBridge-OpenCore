import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import 'settings_capability_catalog.dart';
import 'settings_entry_catalog.dart';
import 'settings_entry_dialog.dart';
import 'v2/settings_layout.dart';

/// Keeps the existing entry owner and control key when a capability moves.
class SettingsCapabilityRow extends StatelessWidget {
  const SettingsCapabilityRow({required this.id, super.key});

  final String id;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final capability = SettingsCapabilityCatalog.planned.singleWhere(
      (item) => item.id == id,
    );
    final available = SettingsEntryOverrides.of(context).containsKey(id);
    return SettingsRow(
      key: Key('settings-capability-$id'),
      id: id,
      title: strings.text(capability.titleKey),
      hint: available
          ? settingsEntryText(strings, 'description.$id')
          : strings
                .text('comingSoon.section')
                .replaceAll('{feature}', strings.text(capability.titleKey)),
      enabled: available,
      trailing: available
          ? const SettingsChevron()
          : SettingsValue(
              strings.text('deferredFeature.title'),
              emphasis: false,
            ),
      onActivate: available
          ? (source) => runStarBridgeActivation(
              source,
              () => showSettingsCapabilityEntry(
                context,
                capability,
                source: source,
              ),
            )
          : null,
    );
  }
}
