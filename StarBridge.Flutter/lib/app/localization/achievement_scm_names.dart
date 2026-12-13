import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../features/achievements/scm_achievement_key.dart';

// Mirrors StarBridge.Core/Achievements/ScmAchievementNames.cs.
// Keep source fingerprints explicit so edits to source titles are caught by tests.
const _table = r'''
[
  {"scmId":null,"title":"新春快乐","titleHash":"53a2c86a87a68fbe","name":{"zh-TW":"新春快樂","en":"Happy New Year"},"condition":{"source":"于春节期间登录","sourceHash":"caaaed30568a3928","zh-TW":"於春節期間登入","en":"Log in during the Spring Festival"},"description":null,"group":"HOLIDAY"},
  {"scmId":null,"title":"辞旧迎新","titleHash":"4ac34a89446c883e","name":{"zh-TW":"辭舊迎新","en":"Out with the Old"},"condition":{"source":"于除夕夜登录","sourceHash":"17fb65bc51420ed9","zh-TW":"於除夕夜登入","en":"Log in on Lunar New Year's Eve"},"description":null,"group":"HOLIDAY"},
  {"scmId":null,"title":"花灯初上","titleHash":"f958f7d98ea45736","name":{"zh-TW":"花燈初上","en":"Lanterns Aglow"},"condition":{"source":"于元宵节登录","sourceHash":"fbef4c4dc8b563fb","zh-TW":"於元宵節登入","en":"Log in on the Lantern Festival"},"description":null,"group":"HOLIDAY"},
  {"scmId":null,"title":"粽情端午","titleHash":"0e528d1dd57705f2","name":{"zh-TW":"粽情端午","en":"Dragon Boat Festival"},"condition":{"source":"于端午节登录","sourceHash":"f976c534bc24b0ed","zh-TW":"於端午節登入","en":"Log in on the Dragon Boat Festival"},"description":null,"group":"HOLIDAY"},
  {"scmId":null,"title":"鹊桥相会","titleHash":"25a1c1682ae6524f","name":{"zh-TW":"鵲橋相會","en":"Magpie Bridge Reunion"},"condition":{"source":"于七夕节登录","sourceHash":"6d925c723005f9a3","zh-TW":"於七夕節登入","en":"Log in on Qixi"},"description":null,"group":"HOLIDAY"},
  {"scmId":null,"title":"月圆人团圆","titleHash":"8fdb7f3f57236083","name":{"zh-TW":"月圓人團圓","en":"Full Moon Reunion"},"condition":{"source":"于中秋节登录","sourceHash":"1e7dd432391452a2","zh-TW":"於中秋節登入","en":"Log in on the Mid-Autumn Festival"},"description":null,"group":"HOLIDAY"},
  {"scmId":null,"title":"腊八寒冬","titleHash":"a8e5f0cc6333d29a","name":{"zh-TW":"臘八寒冬","en":"Laba Winter"},"condition":{"source":"于腊八节登录","sourceHash":"49b04f21e9c45d8f","zh-TW":"於臘八節登入","en":"Log in on the Laba Festival"},"description":null,"group":"HOLIDAY"},
  {"scmId":null,"title":"新年新气象","titleHash":"62dca2177400f4c4","name":{"zh-TW":"新年新氣象","en":"New Year, New Start"},"condition":{"source":"于元旦登录","sourceHash":"101097383f8870d1","zh-TW":"於元旦登入","en":"Log in on New Year's Day"},"description":null,"group":"HOLIDAY"},
  {"scmId":null,"title":"星际有情人","titleHash":"a29a50b55160e4f6","name":{"zh-TW":"星際有情人","en":"Star-Crossed Lovers"},"condition":{"source":"于情人节登录","sourceHash":"9bfad27b0cfa2c22","zh-TW":"於情人節登入","en":"Log in on Valentine's Day"},"description":null,"group":"HOLIDAY"},
  {"scmId":null,"title":"星际整蛊师","titleHash":"da77ea3b85037387","name":{"zh-TW":"星際整蠱師","en":"Interstellar Prankster"},"condition":{"source":"于愚人节登录","sourceHash":"432faab12e1578c1","zh-TW":"於愚人節登入","en":"Log in on April Fools' Day"},"description":null,"group":"HOLIDAY"},
  {"scmId":null,"title":"星际劳模","titleHash":"67014b814496dd7a","name":{"zh-TW":"星際勞模","en":"Interstellar Model Worker"},"condition":{"source":"于劳动节登录","sourceHash":"d67835a0faef1a59","zh-TW":"於勞動節登入","en":"Log in on Labour Day"},"description":null,"group":"HOLIDAY"},
  {"scmId":null,"title":"童心未泯","titleHash":"673b02fc63cf64d1","name":{"zh-TW":"童心未泯","en":"Young at Heart"},"condition":{"source":"于儿童节登录","sourceHash":"c8a435834bc83ca6","zh-TW":"於兒童節登入","en":"Log in on Children's Day"},"description":null,"group":"HOLIDAY"},
  {"scmId":null,"title":"星际鬼才","titleHash":"2a12469a9c099f18","name":{"zh-TW":"星際鬼才","en":"Interstellar Mastermind"},"condition":{"source":"在万圣节登录，Trick or Treat!","sourceHash":"c3b8b3929f707fa3","zh-TW":"在萬聖節登入，Trick or Treat!","en":"Log in on Halloween. Trick or treat!"},"description":null,"group":"HOLIDAY"},
  {"scmId":null,"title":"星际圣诞","titleHash":"f453a760a9ed441c","name":{"zh-TW":"星際聖誕","en":"Interstellar Christmas"},"condition":{"source":"于圣诞节登录","sourceHash":"cffc673d006f9715","zh-TW":"於聖誕節登入","en":"Log in on Christmas Day"},"description":null,"group":"HOLIDAY"},
  {"scmId":null,"title":"登高望远","titleHash":"a0ee5df982d35974","name":{"zh-TW":"登高望遠","en":"Double Ninth Heights"},"condition":{"source":"在重阳节登录，遍插茱萸","sourceHash":"33db7d4ecb05b5a1","zh-TW":"在重陽節登入，遍插茱萸","en":"Log in on the Double Ninth Festival and wear a sprig of dogwood"},"description":null,"group":"HOLIDAY"},
  {"scmId":null,"title":"国庆节","titleHash":"0aaf1f62f7a179c2","name":{"zh-TW":"國慶節","en":"National Day"},"condition":{"source":"在国庆节登录，为祖国庆生","sourceHash":"70b4c50bd3432dce","zh-TW":"在國慶節登入，為祖國慶生","en":"Log in on National Day to celebrate the nation's birthday"},"description":null,"group":"HOLIDAY"},
  {"scmId":null,"title":"春节欢庆","titleHash":"09a56aaea7f655cb","name":{"zh-TW":"春節歡慶","en":"Spring Festival Cheer"},"condition":{"source":"参与2026年春节机器人QQ机器人签到活动!","sourceHash":"074539f41808ce31","zh-TW":"參與2026年春節機器人QQ機器人簽到活動！","en":"Join the 2026 Spring Festival QQ bot check-in event!"},"description":null,"group":"EVENT_LIMITED"},
  {"scmId":null,"title":"春节精英","titleHash":"b0b282414229082e","name":{"zh-TW":"春節精英","en":"Spring Festival Elite"},"condition":{"source":"2026年春节签到活动累计签到排名前10%","sourceHash":"c586d2457591914e","zh-TW":"2026年春節簽到活動累計簽到排名前10%","en":"Finish in the top 10% of total check-ins in the 2026 Spring Festival event"},"description":null,"group":"EVENT_LIMITED"},
  {"scmId":null,"title":"签到达人","titleHash":"6608669d70a1ecb2","name":{"zh-TW":"簽到達人","en":"Daily Check-in Pro"},"condition":{"source":"2026年春节签到活动中连续签到天数达到28天及以上","sourceHash":"b7c80b237215cc04","zh-TW":"2026年春節簽到活動中連續簽到天數達到28天及以上","en":"Check in 28 days in a row or more in the 2026 Spring Festival event"},"description":null,"group":"EVENT_LIMITED"},
  {"scmId":null,"title":"萌新启航","titleHash":"a3fc36f1c85ca843","name":{"zh-TW":"萌新啟航","en":"Rookie Launch"},"condition":{"source":"注册账号30天","sourceHash":"d334df36538f1142","zh-TW":"註冊帳號30天","en":"Account registered for 30 days"},"description":null,"group":"NORMAL|SPECIAL"},
  {"scmId":null,"title":"中登","titleHash":"e0e65ca7016281d1","name":{"zh-TW":"中登","en":"Seasoned Pilot"},"condition":{"source":"注册账号90天","sourceHash":"b2e53748065e3c9c","zh-TW":"註冊帳號90天","en":"Account registered for 90 days"},"description":null,"group":"NORMAL|SPECIAL"},
  {"scmId":null,"title":"纵横星海","titleHash":"851f394204351914","name":{"zh-TW":"縱橫星海","en":"Master of the Stars"},"condition":{"source":"注册账号365天","sourceHash":"4b450f561867b0a5","zh-TW":"註冊帳號365天","en":"Account registered for 365 days"},"description":null,"group":"NORMAL|SPECIAL"},
  {"scmId":null,"title":"攻略新手","titleHash":"6a1e4d28244ff0f4","name":{"zh-TW":"攻略新手","en":"Guide Novice"},"condition":{"source":"累计提交10次通过审核的物品攻略","sourceHash":"67cd6678545bd8ca","zh-TW":"累計提交10次通過審核的物品攻略","en":"Submit 10 approved item guides"},"description":null,"group":"NORMAL|SPECIAL"},
  {"scmId":null,"title":"攻略达人","titleHash":"814a0ad1ab4a5e09","name":{"zh-TW":"攻略達人","en":"Guide Expert"},"condition":{"source":"累计提交50次通过审核的物品攻略","sourceHash":"22e1fadd0eeb6eae","zh-TW":"累計提交50次通過審核的物品攻略","en":"Submit 50 approved item guides"},"description":null,"group":"NORMAL|SPECIAL"},
  {"scmId":null,"title":"攻略大师","titleHash":"0d4bc336e33164a3","name":{"zh-TW":"攻略大師","en":"Guide Master"},"condition":{"source":"累计提交100次通过审核的物品攻略","sourceHash":"58ab6685761a89a0","zh-TW":"累計提交100次通過審核的物品攻略","en":"Submit 100 approved item guides"},"description":null,"group":"NORMAL|SPECIAL"},
  {"scmId":null,"title":"初涉商海","titleHash":"c62bdc3b517c136f","name":{"zh-TW":"初涉商海","en":"First Trade"},"condition":{"source":"累计完成10笔交易订单","sourceHash":"88bf415c9ea5255b","zh-TW":"累計完成10筆交易訂單","en":"Complete 10 trade orders"},"description":null,"group":"NORMAL|SPECIAL"},
  {"scmId":null,"title":"商业精英","titleHash":"1385056e814b5742","name":{"zh-TW":"商業精英","en":"Business Elite"},"condition":{"source":"累计完成50笔交易订单","sourceHash":"4247ef6b20fc1cf0","zh-TW":"累計完成50筆交易訂單","en":"Complete 50 trade orders"},"description":null,"group":"NORMAL|SPECIAL"},
  {"scmId":null,"title":"商业大亨","titleHash":"ae4ceab7b04a7287","name":{"zh-TW":"商業大亨","en":"Business Tycoon"},"condition":{"source":"累计完成100笔交易订单","sourceHash":"f81e8f832f3d1305","zh-TW":"累計完成100筆交易訂單","en":"Complete 100 trade orders"},"description":null,"group":"NORMAL|SPECIAL"},
  {"scmId":null,"title":"猎头帮","titleHash":"187cd22a414fc8f8","name":{"zh-TW":"獵頭幫","en":"Headhunters"},"condition":{"source":"累计卖出10个头部物品","sourceHash":"0f04a547f4f4a53f","zh-TW":"累計賣出10個頭部物品","en":"Sell 10 head items"},"description":null,"group":"NORMAL|SPECIAL"},
  {"scmId":null,"title":"猎头帮首脑","titleHash":"85d6f28c5faf89e4","name":{"zh-TW":"獵頭幫首腦","en":"Headhunter Boss"},"condition":{"source":"累计卖出100个头部物品","sourceHash":"78c9f39394ded36e","zh-TW":"累計賣出100個頭部物品","en":"Sell 100 head items"},"description":null,"group":"NORMAL|SPECIAL"}
]
''';

