import 'menu_overlay_text.dart';
import 'menu_chat_bubble_feed.dart';
import '../localization/app_strings.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../features/direct_messages/direct_messages_module.dart';
import '../../platform/window/menu_preview_window_port.dart';
import '../../platform/window/menu_read_feedback.dart';
import '../../platform/window/menu_profile_navigation.dart';
import '../../platform/window/menu_notice.dart';
import '../../platform/window/menu_avatar_presentation.dart';
import 'menu_message_drafts.dart';
import 'menu_organization_avatars.dart';
import 'menu_comms_invitations.dart';
import 'menu_chat_archive.dart';
import 'menu_account_avatar.dart';
import 'menu_conversation_snapshot.dart';
import 'menu_comms_identity.dart';
import '../../features/account/account_models.dart';
import 'menu_comms_state.dart';
import 'menu_comms_attachment.dart';
import 'menu_comms_identity_state.dart';
import 'menu_comms_queued_send.dart';
import 'menu_comms_read_actions.dart';

/// Visible communication lease: account-scoped refs remain in the primary engine.
final class MenuCommsSession
    with
        MenuCommsState,
        MenuCommsIdentityState,
        MenuCommsQueuedSend,
        MenuCommsReadActions
    implements
        MenuCommsReadLease,
        MenuAvatarPresentation,
        MenuConversationVisibility,
        MenuCommsComposeLease,
        MenuProfileTargets,
        MenuChatOpener {
  MenuCommsSession(
    this.port,
    this._sendView, {
    this.bubbles,
    this.archive,
    this.mayPublishReceipt,
    this.locale,
    this.ownAvatar,
    this.identityChanges,
    this.account,
    MenuCommsInvitations Function(void Function(Map<String, Object?>))?
    invitations,
  }) {
    _invitations = invitations?.call((view) {
      _invitationView = view;
      emit(currentView);
    });
    _subscription = directMessageInvalidations(port).listen(onInvalidation);
    identityChanges?.addListener(_identityChanged);
  }

  final Locale Function()? locale;
  @override
  final DirectMessagesPort port;
  @override
  final MenuChatArchive? archive;
  final String? Function()? ownAvatar;
  final Listenable? identityChanges;
  @override
  final AccountProjection Function()? account;
  // Display-only updates must not invalidate command refs or clear drafts.
  void _identityChanged() => followAccount();
  @override
  late final ownPhoto = MenuAccountAvatar(() {
    if (shown) emit(currentView);
  });
  MenuCommsInvitations? _invitations;
  Map<String, Object?>? _invitationView;
  final _attachmentCodes = <String, String>{};
  int _attachmentSerial = 0;
  final void Function(Map<String, Object?>) _sendView;
  final MenuChatBubbleFeed? bubbles;
  void _publish(Map<String, Object?> view) {
    final display = resolveMenuOverlayValue(
      _avatars.enabled ? view : withoutMenuAvatars(view),
      AppStrings.resolve(locale?.call() ?? const Locale('zh', 'CN')),
    ) as Map<String, Object?>;
    final feed = bubbles;
    if (feed == null) return _sendView(display);
    final partner = shown && !identityRefused && view['messages'] is List
        ? selectedRow?.ref
        : null;
    feed.publish(display, partner, _sendView);
  }
  @override
  set showAvatars(bool value) {
    if (isDisposed || _avatars.enabled == value) return;
    _avatars.enabled = value;
    ownPhoto.enabled = value;
    _portraits.clear();
    if (shown) emit(currentView);
  }
  late final StreamSubscription<void> _subscription;
  Timer? _timer;
  bool _silentRead = false;
  int _readSerial = 0;
  int _serial = 0, _before = 0, _oldest = 0;
  bool _directoryNeeded = true;
  bool _hasOlder = false;
  String? _selectedKey;
  @override
  String? get visibleConversationKey =>
      !isDisposed &&
          shown &&
          _before == 0 &&
          currentView['state'] == 'ready' &&
          currentView['pageKey'] == '$_selectedKey/0'
      ? selectedRow?.conversationKey
      : null;
  final _avatars = MenuOrganizationAvatars();
  final _portraits = <String, String?>{};
  @override
  String historyIdentity(Conversation row) => row.conversationKey ?? row.ref;
  bool _sending = false;
  int _receiptSerial = 0;
  @override
  final bool Function()? mayPublishReceipt;
  (String, int)? _focusRead;
  bool _transportUnavailable = false;
  bool _loadedLatest = false;
  @override
  void openChat(MenuChatTarget? target) {
    if (isDisposed || !shown || _sending) return;
    if (target == null || target.reference.isEmpty) {
      clearView();
      emit({'state': 'restricted', 'reason': 'notFound'});
      return;
    }
    clearView(keepDirectory: true);
    final existing = targets.entries
        .where(
          (e) =>
              e.value.ref == target.reference ||
              (target.stableKey != null &&
                  e.value.conversationKey == target.stableKey),
        )
        .firstOrNull;
    selectedRow = Conversation(
      target.reference,
      target.name,
      existing?.value.preview ?? '',
      existing?.value.time ?? DateTime.now(),
      existing?.value.unread ?? 0,
      existing?.value.state ?? 'none',
      avatar: target.avatar ?? existing?.value.avatar,
      conversationKey: target.stableKey,
      gameId: target.gameId ?? '',
      presence: target.presence,
      lastOnlineDays: target.lastOnlineDays,
    );
    _selectedKey = existing?.key ?? 'c${++_serial}';
    targets[_selectedKey!] = selectedRow!;
    unawaited(readNow());
  }
  bool get _supportsSending =>
      port is DirectMessageSender &&
      (port as DirectMessageSender).supportsSending;
  @override
  bool get permissionFresh =>
      permissionAt != null &&
      DateTime.now().difference(permissionAt!) < const Duration(seconds: 30);
  // Stable identity survives renewed refs; older hosts retain drafts only while refs remain valid.
  @override
  MenuMessageDraft? draftFor(Conversation target) => drafts.forTarget(
    target.conversationKey == null
        ? 'ref:${target.ref}'
        : 'conversation:${target.conversationKey}',
  );
  @override
  void emit(Map<String, Object?> view) {
    currentView = view;
    if (isDisposed) return;
    final selected = selectedRow;
    final draft = selected == null ? null : draftFor(selected);
    _publish({
      ...view,
      // R1 P2 b: only kept content carries the identity reason.
      if (identityRefused && view['state'] == 'ready')
        'reason': menuRestrictedView('identity_unavailable', account?.call())['reason'],
      // Always override cached/spread decoration with the current read fact.
      'readFeedback': reading && !_silentRead ? readFeedback?.wire : null,
      if (view['state'] == 'ready') ...{
        'ownAvatar': ownPhoto.read(ownAvatar?.call()),
        'refreshing': reading && !_silentRead,
        'invitation': _invitations?.opened == true ? _invitationView : null,
        'inviteAvailable': !identityRefused && _invitations?.supportsSend == true,
        if (identityRefused) 'receipts': <String, String>{},
        if (!identityRefused && _focusRead != null &&
            (permissionAt != null || _transportUnavailable))
          'focusRead': _focusRead!.$1,
        'archiveAvailable': archive != null,
        'busy': _sending,
        'rows': menuConversationRows(targets, _portraits),
      },
      if (view['state'] == 'ready' && readStatus.isNotEmpty)
        'readStatus': readStatus,
      if (view['state'] == 'ready' && selected != null && _supportsSending) ...{
        'compose': true,
        'canSend': !_sending && (queueingSend || (canSend && permissionFresh)),
        'draft': draft?.text ?? '',
        'draftRevision': draft?.revision ?? 0,
        'delivery': draft?.status ?? 'limit',
        'locked': authorizationExpired || draft == null || draft.locked,
      },
    });
  }
  @override
  void compose(String action, String key, String text, int revision) {
    if (isDisposed ||
        !shown ||
        authorizationExpired ||
        key != _selectedKey ||
        selectedRow == null ||
        !_supportsSending) {
      return;
    }
    final draft = draftFor(selectedRow!);
    if (draft == null) return;
    if (action == 'check') {
      if (!_sending && !reading) {
        _before = 0;
        unawaited(readNow());
      }
      return;
    }
    if (!const {'edit', 'send'}.contains(action) ||
        !draft.edit(text, revision)) {
      return;
    }
    if (action == 'send' && queueingSend && !_sending) {
      draft.queue(republishIfVisible);
      emit(currentView);
    } else if (action == 'send' &&
        currentView['state'] == 'ready' &&
        !_sending &&
        canSend &&
        permissionFresh &&
        draft.text.trim().isNotEmpty) {
      unawaited(sendDraft(selectedRow!, draft, identityEpoch));
    } else {
      emit(currentView);
      if (action == 'send' && !permissionFresh) unawaited(readNow());
    }
  }
  @override
  Future<void> sendDraft(
    Conversation target,
    MenuMessageDraft draft,
    int identity,
  ) async {
    if (reading) _cancel();
    _sending = true;
    final task = draft.send(port as DirectMessageSender, target.ref);
    emit(currentView);
    await task;
    if (isDisposed) return;
    _sending = false;
    if (identity != identityEpoch) {
      if (shown) unawaited(readNow());
      return;
    }
    if (selectedRow?.ref == target.ref && shown) {
      _before = 0;
      canSend = false; // Revalidate current permission after every attempt.
      emit(currentView);
    }
    if (shown) unawaited(readNow());
  }
  @override
  MenuProfileTarget? profileTarget(String key) {
    if (key == 'self' && shown && !isDisposed && selectedRow != null) {
      final identity = identityEpoch;
      return MenuProfileTarget(
        source: 'self',
        reference: '',
        query: '',
        avatar: ownPhoto.read(ownAvatar?.call()),
        isCurrent: () => shown && !isDisposed && identity == identityEpoch,
        isAccountCurrent: () => !isDisposed && identity == identityEpoch,
      );
    }
    final row = _selectedKey == key ? selectedRow : targets[key];
    if (!shown || isDisposed || row == null) return null;
    final epoch = readEpoch;
    final identity = identityEpoch;
    return MenuProfileTarget(
      source: 'conversation',
      reference: row.ref,
      query: row.gameId,
      avatar: menuInlineAvatar(row.avatar),
      isAccountCurrent: () => !isDisposed && identity == identityEpoch,
      isCurrent: () =>
          isCurrentRead(epoch) &&
          ((_selectedKey == key && selectedRow?.ref == row.ref) ||
              targets[key]?.ref == row.ref),
    );
  }
  @override
  void show(bool visible) {
    if (isDisposed || visible == shown) return;
    shown = visible;
    _timer?.cancel();
    _timer = null;
    clearView();
    if (visible) {
      unawaited(readNow());
      _timer = Timer.periodic(
        const Duration(seconds: 3),
        (_) => unawaited(readNow(silent: true)),
      );
    }
  }
  void _cancel() {
    readFeedback = null;
    supplementing = false;
    receipting = false;
    readEpoch++;
    reading = false;
    port.cancel();
  }
  @override
  void clearView({bool keepDirectory = false}) {
    _invitations?.closeFlow();
    _invitationView = null;
    _attachmentCodes.clear();
    _cancel();
    _focusRead = null;
    receipts.clear();
    readRef = null;
    readThrough = 0;
    readStatus = '';
    canSend = false;
    permissionAt = null;
    if (!keepDirectory) {
      targets = {};
      _portraits.clear();
      _avatars.clear();
      _directoryNeeded = true;
    }
    selectedRow = null;
    _selectedKey = null;
    _before = _oldest = 0;
    _hasOlder = false;
    emit({'state': shown ? 'loading' : 'idle'});
  }
  @override
  void act(String action, String key) {
    if (isDisposed || !shown || _sending) return;
    if (authorizationExpired && !const {'select', 'back'}.contains(action)) {
      return;
    }
    if (action == 'clearLocal' && archive != null && selectedRow != null) {
      unawaited(clearLocal(selectedRow!, readEpoch));
      return;
    }
    final invitations = _invitations;
    if (invitations != null) {
      if (action == 'inviteAction') {
        invitations.act(key, '');
        return;
      }
      if (action == 'inviteClose') {
        invitations.closeFlow();
        _invitationView = null;
        emit(currentView);
        return;
      }
      if (action == 'inviteRecords') {
        invitations.openRecords();
        return;
      }
      if (action == 'attachment') {
        final code = _attachmentCodes[key];
        if (code != null && permissionFresh) invitations.openAttachment(code);
        return;
      }
      if (action == 'inviteSend') {
        final target = selectedRow, identity = identityEpoch;
        if (target != null) {
          invitations.openSend(
            target,
            () =>
                !isDisposed &&
                shown &&
                identity == identityEpoch &&
                selectedRow?.ref == target.ref &&
                canSend &&
                permissionFresh &&
                !_sending,
          );
        }
        return;
      }
    }
    if (action == 'read') {
      final focused = key == _focusRead?.$1;
      final through = focused ? _focusRead?.$2 : receipts[key];
      final target = selectedRow;
      if (through == null ||
          target == null ||
          identityRefused ||
          (permissionAt == null && !_transportUnavailable) ||
          _invitations?.opened == true) {
        return;
      }
      final row = targets[_selectedKey];
      if (focused && (row == null || row.unread == 0)) return;
      final local = focused && _loadedLatest;
      if (_transportUnavailable || mayPublishReceipt?.call() == false) {
        if (local) clearDisplayedUnread(target.ref);
        return;
      }
      if (!permissionFresh) return;
      // A visible receipt beats directory supplementation; cancel first (no concurrent bridge operations).
      if (supplementing) _cancel();
      queueReceipt(target.ref, through, local: local);
      return;
    }
    if (action == 'select') {
      final target = targets[key];
      if (target == null || _selectedKey == key) return;
      invitations?.closeFlow();
      _invitationView = null;
      _cancel();
      selectedRow = target;
      _selectedKey = key;
      _before = 0;
      receipts.clear();
      readStatus = '';
    } else if (action == 'back') {
      clearView();
    } else if (action == 'retry') {
      _cancel();
    } else if (action == 'older' &&
        !reading &&
        selectedRow != null &&
        _hasOlder &&
        _oldest > 0) {
      _cancel();
      _before = _oldest;
    } else if (action == 'latest' && !reading && selectedRow != null) {
      _cancel();
      _before = 0;
    } else {
      return;
    }
    canSend = false;
    permissionAt = null;
    final selected = selectedRow;
    final cached = selected == null
        ? null
        : historyPages[(historyIdentity(selected), _before)];
    // A retry can retain the same displayed page, never its send permission.
    if (action != 'retry' || cached == null || identityRefused) _focusRead = null;
    _transportUnavailable = false;
    receipts.clear();
    emit(
      cached == null
          ? (targets.isEmpty
                ? {'state': 'loading'}
                : {
                    'state': 'ready',
                    'notice': selected == null
                        ? ''
                        : MenuOverlayText('menu.overlay.comms.reading'),
                  })
          : {
              ...cached,
              'profileKey': _selectedKey,
              'pageKey': '$_selectedKey/$_before',
              'notice': '',
            },
    );
    unawaited(readNow(silent: action == 'select' && cached != null));
  }
  @override
  Future<void> readNow({bool silent = false}) async {
    if (isDisposed || !shown || reading || _sending || receipting) return;
    if (!mayRead(silent)) return;
    reading = true;
    _silentRead = silent;
    readFeedback = silent
        ? null
        : MenuReadFeedback(++_readSerial, currentMenuReadOrigin);
    // Directory reads also publish provenance only after this admission gate.
    if (!silent) emit(currentView);
    final epoch = readEpoch, selected = selectedRow;
    try {
      final Map<String, Object?> view;
      if (selected == null) {
        await _readDirectory(epoch);
        if (!isCurrentRead(epoch)) return;
        view = {
          'state': 'ready',
          'rows': [
            for (final row in targets.entries)
              {
                'key': row.key,
                'name': menuChatText(row.value.name, 128),
                'time': row.value.time.toUtc().toIso8601String(),
                'unread': row.value.unread,
                'request': row.value.request,
              },
          ],
        };
      } else {
        if (archive != null &&
            _before == 0 &&
            !historyPages.containsKey((historyIdentity(selected), 0))) {
          try {
            final rows = await archive!
                .load('private', selected.ref)
                .timeout(const Duration(seconds: 2));
            if (!isCurrentRead(epoch)) return;
            if (rows.isNotEmpty) {
              _silentRead = true;
              emit({
                'state': 'ready',
                'name': selected.name,
                'avatar':
                    _portraits[_selectedKey] ??
                    menuInlineAvatar(selected.avatar),
                'profileKey': _selectedKey,
                'pageKey': '$_selectedKey/0',
                'request': false,
                'hasOlder': false,
                'olderPage': false,
                'notice': '',
                'refreshing': false,
                'messages': [
                  for (final row in rows)
                    {
                      'incoming': row['self'] == false,
                      'text': row['text'],
                      'time': row['time'],
                      'attachment': row['attachment'],
                    },
                ],
              });
            }
          } on Object {
            if (!isCurrentRead(epoch)) return;
            emit({
              ...currentView,
              'notice': MenuOverlayText('menu.overlay.comms.localUnavailable'),
            });
          }
        }
        final page = await _bounded(
          port.history(selected.ref, before: _before),
          epoch,
        );
        if (!isCurrentRead(epoch)) return;
        if (page.ref != selected.ref ||
            page.messages.length > 50 ||
            page.oldest < 0 ||
            (page.hasOlder && page.oldest <= 0)) {
          throw const DirectReadFailure('data_invalid');
        }
        _oldest = page.oldest;
        _hasOlder = page.hasOlder;
        canSend =
            page.canSend &&
            const {
              'none',
              'friend',
              'accepted',
              'request_incoming',
              'request_outgoing',
            }.contains(page.state);
        permissionAt = DateTime.now();
        _transportUnavailable = false;
        receipts.clear();
        final receiptKeys = <String, String>{};
        // Separate from viewport receipts so automatic visibility cannot
        // impersonate an explicit focus. Only the opaque key leaves this engine.
        _focusRead = null;
        final incoming = page.messages.where((m) => m.incoming).lastOrNull;
        _loadedLatest = _before == 0 &&
            (page.messages.lastOrNull?.sequence ?? 0) >= page.latest;
        if (incoming != null && incoming.sequence > 0) {
          _focusRead = ('r${++_receiptSerial}', incoming.sequence);
        }
        if (port is DirectReadReceiptPort &&
            (port as DirectReadReceiptPort).supportsReadReceipts) {
          for (var i = 0; i < page.messages.length; i++) {
            final message = page.messages[i];
            if (message.incoming &&
                message.sequence > 0 &&
                (readRef != selected.ref || message.sequence > readThrough)) {
              final key = 'r${++_receiptSerial}';
              receipts[key] = message.sequence;
              receiptKeys['$i'] = key;
            }
          }
        }
        draftFor(selected)?.observe(page.messages);
        _attachmentCodes.clear();
        final attachmentKeys = <int, String>{};
        if (_invitations?.supportsRead == true) {
          for (final (index, message) in page.messages.indexed) {
            final invitation = message.communityInvitation;
            if (invitation != null) {
              final key = 'i${++_attachmentSerial}';
              _attachmentCodes[key] = invitation.inviteCode;
              attachmentKeys[index] = key;
            }
          }
        }
        if (_before == 0 && targets.containsKey(_selectedKey)) {
          final last = page.messages.lastOrNull;
          final updated = Conversation(
            selected.ref,
            selected.name,
            last == null ? selected.preview : last.text,
            last?.time ?? selected.time,
            targets[_selectedKey]!.unread,
            page.state,
            avatar: selected.avatar,
            conversationKey: selected.conversationKey,
            gameId: selected.gameId,
          );
          targets[_selectedKey!] = updated;
          selectedRow = updated;
        }
        view = {
          'state': 'ready',
          'notice': page.localHistoryUnavailable
              ? MenuOverlayText('menu.overlay.comms.cacheFailed')
              : '',
          'name': menuChatText(selected.name, 128),
          // 11-27: a friend's status shows in the header, as on the main
          // direct messages page (friends only; invisible stays offline).
          'presence': ?conversationPresence(page.state, selected.presence),
          if (page.state == 'friend')
            'lastOnlineDays': ?selected.lastOnlineDays,
          'profileKey': _selectedKey,
          'pageKey': '$_selectedKey/$_before',
          'conversationState': page.state,
          'avatar':
              _portraits[_selectedKey] ?? await _avatars.logo(selected.avatar),
          'request':
              page.state == 'request_incoming' ||
              page.state == 'request_outgoing',
          'hasOlder': page.hasOlder,
          'olderPage': _before > 0,
          'receipts': receiptKeys,
          'messages': [
            for (final (index, message) in page.messages.indexed)
              {
                'attachmentKey': attachmentKeys[index],
                'incoming': message.incoming,
                'text': menuChatText(message.text, 4096),
                'time': message.time.toUtc().toIso8601String(),
                // No attachment targets, invitation codes, URLs or action grants.
                'attachment': message.attachment != null,
                'attachmentDetail': menuCommsAttachmentDetail(message),
              },
          ],
        };
      }
      if (isCurrentRead(epoch)) {
        reading = false;
        readFeedback = null;
        if (selected != null) {
          final display = menuCachedHistory(view);
          final key = (historyIdentity(selected), _before);
          historyPages.remove(key);
          if (historyPages.length >= 48) historyPages.remove(historyPages.keys.first);
          historyPages[key] = display;
        }
        if (identityRefused) {
          drafts.rejectQueuedExcept(selected == null ? null : draftFor(selected));
        }
        identityRefused = false;
        emit(view);
        if (selected != null && sendQueuedDraft(selected)) return;
        // The bridge port has a single request epoch. Read the directory only
        // AFTER history, keeping usable chat visible while it is supplemented.
        if (selected != null && _directoryNeeded) {
          reading = true;
          supplementing = true;
          _silentRead = true;
          await _readDirectory(epoch);
          if (isCurrentRead(epoch)) {
            reading = false;
            emit(currentView);
          }
        }
      }
    } on Object catch (error) {
      if (!isCurrentRead(epoch)) return;
      reading = false;
      readFeedback = null;
      final restricted = menuRestrictedFailure(error);
      // A non-identity answer means the host accepted this account again.
      if (error is DirectReadFailure &&
          !const {'identity_unavailable', 'unavailable'}.contains(error.code)) {
        identityRefused = false;
      }
      if (!restricted &&
          error is DirectReadFailure &&
          error.code == 'unavailable' &&
          selectedRow != null &&
          currentView['state'] == 'ready') {
        _transportUnavailable = true;
        // An unavailable transport is not a permission denial. Existing grants
        // still expire after 30 seconds; the server rechecks every actual send.
        receipts.clear();
        emit({
          ...currentView,
          'receipts': <String, String>{},
          'notice': silent
              ? ''
              : MenuOverlayText('menu.overlay.comms.refreshFailed'),
        });
        return;
      }
      targets = {};
      historyPages.clear();
      _invitations?.closeFlow();
      _invitationView = null;
      _attachmentCodes.clear();
      selectedRow = null;
      _selectedKey = null;
      _before = _oldest = 0;
      _hasOlder = false;
      canSend = false;
      permissionAt = null;
      _focusRead = null;
      receipts.clear();
      emit(
        restricted
            ? menuRestrictedView((error as DirectReadFailure).code, account?.call())
            : {'state': 'unavailable'},
      );
    } finally {
      if (isCurrentRead(epoch)) {
        reading = false;
        supplementing = false;
        drainReceipts(transportAvailable: !_transportUnavailable);
      }
    }
  }
  @override
  bool isCurrentRead(int epoch) => !isDisposed && shown && epoch == readEpoch;
  Future<void> _readDirectory(int epoch) async {
    final rows = await _bounded(port.directory(), epoch);
    if (!isCurrentRead(epoch)) return;
    final snapshot = await readMenuConversationSnapshot(
      rows,
      targets,
      _avatars,
      () => 'c${++_serial}',
      selected: selectedRow,
      selectedKey: _selectedKey,
    );
    if (!isCurrentRead(epoch)) return;
    targets = snapshot.targets;
    _portraits
      ..clear()
      ..addAll(snapshot.portraits);
    _directoryNeeded = false;
  }
  Future<T> _bounded<T>(Future<T> task, int epoch) => task.timeout(
    const Duration(seconds: 10),
    onTimeout: () {
      if (isCurrentRead(epoch)) port.cancel();
      throw const DirectReadFailure('unavailable');
    },
  );
  @override
  void dispose() {
    if (isDisposed) return;
    identityChanges?.removeListener(_identityChanged);
    show(false);
    isDisposed = true;
    bubbles?.dispose();
    drafts.clear();
    historyPages.clear();
    _avatars.dispose();
    ownPhoto.dispose();
    _invitations?.dispose();
    readEpoch++;
    unawaited(_subscription.cancel());
    unawaited(port.close());
  }
}
