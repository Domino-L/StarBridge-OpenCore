import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../direct_messages/communication_time_formatter.dart';
import 'bridge_social_spaces.dart';
import 'social_space_controls.dart';
import 'social_spaces_controller.dart';

abstract interface class SpaceDecisionDialog {
  bool get busy;
  int get revision;

  Future<void> run(
    Future<void> Function(bool Function()) perform, {
    bool close = true,
    RoomAdmission? admission,
    String? success,
  });
}

Widget buildSpaceInvitations(
  SocialSpacesController model,
  SpaceDecisionDialog dialog,
) => SpaceRecordList<SocialSpaceInvitation>(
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
        admission: accept && invite.ref.kind == SocialSpaceKind.party
            ? RoomAdmission.acceptInvitation
            : null,
        success: accept ? 'joined' : 'declined',
      ),
    ),
  ),
);

Widget buildSpaceApplications(
  SocialSpacesController model,
  SocialSpace room,
  SpaceDecisionDialog dialog,
) => SpaceRecordList<SocialSpaceRequest>(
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
        admission: accept ? RoomAdmission.approveApplication : null,
        success: accept ? 'approved' : 'declined',
      ),
    ),
  ),
);

SocialSpaceRequest _acceptedRequest(Object? body, bool accept) {
  final request = SocialSpaceRequest.fromJson(body as Map);
  // Core may return an authoritative non-pending decision (e.g. expired).
  if (request.state != (accept ? 'ACCEPTED' : 'REJECTED')) {
    throw const FormatException();
  }
  return request;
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

class SpaceRecordList<T> extends StatefulWidget {
  const SpaceRecordList({
    required this.read,
    required this.item,
    this.failure,
    super.key,
  });

  final Future<SocialPage<T>> Function(int?) read;
  final Widget Function(BuildContext, T) item;
  final String Function(Object)? failure;

  @override
  State<SpaceRecordList<T>> createState() => _RecordListState<T>();
}

class _RecordListState<T> extends State<SpaceRecordList<T>> {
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
