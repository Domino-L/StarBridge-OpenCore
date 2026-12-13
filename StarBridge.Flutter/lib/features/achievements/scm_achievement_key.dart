// Hong Kong CitizenPointsCatalog (b3c3cc7) uses this explicit whitespace set.
const _whitespace =
    r'\u0009-\u000D\u0020\u0085\u00A0\u1680\u2000-\u200A'
    r'\u2028\u2029\u202F\u205F\u3000\uFEFF';
final _edgeMarks = RegExp(
  '^[$_whitespace'
  r'\p{So}\p{Sk}\uFE0F×*·•\-–—_~|]+|'
  '[$_whitespace'
  r'\p{So}\p{Sk}\uFE0F×*·•\-–—_~|]+$',
  unicode: true,
);
final _edgeWhitespace = RegExp('^[$_whitespace]+|[$_whitespace]+\$');
final _festiveSuffix = RegExp(r'[!！]+$');

const scmDailyGroup = 'NORMAL|SPECIAL';
const scmHolidayGroup = 'HOLIDAY';
const scmLimitedGroup = 'EVENT_LIMITED';
const scmHiddenGroup = 'HIDDEN';

typedef ScmAchievementKey = ({String? group, String title});

/// Strip one run of decorations and whitespace from each end for display.
String? scmDisplayTitle(String raw) {
  final cleaned = raw.replaceAll(_edgeMarks, '');
  return cleaned.isEmpty ? null : cleaned;
}

/// [displayTitle] is the cleaned title or the original fallback name.
ScmAchievementKey scmAchievementKey(String? type, String displayTitle) {
  final group = switch (type) {
    'NORMAL' || 'SPECIAL' => scmDailyGroup,
    scmHolidayGroup || scmLimitedGroup || scmHiddenGroup => type,
    _ => null,
  };
  // NFKC subset for SCM titles: fullwidth ASCII, ideographic space and the
  // small / vertical exclamation marks (U+FE57, U+FE15), which NFKC maps to
  // "!" before the festive suffix is dropped (review R1).
  final trimmed = displayTitle.replaceAll(_edgeWhitespace, '');
  var title = String.fromCharCodes(
    trimmed.runes.map((rune) {
      if (rune == 0x3000) return 0x20;
      if (rune == 0xFE57 || rune == 0xFE15) return 0x21;
      if (rune >= 0xFF01 && rune <= 0xFF5E) return rune - 0xFEE0;
      return rune;
    }),
  );
  if (group == scmHolidayGroup || group == scmLimitedGroup) {
    title = title.replaceFirst(_festiveSuffix, '');
  }
  return (group: group, title: title);
}

Iterable<ScmAchievementKey> scmAchievementCandidates(
  ScmAchievementKey key,
) sync* {
  if (key.group == null) return;
  yield key;
  if (key.group == scmHolidayGroup) {
    yield (group: scmLimitedGroup, title: key.title);
  }
}
