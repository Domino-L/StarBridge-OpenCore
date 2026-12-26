import '../common/sanction.dart';
import '../../shared/guide/guide_scope.dart';
import '../../shared/guide/guide_tours.dart';

import 'package:flutter/material.dart';

import '../common/dialog_fixed_feedback.dart';
import '../../design_system/interaction/starbridge_select_form_field.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_field_frame.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import 'party_rooms_module.dart';
import 'room_commands.dart';
import 'room_feedback.dart';
import 'room_tag_catalog.dart';
import 'room_tag_picker.dart';
import 'room_selected_tags.dart';

String roomActionText(BuildContext context, String key) =>
    AppStrings.of(context).text('rooms.action.$key');

Future<void> createRoomDialog(
  BuildContext context,
  PartyRoomsModule module, {
  InteractionSource? source,
}) => showStarBridgeDialog<void>(
  context,
  source: source,
  useRootNavigator: false,
  barrierDismissible: false,
  builder: (_) => _CreateRoomDialog(module: module),
);

Future<void> editRoomDialog(
  BuildContext context,
  PartyRoomsModule module, {
  InteractionSource? source,
}) async {
  if (!module.canManage) return;
  await showStarBridgeDialog<void>(
    context,
    source: source,
    useRootNavigator: false,
    barrierDismissible: false,
    builder: (_) =>
        _CreateRoomDialog(module: module, initialRoom: module.selectedRoom),
  );
}

Future<void> joinRoomDialog(
  BuildContext context,
  PartyRoomsModule module, {
  PartyRoom? room,
  InteractionSource? source,
}) => showStarBridgeDialog<void>(
  context,
  source: source,
  useRootNavigator: false,
  barrierDismissible: false,
  builder: (_) => _JoinRoomDialog(module: module, initialRoom: room),
);

Future<void> leaveRoomDialog(
  BuildContext context,
  PartyRoomsModule module, {
  InteractionSource? source,
}) async {
  final room = module.selectedRoom;
  final revision = module.contextRevision;
  if (room == null) return;
  final confirmed = await showStarBridgeDialog<bool>(
    context,
    source: source,
    builder: (context) => AlertDialog(
      title: Text(roomActionText(context, 'leave')),
      content: Text(
        roomActionText(
          context,
          room.viewerIsHost ? 'leaveHostHint' : 'leaveHint',
        ),
      ),
      actions: [
        StarBridgeActionButton(
          kind: StarBridgeActionKind.secondary,
          onActivate: (source) =>
              dismissStarBridgeDialog(context, source: source, result: false),
          child: Text(roomActionText(context, 'cancel')),
        ),
        StarBridgeActionButton(
          kind: StarBridgeActionKind.primary,
          tone: roomLeaveTone(room),
          onActivate: (source) =>
              dismissStarBridgeDialog(context, source: source, result: true),
          child: Text(roomActionText(context, 'leave')),
        ),
      ],
    ),
  );
  if (confirmed == true) {
    await module.execute(
      RoomCommand(RoomOperation.leave, {'roomId': room.id}),
      expectedRevision: revision,
    );
  }
}

class _CreateRoomDialog extends StatefulWidget {
  const _CreateRoomDialog({required this.module, this.initialRoom});
  final PartyRoomsModule module;
  final PartyRoom? initialRoom;
  @override
  State<_CreateRoomDialog> createState() => _CreateRoomDialogState();
}

