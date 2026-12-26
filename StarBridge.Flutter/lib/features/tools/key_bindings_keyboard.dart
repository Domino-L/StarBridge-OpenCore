import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_tooltip.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'key_bindings_caps.dart';
import 'key_bindings_index.dart';
import 'key_bindings_labels.dart';
import 'key_bindings_layouts.dart';

const _modifierKeys = {'lalt', 'ralt', 'lctrl', 'rctrl', 'lshift', 'rshift'};

// A compact key needs two 13 px rows (10.5 × 1.16 for the short name),
// 4 px padding, up to 3 px border and a 3 px gap. Use one unit for all keys.
const _minUnitForShortName = 36.0;

/// What the keyboard shows right now. The page owns it, so the list stays in step.
final class KeyboardViewState {
  const KeyboardViewState({
    required this.size,
    required this.scene,
    required this.layer,
    required this.query,
    required this.allLayers,
    required this.selected,
    required this.shortcuts,
    this.quiet = false,
    this.panelOpen = false,
    this.onlyChanged = false,
  });
  final bool onlyChanged;
  final KeyBindingsKeyboardSize size;
  final String scene, layer, query;

  /// Without the defaults table only changed keys exist, on whatever layer.
  final bool allLayers;
  final String selected;
  final Set<String> shortcuts;

  /// The file could not be read: the shape stays, and nothing is lit.
  final bool quiet, panelOpen;
}

final class KeyBindingsKeyboard extends StatelessWidget {
  const KeyBindingsKeyboard({
    required this.index,
    required this.view,
    required this.unit,
    required this.onKey,
    required this.anchor,
    super.key,
  });
  final KeyBindingsIndex? index;
  final KeyboardViewState view;
  final double unit;
  final ValueChanged<String> onKey;
  final LayerLink anchor;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final layout = keyboardLayouts[view.size]!;
    final bound = index == null || view.quiet
        ? const <String, List<KeyBindingRef>>{}
        : index!.keysFor(
            scene: view.scene,
            layer: view.layer,
            query: view.query,
            allLayers: view.allLayers,
            strings: strings,
            onlyChanged: view.onlyChanged,
          );
    final fade = view.query.isNotEmpty;
    return SizedBox(
      key: const Key('key-bindings-keyboard'),
      width: layout.width * unit,
      height: layout.height * unit,
      child: Stack(
        children: [
          for (final spec in layout.keys)
            Positioned(
              left: spec.x * unit + 1.5,
              top: spec.y * unit + 1.5,
              width: spec.width * unit - 3,
              height: spec.height * unit - 3,
              child: _KeyCap(
                spec: spec,
                refs: bound[spec.token] ?? const [],
                view: view,
                unit: unit,
                faded: fade && !bound.containsKey(spec.token),
                anchor: anchor,
                onTap: () => onKey(spec.token),
              ),
            ),
        ],
      ),
    );
  }
}

