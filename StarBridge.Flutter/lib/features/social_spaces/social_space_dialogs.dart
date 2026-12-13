import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_text_context_menu.dart';
import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../direct_messages/communication_time_formatter.dart';
import 'bridge_social_spaces.dart';
import 'social_space_controls.dart';
import 'social_spaces_controller.dart';

Future<void> showSpaceSettings(
  BuildContext context,
  SocialSpacesController model, {
  SocialSpace? existing,
}) => _show(
  context,
  model,
  existing == null ? 'create' : 'settings',
  inRoom: existing != null,
  builder: (dialog) => _SettingsForm(dialog: dialog, existing: existing),
);

Future<void> showSpaceApplication(
  BuildContext context,
  SocialSpacesController model,
) => _show(
  context,
  model,
  'apply',
  builder: (dialog) => _ApplyForm(dialog: dialog),
);

Future<void> showSpaceInvitations(
  BuildContext context,
  SocialSpacesController model,
) => _show(
  context,
  model,
  'invitations',
  builder: (dialog) => _RecordList<SocialSpaceInvitation>(
    key: ValueKey(dialog.revision),
    read: model.bridge.invitationsOf(model.kind),
    item: (context, invite) => ListTile(
      title: Text(invite.name),
      subtitle: Text(spaceText(context, invite.ref.kind.label)),
      trailing: _DecisionButtons(
        enabled: !dialog.busy,
        decide: (accept) => dialog.run(
          (current) async {
            await model.bridge.write(
              'decideInvitation',
              (body) => _acceptedRequest(body, accept),
              ref: invite.ref,
              fields: {
                'requestId': invite.request.id,
                'decision': accept ? 'ACCEPT' : 'REJECT',
              },
            );
            if (!accept || !current()) return;
            if (model.kind != invite.ref.kind) {
              model.switchKind(invite.ref.kind);
            }
            unawaited(model.refreshList());
            try {
              final room = await model.bridge.read(
                'get',
                (body) => SocialSpace.fromJson(body as Map),
                ref: invite.ref,
              );
              if (current()) model.showSpace(room);
            } on Object {
              // Admission is already confirmed. The membership list can be
              // refreshed later even if the newly joined room cannot open yet.
            }
          },
          close: accept,
          success: accept ? 'joined' : 'declined',
        ),
      ),
    ),
  ),
);

Future<void> showSpaceCandidates(
  BuildContext context,
  SocialSpacesController model,
) {
  final room = model.selected;
  if (room == null || !model.isOwner) return Future.value();
  return _show(
    context,
    model,
    'invite',
    inRoom: true,
    builder: (dialog) => _RecordList<SocialSpaceCandidate>(
      key: ValueKey(dialog.revision),
      read: (after) async {
        final page = await model.bridge.candidates(room.ref, after);
        return (
          items: [
            for (final candidate in page.items)
              if ((candidate.name.isNotEmpty || candidate.handle.isNotEmpty) &&
                  !candidate.alreadyMember &&
                  candidate.candidateRef != null)
                candidate,
          ],
          next: page.next,
        );
      },
      failure: (error) =>
          ['authorize', 'forbidden'].contains(socialSpaceError(error))
          ? 'authorizeFriends'
          : socialSpaceError(error),
      item: (context, friend) => ListTile(
        title: Text(friend.name.isEmpty ? friend.handle : friend.name),
        subtitle:
            friend.name.isEmpty ||
                friend.handle.isEmpty ||
                friend.handle == friend.name
            ? null
            : Text(friend.handle),
        trailing: SpaceAction(
          id: 'sendInvite',
          action: dialog.busy
              ? null
              : () => dialog.run((_) async {
                  await model.bridge.write(
                    'invite',
                    (body) => SocialSpaceRequest.fromJson(body as Map),
                    ref: room.ref,
                    fields: {'candidateRef': friend.candidateRef!},
                  );
                }, success: 'invited'),
        ),
      ),
    ),
  );
}

