import '../../app/routing/chat_window_entry.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_menu_anchor.dart';
import 'marketplace_bundle_copy.dart';
import 'marketplace_details.dart' show marketIsMine, marketOrderSide;
import 'marketplace_dialog_scope.dart';
import 'marketplace_controller.dart';
import 'marketplace_copy.dart';
import 'marketplace_hall_drawers.dart' show marketFollowToggle;
import 'marketplace_listing_copy.dart';
import 'marketplace_listing_duplicate.dart';
import 'marketplace_order_sheet.dart';
import 'marketplace_port.dart';
import 'marketplace_publish_entry.dart';
import 'marketplace_trade_chat_entry.dart';
import 'marketplace_trade_confirm.dart';
import 'marketplace_trade_sheet.dart';
import 'marketplace_widgets.dart'
    show marketIsChecklist, marketItemId, marketOrderTitle;

/// Right-click menus of the trading hall (context menu step 4). Each list
/// offers the same actions as the row's "⋯" or hover drawer, in the plan's
/// order: open, trade, follow, copy; red, confirmed actions last. Undoable
/// ones (下架, 取消关注) are neither red nor confirmed (user D113).

/// The hall hosted in the in-game menu overlay (a panel) gets no right-click
/// menus this version (context menu plan 3.5).
bool _inPanel(BuildContext context) =>
    !MarketplaceDialogScope.useRootNavigator(context);

StarBridgeMenuEntry _entry(
  String id,
  String label,
  VoidCallback? run, {
  Object? group,
  StarBridgeMenuTone tone = StarBridgeMenuTone.normal,
  String? disabledReason,
}) => StarBridgeMenuEntry(
  id: id,
  label: label,
  controlKey: ValueKey('market-menu-$id'),
  group: group,
  tone: tone,
  disabledReason: disabledReason,
  child: Text(label),
  onActivate: run == null
      ? null
      : (source) =>
            unawaited(runStarBridgeActivation<void>(source, () async => run())),
);

StarBridgeMenuEntry? _copyName(BuildContext context, MarketRow row) =>
    _copyText(context, '${row['name'] ?? ''}');

StarBridgeMenuEntry? _copyText(BuildContext context, String text) {
  final name = text.trim();
  return name.isEmpty
      ? null
      : _entry(
          'copy-name',
          marketText(context, 'menuCopyName'),
          () => unawaited(Clipboard.setData(ClipboardData(text: name))),
          group: 'copy',
        );
}

/// 我的挂单 (listings page): the "⋯" actions plus 编辑; 删除 is red, greyed
/// with its reason while a trade is in progress.
List<StarBridgeMenuEntry> marketMyListingMenu(
  BuildContext context,
  MarketRow row, {
  required bool busy,
  required VoidCallback edit,
  VoidCallback? copyAsNew,
  required VoidCallback toggleVisible,
  required VoidCallback delete,
}) {
  if (_inPanel(context)) return const [];
  final ongoing = row['hasOngoingTransactions'] == true;
  return [
    _entry('edit', listingText(context, '编辑'), busy ? null : edit),
    if (copyAsNew != null)
      _entry(
        'copy-new',
        listingText(context, '复制为新挂单'),
        busy ? null : copyAsNew,
      ),
    _entry(
      'visibility',
      listingText(context, row['visible'] == true ? '下架' : '上架'),
      busy ? null : toggleVisible,
    ),
    ?_copyName(context, row),
    _entry(
      'delete',
      '${listingText(context, '删除')}…',
      busy || ongoing ? null : delete,
      group: 'danger',
      tone: StarBridgeMenuTone.danger,
      disabledReason: ongoing ? listingText(context, '有进行中的交易') : null,
    ),
  ];
}

/// Hall "我的" card: the drawer's 改价 / 下架(上架) / 复制.
List<StarBridgeMenuEntry> marketMineMenu(
  BuildContext host,
  MarketplaceController c,
  MarketRow row,
) {
  if (_inPanel(host)) return const [];
  return [
    _entry(
      'edit',
      marketText(host, 'drawerEdit'),
      () => unawaited(openMarketListingAction(host, c, row, 'edit')),
    ),
    _entry(
      'visibility',
      marketText(host, row['visible'] == true ? 'drawerHide' : 'drawerShow'),
      () => unawaited(openMarketListingAction(host, c, row, 'visibility')),
    ),
    if (listingCanCopy(row, c.fullOrders))
      _entry(
        'copy-new',
        listingText(host, '复制为新挂单'),
        () => unawaited(openMarketListingAction(host, c, row, 'copy')),
      ),
    ?_copyName(host, row),
  ];
}