class _CreateRoomDialogState extends State<_CreateRoomDialog> {
  final _form = GlobalKey<FormState>();
  GuideHub? _guide;
  bool _created = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _guide = GuideScope.maybeOf(context);
  }

  final _title = TextEditingController(),
      _goal = TextEditingController(),
      _password = TextEditingController();
  late final int _revision = widget.module.contextRevision;
  late final List<RoomTag> _options = widget.module.directory?.tagOptions ?? [];
  final _tags = <String>{};
  final _tagsFocus = FocusNode(debugLabel: 'room-choose-tags');
  InteractionSource _tagSource = InteractionSource.programmatic;
  int _capacity = 6, _hours = 6, _minutes = 0;
  bool _public = true, _passwordEnabled = false, _submitting = false;
  String _eligibility = 'everyone',
      _admission = 'direct',
      _voice = 'recommended',
      _language = 'zh';
  String? _error;
  Sanction? _sanction;
  bool get _editing => widget.initialRoom != null;
  @override
  void initState() {
    super.initState();
    final room = widget.initialRoom;
    if (room == null) {
      // The create form is open: a do-it tour may start or move on.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) guideReport(context, 'rooms.formOpened');
      });
      return;
    }
    _title.text = room.title;
    _goal.text = room.goal;
    _capacity = room.capacity;
    _public = room.isPublic;
    _eligibility = room.eligibility;
    _admission = room.admissionMode;
    _voice = room.voice;
    _language = room.language;
    _passwordEnabled = room.passwordRequired;
    _tags.addAll(room.tags.map((tag) => RoomTagCatalog.normalize(tag.id)));
    final now = widget.module.directory!.serverTime;
    int closest(List<int> options, int requested) => options.reduce(
      (a, b) => (a - requested).abs() <= (b - requested).abs() ? a : b,
    );
    _hours = closest([
      1,
      2,
      4,
      6,
      12,
      24,
    ], (room.expiresAt.difference(now).inSeconds / 3600).ceil().clamp(1, 24));
    _minutes = room.recruitmentClosesAt == null
        ? 0
        : closest(
            [30, 60, 120, 240],
            (room.recruitmentClosesAt!.difference(now).inSeconds / 60)
                .ceil()
                .clamp(1, 1440),
          );
  }

  @override
  void dispose() {
    _title.dispose();
    _goal.dispose();
    _password.dispose();
    _tagsFocus.dispose();
    // Cancelled or closed without creating: a tour step on this form ends.
    if (!_editing && !_created) guideFlowClosed(_guide, guideFlowRoomForm);
    super.dispose();
  }

  Future<void> _submit(InteractionSource source) async {
    if (!_form.currentState!.validate()) return;
    _sanction = null;
    final gameplay = _options
        .where((tag) => tag.isGameplay && _tags.contains(tag.id))
        .toList();
    final extra = _options
        .where((tag) => !tag.isGameplay && _tags.contains(tag.id))
        .toList();
    if (gameplay.isEmpty ||
        gameplay.length > 3 ||
        extra.length > 3 ||
        _tags.length > 5) {
      setState(() => _error = 'tagsRequired');
      return;
    }
    if (_minutes > _hours * 60) {
      setState(() => _error = 'durationInvalid');
      return;
    }
    if (_editing &&
        _capacity < (widget.module.selectedRoom?.members.length ?? 0)) {
      setState(() => _error = 'capacityTooSmall');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final result = await widget.module.execute(
      RoomCommand(_editing ? RoomOperation.update : RoomOperation.create, {
        if (_editing) 'roomId': widget.initialRoom!.id,
        'title': _title.text.trim(),
        'goal': _goal.text.trim(),
        'capacity': _capacity,
        'isPublic': _public,
        'eligibility': _eligibility,
        'admissionMode': _admission,
        if (!_editing) 'passwordEnabled': _passwordEnabled,
        if (_editing)
          'passwordMode': !_passwordEnabled
              ? 'remove'
              : _password.text.trim().isEmpty
              ? 'keep'
              : 'replace',
        'password': _passwordEnabled ? _password.text.trim() : '',
        'voiceRequirement': _voice,
        'language': _language,
        'autoDisbandHours': _hours,
        'recruitmentDurationMinutes': _minutes == 0 ? null : _minutes,
        'gameplayTagNodeIds': gameplay.map((tag) => tag.id).toList(),
        'contextTagIds': extra.map((tag) => tag.id).toList(),
      }),
      expectedRevision: _revision,
    );
    if (!mounted) return;
    if (result.accepted) {
      if (!_editing) {
        _created = true;
        guideReport(context, 'rooms.created');
      }
      dismissStarBridgeDialog(context, source: source);
      return;
    }
    setState(() {
      _submitting = false;
      _sanction = result.sanction;
      _error = result.error ?? 'rejected';
    });
  }

  @override
  Widget build(BuildContext context) {
    String t(String key) => roomActionText(context, key);
    String field(String key) => AppStrings.of(context).text('rooms.$key');
    Widget choice(
      String label,
      String value,
      List<String> values,
      void Function(String) update,
    ) => StarBridgeSelectFormField<String>(
      identity: 'room-$label',
      controlKey: Key('room-$label'),
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: field(label)),
      items: values
          .map(
            (item) => DropdownMenuItem(
              value: item,
              child: Text(field('$label.$item')),
            ),
          )
          .toList(),
      onChanged: _submitting
          ? null
          : (value) {
              if (value != null) setState(() => update(value));
            },
    );
    return PopScope(
      canPop: !_submitting,
      child: AlertDialog(
        title: Text(t(_editing ? 'edit' : 'create')),
        content: GuideAnchor(
          id: 'rooms.form',
          child: SizedBox(
            width: 560,
            child: DialogFormWithFeedback(
              form: Form(
                key: _form,
                child: AbsorbPointer(
                  absorbing: _submitting,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!_editing) const SizedBox(height: 8),
                      GuideAnchor(
                        id: 'rooms.form.basic',
                        child: StarBridgeFieldFrame(
                          enabled: !_submitting,
                          followNativeError: true,
                          builder: (_, focus) => TextFormField(
                            focusNode: focus,
                            key: const Key('room-create-title'),
                            controller: _title,
                            maxLength: 32,
                            decoration: InputDecoration(
                              labelText: t('title'),
                              errorMaxLines: 2,
                            ),
                            validator: (value) =>
                                (value?.trim().length ?? 0) < 2
                                ? t('titleInvalid')
                                : null,
                            contextMenuBuilder: starBridgeTextContextMenu,
                          ),
                        ),
                      ),
                      StarBridgeFieldFrame(
                        enabled: !_submitting,
                        followNativeError: true,
                        builder: (_, focus) => TextFormField(
                          focusNode: focus,
                          key: const Key('room-create-goal'),
                          controller: _goal,
                          maxLength: 120,
                          maxLines: 2,
                          decoration: InputDecoration(labelText: t('goal')),
                          contextMenuBuilder: starBridgeTextContextMenu,
                        ),
                      ),
                      StarBridgeSelectFormField<int>(
                        identity: 'room-capacity',
                        controlKey: const Key('room-capacity'),
                        initialValue: _capacity,
                        decoration: InputDecoration(labelText: t('capacity')),
                        items: [
                          for (var n = 2; n <= 16; n++)
                            DropdownMenuItem(value: n, child: Text('$n')),
                        ],
                        onChanged: _submitting
                            ? null
                            : (n) => setState(() => _capacity = n!),
                      ),
                      const SizedBox(height: 10),
                      GuideAnchor(
                        id: 'rooms.form.admission',
                        child: choice('admission', _admission, [
                          'direct',
                          'approval',
                        ], (v) => _admission = v),
                      ),
                      const SizedBox(height: 10),
                      choice('eligibility', _eligibility, [
                        'everyone',
                        'friends',
                        'fleet',
                        'invite',
                      ], (v) => _eligibility = v),
                      const SizedBox(height: 10),
                      choice('voice', _voice, [
                        'none',
                        'recommended',
                        'required',
                      ], (v) => _voice = v),
                      const SizedBox(height: 10),
                      choice('language', _language, [
                        'zh',
                        'en',
                        'bilingual',
                      ], (v) => _language = v),
                      StarBridgeSwitch.tile(
                        key: const Key('room-public-toggle'),
                        preserveNativeTile: true,
                        label: field('public'),
                        value: _public,
                        onChanged: (v) => setState(() => _public = v),
                      ),
                      StarBridgeSwitch.tile(
                        key: const Key('room-password-toggle'),
                        preserveNativeTile: true,
                        label: t('passwordEnabled'),
                        value: _passwordEnabled,
                        onChanged: (v) => setState(() => _passwordEnabled = v),
                      ),
                      if (_passwordEnabled)
                        StarBridgeFieldFrame(
                          enabled: !_submitting,
                          followNativeError: true,
                          builder: (_, focus) => TextFormField(
                            focusNode: focus,
                            controller: _password,
                            obscureText: true,
                            maxLength: 32,
                            decoration: InputDecoration(
                              labelText: field('password'),
                              errorMaxLines: 2,
                            ),
                            validator: (value) =>
                                _editing &&
                                    widget.initialRoom!.passwordRequired &&
                                    (value?.trim().isEmpty ?? true)
                                ? null
                                : (value?.trim().length ?? 0) < 4
                                ? t('passwordInvalid')
                                : null,
                            contextMenuBuilder: starBridgeTextContextMenu,
                          ),
                        ),
                      if (_editing &&
                          widget.initialRoom!.passwordRequired &&
                          _passwordEnabled)
                        Text(t('keepPasswordHint')),
                      if (_editing) Text(t('resetDurationHint')),
                      const SizedBox(height: 10),
                      StarBridgeSelectFormField<int>(
                        identity: 'room-disband',
                        controlKey: const Key('room-disband'),
                        initialValue: _hours,
                        decoration: InputDecoration(labelText: t('disband')),
                        items: [
                          for (final n in [1, 2, 4, 6, 12, 24])
                            DropdownMenuItem(
                              value: n,
                              child: Text('$n ${t('hours')}'),
                            ),
                        ],
                        onChanged: _submitting
                            ? null
                            : (n) => setState(() => _hours = n!),
                      ),
                      const SizedBox(height: 10),
                      StarBridgeSelectFormField<int>(
                        identity: 'room-recruitment-duration',
                        controlKey: const Key('room-recruitment-duration'),
                        initialValue: _minutes,
                        decoration: InputDecoration(
                          labelText: t('recruitmentDuration'),
                        ),
                        items: [
                          for (final n in [0, 30, 60, 120, 240])
                            DropdownMenuItem(
                              value: n,
                              child: Text(
                                n == 0 ? t('unlimited') : '$n ${t('minutes')}',
                              ),
                            ),
                        ],
                        onChanged: _submitting
                            ? null
                            : (n) => setState(() => _minutes = n!),
                      ),
                      const SizedBox(height: 16),
                      GuideAnchor(
                        id: 'rooms.form.tags',
                        child: Row(
                          children: [
                            Expanded(child: Text(t('tagsRequired'))),
                            StarBridgeActionButton(
                              controlKey: const Key('room-choose-tags'),
                              focusNode: _tagsFocus,
                              onActivate: (source) async {
                                var confirmedSource = source;
                                final result = await showRoomTagPicker(
                                  context,
                                  options: _options,
                                  selected: _tags,
                                  source: source,
                                  onConfirmed: (source) =>
                                      confirmedSource = source,
                                );
                                if (!mounted || result == null) return;
                                setState(() {
                                  _tagSource = confirmedSource;
                                  _tags
                                    ..clear()
                                    ..addAll(result);
                                });
                              },
                              child: Text(tagCopy(context, 'choose')),
                            ),
                          ],
                        ),
                      ),
                      RoomSelectedTags(
                        tags: _options.where((tag) => _tags.contains(tag.id)),
                        changeSource: _tagSource,
                        fallbackFocus: _tagsFocus,
                        onRemove: (id, source) => setState(() {
                          _tagSource = source;
                          _tags.remove(id);
                        }),
                      ),
                    ],
                  ),
                ),
              ),
              feedback: _error == null
                  ? null
                  : Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: RoomFeedback(_error!, sanction: _sanction),
                    ),
            ),
          ),
        ),
        actions: [
          StarBridgeActionButton(
            kind: StarBridgeActionKind.secondary,
            onActivate: _submitting
                ? null
                : (source) => dismissStarBridgeDialog(context, source: source),
            child: Text(t('cancel')),
          ),
          GuideAnchor(
            id: _editing ? 'rooms.form.save' : 'rooms.form.create',
            child: StarBridgeActionButton(
              kind: StarBridgeActionKind.primary,
              onActivate: _submitting || !widget.module.canCommand
                  ? null
                  : _submit,
              child: Text(
                t(
                  _submitting
                      ? 'working'
                      : _editing
                      ? 'save'
                      : 'create',
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _JoinRoomDialog extends StatefulWidget {
  const _JoinRoomDialog({required this.module, this.initialRoom});
  final PartyRoomsModule module;
  final PartyRoom? initialRoom;
  @override
  State<_JoinRoomDialog> createState() => _JoinRoomDialogState();
}

class _JoinRoomDialogState extends State<_JoinRoomDialog> {
  final _code = TextEditingController(), _password = TextEditingController();
  late final int _revision = widget.module.contextRevision;
  late PartyRoom? _room = widget.initialRoom;
  bool _working = false;
  String? _error;
  Sanction? _sanction;
  @override
  void dispose() {
    _code.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit(InteractionSource source) async {
    if (_room == null && _code.text.trim().isEmpty) {
      setState(() {
        _sanction = null;
        _error = 'codeRequired';
      });
      return;
    }
    setState(() {
      _working = true;
      _error = null;
    });
    final result = await widget.module.execute(
      _room == null
          ? RoomCommand(RoomOperation.resolve, {'roomCode': _code.text.trim()})
          : RoomCommand(RoomOperation.join, {
              'roomId': _room!.id,
              'password': _password.text.trim(),
            }),
      expectedRevision: _revision,
    );
    if (!mounted) return;
    if (result.preview != null) {
      setState(() {
        _room = result.preview;
        _working = false;
      });
      return;
    }
    if (result.accepted) {
      dismissStarBridgeDialog(context, source: source);
      return;
    }
    setState(() {
      _working = false;
      _sanction = result.sanction;
      _error = result.error ?? 'rejected';
    });
  }

  @override
  Widget build(BuildContext context) {
    String t(String key) => roomActionText(context, key);
    return PopScope(
      canPop: !_working,
      child: AlertDialog(
        title: Text(t(_room == null ? 'codeJoin' : 'join')),
        content: SizedBox(
          width: 420,
          child: DialogFormWithFeedback(
            form: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_room == null)
                  StarBridgeFieldFrame(
                    enabled: !_working,
                    builder: (_, focus) => TextField(
                      focusNode: focus,
                      controller: _code,
                      maxLength: 32,
                      enabled: !_working,
                      decoration: InputDecoration(labelText: t('code')),
                      contextMenuBuilder: starBridgeTextContextMenu,
                    ),
                  )
                else ...[
                  Text(_room!.title),
                  const SizedBox(height: 12),
                  Text(
                    t(
                      _room!.admissionMode == 'approval'
                          ? 'approvalHint'
                          : 'joinHint',
                    ),
                  ),
                  if (_room!.passwordRequired)
                    StarBridgeFieldFrame(
                      enabled: !_working,
                      builder: (_, focus) => TextField(
                        focusNode: focus,
                        controller: _password,
                        obscureText: true,
                        maxLength: 32,
                        decoration: InputDecoration(
                          labelText: AppStrings.of(context)
                              .text('rooms.password'),
                        ),
                        enabled: !_working,
                        contextMenuBuilder: starBridgeTextContextMenu,
                      ),
                    ),
                ],
              ],
            ),
            feedback: _error == null ? null : RoomFeedback(_error!, sanction: _sanction),
          ),
        ),
        actions: [
          StarBridgeActionButton(
            kind: StarBridgeActionKind.secondary,
            onActivate: _working
                ? null
                : (source) => dismissStarBridgeDialog(context, source: source),
            child: Text(t('cancel')),
          ),
          StarBridgeActionButton(
            kind: StarBridgeActionKind.primary,
            onActivate: _working || !widget.module.canCommand ? null : _submit,
            child: Text(
              t(
                _working
                    ? 'working'
                    : _room == null
                    ? 'resolve'
                    : _room!.admissionMode == 'approval'
                    ? 'apply'
                    : 'join',
              ),
            ),
          ),
        ],
      ),
    );
  }
}
