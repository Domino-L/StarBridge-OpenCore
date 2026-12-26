import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_menu_anchor.dart';

import 'package:flutter/material.dart';

import 'management_member_copy.dart';
import 'member_batch_controller.dart';
import 'member_filter_dialog.dart';
import 'organization_holo_choice.dart';

class MemberBatchBar extends StatelessWidget {
  const MemberBatchBar({
    required this.count,
    required this.fleet,
    required this.open,
    required this.cancel,
    super.key,
  });
  final int count;
  final bool fleet;
  final ValueChanged<bool> open;
  final VoidCallback cancel;
  @override
  Widget build(BuildContext context) {
    String t(String key) => managementText(context, key);
    return memberStrip([
      StarBridgeActionButton(
        controlKey: const Key('batch-cancel'),
        minHeight: 32,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        semanticLabel:
            '${t("picked").replaceAll("#", "$count")} ${t("deselect")}',
        onActivate: (_) => cancel(),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            Text(t('picked').replaceAll('#', '$count')),
            const Text('×'),
          ],
        ),
      ),
      StarBridgeMenuAnchor(
        semanticLabel: t('batch'),
        entries: [
          for (final key in ['batchAdd', fleet ? 'batchDrop' : 'batchRemove'])
            StarBridgeMenuEntry(
              id: key,
              label: t(key),
              child: Text(t(key)),
              onActivate: (_) => open(key != 'batchAdd'),
            ),
        ],
        builder: (_, controller, focus, toggle) => StarBridgeActionButton(
          minHeight: 32,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          focusNode: focus,
          onActivate: toggle,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [Text(t('batch')), const Text('▾')],
          ),
        ),
      ),
    ]);
  }
}

class MemberBatchPanel extends StatefulWidget {
  const MemberBatchPanel({
    required this.batch,
    required this.plan,
    required this.secondary,
    required this.fleet,
    required this.close,
    required this.active,
    super.key,
  });
  final MemberBatchController batch;
  final MemberBatchPlan? plan;
  final bool secondary, fleet;
  final VoidCallback close;
  final bool Function() active;
  @override
  State<MemberBatchPanel> createState() => _PanelState();
}

class _PanelState extends State<MemberBatchPanel> {
  final selected = <String>{};
  final preparation = MemberBatchController();
  bool preparing = false, refreshing = false;
  late final plan = widget.plan;
  bool get remove => widget.secondary && !widget.fleet;
  bool active() => mounted && widget.active();
  @override
  void initState() {
    super.initState();
    if (plan?.prepare != null) {
      preparing = true;
      prepare();
    }
  }

  Future<void> prepare() async {
    final p = plan!;
    await preparation.start(p.names, p.locked, (ref, current) async {
      bool valid() => current() && active();
      if (!valid()) return batchResult(BatchStatus.unsent);
      try {
        await p.prepare!(ref, valid);
        return batchResult(valid() ? BatchStatus.success : BatchStatus.unsent);
      } on Object {
        return batchResult(BatchStatus.failure);
      }
    });
    if (!mounted) return;
    for (final ref in [
      ...preparation.refs(BatchStatus.failure),
      ...preparation.refs(BatchStatus.unsent),
    ]) {
      p.locked[ref] = managementText(context, 'readFailed');
    }
    setState(() => preparing = false);
  }

  @override
  void dispose() {
    preparation.dispose();
    if (!_writing) plan?.dispose?.call();
    super.dispose();
  }

