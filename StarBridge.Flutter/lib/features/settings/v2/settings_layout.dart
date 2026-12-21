import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../../design_system/icons/standard_icon.dart';
import '../../../design_system/interaction/starbridge_action_row.dart';
import '../../../design_system/interaction/starbridge_switch.dart';

import '../../../design_system/surfaces/starbridge_surface.dart';
import '../../../design_system/tokens/color_tokens.dart';
import '../../../design_system/tokens/starbridge_tokens.dart';

/// Settings v2 layout (0.7.4.2): page title + one line, small group headings
/// outside the cards, one row grammar inside. At most 760 wide, centred in
/// the space right of the settings rail (wide windows no longer leave the
/// column stuck to the rail).
const settingsContentMaxWidth = 760.0;
const settingsPagePadding = EdgeInsetsDirectional.fromSTEB(40, 28, 40, 40);
const settingsRowMinHeight = 56.0;

/// Below this row width the trailing control moves under the title.
const settingsRowInlineMinWidth = 480.0;

/// Key of a row's root, used by search to scroll to and highlight it.
Key settingsRowKey(String id) => ValueKey('settings-row-$id');

/// Which row (if any) search just opened; rows read it to draw the highlight.
class SettingsRowHighlight extends InheritedWidget {
  const SettingsRowHighlight({
    required this.rowId,
    required super.child,
    super.key,
  });

  final String? rowId;

  static String? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsRowHighlight>()?.rowId;

  @override
  bool updateShouldNotify(SettingsRowHighlight oldWidget) =>
      oldWidget.rowId != rowId;
}

class SettingsPageLayout extends StatelessWidget {
  const SettingsPageLayout({
    required this.title,
    required this.children,
    this.description,
    this.status,
    this.header,
    this.leading,
    this.embedded = false,
    this.controller,
    super.key,
  });

  final String title;
  final String? description;

  /// A reserved line under the description (saving / failure), kept so
  /// controls do not jump when it appears.
  final Widget? status;
  final Widget? header;

  /// Sits right before the title on the same line (e.g. an organisation avatar).
  final Widget? leading;

  /// A pane inside another settings workspace shares its vertical insets.
  /// Its compact header sits alongside the title.
  final bool embedded;
  final List<Widget> children;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final theme = Theme.of(context);
    final text = Text(title, style: theme.textTheme.headlineSmall);
    final heading = leading == null
        ? text
        : Row(
            children: [
              leading!,
              SizedBox(width: tokens.space.sm),
              Expanded(child: text),
            ],
          );
    return SingleChildScrollView(
      controller: controller,
      padding: embedded
          ? EdgeInsetsDirectional.symmetric(
              horizontal: settingsPagePadding.start,
            )
          : settingsPagePadding,
      child: Align(
        alignment: AlignmentDirectional.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: settingsContentMaxWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (embedded && header != null)
                Row(
                  children: [
                    header!,
                    SizedBox(width: tokens.space.md),
                    Expanded(child: heading),
                  ],
                )
              else ...[
                if (header != null) ...[
                  header!,
                  SizedBox(height: tokens.space.lg),
                ],
                heading,
              ],
              if (description case final text?) ...[
                SizedBox(height: tokens.space.xxs),
                Text(
                  text,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: tokens.colors.textSecondary,
                  ),
                ),
              ],
              ?status,
              for (final child in children) ...[
                SizedBox(height: tokens.space.xl),
                child,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A group: small heading outside the card, rows inside with hairlines,
/// optional footnote under the card.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({
    required this.rows,
    this.title,
    this.footnote,
    this.footnoteWarning = false,
    super.key,
  });

  final String? title;
  final List<Widget> rows;
  final String? footnote;

  /// The footnote reports a failure (e.g. a change that could not be saved)
  /// and is drawn in the warning colour so it is not missed.
  final bool footnoteWarning;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final theme = Theme.of(context);
    final visible = rows.where((row) => row is! SizedBox).toList();
    if (visible.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title case final heading?)
          Padding(
            padding: EdgeInsetsDirectional.only(
              start: tokens.space.xxs,
              bottom: tokens.space.xs,
            ),
            child: Semantics(
              header: true,
              child: Text(
                heading,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: tokens.colors.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        StarBridgeSurface(
          role: SurfaceRole.panel,
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < visible.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    indent: tokens.space.md,
                    endIndent: tokens.space.md,
                    color: theme.dividerColor,
                  ),
                visible[i],
              ],
            ],
          ),
        ),
        if (footnote case final note?)
          Padding(
            padding: EdgeInsetsDirectional.only(
              start: tokens.space.xxs,
              top: tokens.space.xs,
            ),
            child: Text(
              note,
              style: theme.textTheme.bodySmall?.copyWith(
                color: footnoteWarning
                    ? tokens.colors.warning
                    : tokens.colors.textSecondary,
              ),
            ),
          ),
      ],
    );
  }
}

