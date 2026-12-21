import 'package:flutter/material.dart';

import '../../app/legal/cig_fankit_notice.dart';
import '../../app/legal/starbridge_third_party_licenses.dart';
import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_alert_dialog.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/interaction/starbridge_snack_bar.dart';
import '../../design_system/interaction/starbridge_timed_snack_bar.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../onboarding/first_use_setup_entry.dart';
import '../onboarding/onboarding_copy.dart';
import 'automatic_update_port.dart';
import 'automatic_update_setting.dart';
import 'client_license_dialog.dart';
import 'client_version_dialog.dart';
import 'daily_support_port.dart';
import 'help_support_disclosure.dart';
import 'help_support_feedback_content.dart';
import 'help_support_header.dart';
import 'help_support_live_content.dart';
import 'help_support_port.dart';
import 'scm_route_port.dart';
import 'settings_entry_dialog.dart';
import 'v2/settings_layout.dart';

class HelpSupportSettingsPage extends StatefulWidget {
  const HelpSupportSettingsPage({
    this.port,
    this.dailySupport,
    this.automaticUpdates,
    this.scmRoute,
    super.key,
  });

  final HelpSupportPort? port;
  final DailySupportPort? dailySupport;
  final AutomaticUpdatePort? automaticUpdates;
  final ScmRoutePort? scmRoute;
  @override
  State<HelpSupportSettingsPage> createState() =>
      _HelpSupportSettingsPageState();
}

class _HelpSupportSettingsPageState extends State<HelpSupportSettingsPage> {
  String _scmHost = 'scm.flowcld.com';
  final _feedbackContact = TextEditingController();
  final _feedbackMessage = TextEditingController();

  @override
  void dispose() {
    _feedbackContact.dispose();
    _feedbackMessage.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _readScmRoute();
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final openers = SettingsEntryOverrides.of(context);
    final available = FirstUseSetupEntry.manualAvailabilityOf(context);
    final setup = FirstUseSetupEntry.of(context);

    Widget layout(bool showSetup) => SettingsPageLayout(
      key: const Key('settings-help-support-page'),
      title: strings.text('help.title'),
      description: strings.text('help.description'),
      header: HelpSupportHeader(
        onOpenScm: widget.port == null ? null : _openScm,
        onOpenWebsite: widget.port == null
            ? null
            : (source) => _openLink(
                'helpSupport.openWebsite',
                HelpSupportHeader.websiteHost,
                source,
              ),
        onOpenGitHub: widget.port == null
            ? null
            : (source) => _openLink(
                'helpSupport.openGitHub',
                HelpSupportHeader.gitHubPath,
                source,
              ),
        dailySupport: widget.dailySupport,
        scmHost: _scmHost,
      ),
      children: [
        if (showSetup && setup != null) _firstUseEntry(context, setup),
        HelpSupportFeedbackContent(
          onWrite: (source) => _show(
            source,
            strings.text('help.feedback.inApp.title'),
            HelpSupportFeedbackForm(
              port: widget.port,
              contact: _feedbackContact,
              message: _feedbackMessage,
            ),
          ),
        ),
        SettingsGroup(
          title: strings.text('help.topic.version'),
          rows: [
            HelpSupportReadCard.currentVersion(
              port: widget.port,
              check: openers['application-updates'],
            ),
            AutomaticUpdateSetting(port: widget.automaticUpdates),
            _entry(
              'help-history',
              helpLiveText(context, 'history'),
              hint: strings.text('help.version.historyHint'),
              content: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  HelpSupportReadCard(
                    name: 'helpSupport.history',
                    port: widget.port,
                    showTitle: false,
                  ),
                  SizedBox(height: context.tokens.space.md),
                  Text(strings.text('help.version.description')),
                  SizedBox(height: context.tokens.space.md),
                  ClientVersionButton(open: openers['client-version']),
                ],
              ),
            ),
            _entry(
              'help-stats',
              strings.text('help.version.stats'),
              hint: strings.text('help.version.statsHint'),
              content: HelpSupportReadCard(
                name: 'helpSupport.stats',
                port: widget.port,
                showTitle: false,
              ),
            ),
          ],
        ),
        SettingsGroup(
          title: strings.text('help.topic.log'),
          rows: [
            SettingsRow(
              title: strings.text('help.log.scope.title'),
              hint: strings.text('help.log.scope.body'),
            ),
            SettingsRow(
              title: strings.text('help.log.troubleshoot.title'),
              hint: strings.text('help.log.troubleshoot.body'),
            ),
            _entry(
              'help-log-catalog',
              strings.text('help.log.catalog'),
              hint: strings.text('help.log.catalogHint'),
              content: const _GameLogHelp(),
            ),
          ],
        ),
        SettingsGroup(
          title: strings.text('help.topic.legal'),
          rows: [
            _entry(
              'help-privacy',
              strings.text('help.legal.title'),
              id: 'help-notices',
              hint: strings.text('help.legal.description'),
              content: const _NoticesHelp(),
            ),
            _entry(
              'help-open-fankit',
              strings.text('legal.fankit.title'),
              hint: strings.text('help.legal.fankitHint'),
              content: const CigFankitNoticeContent(
                key: Key('help-cig-fankit-notice'),
              ),
              // The attribution already has its own heading.
              hasHeading: true,
            ),
            _entry(
              'help-distribution',
              strings.text('legal.distribution.title'),
              content: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(strings.text('legal.distribution.body')),
                  SizedBox(height: context.tokens.space.md),
                  ClientLicenseButton(open: openers['client-license']),
                ],
              ),
            ),
            SettingsRow(
              controlKey: const Key('help-open-third-party-licenses'),
              title: strings.text('help.legal.licenses.title'),
              hint: strings.text('help.legal.licenses.body'),
              trailing: const SettingsChevron(),
              onActivate: (_) => StarBridgeThirdPartyLicenses.show(context),
            ),
          ],
        ),
      ],
    );

    return Material(
      type: MaterialType.transparency,
      child: available == null || setup == null
          ? layout(false)
          : ValueListenableBuilder<bool>(
              valueListenable: available,
              builder: (_, enabled, _) => layout(enabled),
            ),
    );
  }

  SettingsRow _entry(
    String key,
    String title, {
    String? id,
    String? hint,
    required Widget content,
    bool hasHeading = false,
  }) => SettingsRow(
    id: id,
    controlKey: Key(key),
    title: title,
    hint: hint,
    trailing: const SettingsChevron(),
    onActivate: (source) => _show(source, hasHeading ? null : title, content),
  );

  Future<void> _show(InteractionSource source, String? title, Widget content) =>
      showStarBridgeDialog<void>(
        context,
        source: source,
        builder: (context) => StarBridgeAlertDialog(
          title: title,
          maxWidth: 640,
          scrollable: true,
          content: SizedBox(width: 640, child: content),
          actions: [
            StarBridgeDialogAction.close(
              controlKey: const Key('help-dialog-close'),
              label: MaterialLocalizations.of(context).closeButtonLabel,
            ),
          ],
        ),
      );

  @override
  void didUpdateWidget(covariant HelpSupportSettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scmRoute != widget.scmRoute) {
      _scmHost = 'scm.flowcld.com';
      _readScmRoute();
    }
  }

  Future<void> _readScmRoute() async {
    final port = widget.scmRoute;
    if (port == null) return;
    try {
      final status = await port.read();
      if (!mounted || port != widget.scmRoute) return;
      setState(() {
        _scmHost = status.active == ScmRouteActive.domestic
            ? 'flowcld.xyz'
            : 'scm.flowcld.com';
      });
    } catch (_) {
      if (!mounted || port != widget.scmRoute) return;
      setState(() => _scmHost = 'scm.flowcld.com');
    }
  }

  Future<void> _openScm(InteractionSource source) =>
      _openLink('helpSupport.openScm', _scmHost, source);

  Widget _firstUseEntry(
    BuildContext context,
    Future<void> Function(BuildContext) open,
  ) => SettingsRow(
    controlKey: const Key('first-use-setup-entry'),
    id: 'first-use-setup',
    title: OnboardingCopy(Localizations.localeOf(context)).text('entry'),
    trailing: const SettingsChevron(),
    onActivate: (_) => open(context),
  );

  Future<void> _openLink(
    String command,
    String host,
    InteractionSource source,
  ) async {
    try {
      final result = await widget.port!.read(command);
      if (result['schemaVersion'] != 1 || result['opened'] != true) {
        throw const FormatException('Unconfirmed browser launch');
      }
    } catch (_) {
      if (!mounted) return;
      showStarBridgeSnackBar(
        context,
        starBridgeTimedSnackBar(
          content: Text(
            AppStrings.of(context)
                .text('help.scm.openFailed')
                .replaceAll('{host}', host),
          ),
        ),
        source: source,
      );
    }
  }
}

