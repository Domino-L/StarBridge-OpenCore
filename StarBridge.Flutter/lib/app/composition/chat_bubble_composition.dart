import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../features/account/account_models.dart';
import '../../features/chat_bubble_appearance/bridge_chat_bubble_appearance.dart';
import '../../features/chat_bubble_appearance/bridge_others_chat_bubbles.dart';
import '../../features/chat_bubble_appearance/chat_bubble_equipment.dart';
import '../../features/common/chat_bubble_skin_source.dart';
import '../../features/common/chat_bubble_skins.dart';
import '../../platform/bridge/bridge_client_session.dart';

/// One owner for the chat surfaces under the app navigator. The lookup,
/// registry and local sender projection can be supplied by appearance wiring.
class AppChatBubbleSkins extends StatefulWidget {
  const AppChatBubbleSkins({
    required this.account,
    required this.child,
    this.lookup,
    this.resolve,
    this.selfRef,
    this.session,
    super.key,
  });

  final ValueListenable<AccountProjection> account;
  final ChatBubbleSkinLookup? lookup;
  final ChatBubbleSkinResolver? resolve;
  final String? Function(AccountProjection account)? selfRef;
  final BridgeClientSession? session;
  final Widget child;

  @override
  State<AppChatBubbleSkins> createState() => _AppChatBubbleSkinsState();
}

class _AppChatBubbleSkinsState extends State<AppChatBubbleSkins> {
  late ChatBubbleSkinSource _source;
  Object? _owner;
  String? _selfRef;
  ChatBubbleEquipment? _equipment;
  BridgeOthersChatBubbles? _others;
  bool _othersEnabled = false;

  @override
  void initState() {
    super.initState();
    _createSource();
    _createEquipment();
    _syncAccount();
    widget.account.addListener(_accountChanged);
  }

  @override
  void didUpdateWidget(AppChatBubbleSkins oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.account != widget.account) {
      oldWidget.account.removeListener(_accountChanged);
      widget.account.addListener(_accountChanged);
    }
    if (oldWidget.account != widget.account ||
        oldWidget.lookup != widget.lookup ||
        oldWidget.resolve != widget.resolve) {
      _source.dispose();
      _createSource();
    }
    if (oldWidget.session != widget.session) {
      _disposeEquipment();
      _createEquipment();
    }
    _syncAccount();
  }

  void _createSource() {
    _source = ChatBubbleSkinSource(
      lookup: widget.lookup ?? _lookup,
      resolve: widget.resolve ?? resolveChatBubbleSkin,
    );
  }

  void _createEquipment() {
    final session = widget.session;
    if (session == null || session.isClosed) return;
    _equipment = ChatBubbleEquipment(BridgeChatBubbleAppearance(session))
      ..addListener(_equipmentChanged);
    _others = BridgeOthersChatBubbles(session);
  }

  void _disposeEquipment() {
    _equipment?.removeListener(_equipmentChanged);
    _equipment?.dispose();
    _equipment = null;
    _others = null;
  }

  /// Self comes from the equipment; other authors (D393/D400) from the Host,
  /// signed in only. A failed read leaves them on the standard bubble.
  Future<Map<String, ChatBubbleSelection>> _lookup(List<String> refs) async {
    final found = <String, ChatBubbleSelection>{
      if (_equipment case final equipment?)
        for (final ref in refs)
          if (ref == _selfRef) ref: equipment.selection,
    };
    final others = _others;
    final rest = [
      for (final ref in refs)
        if (ref != _selfRef) ref,
    ];
    if (others != null && _othersEnabled && rest.isNotEmpty) {
      found.addAll(await others.read(rest));
    }
    return found;
  }

  void _equipmentChanged() {
    final selfRef = _selfRef;
    if (selfRef != null) {
      _source.updateVersion(selfRef, _equipment?.selection);
    }
  }

  bool _syncAccount() {
    final account = widget.account.value;
    final active = account.isSignedIn || account.isLegacyAccount;
    final owner = active ? (widget.account, account.generation) : null;
    final selfRef = !active
        ? null
        : widget.selfRef != null
        ? widget.selfRef!(account)
        : _equipment == null
        ? null
        : '\u0000starbridge-local-sender';
    final changed = owner != _owner || selfRef != _selfRef;
    if (owner != _owner) _others?.reset();
    _othersEnabled = account.isSignedIn;
    _source.setAccount(owner);
    _owner = owner;
    _selfRef = selfRef;
    _equipment?.setAccount(account.isSignedIn ? owner : null);
    return changed;
  }

  void _accountChanged() {
    if (_syncAccount()) setState(() {});
  }

  @override
  void dispose() {
    widget.account.removeListener(_accountChanged);
    _disposeEquipment();
    _source.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scope = ChatBubbleSkinSourceScope(
      source: _source,
      account: _owner,
      lookupEnabled: _owner != null,
      selfRef: _selfRef,
      child: widget.child,
    );
    final equipment = _equipment, others = _others;
    final withOthers = others == null
        ? scope
        : OthersChatBubblesScope(others: others, child: scope);
    return equipment == null
        ? withOthers
        : ChatBubbleEquipmentScope(equipment: equipment, child: withOthers);
  }
}
