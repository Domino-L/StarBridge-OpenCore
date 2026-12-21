import 'dart:async';

import 'package:flutter/material.dart';

import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';

import 'bridge_contract_records.dart';
import 'contract_records.dart';

/// Supplies row detail, refreshed on account events and session generation changes
/// without polling. Account changes immediately retire all displayed evidence.
class ContractHistoryDetails extends StatefulWidget {
  const ContractHistoryDetails({
    this.session,
    this.port,
    required this.builder,
    super.key,
  });
  final BridgeClientSession? session;
  final ContractRecordsPort? port;
  final Widget Function(List<ContractLogRecord>) builder;

  @override
  State<ContractHistoryDetails> createState() => _ContractHistoryDetailsState();
}

class _ContractHistoryDetailsState extends State<ContractHistoryDetails> {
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
  void didUpdateWidget(ContractHistoryDetails oldWidget) {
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
  Widget build(BuildContext context) => widget.builder(_view.items);
}
