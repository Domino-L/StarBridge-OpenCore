import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_icon_action.dart';
import '../../design_system/tokens/starbridge_tokens.dart';

const serviceVersionNoticeStrings = <String, List<String>>{
  'blocked': [
    '这个版本已停止服务，请更新到最新版本',
    '這個版本已停止服務，請更新至最新版本',
    'This version is no longer supported. Please update to the latest version.',
  ],
  'notice': [
    '这个版本将于 {date} 停止服务，请更新',
    '這個版本將於 {date} 停止服務，請更新',
    'This version will stop being supported on {date}. Please update.',
  ],
  'update': ['立即更新', '立即更新', 'Update now'],
  'close': ['关闭预告', '關閉預告', 'Dismiss notice'],
  'network-disabled': [
    '设备网络已关闭，请先允许网络连接',
    '裝置網路已關閉，請先允許網路連線',
    'Device networking is disabled. Allow network access first.',
  ],
  'offline': [
    '当前没有网络连接，请连接网络后更新',
    '目前沒有網路連線，請連接網路後更新',
    'No network connection. Connect to update.',
  ],
  'update-failed': [
    '更新暂不可用，请稍后重试或前往设置检查更新',
    '更新暫不可用，請稍後重試或前往設定檢查更新',
    'Updates are unavailable. Try later or check for updates in Settings.',
  ],
  'unavailable': [
    '此安装暂不支持更新，请使用官网安装包',
    '此安裝暫不支援更新，請使用官網安裝程式',
    'Updates are unavailable for this installation. Use the official installer.',
  ],
  'busy': [
    '正在处理更新，请在更新窗口中继续',
    '正在處理更新，請在更新視窗中繼續',
    'An update is in progress. Continue in the update window.',
  ],
};

/// Pure presentation: no bridge, network or installation ownership.
class ServiceVersionNotice extends StatefulWidget {
  const ServiceVersionNotice({
    required this.currentVersionBlocked,
    required this.now,
    this.endOfServiceAt,
    this.unavailableReason,
    this.onUpdate,
    this.initiallyDismissed = false,
    this.onDismissed,
    super.key,
  });
  final bool currentVersionBlocked;
  final DateTime now;
  final DateTime? endOfServiceAt;
  final String? unavailableReason;
  final VoidCallback? onUpdate;
  final bool initiallyDismissed;
  final VoidCallback? onDismissed;

  @override
  State<ServiceVersionNotice> createState() => _ServiceVersionNoticeState();
}

class _ServiceVersionNoticeState extends State<ServiceVersionNotice> {
  late bool _dismissed = widget.initiallyDismissed;

  @override
  Widget build(BuildContext context) {
    final end = widget.endOfServiceAt;
    if (!widget.currentVersionBlocked &&
        (_dismissed ||
            end == null ||
            end.difference(widget.now) > const Duration(days: 21))) {
      return const SizedBox.shrink();
    }
    final locale = AppStrings.of(context).locale;
    final index = locale.languageCode == 'en'
        ? 2
        : locale.countryCode == 'TW' || locale.scriptCode == 'Hant'
        ? 1
        : 0;
    String t(String key) => serviceVersionNoticeStrings[key]![index];
    final date = end == null
        ? ''
        : index == 2
        ? MaterialLocalizations.of(context).formatMediumDate(end.toLocal())
        : '${end.toLocal().month} 月 ${end.toLocal().day} 日';
    final reason =
        widget.unavailableReason ??
        (widget.onUpdate == null ? 'unavailable' : null);
    final blocked = widget.currentVersionBlocked;
    final tokens = context.tokens;
    final theme = Theme.of(context).textTheme;
    final content = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StarBridgeIcon(
          blocked
              ? StarBridgeIconSemantic.warning
              : StarBridgeIconSemantic.schedule,
          size: 18,
          color: tokens.colors.warning,
        ),
        SizedBox(width: tokens.space.xs),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                blocked ? t('blocked') : t('notice').replaceAll('{date}', date),
                style: theme.labelLarge?.copyWith(color: tokens.colors.warning),
              ),
              if (reason != null)
                Text(
                  t(
                    serviceVersionNoticeStrings.containsKey(reason)
                        ? reason
                        : 'update-failed',
                  ),
                  style: theme.bodySmall,
                ),
            ],
          ),
        ),
      ],
    );
    final update = StarBridgeActionButton(
      key: const Key('service-version-update'),
      kind: blocked
          ? StarBridgeActionKind.primary
          : StarBridgeActionKind.secondary,
      onActivate: reason == null ? (_) => widget.onUpdate?.call() : null,
      child: Text(t('update')),
    );
    final dismiss = blocked
        ? null
        : StarBridgeIconAction(
            controlKey: const Key('service-version-dismiss'),
            label: t('close'),
            onActivate: (_) {
              setState(() => _dismissed = true);
              widget.onDismissed?.call();
            },
            icon: const StarBridgeIcon(
              StarBridgeIconSemantic.windowClose,
              size: 18,
            ),
          );
    return Semantics(
      container: true,
      liveRegion: true,
      child: Material(
        key: const Key('service-version-banner'),
        color: tokens.colors.warningSoft,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: tokens.space.lg,
            vertical: tokens.space.xs,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final narrow =
                  constraints.maxWidth < 650 ||
                  MediaQuery.textScalerOf(context).scale(14) > 20;
              return Row(
                children: [
                  Expanded(
                    child: narrow
                        ? Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              content,
                              Padding(
                                padding: EdgeInsets.only(
                                  left: 18 + tokens.space.xs,
                                  top: tokens.space.xs,
                                ),
                                child: update,
                              ),
                            ],
                          )
                        : content,
                  ),
                  if (!narrow) ...[SizedBox(width: tokens.space.md), update],
                  if (dismiss != null) ...[
                    SizedBox(width: tokens.space.xs),
                    dismiss,
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
