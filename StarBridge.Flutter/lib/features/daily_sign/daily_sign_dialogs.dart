import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../platform/bridge/daily_sign_bridge_models.dart';
import 'daily_sign_controller.dart';
import 'daily_sign_points_copy.dart';
import '../../design_system/styles/daily_sign_palette.dart';
import 'daily_sign_slip.dart';
import 'daily_sign_wordbook.dart';

Future<void> showFullDailySign(
  BuildContext context,
  DailySignController controller,
  void Function(BuildContext, String) openRoom,
) async {
  final sign = controller.sign;
  if (sign == null || controller.phase != DailySignPhase.shown) return;
  final language = dailySignLanguage(Localizations.localeOf(context));
  unawaited(controller.detail(sign, language));
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => ListenableBuilder(
      listenable: controller,
      builder: (_, _) {
        final result = controller.presentation(language);
        return _SignDialog(
          title: dailySignText(language, '整支签', '整支籤', 'Full sign'),
          width: 950,
          language: language,
          body: result == null || result.sign.id != sign.id
              ? Text(
                  dailySignText(
                    language,
                    '今日签已更新',
                    '今日籤已更新',
                    'Today’s sign has changed',
                  ),
                )
              : DailySignDetails(
                  result,
                  openRoom: (tag) {
                    Navigator.of(dialogContext).pop();
                    if (context.mounted) openRoom(context, tag);
                  },
                ),
        );
      },
    ),
    requestFocus: true,
  );
}

final class DailySignDetails extends StatelessWidget {
  const DailySignDetails(this.result, {required this.openRoom, super.key});

  final DailySignPresentation result;
  final ValueChanged<String> openRoom;
  String copy(String cn, String tw, String en) =>
      dailySignText(result.language, cn, tw, en);

  @override
  Widget build(BuildContext context) {
    final sign = result.sign;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: result.rarity,
                style: TextStyle(
                  color: DailySignPalette.rarity(sign.rarity),
                  fontSize: 22,
                ),
              ),
              TextSpan(
                text: ' · ${result.fortune}',
                style: const TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
        if (result.description case final description?)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(description),
          ),
        const SizedBox(height: 20),
        _detail(
          copy('今日外号', '今日外號', 'Nickname'),
          result.nickname ?? result.neutral,
        ),
        const SizedBox(height: 16),
        if (!sign.blank) ...[
          Wrap(
            spacing: 32,
            runSpacing: 12,
            children: [
              if (sign.good.isNotEmpty)
                _actions(
                  copy('宜', '宜', 'Do'),
                  sign.good,
                  DailySignPalette.good,
                ),
              if (sign.bad.isNotEmpty)
                _actions(
                  copy('忌', '忌', 'Avoid'),
                  sign.bad,
                  DailySignPalette.warning,
                ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        Wrap(
          spacing: 26,
          runSpacing: 14,
          children: [
            // D615: no ride, no row. A "no content" line read like an error.
            if (result.vehicleName case final ride?)
              _detail(
                copy('今日座驾', '今日座駕', 'Today’s ride'),
                ride,
                note: result.vehicleLine,
              ),
            if (result.hour case final hour?)
              _detail(copy('吉时', '吉時', 'Lucky hour'), hour),
            if (!sign.blank && sign.number != null)
              _detail(copy('幸运数字', '幸運數字', 'Lucky number'), sign.number!),
            if (result.items.isNotEmpty)
              _detail(
                copy('幸运物品', '幸運物品', 'Lucky items'),
                dailySignItemLine(result.items),
                // Wide enough for two names side by side.
                maxWidth: 520,
              ),
            if (sign.points case final points?)
              _detail(
                dailySignPointsTitle(copy),
                '+${points.base + points.bonus}',
                note: dailySignPointsNote(points, copy),
              ),
          ],
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, bounds) {
        final compact = bounds.maxWidth < 570;
        final slip = SizedBox(
          width: compact ? 110 : 196 * 1.28,
          height: compact ? 220 : 440 * 1.28,
          child: DailySignSlip(
            rarityKey: sign.rarity,
            rarity: result.rarity,
            language: result.language,
            fortune: sign.blank ? null : result.fortune,
            engraved: true,
            edge: 1,
            engraving: 1,
          ),
        );
        return compact
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [slip, const SizedBox(height: 20), content],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  slip,
                  const SizedBox(width: 40),
                  Expanded(child: content),
                ],
              );
      },
    );
  }

  Widget _detail(
    String label,
    String value, {
    String? note,
    double maxWidth = 255,
  }) => ConstrainedBox(
    constraints: BoxConstraints(maxWidth: maxWidth),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(color: DailySignPalette.muted, fontSize: 15),
        ),
        Text(
          value,
          style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w700),
        ),
        if (note != null)
          Text(note, style: const TextStyle(color: DailySignPalette.muted)),
      ],
    ),
  );

  Widget _actions(String label, List<DailySignAction> actions, Color color) =>
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 20,
              fontWeight: FontWeight.w700,
            ),
          ),
          for (final action in actions)
            Wrap(
              spacing: 9,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(result.action(action)),
                if (action.roomTag case final tag? when tag.isNotEmpty)
                  TextButton(
                    onPressed: () => openRoom(tag),
                    style: TextButton.styleFrom(
                      enableFeedback: false,
                      foregroundColor: DailySignPalette.blue,
                    ),
                    child: Text(copy('组队房间 ›', '組隊房間 ›', 'Party rooms ›')),
                  ),
              ],
            ),
        ],
      );
}

