import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../app/localization/contract_collaboration_strings.dart';
import '../../design_system/surfaces/starbridge_surface.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';
import '../notifications/notification_time.dart';
import 'bridge_contract_records.dart';
import 'contract_records.dart';

/// A read-only list, refreshed on account events and session generation changes
/// without polling. Account changes immediately retire all displayed evidence.
class ContractRecordsPanel extends StatefulWidget {
  const ContractRecordsPanel({this.session, this.port, super.key});
  final BridgeClientSession? session;
  final ContractRecordsPort? port;

  @override
  State<ContractRecordsPanel> createState() => _ContractRecordsPanelState();
}

class _ContractRecordsPanelState extends State<ContractRecordsPanel> {
  ContractRecordsView _view = const ContractRecordsView('loading');
  StreamSubscription<BridgeEnvelope>? _events;
  VoidCallback? _removeGeneration;
  int? _accountEventGeneration;
  int _epoch = 0;

  void _connect() {
    _removeGeneration = widget.session?.observeGenerationChanges((
      generation,
      fromAccountEvent,
    ) {
      if (fromAccountEvent) _accountEventGeneration = generation;
      _invalidate();
    });
    _events = widget.session?.events.listen((event) {
      // The session observes this event synchronously before forwarding it.
      if (event.name == 'account.changed' &&
          event.sessionGeneration == _accountEventGeneration) {
        _accountEventGeneration = null;
        return;
      }
      if (event.name == 'account.changed' ||
          event.name == 'bootstrap.invalidated') {
        _invalidate();
      }
    });
    unawaited(_read());
  }

  // Every invalidation retires the read in flight: one arriving mid-read may
  // describe newer state. The generation + account.changed pair of a single
  // switch is already collapsed above.
  void _invalidate() {
    _epoch++;
    setState(() => _view = const ContractRecordsView('loading'));
    unawaited(_read());
  }

  Future<void> _read() async {
    final epoch = _epoch;
    try {
      final port =
          widget.port ??
          (widget.session == null
              ? null
              : BridgeContractRecords(widget.session!));
      final view =
          await port?.read() ?? const ContractRecordsView('unavailable');
      if (mounted && epoch == _epoch) setState(() => _view = view);
    } on Object {
      if (mounted && epoch == _epoch) {
        setState(() => _view = const ContractRecordsView('unavailable'));
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _connect();
  }

  @override
  void didUpdateWidget(ContractRecordsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session || oldWidget.port != widget.port) {
      _epoch++;
      _removeGeneration?.call();
      _accountEventGeneration = null;
      unawaited(_events?.cancel());
      _view = const ContractRecordsView('loading');
      _connect();
    }
  }

  @override
  void dispose() {
    _epoch++;
    _removeGeneration?.call();
    unawaited(_events?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context), tokens = context.tokens;
    String text(String key) => strings.text('contractCollaboration.$key');
    return StarBridgeSurface(
      key: const Key('game-log-contract-records'),
      role: SurfaceRole.panel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            text('recordsTitle'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          SizedBox(height: tokens.space.md),
          if (_view.state != 'ready' || _view.items.isEmpty)
            Text(
              text(switch (_view.state) {
                'ready' => 'recordsEmpty',
                'loading' => 'recordsLoading',
                'signedOut' => 'recordsSignedOut',
                _ => 'recordsUnavailable',
              }),
            ),
          for (final (index, row) in _view.items.indexed) ...[
            if (index > 0) const Divider(height: 1),
            Builder(
              builder: (context) {
                final copy = contractCollaborationCopy(
                  strings,
                  kind: row.kind,
                  count: row.count,
                  contract: row.contractTitle,
                  displayName: row.displayName,
                  elapsedSeconds: row.elapsedSeconds,
                  joined: row.joined,
                  previousSeconds: row.previousSeconds,
                );
                return ListTile(
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  contentPadding: EdgeInsets.zero,
                  title: Text(copy.$1),
                  subtitle: copy.$2.isEmpty ? null : Text(copy.$2),
                  trailing: Text(
                    noticeTimeText(
                      Localizations.localeOf(context),
                      row.createdAt,
                      DateTime.now(),
                    ),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}
