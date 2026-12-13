/// 方案 5.2: the search accepts the Chinese name, pinyin initials and the
/// English name, so it works in game without switching the input method.
bool menuToolMatches(
  String query, {
  required String id,
  required String title,
  required Iterable<String> keywords,
}) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  if (title.toLowerCase().contains(q)) return true;
  if (id.toLowerCase().contains(q)) return true;
  return keywords.any((word) => word.toLowerCase().startsWith(q));
}

/// The widget bar entry. Its search words cover “小组件”, the pinyin
/// initials and English, plus the hangar it shows.
const menuHangarWidgetKeywords = [
  'xzj',
  'xzjkxzj',
  'xzjk',
  'widget',
  'hangar',
  '小组件',
  '小工具',
];
