import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_choice_chip.dart';
import '../../design_system/interaction/starbridge_text_context_menu.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'marketplace_listing_copy.dart';
import 'marketplace_listing_draft.dart';
import 'marketplace_listing_publish_widgets.dart';

/// The quality part of the item step: SCM's own grades as choices, or a number
/// box with the range SCM gives.
class ListingQualityField extends StatelessWidget {
  const ListingQualityField(this.draft, {required this.onChanged, super.key});
  final ListingDraft draft;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final rule = draft.qualityRule;
    final choices = rule.choicesFor(draft.side);
    final note = TextStyle(fontSize: 12, color: context.tokens.colors.textSecondary);
    void pick(String value) {
      draft
        ..quality = value
        ..staleQuality = '';
      onChanged();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          children: [
            // A buy order names the least quality it accepts (user 2026-11-07).
            ListingLabel(draft.side == 'buy' ? '最低品质（低于这个品质的不要）' : '品质（这件物品有制造品质）'),
            // Beside the label: a box of its own pushed the buttons out of a 720 px window.
            if (draft.staleQuality.isNotEmpty)
              Text(
                listingText(context, '原来的品质是 {n}，现在不在可选的档位里，请重新选择。', {'n': draft.staleQuality}),
                style: note.copyWith(color: context.tokens.colors.warning, fontWeight: FontWeight.w600),
              ),
          ],
        ),
        if (choices != null)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!rule.required)
                StarBridgeChoiceChip(
                  key: const ValueKey('publish-quality-none'),
                  label: listingText(context, '不填品质'),
                  selected: draft.quality.isEmpty && draft.staleQuality.isEmpty,
                  onSelected: (_) => pick(''),
                ),
              for (final value in choices)
                StarBridgeChoiceChip(
                  key: ValueKey('publish-quality-$value'),
                  label: '$value',
                  selected: draft.quality == '$value',
                  onSelected: (_) => pick('$value'),
                ),
            ],
          )
        else
          Row(
            children: [
              SizedBox(
                width: 140,
                child: TextFormField(
                  key: ValueKey('publish-quality-of-${draft.item['id']}'),
                  initialValue: draft.quality,
                  keyboardType: TextInputType.number,
                  decoration: listingInputDecoration(context),
                  onChanged: pick,
                  contextMenuBuilder: starBridgeTextContextMenu,
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  rule.min == 0 && rule.maxFor(draft.side) == 1000
                      ? listingText(context, '0～1000，按游戏内显示填写')
                      : listingText(context, '{min}～{max}，按游戏内显示填写',
                          {'min': '${rule.min}', 'max': '${rule.maxFor(draft.side)}'}),
                  style: note,
                ),
              ),
            ],
          ),
        if (rule.required)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(listingText(context, '这件物品必须填写品质'), style: note),
          ),
      ],
    );
  }
}
