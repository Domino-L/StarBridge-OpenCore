import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../localization/app_strings.dart';
import 'open_destination_intent.dart';

const localRecordsRoute = '/profile/local-records';

/// Installed by the product composition for an eligible local account.
final class LocalRecordsEntryScope extends InheritedWidget {
  const LocalRecordsEntryScope({
    required this.available,
    required super.child,
    super.key,
  });

  final bool available;

  static bool availableOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<LocalRecordsEntryScope>()
          ?.available ??
      false;

  @override
  bool updateShouldNotify(LocalRecordsEntryScope oldWidget) =>
      oldWidget.available != available;
}

final class LocalRecordsEntry extends StatelessWidget {
  const LocalRecordsEntry({this.kind = StarBridgeActionKind.quiet, super.key});

  final StarBridgeActionKind kind;

  @override
  Widget build(BuildContext context) {
    if (!LocalRecordsEntryScope.availableOf(context)) {
      return const SizedBox.shrink();
    }
    return StarBridgeActionButton(
      controlKey: const Key('open-local-records'),
      kind: kind,
      onActivate: (_) =>
          openLocalRecordsDestination(context, localRecordsRoute),
      child: Text(AppStrings.of(context).text('localRecords.view')),
    );
  }
}

void openLocalRecordsDestination(BuildContext context, String route) {
  Actions.maybeInvoke(context, OpenDestinationIntent(route));
}
