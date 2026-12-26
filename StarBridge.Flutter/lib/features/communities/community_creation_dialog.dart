import '../common/sanction_notice.dart';
import 'community_tag_localization.dart';
import '../../design_system/icons/standard_icon.dart';

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design_system/interaction/starbridge_select_form_field.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_alert_dialog.dart';
import '../../design_system/interaction/starbridge_choice_chip.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_field_frame.dart';

import '../../shared/clock_field.dart';
import 'community_creation_controller.dart';
import 'community_creation_copy.dart';
import 'community_creation_port.dart';
import 'community_profile_copy.dart';
import 'community_profile_rules.dart';
import 'community_logo_crop.dart';
import 'community_logo_port.dart';
import 'community_tag_picker.dart';
import '../common/social_read_activity.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/surfaces/light_visual_text.dart';

class CommunityCreationDialog extends StatefulWidget {
  const CommunityCreationDialog({
    required this.port,
    required this.invalidations,
    this.example = false,
    super.key,
  });
  final CommunityCreationPort port;
  final Stream<void> invalidations;
  final bool example;
  @override
  State<CommunityCreationDialog> createState() =>
      _CommunityCreationDialogState();
}

class _CommunityCreationDialogState extends State<CommunityCreationDialog> {
  late final CommunityCreationController model = CommunityCreationController(
    widget.port,
    widget.invalidations,
  );
  final _form = GlobalKey<FormState>();
  late final SocialReadActivityBinding _reading, _saving;
  ValueGetter<InteractionSource>? _imageSource;
  int _imageRevision = 0;
  final _dialogs = <StarBridgeDialogRoute<dynamic>>[];
  bool choosingTags = false;
  bool choosingImage = false, imageFailed = false, confirming = false;
  bool get busy => model.locked || choosingImage;
  CommunityLogoPort? get images => widget.port is CommunityLogoPort
      ? widget.port as CommunityLogoPort
      : null;
  String t(String key) => creationText(context, key);

  @override
  void initState() {
    super.initState();
    _reading = SocialReadActivityBinding(
      model,
      () => model.loading,
      initialRead: true,
    );
    _saving = SocialReadActivityBinding(
      model,
      () => model.submitting,
      initialRead: false,
    );
    model.addListener(changed);
    unawaited(model.load());
  }

  void changed() {
    if (!mounted) return;
    if (model.invalidated) {
      for (final route in _dialogs.toList().reversed) {
        retireStarBridgeDialog(route);
      }
      final route = ModalRoute.of(context);
      if (route?.isActive == true) route!.navigator?.removeRoute(route);
      return;
    }
    setState(() {});
  }

  Future<T?> dialog<T>(WidgetBuilder builder) async {
    StarBridgeDialogRoute<T>? opened;
    try {
      return await showStarBridgeDialog<T>(
        context,
        builder: builder,
        barrierDismissible: false,
        useRootNavigator: false,
        onRouteCreated: (route) {
          opened = route;
          _dialogs.add(route);
          if (choosingImage && mounted) setState(() {});
        },
      );
    } finally {
      _dialogs.remove(opened);
      if (choosingImage && mounted) setState(() {});
    }
  }

  Future<void> leave() async {
    if (confirming || choosingImage || model.submitting) return;
    if (model.outcome?.status == 'unknown') {
      dismissStarBridgeDialog(
        context,
        source: currentStarBridgeActivationSource,
        result: model.outcome,
      );
      return;
    }
    if (model.dirty) {
      confirming = true;
      final discard = await dialog<bool>(
        (dialogContext) => StarBridgeAlertDialog(
          title: t('leaveTitle'),
          message: t('leaveBody'),
          actions: [
            StarBridgeDialogAction.close(
              label: t('continue'),
              result: false,
              controlKey: const Key('community-create-discard-cancel'),
            ),
            StarBridgeDialogAction(
              label: t('discard'),
              kind: StarBridgeActionKind.danger,
              controlKey: const Key('community-create-discard-confirm'),
              onActivate: (source) => dismissStarBridgeDialog<bool>(
                dialogContext,
                source: source,
                result: true,
              ),
            ),
          ],
        ),
      );
      confirming = false;
      if (!mounted || discard != true) return;
    }
    if (mounted) {
      dismissStarBridgeDialog(
        context,
        source: currentStarBridgeActivationSource,
      );
    }
  }

