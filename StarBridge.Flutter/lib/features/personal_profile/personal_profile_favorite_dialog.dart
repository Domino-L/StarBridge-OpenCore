import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_choice_chip.dart';
import '../../design_system/interaction/starbridge_menu_anchor.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../platform/window/native_viewport_visibility.dart';
import '../hangar/local_hangar_copy.dart';
import '../hangar/local_hangar_manufacturers.dart';
import 'personal_profile_favorite_modules.dart';
import 'personal_profile_models.dart';
import 'profile_favorite_picker_cards.dart';
import 'profile_picker_widgets.dart';
import 'profile_slot_picker_drag.dart';

class ProfileFavoriteDialog extends StatefulWidget {
  const ProfileFavoriteDialog({
    required this.local,
    required this.selected,
    required this.capacity,
    required this.reserved,
    super.key,
  });
  final PersonalProfileLocalView local;
  final List<String> selected;
  final int capacity;
  final Set<String> reserved;
  @override
  State<ProfileFavoriteDialog> createState() => _FavoriteDialogState();
}

class _FavoriteDialogState extends State<ProfileFavoriteDialog> {
  late final _slots = ProfilePickerSlots(
    prefix: 'profile-favorite',
    initial: widget.selected,
    capacity: widget.capacity,
  );
  final _search = TextEditingController();
  String? _maker;
  String? _reason;

  late final _models = ProfileFavoriteModules.modelsOf([
    ...widget.local.retainedChoices,
    ...widget.local.choices,
  ]);
  // Keep the exact saved instance even if only its historical metadata remains.
  late final _byId = {
    for (final ship in [
      ...widget.local.retainedChoices,
      ...widget.local.choices,
    ])
      ship.identity.runtimeId: ship,
  };

  @override
  void dispose() {
    _search.dispose();
    _slots.dispose();
    super.dispose();
  }

  String _model(String id) => _models[id] ?? id;
  bool _reserved(String id) =>
      widget.reserved.contains(_model(id)) || widget.reserved.contains(id);
  bool _modelTakenHere(String id) =>
      _slots.result.any((other) => other != id && _model(other) == _model(id));

  bool get _valid {
    final models = <String>{};
    return _slots.count <= widget.capacity &&
        _slots.result.every((id) => !_reserved(id) && models.add(_model(id)));
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    final choices = widget.local.choices;
    final available = widget.local.hangarAvailable && choices.isNotEmpty;
    final query = _search.text.trim().toLowerCase();
    final counts = <String, int>{};
    final shown = <PersonalProfileShipSummary>[];
    for (final ship in choices) {
      final maker = ship.manufacturer;
      if (maker.trim().isNotEmpty) counts[maker] = (counts[maker] ?? 0) + 1;
      if (_maker != null && _maker != maker) continue;
      final identity = ship.identity;
      final names = LocalHangarManufacturers.find(maker);
      if (query.isEmpty ||
          [
            identity.nickname ?? '',
            identity.englishName,
            identity.simplifiedChineseName,
            identity.traditionalChineseName,
            maker,
            ?names?.cn,
            ?names?.tw,
            ?names?.enShort,
          ].join(' ').toLowerCase().contains(query)) {
        shown.add(ship);
      }
    }

    return ListenableBuilder(
      listenable: _slots,
      builder: (_, _) {
        final unavailable = _slots.result.any((id) => !_byId.containsKey(id));
        return ProfilePickerFrame(
          slots: _slots,
          actionsPrefix: 'profile-favorites',
          valid: _valid,
          title: strings.text('profile.favorites.edit'),
          hint: strings.text('profile.favorites.pickHint'),
          submit: strings.text('profile.favorites.confirm'),
          footer:
              _reason ??
              (unavailable
                  ? strings.text('profile.favorites.unavailable')
                  : _slots.full
                  ? strings.text('profile.favorites.full')
                  : ''),
          child: LayoutBuilder(
            builder: (context, bounds) {
              final compact = bounds.maxHeight < 460;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: compact ? 90 : 116,
                    child: ProfileFavoriteStrip(slots: _slots, byId: _byId),
                  ),
                  // D973: same note as the achievement picker, only while
                  // the strip has a gap.
                  if (_slots.hasGaps)
                    Padding(
                      padding: EdgeInsets.only(top: tokens.space.xs),
                      child: Text(
                        strings.text('profile.achievements.compactHint'),
                        key: const Key('profile-favorites-compact-hint'),
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: tokens.colors.textSecondary),
                      ),
                    ),
                  SizedBox(height: compact ? tokens.space.sm : tokens.space.md),
                  if (!available)
                    Expanded(
                      child: ProfilePickerEmpty(
                        title: strings.text('profile.local.noHangar'),
                        ship: true,
                      ),
                    )
                  else ...[
                    ProfilePickerSearch(
                      fieldKey: const Key('profile-favorite-search'),
                      controller: _search,
                      label: strings.text('profile.local.search'),
                      onChanged: () => setState(() => _reason = null),
                    ),
                    SizedBox(height: tokens.space.sm),
                    _MakerFilters(
                      counts: counts,
                      total: choices.length,
                      selected: _maker,
                      onSelect: (value) => setState(() {
                        _maker = value;
                        _reason = null;
                      }),
                    ),
                    SizedBox(
                      height: compact ? tokens.space.sm : tokens.space.md,
                    ),
                    Expanded(
                      child: shown.isEmpty
                          ? ProfilePickerEmpty(
                              title: strings
                                  .text('profile.achievements.noMatch')
                                  .replaceAll('{query}', _search.text.trim()),
                              body: strings.text(
                                'profile.achievements.noMatchHint',
                              ),
                              ship: true,
                            )
                          : LayoutBuilder(
                              builder: (_, area) => GridView.builder(
                                gridDelegate:
                                    SliverGridDelegateWithMaxCrossAxisExtent(
                                      maxCrossAxisExtent: 190,
                                      mainAxisExtent: compact
                                          ? 137
                                          : ((area.maxHeight -
                                                        tokens.space.sm) /
                                                    2)
                                                .clamp(124.0, 150.0),
                                      crossAxisSpacing: tokens.space.sm,
                                      mainAxisSpacing: tokens.space.sm,
                                    ),
                                itemCount: shown.length,
                                itemBuilder: (context, index) {
                                  final ship = shown[index];
                                  final id = ship.identity.runtimeId;
                                  final reserved = _reserved(id);
                                  final blocked =
                                      _slots.indexOf(id) < 0 &&
                                      (reserved || _modelTakenHere(id));
                                  final reason = blocked
                                      ? strings.text(
                                          reserved
                                              ? 'profile.favorites.used'
                                              : 'profile.favorites.sameModel',
                                        )
                                      : null;
                                  return ProfileFavoriteCard(
                                    key: ValueKey(id),
                                    ship: ship,
                                    slots: _slots,
                                    reason: reason,
                                    reserved: reserved,
                                    onReason: (active) {
                                      if (mounted &&
                                          (active || _reason == reason)) {
                                        setState(
                                          () =>
                                              _reason = active ? reason : null,
                                        );
                                      }
                                    },
                                  );
                                },
                              ),
                            ),
                    ),
                  ],
                ],
              );
            },
          ),
        );
      },
    );
  }
}