final class _KeyCap extends StatelessWidget {
  const _KeyCap({
    required this.spec,
    required this.refs,
    required this.view,
    required this.unit,
    required this.faded,
    required this.anchor,
    required this.onTap,
  });
  final KeyCapSpec spec;
  final List<KeyBindingRef> refs;
  final KeyboardViewState view;
  final double unit;
  final bool faded;
  final LayerLink anchor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    String t(String key) => strings.text('keyBindings.$key');
    final colors = context.tokens.colors;
    final tight = unit < 56;
    final on = refs.isNotEmpty;
    final changed = refs.any((r) => r.entry.customized);
    final shared =
        !changed &&
        refs.any((r) => matchingShortcut(r.entry, view.shortcuts) != null);
    final held = view.layer.split('+').contains(spec.token);
    final selected = view.selected == spec.token;
    final main = on
        ? (refs.where((r) => r.entry.customized).firstOrNull ?? refs.first)
        : null;
    final via =
        main != null &&
            main.modifiers.isNotEmpty &&
            main.modifiers != view.layer
        ? main.modifiers
              .split('+')
              .map((m) => keyCapLegend(strings, m))
              .join('+')
        : null;
    final tag = changed
        ? t('tag.changed')
        : shared
        ? t('tag.shared')
        : via != null
        ? '$via +'
        : refs.length > 1
        ? t('tag.count').replaceFirst('{0}', '${refs.length}')
        : null;
    final edge = selected
        ? colors.focusRing
        : changed
        ? colors.warning
        : held || on
        ? colors.stateAccent.withValues(alpha: held ? 1 : .68)
        : context.tokens.surfaces.panel.border;
    final hoverText = on
        ? refs.map((r) => r.name ?? t('noName')).toSet().join(' / ')
        : '';
    Widget cap = Semantics(
      button: true,
      selected: selected,
      onTap: onTap,
      label: [
        keyCapLegend(strings, spec.token),
        if (hoverText.isNotEmpty) hoverText,
        if (changed) t('tag.changed'),
      ].join(' '),
      child: ExcludeSemantics(
        // Ink paints on the nearest Material, and the shell's opaque page ground hides the app's.
        // The glow sits outside, since the ink layer clips to the key; fixed, painted
        // once: no blur that re-renders while the page idles.
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(4),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: colors.focusRing.withValues(alpha: .35),
                      blurRadius: 14,
                    ),
                  ]
                : null,
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: Key('key-cap-${spec.token}'),
              onTap: onTap,
              borderRadius: BorderRadius.circular(4),
              child: Ink(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: edge, width: selected ? 1.5 : 1),
                  gradient: on || held
                      ? LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Color.alphaBlend(
                              colors.stateAccent.withValues(
                                alpha: selected ? .3 : .1,
                              ),
                              colors.stateAccentSoft,
                            ),
                            colors.stateAccentSoft,
                          ],
                        )
                      : null,
                ),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: tight ? 2 : 4,
                    vertical: tight ? 2 : 3,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: Align(
                          alignment: Alignment.topLeft,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  keyCapLegend(strings, spec.token),
                                  key: Key('key-legend-${spec.token}'),
                                  maxLines: 1,
                                  softWrap: false,
                                  textScaler: TextScaler.noScaling,
                                  style: TextStyle(
                                    fontSize: tight ? 11.5 : 13,
                                    height: 1.15,
                                    fontWeight: on || held
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                    color: on || held
                                        ? colors.textPrimary
                                        : colors.textDisabled,
                                  ),
                                ),
                                if (tag != null) ...[
                                  const SizedBox(width: 4),
                                  Text(
                                    tag,
                                    maxLines: 1,
                                    softWrap: false,
                                    textScaler: TextScaler.noScaling,
                                    style: TextStyle(
                                      fontSize: tight ? 9 : 10,
                                      color: changed || shared
                                          ? colors.warning
                                          : colors.textSecondary,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (unit >= _minUnitForShortName &&
                          (main != null || held))
                        Expanded(
                          child: Align(
                            alignment: Alignment.bottomLeft,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                main == null
                                    ? t('tag.held')
                                    : keyBindingShortName(
                                        strings,
                                        main.action.name,
                                        main.name,
                                      ),
                                key: Key('key-short-${spec.token}'),
                                textScaler: TextScaler.noScaling,
                                maxLines: 1,
                                softWrap: false,
                                style: TextStyle(
                                  fontSize: tight ? 10.5 : 12,
                                  height: 1.16,
                                  color: selected
                                      ? colors.textPrimary
                                      : colors.stateAccent,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (hoverText.isNotEmpty) {
      cap = StarBridgeTooltip(
        // An opened key's panel would sit under the hint, so hints wait until it closes.
        message: view.panelOpen ? '' : hoverText,
        waitDuration: Duration.zero,
        child: cap,
      );
    }
    if (selected) cap = CompositedTransformTarget(link: anchor, child: cap);
    return Opacity(opacity: faded ? .26 : 1, child: cap);
  }
}

/// Bound keys this keyboard does not have. Their actions must stay reachable.
final class KeyBindingsMissingKeys extends StatelessWidget {
  const KeyBindingsMissingKeys({
    required this.index,
    required this.view,
    required this.anchor,
    required this.onKey,
    super.key,
  });
  final KeyBindingsIndex index;
  final KeyboardViewState view;
  final LayerLink anchor;
  final ValueChanged<String> onKey;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    String t(String key) => strings.text('keyBindings.$key');
    final tokens = context.tokens;
    final layout = keyboardLayouts[view.size]!;
    final bound = index.keysFor(
      scene: view.scene,
      layer: view.layer,
      query: view.query,
      allLayers: view.allLayers,
      strings: strings,
      onlyChanged: view.onlyChanged,
    );
    final missing = [
      for (final entry in bound.entries)
        if (!layout.tokens.contains(entry.key)) entry,
    ];
    if (missing.isEmpty) return const SizedBox.shrink();
    return Container(
      key: const Key('key-bindings-missing'),
      width: double.infinity,
      margin: EdgeInsets.only(top: tokens.space.sm),
      padding: EdgeInsets.symmetric(
        horizontal: tokens.space.md,
        vertical: tokens.space.sm,
      ),
      decoration: BoxDecoration(
        color: tokens.colors.stateAccentSoft.withValues(alpha: .35),
        border: Border(
          left: BorderSide(color: tokens.colors.stateAccent, width: 2),
        ),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            t('missing').replaceFirst('{0}', '${missing.length}'),
            style: TextStyle(color: tokens.colors.textSecondary, fontSize: 13),
          ),
          for (final entry in missing)
            _MissingKey(
              token: entry.key,
              name: entry.value.first.name ?? t('noName'),
              selected: view.selected == entry.key,
              anchor: anchor,
              onTap: () => onKey(entry.key),
            ),
        ],
      ),
    );
  }
}

final class _MissingKey extends StatelessWidget {
  const _MissingKey({
    required this.token,
    required this.name,
    required this.selected,
    required this.anchor,
    required this.onTap,
  });
  final String token, name;
  final bool selected;
  final LayerLink anchor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    final strings = AppStrings.of(context);
    // Ink paints on the nearest Material; the shell's opaque page ground sits above the app's,
    // so each painted control brings its own transparent one.
    Widget chip = Material(
      type: MaterialType.transparency,
      child: InkWell(
        key: Key('key-missing-$token'),
        onTap: onTap,
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: colors.stateAccentSoft,
            borderRadius: BorderRadius.circular(3),
            border: Border.all(
              color: selected
                  ? colors.focusRing
                  : colors.stateAccent.withValues(alpha: .68),
            ),
          ),
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '${keyCapLegend(strings, token)}  ',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                TextSpan(
                  text: keyCapShortened(name),
                  style: TextStyle(color: colors.stateAccent),
                ),
              ],
            ),
            style: const TextStyle(fontSize: 12),
          ),
        ),
      ),
    );
    if (selected) chip = CompositedTransformTarget(link: anchor, child: chip);
    return chip;
  }
}

