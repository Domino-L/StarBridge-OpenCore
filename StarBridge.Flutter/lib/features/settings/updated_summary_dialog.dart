import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_alert_dialog.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import 'application_update_announcement.dart';
import 'application_update_panel.dart';
import 'application_update_poster.dart';
import 'application_update_strings.dart';
import 'help_support_live_content.dart';
import 'help_support_port.dart';

/// 静默更新装好后，下次打开弹一次的本次更新摘要。内容只来自客户端自带的版本记录：
/// 大版本且有要点时用更新海报，其他版本用普通面板列出本版改动。
class UpdatedSummaryDialog extends StatelessWidget {
  const UpdatedSummaryDialog({
    required this.version,
    required this.entry,
    required this.history,
    super.key,
  });

  final String version;

  /// 版本记录里这一版的条目；读不到就是 null，弹窗只说更新到了哪一版。
  final Map<dynamic, dynamic>? entry;
  final HelpSupportPort history;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final updated = strings
        .text('updates.notice.updated')
        .replaceAll('{version}', version);
    final actions = <Widget>[
      StarBridgeActionButton(
        key: const Key('updated-summary-history'),
        kind: StarBridgeActionKind.secondary,
        onActivate: (_) => _openHistory(context),
        child: Text(strings.text('updates.notice.history')),
      ),
      StarBridgeActionButton(
        key: const Key('updated-summary-close'),
        kind: StarBridgeActionKind.primary,
        onActivate: (_) => Navigator.of(context).pop(),
        child: Text(strings.text('updates.notice.gotIt')),
      ),
    ];
    final poster = entry != null && isMajorUpdateVersion(version)
        ? releaseKeyPoints(entry!)
        : null;
    if (poster != null) {
      return ApplicationUpdatePoster(
        key: const Key('updated-summary-dialog'),
        announcement: poster,
        version: version,
        testVersionLabel:
            applicationUpdateStrings['test-version']![_language(strings)],
        status: Text(updated, style: Theme.of(context).textTheme.titleSmall),
        actions: actions,
      );
    }
    return ApplicationUpdatePanel(
      key: const Key('updated-summary-dialog'),
      title: updated,
      currentLabel: '',
      current: null,
      version: version,
      banner: true,
      body: UpdateReleaseNotes(_notes(entry)),
      actions: actions,
    );
  }

  static int _language(AppStrings strings) {
    final locale = strings.locale;
    if (locale.languageCode == 'en') return 2;
    return locale.countryCode == 'TW' || locale.scriptCode == 'Hant' ? 1 : 0;
  }

  /// 已知问题不放进弹窗，版本记录里仍然看得到。
  static String _notes(Map<dynamic, dynamic>? entry) {
    if (entry == null) return '';
    final highlights = entry['highlights'];
    return [
      if (entry['title'] case final String title) '## $title',
      if (entry['summary'] case final String summary) summary,
      if (highlights is List)
        for (final line in highlights.whereType<String>())
          if (!line.startsWith('【已知问题】')) '- $line',
    ].join('\n');
  }

  void _openHistory(BuildContext context) {
    showStarBridgeDialog<void>(
      context,
      builder: (context) => StarBridgeAlertDialog(
        title: AppStrings.of(context).text('updates.notice.history'),
        maxWidth: 600,
        scrollable: true,
        content: HelpSupportReadCard(
          name: 'helpSupport.history',
          port: history,
        ),
        actions: [
          StarBridgeDialogAction.close(
            label: AppStrings.of(context).text('updates.notice.close'),
            kind: StarBridgeActionKind.secondary,
          ),
        ],
      ),
    );
  }
}
