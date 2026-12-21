import 'package:flutter/material.dart';

import '../../../app/localization/app_strings.dart';
import '../settings_models.dart';
import 'settings_layout.dart';

/// One search result: the item and where it lives now. Old names still
/// match (index aliases) but the result never says so (D784 note).
@immutable
class SettingsSearchHit {
  const SettingsSearchHit({
    required this.title,
    required this.path,
    required this.section,
    this.rowId,
  });

  final String title;

  /// Already localized, e.g. "个性化 › 明暗模式".
  final String path;
  final SettingsSection section;

  /// Row to scroll to and highlight after opening the section.
  final String? rowId;
}

/// Results page shown in place of a section while the rail search has text.
class SettingsSearchResults extends StatelessWidget {
  const SettingsSearchResults({
    required this.query,
    required this.hits,
    required this.onOpen,
    super.key,
  });

  final String query;
  final List<SettingsSearchHit> hits;
  final void Function(SettingsSearchHit hit) onOpen;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    return SettingsPageLayout(
      key: const Key('settings-search-results'),
      title: strings.text('settings.search.title').replaceAll('{query}', query),
      description: hits.isEmpty
          ? strings.text('settings.search.empty')
          : strings
                .text('settings.search.count')
                .replaceAll('{count}', '${hits.length}'),
      children: [
        if (hits.isNotEmpty)
          SettingsGroup(
            rows: [
              for (final (index, hit) in hits.indexed)
                SettingsRow(
                  key: Key('settings-search-hit-$index'),
                  title: hit.title,
                  hint: hit.path,
                  trailing: const SettingsChevron(),
                  onActivate: (_) => onOpen(hit),
                ),
            ],
          ),
      ],
    );
  }
}
