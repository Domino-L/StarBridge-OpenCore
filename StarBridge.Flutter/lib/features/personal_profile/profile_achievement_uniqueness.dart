/// Groups are in showcase number order, independent of page position.
/// Empty groups retain their number. Never mutate a saved or draft list.
List<List<T>> uniqueAchievementGroups<T>(
  Iterable<Iterable<T>?> groups,
  String Function(T) idOf,
) {
  final seen = <String>{};
  return [
    for (final group in groups)
      [
        if (group != null)
          for (final item in group)
            if (seen.add(idOf(item))) item,
      ],
  ];
}

/// Apply only to a fresh outgoing copy, after merging partial layout edits.
/// Preserve absent keys, nulls and unrelated wire fields.
void normalizeAchievementFields(Map<String, Object?> content) {
  final main = content['achievementShowcase'];
  final extras = content['achievementShowcaseExtras'];
  if (main != null && main is! List || extras != null && extras is! List) {
    return;
  }
  final groups = [main, ...?extras as List?];
  if (groups.any(
    (group) =>
        group != null && (group is! List || group.any((id) => id is! String)),
  )) {
    return;
  }
  final clean = uniqueAchievementGroups<String>(
    groups.map((group) => (group as List?)?.cast<String>()),
    (id) => id,
  );
  if (main != null) content['achievementShowcase'] = clean.first;
  if (extras != null) {
    content['achievementShowcaseExtras'] = [
      for (var i = 1; i < groups.length; i++)
        groups[i] == null ? null : clean[i],
    ];
  }
}
