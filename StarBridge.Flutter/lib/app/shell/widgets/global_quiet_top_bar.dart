import 'dart:async';

import 'package:flutter/material.dart';

import '../../../design_system/interaction/starbridge_action_button.dart';
import '../../../design_system/interaction/starbridge_menu_anchor.dart';
import '../../../design_system/interaction/starbridge_snack_bar.dart';
import '../../../design_system/interaction/starbridge_tooltip.dart';
import '../../../platform/window/native_viewport_visibility.dart';

import '../../../design_system/icons/icon_semantic.dart';
import '../../../design_system/icons/starbridge_icon.dart';
import '../../../design_system/tokens/starbridge_tokens.dart';
import '../../global_quiet/global_quiet_custom_dialog.dart';
import '../../global_quiet/global_quiet_source.dart';
import '../../global_quiet/global_quiet_ui.dart';
import '../../localization/global_quiet_strings.dart';

class GlobalQuietTopBar extends StatefulWidget {
  const GlobalQuietTopBar({required this.source, super.key});

  final GlobalQuietSource source;

  @override
  State<GlobalQuietTopBar> createState() => _GlobalQuietTopBarState();
}

class _GlobalQuietTopBarState extends State<GlobalQuietTopBar> {
  bool _busy = false;

  Future<void> _select(String choice) async {
    if (_busy) return;
    setState(() => _busy = true);
    final source = widget.source;
    try {
      if (choice == 'close') {
        await source.turnOff();
      } else if (choice == 'custom') {
        final selection = await showGlobalQuietCustomDialog(context);
        if (mounted && identical(source, widget.source) && selection != null) {
          await selection.activate(source);
        }
      } else {
        await source.turnOn(GlobalQuietDuration.preset(choice));
      }
    } on Object {
      if (mounted && ScaffoldMessenger.maybeOf(context) != null) {
        showStarBridgeSnackBar(
          context,
          SnackBar(content: Text(GlobalQuietCopy.of(context).text('failed'))),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<GlobalQuietState>(
        valueListenable: widget.source,
        builder: (context, state, _) {
          if (!widget.source.available || !state.active) {
            return const SizedBox.shrink();
          }
          final copy = GlobalQuietCopy.of(context);
          final until = state.untilUtc;
          final label = [
            copy.text('title'),
            if (until != null)
              quietDeadline(
                copy,
                until,
                scheduled: state.reason == GlobalQuietReason.schedule,
              ),
          ].join(' · ');
          final tokens = context.tokens;
          // The shared menu (反馈 10): same surface colour, row height and
          // keyboard rules as every other dropdown; was a Material popup.
          return Padding(
            padding: const EdgeInsetsDirectional.only(end: 6),
            child: StarBridgeTooltip(
              message: label,
              consumeEscape: false,
              child: NativeViewportMenu(
                builder: (onOpen, onClose) => StarBridgeMenuAnchor(
                  enabled: !_busy,
                  semanticLabel: label,
                  onOpen: onOpen,
                  onClose: onClose,
                  entries: [
                    for (final item in [...globalQuietPresets, 'custom'])
                      StarBridgeMenuEntry(
                        id: 'global-quiet-$item',
                        label: copy.text(item),
                        onActivate: (_) => unawaited(_select(item)),
                        child: Text(copy.text(item)),
                      ),
                    StarBridgeMenuEntry(
                      id: 'global-quiet-close',
                      label: copy.text('close'),
                      group: 'close',
                      onActivate: (_) => unawaited(_select('close')),
                      child: Text(copy.text('close')),
                    ),
                  ],
                  builder: (context, controller, focus, toggle) =>
                      StarBridgeActionButton(
                        controlKey: const Key('global-quiet-top-bar'),
                        focusNode: focus,
                        kind: StarBridgeActionKind.quiet,
                        onActivate: _busy ? null : toggle,
                        minHeight: 0,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        nativeStyle: ButtonStyle(
                          minimumSize: const WidgetStatePropertyAll(Size.zero),
                          padding: const WidgetStatePropertyAll(
                            EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          ),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: const WidgetStatePropertyAll(StadiumBorder()),
                          backgroundColor: WidgetStatePropertyAll(
                            tokens.surfaces.selected.fill,
                          ),
                          foregroundColor: WidgetStatePropertyAll(
                            tokens.colors.textPrimary,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const StarBridgeIcon(
                              StarBridgeIconSemantic.quiet,
                              size: 13,
                            ),
                            const SizedBox(width: 5),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 156),
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.labelSmall,
                              ),
                            ),
                          ],
                        ),
                      ),
                ),
              ),
            ),
          );
        },
      );
}
