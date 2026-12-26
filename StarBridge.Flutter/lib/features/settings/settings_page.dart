import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/interaction/starbridge_select_form_field.dart';
import '../../app/localization/app_strings.dart';
import '../../app/feature_registry.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../game_log/game_telemetry_panel.dart';
import '../game_log/game_telemetry_status.dart';
import 'help_support_settings_page.dart';
import 'settings_capability_overview.dart';
import 'settings_feature.dart';
import 'settings_models.dart';
import 'v2/settings_layout.dart';
import 'v2/settings_search_field.dart';
import 'v2/settings_search_index.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    required this.initialSection,
    required this.accountAndIdentityBuilder,
    required this.generalDataBuilder,
    required this.syncPrivacyBuilder,
    required this.notificationsBuilder,
    this.confirmPrivacyLeave,
    this.confirmNotificationsLeave,
    this.diagnosticsBuilder,
    this.helpSupportBuilder,
    this.screenReadingBuilder,
    this.gameTelemetryBuilder,
    this.personalizationBuilder,
    this.dataRecordsBuilder,
    this.searchResultsBuilder,
    super.key,
  });

  final SettingsSection initialSection;
  final SettingsContentBuilder accountAndIdentityBuilder;
  final SettingsContentBuilder generalDataBuilder;
  final SettingsContentBuilder syncPrivacyBuilder;
  final SettingsContentBuilder notificationsBuilder;
  final SettingsContentBuilder? diagnosticsBuilder;
  final SettingsContentBuilder? helpSupportBuilder;
  final SettingsContentBuilder? screenReadingBuilder;
  final SettingsContentBuilder? gameTelemetryBuilder;
  final SettingsContentBuilder? personalizationBuilder;
  final SettingsContentBuilder? dataRecordsBuilder;

  /// Shown in place of the page while the rail search has text. [open]
  /// switches to a section and hands it the row id to scroll to.
  final Widget Function(
    BuildContext context,
    String query,
    void Function(SettingsSection section, String? rowId) open,
  )?
  searchResultsBuilder;
  final DestinationLeaveGuard? confirmPrivacyLeave;
  final DestinationLeaveGuard? confirmNotificationsLeave;

  /// A new route starts at notifications. An already mounted route might
  /// be showing another tab, so reopen through its normal leave guards.
  static Future<void> openNotifications(
    GlobalKey<State<SettingsPage>> key,
    bool Function() isCurrent,
  ) async {
    final state = key.currentState;
    if (state is! _SettingsPageState || !isCurrent()) return;
    await state._select(SettingsSection.notifications, isCurrent: isCurrent);
    if (!isCurrent() || state._selected != SettingsSection.notifications) {
      throw StateError('Navigation cancelled');
    }
  }

  static VoidCallback? scmRouteAction(BuildContext context) {
    final page = context.findAncestorStateOfType<_SettingsPageState>();
    if (page == null) return null;
    return () => page._openFromSearch(
      SettingsSection.generalData,
      'settings-scm-route-mode',
    );
  }

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late SettingsSection _selected;
  bool _selecting = false;
  InteractionSource _selectionSource = InteractionSource.programmatic;
  bool _openingResolved = false;
  final _pickerKey = GlobalKey<FormFieldState<SettingsSection>>();
  final _search = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: 'settings-search');
  String? _highlightRow;
  Timer? _highlightTimer;

  @override
  void dispose() {
    _highlightTimer?.cancel();
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  Future<void> _openFromSearch(SettingsSection section, String? rowId) async {
    await _select(section);
    if (!mounted || _selected != section) return;
    _search.clear();
    setState(() => _highlightRow = rowId);
    if (rowId == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = settingsRowContext(context, rowId);
      if (row != null) {
        Scrollable.ensureVisible(row, alignment: 0.1);
      }
    });
    _highlightTimer?.cancel();
    _highlightTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted && _highlightRow == rowId) {
        setState(() => _highlightRow = null);
      }
    });
  }

  Future<void> _select(
    SettingsSection section, {
    bool Function()? isCurrent,
  }) async {
    if (_selecting || section == _selected) return;
    _selecting = true;
    try {
      if (_selected == SettingsSection.notifications &&
          widget.confirmNotificationsLeave != null &&
          !await widget.confirmNotificationsLeave!(context)) {
        return;
      }
      if (!mounted) return;
      if (_selected == SettingsSection.syncPrivacy &&
          widget.confirmPrivacyLeave != null &&
          !await widget.confirmPrivacyLeave!(context)) {
        return;
      }
      if (mounted && isCurrent?.call() != false) {
        setState(() {
          _selectionSource = currentStarBridgeActivationSource;
          _selected = section;
        });
      }
    } finally {
      _selecting = false;
      if (mounted) _pickerKey.currentState?.didChange(_selected);
    }
  }

  @override
  void initState() {
    super.initState();
    _selected = widget.initialSection;
    // The rail drops its selection while results show.
    var searching = false;
    _search.addListener(() {
      final now = _search.text.trim().isNotEmpty;
      if (now != searching && mounted) setState(() => searching = now);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_openingResolved) {
      _openingResolved = true;
      _selectionSource = resolveStarBridgeInitialReadSource(
        context,
        InteractionSource.programmatic,
      );
    }
  }

  Widget _viewport() => ValueListenableBuilder<TextEditingValue>(
    valueListenable: _search,
    builder: (context, value, _) {
      final query = value.text.trim();
      final results = widget.searchResultsBuilder;
      if (query.isNotEmpty && results != null) {
        return results(context, query, (section, rowId) {
          unawaited(_openFromSearch(section, rowId));
        });
      }
      return SettingsRowHighlight(
        rowId: _highlightRow,
        child: starBridgeInitialReadViewport(
          context,
          source: _selectionSource,
          child: _content(),
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 600) {
          return Column(
            children: [
              Container(
                padding: EdgeInsets.fromLTRB(
                  tokens.space.lg,
                  tokens.space.md,
                  tokens.space.lg,
                  0,
                ),
                child: KeyedSubtree(
                  key: const Key('settings-section-picker'),
                  child: StarBridgeSelectFormField<SettingsSection>(
                    identity: 'settings-section',
                    controlKey: const Key('settings-section-control'),
                    key: _pickerKey,
                    initialValue: _selected,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: AppStrings.of(context)
                          .text('settings.sectionPicker'),
                    ),
                    items: [
                      for (final section in visibleSettingsSections)
                        DropdownMenuItem(
                          value: section,
                          child: Text(
                            AppStrings.of(context).text(section.labelKey),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        _select(value);
                      }
                    },
                  ),
                ),
              ),
              Expanded(child: _viewport()),
            ],
          );
        }
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
                _searchFocus.requestFocus(),
          },
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                // Narrow windows keep the 0.7.4 compact rail width.
                width: constraints.maxWidth < 960 ? 196 : 232,
                child: _SettingsRail(
                  selected: _selected,
                  search: widget.searchResultsBuilder == null
                      ? null
                      : SettingsSearchField(
                          controller: _search,
                          focusNode: _searchFocus,
                          onSubmitted: (query) {
                            final hits = searchSettings(
                              query,
                              AppStrings.of(context),
                            );
                            if (hits.isNotEmpty) {
                              unawaited(
                                _openFromSearch(
                                  hits.first.section,
                                  hits.first.rowId,
                                ),
                              );
                            }
                          },
                        ),
                  searching: _search.text.trim().isNotEmpty,
                  changeSource: _selectionSource,
                  onSelect: (section, source) => unawaited(
                    runStarBridgeActivation<void>(
                      source,
                      () => _select(section),
                    ),
                  ),
                ),
              ),
              VerticalDivider(width: tokens.stroke.hairline),
              Expanded(child: _viewport()),
            ],
          ),
        );
      },
    );
  }

  Widget _content() {
    if (_selected == SettingsSection.accountIdentity) {
      return widget.accountAndIdentityBuilder(context);
    }
    if (_selected == SettingsSection.generalData) {
      return widget.generalDataBuilder(context);
    }
    if (_selected == SettingsSection.personalization &&
        widget.personalizationBuilder != null) {
      return widget.personalizationBuilder!(context);
    }
    if (_selected == SettingsSection.dataRecords &&
        widget.dataRecordsBuilder != null) {
      return widget.dataRecordsBuilder!(context);
    }
    if (_selected == SettingsSection.syncPrivacy) {
      return widget.syncPrivacyBuilder(context);
    }
    if (_selected == SettingsSection.gameTelemetry) {
      return widget.gameTelemetryBuilder?.call(context) ??
          const GameTelemetryPanel(status: GameTelemetryStatus.gameNotRunning);
    }
    if (_selected == SettingsSection.screenReading &&
        widget.screenReadingBuilder != null) {
      return widget.screenReadingBuilder!(context);
    }
    if (_selected == SettingsSection.notifications) {
      return widget.notificationsBuilder(context);
    }
    if (_selected == SettingsSection.aboutLegal) {
      return widget.helpSupportBuilder?.call(context) ??
          const HelpSupportSettingsPage();
    }
    if (_selected == SettingsSection.diagnostics &&
        widget.diagnosticsBuilder != null) {
      return Builder(builder: widget.diagnosticsBuilder!);
    }
    return _DeferredSettingsOverview(section: _selected);
  }
}

