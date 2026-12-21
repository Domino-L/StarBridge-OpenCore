import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../icons/standard_icon.dart';
import '../tokens/starbridge_tokens.dart';
import 'starbridge_icon_action.dart';
import 'starbridge_text_context_menu.dart';

/// The one search box for lists and pages (D791).
///
/// Searches on Enter ([onSubmitted]) or as you type ([onChanged]); the
/// clear button (×) and Esc empty it. There is no separate submit button.
/// A magnifier sits at the start; the frame turns accent while focused or
/// filled. [shortcutLabel] (e.g. "Ctrl F") shows at the end while empty.
class StarBridgeSearchField extends StatefulWidget {
  const StarBridgeSearchField({
    required this.hint,
    required this.clearLabel,
    this.controller,
    this.focusNode,
    this.onChanged,
    this.onSubmitted,
    this.onCleared,
    this.shortcutLabel,
    this.fieldKey,
    this.clearKey,
    this.enabled = true,
    this.autofocus = false,
    super.key,
  });

  final String hint;
  final String clearLabel;
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  /// After × or Esc emptied the box (onChanged also fires with '').
  final VoidCallback? onCleared;
  final String? shortcutLabel;
  final Key? fieldKey;
  final Key? clearKey;
  final bool enabled;
  final bool autofocus;

  static const height = 36.0;

  @override
  State<StarBridgeSearchField> createState() => _StarBridgeSearchFieldState();
}

class _StarBridgeSearchFieldState extends State<StarBridgeSearchField> {
  TextEditingController? _ownController;
  FocusNode? _ownFocus;

  TextEditingController get _controller =>
      widget.controller ?? (_ownController ??= TextEditingController());
  FocusNode get _focus => widget.focusNode ?? (_ownFocus ??= FocusNode());

  @override
  void dispose() {
    _ownController?.dispose();
    _ownFocus?.dispose();
    super.dispose();
  }

  void _clear() {
    if (_controller.text.isEmpty) return;
    _controller.clear();
    widget.onChanged?.call('');
    widget.onCleared?.call();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final theme = Theme.of(context);
    final controller = _controller;
    final focus = _focus;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _clear},
      child: ListenableBuilder(
        listenable: Listenable.merge([controller, focus]),
        builder: (context, _) {
          final active = focus.hasFocus || controller.text.isNotEmpty;
          final muted = tokens.colors.textSecondary;
          return Container(
            height: StarBridgeSearchField.height,
            padding: EdgeInsetsDirectional.symmetric(
              horizontal: tokens.space.sm,
            ),
            decoration: BoxDecoration(
              borderRadius: tokens.shape.small,
              border: Border.all(
                color: !widget.enabled
                    ? theme.disabledColor
                    : active
                    ? tokens.colors.accent
                    : tokens.surfaces.panel.border,
              ),
            ),
            child: Row(
              children: [
                StandardIcon(
                  StandardIconSemantic.search,
                  size: 18,
                  color: muted,
                ),
                SizedBox(width: tokens.space.xs),
                Expanded(
                  child: TextField(
                    key: widget.fieldKey,
                    contextMenuBuilder: starBridgeTextContextMenu,
                    controller: controller,
                    focusNode: focus,
                    enabled: widget.enabled,
                    autofocus: widget.autofocus,
                    onChanged: widget.onChanged,
                    onSubmitted: widget.onSubmitted,
                    textInputAction: TextInputAction.search,
                    style: theme.textTheme.bodyMedium,
                    // The box above is the frame; the field itself draws none.
                    decoration: InputDecoration(
                      isDense: true,
                      filled: false,
                      contentPadding: EdgeInsets.zero,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      disabledBorder: InputBorder.none,
                      hintText: widget.hint,
                      hintStyle: theme.textTheme.bodyMedium?.copyWith(
                        color: muted,
                      ),
                    ),
                  ),
                ),
                if (controller.text.isNotEmpty)
                  StarBridgeIconAction(
                    controlKey: widget.clearKey,
                    label: widget.clearLabel,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 24,
                      height: 24,
                    ),
                    onActivate: widget.enabled ? (_) => _clear() : null,
                    icon: StandardIcon(
                      StandardIconSemantic.close,
                      size: 16,
                      color: muted,
                    ),
                  )
                else if (widget.shortcutLabel case final shortcut?)
                  ExcludeSemantics(
                    child: Text(
                      shortcut,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: tokens.colors.textDisabled,
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}