Future<void> showSpaceApplications(
  BuildContext context,
  SocialSpacesController model,
) {
  final room = model.selected;
  if (room == null || !model.isOwner) return Future.value();
  return _show(
    context,
    model,
    'applications',
    inRoom: true,
    builder: (dialog) => _RecordList<SocialSpaceRequest>(
      key: ValueKey(dialog.revision),
      read: (after) => model.bridge.applications(room.ref, after),
      item: (context, request) => ListTile(
        title: Text(spaceText(context, 'applicant')),
        subtitle: request.createdAt == null
            ? null
            : Text(
                communicationTime(
                  request.createdAt,
                  AppStrings.of(context).locale,
                ),
              ),
        trailing: _DecisionButtons(
          enabled: !dialog.busy,
          decide: (accept) => dialog.run(
            (current) async {
              await model.bridge.write(
                'decideApplication',
                (body) => _acceptedRequest(body, accept),
                ref: room.ref,
                fields: {
                  'requestId': request.id,
                  'decision': accept ? 'ACCEPT' : 'REJECT',
                },
              );
              if (current()) unawaited(model.refreshMembers());
            },
            close: false,
            success: accept ? 'approved' : 'declined',
          ),
        ),
      ),
    ),
  );
}

SocialSpaceRequest _acceptedRequest(Object? body, bool accept) {
  final request = SocialSpaceRequest.fromJson(body as Map);
  // Core may return an authoritative non-pending decision (e.g. expired).
  if (request.state != (accept ? 'ACCEPTED' : 'REJECTED')) {
    throw const FormatException();
  }
  return request;
}

Future<void> showSpaceMembers(
  BuildContext context,
  SocialSpacesController model,
) {
  final room = model.selected;
  if (room == null) return Future.value();
  return _show(
    context,
    model,
    'members',
    inRoom: true,
    builder: (dialog) => _RecordList<SocialSpaceMember>(
      key: ValueKey(dialog.revision),
      read: (_) async =>
          (items: await model.bridge.members(room.ref), next: null),
      item: (context, member) {
        final self = member.isSelf;
        final manageRef = member.manageRef;
        final label = self
            ? spaceText(context, 'you')
            : member.name ?? spaceText(context, 'member');
        final info = [
          if (member.isOwner) spaceText(context, 'owner'),
          if (member.online) spaceText(context, 'inRoom'),
        ].join(' · ');
        return ListTile(
          leading: SpaceMemberAvatar(member: member, name: label),
          title: spaceMemberName(member, label),
          subtitle: info.isEmpty ? null : Text(info),
          trailing: PopupMenuButton<String>(
            enabled: !dialog.busy,
            tooltip: spaceText(context, 'manageMember'),
            onSelected: (operation) async {
              if (manageRef == null ||
                  SpaceClientOnlyScope.blocks(context, operation)) {
                return;
              }
              final confirmed = await _confirm(context, operation, label);
              if (!confirmed || !context.mounted) return;
              await dialog.run((current) async {
                await model.bridge.write(
                  operation,
                  _true,
                  ref: room.ref,
                  fields: {
                    'manageRef': manageRef,
                    'membershipVersion': member.version,
                  },
                );
                if (!current()) return;
                if (operation == 'transfer') {
                  final updated = await model.bridge.read(
                    'get',
                    (value) => SocialSpace.fromJson(value as Map),
                    ref: room.ref,
                  );
                  if (current()) model.updateSpace(updated);
                }
                if (current()) unawaited(model.refreshMembers());
              }, close: false);
            },
            itemBuilder: (context) => ['remove', 'transfer'].map((operation) {
              final clientOnly = SpaceClientOnlyScope.blocks(
                context,
                operation,
              );
              final label = manageRef == null && !clientOnly
                  ? '${spaceText(context, operation)} · ${spaceText(context, 'error.forbidden')}'
                  : SpaceClientOnlyScope.label(context, operation);
              return PopupMenuItem(
                value: operation,
                enabled: manageRef != null && !clientOnly,
                child: Text(label),
              );
            }).toList(),
          ),
        );
      },
    ),
  );
}

