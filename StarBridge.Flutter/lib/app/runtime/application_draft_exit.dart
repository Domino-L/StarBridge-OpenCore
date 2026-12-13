import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_timed_snack_bar.dart';

import '../../shared/draft_flush.dart';
import '../../platform/lifecycle/application_lifecycle_port.dart';
import '../../platform/lifecycle/method_channel_application_lifecycle.dart';
import '../localization/app_strings.dart';

final _confirmations = Expando<ApplicationDraftExit>();

// Native failure/void already settles its own close request with the epoch.
// A generic cancel here could otherwise cancel a newer native round.
Future<void> cancelCloseAfterDraftExit(
  ApplicationLifecyclePort lifecycle,
) async {
  if (lifecycle is! MethodChannelApplicationLifecycle) {
    await lifecycle.cancelCloseRequest();
  }
}

Future<bool> confirmApplicationDraftExit(
  ApplicationLifecyclePort lifecycle,
  BuildContext? context,
) => (_confirmations[lifecycle] ??= ApplicationDraftExit()).confirm(
  lifecycle,
  context,
);

final class ApplicationDraftExit {
  final _confirmation = DraftExitConfirmation();
  int _attempt = 0;
  Future<bool> confirm(
    ApplicationLifecyclePort lifecycle,
    BuildContext? context,
  ) async {
    final attempt = ++_attempt;
    final native = lifecycle is MethodChannelApplicationLifecycle
        ? lifecycle
        : null;
    final epoch = await native?.beginDraftExit();
    bool current() =>
        _attempt == attempt &&
        (native == null || native.isDraftExitCurrent(epoch!));
    if (!current()) return false;
    final saving = _confirmation
        .confirm(
          onFailure: () async {
            if (!current()) return;
            if (native != null) {
              await native.showAfterDraftFailure(epoch!);
              return;
            }
            if (context != null && context.mounted) {
              final revision = DraftFlushRegistry.edits.value;
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                starBridgeTimedSnackBar(
                  content: Text(
                    AppStrings.of(context).text('draft.exit.saveFailed'),
                  ),
                  action: SnackBarAction(
                    label: AppStrings.of(context).text('draft.exit.quitAnyway'),
                    onPressed: () {
                      if (_attempt == attempt &&
                          DraftFlushRegistry.edits.value == revision) {
                        lifecycle.exitApplication();
                      }
                    },
                  ),
                ),
              );
            }
          },
        )
        .then(
          (saved) async =>
              saved &&
              current() &&
              (native == null || await native.completeDraftExit(epoch!)),
        );
    return native == null ? saving : native.waitForDraftExit(epoch!, saving);
  }
}
