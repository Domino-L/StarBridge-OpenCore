import 'dart:ui' show Locale;

String quoteTitle(Locale locale, String title) {
  if (title.length >= 2 &&
      ((title.startsWith('「') && title.endsWith('」')) ||
          (title.startsWith('“') && title.endsWith('”')))) {
    return title;
  }
  return locale.languageCode == 'zh' ? '「$title」' : '“$title”';
}
