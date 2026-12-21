import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import 'onboarding_copy.dart';

import '../../shared/release/official_client_profile.dart';

/// Borrows the primary window's setup route. It owns no account or data.
final class FirstUseSetupEntry extends InheritedWidget {
  const FirstUseSetupEntry({
    required this.open,
    this.manualEntryAvailable,
    required super.child,
    super.key,
  });
  final Future<void> Function(BuildContext)? open;
  final ValueListenable<bool>? manualEntryAvailable;
  static ValueListenable<bool>? manualAvailabilityOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<FirstUseSetupEntry>()
          ?.manualEntryAvailable;
  static Future<void> Function(BuildContext)? of(BuildContext context) =>
      OfficialClientProfile.firstUseGuide
      ? context.dependOnInheritedWidgetOfExactType<FirstUseSetupEntry>()?.open
      : null;
  @override
  bool updateShouldNotify(FirstUseSetupEntry oldWidget) =>
      oldWidget.open != open ||
      oldWidget.manualEntryAvailable != manualEntryAvailable;
}

class FirstUseSetupShortcut extends StatelessWidget {
  const FirstUseSetupShortcut({super.key});

  @override
  Widget build(BuildContext context) {
    final copy = OnboardingCopy(Localizations.localeOf(context));
    final open = FirstUseSetupEntry.of(context);
    final available = FirstUseSetupEntry.manualAvailabilityOf(context);
    // Hidden once this device no longer needs first-use setup (user 12-10).
    if (available == null || open == null) return const SizedBox.shrink();
    return ValueListenableBuilder<bool>(
      valueListenable: available,
      builder: (_, enabled, _) => !enabled
          ? const SizedBox.shrink()
          : StarBridgeActionButton(
              controlKey: const Key('first-use-account-entry'),
              kind: StarBridgeActionKind.secondary,
              onActivate: (_) => open(context),
              child: Text(copy.text('entry')),
            ),
    );
  }
}
