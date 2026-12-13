import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../global_quiet/global_quiet_custom_dialog.dart';
import '../global_quiet/global_quiet_source.dart';
import '../global_quiet/global_quiet_ui.dart';
import '../localization/global_quiet_strings.dart';

class TrayQuietRow extends StatefulWidget {
  const TrayQuietRow({
    required this.active,
    required this.until,
    required this.onStart,
    required this.onOff,
    required this.onSettings,
    super.key,
  });

  final bool active;
  final DateTime? until;
  final Future<void> Function(GlobalQuietDuration? duration, bool remember)
  onStart;
  final Future<void> Function() onOff, onSettings;

  @override
  State<TrayQuietRow> createState() => _TrayQuietRowState();
}

class _TrayQuietRowState extends State<TrayQuietRow> {
  bool _expanded = false, _custom = false, _busy = false, _failed = false;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _syncTicker();
  }

  @override
  void didUpdateWidget(TrayQuietRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.until != widget.until || oldWidget.active != widget.active) {
      if (widget.active) _expanded = _custom = false;
      _syncTicker();
    }
  }

  void _syncTicker() {
    _ticker?.cancel();
    if (widget.active && widget.until != null) {
      _ticker = Timer.periodic(const Duration(seconds: 15), (_) {
        setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      await action();
      if (mounted) setState(() => _expanded = _custom = false);
    } on Object {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = GlobalQuietCopy.of(context);
    final tokens = context.tokens;
    final until = widget.until;
    final now = DateTime.now();
    final detail = until == null
        ? Text(copy.text('untilOff'))
        : _QuietDetail(
            deadline: quietDeadline(copy, until),
            remaining: until.isAfter(now)
                ? copy.text(
                    'remaining',
                    copy.duration((until.difference(now).inSeconds + 59) ~/ 60),
                  )
                : null,
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.active)
          Material(
            color: tokens.surfaces.selected.fill,
            borderRadius: tokens.shape.small,
            child: ListTile(
              dense: true,
              // Room for the deadline line next to 关闭 at the 336 DIP card.
              minLeadingWidth: 20,
              horizontalTitleGap: 12,
              leading: const StarBridgeIcon(
                StarBridgeIconSemantic.quiet,
                size: 17,
              ),
              title: Text(copy.text('active')),
              subtitle: detail,
              trailing: StarBridgeActionButton(
                controlKey: const Key('tray-quiet-off'),
                kind: StarBridgeActionKind.quiet,
                onActivate: _busy ? null : (_) => _run(widget.onOff),
                child: Text(copy.text('close')),
              ),
            ),
          )
        else
          Material(
            type: MaterialType.transparency,
            child: ListTile(
              key: const Key('tray-quiet-menu'),
              dense: true,
              leading: const StarBridgeIcon(
                StarBridgeIconSemantic.quiet,
                size: 17,
              ),
              title: Text(copy.text('title')),
              trailing: Text('${copy.text('off')}  ›'),
              onTap: _busy
                  ? null
                  : () => setState(() {
                      _expanded = !_expanded;
                      _custom = false;
                    }),
            ),
          ),
        if (_expanded && !_custom)
          Material(
            color: tokens.surfaces.chrome.fill,
            borderRadius: tokens.shape.small,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _item(
                  copy.text('trayStart'),
                  () => _run(() => widget.onStart(null, false)),
                ),
                for (final preset in globalQuietPresets)
                  _item(
                    copy.text(preset),
                    () => _run(
                      () => widget.onStart(
                        GlobalQuietDuration.preset(preset),
                        false,
                      ),
                    ),
                  ),
                const Divider(height: 1),
                _item(
                  copy.text('custom'),
                  () => setState(() => _custom = true),
                ),
                _item(copy.text('scheduleLink'), () => _run(widget.onSettings)),
              ],
            ),
          ),
        if (_expanded && _custom)
          AbsorbPointer(
            absorbing: _busy,
            child: GlobalQuietCustomForm(
              onCancel: () => setState(() => _custom = false),
              onConfirm: (selection) => _run(
                () => widget.onStart(selection.duration, selection.remember),
              ),
            ),
          ),
        if (_failed)
          Text(
            copy.text('failed'),
            style: TextStyle(color: tokens.colors.danger),
          ),
      ],
    );
  }

  Widget _item(String title, VoidCallback onTap) => ListTile(
    dense: true,
    visualDensity: VisualDensity.compact,
    title: Text(title),
    onTap: _busy ? null : onTap,
  );
}

// Deadline and remaining time on one line when both fit; otherwise each part
// on its own line, whole. Never breaks inside a part (no lone "分").
class _QuietDetail extends StatelessWidget {
  const _QuietDetail({required this.deadline, required this.remaining});

  final String deadline;
  final String? remaining;

  @override
  Widget build(BuildContext context) {
    final first = Text(
      deadline,
      key: const Key('tray-quiet-deadline'),
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
    );
    final rest = remaining;
    if (rest == null) return first;
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(
            text: '$deadline · $rest',
            style: DefaultTextStyle.of(context).style,
          ),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout();
        final fits = painter.width <= constraints.maxWidth;
        painter.dispose();
        final second = Text(
          fits ? ' · $rest' : rest,
          key: const Key('tray-quiet-remaining'),
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
        );
        return fits
            ? Row(
                children: [
                  first,
                  Flexible(child: second),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [first, second],
              );
      },
    );
  }
}
