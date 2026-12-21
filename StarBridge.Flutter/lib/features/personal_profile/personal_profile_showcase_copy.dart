import 'package:flutter/widgets.dart';

import '../../app/localization/app_strings.dart';

/// Words of the Steam-style profile (accepted preview ProfileSteam,
/// 2026-11-02): simplified Chinese, traditional Chinese, English.
String profileShowcaseCopy(BuildContext context, String key) {
  final locale = AppStrings.of(context).locale;
  final i = locale.languageCode == 'en'
      ? 2
      : locale.countryCode == 'TW' || locale.scriptCode == 'Hant'
      ? 1
      : 0;
  return const {
    'empty': ['空位', '空位', 'Empty'],
    'heroEmpty': ['选一个最想展示的成就', '選一個最想展示的成就', 'Choose a featured achievement'],
    'achievementLimit': [
      '已达到成就展柜上限（{n} 个）',
      '已達到成就展櫃上限（{n} 個）',
      'Achievement showcase limit reached ({n})',
    ],
    'achievementRejected': [
      '成就展柜数量超出可用上限，请移除多余展柜。',
      '成就展櫃數量超出可用上限，請移除多餘展櫃。',
      'Remove extra achievement showcases to stay within your limit.',
    ],
    'redeem': ['去兑换', '去兌換', 'Redeem'],
    'salute': ['致敬', '致敬', 'Salutes'],
    'week': ['本周', '本週', 'This week'],
    'received': ['收到的敬礼', '收到的敬禮', 'Salutes received'],
    'saluteOwner': [
      '每位访客每天可以向你敬礼一次。',
      '每位訪客每天可以向你敬禮一次。',
      'Each visitor can salute you once a day.',
    ],
    'send': ['o7 敬礼', 'o7 敬禮', 'o7 Salute'],
    'sent': ['o7 已敬礼', 'o7 已敬禮', 'o7 Saluted'],
    'today': [
      '今天已经敬过礼了，明天还能再敬',
      '今天已經敬過禮了，明天還能再敬',
      'Already saluted today. Come back tomorrow.',
    ],
    'login': ['登录后可用', '登入後可用', 'Sign in to use'],
    'denied': ['你没有向此人敬礼的权限', '你沒有向此人敬禮的權限', 'You cannot salute this person.'],
    'self': ['不能向自己敬礼', '不能向自己敬禮', 'You cannot salute yourself.'],
    'unavailable': [
      '敬礼服务暂不可用，请稍后再试',
      '敬禮服務暫不可用，請稍後再試',
      'Salutes are unavailable. Try again later.',
    ],
    'sending': ['正在敬礼…', '正在敬禮…', 'Sending salute…'],
    'progress': ['成就进度', '成就進度', 'Achievement progress'],
    'complete': ['全收集', '全收集', 'Complete'],
    'other': ['其他', '其他', 'Other'],
    'flagship': ['主力舰', '主力艦', 'Flagship'],
    'saluteCount': ['致敬次数', '致敬次數', 'Salutes'],
    'mainRole': ['主岗位', '主崗位', 'Main role'],
    'setMainRole': ['设为主岗位', '設為主崗位', 'Set as main role'],
    'mainRoleMark': ['（主岗位）', '（主崗位）', ' (main role)'],
    'noneChosen': ['还没有选', '還沒有選', 'None chosen yet'],
    'editBasics': ['基本资料', '基本資料', 'Basics'],
    'mainRoleCancel': ['主岗位 · 取消', '主崗位 · 取消', 'Main role · Remove'],
    'mainRoleWhere': [
      '在编辑个人页面中填写游戏偏好。',
      '在編輯個人頁面中填寫遊戲偏好。',
      'Fill in your play style in Edit profile.',
    ],
    'mainRolePickTitle': ['主岗位', '主崗位', 'Main role'],
    'mainRolePickNote': [
      '从已勾选的岗位里选一个，最多一个；不设也可以。',
      '從已勾選的崗位裡選一個，最多一個；不設也可以。',
      'Pick one of the roles you ticked, at most one. Optional.',
    ],
    'mainRolePickEmpty': [
      '先勾选擅长岗位，再选一个设为主岗位。',
      '先勾選擅長崗位，再選一個設為主崗位。',
      'Tick your roles first, then set one as the main role.',
    ],
    'rhythm': ['活动节奏', '活動節奏', 'Activity'],
    'skilled': ['擅长', '擅長', 'Good at'],
    'wantsToJoin': ['想参与', '想參與', 'Wants to join'],
    'gameplayTitle': ['游戏时长', '遊戲時長', 'Playtime'],
    'weekdays': ['工作日', '工作日', 'Weekdays'],
    'weekends': ['周末', '週末', 'Weekends'],
    'hour0': ['0 点', '0 點', '0:00'],
    'hour24': ['24 点', '24 點', '24:00'],
    'noWindow': ['还没有填写常玩时段', '還沒有填寫常玩時段', 'No usual hours set yet'],
    'tradeTitle': ['交易', '交易', 'Trading'],
    'fromScm': ['来自 SCM', '來自 SCM', 'From SCM'],
    'orgTitle': ['组织', '組織', 'Organizations'],
    'orgShowcase': ['组织展柜', '組織展櫃', 'Organizations'],
    'onlineTitle': ['在线状态', '在線狀態', 'Status'],
    'tradeDaysAndHours': ['交易日与时段', '交易日與時段', 'Trading days and hours'],
    'alwaysPublic': ['始终公开', '始終公開', 'Always public'],
    'statsTitle': ['统计', '統計', 'Stats'],
    'ships': ['艘舰船', '艘艦船', 'ships'],
    'shipsStat': ['舰船', '艦船', 'Ships'],
    'manufacturers': ['制造商', '製造商', 'Manufacturers'],
    'favoriteCount': ['收藏舰船', '收藏艦船', 'Favourite ships'],
    'playtimeStat': ['游戏时长', '遊戲時長', 'Playtime'],
    'serviceTime': ['服役时间', '服役時間', 'In service'],
    'serviceYears': ['{n} 年', '{n} 年', '{n} yr'],
    'serviceDays': ['{n} 天', '{n} 天', '{n} d'],
    'hoursUnit': ['{n} 小时', '{n} 小時', '{n} h'],
    'lastOnline': ['最后上线 {date}', '最後上線 {date}', 'Last online {date}'],
    'editShowcases': ['编辑展柜', '編輯展櫃', 'Edit showcases'],
    'moveUp': ['上移', '上移', 'Move up'],
    'moveDown': ['下移', '下移', 'Move down'],
    'hide': ['移除展柜', '移除展櫃', 'Remove showcase'],
    'addShowcase': ['再加一个展柜', '再加一個展櫃', 'Add a showcase'],
  }[key]![i];
}