Future<void> showDailySignOdds(
  BuildContext context,
  DailySignController controller,
  int language,
) => showDialog<void>(
  context: context,
  builder: (_) => _DailySignOddsDialog(controller, language),
);

final class _DailySignOddsDialog extends StatefulWidget {
  const _DailySignOddsDialog(this.owner, this.language);
  final DailySignController owner;
  final int language;

  @override
  State<_DailySignOddsDialog> createState() => _DailySignOddsDialogState();
}

final class _DailySignOddsDialogState extends State<_DailySignOddsDialog> {
  late Future<(DailySignProbabilities?, DailySignWordbook)> _response = _read();
  String copy(String cn, String tw, String en) =>
      dailySignText(widget.language, cn, tw, en);

  Future<(DailySignProbabilities?, DailySignWordbook)> _read() async {
    final odds = await widget.owner.probabilities();
    final words = odds == null
        ? DailySignWordbook.empty
        : await widget.owner.words.load(odds.wordbookVersion);
    return (odds, words);
  }

  @override
  Widget build(BuildContext context) => _SignDialog(
    title: copy('今日签的概率', '今日籤的機率', 'Daily sign odds'),
    width: 920 * 1.28,
    language: widget.language,
    body: FutureBuilder(
      future: _response,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return Text(copy('正在读取概率…', '正在讀取機率…', 'Loading odds…'));
        }
        final odds = snapshot.data?.$1;
        if (odds == null) {
          return Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            children: [
              Text(
                copy('概率暂时用不了', '機率暫時無法使用', 'Odds are temporarily unavailable'),
              ),
              StarBridgeActionButton(
                kind: StarBridgeActionKind.secondary,
                nativeStyle: OutlinedButton.styleFrom(enableFeedback: false),
                onActivate: (_) => setState(() => _response = _read()),
                child: Text(copy('重试', '重試', 'Retry')),
              ),
            ],
          );
        }
        final words = snapshot.data!.$2;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              copy(
                '每人每天一支，北京时间 0 点换新签，抽完不能重抽。',
                '每人每天一支，北京時間 0 點換新籤，抽完不能重抽。',
                'One sign per person per day. Resets at midnight Beijing time.',
              ),
            ),
            _table(
              copy('稀有度', '稀有度', 'Rarity'),
              odds.rarities,
              words,
              slips: true,
            ),
            _table(
              copy('铁签到金签的运势', '鐵籤到金籤的運勢', 'Fortunes for iron through gold'),
              odds.nonQuantum,
              words,
            ),
            _table(
              copy('量子签的运势', '量子籤的運勢', 'Fortunes for quantum'),
              odds.quantum,
              words,
            ),
          ],
        );
      },
    ),
  );

  Widget _table(
    String title,
    List<DailySignOdds> rows,
    DailySignWordbook words, {
    bool slips = false,
  }) => Padding(
    padding: const EdgeInsets.only(top: 22),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 16,
          runSpacing: 10,
          children: [
            for (final row in rows)
              SizedBox(
                width: slips ? 112 : 130,
                child: Column(
                  children: [
                    if (slips)
                      SizedBox(
                        width: 56,
                        height: 86,
                        child: DailySignSlip(
                          rarityKey: row.key,
                          rarity: _label(words, row.key),
                          language: widget.language,
                        ),
                      )
                    else
                      Text(_label(words, row.key), textAlign: TextAlign.center),
                    Text(
                      '${row.percent}%',
                      style: TextStyle(
                        fontFamily: 'Saira',
                        fontSize: 27,
                        fontStyle: FontStyle.italic,
                        foreground: Paint()
                          ..style = PaintingStyle.stroke
                          ..strokeWidth = .8
                          ..color = slips
                              ? DailySignPalette.rarity(row.key)
                              : DailySignPalette.text,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    ),
  );

  String _label(DailySignWordbook words, String key) =>
      words.lookup(key, widget.language) ??
      widget.owner.baseWords.lookup(key, widget.language) ??
      copy('未知', '未知', 'Unknown');
}

final class _SignDialog extends StatelessWidget {
  const _SignDialog({
    required this.title,
    required this.width,
    required this.language,
    required this.body,
  });
  final String title;
  final int language;
  final double width;
  final Widget body;

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: DailySignPalette.dialog,
    shape: const RoundedRectangleBorder(
      side: BorderSide(color: DailySignPalette.line),
    ),
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: width,
        maxHeight: MediaQuery.sizeOf(context).height * .88,
      ),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: DefaultTextStyle(
          style: DefaultTextStyle.of(context).style.copyWith(
            color: DailySignPalette.text,
            fontSize: 16,
            height: 1.4,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 15),
              Flexible(child: SingleChildScrollView(child: body)),
              Align(
                alignment: Alignment.centerRight,
                child: StarBridgeActionButton(
                  kind: StarBridgeActionKind.secondary,
                  nativeStyle: OutlinedButton.styleFrom(
                    enableFeedback: false,
                    foregroundColor: DailySignPalette.text,
                    side: const BorderSide(color: DailySignPalette.line),
                  ),
                  onActivate: (_) => Navigator.of(context).pop(),
                  child: Text(dailySignText(language, '知道了', '知道了', 'Got it')),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