class _SettingsRail extends StatelessWidget {
  const _SettingsRail({
    required this.selected,
    required this.onSelect,
    required this.changeSource,
    this.search,
    this.searching = false,
  });

  final SettingsSection selected;
  final Widget? search;

  /// While results show, no section reads as selected.
  final bool searching;
  final void Function(SettingsSection, InteractionSource) onSelect;
  final InteractionSource changeSource;

  void _activate(
    SettingsSection section,
    InteractionSource source,
    SideNavLayout layout,
  ) {
    if (source == InteractionSource.keyboard) layout.finishMotion();
    onSelect(section, source);
  }

  void _step(SettingsSection current, int delta, SideNavLayout layout) {
    final index = visibleSettingsSections.indexOf(current);
    final target = (index + delta).clamp(0, visibleSettingsSections.length - 1);
    if (index < 0 || index == target) return;
    final section = visibleSettingsSections[target];
    layout.focus(section.name);
    _activate(section, InteractionSource.keyboard, layout);
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    return ColoredBox(
      color: tokens.surfaces.navigation.fill,
      child: StarBridgeInteractionRegion(
        child: Builder(
          builder: (context) => SuiteSideNav.tracked(
            homeId: '__settings_no_home__',
            primaryIds: [
              for (final section in visibleSettingsSections) section.name,
            ],
            personalIds: const [],
            selectedId: selected.name,
            changeSource: changeSource,
            layoutBuilder: (context, layout) => ListView(
              key: layout.viewportKey,
              controller: layout.scrollController,
              padding: EdgeInsetsDirectional.fromSTEB(
                tokens.space.md,
                tokens.space.lg,
                tokens.space.md,
                tokens.space.md,
              ),
              children: [
                Padding(
                  padding: EdgeInsetsDirectional.only(start: tokens.space.xs),
                  child: Semantics(
                    header: true,
                    child: Text(
                      strings.text('settings.title'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                ),
                SizedBox(height: tokens.space.md),
                if (search case final field?) ...[
                  field,
                  SizedBox(height: tokens.space.md),
                ],
                for (final section in visibleSettingsSections)
                  Padding(
                    padding: EdgeInsets.only(bottom: tokens.space.xxs),
                    child: layout.anchor(
                      section.name,
                      _SettingsRailItem(
                        section: section,
                        selected: !searching && selected == section,
                        focusNode: layout.focusNode(section.name),
                        onActivate: (source) =>
                            _activate(section, source, layout),
                        onPrevious: () => _step(section, -1, layout),
                        onNext: () => _step(section, 1, layout),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsRailItem extends StatelessWidget {
  const _SettingsRailItem({
    required this.section,
    required this.selected,
    required this.onActivate,
    required this.focusNode,
    required this.onPrevious,
    required this.onNext,
  });

  final SettingsSection section;
  final bool selected;
  final ValueChanged<InteractionSource> onActivate;
  final FocusNode focusNode;
  final VoidCallback onPrevious, onNext;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    final native =
        InteractionScope.of(context).suite == InteractionSuite.standard;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowUp): onPrevious,
        const SingleActivator(LogicalKeyboardKey.arrowDown): onNext,
      },
      child: Material(
        color: selected && native
            ? tokens.surfaces.selected.fill
            : native
            ? tokens.surfaces.navigation.fill
            : Colors.transparent,
        borderRadius: tokens.shape.small,
        child: SuitePressable(
          key: Key('settings-section-${section.name}'),
          kind: PressableKind.navItem,
          baseRadius: tokens.shape.radiusSmall,
          focusNode: focusNode,
          semanticLabel: strings.text(section.labelKey),
          excludeChildSemantics: true,
          semanticSelected: selected,
          onActivate: onActivate,
          // One line per section: icon + name, 38 high. The section's
          // description moved into its page.
          child: SizedBox(
            height: 38,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: tokens.space.sm),
              child: Row(
                children: [
                  StarBridgeIcon(
                    section.icon,
                    size: 18,
                    color: selected
                        ? tokens.colors.accent
                        : tokens.colors.textSecondary,
                  ),
                  SizedBox(width: tokens.space.sm),
                  Expanded(
                    child: Text(
                      strings.text(section.labelKey),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: selected
                            ? tokens.colors.textPrimary
                            : tokens.colors.textSecondary,
                        fontWeight: selected ? FontWeight.w600 : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DeferredSettingsOverview extends StatelessWidget {
  const _DeferredSettingsOverview({required this.section});

  final SettingsSection section;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    return SingleChildScrollView(
      key: Key('settings-deferred-${section.name}'),
      padding: EdgeInsetsDirectional.fromSTEB(
        tokens.space.xl,
        tokens.space.lg,
        tokens.space.xl,
        tokens.space.xxl,
      ),
      child: Align(
        alignment: AlignmentDirectional.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: tokens.density.contentMaxWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                strings.text(section.labelKey),
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              SizedBox(height: tokens.space.xs),
              Text(
                strings.text(section.descriptionKey),
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: tokens.colors.textSecondary),
              ),
              SizedBox(height: tokens.space.lg),
              PlannedSettingsCapabilities(section: section),
            ],
          ),
        ),
      ),
    );
  }
}
