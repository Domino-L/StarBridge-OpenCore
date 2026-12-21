import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/surfaces/starbridge_surface.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'account_models.dart';

/// One label/value cell of the strip under the account header.
class AccountHeaderCell extends StatefulWidget {
  const AccountHeaderCell({
    required this.label,
    required this.value,
    required this.color,
    this.onTap,
    super.key,
  });

  final String label;
  final String value;
  final Color color;
  final VoidCallback? onTap;

  @override
  State<AccountHeaderCell> createState() => _AccountHeaderCellState();
}

class _AccountHeaderCellState extends State<AccountHeaderCell> {
  var _focused = false;

  @override
  Widget build(BuildContext context) {
    final label = widget.label, value = widget.value, color = widget.color;
    final onTap = widget.onTap;
    final t = context.tokens;
    final theme = Theme.of(context).textTheme;
    final content = Padding(
      padding: EdgeInsets.symmetric(
        horizontal: t.space.md,
        vertical: t.space.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.bodySmall?.copyWith(color: t.colors.textSecondary),
          ),
          SizedBox(height: t.space.xxs),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.bodyMedium?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return content;
    // Keyboard focus draws the shared focus ring over the cell, without
    // moving its text; pointer use never shows it.
    final ring =
        _focused &&
        FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
    return InkWell(
      onTap: onTap,
      focusColor: Colors.transparent,
      onFocusChange: (value) => setState(() => _focused = value),
      child: Container(
        foregroundDecoration: ring
            ? BoxDecoration(
                border: Border.all(
                  color: t.colors.focusRing,
                  width: t.stroke.focusWidth,
                ),
              )
            : null,
        child: content,
      ),
    );
  }
}

/// RSI identity in the strip, from the account projection.
class AccountIdentityHeaderCell extends StatelessWidget {
  const AccountIdentityHeaderCell({required this.identity, super.key});

  final AccountIdentityProjection identity;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final strings = AppStrings.of(context);
    final (key, color) = switch (identity.state) {
      AccountIdentityState.match => ('match', t.colors.success),
      AccountIdentityState.mismatch => ('mismatch', t.colors.warning),
      AccountIdentityState.awaitingGameIdentity ||
      AccountIdentityState.verificationRequired ||
      AccountIdentityState.verificationPending => ('pending', t.colors.warning),
      AccountIdentityState.reverifyRequired => ('reverify', t.colors.warning),
      AccountIdentityState.revoked => ('revoked', t.colors.danger),
      _ => ('unknown', t.colors.textSecondary),
    };
    return AccountHeaderCell(
      key: const Key('account-header-identity'),
      label: strings.text('account.header.identity'),
      value: strings.text('account.header.identity.$key'),
      color: color,
    );
  }
}

/// Cells side by side with hairline dividers; two per row when narrow.
class AccountHeaderStrip extends StatelessWidget {
  const AccountHeaderStrip({required this.cells, super.key});

  final List<Widget> cells;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final line = BorderSide(
      color: t.surfaces.raised.border,
      width: t.stroke.hairline,
    );
    return DecoratedBox(
      key: const Key('account-header-strip'),
      decoration: BoxDecoration(
        color: t.surfaces.ground.fill.withValues(alpha: 0.35),
        border: Border(top: line),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final perRow = constraints.maxWidth < 640 ? 2 : cells.length;
          final width = (constraints.maxWidth / perRow).floorToDouble();
          return Wrap(
            children: [
              for (final (i, cell) in cells.indexed)
                Container(
                  width: width,
                  decoration: BoxDecoration(
                    border: Border(
                      left: i % perRow == 0 ? BorderSide.none : line,
                      top: i >= perRow ? line : BorderSide.none,
                    ),
                  ),
                  child: cell,
                ),
            ],
          );
        },
      ),
    );
  }
}

/// The account header frame: raised surface with a soft accent wash and a
/// left accent edge; [strip] sits flush along the bottom.
class AccountHeroFrame extends StatelessWidget {
  const AccountHeroFrame({
    required this.child,
    this.strip,
    this.padding,
    super.key,
  });

  final Widget child;
  final Widget? strip;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final radius = t.shape.medium;
    return StarBridgeSurface(
      role: SurfaceRole.raised,
      padding: EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: radius,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: AlignmentDirectional.centerStart,
              end: AlignmentDirectional.centerEnd,
              colors: [
                t.colors.accentSoft.withValues(alpha: t.isDark ? 0.75 : 0.9),
                t.colors.accentSoft.withValues(alpha: 0),
              ],
              stops: const [0, 0.6],
            ),
            border: BorderDirectional(
              start: BorderSide(color: t.colors.accent, width: t.stroke.strong),
            ),
          ),
          // D839 banner (user 12-12 "横幅可以加上点光"): a soft light behind
          // the avatar, under the content.
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const AlignmentDirectional(
                  -0.92,
                  -0.35,
                ).resolve(Directionality.of(context)),
                radius: 1.1,
                colors: [
                  t.colors.accent.withValues(alpha: t.isDark ? 0.22 : 0.14),
                  t.colors.accent.withValues(alpha: 0),
                ],
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding:
                      padding ??
                      EdgeInsets.symmetric(
                        horizontal: t.space.xl,
                        vertical: t.space.xl,
                      ),
                  child: child,
                ),
                ?strip,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
