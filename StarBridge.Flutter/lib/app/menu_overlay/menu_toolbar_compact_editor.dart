import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../platform/window/menu_toolbar_preferences.dart';
import '../localization/app_strings.dart';
import 'menu_bridge_style.dart';
import 'menu_compact_controls.dart';
import 'menu_dock_capacity.dart';
import 'tools/menu_tool_descriptor.dart';
import 'tools/menu_tools.dart';

/// D387: the in-game 常用栏 settings, drawn with the menu's light controls
/// (D378 preview). The client's settings page keeps [MenuToolbarEditor].
class MenuToolbarCompactEditor extends StatelessWidget {
  const MenuToolbarCompactEditor({
    super.key,
    required this.value,
    required this.onChanged,
    this.capabilities = const MenuToolCapabilities(localTools: true),
    this.hangarWidgetShown,
    this.onHangarWidget,
  });
  final MenuToolbarPreferences value;
  final ValueChanged<MenuToolbarPreferences> onChanged;
  final MenuToolCapabilities capabilities;
  final bool? hangarWidgetShown;
  final ValueChanged<bool>? onHangarWidget;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    String t(String key) => strings.text('menu.toolbar.$key');
    final ink = MenuBridgeColors.of(context);
    final layout = MenuDockLayout.of(
      value,
      capabilities,
      menuScreenWidth(context),
    );
    final known = value.order.where(menuToolsById.containsKey).toList();
    void move(String id, String before) {
      if (id == before) return;
      final order = [...known]..remove(id);
      order.insert(order.indexOf(before), id);
      var index = 0;
      onChanged(
        value.copyWith(
          order: [
            for (final item in value.order)
              if (menuToolsById.containsKey(item)) order[index++] else item,
          ],
        ),
      );
    }

    void earlier(String id) {
      final at = known.indexOf(id);
      if (at > 0) move(id, known[at - 1]);
    }

    void setPinned(String id, bool pinned) => onChanged(
      value.copyWith(
        hidden: pinned
            ? value.hidden.where((item) => item != id).toList()
            : [...value.hidden, id],
      ),
    );

