import 'dart:async';

import 'community_announcement_details.dart';
import 'community_announcement_card.dart';

import 'dart:math';

import 'package:flutter/material.dart';

import '../../shared/visible_surface.dart';

import '../../design_system/icons/standard_icon.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/controls/semantic_action_style.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_alert_dialog.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';

import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../direct_messages/communication_time_formatter.dart';
import 'community_announcements_controller.dart';
import 'community_announcements_copy.dart';
import 'community_announcements_port.dart';
import 'community_announcements_refresh.dart';
import 'community_editor_surface.dart';
import 'community_announcements_form.dart';
import '../common/organization_announcement_outcomes_dialog.dart';
import '../common/organization_announcement_related_days_field.dart';

export 'community_announcement_entry.dart';

class CommunityAnnouncementsDialog extends StatefulWidget {
  const CommunityAnnouncementsDialog({
    required this.model,
    this.embedded = false,
    this.startCreating = false,
    this.initialSelection,
    super.key,
  });
  final CommunityAnnouncementsController model;
  final bool startCreating; // Open straight into a new announcement.
  final bool embedded;
  final CommunityAnnouncement? initialSelection;
  @override
  State<CommunityAnnouncementsDialog> createState() =>
      CommunityAnnouncementsDialogState();
}

class CommunityAnnouncementsDialogState
    extends State<CommunityAnnouncementsDialog>
    with
        VisibleSurface<CommunityAnnouncementsDialog>,
        CommunityAnnouncementsRefresh<CommunityAnnouncementsDialog> {
  StarBridgeActionKind get _secondaryKind => widget.embedded
      ? StarBridgeActionKind.quiet
      : StarBridgeActionKind.secondary;

  CommunityAnnouncementsController get model => widget.model;
  @override
  CommunityAnnouncementsController get announcementModel => model;
  final title = TextEditingController(), content = TextEditingController();
  final dialogs = <StarBridgeDialogRoute<bool>>[];
  CommunityAnnouncement? selected;
  bool confirming = false;
  String t(String key) => communityAnnouncementText(context, key);
  @override
  void initState() {
    super.initState();
    selected = widget.initialSelection;
    title.text = model.title;
    content.text = model.content;
    model.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && model.active) {
        unawaited(() async {
          await model.refresh();
          if (mounted && model.active) await model.prepareManagement();
          if (mounted &&
              model.active &&
              widget.startCreating &&
              model.showManagementActions &&
              model.writable) {
            await _edit(true);
          }
        }());
      }
    });
  }

  void _changed() {
    if (!mounted) return;
    if (model.page == null &&
        const {
          'notAllowed',
          'notFound',
          'refreshRequired',
        }.contains(model.error)) {
      for (final route in dialogs.toList()) {
        retireStarBridgeDialog(route);
      }
    }
    if (model.invalidated) {
      title.clear();
      content.clear();
      selected = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        for (final route in dialogs.toList().reversed) {
          retireStarBridgeDialog(route);
        }
        if (!widget.embedded) {
          final route = ModalRoute.of(context);
          if (route is StarBridgeDialogRoute) {
            retireStarBridgeDialog(route);
          } else if (route?.isActive == true) {
            route!.navigator?.removeRoute(route);
          }
        } else {
          setState(() {});
        }
      });
      WidgetsBinding.instance.ensureVisualUpdate();
      return;
    }
    if (selected != null) {
      selected =
          [
                if (model.page?.current != null) model.page!.current!,
                ...model.history,
              ]
              .where((v) => v.announcementRef == selected!.announcementRef)
              .firstOrNull;
    }
    if (!model.editing) {
      title.clear();
      content.clear();
    }
    setState(() {});
  }

  @override
  void dispose() {
    for (final route in dialogs.toList()) {
      retireStarBridgeDialog(route);
    }
    model.removeListener(_changed);
    title.dispose();
    content.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant CommunityAnnouncementsDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.model != widget.model) {
      oldWidget.model.removeListener(_changed);
      for (final route in dialogs.toList()) {
        retireStarBridgeDialog(route);
      }
      title.text = model.title;
      content.text = model.content;
      selected = null;
      model.addListener(_changed);
    }
  }

  Future<void> _refresh() async {
    await model.refresh();
    if (mounted && model.active) await model.prepareManagement();
  }

  Future<bool> _confirm(
    String heading,
    String body,
    String action, {
    bool danger = false,
  }) async {
    if (confirming || model.saving || !model.active) return false;
    setState(() => confirming = true);
    StarBridgeDialogRoute<bool>? route;
    try {
      return await showStarBridgeDialog<bool>(
                context,
                useRootNavigator: false,
                barrierDismissible: false,
                builder: (context) => StarBridgeAlertDialog(
                  title: heading,
                  message: body,
                  actions: [
                    StarBridgeDialogAction.close(
                      label: communityAnnouncementText(context, 'cancel'),
                      result: false,
                      controlKey: const Key('announcement-confirm-cancel'),
                    ),
                    StarBridgeDialogAction(
                      label: action,
                      controlKey: const Key('announcement-confirm-accept'),
                      tone: danger ? ActionTone.danger : null,
                      onActivate: (source) => dismissStarBridgeDialog<bool>(
                        context,
                        source: source,
                        result: true,
                      ),
                    ),
                  ],
                ),
                onRouteCreated: (opened) {
                  route = opened;
                  dialogs.add(opened);
                },
              ) ==
              true &&
          mounted &&
          model.active;
    } finally {
      dialogs.remove(route);
      if (mounted) setState(() => confirming = false);
    }
  }

  Future<bool> _discard() async {
    if (model.saving || confirming) return false;
    if (model.dirty &&
        !await _confirm(
          t('leaveTitle'),
          t('leaveBody'),
          t('discard'),
          danger: true,
        )) {
      return false;
    }
    if (!mounted || !model.active) return false;
    model.discardDraft();
    return true;
  }

  Future<void> _close() async {
    if (await confirmLeave() && mounted && !widget.embedded) {
      dismissStarBridgeDialog(
        context,
        source: currentStarBridgeActivationSource,
      );
    }
  }

  Future<bool> confirmLeave() async => !model.active ? true : _discard();

  Future<void> _edit(bool create) async {
    if (await model.prepareEditing(create: create) && mounted) {
      title.text = model.title;
      content.text = model.content;
      setState(() => selected = null);
    }
  }

  Future<void> _withdraw(CommunityAnnouncement current) async {
    if (await _confirm(
      t('withdraw'),
      '${current.title}\n\n${t('withdrawBody')}',
      t('withdraw'),
      danger: true,
    )) {
      await model.withdraw(current);
    }
  }

  Widget _status(String key, {bool success = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Text(
      t(key),
      style: TextStyle(
        color: success
            ? context.tokens.colors.success
            : context.tokens.colors.warning,
      ),
    ),
  );
  Widget _summary(CommunityAnnouncement item, {bool current = false}) =>
      CommunityAnnouncementCard(
        title: item.title,
        content: item.content.isEmpty ? t('emptyBody') : item.content,
        maxLines: current ? 4 : 2,
        metadata: Wrap(
          spacing: 12,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            communityAnnouncementState(context, item.state),
            Text(
              communicationTime(
                current ? item.publishedAt : item.updatedAt,
                AppStrings.of(context).locale,
              ),
              style: TextStyle(color: context.tokens.colors.textSecondary),
            ),
          ],
        ),
        actions: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            StarBridgeActionButton(
              controlKey: ValueKey(
                'announcement-details-${item.announcementRef}',
              ),
              onActivate: (_) => setState(() => selected = item),
              child: Text(t('details')),
            ),
            if (current && model.showManagementActions && !model.editing) ...[
              StarBridgeActionButton(
                controlKey: const Key('announcement-edit'),
                onActivate: model.writable && !confirming
                    ? (_) => _edit(false)
                    : null,
                child: Text(t('edit')),
              ),
              StarBridgeActionButton(
                controlKey: const Key('announcement-withdraw'),
                tone: ActionTone.danger,
                onActivate: model.writable && !confirming
                    ? (_) => _withdraw(item)
                    : null,
                child: Text(t('withdraw')),
              ),
            ],
          ],
        ),
      );
  Widget _editor() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      CommunityAnnouncementsForm(
        title: title,
        content: content,
        creating: model.editBaseline == null,
        saving: model.saving,
        confirming: confirming,
        stale: model.staleDraft,
        canSave: model.writable,
        onChanged: () => model.updateDraft(title.text, content.text),
        onSave: model.save,
        onDiscard: _discard,
        // D520: main fleet announcements can name days for the calendar.
        extra: switch (model.management) {
          final session? when session.relatedDaysAvailable =>
            AnnouncementRelatedDaysField(
              session: session,
              editing: model.editBaseline != null,
              enabled: !model.saving && !confirming,
            ),
          _ => null,
        },
      ),
      if (model.uncertain && model.page != null) ...[
        const Divider(height: 28),
        Text(t('current'), style: Theme.of(context).textTheme.titleMedium),
        if (model.page!.current != null)
          _summary(model.page!.current!, current: true)
        else
          Text(t('empty')),
        for (final item in model.history) _summary(item),
        if (model.page!.next != null)
          StarBridgeActionButton(
            controlKey: const Key('announcement-more'),
            kind: _secondaryKind,
            onActivate: model.loading ? null : (_) => model.loadMore(),
            child: Text(t('more')),
          ),
      ],
    ],
  );
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: widget.embedded,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) {
        unawaited(
          runStarBridgeActivation<void>(InteractionSource.keyboard, _close),
        );
      }
    },
    child: CommunityEditorSurface(
      embedded: widget.embedded,
      insetPadding: const EdgeInsets.all(20),
      child: SizedBox(
        width: widget.embedded ? null : 980,
        height: widget.embedded
            ? null
            : max(200, min(760, MediaQuery.sizeOf(context).height - 80)),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    t('center'),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  StarBridgeActionButton(
                    controlKey: const Key('announcement-refresh'),
                    kind: _secondaryKind,
                    onActivate: model.loading || model.saving || confirming
                        ? null
                        : (_) => _refresh(),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const StandardIcon(
                          StandardIconSemantic.refresh,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Text(t('refresh')),
                      ],
                    ),
                  ),
                  if (model.management?.port.outcomesAvailable == true)
                    StarBridgeActionButton(
                      controlKey: const Key('announcement-own-outcomes'),
                      kind: _secondaryKind,
                      onActivate: (_) => showOrganizationAnnouncementOutcomes(
                        context,
                        model.management!.outcomes,
                      ),
                      child: Text(t('ownOutcomes')),
                    ),
                  if (model.showManagementActions && !model.editing)
                    StarBridgeActionButton(
                      controlKey: const Key('announcement-create'),
                      kind: StarBridgeActionKind.primary,
                      onActivate: model.writable && !confirming
                          ? (_) => _edit(true)
                          : null,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const StandardIcon(
                            StandardIconSemantic.add,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Text(t('create')),
                        ],
                      ),
                    ),
                ],
              ),
              if (model.showProgress) const LinearProgressIndicator(),
              if (model.error != null) _status(model.error!),
              if (model.writeError != null)
                _status(
                  model.writeError == 'outcomeUnknown' &&
                          model.management != null
                      ? 'officialOutcomeUnknown'
                      : model.writeError!,
                ),
              if (model.success != null) _status(model.success!, success: true),
              if (model.uncertain && model.management != null)
                StarBridgeActionButton(
                  controlKey: const Key('announcement-query-original'),
                  kind: _secondaryKind,
                  onActivate: !model.saving && !confirming
                      ? (_) => model.management!.originalIntent == null
                            ? showOrganizationAnnouncementOutcomes(
                                context,
                                model.management!.outcomes,
                              )
                            : model.queryOriginalOutcome()
                      : null,
                  child: Text(t('queryOriginal')),
                ),
              if (model.uncertain && model.management == null)
                StarBridgeActionButton(
                  controlKey: const Key('announcement-review-unknown'),
                  kind: _secondaryKind,
                  onActivate: model.canReviewUnknown && !confirming
                      ? (_) async {
                          if (await _confirm(
                            t('reviewed'),
                            t('reviewBody'),
                            t('reviewed'),
                          )) {
                            model.reviewedUnknown();
                          }
                        }
                      : null,
                  child: Text(t('reviewed')),
                ),
              const Divider(height: 20),
              Expanded(
                child: ListView(
                  children: [
                    if (selected != null) ...[
                      Align(
                        alignment: Alignment.centerLeft,
                        child: StarBridgeActionButton(
                          controlKey: const Key('announcement-back'),
                          kind: _secondaryKind,
                          onActivate: (_) => setState(() => selected = null),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const StandardIcon(
                                StandardIconSemantic.arrowBack,
                                size: 18,
                              ),
                              const SizedBox(width: 8),
                              Text(t('back')),
                            ],
                          ),
                        ),
                      ),
                      CommunityAnnouncementDetails(
                        key: ValueKey(selected!.announcementRef),
                        model: model,
                        entry: selected!,
                      ),
                    ] else if (model.editing)
                      _editor()
                    else ...[
                      Text(
                        t('current'),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 10),
                      if (model.page?.current != null)
                        _summary(model.page!.current!, current: true)
                      else if (model.page != null)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          child: Text(t('empty')),
                        ),
                      const Divider(height: 28),
                      Text(
                        '${t('history')} · ${model.page?.totalHistoryCount ?? '—'}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 10),
                      for (final item in model.history) _summary(item),
                      if (model.page != null && model.history.isEmpty)
                        Text(t('emptyHistory')),
                      if (model.page?.next != null)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: StarBridgeActionButton(
                            controlKey: const Key('announcement-more'),
                            onActivate: model.loading
                                ? null
                                : (_) => model.loadMore(),
                            child: Text(t('more')),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
              if (!widget.embedded) const Divider(height: 20),
              if (!widget.embedded)
                Align(
                  alignment: Alignment.centerRight,
                  child: StarBridgeActionButton(
                    controlKey: const Key('announcement-close'),
                    kind: StarBridgeActionKind.secondary,
                    onActivate: model.saving || confirming
                        ? null
                        : (_) => _close(),
                    child: Text(t('close')),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}