class _MakerFilters extends StatelessWidget {
  const _MakerFilters({
    required this.counts,
    required this.total,
    required this.selected,
    required this.onSelect,
  });
  final Map<String, int> counts;
  final int total;
  final String? selected;
  final ValueChanged<String?> onSelect;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final copy = LocalHangarCopy(context);
    final makers = counts.keys.toList()
      ..sort((a, b) {
        final diff = counts[b]!.compareTo(counts[a]!);
        return diff == 0 ? a.compareTo(b) : diff;
      });
    String label(String maker) => strings
        .text('profile.achievements.group')
        .replaceAll(
          '{group}',
          LocalHangarManufacturers.find(maker)?.short(copy) ?? maker,
        )
        .replaceAll('{count}', '${counts[maker]}');
    final more = strings.text('profile.picker.more');
    return LayoutBuilder(
      builder: (context, bounds) {
        final limit = bounds.maxWidth < 800 ? 3 : 5;
        final rest = makers.skip(limit);
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            spacing: context.tokens.space.sm,
            children: [
              StarBridgeChoiceChip(
                controlKey: const Key('profile-favorite-maker-all'),
                label: strings
                    .text('profile.achievements.all')
                    .replaceAll('{count}', '$total'),
                selected: selected == null,
                showCheckmark: false,
                onSelected: (_) => onSelect(null),
              ),
              for (final maker in makers.take(limit))
                StarBridgeChoiceChip(
                  controlKey: Key('profile-favorite-maker-$maker'),
                  label: label(maker),
                  selected: selected == maker,
                  showCheckmark: false,
                  onSelected: (_) => onSelect(maker),
                ),
              if (rest.isNotEmpty)
                NativeViewportMenu(
                  builder: (onOpen, onClose) => StarBridgeMenuAnchor(
                    semanticLabel: more,
                    onOpen: onOpen,
                    onClose: onClose,
                    entries: [
                      for (final maker in rest)
                        StarBridgeMenuEntry(
                          id: maker,
                          controlKey: Key('profile-favorite-maker-$maker'),
                          label: label(maker),
                          selected: maker == selected,
                          onActivate: (_) => onSelect(maker),
                          child: Text(label(maker)),
                        ),
                    ],
                    builder: (_, _, focus, toggle) => StarBridgeActionButton(
                      controlKey: const Key('profile-favorite-more'),
                      kind: StarBridgeActionKind.secondary,
                      focusNode: focus,
                      onActivate: toggle,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            rest.contains(selected) ? label(selected!) : more,
                          ),
                          const SizedBox(width: 6),
                          StarBridgeIcon(
                            StarBridgeIconSemantic.menuDown,
                            size: 14,
                            color: context.tokens.colors.textPrimary,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
