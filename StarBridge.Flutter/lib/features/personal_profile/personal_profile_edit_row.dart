import 'package:flutter/material.dart';

import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/tokens/starbridge_tokens.dart';

/// One line per editor group (user 11-05, plan A): the group, what is chosen
/// in words, the count, and the open/closed mark. Nothing is hidden: the
/// choices are written out, and the group still opens to change them.
class ProfileEditGroupRow extends StatelessWidget {
  const ProfileEditGroupRow({
    required this.title,
    required this.summary,
    required this.open,
    this.count,
    super.key,
  });

  final String title;
  final InlineSpan summary;
  final String? count;
  final bool open;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final theme = Theme.of(context).textTheme;
    final secondary = tokens.colors.textSecondary;
    final choices = Text.rich(
      summary,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: theme.bodyMedium,
    );
    final countText = count == null
        ? null
        : Text(count!, style: theme.bodySmall?.copyWith(color: secondary));
    final mark = StarBridgeIcon(
      open ? StarBridgeIconSemantic.menuDown : StarBridgeIconSemantic.forward,
      color: secondary,
    );
    return Padding(
      padding: EdgeInsets.symmetric(vertical: tokens.space.sm),
      child: LayoutBuilder(
        // A narrow window (or large text) puts the choices under the title.
        builder: (context, box) => box.maxWidth < 520
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(title, style: theme.titleSmall)),
                      SizedBox(width: tokens.space.xs),
                      mark,
                    ],
                  ),
                  SizedBox(height: tokens.space.xxs),
                  choices,
                  ?countText,
                ],
              )
            : Row(
                children: [
                  SizedBox(
                    width: 150,
                    child: Text(title, style: theme.titleSmall),
                  ),
                  SizedBox(width: tokens.space.sm),
                  Expanded(child: choices),
                  if (countText != null) ...[
                    SizedBox(width: tokens.space.sm),
                    countText,
                  ],
                  SizedBox(width: tokens.space.xs),
                  mark,
                ],
              ),
      ),
    );
  }
}

/// A titled part of the editor; the parts share one label column below.
class ProfileEditSection extends StatelessWidget {
  const ProfileEditSection({
    required this.title,
    required this.children,
    super.key,
  });

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Padding(
      padding: EdgeInsets.only(top: tokens.space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.labelLarge
                ?.copyWith(color: tokens.colors.textSecondary),
          ),
          SizedBox(height: tokens.space.xs),
          ...children,
        ],
      ),
    );
  }
}

/// A label in the editor's label column, its content, and an optional
/// control at the end edge (switches line up with the group marks).
class ProfileEditLabeledRow extends StatelessWidget {
  const ProfileEditLabeledRow({
    required this.label,
    this.child,
    this.trailing,
    this.note,
    this.topAligned = false,
    super.key,
  });

  /// For a text field: the label sits on the field's first line, not the
  /// middle of the field and its notes.
  final bool topAligned;

  final String label;
  final Widget? child;
  final Widget? trailing;

  /// A quiet line under the content, in the content column.
  final String? note;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final title = Text(label, style: Theme.of(context).textTheme.titleSmall);
    final noteText = note == null
        ? null
        : Text(
            note!,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: tokens.colors.textSecondary),
          );
    return Padding(
      // A switch carries its own touch height; text rows get the space.
      padding: EdgeInsets.symmetric(
        vertical: trailing == null ? tokens.space.xs : 0,
      ),
      child: LayoutBuilder(
        builder: (context, box) => box.maxWidth < 520
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: title),
                      ?trailing,
                    ],
                  ),
                  if (child != null) ...[
                    SizedBox(height: tokens.space.xxs),
                    child!,
                  ],
                  if (noteText != null) ...[
                    SizedBox(height: tokens.space.xxs),
                    noteText,
                  ],
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: topAligned
                        ? CrossAxisAlignment.start
                        : CrossAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 150,
                        child: topAligned
                            ? Padding(
                                padding: EdgeInsets.only(
                                  top: tokens.space.sm + tokens.space.xxs,
                                ),
                                child: title,
                              )
                            : title,
                      ),
                      SizedBox(width: tokens.space.sm),
                      Expanded(child: child ?? const SizedBox.shrink()),
                      if (trailing != null) ...[
                        SizedBox(width: tokens.space.sm),
                        trailing!,
                      ],
                    ],
                  ),
                  if (noteText != null)
                    Padding(
                      padding: EdgeInsetsDirectional.only(
                        start: 150 + tokens.space.sm,
                        top: tokens.space.xxs,
                      ),
                      child: noteText,
                    ),
                ],
              ),
      ),
    );
  }
}
