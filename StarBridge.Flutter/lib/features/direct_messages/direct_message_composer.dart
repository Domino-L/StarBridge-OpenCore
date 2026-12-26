import 'package:flutter/material.dart';

import '../../shared/draft_save_notice.dart';
import 'direct_message_draft_persistence.dart';

import '../../design_system/icons/marketplace_icon.dart';
import '../../design_system/interaction/starbridge_field_frame.dart';
import '../common/user_focus_read_trigger.dart';
import '../../design_system/interaction/starbridge_action_button.dart';

import 'package:flutter/services.dart';

import '../../app/localization/app_strings.dart';
import 'direct_messages_module.dart';
import 'chat_send_shortcuts.dart';
import 'chat_connection_notice.dart';
import 'chat_composer_resize_handle.dart';

class DirectMessageComposer extends StatefulWidget {
  const DirectMessageComposer(
    this.module, {
    this.onSend,
    this.connection,
    this.reply,
    this.onUserFocus,
    super.key,
  });
  final DirectMessagesModule module;
  final VoidCallback? onSend;
  final VoidCallback? onUserFocus;

  /// Todo 60: the "replying to" strip shown above the field.
  final Widget? reply;

  /// B1 status line owner; null keeps the previous composer.
  final ChatConnectionNotice? connection;
  @override
  State<DirectMessageComposer> createState() => _DirectMessageComposerState();
}

class _DirectMessageComposerState extends State<DirectMessageComposer> {
  late final _controller = TextEditingController(text: widget.module.draft);
  final _fieldKey = GlobalKey();

  /// Null until the user drags the handle; then the box keeps that height.
  double? _fieldHeight;

  void _resize(double dy) {
    final current =
        _fieldHeight ?? _fieldKey.currentContext?.size?.height ?? 96;
    setState(() => _fieldHeight = (current - dy).clamp(56.0, 360.0));
  }

  @override
  void didUpdateWidget(covariant DirectMessageComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_controller.text != widget.module.draft) {
      _controller.text = widget.module.draft;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final module = widget.module;
    final onSend = widget.onSend;
    String t(String key) => AppStrings.of(context).text('direct.$key');
    if (!module.supportsSending) return const SizedBox.shrink();
    final sendStatus = module.authorizationExpired
        ? 'expired'
        : module.identityRefused
        ? 'recovering'
        : module.sendStatus == 'identity_unavailable'
        ? null
        : module.sendStatus;
    final height = _fieldHeight;
    return Padding(
      padding: const EdgeInsets.only(top: 1),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Replaces the divider and the 12 px gap above the box.
          ChatComposerResizeHandle(onDrag: _resize),
          DraftSaveNotice(
            module.selected == null ? null : directDraftKey(module.selected!),
          ),
          if (widget.connection case final connection?)
            ChatConnectionStatus(connection),
          if (sendStatus != null)
            Semantics(liveRegion: true, child: Text(t('send.$sendStatus'))),
          if (!module.allowsCompose && !module.busy && module.error == null)
            Text(
              t(
                module.state == 'request_outgoing'
                    ? 'send.request_pending'
                    : 'send.notAllowed',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          const SizedBox(height: 6),
          if (!module.authorizationExpired) ?widget.reply,
          if (module.pendingOrder case final order?
              when !module.authorizationExpired)
            Align(
              alignment: Alignment.centerLeft,
              child: InputChip(
                avatar: const MarketplaceIcon(
                  MarketplaceGlyph.orderReceipt,
                  size: 16,
                ),
                label: Text(order.summary),
                onDeleted: () => module.setOrderContext(null),
              ),
            ),
          SizedBox(
            height: height,
            child: ChatSendShortcuts(
              controller: _controller,
              onSend: () {
                if (module.readyToSend) (onSend ?? module.send)();
              },
              child: StarBridgeFieldFrame(
                key: _fieldKey,
                // A2: typing continues while earlier messages are sending.
                enabled: !module.authorizationExpired,
                error: module.draft.trim().length > 1000,
                builder: (_, focus) => UserFocusReadTrigger(
                  focus: focus,
                  onUserFocus: widget.onUserFocus ??
                      UserFocusReadScope.maybeOf(context),
                  child: TextFormField(
                    focusNode: focus,
                    key: ValueKey(
                      '${module.selected?.ref}:${module.draftRevision}',
                    ),
                    controller: _controller,
                    readOnly: module.authorizationExpired,
                    minLines: height == null ? 3 : null,
                    maxLines: height == null ? 4 : null,
                    expands: height != null,
                    textAlignVertical: TextAlignVertical.top,
                    maxLength: 1000,
                    // Count UTF-16 code units, matching the existing .NET contract.
                    maxLengthEnforcement: MaxLengthEnforcement.none,
                    onChanged: module.editDraft,
                    decoration: InputDecoration(
                      hintText: t('send.input'),
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      counterText: '${module.draft.length}/1000',
                      errorText: module.draft.trim().length > 1000
                          ? t('send.tooLong')
                          : null,
                    ),
                    contextMenuBuilder: starBridgeTextContextMenu,
                  ),
                ),
              ),
            ),
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  t('send.shortcut'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              StarBridgeActionButton(
                kind: StarBridgeActionKind.primary,
                onActivate: module.readyToSend
                    ? (_) => (onSend ?? module.send)()
                    : null,
                child: Text(t('send.action')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
