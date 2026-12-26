import 'marketplace_port.dart';
import 'marketplace_recovery.dart';
import 'marketplace_trade_details.dart';

String? tradeAction(MarketRow r) {
  final role = r['actorRole'], state = r['deliveryStatus'];
  if (role != 'buyer' && role != 'seller') return null;
  if (state != 3 && r['transactionStatus'] != 1) return null;
  if (state == 0 && role == 'buyer' && r['creatorType'] == 0) return 'approve';
  if (state == 1 && role == 'seller') return 'ship';
  if (state == 2 && role == 'buyer' && !tradeReceiptExpired(r)) {
    return 'receive';
  }
  if (state == 3 &&
      r['transactionStatus'] == 2 &&
      r['${role}CommentId'] == null &&
      r['reviewedLocally'] != true) {
    return 'review';
  }
  return null;
}

bool tradeCanCancel(MarketRow r) =>
    ['buyer', 'seller'].contains(r['actorRole']) &&
    r['transactionStatus'] == 1 &&
    [0, 1].contains(r['deliveryStatus']);
String tradeError(Object e, {bool writing = false}) =>
    switch (marketplaceFailureCode(e)) {
      'marketplace.report_expired' => "已超过 7 天，不能举报",
      'marketplace.report_exists' => "你已举报过此交易，请查看处理状态。",
      'marketplace.trade_blocked_self' => "你已拉黑对方，不能发起交易。",
      'marketplace.trade_blocked_other' => "对方已拉黑你，不能发起交易。",
      'marketplace.trade_restricted' => "你的账号已被限制交易，请联系 SCM。",
      'marketplace.trade_rate_limited' => "操作过于频繁，请稍后再试。",
      'marketplace.trade_quantity_unavailable' => "数量超过当前可交易数量，请刷新后减少数量。",
      'marketplace.trade_listing_unavailable' => "挂单已下架或不存在，请选择其他挂单。",
      'marketplace.trade_expired' => "交易或挂单已过期，请刷新查看当前状态。",
      'marketplace.reauthorize_required' => '需要重新授权 SCM 才能操作',
      'marketplace.offline' => '当前无法连接 SCM（离线或功能不可用）',
      'marketplace.invalid_request' => '请求未发出，请检查填写内容后重试',
      'marketplace.context_changed' => '当前账号或连接已变化，请刷新后重试',
      'marketplace.sign_in_required' => '请先登录 SCM，再打开我的交易。',
      'marketplace.forbidden' => '交易功能暂时不可用，请稍后再试；一直这样请联系支持',
      'marketplace.state_changed' => '交易状态已变化，请查看更新后的交易单再操作。',
      'marketplace.not_participant' => '此交易不属于当前账号，请核对登录账号。',
      'marketplace.busy' => '上一项操作仍在处理中，请稍候。',
      'marketplace.trade_rejected' => '服务器未接受此操作。请核对交易状态、数量和账号限制后再试。',
      'marketplace.account_unbound' =>
        '你的 SCM 账号还没有绑定游戏账号，暂时不能交易。请先在 SCM 网站「设置 → 验证」完成绑定，再回到这里重试。',
      'marketplace.trade_time_required' =>
        '你还没有设置交易时段，SCM 暂时不允许发起交易。请在 SCM 网站「个人档案」里设置并保存交易时段，再回到这里重试；已填的内容会保留。',
      'marketplace.contact_required' =>
        '你还没有设置联系方式，SCM 暂时不允许发起交易。请在 SCM 网站「个人档案」里填写联系方式，再回到这里重试；已填的内容会保留。',
      'marketplace.account_abnormal' =>
        'SCM 显示你的游戏账号状态异常，暂时不能交易。请在 SCM 网站「设置 → 验证」重新验证游戏账号后再试。',
      'marketplace.account_banned' => '你的 SCM 账号已被永久封禁，无法交易。如有疑问请联系 SCM。',
      'marketplace.own_listing' => '这是你自己发布的挂单，不能和自己交易。',
      final code when marketQualityRejections.contains(code) =>
        '服务器未接受此操作。请核对交易状态、数量和账号限制后再试。',
      _ => writing ? '操作已发出，但没有收到结果。请先刷新交易单确认，不要重复提交。' : '暂时读不到交易',
    };

/// SCM refused the item or its quality; nothing was written.
const marketQualityRejections = {
  'marketplace.listing_not_tradable',
  'marketplace.listing_quality_invalid',
  'marketplace.listing_quality_warehouse',
  'marketplace.listing_quality_locked',
};

/// SCM account checks that reject a trade before it is created. These are
/// definite answers (nothing was written), so the draft stays and retry is safe.
const tradeAccountPrechecks = {
  'marketplace.report_expired',
  'marketplace.report_exists',
  'marketplace.trade_blocked_self',
  'marketplace.trade_blocked_other',
  'marketplace.trade_restricted',
  'marketplace.trade_rate_limited',
  'marketplace.trade_quantity_unavailable',
  'marketplace.trade_listing_unavailable',
  'marketplace.trade_expired',
  'marketplace.account_unbound',
  'marketplace.trade_time_required',
  'marketplace.contact_required',
  'marketplace.account_abnormal',
  'marketplace.account_banned',
  'marketplace.own_listing',
};

bool marketUncertainTradeFailure(String? code) => !const {
  ...marketplacePreflightFailures,
  'marketplace.sign_in_required',
  'marketplace.forbidden',
  'marketplace.state_changed',
  'marketplace.not_participant',
  'marketplace.busy',
  ...tradeAccountPrechecks,
  'marketplace.trade_rejected',
  ...marketQualityRejections,
}.contains(code);
