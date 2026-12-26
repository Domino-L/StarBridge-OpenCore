import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/routing/exit_application_intent.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';
import '../onboarding/connection_mode_port.dart';
import 'account_models.dart';
import 'account_view_components.dart';

/// Asks the Host to open StarBridge again once this client has exited.
abstract interface class AccountRestartPort {
  bool get available;

  /// Completes once the restart is prepared; throws when it is not.
  Future<void> prepare();
}

final class BridgeAccountRestart implements AccountRestartPort {
  BridgeAccountRestart(this._session);
  final BridgeClientSession _session;

  static const capability = 'application.restart.v1';

  @override
  bool get available => _session.hostCapabilities.contains(capability);

  @override
  Future<void> prepare() async {
    final payload = (await _session.request(
      'application.restart',
      payload: const {'schemaVersion': 1},
      timeout: const Duration(seconds: 35),
    )).payload;
    if (payload.length != 2 ||
        payload['schemaVersion'] != 1 ||
        payload['accepted'] != true) {
      throw const BridgeFormatException('Restart was not confirmed.');
    }
  }
}

/// STUCK-PATHS-0742 #5 (D811 丙, D809 C1): the signed-in account's identity
/// changed while the app ran; only a restart recovers it. The notice says so on
/// top and offers the restart; the rest of the page is greyed and inert, so it
/// does not read as a second problem. Shown for this reason only.
class AccountChangedRestartGate extends StatefulWidget {
  const AccountChangedRestartGate({
    required this.mode,
    required this.child,
    this.restart,
    super.key,
  });

  final ConnectionModeControl? mode;
  final AccountRestartPort? restart;
  final Widget child;

  @override
  State<AccountChangedRestartGate> createState() =>
      _AccountChangedRestartGateState();
}

class _AccountChangedRestartGateState extends State<AccountChangedRestartGate> {
  bool _preparing = false;
  bool _failed = false;

  // Leave guards run first; the Host is asked only once the exit may proceed.
  // A failure keeps this client running.
  void _restart(AccountRestartPort port, InteractionSource source) {
    Actions.maybeInvoke(
      context,
      ExitApplicationIntent(
        source: source,
        beforeExit: () async {
          if (_preparing) return false;
          if (mounted) {
            setState(() {
              _preparing = true;
              _failed = false;
            });
          }
          try {
            await port.prepare();
            return true;
          } on Object {
            if (mounted) {
              setState(() {
                _preparing = false;
                _failed = true;
              });
            }
            return false;
          }
        },
        // Kept open after all, for example to save a draft: offer it again.
        onStayed: () {
          if (mounted && _preparing) setState(() => _preparing = false);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mode = widget.mode;
    if (mode == null) return widget.child;
    return ListenableBuilder(
      listenable: mode,
      child: widget.child,
      builder: (context, child) {
        if (!mode.snapshot.accountChangedNeedsRestart) return child!;
        final port = widget.restart;
        final offered =
            port != null &&
            port.available &&
            Actions.maybeFind<ExitApplicationIntent>(context) != null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AccountMessagePanel(
              key: const Key('account-changed-restart'),
              kind: AccountNoticeKind.warning,
              messageKey: _failed
                  ? 'account.accountChanged.restartFailed'
                  : 'account.accountChanged.restart',
              actionKey: !offered
                  ? null
                  : _preparing
                  ? 'account.accountChanged.restarting'
                  : 'account.accountChanged.restartAction',
              actionBusy: _preparing,
              onActionSource: offered && !_preparing
                  ? (source) => _restart(port, source)
                  : null,
            ),
            SizedBox(height: context.tokens.space.md),
            ExcludeFocus(
              child: ExcludeSemantics(
                child: AbsorbPointer(
                  child: Opacity(opacity: 0.45, child: child),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