    final rows = <Widget>[
      for (final id in known)
        _ToolRow(
          key: ValueKey('menu-toolbar-item-$id'),
          id: id,
          tool: menuToolsById[id]!,
          title: strings.text(menuToolsById[id]!.titleKey),
          pinned: !value.hidden.contains(id),
          lockedText: id == 'hud' ? strings.text('menu.allTools.fixed') : null,
          pinLabel: strings.text('menu.allTools.onToolbar'),
          unpinLabel: strings.text('menu.allTools.offToolbar'),
          earlierLabel: t('earlier'),
          onPinned: id == 'hud' ? null : (pinned) => setPinned(id, pinned),
          onEarlier: known.first == id ? null : () => earlier(id),
          onDropBefore: move,
        ),
      _FixedRow(
        title: strings.text('menu.allTools.title'),
        text: strings.text('menu.allTools.fixedLast'),
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MenuCompactCard(
          framed: false,
          showTitle: false,
          title: t('title'),
          hint: strings.text('menu.allTools.compactHint'),
          children: [
            Wrap(
              spacing: 14,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                MenuCompactSegments<String>(
                  key: const ValueKey('menu-toolbar-position'),
                  label: t('position'),
                  value: value.position,
                  options: [('bottom', t('bottom')), ('top', t('top'))],
                  onChanged: (v) => onChanged(value.copyWith(position: v)),
                ),
                MenuCompactSegments<String>(
                  key: const ValueKey('menu-toolbar-density'),
                  label: t('density'),
                  value: value.density,
                  options: [
                    for (final d in const [
                      'compact',
                      'standard',
                      'comfortable',
                    ])
                      (d, t(d)),
                  ],
                  onChanged: (v) => onChanged(value.copyWith(density: v)),
                ),
                MenuCompactCheck(
                  key: const ValueKey('menu-toolbar-labels'),
                  label: t('iconsOnly'),
                  value: value.labels == 'iconsOnly',
                  onChanged: (v) => onChanged(
                    value.copyWith(labels: v ? 'iconsOnly' : 'auto'),
                  ),
                ),
                MenuCompactCheck(
                  key: const ValueKey('menu-toolbar-unread'),
                  label: t('showUnreadBadges'),
                  value: value.showUnreadBadges,
                  onChanged: (v) =>
                      onChanged(value.copyWith(showUnreadBadges: v)),
                ),
                BridgeCaption(
                  strings
                      .text('menu.allTools.capacity')
                      .replaceAll('{capacity}', '${layout.capacity}')
                      .replaceAll(
                        '{count}',
                        '${layout.shown.length + layout.overflow.length}',
                      ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (context, box) {
                final columns = box.maxWidth >= 560 ? 2 : 1;
                final width = (box.maxWidth - 18 * (columns - 1)) / columns;
                return Wrap(
                  spacing: 18,
                  children: [
                    for (final row in rows) SizedBox(width: width, child: row),
                  ],
                );
              },
            ),
            const SizedBox(height: 6),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: BridgeMenuAction(
                key: const Key('menu-toolbar-reset'),
                label: t('reset'),
                onPressed: () {
                  final reset = const MenuToolbarPreferences();
                  var index = 0;
                  onChanged(
                    reset.copyWith(
                      position: value.position,
                      order: [
                        for (final id in value.order)
                          if (menuToolsById.containsKey(id))
                            reset.order[index++]
                          else
                            id,
                        ...reset.order.skip(index),
                      ],
                      hidden: value.hidden
                          .where((id) => !menuToolsById.containsKey(id))
                          .toList(),
                    ),
                  );
                },
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Text(
                  t('reset'),
                  style: TextStyle(fontSize: 12.5, color: ink.blue),
                ),
              ),
            ),
          ],
        ),
        if (onHangarWidget != null && hangarWidgetShown != null) ...[
          const Divider(height: 24),
          MenuCompactCard(
            framed: false,
            title: t('widgets'),
            hint: t('widgetsHint'),
            children: [
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: MenuCompactCheck(
                  key: const ValueKey('menu-toolbar-widget-execHangar'),
                  label: strings.text('execHangar.widgetSettings'),
                  value: hangarWidgetShown!,
                  onChanged: onHangarWidget,
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// About 33 px: grip, 18 px icon, name, and the pin box on the right.
class _ToolRow extends StatelessWidget {
  const _ToolRow({
    super.key,
    required this.id,
    required this.tool,
    required this.title,
    required this.pinned,
    required this.lockedText,
    required this.pinLabel,
    required this.unpinLabel,
    required this.earlierLabel,
    required this.onPinned,
    required this.onEarlier,
    required this.onDropBefore,
  });
  final String id, title, pinLabel, unpinLabel, earlierLabel;
  final MenuToolDescriptor tool;
  final bool pinned;
  final String? lockedText;
  final ValueChanged<bool>? onPinned;
  final VoidCallback? onEarlier;
  final void Function(String id, String before) onDropBefore;

  @override
  Widget build(BuildContext context) {
    final ink = MenuBridgeColors.of(context);
    final row = _RowFrame(
      leading: Draggable<String>(
        data: id,
        feedback: Material(
          type: MaterialType.transparency,
          child: Opacity(
            opacity: .85,
            child: SizedBox(
              width: 220,
              child: _RowFrame(
                leading: const SizedBox(width: 14),
                glyph: tool.icon,
                title: title,
                muted: !pinned,
                trailing: const SizedBox.shrink(),
              ),
            ),
          ),
        ),
        child: MouseRegion(
          cursor: SystemMouseCursors.grab,
          child: Semantics(
            label: earlierLabel,
            customSemanticsActions: onEarlier == null
                ? null
                : {CustomSemanticsAction(label: earlierLabel): onEarlier!},
            child: SizedBox(
              width: 14,
              height: 18,
              child: CustomPaint(painter: _GripPainter(ink.muted)),
            ),
          ),
        ),
      ),
      glyph: tool.icon,
      title: title,
      muted: !pinned,
      trailing: lockedText != null
          ? _FixedText(lockedText!)
          : MenuCompactCheck(
              key: ValueKey('menu-toolbar-visible-$id'),
              label: '$title · ${pinned ? pinLabel : unpinLabel}',
              text: pinned ? pinLabel : unpinLabel,
              value: pinned,
              onChanged: onPinned,
              trailingBoxWidth: _labelColumn,
            ),
    );
    return DragTarget<String>(
      onWillAcceptWithDetails: (details) => details.data != id,
      onAcceptWithDetails: (details) => onDropBefore(details.data, id),
      builder: (context, candidates, _) => DecoratedBox(
        // D1040 甲: the drop target lights up as a whole row.
        decoration: BoxDecoration(
          color: candidates.isEmpty
              ? Colors.transparent
              : ink.blue.withValues(alpha: .18),
          borderRadius: BorderRadius.circular(BridgeRadius.control),
        ),
        child: row,
      ),
    );
  }
}

class _FixedRow extends StatelessWidget {
  const _FixedRow({required this.title, required this.text});
  final String title, text;
  @override
  Widget build(BuildContext context) => _RowFrame(
    leading: const SizedBox(width: 14),
    glyph: MenuGlyph.grid,
    title: title,
    muted: false,
    trailing: _FixedText(text),
  );
}

/// D398: the pin text column. The box sits at the row's right edge and never
/// moves; texts are right-aligned in one column to its left.
const _labelColumn = 112.0;

/// A fixed row's note in the same right-aligned column, where the box would
/// be left empty.
class _FixedText extends StatelessWidget {
  const _FixedText(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    // BridgeMenuAction's own padding around a check, so the columns line up
    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
    child: SizedBox(
      width: _labelColumn + 6 + 14,
      child: Padding(
        padding: const EdgeInsetsDirectional.only(end: 20),
        child: Align(
          alignment: AlignmentDirectional.centerEnd,
          child: BridgeCaption(text),
        ),
      ),
    ),
  );
}

class _RowFrame extends StatelessWidget {
  const _RowFrame({
    required this.leading,
    required this.glyph,
    required this.title,
    required this.muted,
    required this.trailing,
  });
  final Widget leading, trailing;
  final MenuGlyph glyph;
  final String title;
  final bool muted;
  @override
  Widget build(BuildContext context) {
    final ink = MenuBridgeColors.of(context);
    final color = muted ? ink.muted : ink.text;
    return Container(
      constraints: const BoxConstraints(minHeight: 33),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      // D398: no dividers between rows.
      child: Row(
        children: [
          leading,
          const SizedBox(width: 8),
          MenuGlyphView(glyph, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, color: color),
            ),
          ),
          trailing,
        ],
      ),
    );
  }
}

/// Two columns of three dots: the drag handle (no font glyph needed).
class _GripPainter extends CustomPainter {
  const _GripPainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (final x in [size.width * .35, size.width * .7]) {
      for (final y in [
        size.height * .25,
        size.height * .5,
        size.height * .75,
      ]) {
        canvas.drawCircle(Offset(x, y), 1.2, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_GripPainter old) => old.color != color;
}