/// All the actions on one key, beside it. Scenes other than the chosen one stay
/// listed, because the question is what this key does.
final class KeyBindingsKeyPanel extends StatelessWidget {
  const KeyBindingsKeyPanel({
    required this.index,
    required this.keyToken,
    required this.layer,
    required this.scene,
    required this.shortcuts,
    required this.onClose,
    super.key,
  });
  final KeyBindingsIndex index;
  final String keyToken, layer, scene;
  final Set<String> shortcuts;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    String t(String key) => strings.text('keyBindings.$key');
    final tokens = context.tokens;
    final secondary = TextStyle(
      color: tokens.colors.textSecondary,
      fontSize: 12,
    );
    final all = index.onKey(keyToken);
    final here = all.where((r) => r.modifiers == layer).toList();
    final other = all.where((r) => r.modifiers != layer).toList();
    bool inScene(KeyBindingRef r) =>
        KeyBindingsIndex.inScene(r.map.name, scene);
    final ordered = [...here.where(inScene), ...here.where((r) => !inScene(r))];
    String title(String modifiers) => [
      if (modifiers.isNotEmpty) ...modifiers.split('+'),
      keyToken,
    ].map((m) => keyCapLegend(strings, m)).join(' + ');
    return Material(
      key: const Key('key-bindings-key-panel'),
      color: tokens.surfaces.panel.fill,
      elevation: 4,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: tokens.colors.focusRing),
        borderRadius: BorderRadius.circular(4),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 420),
        child: SizedBox(
          width: 366,
          child: SingleChildScrollView(
            padding: EdgeInsets.all(tokens.space.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      title(layer),
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        here.isEmpty
                            ? t('panel.none')
                            : t('panel.count')
                                  .replaceFirst('{0}', '${here.length}'),
                        style: secondary,
                      ),
                    ),
                    StarBridgeActionButton(
                      kind: StarBridgeActionKind.quiet,
                      controlKey: const Key('key-bindings-panel-close'),
                      onActivate: (_) => onClose(),
                      child: Text(t('panel.close')),
                    ),
                  ],
                ),
                for (final ref in ordered)
                  Opacity(
                    opacity: inScene(ref) ? 1 : .62,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(child: Text(ref.name ?? t('noName'))),
                              if (ref.entry.customized)
                                Text(
                                  t('panel.changed'),
                                  style: TextStyle(
                                    color: tokens.colors.warning,
                                    fontSize: 12,
                                  ),
                                ),
                            ],
                          ),
                          Text(
                            index.mapNames[ref.map.name] ?? ref.map.name,
                            style: secondary,
                          ),
                          if (matchingShortcut(ref.entry, shortcuts) != null)
                            Text(
                              t('sharedShortcut').replaceFirst(
                                '{0}',
                                keyBindingLabel(
                                  strings,
                                  ref.entry,
                                  includeMode: false,
                                ),
                              ),
                              style: TextStyle(
                                color: tokens.colors.warning,
                                fontSize: 12.5,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                if (other.isNotEmpty) ...[
                  Divider(height: 18, color: tokens.surfaces.panel.border),
                  Text(
                    t('panel.other'),
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  for (final ref in other)
                    Text(
                      '${title(ref.modifiers)}: ${ref.name ?? t('noName')}',
                      style: secondary,
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

bool isKeyBindingModifier(String token) => _modifierKeys.contains(token);
