import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/components/starbridge_page_state.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/interaction/starbridge_snack_bar.dart';
import '../../design_system/interaction/starbridge_timed_snack_bar.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'home_card_state.dart';
import 'home_official_status.dart';

class HomeStatusCard extends StatelessWidget {
  const HomeStatusCard(this.controller, {this.now = DateTime.now, super.key});
  final HomeStatusController? controller;
  final DateTime Function() now;

  /// The official page can stay unchanged for weeks, so a bare clock time only
  /// ever means today on this PC.
  String _stampTime(DateTime time, bool english) {
    final today = now();
    final pattern = time.year != today.year
        ? (english ? 'MMM d, yyyy, HH:mm' : 'yyyy-MM-dd HH:mm')
        : time.month != today.month || time.day != today.day
        ? (english ? 'MMM d, HH:mm' : 'MM-dd HH:mm')
        : 'HH:mm';
    return DateFormat(pattern, 'en_US').format(time);
  }

  @override
  Widget build(BuildContext context) {
    final source = controller;
    final tokens = context.tokens;
    final colors = tokens.colors;
    final strings = AppStrings.of(context);
    final english = Localizations.localeOf(context).languageCode == 'en';
    String label(String key) => strings.text('home.status.$key');
    final meta = TextStyle(
      color: colors.textSecondary,
      fontSize: tokens.typography.bodySmall,
    );

    Widget row(OfficialService service, ServiceHealth health) {
      final color = switch (health) {
        ServiceHealth.operational => colors.success,
        ServiceHealth.degraded ||
        ServiceHealth.maintenance ||
        ServiceHealth.incident => colors.warning,
        ServiceHealth.disrupted || ServiceHealth.down => colors.danger,
        ServiceHealth.unknown => colors.textSecondary,
      };
      return Expanded(
        child: Row(
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(shape: BoxShape.circle, color: color),
            ),
            SizedBox(width: tokens.space.sm),
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  label(service.name),
                  style: TextStyle(fontSize: tokens.typography.body),
                ),
              ),
            ),
            SizedBox(width: tokens.space.xs),
            Text(
              label(health.name),
              style: meta.copyWith(color: color, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      );
    }

    Widget content(OfficialStatus status) {
      if (status.state == OfficialStatusState.offline) {
        return HomeCardState(
          child: StarBridgePageState.empty(
            icon: StarBridgeIconSemantic.disconnected,
            title: label('offline'),
          ),
        );
      }
      final time = status.time;
      final stamp = time == null
          ? ''
          : label(
              status.state == OfficialStatusState.stale ? 'stale' : 'updated',
            ).replaceFirst('{time}', _stampTime(time, english));
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label('title'),
            style: TextStyle(
              fontSize: tokens.typography.body,
              fontWeight: FontWeight.w700,
            ),
          ),
          SizedBox(height: tokens.space.sm),
          if (status.state == OfficialStatusState.unavailable)
            Expanded(
              child: HomeCardState(
                child: StarBridgePageState.failed(
                  title: label('failed'),
                  body: '',
                  actionLabel: label('retry'),
                  onAction: (_) => source!.refresh(),
                ),
              ),
            )
          else ...[
            for (final service in OfficialService.values)
              row(service, status.services[service] ?? ServiceHealth.unknown),
            SizedBox(height: tokens.space.sm),
            Row(
              children: [
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(stamp, style: meta),
                  ),
                ),
                StarBridgeActionRow(
                  inheritContentStyle: true,
                  onActivate: (_, origin) async {
                    if (await source!.port.openPage() || !context.mounted) {
                      return;
                    }
                    showStarBridgeSnackBar(
                      context,
                      starBridgeTimedSnackBar(
                        content: Text(
                          strings
                              .text('help.scm.openFailed')
                              .replaceAll(
                                '{host}',
                                'status.robertsspaceindustries.com',
                              ),
                        ),
                      ),
                      source: origin,
                    );
                  },
                  // Same 48 px target the earlier button had, so rows keep
                  // their place.
                  child: SizedBox(
                    height: 48,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 9),
                      child: Center(
                        widthFactor: 1,
                        child: Text(
                          '${label('link')} ›',
                          style: meta.copyWith(color: colors.info),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      );
    }

    return Padding(
      padding: EdgeInsets.all(tokens.space.md),
      child: source == null
          ? content(const OfficialStatus(OfficialStatusState.offline))
          : ValueListenableBuilder<OfficialStatus>(
              valueListenable: source,
              builder: (_, value, _) => content(value),
            ),
    );
  }
}