Future<bool> _confirm(
  BuildContext context,
  String operation,
  String who,
) async =>
    await showStarBridgeDialog<bool>(
      context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text(spaceText(context, operation)),
        content: Text(
          spaceText(context, '$operation.confirm').replaceFirst('{name}', who),
        ),
        actions: [
          SpaceAction(
            id: 'cancel',
            action: () => Navigator.pop(context, false),
          ),
          SpaceAction(
            id: 'confirm',
            primary: true,
            action: () => Navigator.pop(context, true),
          ),
        ],
      ),
    ) ??
    false;

Future<void> showSpaceLifecycle(
  BuildContext context,
  SocialSpacesController model,
  String operation,
) {
  final room = model.selected;
  if (room == null) return Future.value();
  final key = operation == 'close' ? 'closeSpace' : 'leave';
  return _show(
    context,
    model,
    key,
    inRoom: true,
    builder: (dialog) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(spaceText(context, '$key.confirm')),
        const SizedBox(height: 8),
        SpaceAction(
          id: 'confirm',
          primary: true,
          action: dialog.busy
              ? null
              : () => dialog.run((current) async {
                  await model.bridge.write(operation, _true, ref: room.ref);
                  if (current()) model.unselect();
                }),
        ),
      ],
    ),
  );
}

bool _true(Object? value) =>
    value == true ? true : throw const FormatException();

Future<void> _show(
  BuildContext context,
  SocialSpacesController model,
  String title, {
  required Widget Function(_SpaceDialogState) builder,
  bool inRoom = false,
}) => showStarBridgeDialog<void>(
  context,
  barrierDismissible: false,
  builder: (_) => _SpaceDialog(
    title: title,
    model: model,
    inRoom: inRoom,
    builder: builder,
  ),
);

class _SpaceDialog extends StatefulWidget {
  const _SpaceDialog({
    required this.title,
    required this.model,
    required this.inRoom,
    required this.builder,
  });

  final String title;
  final SocialSpacesController model;
  final bool inRoom;
  final Widget Function(_SpaceDialogState) builder;

  @override
  State<_SpaceDialog> createState() => _SpaceDialogState();
}

class _SpaceDialogState extends State<_SpaceDialog> {
  late final _scope = widget.model.scope;
  late final _selection = widget.inRoom ? widget.model.selectionScope : null;
  bool busy = false;
  int revision = 0;
  String? error;
  String? feedback;

  bool _current() =>
      mounted && widget.model.knowsScope(_scope, selection: _selection);

  Future<void> run(
    Future<void> Function(bool Function()) perform, {
    bool close = true,
    String? success,
  }) async {
    if (busy || !_current()) return;
    setState(() {
      busy = true;
      error = feedback = null;
    });
    try {
      await perform(_current);
      if (!mounted) return;
      if (close && widget.model.knowsScope(_scope)) {
        Navigator.pop(context);
        if (success != null) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(spaceText(context, success))));
        }
      } else if (_current()) {
        setState(() {
          revision++;
          feedback = success;
        });
      }
    } on Object catch (failure) {
      if (_current()) {
        setState(() => error = socialSpaceError(failure, write: true));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.model,
    builder: (context, _) => AlertDialog(
      title: Text(spaceText(context, widget.title)),
      content: SizedBox(
        width: 500,
        child: !_current()
            ? const SpaceNotice('unavailable')
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (busy) const LinearProgressIndicator(),
                  if (error case final result?) SpaceNotice(result),
                  if (feedback case final result?)
                    Text(spaceText(context, result)),
                  Flexible(child: widget.builder(this)),
                ],
              ),
      ),
      actions: [
        SpaceAction(
          id: 'done',
          action: busy && _current() ? null : () => Navigator.pop(context),
        ),
      ],
    ),
  );
}

class _DecisionButtons extends StatelessWidget {
  const _DecisionButtons({required this.enabled, required this.decide});

  final bool enabled;
  final ValueChanged<bool> decide;

