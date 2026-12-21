import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';

import 'chat_bubble_sender_offset.dart';
import 'chat_bubble_skin.dart';
import 'chat_bubble_visibility.dart';
import 'user_interaction.dart';

typedef ChatBubbleSkinLookup =
    Future<Map<String, ChatBubbleSelection>> Function(List<String> senderRefs);
typedef ChatBubbleSkinResolver = ChatBubbleSkin? Function(
  String itemId,
  BuildContext context,
);

typedef ChatBubbleSelection = ({String? itemId, Object? version});

/// D392: entrances within this window count as one arrival.
const chatBubbleEntranceBurst = Duration(milliseconds: 400);

typedef _Version = ({Object? value, bool reset});

Future<Map<String, ChatBubbleSelection>> defaultChatBubbleSkinLookup(
  List<String> senderRefs,
) async => {for (final ref in senderRefs) ref: (itemId: null, version: null)};

/// Session cache keyed by the unmodified sender reference. Results are
/// published per author, so a reply cannot invalidate the message list.
class ChatBubbleSkinSource {
  ChatBubbleSkinSource({ChatBubbleSkinLookup? lookup, this.resolve})
    : _lookup = lookup ?? defaultChatBubbleSkinLookup;

  final ChatBubbleSkinLookup _lookup;
  final ChatBubbleSkinResolver? resolve;
  final _authors = <String, ValueNotifier<String?>>{};
  final _offsets = <String, ValueNotifier<ChatBubbleOffsets>>{};
  final _offsetReads = <String>{};
  final _visible = <String, int>{};
  final _requested = <String, _Version?>{};
  final _versions = <String, _Version>{};
  final _cachedVersions = <String, int>{};
  final _pending = <String>{};
  final _reads = <String, int>{};
  final _enteredMessages = <Object>{};
  int _nextRead = 0;
  int _epoch = 0;
  bool _scheduled = false;
  bool _disposed = false;
  Object? _account;

  ValueListenable<String?> itemFor(String senderRef) =>
      _authors.putIfAbsent(senderRef, () => ValueNotifier(null));

  ValueNotifier<ChatBubbleOffsets> _offsetFor(String ref) =>
      _offsets.putIfAbsent(ref, () => ValueNotifier((zone: null, sky: null)));

  Future<void> _readOffset(
    String ref,
    UserInteractionPort port,
    UserTarget target,
  ) async {
    if (_disposed || !_visible.containsKey(ref) || !_offsetReads.add(ref)) {
      return;
    }
    final epoch = _epoch;
    try {
      final profile = await port.profile(target);
      if (_disposed || epoch != _epoch) return;
      _offsetFor(ref).value = (
        zone: chatBubbleSenderOffset(profile),
        sky: chatBubbleSkyOffset(profile),
      );
    } on Object {
      // The attempt stays recorded, including a denied or failed read.
    }
  }

  void _clearOffsets() {
    _offsetReads.clear();
    for (final offset in _offsets.values) {
      offset.dispose();
    }
    _offsets.clear();
  }

  void enter(String senderRef) {
    if (_disposed || senderRef.isEmpty) return;
    _visible.update(senderRef, (count) => count + 1, ifAbsent: () => 1);
    _enqueue(senderRef);
  }

  void leave(String senderRef) {
    final count = _visible[senderRef] ?? 0;
    if (count <= 1) {
      _visible.remove(senderRef);
      _pending.remove(senderRef);
    } else {
      _visible[senderRef] = count - 1;
    }
  }

  /// Supply an observed version from the owning appearance integration.
  void updateVersion(String senderRef, Object? version) {
    if (_disposed || !_reads.containsKey(senderRef)) return;
    final normalized = _normalize(version);
    final expected = _number(normalized.value);
    final current = _number(_versions[senderRef]?.value);
    if (expected != null && current != null && expected < current) return;
    if (expected != null &&
        version is ChatBubbleSelection &&
        version.itemId == null) {
      // The equipment projection explicitly cleared the slot. Publish it even
      // if the last visible row just left, and fence any pending older lookup.
      final cached = _cachedVersions[senderRef];
      if (cached != null && expected < cached) return;
      _versions[senderRef] = _requested[senderRef] = normalized;
      _cachedVersions[senderRef] = expected;
      _pending.remove(senderRef);
      _reads[senderRef] = ++_nextRead;
      _authors[senderRef]?.value = null;
      return;
    }
    _versions[senderRef] = normalized;
    if (_visible.containsKey(senderRef)) _enqueue(senderRef);
  }

  bool claimEntrance(Object message) => _enteredMessages.add(message);

  DateTime? _lastEntrance;

  /// D392: several messages arriving together play one entrance, the first
  /// claimed (lists build newest first); the rest stay still.
  bool claimEntranceSlot([DateTime? now]) {
    final at = now ?? DateTime.now();
    final last = _lastEntrance;
    if (last != null && at.difference(last).abs() < chatBubbleEntranceBurst) {
      return false;
    }
    _lastEntrance = at;
    return true;
  }

  void setAccount(Object? account) {
    if (_disposed || account == _account) return;
    _account = account;
    _epoch++;
    _clearOffsets();
    _requested.clear();
    _versions.clear();
    _cachedVersions.clear();
    _pending.clear();
    _visible.clear();
    _reads.clear();
    _enteredMessages.clear();
    final oldAuthors = _authors.values.toList();
    _authors.clear();
    for (final item in oldAuthors) {
      item.value = null;
      item.dispose();
    }
  }

  static int? _number(Object? version) => switch (version) {
    final int number => number,
    final String text => int.tryParse(text, radix: 10),
    _ => null,
  };

