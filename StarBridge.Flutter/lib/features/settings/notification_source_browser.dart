import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_search_field.dart';
import '../../design_system/interaction/starbridge_segmented_control.dart';
import 'notification_organization_controls.dart';
import 'notification_organization_preset.dart';
import 'notification_settings_models.dart';
import 'organization_privacy_widgets.dart';
import 'v2/settings_layout.dart';

typedef SourceModes = Map<String, NotificationSourceMode>;

class NotificationSourceBrowser extends StatefulWidget {
  const NotificationSourceBrowser({
    required this.rules,
    required this.enabled,
    required this.onModes,
    required this.expanded,
    required this.onOpen,
    this.options,
    this.onOrganization,
    this.status,
    super.key,
  });
  final List<NotificationSourceRule> rules;
  final bool enabled;
  final bool expanded;
  final ValueChanged<bool> onOpen;
  final ValueChanged<SourceModes> onModes;
  final Widget? Function(NotificationSourceRule)? options;

  /// Set when organization rows offer the ready-made choices.
  final void Function(NotificationSourceRule, OrganizationChoice)?
  onOrganization;
  final Widget? status;
  @override
  State<NotificationSourceBrowser> createState() => _BrowserState();
}

class _BrowserState extends State<NotificationSourceBrowser> {
  static const _size = 10;
  final _scroll = ScrollController();
  int _page = 0;
  bool _custom = false;
  String _query = '';

