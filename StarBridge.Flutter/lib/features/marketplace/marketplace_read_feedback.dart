import 'package:flutter/widgets.dart';

import 'marketplace_copy.dart';

const _sections = <String, List<String>>{
  'trades': ['交易列表', '交易列表', 'Trade list'],
  'ongoing': ['进行中交易', '進行中交易', 'In-progress trades'],
  'listings': ['挂单', '掛單', 'Listings'],
  'profile': ['交易资料', '交易資料', 'Trade profile'],
  'timeZones': ['时区', '時區', 'Time zones'],
  'items': ['物品', '物品', 'Items'],
  'locations': ['地点', '地點', 'Locations'],
  'history': ['此会话历史消息', '此對話歷史訊息', 'This conversation’s history'],
};
const _reasons = <String, List<String>>{
  'marketplace.partial_read': [
    '本轮仅更新部分交易，未更新内容暂不展示，请刷新。',
    '本輪僅更新部分交易，未更新內容暫不顯示，請重新整理。',
    'Only some trades were updated. Unverified rows are hidden. Refresh to continue.',
  ],
  'marketplace.read_timeout': [
    '本轮读取超过 20 秒，已保留已读内容，请重试。',
    '本輪讀取超過 20 秒，已保留已讀內容，請重試。',
    'This read exceeded 20 seconds. Loaded data was kept. Try again.',
  ],
  'marketplace.forbidden': [
    '读取被拒绝，请稍后重试。',
    '讀取遭拒，請稍後重試。',
    'Access was refused. Try again later.',
  ],
  'marketplace.sign_in_required': [
    '请先登录，再重试。',
    '請先登入，再重試。',
    'Sign in and try again.',
  ],
  'marketplace.authorization_refused': [
    '请先登录，再重试。',
    '請先登入，再重試。',
    'Sign in and try again.',
  ],
  'marketplace.reauthorize_required': [
    '请重新授权，再重试。',
    '請重新授權，再重試。',
    'Reauthorize and try again.',
  ],
  'marketplace.context_changed': [
    '账号或连接已变化，请刷新后重试。',
    '帳號或連線已變更，請重新整理後重試。',
    'The account or connection changed. Refresh and try again.',
  ],
  'failed': [
    '暂时无法读取，已保留已读内容，请重试。',
    '暫時無法讀取，已保留已讀內容，請重試。',
    'Could not load this data. Loaded data was kept. Try again.',
  ],
};

String marketReadFailureText(
  BuildContext context,
  String section,
  String? code,
) {
  final locale = marketLocale(context);
  final index = locale == 'en'
      ? 2
      : locale == 'hant'
      ? 1
      : 0;
  return '${_sections[section]![index]}: ${(_reasons[code] ?? _reasons['failed']!)[index]}';
}