  static _Version _normalize(Object? signal) {
    final selection = signal is ChatBubbleSelection ? signal : null;
    final value = selection == null ? signal : selection.version;
    return (
      value: _number(value) ?? value,
      reset: value == null && selection != null && selection.itemId == null,
    );
  }

  void _enqueue(String ref) {
    if (_requested.containsKey(ref) && _requested[ref] == _versions[ref]) {
      _pending.remove(ref);
      return;
    }
    _pending.add(ref);
    if (_scheduled) return;
    _scheduled = true;
    scheduleMicrotask(_flush);
  }

  void _flush() {
    _scheduled = false;
    if (_disposed) return;
    while (_pending.isNotEmpty) {
      final refs = _pending.take(100).toList(growable: false);
      _pending.removeAll(refs);
      final read = ++_nextRead;
      for (final ref in refs) {
        _reads[ref] = read;
        _requested[ref] = _versions[ref];
      }
      unawaited(_read(refs, _epoch, read));
    }
  }

  Future<void> _read(List<String> refs, int epoch, int read) async {
    final versions = {for (final ref in refs) ref: _versions[ref]};
    Map<String, ChatBubbleSelection> found;
    try {
      found = await _lookup(List.unmodifiable(refs));
    } catch (_) {
      found = const {};
    }
    if (_disposed || epoch != _epoch) return;
    for (final ref in refs) {
      if (_reads[ref] != read || versions[ref] != _versions[ref]) continue;
      final selection = found[ref];
      if (selection == null) {
        _requested.remove(ref);
        continue;
      }
      final observed = versions[ref];
      final incoming = _number(selection.version);
      final expected = _number(observed?.value);
      final cached = _cachedVersions[ref];
      final resetsSelection =
          observed == (value: null, reset: true) &&
          selection.itemId == null &&
          selection.version == null;
      if (!resetsSelection &&
          ((expected != null && (incoming == null || incoming < expected)) ||
              (cached != null && (incoming == null || incoming < cached)))) {
        // The next visibility or refresh signal may retry this version.
        _requested.remove(ref);
        continue;
      }
      if (incoming == null) {
        _cachedVersions.remove(ref);
      } else {
        _cachedVersions[ref] = incoming;
      }
      if (observed == null) {
        _requested[ref] = _versions[ref] = _normalize(selection);
      }
      (_authors[ref] ??= ValueNotifier(null)).value = selection.itemId;
    }
  }

  void dispose() {
    _disposed = true;
    _clearOffsets();
    for (final item in _authors.values) {
      item.dispose();
    }
    _authors.clear();
    _pending.clear();
    _visible.clear();
    _requested.clear();
    _versions.clear();
    _cachedVersions.clear();
    _reads.clear();
    _enteredMessages.clear();
  }
}

class ChatBubbleSkinSourceScope extends InheritedWidget {
  const ChatBubbleSkinSourceScope({
    required this.source,
    this.account,
    this.lookupEnabled = true,
    this.selfRef,
    required super.child,
    super.key,
  });

  final ChatBubbleSkinSource source;
  final Object? account;
  final bool lookupEnabled;
  final String? selfRef;

  static ChatBubbleSkinSourceScope? _of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatBubbleSkinSourceScope>();

  static String? selfOf(BuildContext context) => _of(context)?.selfRef;

  static ChatBubbleSkinSource? maybeOf(BuildContext context) =>
      _of(context)?.source;

  @override
  bool updateShouldNotify(ChatBubbleSkinSourceScope oldWidget) =>
      source != oldWidget.source ||
      account != oldWidget.account ||
      selfRef != oldWidget.selfRef ||
      lookupEnabled != oldWidget.lookupEnabled;
}

class ChatBubbleSkinBinding extends StatelessWidget {
  const ChatBubbleSkinBinding({
    required this.senderRef,
    this.senderUtcOffsetMinutes,
    this.profileTarget,
    required this.builder,
    super.key,
  });

  final String? senderRef;
  final int? senderUtcOffsetMinutes;

  /// The same authorized visitor target used by this incoming row's avatar.
  final UserTarget? profileTarget;
  final Widget Function(BuildContext context, ChatBubbleSkin? skin) builder;

  @override
  Widget build(BuildContext context) {
    final scope = ChatBubbleSkinSourceScope._of(context);
    final ref = senderRef;
    if (scope == null || !scope.lookupEnabled || ref == null || ref.isEmpty) {
      return builder(context, null);
    }
    final source = scope.source;
    return ValueListenableBuilder(
      key: ValueKey((source, scope.account, ref)),
      valueListenable: source.itemFor(ref),
      builder: (context, itemId, _) {
        final skin = itemId == null
            ? null
            : source.resolve?.call(itemId, context);
        final target = profileTarget;
        VoidCallback? read;
        Widget child = builder(context, skin);
        final peer = ref != scope.selfRef;
        final minutes = senderUtcOffsetMinutes;
        ValueNotifier<ChatBubbleOffsets>? offsets;
        if (peer && target != null && target.reference.isNotEmpty) {
          final port = UserInteractionScope.maybeOf(context)?.port;
          if (port != null) {
            if (!source._offsetReads.contains(ref)) {
              read = () => unawaited(source._readOffset(ref, port, target));
            }
            offsets = source._offsetFor(ref);
          }
        }
        if (peer && (offsets != null || minutes != null)) {
          child = ChatBubbleSenderOffset(
            notifier: offsets,
            messageOffset: minutes == null ? null : Duration(minutes: minutes),
            child: child,
          );
        }
        return ChatBubbleVisibility(
          onChanged: (visible) =>
              visible ? source.enter(ref) : source.leave(ref),
          onVisible: read,
          child: child,
        );
      },
    );
  }
}