/// A hall listing card (someone else's or mine): 看物品 / 看清单 / 看详情,
/// 购买… or 出售给他… (the existing confirmation), 关注, copy.
List<StarBridgeMenuEntry> marketListingMenu(
  BuildContext host,
  MarketplaceController c,
  MarketRow row,
) {
  if (_inPanel(host)) return const [];
  // Hall rows are SCM orders: the same readings as the card and its drawer.
  final mine = marketIsMine(row);
  final itemId = marketItemId(row);
  final barter = row['displayType'] == 3;
  final checklist = marketIsChecklist(row);
  final buy = marketOrderSide(row) == 'buy';
  return [
    if (itemId != null || checklist || barter)
      _entry(
        'open',
        checklist
            ? bundleText(host, '看清单')
            : barter
            ? bundleText(host, '看详情')
            : marketText(host, 'drawerItem'),
        () => checklist || barter
            ? unawaited(showMarketOrder(host, c, row))
            : c.openItem(itemId!),
      ),
    if (c.trades.supported && !barter && !mine)
      _entry(
        'trade',
        '${marketText(host, buy ? 'drawerSellTo' : 'drawerBuy')}…',
        () => unawaited(confirmMarketTrade(host, c, row)),
      ),
    if (itemId != null && !checklist && !barter)
      _entry(
        'follow',
        marketText(host, c.favorites.contains(itemId) ? 'unfollow' : 'follow'),
        marketFollowToggle(host, c, itemId),
      ),
    ?_copyText(host, marketOrderTitle(host, row)),
  ];
}

/// A catalogue or trending item: 看报价, 关注 / 取消关注, copy.
List<StarBridgeMenuEntry> marketItemMenu(
  BuildContext host,
  MarketplaceController c,
  MarketRow row,
  int itemId,
) {
  if (_inPanel(host)) return const [];
  return [
    _entry('open', marketText(host, 'drawerQuotes'), () => c.openItem(itemId)),
    _entry(
      'follow',
      marketText(host, c.favorites.contains(itemId) ? 'unfollow' : 'follow'),
      marketFollowToggle(host, c, itemId),
    ),
    ?_copyText(host, marketOrderTitle(host, row)),
  ];
}

/// A watched item: 看报价, copy, then 取消关注 (undoable: not red, no
/// confirmation; the caller's undo readout stays). Greyed while preferences
/// save or failed, like the row's heart (R1 P1-1).
List<StarBridgeMenuEntry> marketWatchMenu(
  BuildContext host,
  MarketplaceController c,
  int itemId, {
  required String name,
  required VoidCallback? unfollow,
}) {
  if (_inPanel(host)) return const [];
  return [
    _entry('open', marketText(host, 'drawerQuotes'), () => c.openItem(itemId)),
    ?_copyText(host, name),
    _entry(
      'unfollow',
      marketText(host, 'unfollow'),
      c.savingPreferences || c.preferencesFailed ? null : unfollow,
      group: 'watch',
    ),
  ];
}

/// 我的交易 row: open the trade sheet, message the counterparty, copy the
/// trade number. Cancelling, reporting and blocking stay in the sheet,
/// where their state rules and confirmations live.
List<StarBridgeMenuEntry> marketTradeMenu(
  BuildContext host,
  MarketplaceController c,
  MarketRow trade,
) {
  if (_inPanel(host)) return const [];
  final number = '${trade['transactionNumber'] ?? ''}'.trim();
  final chat = '${trade['counterpartyChat'] ?? ''}'.trim();
  return [
    _entry(
      'open-trade',
      marketText(host, 'menuOpenTrade'),
      () => unawaited(showTrade(host, c, trade)),
    ),
    if (chat.isNotEmpty && c.tradeChat != null)
      _entry(
        'message',
        tradeChatEntryText(host, '私信对方'),
        ChatWindowScope.disabledReason(host) != null ? null : () => unawaited(messageTradeCounterparty(host, c, trade)),
          disabledReason: ChatWindowScope.disabledReason(host),
      ),
    if (number.isNotEmpty)
      _entry(
        'copy-trade-no',
        marketText(host, 'menuCopyTradeNo'),
        () => unawaited(Clipboard.setData(ClipboardData(text: number))),
        group: 'copy',
      ),
  ];
}
