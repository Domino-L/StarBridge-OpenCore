import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_checkbox_tile.dart';

final class LocalRecordsOnboardingChoice extends StatelessWidget {
  const LocalRecordsOnboardingChoice({
    required this.locale,
    required this.enabled,
    required this.onChanged,
    super.key,
  });

  final Locale locale;
  final bool enabled;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.resolve(locale);
    return StarBridgeCheckboxTile(
      controlKey: const Key('onboarding-local-records'),
      value: enabled,
      onChanged: onChanged,
      label: strings.text('localRecords.switch'),
      subtitle: strings.text('localRecords.description'),
    );
  }
}
