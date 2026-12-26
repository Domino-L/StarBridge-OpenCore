import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart'
    show SuiteChipData;

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_removable_chip_group.dart';
import '../../design_system/interaction/starbridge_tooltip.dart';
import 'management_member_copy.dart';
import 'member_roster_reader.dart';
import 'member_filters.dart';
import 'organization_holo_choice.dart';

Widget memberButton(String text, VoidCallback? activate) =>
    StarBridgeActionButton(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      onActivate: activate == null ? null : (_) => activate(),
      child: Text(text),
    );

Widget toolbarButton(String label, VoidCallback activate) =>
    StarBridgeActionButton(
      minHeight: 32,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      onActivate: (_) => activate(),
      child: Text(label),
    );

Widget memberStrip(List<Widget> children) => SingleChildScrollView(
  primary: false,
  scrollDirection: Axis.horizontal,
  padding: const EdgeInsets.symmetric(horizontal: 8),
  child: Row(spacing: 10, children: children),
);

Widget memberPanel(
  BuildContext context,
  String title,
  List<Widget> children,
  List<Widget> actions,
) => Positioned.fill(
  child: BlockSemantics(
    child: Stack(
      children: [
        const ModalBarrier(dismissible: false, color: Colors.black54),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 590),
            child: Material(
              color: Theme.of(context).colorScheme.surface,
              elevation: 8,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [
                    Text(title, style: Theme.of(context).textTheme.titleMedium),
                    Flexible(
                      child: SingleChildScrollView(
                        primary: false,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 12,
                          children: children,
                        ),
                      ),
                    ),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 4,
                      children: actions,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  ),
);

class MemberFilterControls<T> extends StatelessWidget {
  const MemberFilterControls({
    super.key,
    required this.reader,
    required this.facts,
    required this.filters,
    required this.fleet,
    required this.apply,
    required this.matches,
    this.actions,
    this.summary = false,
    this.onSummary,
    this.draft,
    this.change,
  });
  final Widget? actions;
  final bool summary;
  final ValueChanged<bool>? onSummary;
  final MemberRosterReader<T> reader;
  final MemberFacts Function(T) facts;
  final MemberFilters filters;
  final MemberFilters? draft;
  final bool fleet;
  final int matches;
  final ValueChanged<MemberFilters> apply;
  final ValueChanged<MemberFilters?>? change;

  @override
  Widget build(BuildContext context) {
    String t(String key) => managementText(context, key);
    final all = reader.items.values.map(facts).toList();
    final known = all.where((m) => m.roles != null).length;
    final total = reader.total?.toString() ?? '…';
    final coverage = t('coverage').replaceAll('#', '$known');
    final progress = <Widget>[
      if (reader.started) ...[
        if (reader.failedPage != null) ...[
          Text(
            reader.rosterChanged
                ? t('rosterChanged')
                : t('pageError').replaceAll('#', '${reader.failedPage}'),
          ),
          memberButton(t('retry'), reader.retry),
        ] else if (!reader.complete)
          Text(t('loading')),
        Text(t('read').replaceAll('#', '${all.length}').replaceAll('@', total)),
      ],
    ];
    final value = draft;
    if (value != null) {
      final roles = <String, String>{
        ...value.roles,
        for (final m in all) ...?m.roles,
      };
      final ranks = {
        ...value.ranks,
        for (final m in all)
          if (m.rank.isNotEmpty) m.rank,
      };
      Widget group(String key, Iterable<Widget> choices) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          Text(t(key)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Wrap(spacing: 10, runSpacing: 6, children: choices.toList()),
          ),
        ],
      );
      Widget choice(String label, bool selected, ValueChanged<bool> toggle) =>
          OrganizationHoloChoice(
            label: label,
            selected: selected,
            onSelected: (v) {
              toggle(v);
              change!(value);
            },
          );
      return memberPanel(
        context,
        t('filter'),
        [
          Wrap(spacing: 10, children: progress),
          Text(coverage),
          group('roles', [
            for (final e in roles.entries)
              choice(e.value, value.roles.containsKey(e.key), (on) {
                if (on) {
                  value.roles[e.key] = e.value;
                } else {
                  value.roles.remove(e.key);
                }
              }),
            if (roles.isEmpty)
              Text(t(reader.complete ? 'noOptions' : 'loading')),
          ]),
          if (fleet)
            group('rank', [
              for (final rank in ranks)
                choice(rank, value.ranks.contains(rank), (on) {
                  if (on) {
                    value.ranks.add(rank);
                  } else {
                    value.ranks.remove(rank);
                  }
                }),
            ]),
          group('last', [
            for (final n in [7, 30])
              choice(
                t('away$n'),
                value.days == n,
                (on) => value.days = on ? n : null,
              ),
          ]),
          if (fleet)
            group('bridge', [
              for (final b in [true, false])
                choice(
                  t(b ? 'connected' : 'disconnected'),
                  value.connected == b,
                  (on) => value.connected = on ? b : null,
                ),
            ]),
        ],
        [
          memberButton(t('clear'), () => change!(MemberFilters())),
          memberButton(t('cancel'), () => change!(null)),
          memberButton(t('apply'), () => apply(value)),
        ],
      );
    }
    Widget quick(String key, MemberFilters preset) {
      final count = reader.complete
          ? ' ${all.where(preset.matches).length}'
          : '';
      return StarBridgeTooltip(
        message: '${t(key)}$count',
        child: OrganizationHoloChoice(
          label: t(key),
          selected:
              filters.roles.isEmpty &&
              filters.ranks.isEmpty &&
              filters.days == preset.days &&
              filters.connected == preset.connected,
          onSelected: (_) => apply(preset),
        ),
      );
    }

    final labels = filters.labels(t);

    final title = t('conditions').replaceAll('#', '${labels.length}');
    final matched = t('matches')
        .replaceAll('#', '$matches')
        .replaceAll('@', total);
    final read = t('read')
        .replaceAll('#', '${all.length}')
        .replaceAll('@', total);
    final status = [
      read,
      if (filters.roles.isNotEmpty) coverage,
      matched,
    ].join(' · ');
    final chips = StarBridgeRemovableChipGroup(
      chips: [
        for (final e in labels.entries)
          SuiteChipData(
            id: e.key,
            label: e.value,
            removable: true,
            removeLabel: '${t("removeChip")} ${e.value}',
          ),
      ],
      onRemove: (id, _) => apply(filters.copy()..remove(id)),
    );
    final clear = toolbarButton(t('clear'), () => apply(MemberFilters()));
    if (summary) {
      return memberPanel(
        context,
        title,
        [
          Wrap(
            spacing: 8,
            children: [
              ...progress,
              if (filters.roles.isNotEmpty) Text(coverage),
              Text(matched),
            ],
          ),
          if (labels.isNotEmpty) chips,
        ],
        [
          if (labels.isNotEmpty) clear,
          memberButton(t('done'), () => onSummary!(false)),
        ],
      );
    }
    final main = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            spacing: 6,
            children: [
              quick('all', MemberFilters()),
              quick('away30', MemberFilters(days: 30)),
              if (fleet) quick('disconnected', MemberFilters(connected: false)),
            ],
          ),
        ),
        ?actions,
      ],
    );
    if (actions == null) {
      return memberStrip([if (reader.started) ...progress, main]);
    }
    return LayoutBuilder(
      builder: (context, box) {
        // Reserve the quick choices and both sort controls before expanding
        // details. Measure variable-length role names in the active locale.
        final base = fleet ? 465.0 : 350.0;
        double width(String text, TextStyle? style) {
          final painter = TextPainter(
            text: TextSpan(text: text, style: style),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          )..layout();
          final result = painter.width;
          painter.dispose();
          return result;
        }

        final remaining = box.maxWidth - base;
        final statusWidth =
            width(status, DefaultTextStyle.of(context).style) + 12;
        final labelWidth = labels.values.fold<double>(
          0,
          (sum, label) =>
              sum + 54 + width(label, Theme.of(context).textTheme.labelLarge),
        );
        final showStatus = remaining >= statusWidth;
        final showChips = remaining >= statusWidth + labelWidth + 84;
        final failed = reader.failedPage != null;
        final button = failed
            ? t('failed')
            : labels.isNotEmpty
            ? title
            : reader.complete
            ? matched
            : t('loading');
        return Row(
          spacing: 6,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: FittedBox(fit: BoxFit.scaleDown, child: main),
            ),
            if (reader.started) ...[
              if (showStatus) Text(status, maxLines: 1),
              if (showChips && labels.isNotEmpty) ...[clear, chips],
              if (failed || !showStatus || (!showChips && labels.isNotEmpty))
                StarBridgeTooltip(
                  message: status,
                  child: toolbarButton(button, () => onSummary!(true)),
                ),
            ],
          ],
        );
      },
    );
  }
}