  Future<void> submit() async {
    if (busy || confirming || _beforeComposition != null) return;
    if (!_form.currentState!.validate()) return;
    confirming = true;
    final confirmed = await dialog<bool>(
      (dialogContext) => StarBridgeAlertDialog(
        title: t('title'),
        message: '${model.draft!['name']}\n\n${t('confirmBody')}',
        actions: [
          StarBridgeDialogAction.close(
            label: t('continue'),
            result: false,
            controlKey: const Key('community-create-confirm-cancel'),
          ),
          StarBridgeDialogAction(
            label: t('title'),
            kind: StarBridgeActionKind.primary,
            controlKey: const Key('community-create-confirm-save'),
            onActivate: (source) => dismissStarBridgeDialog<bool>(
              dialogContext,
              source: source,
              result: true,
            ),
          ),
        ],
      ),
    );
    confirming = false;
    if (!mounted || model.invalidated || confirmed != true) return;
    await model.submit();
    if (mounted && model.outcome?.status == 'accepted') {
      dismissStarBridgeDialog(
        context,
        source: currentStarBridgeActivationSource,
        result: model.outcome,
      );
    }
  }

  Future<void> pickLogo() async {
    final port = images;
    if (busy || port == null || !port.canPickLogo) return;
    _imageSource = captureStarBridgeActivationSource();
    _imageRevision++;
    setState(() {
      choosingImage = true;
      imageFailed = false;
    });
    try {
      final source = await port.pickLogo();
      if (!mounted || model.invalidated || source == null) return;
      final cropped = await dialog<String>(
        (_) => CommunityLogoCrop(port: port, source: source),
      );
      if (mounted && !model.invalidated && cropped != null) {
        model.update('logoImageData', cropped);
      }
    } catch (_) {
      if (mounted) setState(() => imageFailed = true);
    } finally {
      if (!model.invalidated) {
        try {
          await port.clearLogo();
        } catch (_) {
          /* Invalidation also clears the native buffer. */
        }
      }
      if (mounted) setState(() => choosingImage = false);
      _imageSource = null;
    }
  }

  Future<void> chooseTags() async {
    if (busy || confirming || choosingTags || model.options == null) return;
    choosingTags = true;
    try {
      final tags = await dialog<List<String>>(
        (_) => CommunityTagPicker(
          options: model.options!,
          selected: List<String>.from(model.draft!['tagIds'] as List),
        ),
      );
      if (mounted && !model.invalidated && tags != null) {
        model.update('tagIds', tags);
      }
    } finally {
      choosingTags = false;
    }
  }

  @override
  void dispose() {
    for (final route in _dialogs.toList().reversed) {
      retireStarBridgeDialog(route);
    }
    model.removeListener(changed);
    _reading.dispose();
    _saving.dispose();
    model.dispose();
    super.dispose();
  }

  TextEditingValue? _beforeComposition;
  bool _codeOverflow = false;

  TextEditingValue _limitCode(TextEditingValue old, TextEditingValue next) {
    // A pinyin composition can be much longer than the committed characters.
    if (!next.composing.isCollapsed) {
      _beforeComposition ??= old;
      return next;
    }
    final previous = _beforeComposition ?? old;
    _beforeComposition = null;
    final overflow = CommunityCode(next.text).units > CommunityCode.maxUnits;
    if (overflow != _codeOverflow || !old.composing.isCollapsed) {
      setState(() => _codeOverflow = overflow);
    }
    return overflow ? previous : next;
  }

  String? _validateIdentity(String key, String value) {
    if (key == 'code') {
      if (_beforeComposition != null) return null;
      final error = CommunityCode(value).error;
      return error == null ? null : t(error);
    }
    if (communityIdentityTrim(value).isEmpty) return t('required');
    return communityProfileTextFits('name', value)
        ? null
        : profileText(context, 'nameInvalid');
  }

  Widget field(String key, {String? hint, int? max, int lines = 1}) {
    final value = model.draft![key] as String;
    final counter = switch (key) {
      'code' => '${CommunityCode(value).units}/${CommunityCode.maxUnits}',
      'name' => '${communityIdentityTrim(value).runes.length}/32',
      _ => null,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: StarBridgeFieldFrame(
        enabled: !busy,
        builder: (_, focus) => TextFormField(
          focusNode: focus,
          key: ValueKey('create-$key'),
          initialValue: value,
          enabled: !busy,
          inputFormatters: key == 'code'
              ? [TextInputFormatter.withFunction(_limitCode)]
              : null,
          forceErrorText: key == 'code' && _codeOverflow
              ? t('codeTooLong')
              : null,
          onTap: key == 'code' && _codeOverflow
              ? () => setState(() => _codeOverflow = false)
              : null,
          maxLength: max,
          minLines: lines,
          maxLines: lines,
          decoration: InputDecoration(
            labelText: t(key),
            counterText: counter,
            errorMaxLines: 3,
            helperText: hint == null ? null : t(hint),
            helperMaxLines: 5,
          ),
          onChanged: (value) => model.update(key, value),
          autovalidateMode: AutovalidateMode.onUserInteraction,
          validator: counter == null
              ? null
              : (text) => _validateIdentity(key, text ?? ''),
          contextMenuBuilder: starBridgeTextContextMenu,
        ),
      ),
    );
  }