/// A non-row line inside a group card (status, failure, loading, a nested
/// section): on the row inset so it lines up with the row titles instead of
/// sitting on the card edge.
class SettingsGroupNote extends StatelessWidget {
  const SettingsGroupNote({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final space = context.tokens.space;
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(space.md, 12, space.md, 12),
      child: Align(alignment: AlignmentDirectional.centerStart, child: child),
    );
  }
}

/// A group whose body is one block rather than rows (game status, log
/// picker): the same title, card and footnote as [SettingsGroup].
class SettingsGroupCard extends StatelessWidget {
  const SettingsGroupCard({
    required this.title,
    required this.child,
    this.footnote,
    super.key,
  });

  final String title;
  final String? footnote;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall?.copyWith(
      color: tokens.colors.textSecondary,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsetsDirectional.only(
            start: tokens.space.xxs,
            bottom: tokens.space.xs,
          ),
          child: Semantics(
            header: true,
            child: Text(
              title,
              style: theme.textTheme.labelLarge?.copyWith(
                color: tokens.colors.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        StarBridgeSurface(
          role: SurfaceRole.panel,
          padding: EdgeInsets.all(tokens.space.md),
          child: child,
        ),
        if (footnote case final note?)
          Padding(
            padding: EdgeInsetsDirectional.only(
              start: tokens.space.xxs,
              top: tokens.space.xs,
            ),
            child: Text(note, style: small),
          ),
      ],
    );
  }
}

/// The one row grammar: title + at most one hint line on the left, the
/// control on the right; wide controls go under the title, full width.
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    required this.title,
    this.id,
    this.hint,
    this.hintKey,
    this.hintMaxLines,
    this.hintColor,
    this.trailing,
    this.below,
    this.enabled = true,
    this.onActivate,
    this.controlKey,
    super.key,
  });

  /// Makes the whole row a target (rows that open a page or a dialog).
  final ValueChanged<InteractionSource>? onActivate;

  /// Key on the focusable row control (for tests and focus lookups).
  final Key? controlKey;

  /// Search target id (the control key name, e.g. `general-holiday-appearance`).
  final String? id;
  final String title;
  final String? hint;

  /// Key on the hint text (status lines that tests read).
  final Key? hintKey;
  final int? hintMaxLines;
  final Color? hintColor;
  final Widget? trailing;
  final Widget? below;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final theme = Theme.of(context);
    final highlighted = id != null && SettingsRowHighlight.of(context) == id;
    final titleColor = enabled
        ? tokens.colors.textPrimary
        : tokens.colors.textDisabled;
    final labelLines = <Widget>[
      Text(
        title,
        style: theme.textTheme.bodyLarge?.copyWith(color: titleColor),
      ),
      if (hint case final text?) ...[
        const SizedBox(height: 2),
        Text(
          text,
          key: hintKey,
          maxLines: hintMaxLines,
          overflow: hintMaxLines == null ? null : TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(
            color: hintColor ?? tokens.colors.textSecondary,
          ),
        ),
      ],
    ];
    Widget buildBody(Widget? rowControl) => Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        tokens.space.md,
        12,
        tokens.space.md,
        12,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, box) {
              final label = Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: labelLines,
              );
              final control = rowControl;
              // Narrow windows and large text: the control goes under the
              // title instead of squeezing it.
              if (control != null && box.maxWidth < settingsRowInlineMinWidth) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    label,
                    SizedBox(height: tokens.space.sm),
                    control,
                  ],
                );
              }
              return ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: settingsRowMinHeight - 24,
                ),
                child: Row(
                  children: [
                    Expanded(child: label),
                    if (control != null) ...[
                      SizedBox(width: tokens.space.lg),
                      control,
                    ],
                  ],
                ),
              );
            },
          ),
          if (below case final wide?) ...[
            SizedBox(height: tokens.space.sm),
            wide,
          ],
        ],
      ),
    );
    // A switch row toggles from anywhere on the row, like the old tiles.
    final control = trailing;
    return AnimatedContainer(
      key: id == null ? null : settingsRowKey(id!),
      duration: tokens.motion.surfaceEnter,
      decoration: BoxDecoration(
        color: highlighted ? tokens.colors.accentSoft : null,
        borderRadius: tokens.shape.small,
      ),
      // Let the switch own the entire row's focus, label and toggled state.
      // Its decorative face must not expose a second reader action.
      child: onActivate == null && control is StarBridgeSwitch
          ? StarBridgeSwitch.tile(
              key: control.key,
              controlKey: control.controlKey,
              value: control.value,
              label: title,
              subtitle: hint,
              activeTrackColor: control.activeTrackColor,
              onChanged: enabled ? control.onChanged : null,
              rowBuilder: buildBody,
            )
          : onActivate == null
          ? buildBody(control)
          : _RowTarget(
              live: enabled,
              child: StarBridgeActionRow(
                controlKey: controlKey,
                baseRadius: tokens.shape.radiusSmall,
                semanticLabel: title,
                onActivate: (_, source) {
                  if (enabled) onActivate?.call(source);
                },
                child: buildBody(control),
              ),
            ),
    );
  }
}

