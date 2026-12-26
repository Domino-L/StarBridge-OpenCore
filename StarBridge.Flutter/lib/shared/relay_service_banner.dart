import 'package:flutter/material.dart';

import '../design_system/icons/icon_semantic.dart';
import '../design_system/icons/standard_icon.dart';
import '../design_system/icons/starbridge_icon.dart';
import '../design_system/interaction/starbridge_action_button.dart';
import '../design_system/tokens/starbridge_tokens.dart';
import 'relay_services.dart';
export 'relay_services.dart';

typedef _Copy = (String, String, String);

String _text(BuildContext context, _Copy copy) {
  final locale = Localizations.localeOf(context);
  if (locale.languageCode == 'en') return copy.$3;
  return locale.countryCode == 'TW' || locale.scriptCode == 'Hant'
      ? copy.$2
      : copy.$1;
}

String serviceTitle(BuildContext context, RelayService service) {
  final retired = relayServices.mode(service) == ServiceMode.retired;
  if (service == RelayService.friends) {
    return _text(
      context,
      retired
          ? ('好友目录已停止同步', '好友目錄已停止同步', 'Friend list sync stopped')
          : ('好友目录已暂停同步', '好友目錄已暫停同步', 'Friend list sync paused'),
    );
  }
  final name = _text(context, switch (service) {
    RelayService.organizations => ('组织服务', '組織服務', 'Organization service'),
    RelayService.officialFleet => ('主舰队服务', '主艦隊服務', 'Main fleet service'),
    RelayService.presence => ('在线状态同步', '上線狀態同步', 'Presence sync'),
    RelayService.notifications => ('通知同步', '通知同步', 'Notification sync'),
    RelayService.shipImages => ('舰船图片同步', '艦船圖片同步', 'Ship image sync'),
    RelayService.account => ('账号服务', '帳號服務', 'Account service'),
    RelayService.friends => throw StateError('Unexpected service'),
  });
  return name +
      _text(
        context,
        retired ? ('已停止', '已停止', ' stopped') : ('已暂停', '已暫停', ' paused'),
      );
}

String _hint(BuildContext context, RelayService service) {
  final paused = relayServices.mode(service) == ServiceMode.paused;
  return _text(context, switch (service) {
    RelayService.friends =>
      paused
          ? ('暂时无法添加或删除好友。', '暫時無法新增或刪除好友。', 'You can’t add or remove friends.')
          : ('无法添加或删除好友。', '無法新增或刪除好友。', 'You can’t add or remove friends.'),
    RelayService.organizations =>
      paused
          ? (
              '暂时无法创建或加入组织。',
              '暫時無法建立或加入組織。',
              'You can’t create or join organizations.',
            )
          : (
              '无法创建或加入组织。',
              '無法建立或加入組織。',
              'You can’t create or join organizations.',
            ),
    RelayService.officialFleet => (
      '无法刷新主舰队资料。',
      '無法重新整理主艦隊資料。',
      'Main fleet details can’t be refreshed.',
    ),
    RelayService.presence => (
      '无法更新在线状态。',
      '無法更新上線狀態。',
      'Presence can’t be updated.',
    ),
    RelayService.notifications => (
      '部分通知无法刷新或标为已读。',
      '部分通知無法重新整理或標為已讀。',
      'Some notices can’t be refreshed or marked as read.',
    ),
    RelayService.shipImages => (
      '无法同步共享图片。',
      '無法同步共享圖片。',
      'Shared images can’t be synced.',
    ),
    RelayService.account => (
      '暂时无法登录或刷新账号资料。',
      '暫時無法登入或重新整理帳號資料。',
      'You can’t sign in or refresh account details.',
    ),
  });
}

class RelayServiceBanner extends StatelessWidget {
  const RelayServiceBanner(this.services, {super.key});
  final List<RelayService> services;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: relayServices,
    builder: (context, _) {
      final affected = services.where((s) => s.blocked).toList();
      if (affected.isEmpty) return const SizedBox.shrink();
      final update = relayServices.update;
      final next = _text(
        context,
        update == null
            ? ('暂无可用更新。', '目前沒有可用更新。', 'No update is available yet.')
            : (
                '请将星海舰桥更新到新版本。',
                '請將星海艦橋更新到新版本。',
                'Please update StarBridge to the latest version.',
              ),
      );
      final colors = context.tokens.colors;
      final style = Theme.of(context).textTheme;
      final retired = affected.every(
        (s) => relayServices.mode(s) == ServiceMode.retired,
      );
      return LayoutBuilder(
        builder: (context, box) {
          final compact = box.maxWidth < 560;
          final button = update == null
              ? null
              : StarBridgeActionButton(
                  kind: StarBridgeActionKind.primary,
                  onActivate: (_) => update(),
                  child: Text(_text(context, ('立即更新', '立即更新', 'Update now'))),
                );
          return Semantics(
            liveRegion: true,
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              padding: compact
                  ? const EdgeInsets.all(10)
                  : const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              decoration: BoxDecoration(
                color: colors.warning.withValues(alpha: .085),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: colors.warning.withValues(alpha: .45),
                ),
              ),
              child: Row(
                children: [
                  if (!compact) ...[
                    CircleAvatar(
                      radius: 21,
                      backgroundColor: colors.warning.withValues(alpha: .14),
                      child: StarBridgeIcon(
                        retired
                            ? StarBridgeIconSemantic.windowMaximize
                            : StarBridgeIconSemantic.pending,
                        size: 28,
                        color: colors.warning,
                      ),
                    ),
                    const SizedBox(width: 16),
                  ],
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          affected
                              .map((s) => serviceTitle(context, s))
                              .join(' · '),
                          style: style.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          [
                            for (final s in affected)
                              if (s != RelayService.presence) _hint(context, s),
                            next,
                          ].join(' '),
                          style: style.bodyMedium?.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                        if (compact && button != null) button,
                      ],
                    ),
                  ),
                  if (!compact && button != null) ...[
                    const SizedBox(width: 12),
                    button,
                  ],
                ],
              ),
            ),
          );
        },
      );
    },
  );
}

class LocalServiceStamp extends StatelessWidget {
  const LocalServiceStamp(this.syncedAt, {super.key});
  final DateTime? syncedAt;
  @override
  Widget build(BuildContext context) {
    final at = syncedAt?.toLocal();
    final m = MaterialLocalizations.of(context);
    final label = _text(context, ('本地资料', '本機資料', 'Saved locally'));
    final last = _text(context, ('上次同步', '上次同步', 'Last synced'));
    final c = context.tokens.colors.textSecondary;
    final date = at == null ? '' : m.formatMediumDate(at);
    final time = at == null
        ? ''
        : m.formatTimeOfDay(TimeOfDay.fromDateTime(at));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
      child: Row(
        children: [
          StandardIcon(StandardIconSemantic.schedule, size: 18, color: c),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              at == null ? label : '$label   ·   $last  $date  $time',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: c),
            ),
          ),
        ],
      ),
    );
  }
}

class ServicePage extends StatelessWidget {
  const ServicePage(this.services, {required this.child, super.key});
  final List<RelayService> services;
  final Widget child;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      RelayServiceBanner(services),
      Expanded(child: child),
    ],
  );
}