  @override
  Widget build(BuildContext context) => Wrap(
    children: [
      SpaceAction(id: 'reject', action: enabled ? () => decide(false) : null),
      SpaceAction(
        id: 'accept',
        primary: true,
        action: enabled ? () => decide(true) : null,
      ),
    ],
  );
}

class _RecordList<T> extends StatefulWidget {
  const _RecordList({
    required this.read,
    required this.item,
    this.failure,
    super.key,
  });

  final Future<SocialPage<T>> Function(int?) read;
  final Widget Function(BuildContext, T) item;
  final String Function(Object)? failure;

  @override
  State<_RecordList<T>> createState() => _RecordListState<T>();
}

class _RecordListState<T> extends State<_RecordList<T>> {
  final List<T> _items = [];
  bool _busy = true;
  int? _next;
  String? _failure;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  Future<void> _read([int? after]) async {
    try {
      final result = await widget.read(after);
      if (!mounted) return;
      setState(() {
        if (after == null) _items.clear();
        _items.addAll(result.items);
        _next = result.next;
        _failure = null;
      });
    } on Object catch (error) {
      if (mounted) {
        setState(
          () =>
              _failure = widget.failure?.call(error) ?? socialSpaceError(error),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _request([int? after]) {
    setState(() => _busy = true);
    unawaited(_read(after));
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 320,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_busy) const LinearProgressIndicator(),
        if (_failure case final error?) SpaceNotice(error),
        Expanded(
          child: _items.isEmpty
              ? Center(
                  child: Text(
                    spaceText(
                      context,
                      _busy
                          ? 'loading'
                          : (_failure == null ? 'nothing' : 'noList'),
                    ),
                  ),
                )
              : ListView.builder(
                  itemCount: _items.length,
                  itemBuilder: (context, index) =>
                      widget.item(context, _items[index]),
                ),
        ),
        if (_failure != null)
          SpaceAction(id: 'refresh', action: _busy ? null : () => _request())
        else if (_next case final after?)
          SpaceAction(id: 'more', action: _busy ? null : () => _request(after)),
      ],
    ),
  );
}

class _SettingsForm extends StatefulWidget {
  const _SettingsForm({required this.dialog, required this.existing});

  final _SpaceDialogState dialog;
  final SocialSpace? existing;

