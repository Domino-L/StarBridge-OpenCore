import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../design_system/components/starbridge_page_state.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/interaction/starbridge_snack_bar.dart';
import '../../design_system/interaction/starbridge_timed_snack_bar.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'home_card_state.dart';
import 'home_news.dart';

class HomeNewsCard extends StatelessWidget {
  const HomeNewsCard(this.controller, {required this.text, super.key});

  final HomeNewsController? controller;
  final String Function(String) text;

  static const _kinds = {
    'patch-notes',
    'weekly',
    'twitch-drops',
    'official-article',
    'behind-the-ships',
    'roadmap-roundup',
    'release-preview',
  };

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final source = controller;
    final english = Localizations.localeOf(context).languageCode == 'en';
    final lang = english ? 'en' : 'zh';
    final date = DateFormat(english ? 'MMM d' : 'MM-dd', 'en_US');
    String label(String key) => text('home.news.$key');
    final meta = TextStyle(
      fontSize: tokens.typography.bodySmall,
      color: tokens.colors.textSecondary,
    );

    Future<void> open(BuildContext row, Future<bool> result) async {
      if (await result || !row.mounted) return;
      final host = english
          ? 'robertsspaceindustries.com'
          : 'news.citizenwiki.cn';
      showStarBridgeSnackBar(
        row,
        starBridgeTimedSnackBar(
          content: Text(text('help.scm.openFailed').replaceAll('{host}', host)),
        ),
      );
    }

    Widget entry(HomeNewsItem item) {
      final key = _kinds.contains(item.kind) ? item.kind : 'other';
      final kind = label('kind.$key');
      final stamp = date.format(item.date.toLocal());
      return StarBridgeActionRow(
        inheritContentStyle: true,
        onActivate: (row, _) => open(row, source!.port.open(item.id)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: tokens.typography.body,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              '$kind · $stamp',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: meta,
            ),
          ],
        ),
      );
    }

    Widget content(HomeNews news) {
      if (news.state == HomeNewsState.offline) {
        return HomeCardState(
          child: StarBridgePageState.empty(
            icon: StarBridgeIconSemantic.disconnected,
            title: label('offline'),
          ),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label('title'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: tokens.typography.body,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              StarBridgeActionRow(
                inheritContentStyle: true,
                onActivate: (row, _) =>
                    open(row, source!.port.openSource(lang)),
                child: Text(
                  '${label('source')} ›',
                  style: meta.copyWith(color: tokens.colors.info),
                ),
              ),
            ],
          ),
          SizedBox(height: tokens.space.sm),
          if (news.state == HomeNewsState.unavailable)
            Expanded(
              child: HomeCardState(
                child: StarBridgePageState.failed(
                  title: label('failed'),
                  body: '',
                  actionLabel: text('home.status.retry'),
                  onAction: (_) => source!.refresh(),
                ),
              ),
            )
          else if (news.state == HomeNewsState.loading)
            const Expanded(
              child: HomeCardState(child: StarBridgePageState.loading()),
            )
          else if (news.items.isEmpty)
            Expanded(
              child: HomeCardState(
                child: StarBridgePageState.empty(title: label('empty')),
              ),
            )
          else
            Expanded(
              child: LayoutBuilder(
                builder: (_, bounds) => FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: bounds.maxWidth,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (i, item) in news.items.take(4).indexed) ...[
                          if (i != 0) const SizedBox(height: 6),
                          entry(item),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    }

    return Padding(
      padding: EdgeInsets.all(tokens.space.md),
      child: source == null
          ? content(const HomeNews(HomeNewsState.offline))
          : ValueListenableBuilder<HomeNews>(
              valueListenable: source,
              builder: (_, value, _) => content(value),
            ),
    );
  }
}