  @override
  void didUpdateWidget(NotificationSourceBrowser oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.expanded && oldWidget.expanded) {
      _query = '';
      _custom = false;
      _page = 0;
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _go(int page) {
    setState(() => _page = page);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    String t(String key) => strings.text('settings.notification.$key');
    String label(String key, [int? n]) => t('v2.$key').replaceAll('{n}', '$n');
    String modeLabel(NotificationSourceMode mode) => t(
      'mode.${mode == NotificationSourceMode.importantOnly ? 'important' : mode.name}',
    );
    String hint(NotificationSourceRule rule) => <String>{
      t('sourceKind.${rule.kind.name}'),
      if (rule.contextLabel.isNotEmpty) rule.contextLabel,
    }.join(' · ');
    final all = widget.rules;
    bool organization(NotificationSourceRule rule) =>
        widget.onOrganization != null &&
        (rule.kind == NotificationSourceKind.officialFleet ||
            rule.kind == NotificationSourceKind.community);
    OrganizationChoice choiceOf(NotificationSourceRule rule) =>
        (mode: rule.mode, options: rule.organizationOptions);
    OrganizationPreset presetOf(NotificationSourceRule rule) =>
        organizationPreset(
          choiceOf(rule),
          fleet: rule.kind == NotificationSourceKind.officialFleet,
        );
    bool silent(NotificationSourceRule rule) => organization(rule)
        ? presetOf(rule) == OrganizationPreset.off
        : rule.mode == NotificationSourceMode.doNotDisturb;
    final custom = all
        .where(
          (r) => organization(r)
              ? presetOf(r) != OrganizationPreset.all
              : r.mode != NotificationSourceMode.normal,
        )
        .toList();
    final quietened = custom.where(silent).length;
    // Would pressing a page-wide choice change this row?
    bool differs(NotificationSourceRule r, NotificationSourceMode mode) {
      if (!organization(r)) return r.mode != mode;
      if (mode == NotificationSourceMode.normal) {
        return presetOf(r) != OrganizationPreset.all;
      }
      return r.mode != mode ||
          (mode == NotificationSourceMode.importantOnly &&
              r.kind == NotificationSourceKind.community &&
              !r.organizationOptions.tasks);
    }

    final many = all.length > 6;
    Widget row(NotificationSourceRule rule) {
      final ref = rule.sourceRef;
      final Widget plain = StarBridgeSegmentedControl<NotificationSourceMode>(
        controlKey: Key('notification-source-mode-$ref'),
        segments: [
          for (final mode in NotificationSourceMode.values)
            StarBridgeSegment(value: mode, label: modeLabel(mode)),
        ],
        value: rule.mode,
        onChanged: widget.enabled ? (v) => widget.onModes({ref: v}) : null,
      );
      final modes = organization(rule)
          ? NotificationOrganizationPresetSelector(
              sourceRef: ref,
              fleet: rule.kind == NotificationSourceKind.officialFleet,
              choice: choiceOf(rule),
              onChanged: widget.enabled
                  ? (next) => widget.onOrganization!(rule, next)
                  : null,
            )
          : plain;
      return LayoutBuilder(
        key: ValueKey(ref),
        builder: (context, box) {
          final wide =
              box.maxWidth >= 560 &&
              MediaQuery.textScalerOf(context).scale(14) <= 17;
          final content = widget.options?.call(rule);
          final options = many && content != null
              ? SettingsMoreRows(
                  key: Key('notification-source-options-$ref'),
                  label: label('options'),
                  countLabel: '',
                  rows: [content],
                )
              : content;
          return SettingsRow(
            title: rule.displayName,
            hint: hint(rule),
            enabled: widget.enabled,
            trailing: wide ? modes : null,
            below: wide
                ? options
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: modes,
                      ),
                      ?options,
                    ],
                  ),
          );
        },
      );
    }

    if (!widget.expanded) {
      return SettingsGroup(
        key: const Key('notification-source-rules-panel'),
        title: label('sources'),
        footnote: label('default'),
        rows: [
          ?widget.status,
          if (all.isEmpty)
            SettingsRow(
              title: t('sources.empty.title'),
              hint: t('sources.empty.description'),
            ),
          if (many)
            SettingsRow(
              controlKey: const Key('notification-sources-all'),
              title: label('allSources'),
              hint: label('summary', all.length)
                  .replaceAll('{a}', '${custom.length - quietened}')
                  .replaceAll('{b}', '$quietened'),
              trailing: SettingsChevron(value: label('open')),
              onActivate: (_) => widget.onOpen(true),
            ),
          for (final rule in many ? custom.take(4) : all) row(rule),
          if (many && custom.length > 4)
            SettingsRow(
              controlKey: const Key('notification-sources-more'),
              title: label('more').replaceAll('{k}', '${custom.length - 4}'),
              trailing: const SettingsChevron(),
              onActivate: (_) => widget.onOpen(true),
            ),
        ],
      );
    }
    final matches = (_custom ? custom : all)
        .where(
          (rule) => '${rule.displayName} ${hint(rule)}'.toLowerCase().contains(
            _query,
          ),
        )
        .toList();
    final pages = matches.isEmpty ? 1 : (matches.length + _size - 1) ~/ _size;
    final page = _page.clamp(0, pages - 1);
    final start = page * _size;
    // Capture the actual page, even when changing a mode removes a filtered row.
    final visible = matches.skip(start).take(_size).toList();
    final search = StarBridgeSearchField(
      fieldKey: const Key('notification-sources-search'),
      hint: label('search'),
      clearLabel: AppStrings.of(context).text('settings.search.clear'),
      onChanged: (value) {
        _query = value.trim().toLowerCase();
        _go(0);
      },
    );
    final filter = StarBridgeSegmentedControl<bool>(
      controlKey: const Key('notification-sources-filter'),
      segments: [
        StarBridgeSegment(value: false, label: label('all', all.length)),
        StarBridgeSegment(value: true, label: label('custom', custom.length)),
      ],
      value: _custom,
      onChanged: (v) {
        _custom = v;
        _go(0);
      },
    );
    final buttons = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final mode in NotificationSourceMode.values)
          StarBridgeActionButton(
            controlKey: Key('notification-sources-bulk-${mode.name}'),
            onActivate: widget.enabled && visible.any((r) => differs(r, mode))
                ? (_) => widget.onModes({
                    for (final r in visible) r.sourceRef: mode,
                  })
                : null,
            child: Text(modeLabel(mode)),
          ),
      ],
    );
    return SettingsPageLayout(
      title: label('sourcePage'),
      description: label('sourceIntro', all.length),
      controller: _scroll,
      header: OrganizationPrivacyBack(
        label: label('back'),
        onBack: () => widget.onOpen(false),
      ),
      children: [
        LayoutBuilder(
          builder: (context, box) =>
              box.maxWidth < 580 ||
                  MediaQuery.textScalerOf(context).scale(14) > 17
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    search,
                    const SizedBox(height: 8),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: filter,
                    ),
                  ],
                )
              : Row(
                  children: [
                    Expanded(child: search),
                    const SizedBox(width: 14),
                    filter,
                  ],
                ),
        ),
        SettingsGroup(
          title: visible.isEmpty
              ? label('empty')
              : label('range', matches.length)
                    .replaceAll('{a}', '${start + 1}')
                    .replaceAll('{b}', '${start + visible.length}'),
          rows: [
            ?widget.status,
            LayoutBuilder(
              builder: (context, box) =>
                  box.maxWidth < 580 ||
                      MediaQuery.textScalerOf(context).scale(14) > 17
                  ? SettingsRow(title: label('bulk'), below: buttons)
                  : SettingsRow(title: label('bulk'), trailing: buttons),
            ),
            for (final rule in visible) row(rule),
          ],
        ),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 14,
          children: [
            StarBridgeActionButton(
              controlKey: const Key('notification-sources-prev'),
              onActivate: page == 0 ? null : (_) => _go(page - 1),
              child: Text(label('previous')),
            ),
            SettingsValue('${page + 1} / $pages', emphasis: false),
            StarBridgeActionButton(
              controlKey: const Key('notification-sources-next'),
              onActivate: page + 1 >= pages ? null : (_) => _go(page + 1),
              child: Text(label('next')),
            ),
          ],
        ),
      ],
    );
  }
}