typedef _Name = ({String zhTw, String en});
typedef _TextTranslation = ({String sourceHash, String zhTw, String en});
typedef _Entry = ({String titleHash, _Name name, _TextTranslation? condition});

final _entries = {
  for (final row in (jsonDecode(_table) as List).cast<Map<String, dynamic>>())
    scmAchievementKey(
      row['group'] == scmDailyGroup ? 'NORMAL' : row['group'] as String,
      row['title'] as String,
    ): _entry(
      row,
    ),
};

_Entry _entry(Map<String, dynamic> row) {
  final name = row['name'] as Map<String, dynamic>;
  final condition = row['condition'] as Map<String, dynamic>?;
  return (
    titleHash: row['titleHash'] as String,
    name: (zhTw: name['zh-TW'] as String, en: name['en'] as String),
    condition: condition == null
        ? null
        : (
            sourceHash: condition['sourceHash'] as String,
            zhTw: condition['zh-TW'] as String,
            en: condition['en'] as String,
          ),
  );
}

_Entry? _find(ScmAchievementKey? key) {
  if (key == null) return null;
  for (final candidate in scmAchievementCandidates(key)) {
    final row = _entries[candidate];
    if (row != null) return row;
  }
  return null;
}

String scmAchievementSourceHash(String text) =>
    sha256.convert(utf8.encode(text)).toString().substring(0, 16);