  @override
  State<_SettingsForm> createState() => _SettingsFormState();
}

class _SettingsFormState extends State<_SettingsForm> {
  late final _kind =
      widget.existing?.ref.kind ?? widget.dialog.widget.model.kind;
  late final _name = TextEditingController(text: widget.existing?.name);
  late final _description = TextEditingController(
    text: widget.existing?.description,
  );
  late final _capacity = TextEditingController(
    text:
        (widget.existing?.capacity ?? (_kind == SocialSpaceKind.party ? 8 : 20))
            .toString(),
  );
  final _form = GlobalKey<FormState>();
  late String _join = widget.existing?.joinMode ?? 'INVITE_ONLY';
  late int _ttl = widget.existing == null ? 4 : 0;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _capacity.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final dialog = widget.dialog;
    final model = dialog.widget.model;
    final existing = widget.existing;
    await dialog.run((current) async {
      final room = await model.bridge.write(
        existing == null ? 'create' : 'update',
        (body) => SocialSpace.fromJson(body as Map),
        kind: _kind,
        ref: existing?.ref,
        fields: {
          'name': _name.text.trim(),
          'description': _description.text.trim(),
          'capacity': int.parse(_capacity.text.trim()),
          'joinMode': _join,
          if (_kind == SocialSpaceKind.party && _ttl > 0) 'ttlHours': _ttl,
        },
      );
      if (!current()) return;
      if (existing == null) {
        model.showSpace(room);
        unawaited(model.refreshList());
      } else {
        model.updateSpace(room);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final busy = widget.dialog.busy;
    return Form(
      key: _form,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              contextMenuBuilder: starBridgeTextContextMenu,
              key: const Key('social-spaces-name'),
              controller: _name,
              maxLength: 64,
              enabled: !busy,
              decoration: InputDecoration(
                labelText: spaceText(context, 'name'),
              ),
              validator: (value) =>
                  value == null ||
                      value.trim().isEmpty ||
                      value.trim().length > 64
                  ? spaceText(context, 'nameRequired')
                  : null,
            ),
            TextFormField(
              contextMenuBuilder: starBridgeTextContextMenu,
              controller: _description,
              maxLength: 512,
              maxLines: 2,
              enabled: !busy,
              decoration: InputDecoration(
                labelText: spaceText(context, 'description'),
              ),
              validator: (value) => (value?.trim().length ?? 0) > 512
                  ? spaceText(context, 'error.rejected')
                  : null,
            ),
            TextFormField(
              contextMenuBuilder: starBridgeTextContextMenu,
              controller: _capacity,
              enabled: !busy,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: spaceText(context, 'capacity'),
              ),
              validator: (value) {
                final n = int.tryParse(value?.trim() ?? '');
                return n == null || n < 2 || n > _kind.maxCapacity
                    ? spaceText(
                        context,
                        'capacityRange',
                      ).replaceFirst('{max}', _kind.maxCapacity.toString())
                    : null;
              },
            ),
            if (_kind == SocialSpaceKind.party) ...[
              DropdownButtonFormField<String>(
                initialValue: _join,
                decoration: InputDecoration(
                  labelText: spaceText(context, 'joinMode'),
                ),
                onChanged: busy
                    ? null
                    : (value) => setState(() => _join = value!),
                items: [
                  DropdownMenuItem(
                    value: 'INVITE_ONLY',
                    child: Text(spaceText(context, 'inviteOnly')),
                  ),
                  DropdownMenuItem(
                    value: 'APPROVAL',
                    child: Text(spaceText(context, 'approval')),
                  ),
                ],
              ),
              DropdownButtonFormField<int>(
                initialValue: _ttl,
                decoration: InputDecoration(
                  labelText: spaceText(context, 'ttl'),
                ),
                onChanged: busy
                    ? null
                    : (value) => setState(() => _ttl = value!),
                items: [
                  if (widget.existing != null)
                    DropdownMenuItem(
                      value: 0,
                      child: Text(spaceText(context, 'ttlKeep')),
                    ),
                  for (final hours in [1, 2, 4, 6, 12, 24])
                    DropdownMenuItem(
                      value: hours,
                      child: Text(
                        spaceText(
                          context,
                          'hours',
                        ).replaceFirst('{n}', hours.toString()),
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            SpaceAction(id: 'save', primary: true, action: busy ? null : _save),
          ],
        ),
      ),
    );
  }
}

class _ApplyForm extends StatefulWidget {
  const _ApplyForm({required this.dialog});
  final _SpaceDialogState dialog;

  @override
  State<_ApplyForm> createState() => _ApplyFormState();
}

class _ApplyFormState extends State<_ApplyForm> {
  final _code = TextEditingController();
  final _form = GlobalKey<FormState>();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _apply() async {
    if (!_form.currentState!.validate()) return;
    final dialog = widget.dialog;
    await dialog.run((_) async {
      await dialog.widget.model.bridge.write(
        'apply',
        (body) => SocialSpaceRequest.fromJson(body as Map),
        ref: (kind: SocialSpaceKind.party, key: _code.text.trim()),
      );
    }, success: 'applied');
  }

  @override
  Widget build(BuildContext context) => Form(
    key: _form,
    child: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(spaceText(context, 'applyHint')),
          TextFormField(
            contextMenuBuilder: starBridgeTextContextMenu,
            controller: _code,
            enabled: !widget.dialog.busy,
            decoration: InputDecoration(labelText: spaceText(context, 'code')),
            validator: (value) =>
                RegExp(r'^[a-f0-9]{32}$').hasMatch(value?.trim() ?? '')
                ? null
                : spaceText(context, 'codeInvalid'),
          ),
          const SizedBox(height: 8),
          SpaceAction(
            id: 'submit',
            primary: true,
            action: widget.dialog.busy ? null : _apply,
          ),
        ],
      ),
    ),
  );
}
