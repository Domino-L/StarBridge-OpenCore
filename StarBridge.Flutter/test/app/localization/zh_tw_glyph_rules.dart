// Modern UI copy only. Shared characters are checked in context below.
const simplifiedGlyphs = '们这说时间务补轨讣闻气灯给终达废简体设开关读写载显页选组织暂击';
const simplifiedPhrases = [
  '之后',
  '以后',
  '更新后',
  '里面',
  '这里',
  '這里',
  '采用',
  '采集',
  '准备',
  '恢复',
  '复制',
  '汇总',
];

Set<String> glyphHits(String text) => {
  for (final rune in text.runes)
    if (simplifiedGlyphs.contains(String.fromCharCode(rune)))
      String.fromCharCode(rune),
  for (final phrase in simplifiedPhrases)
    if (text.contains(phrase)) phrase,
};

const glyphExceptions = [
  (
    language: 'zh-TW',
    key: 'settings.general.language.zhCN',
    value: '简体中文',
    reason: '语言选择器保留语言自称',
  ),
];
