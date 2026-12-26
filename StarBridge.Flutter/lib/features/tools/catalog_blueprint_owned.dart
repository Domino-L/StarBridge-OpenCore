import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/standard_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_icon_action.dart';
import 'blueprint_records_controller.dart';
import 'catalog_controller.dart';
import 'mission_records_widgets.dart';
import 'tools_style.dart';

class BlueprintOwnedPanel extends StatefulWidget {
  const BlueprintOwnedPanel(this.controller, this.catalog, {super.key});
  final BlueprintRecordsController controller;
  final CatalogController catalog;
  @override
  State<BlueprintOwnedPanel> createState() => _BlueprintOwnedPanelState();
}

class _BlueprintOwnedPanelState extends State<BlueprintOwnedPanel> {
  static const rowExtent = 28.0, visibleRows = 4;
  final _listScroll = ScrollController();
  bool expanded = false;

  @override
  void dispose() {
    _listScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final strings = AppStrings.of(context);
    String t(String key) => strings.text('catalog.$key');
    String scan(String key) => missionRecordText(strings, key);
    final empty = c.loaded && c.total == 0 && !c.imported;
    final reason = switch (c.reason) {
      'signedOut' ||
      'identityUnverified' ||
      'localMode' ||
      'consentMissing' => t(c.reason!),
      _ => t('ownedUnavailable'),
    };
    final result = c.result;
    String counts(String text) {
      for (final key in [
        'filesScanned',
        'added',
        'alreadyKnown',
        'filesSkipped',
      ]) {
        text = text.replaceAll('{$key}', '${result?[key] ?? 0}');
      }
      return text;
    }

    final scrollable = c.records.length > visibleRows;
    Widget recordList(Widget list) {
      if (!scrollable) return list;
      return Scrollbar(
        controller: _listScroll,
        thumbVisibility: true,
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: list,
        ),
      );
    }

    final title = Text(
      !c.loaded
          ? (c.error == 'readError' ? t('ownedTitle') : '…')
          : empty
          ? t('ownedEmpty')
          : t('ownedTotal').replaceAll('{n}', '${c.total}'),
      style: Theme.of(context).textTheme.titleSmall,
    );
    final button = StarBridgeActionButton(
      kind: StarBridgeActionKind.secondary,
      controlKey: const Key('blueprint-owned-import'),
      onActivate: !c.canImport
          ? null
          : (source) async {
              final operation = c.startImport();
              if (c.busy && context.mounted) {
                await showStarBridgeDialog<void>(
                  context,
                  source: source,
                  barrierDismissible: false,
                  builder: (_) => RecordScanDialog(
                    c,
                    source: source,
                    title: t('ownedImport'),
                  ),
                );
              }
              await operation;
            },
      child: Text(t('ownedImport')),
    );
    final arrow = StarBridgeIconAction(
      key: const Key('blueprint-owned-toggle'),
      label: t(expanded ? 'ownedCollapse' : 'ownedExpand'),
      onActivate: c.records.isEmpty
          ? null
          : (_) => setState(() => expanded = !expanded),
      icon: StandardIcon(
        expanded
            ? StandardIconSemantic.expandLess
            : StandardIconSemantic.expandMore,
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: MarketSurface(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LayoutBuilder(
              builder: (context, box) =>
                  box.maxWidth < 380 * MediaQuery.textScalerOf(context).scale(1)
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(child: title),
                            arrow,
                          ],
                        ),
                        button,
                      ],
                    )
                  : Row(
                      children: [
                        Expanded(child: title),
                        button,
                        arrow,
                      ],
                    ),
            ),
            DefaultTextStyle.merge(
              style: TextStyle(
                fontSize: 12,
                color: context.tokens.colors.textSecondary,
              ),
              child: Wrap(
                spacing: 8,
                children: [
                  Text(
                    t('ownedPartial'),
                    key: const Key('blueprint-owned-partial'),
                  ),
                  if (empty) Text(t('ownedHint')),
                  if (c.loaded && (!c.importAvailable || !c.importSupported))
                    Text(reason),
                ],
              ),
            ),
            if (c.error != null)
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(scan(c.error!)),
                  if (c.error == 'readError')
                    StarBridgeActionButton(
                      kind: StarBridgeActionKind.secondary,
                      onActivate: (_) => c.load(),
                      child: Text(scan('retry')),
                    ),
                ],
              ),
            if (result != null)
              Text(
                [
                  counts(t('ownedResult')),
                  if ((result['filesSkipped'] as num? ?? 0) > 0)
                    counts(scan('skipped')),
                ].join(' · '),
              ),
            if (expanded && c.records.isNotEmpty) ...[
              const SizedBox(height: 6),
              SizedBox(
                height:
                    rowExtent *
                    (scrollable ? visibleRows + 0.5 : c.records.length),
                child: recordList(
                  ListView.builder(
                    controller: _listScroll,
                    primary: false,
                    itemExtent: rowExtent,
                    itemCount: c.records.length,
                    itemBuilder: (context, i) {
                      final r = c.records[i];
                      final shown = r.displayName(
                        Localizations.localeOf(context).languageCode,
                        c.catalogRow(r),
                      );
                      final count = t('ownedCount')
                          .replaceAll('{n}', '${r.count}');
                      final date = missionRecordDate(context, r.lastReceivedAt);
                      final secondary = context.tokens.colors.textSecondary;
                      return InkWell(
                        key: Key('blueprint-owned-row-$i'),
                        onTap: () {
                          widget.catalog.searchText.text = shown;
                          widget.catalog.search(shown);
                        },
                        child: Row(
                          children: [
                            Expanded(
                              child: Text.rich(
                                TextSpan(
                                  text: shown,
                                  children: [
                                    TextSpan(
                                      text: ' · $count · $date',
                                      style: TextStyle(color: secondary),
                                    ),
                                  ],
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13),
                              ),
                            ),
                            StandardIcon(
                              StandardIconSemantic.search,
                              size: 14,
                              color: secondary,
                            ),
                            SizedBox(width: scrollable ? 10 : 4),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