/// Last row of a group: secondary rows fold away under "更多 · N 项" and
/// open in place.
class SettingsMoreRows extends StatefulWidget {
  const SettingsMoreRows({
    required this.label,
    required this.countLabel,
    required this.rows,
    this.initiallyOpen = false,
    super.key,
  });

  final String label;

  /// Already localized, e.g. "2 项" / "2 items".
  final String countLabel;
  final List<Widget> rows;
  final bool initiallyOpen;

  @override
  State<SettingsMoreRows> createState() => _SettingsMoreRowsState();
}

class _SettingsMoreRowsState extends State<SettingsMoreRows> {
  late bool _open = widget.initiallyOpen;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final target = SettingsRowHighlight.of(context);
    if (target != null &&
        widget.rows.whereType<SettingsRow>().any((row) => row.id == target)) {
      _open = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StarBridgeActionRow(
          baseRadius: tokens.shape.radiusSmall,
          semanticLabel: '${widget.label} ${widget.countLabel}',
          onActivate: (_, _) => setState(() => _open = !_open),
          child: Padding(
            padding: EdgeInsetsDirectional.symmetric(
              horizontal: tokens.space.md,
              vertical: 10,
            ),
            child: Row(
              children: [
                Text(
                  widget.label,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: tokens.colors.accent,
                  ),
                ),
                SizedBox(width: tokens.space.xs),
                Text(
                  widget.countLabel,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.colors.textSecondary,
                  ),
                ),
                const Spacer(),
                StandardIcon(
                  _open
                      ? StandardIconSemantic.expandLess
                      : StandardIconSemantic.expandMore,
                  size: 20,
                  color: tokens.colors.textSecondary,
                ),
              ],
            ),
          ),
        ),
        if (_open)
          for (final row in widget.rows) ...[
            Divider(
              height: 1,
              indent: tokens.space.md,
              endIndent: tokens.space.md,
              color: theme.dividerColor,
            ),
            row,
          ],
      ],
    );
  }
}

/// Trailing read-only value (a total, a path, a current choice).
class SettingsValue extends StatelessWidget {
  const SettingsValue(
    this.value, {
    this.emphasis = true,
    this.textKey,
    super.key,
  });
  final String value;
  final bool emphasis;
  final Key? textKey;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final theme = Theme.of(context);
    return Text(
      value,
      key: textKey,
      style: emphasis
          ? theme.textTheme.bodyLarge?.copyWith(
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            )
          : theme.textTheme.bodyMedium?.copyWith(
              color: tokens.colors.textSecondary,
            ),
    );
  }
}

/// Chevron (with an optional current value) for rows that open something.
class SettingsChevron extends StatelessWidget {
  const SettingsChevron({this.value, super.key});
  final String? value;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (value case final text?)
          Text(
            text,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: tokens.colors.textSecondary),
          ),
        SizedBox(width: tokens.space.xs),
        StandardIcon(
          StandardIconSemantic.chevronRight,
          size: 20,
          color: tokens.colors.textSecondary,
        ),
      ],
    );
  }
}

/// The mounted row with [id] under [context], for scrolling to it.
BuildContext? settingsRowContext(BuildContext context, String id) {
  final key = settingsRowKey(id);
  BuildContext? found;
  void visit(Element element) {
    if (found != null) return;
    if (element.widget.key == key) {
      found = element;
      return;
    }
    element.visitChildElements(visit);
  }

  context.visitChildElements(visit);
  return found;
}

/// Keeps the same widget tree whether the row can be activated or not, so
/// its switch is not remounted while a save disables it (D571).
class _RowTarget extends StatelessWidget {
  const _RowTarget({required this.live, required this.child});
  final bool live;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !live,
    child: ExcludeFocus(excluding: !live, child: child),
  );
}