class _GameLogHelp extends StatelessWidget {
  const _GameLogHelp();

  static const _categories = [
    ('help.log.session.title', 'help.log.session.body'),
    ('help.log.identity.title', 'help.log.identity.body'),
    ('help.log.server.title', 'help.log.server.body'),
    ('help.log.ship.title', 'help.log.ship.body'),
    ('help.log.location.title', 'help.log.location.body'),
    ('help.log.health.title', 'help.log.health.body'),
    ('help.log.contracts.title', 'help.log.contracts.body'),
    ('help.log.achievements.title', 'help.log.achievements.body'),
    ('help.log.records.title', 'help.log.records.body'),
    ('help.log.confidence.title', 'help.log.confidence.body'),
  ];

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var index = 0; index < _categories.length; index++) ...[
          HelpSupportDisclosureCard(
            key: Key('help-log-category-$index'),
            titleKey: _categories[index].$1,
            bodyKey: _categories[index].$2,
            accent: switch (index % 4) {
              0 => tokens.colors.info,
              1 => tokens.colors.success,
              2 => tokens.colors.warning,
              _ => tokens.colors.accent,
            },
          ),
          if (index != _categories.length - 1)
            SizedBox(height: tokens.space.xs),
        ],
      ],
    );
  }
}

class _NoticesHelp extends StatelessWidget {
  const _NoticesHelp();

  static const _sections = [
    ('help.legal.operation.title', 'help.legal.operation.body'),
    ('help.legal.data.title', 'help.legal.data.body'),
    ('help.legal.safety.title', 'help.legal.safety.body'),
    ('help.legal.unofficial.title', 'help.legal.unofficial.body'),
    ('help.legal.use.title', 'help.legal.use.body'),
  ];

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var index = 0; index < _sections.length; index++) ...[
          HelpSupportDisclosureCard(
            key: Key('help-legal-section-$index'),
            titleKey: _sections[index].$1,
            bodyKey: _sections[index].$2,
            initiallyExpanded: index == 0,
            accent: switch (index) {
              0 => tokens.colors.info,
              1 => tokens.colors.success,
              2 => tokens.colors.warning,
              3 => tokens.colors.accent,
              _ => tokens.colors.textSecondary,
            },
          ),
          SizedBox(height: tokens.space.xs),
        ],
      ],
    );
  }
}