  bool _writing = false;
  Future<void> run(bool retry) async {
    final p = plan!;
    final batch = widget.batch;
    if (!active() || batch.busy || refreshing) return;
    Future<BatchResult> send(String ref, bool Function() current) {
      bool valid() => current() && active();
      if (!valid()) return Future.value(batchResult(BatchStatus.unsent));
      return p.write(ref, selected, valid);
    }

    // Keep the per-person controllers alive for receipts already in flight.
    _writing = true;
    try {
      if (retry) {
        await batch.retry(send);
      } else {
        await batch.start(p.names, p.locked, send);
      }
    } finally {
      _writing = false;
      if (!mounted) p.dispose?.call();
    }
    if (active()) {
      setState(() => refreshing = true);
      try {
        await p.finish?.call();
      } finally {
        if (mounted) setState(() => refreshing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.batch,
    builder: (context, _) {
      String t(String key) => managementText(context, key);
      final batch = widget.batch;
      final p = plan;
      final title = t(
        remove
            ? 'batchRemove'
            : widget.secondary
            ? 'batchDrop'
            : 'batchAdd',
      );
      if (batch.results.isNotEmpty || p == null) {
        final groups = <BatchStatus, List<String>>{};
        for (final entry in batch.results.entries) {
          final status = entry.value.status;
          if (batch.busy && status == BatchStatus.unsent) continue;
          (groups[status] ??= []).add(entry.key);
        }
        final headings = {
          for (final status in BatchStatus.values)
            if (groups.containsKey(status))
              status:
                  '${t(status == BatchStatus.skipped ? "skip" : status.name)} ${groups[status]!.length}',
        };
        String detail(String ref) {
          final result = batch.results[ref]!;
          final entries = result.receipts.values;
          final common =
              entries.isNotEmpty &&
              entries.every(
                (r) =>
                    r.status == result.status &&
                    r.reason == entries.first.reason,
              );
          return [
            batch.names[ref]!,
            if (common) ...[
              entries.map((r) => r.label).join('、'),
              if (entries.first.reason.isNotEmpty) entries.first.reason,
            ] else if (entries.isEmpty && result.reason.isNotEmpty)
              result.reason
            else
              for (final r in entries)
                [
                  r.label,
                  t(r.status == BatchStatus.skipped ? 'skip' : r.status.name),
                  if (r.reason.isNotEmpty) r.reason,
                ].join(' '),
          ].join(' · ');
        }

        return memberPanel(
          context,
          title,
          [
            if (batch.busy || refreshing) Text(t('working')),
            if (headings.length > 1 ||
                headings.containsKey(BatchStatus.success))
              Text(headings.values.join(' · ')),
            for (final heading in headings.entries)
              if (heading.key != BatchStatus.success) ...[
                Text(heading.value),
                for (final ref in groups[heading.key]!) Text(detail(ref)),
              ],
          ],
          [
            if (p != null && batch.retryable.isNotEmpty)
              memberButton(
                t('retryFailed'),
                batch.busy || refreshing ? null : () => run(true),
              ),
            memberButton(
              t('done'),
              batch.busy || refreshing ? null : widget.close,
            ),
          ],
        );
      }
      final count = p.names.length - p.locked.length;
      return memberPanel(
        context,
        title,
        [
          if (preparing)
            Text(t('loading'))
          else ...[
            Text(
              t(remove ? 'confirmRemove' : 'picked').replaceAll('#', '$count'),
            ),
            if (!remove) ...[
              Text(t(widget.fleet ? 'multi' : 'single')),
              if (p.options.isEmpty) Text(t('noOptions')),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  children: [
                    for (final e in p.options.entries)
                      OrganizationHoloChoice(
                        label: e.value,
                        selected: selected.contains(e.key),
                        onSelected: (on) => setState(() {
                          if (!widget.fleet) selected.clear();
                          if (on) {
                            selected.add(e.key);
                          } else {
                            selected.remove(e.key);
                          }
                        }),
                      ),
                  ],
                ),
              ),
            ],
            if (p.locked.isNotEmpty) Text(t('skip')),
            for (final e in p.locked.entries)
              Text('${p.names[e.key]} · ${e.value}'),
          ],
        ],
        [
          memberButton(t('cancel'), widget.close),
          memberButton(
            t('confirm'),
            !preparing && count > 0 && (remove || selected.isNotEmpty)
                ? () => run(false)
                : null,
          ),
        ],
      );
    },
  );
}
