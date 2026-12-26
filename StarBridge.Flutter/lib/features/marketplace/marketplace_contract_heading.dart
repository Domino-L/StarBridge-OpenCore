import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'marketplace_contracts_copy.dart';
import 'marketplace_surfaces.dart';
import 'marketplace_trade_style.dart';
import 'marketplace_widgets.dart';

Widget contractHeading(
  BuildContext context, {
  required bool narrow,
  required int count,
  required int total,
  required String sort,
  required ValueChanged<String> onSort,
  required VoidCallback onPublish,
}) {
  final summary = Text(
    contractText(context, '本页 {n} 个（共 {total} 个）· {sort}', {
      'n': '$count',
      'total': '$total',
      'sort': contractText(
        context,
        const {'reward': '报酬最高（本页）', 'deadline': '即将截止（本页）'}[sort] ?? '最新发布',
      ),
    }),
    overflow: TextOverflow.ellipsis,
    style: TextStyle(fontSize: 12, color: context.tokens.colors.textSecondary),
  );
  final actions = <Widget>[
    for (final (key, label) in [
      ('new', '最新发布'),
      ('reward', '报酬最高'),
      ('deadline', '即将截止'),
    ]) ...[
      MarketToggle(
        key: ValueKey(('market-contracts-sort', key)),
        label: Text(contractText(context, label)),
        selected: sort == key,
        onSelected: (_) => onSort(key),
      ),
      if (!narrow) const SizedBox(width: 4),
    ],
    if (!narrow) const SizedBox(width: 8),
    StarBridgeActionButton(
      controlKey: const Key('market-contracts-publish'),
      kind: StarBridgeActionKind.primary,
      nativeStyle: tradePrimaryStyle(context),
      onActivate: (_) => onPublish(),
      child: Text('+ ${contractText(context, '发布合约')}'),
    ),
  ];
  final heading = MarketHeading(
    contractText(context, '公开合约'),
    trailing: narrow
        ? summary
        : Row(
            children: [
              Expanded(child: summary),
              ...actions,
            ],
          ),
  );
  if (!narrow) return heading;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      heading,
      const SizedBox(height: 4),
      Wrap(
        alignment: WrapAlignment.end,
        spacing: 4,
        runSpacing: 4,
        children: actions,
      ),
    ],
  );
}