({String zhTw, String en})? scmAchievementTranslatedNames(
  ScmAchievementKey? key,
  String sourceTitle,
) {
  // The fingerprint is of the lookup key title, so "星际圣诞！" and
  // "星际圣诞" share a translation, as they share HK points (review R1).
  final row = _find(key);
  if (row == null ||
      key == null ||
      row.titleHash != scmAchievementSourceHash(key.title)) {
    return null;
  }
  return row.name;
}

String scmAchievementName(
  ScmAchievementKey? key,
  String sourceTitle,
  String language,
) {
  final translated = scmAchievementTranslatedNames(key, sourceTitle);
  return _localized(language, translated?.zhTw, translated?.en) ?? sourceTitle;
}

String scmAchievementCondition(
  ScmAchievementKey? key,
  String displayCondition,
  String language,
) {
  final translated = _find(key)?.condition;
  if (translated == null ||
      translated.sourceHash != scmAchievementSourceHash(displayCondition)) {
    return displayCondition;
  }
  return _localized(language, translated.zhTw, translated.en) ??
      displayCondition;
}

String? _localized(String language, String? zhTw, String? en) {
  final locale = language.toLowerCase();
  if (locale == 'zh-tw' ||
      locale == 'zh-hant' ||
      locale.startsWith('zh-hant-')) {
    return zhTw;
  }
  if (locale == 'en' || locale.startsWith('en-')) return en;
  return null;
}
