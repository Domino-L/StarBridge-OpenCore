import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/interaction/starbridge_snack_bar.dart';
import '../../design_system/interaction/starbridge_timed_snack_bar.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'home_official_status.dart';

class HomeStatusCard extends StatelessWidget {
  const HomeStatusCard(this.controller, {super.key});
  final HomeStatusController? controller;

  @override
  Widget build(BuildContext context) {
    final source = controller;
    final tokens = context.tokens;
    final colors = tokens.colors;
    final strings = AppStrings.of(context);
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
        return Align(
          alignment: Alignment.centerLeft,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(label('offline'), style: meta),
          ),
        );
      }
      final time = status.time;
      String two(int n) => n.toString().padLeft(2, '0');
      final stamp = time == null
          ? ''
          : label(
              status.state == OfficialStatusState.stale ? 'stale' : 'updated',
            ).replaceFirst('{time}', '${two(time.hour)}:${two(time.minute)}');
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
          if (status.state == OfficialStatusState.unavailable) ...[
            const Spacer(),
            Text(label('failed'), style: meta),
            SizedBox(height: tokens.space.sm),
            StarBridgeActionButton(
              kind: StarBridgeActionKind.secondary,
              onActivate: (_) => source!.refresh(),
              child: Text(label('retry')),
            ),
            const Spacer(),
          ] else ...[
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
