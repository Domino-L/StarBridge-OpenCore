import 'package:flutter/widgets.dart';
import 'marketplace_copy.dart';
import 'marketplace_listing_copy.dart';
import 'marketplace_trades_controller.dart';
import 'marketplace_trade_copy.dart';
import 'marketplace_port.dart';
import 'marketplace_recovery.dart';

String listingErrorText(BuildContext context, String? code, String fallback) {
  if (marketplaceRecoveryCopy.containsKey(fallback)) return recoveryText(context, fallback);
  final values = listingErrors[code];
  if (values != null) {
    final locale = marketLocale(context);
    return values[locale == 'en' ? 2 : locale == 'hant' ? 1 : 0];
  }
  if (code != null) {
    final message = tradeError(MarketplaceTradeError(code), writing: true);
    if (marketplaceRecoveryCopy.containsKey(message)) return recoveryText(context, message);
    if (message == '操作已发出，但没有收到结果。请先刷新交易单确认，不要重复提交。') {
      return recoveryText(context, '写入未确认，请刷新挂单后核对');
    }
    return tradeText(context, message);
  }
  return listingText(context, fallback);
}

const listingErrors = <String, List<String>>{
  'marketplace.sign_in_required': ['请先登录 SCM', '請先登入 SCM', 'Sign in to SCM first'],
  'marketplace.forbidden': ['SCM 拒绝了这次操作；一直这样请联系支持。', 'SCM 拒絕了這次操作；一直這樣請聯絡支援。', 'SCM refused this action. If it keeps happening, contact support.'],
  'marketplace.listing_limit': ['挂单已满，请先删除不需要的挂单。', '掛單已滿，請先刪除不需要的掛單。', 'Listing limit reached. Delete listings you no longer need.'],
  'marketplace.listing_same_item_limit': ['同一物品最多发布 3 条挂单。', '同一物品最多發布 3 條掛單。', 'You can publish up to 3 listings for the same item.'],
  'marketplace.listing_manifest_limit': ['清单挂单最多 5 条。', '清單掛單最多 5 條。', 'You can publish up to 5 checklist listings.'],
  'marketplace.listing_item_invalid': ['物品已不可用，请重新选择。', '物品已不可用，請重新選擇。', 'This item is unavailable. Select another item.'],
  'marketplace.listing_invalid': ['请核对物品、单价、数量、品质和地点。', '請核對物品、單價、數量、品質和地點。', 'Check the items, price, quantity, quality and location.'],
  'marketplace.listing_not_tradable': ['有物品不能在 SCM 交易，请换一件，或把它从清单里去掉。', '有物品不能在 SCM 交易，請換一件，或把它從清單裡移除。', 'An item cannot be traded on SCM. Choose another one, or take it out of the checklist.'],
  'marketplace.listing_quality_invalid': ['SCM 不接受这个品质。请重新选择品质，或不填品质再提交。', 'SCM 不接受這個品質。請重新選擇品質，或不填品質再送出。', 'SCM does not accept this quality. Choose another one, or submit without a quality.'],
  'marketplace.listing_quality_warehouse': ['这条挂单的物品来自仓库，不能改品质。', '這條掛單的物品來自倉庫，不能改品質。', 'This listing is backed by warehouse stock, so its quality cannot be changed.'],
  'marketplace.listing_quality_locked': ['有进行中的交易，暂时不能改品质。', '有進行中的交易，暫時不能改品質。', 'This listing has ongoing trades, so its quality cannot be changed yet.'],
  // Reads worked but held no item, so the Host cannot tell which quality field this SCM takes.
  'marketplace.quality_unknown': ['暂时确认不了 SCM 能不能接收品质，这次没有提交。请稍后再试，或去掉品质后再提交。', '暫時無法確認 SCM 能不能接收品質，這次沒有送出。請稍後再試，或去掉品質後再送出。', 'Couldn\'t confirm whether SCM can accept a quality right now, so nothing was submitted. Try again later, or remove the quality and submit.'],
  'marketplace.listing_has_ongoing': ['有进行中的交易，暂时不能删除挂单。', '有進行中的交易，暫時不能刪除掛單。', 'This listing has ongoing trades and cannot be deleted yet.'],
  'marketplace.listing_cannot_publish': ['库存不足或已有交易占用库存，暂时不能上架。', '庫存不足或已有交易佔用庫存，暫時不能上架。', 'Stock is insufficient or reserved by ongoing trades. This listing cannot be published.'],
  'marketplace.listing_quantity_below_ongoing': ['库存不能低于进行中的交易所需数量。', '庫存不能低於進行中的交易所需數量。', 'Stock cannot be lower than the quantity needed by ongoing trades.'],
  'marketplace.checklist_invalid': ['请核对清单数量及物品：每份清单需 2–50 件不重复物品。', '請核對清單數量及物品：每份清單需 2–50 件不重複物品。', 'Check checklist limits and items. Each checklist needs 2–50 distinct items.'],
  'marketplace.template_limit': ['模板数量已达上限，请先删除不需要的模板。', '範本數量已達上限，請先刪除不需要的範本。', 'Template limit reached. Delete templates you no longer need.'],
  'marketplace.template_system': ['系统模板不能修改或删除。', '系統範本不能修改或刪除。', 'System templates cannot be edited or deleted.'],
  'marketplace.not_owner': ['这条挂单或清单不属于当前账号。', '這條掛單或清單不屬於目前帳號。', 'This listing or checklist does not belong to the current account.'],
  // CX-T15: an unknown SCM refusal code arrives as trade_rejected on every write.
  'marketplace.trade_rejected': ['SCM 未接受此操作，请刷新后核对挂单。', 'SCM 未接受此操作，請重新整理後核對掛單。', 'SCM rejected this action. Refresh and check your listings.'],
  'marketplace.listing_rejected': ['SCM 未接受此操作，请刷新后核对挂单。', 'SCM 未接受此操作，請重新整理後核對掛單。', 'SCM rejected this action. Refresh and check your listings.'],
};
