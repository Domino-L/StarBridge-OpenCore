import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_switch.dart';

import 'overlay_settings_help.dart';

import '../../app/localization/app_strings.dart';
import '../../platform/window/menu_browser_resume.dart';
import '../../design_system/surfaces/starbridge_surface.dart';
import '../../design_system/tokens/color_tokens.dart';
import 'menu_browser_resume_controller.dart';
import 'overlay_settings_command_feedback.dart';

class MenuBrowserResumeCard extends StatefulWidget {
  const MenuBrowserResumeCard({
    super.key,
    required this.port,
    this.embedded = false,
    this.controller,
  });
  final bool embedded;
  final MenuBrowserResumePort port;
  final MenuBrowserResumeController? controller;
  @override
  State<MenuBrowserResumeCard> createState() => _MenuBrowserResumeCardState();
}

class _MenuBrowserResumeCardState extends State<MenuBrowserResumeCard> {
  late MenuBrowserResumeController controller;
  void _bind() {
    controller = widget.controller ?? MenuBrowserResumeController(widget.port);
    if (controller.saved == null) controller.load();
  }

  @override
  void initState() {
    super.initState();
    _bind();
  }

  @override
  void didUpdateWidget(covariant MenuBrowserResumeCard old) {
    super.didUpdateWidget(old);
    if (old.port != widget.port || old.controller != widget.controller) {
      if (old.controller == null) controller.dispose();
      _bind();
    }
  }

  @override
  void dispose() {
    if (widget.controller == null) controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => OverlaySettingsCommandFeedback(
    owner: controller,
    builder: (context, run, source) => ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        String t(String key) =>
            AppStrings.of(context).text('menu.browser.resume.$key');
        final value = controller.saved;
        final content = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!widget.embedded)
              Text(t('title'), style: Theme.of(context).textTheme.titleMedium),
            OverlaySettingsHelp(t('privacy')),
            if (value != null)
              Material(
                type: MaterialType.transparency,
                child: StarBridgeSwitch.tile(
                  controlKey: const Key('menu-browser-resume-toggle'),
                  label: t('enabled'),
                  subtitle: t('hint'),
                  subtitleWidget: OverlaySettingsHelp(t('hint')),
                  value: value.enabled,
                  onChanged: controller.busy
                      ? null
                      : (value) => run(
                          currentStarBridgeActivationSource,
                          () => controller.setEnabled(value),
                        ),
                ),
              ),
            if (controller.busy)
              OverlaySettingsCommandWait(
                key: const Key('menu-browser-resume-state'),
                label: t('busy'),
                source: source(),
              )
            else
              Text(
                t(
                  controller.busy
                      ? 'busy'
                      : controller.failed
                      ? 'failed'
                      : value == null
                      ? 'unavailable'
                      : value.enabled
                      ? 'on'
                      : 'off',
                ),
                key: const Key('menu-browser-resume-state'),
              ),
            if (controller.failed || value == null && !controller.busy)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: StarBridgeActionButton(
                  kind: StarBridgeActionKind.quiet,
                  controlKey: const Key('menu-browser-resume-reload'),
                  onActivate: controller.busy
                      ? null
                      : (origin) => run(origin, controller.load),
                  child: Text(t('reload')),
                ),
              ),
          ],
        );
        return widget.embedded
            ? content
            : StarBridgeSurface(role: SurfaceRole.panel, child: content);
      },
    ),
  );
}
