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
    Widget entry(bool enabled) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StarBridgeActionButton(
          controlKey: const Key('first-use-account-entry'),
          kind: StarBridgeActionKind.secondary,
          onActivate: enabled && open != null ? (_) => open(context) : null,
          child: Text(copy.text('entry')),
        ),
        if (!enabled || open == null) Text(copy.text('setupEntryUnavailable')),
      ],
    );
    return available == null || open == null
        ? entry(false)
        : ValueListenableBuilder<bool>(
            valueListenable: available,
            builder: (_, enabled, _) => entry(enabled),
          );
  }
}