  Widget logo() {
    final value = model.draft!['logoImageData'] as String?;
    Widget preview = const StandardIcon(StandardIconSemantic.groups, size: 44);
    if (value != null) {
      try {
        preview = Image.memory(
          base64Decode(value.split(',').last),
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) =>
              const StandardIcon(StandardIconSemantic.brokenImage),
        );
      } catch (_) {
        /* Preserve the draft; report on submit. */
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(t('logo'), style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(width: 80, height: 80, child: preview),
            StarBridgeActionButton(
              controlKey: const Key('community-create-pick-logo'),
              onActivate: busy || images?.canPickLogo != true
                  ? null
                  : (_) => pickLogo(),
              child: Text(t('pickLogo')),
            ),
            if (value != null)
              StarBridgeActionButton(
                kind: StarBridgeActionKind.secondary,
                controlKey: const Key('community-create-remove-logo'),
                onActivate: busy
                    ? null
                    : (_) => model.update('logoImageData', null),
                child: Text(t('removeLogo')),
              ),
          ],
        ),
        Text(
          t(
            widget.example
                ? 'exampleHint'
                : images?.canPickLogo == true
                ? 'imageHint'
                : 'imageUnavailable',
          ),
        ),
        if (imageFailed)
          Text(
            t('imageFailed'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        const SizedBox(height: 20),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) unawaited(leave());
    },
    child: Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820, maxHeight: 850),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                t('title'),
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 16),
              Expanded(
                child: model.loading
                    ? Center(
                        child: SizedBox(
                          width: 160,
                          height: 40,
                          child: Center(
                            child: KeyedSubtree(
                              key: ValueKey((
                                'creation-read',
                                _reading.revision,
                              )),
                              child: SocialReadActivity(
                                key: const ValueKey('creation-read-activity'),
                                source: _reading.source,
                                opening: _reading.opening,
                                label: t('loadingOptions'),
                                height: 4,
                                circularStandard: true,
                              ),
                            ),
                          ),
                        ),
                      )
                    : model.options == null
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(t('optionsUnavailable')),
                            StarBridgeActionButton(
                              kind: StarBridgeActionKind.secondary,
                              controlKey: const Key('community-create-reload'),
                              onActivate: (_) => model.load(),
                              child: Text(t('retry')),
                            ),
                          ],
                        ),
                      )
                    : SingleChildScrollView(
                        child: Form(
                          key: _form,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              logo(),
                              field('name', hint: 'nameHint'),
                              field('code', hint: 'codeHint'),
                              field('description', max: 500, lines: 3),
                              Text(
                                t('tags'),
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  for (final tag in model.options!.tags.where(
                                    (tag) => (model.draft!['tagIds'] as List)
                                        .contains(tag.id),
                                  ))
                                    Chip(
                                      label: Text(tag.localizedName(context)),
                                    ),
                                  StarBridgeActionButton(
                                    controlKey: const Key(
                                      'community-create-tags',
                                    ),
                                    onActivate: busy
                                        ? null
                                        : (_) => chooseTags(),
                                    child: Text(t('chooseTags')),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),
                              FormField<List<String>>(
                                validator: (_) =>
                                    (model.draft!['activeSystemIds'] as List)
                                        .isEmpty
                                    ? t('systemRequired')
                                    : null,
                                builder: (state) => Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      t('systems'),
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium,
                                    ),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: [
                                        for (final system in [
                                          'stanton',
                                          'pyro',
                                          'nyx',
                                        ])
                                          StarBridgeChoiceChip.filter(
                                            controlKey: ValueKey(
                                              'community-create-system-$system',
                                            ),
                                            label:
                                                '${system[0].toUpperCase()}${system.substring(1)}',
                                            selected:
                                                (model.draft!['activeSystemIds']
                                                        as List)
                                                    .contains(system),
                                            onSelected: busy
                                                ? null
                                                : (selected) {
                                                    final values =
                                                        List<String>.from(
                                                          model.draft!['activeSystemIds']
                                                              as List,
                                                        );
                                                    selected
                                                        ? values.add(system)
                                                        : values.remove(system);
                                                    model.update(
                                                      'activeSystemIds',
                                                      values,
                                                    );
                                                    state.didChange(values);
                                                  },
                                          ),
                                      ],
                                    ),
                                    if (state.hasError)
                                      Text(
                                        state.errorText!,
                                        style: TextStyle(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .error,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 16),
                              StarBridgeSelectFormField<String>(
                                identity: 'community-create-join-policy',
                                controlKey: const Key(
                                  'community-create-join-policy',
                                ),
                                initialValue:
                                    model.draft!['joinPolicy'] as String,
                                decoration: InputDecoration(
                                  labelText: t('joinPolicy'),
                                ),
                                isExpanded: true,
                                items: [
                                  for (final mode in [
                                    'Open',
                                    'Approval',
                                    'Invite',
                                  ])
                                    DropdownMenuItem(
                                      value: mode,
                                      child: Text(t(mode)),
                                    ),
                                ],
                                onChanged: busy
                                    ? null
                                    : (value) =>
                                          model.update('joinPolicy', value),
                              ),
                              const SizedBox(height: 20),
                              Text(
                                t('activity'),
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 8),
                              // The shared hour and minute lists, as in the
                              // organization profile; the summary under them
                              // marks an end on the next day.
                              StarBridgeTimeRangeField(
                                keyPrefix: 'create-active',
                                start: model.draft!['activeFrom'] as String,
                                end: model.draft!['activeTo'] as String,
                                startLabel: t('from'),
                                endLabel: t('to'),
                                onChanged: busy
                                    ? null
                                    : (start, end) {
                                        model.update('activeFrom', start);
                                        model.update('activeTo', end);
                                      },
                              ),
                              const SizedBox(height: 20),
                              StarBridgeSelectFormField<String>(
                                identity: 'community-create-zone',
                                controlKey: const Key('community-create-zone'),
                                initialValue:
                                    model.draft!['timeZoneId'] as String,
                                decoration: InputDecoration(
                                  labelText: t('zone'),
                                ),
                                isExpanded: true,
                                items: [
                                  for (final zone in model.options!.timeZones)
                                    DropdownMenuItem(
                                      value: zone.id,
                                      child: Text(
                                        zone.name,
                                        maxLines: 1,
                                        overflow: fadeOverflow(context),
                                        softWrap: false,
                                      ),
                                    ),
                                ],
                                onChanged: busy
                                    ? null
                                    : (value) =>
                                          model.update('timeZoneId', value),
                              ),
                            ],
                          ),
                        ),
                      ),
              ),
              if (model.submitting || choosingImage && _dialogs.isEmpty)
                KeyedSubtree(
                  key: ValueKey((
                    model.submitting,
                    model.submitting ? _saving.revision : _imageRevision,
                    model.submitting ? _saving.source : _imageSource?.call(),
                  )),
                  child: SocialReadActivity(
                    key: ValueKey(
                      model.submitting
                          ? 'creation-save-activity'
                          : 'creation-image-activity',
                    ),
                    source: model.submitting
                        ? _saving.source
                        : _imageSource?.call() ??
                              InteractionSource.programmatic,
                    opening: false,
                    label: t(model.submitting ? 'creating' : 'pickLogo'),
                    height: 4,
                  ),
                ),
              if (model.outcome?.sanction case final restriction?)
                SanctionNotice(restriction)
              else if (model.outcome != null && model.outcome!.status != 'accepted')
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    t(
                      model.outcome?.status == 'unknown'
                          ? 'outcomeUnknown'
                          : model.error ?? 'rejected',
                    ),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              OverflowBar(
                spacing: 8,
                overflowSpacing: 8,
                alignment: MainAxisAlignment.end,
                children: [
                  StarBridgeActionButton(
                    kind: StarBridgeActionKind.secondary,
                    controlKey: const Key('community-create-leave'),
                    onActivate: model.submitting || choosingImage
                        ? null
                        : (_) => leave(),
                    child: Text(
                      t(
                        model.outcome?.status == 'unknown'
                            ? 'checkMine'
                            : 'cancel',
                      ),
                    ),
                  ),
                  StarBridgeActionButton(
                    kind: StarBridgeActionKind.primary,
                    controlKey: const Key('community-create-submit'),
                    onActivate: busy || model.options == null
                        ? null
                        : (_) => submit(),
                    child: Text(t(model.submitting ? 'creating' : 'title')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
