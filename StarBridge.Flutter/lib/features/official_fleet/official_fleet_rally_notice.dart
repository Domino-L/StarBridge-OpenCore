import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../app/localization/quote_title.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../platform/host/desktop_notification_port.dart';
import '../../app/global_quiet/global_quiet_source.dart';
import 'official_fleet_rally.dart';
import 'official_fleet_rally_compose.dart';
import 'official_fleet_rally_frame.dart';

/// The shell notice for members on any page, plus one desktop notification
/// per rally (the Host decides whether it may show, e.g. not over a game).
class OfficialFleetRallyNotice extends StatefulWidget {
  const OfficialFleetRallyNotice({
    required this.controller,
    this.desktop,
    this.alertsEnabled,
    this.alertsChanged,
    this.quiet,
    super.key,
  });
  final OfficialFleetRallyController controller;
  final DesktopNotificationPort? desktop;
  // The rally alerts switch: off consumes the announcement without showing it;
  // null (settings not known yet) waits for [alertsChanged] and asks again.
  final bool? Function()? alertsEnabled;
  final Listenable? alertsChanged;
  final ValueListenable<GlobalQuietState>? quiet;

  @override
  State<OfficialFleetRallyNotice> createState() =>
      _OfficialFleetRallyNoticeState();
}

class _OfficialFleetRallyNoticeState extends State<OfficialFleetRallyNotice> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_announce);
    widget.alertsChanged?.addListener(_announce);
  }

  @override
  void didUpdateWidget(OfficialFleetRallyNotice oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_announce);
      widget.controller.addListener(_announce);
    }
    if (!identical(oldWidget.alertsChanged, widget.alertsChanged)) {
      oldWidget.alertsChanged?.removeListener(_announce);
      widget.alertsChanged?.addListener(_announce);
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    widget.controller.removeListener(_announce);
    widget.alertsChanged?.removeListener(_announce);
    super.dispose();
  }

  // Rebuild when the shown minute count changes, so the five-minute pace and
  // the expiry follow local time even when reads fail (R1).
  Timer? _tick;
  void _scheduleTick(OfficialFleetRally? rally, DateTime now) {
    _tick?.cancel();
    _tick = null;
    if (rally == null) return;
    final left = rally.expiresAt.difference(now);
    // minutesLeft is ceil(whole seconds / 60): the shown value changes once
    // fewer than 60 * (minutes - 1) + 1 seconds remain. At or past expiry,
    // rebuild at once so a prompt read just before the boundary is dropped (R2).
    const step = Duration(microseconds: 1);
    final minutes = rally.minutesLeft(now);
    final change = left <= Duration.zero
        ? Duration.zero
        : minutes <= 0
        ? left + step
        : left - Duration(seconds: 60 * (minutes - 1) + 1) + step;
    _tick = Timer(change.isNegative ? Duration.zero : change, () {
      if (mounted) setState(() {});
    });
  }

  void _announce() {
    final desktop = widget.desktop;
    if (desktop == null || !mounted) return;
    final enabled = widget.alertsEnabled == null
        ? true
        : widget.alertsEnabled!();
    if (enabled == null) return;
    final rally = widget.controller.takeAnnouncement();
    if (rally == null || !enabled || widget.quiet?.value.active == true) return;
    final strings = AppStrings.of(context);
    unawaited(
      desktop.show(
        officialFleetRallyTitle(strings, widget.controller.fleetName, rally),
        '${quoteTitle(strings.locale, rally.text)} · '
        '${rallyCount(strings, 'officialFleet.rally.left', rally.minutesLeft(widget.controller.now()))}',
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.controller, widget.quiet]),
    builder: (context, _) {
      final controller = widget.controller;
      final rally = widget.quiet?.value.allowsRally == false
          ? null
          : controller.prompt;
      _scheduleTick(rally, controller.now());
      if (rally == null) return const SizedBox.shrink();
      final strings = AppStrings.of(context);
      final minutes = rally.minutesLeft(controller.now());
      String label(String k) => strings.text('officialFleet.rally.$k');
      return Semantics(
        key: const ValueKey('official-fleet-rally-notice'),
        container: true,
        liveRegion: true,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1380),
          child: SizedBox(
            width: double.infinity,
            child: RallyFrame(
              key: ValueKey(rally.rallyId),
              tone: RallyTone.alert,
              urgent: minutes <= 5,
              title: officialFleetRallyTitle(
                strings,
                controller.fleetName,
                rally,
              ),
              event: quoteTitle(strings.locale, rally.text),
              details: [
                '· ${rallyCount(strings, 'officialFleet.rally.left', minutes)}',
              ],
              actions: [
                rallyAction(
                  context,
                  kind: StarBridgeActionKind.primary,
                  controlKey: const ValueKey(
                    'official-fleet-rally-notice-coming',
                  ),
                  onActivate: controller.busy
                      ? null
                      : (_) =>
                            controller.respond(OfficialFleetRallyAnswer.coming),
                  label: label('coming'),
                ),
                rallyAction(
                  context,
                  kind: StarBridgeActionKind.secondary,
                  controlKey: const ValueKey(
                    'official-fleet-rally-notice-cannot',
                  ),
                  onActivate: controller.busy
                      ? null
                      : (_) =>
                            controller.respond(OfficialFleetRallyAnswer.cannot),
                  label: label('cannot'),
                ),
                rallyAction(
                  context,
                  kind: StarBridgeActionKind.quiet,
                  controlKey: const ValueKey(
                    'official-fleet-rally-notice-later',
                  ),
                  onActivate: (_) => controller.dismiss(),
                  label: label('later'),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// "DMNPZ 召集", or with the starter when several leaders may rally:
/// "DMNPZ · Leader A 召集".
String officialFleetRallyTitle(
  AppStrings strings,
  String? fleet,
  OfficialFleetRally rally,
) {
  final name = rally.starterName;
  return (name == null
          ? strings.text('officialFleet.rally.title')
          : strings
                .text('officialFleet.rally.titleBy')
                .replaceAll('{name}', name))
      .replaceAll('{fleet}', fleet ?? '');
}
