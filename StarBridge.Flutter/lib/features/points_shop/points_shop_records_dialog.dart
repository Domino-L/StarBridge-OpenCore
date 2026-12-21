import 'dart:async';

import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/scrolling/starbridge_edge_scroll.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'points_shop_dialog_shape.dart';
import 'points_shop_controller.dart';
import 'points_shop_rail.dart';
import 'points_shop_presentation.dart';

/// 全部记录 as a dialog (D216: "记录那里做成一个弹窗就够了"), loading older
/// lines as the list nears its end.
Future<void> showPointsRecordsDialog(
  BuildContext context,
  PointsShopController controller, {
  InteractionSource? source,
}) => showStarBridgeDialog<void>(
  context,
  source: source,
  builder: (context) => _RecordsDialog(controller: controller),
);

class _RecordsDialog extends StatelessWidget {
  const _RecordsDialog({required this.controller});

  final PointsShopController controller;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    // 600 of text, but never wider than the window leaves after the dialog's
    // inset (40 per side) and start padding (24). The end padding moves into
    // the list so its scrollbar sits on the dialog's edge.
    final width = (MediaQuery.sizeOf(context).width - 104).clamp(304.0, 624.0);
    return AlertDialog(
      shape: pointsDialogShape(context),
      key: const ValueKey('points-records-dialog'),
      title: Text(shopText(context, 'recordsTitle')),
      contentPadding: StarBridgeEdgeScroll.dialogContentPadding,
      // Fits its rows; long histories scroll inside at most 460.
      content: StarBridgeEdgeScroll(
        end: StarBridgeEdgeScroll.dialogEnd,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: 460,
            minWidth: width,
            maxWidth: width,
          ),
          child: ListenableBuilder(
            listenable: controller,
            builder: (context, _) {
              final entries = controller.entries;
              if (entries.isEmpty) {
                return StarBridgeEdgeScroll.inset(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Text(
                      shopText(context, 'noRecords'),
                      style: TextStyle(color: tokens.colors.textSecondary),
                    ),
                  ),
                );
              }
              return NotificationListener<ScrollNotification>(
                onNotification: (notification) {
                  if (notification.metrics.extentAfter < 200) {
                    unawaited(controller.loadMoreEntries());
                  }
                  return false;
                },
                child: ListView.separated(
                  key: const ValueKey('points-records'),
                  shrinkWrap: true,
                  padding: StarBridgeEdgeScroll.padding(context),
                  itemCount:
                      entries.length + (controller.hasMoreEntries ? 1 : 0),
                  separatorBuilder: (_, _) => Divider(
                    height: 1,
                    color: tokens.colors.textPrimary.withValues(alpha: 0.06),
                  ),
                  itemBuilder: (context, index) => index < entries.length
                      ? PointsEntryRow(entry: entries[index])
                      : const Padding(
                          padding: EdgeInsets.all(12),
                          child: Center(child: CircularProgressIndicator()),
                        ),
                ),
              );
            },
          ),
        ),
      ),
      actions: [
        StarBridgeActionButton(
          controlKey: const ValueKey('points-records-close'),
          kind: StarBridgeActionKind.secondary,
          autofocus: true,
          onActivate: (source) =>
              dismissStarBridgeDialog(context, source: source),
          child: Text(shopText(context, 'close')),
        ),
      ],
    );
  }
}
