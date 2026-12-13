import 'package:flutter/widgets.dart';

import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';
import '../common/chat_bubble_skin_source.dart';
import '../points_shop/bridge_points_client.dart';

/// D393/D400: other people's equipped chat bubbles. Authors are named only by
/// the references the chat surfaces already hold (a direct conversation's
/// target ref or a Core space sender/member ref); the Host resolves them.
final class BridgeOthersChatBubbles {
  BridgeOthersChatBubbles(this.session, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  static const capability = 'appearance.readChatBubbles';
  static const maxRefs = 50;
  static const maxRefLength = 64;
  static const backoff = Duration(seconds: 60);
  static const ChatBubbleSelection _standard = (itemId: null, version: null);

  final BridgeClientSession session;
  final DateTime Function() _clock;
  final _failedAt = <String, DateTime>{};
  (int, BridgeAccountContext)? _owner;
  int _epoch = 0;

  bool get available =>
      !session.isClosed && session.hostCapabilities.contains(capability);

  /// Forget the account owner and every back-off (account change).
  void reset() {
    _epoch++;
    _owner = null;
    _failedAt.clear();
  }

  /// Answers every asked ref the Host could answer: its bubble, or the
  /// standard bubble when that person has none. A failed ref is left out and
  /// not asked again for [backoff].
  Future<Map<String, ChatBubbleSelection>> read(List<String> refs) async {
    if (!available) return const {};
    final now = _clock();
    _failedAt.removeWhere((_, at) => now.difference(at) >= backoff);
    final wanted = <String>{
      for (final ref in refs)
        if (ref.isNotEmpty &&
            ref.length <= maxRefLength &&
            !_failedAt.containsKey(ref))
          ref,
    }.toList(growable: false);
    if (wanted.isEmpty) return const {};
    final epoch = _epoch;
    final generation = session.activeGeneration;
    final found = <String, ChatBubbleSelection>{};
    final BridgeAccountContext owner;
    try {
      final known = await _ownerFor(generation);
      if (known == null) return const {};
      owner = known;
    } catch (_) {
      _fail(wanted, epoch);
      return const {};
    }
    for (var start = 0; start < wanted.length; start += maxRefs) {
      final chunk = wanted.sublist(
        start,
        (start + maxRefs).clamp(0, wanted.length),
      );
      try {
        final response = await session.request(
          capability,
          accountContext: owner,
          payload: {'schemaVersion': 1, 'refs': chunk},
        );
        if (session.activeGeneration != generation ||
            response.sessionGeneration != generation ||
            !BridgePointsClient.ownerMatches(response.accountContext, owner)) {
          throw const FormatException('appearance.stale');
        }
        final items = _parse(response.payload, chunk);
        for (final ref in chunk) {
          found[ref] = items[ref] ?? _standard;
        }
      } catch (_) {
        _fail(chunk, epoch);
      }
    }
    return epoch == _epoch ? found : const {};
  }

  void _fail(List<String> refs, int epoch) {
    if (epoch != _epoch) return;
    final at = _clock();
    for (final ref in refs) {
      _failedAt[ref] = at;
    }
  }

  Future<BridgeAccountContext?> _ownerFor(int generation) async {
    final cached = _owner;
    if (cached != null && cached.$1 == generation) return cached.$2;
    final owner = await BridgePointsClient(session).readOwner(generation);
    _owner = owner == null ? null : (generation, owner);
    return owner;
  }

  static Map<String, ChatBubbleSelection> _parse(
    Map<String, Object?> payload,
    List<String> asked,
  ) {
    final items = payload['items'];
    if (payload['schemaVersion'] != 1 || items is! List) {
      throw const FormatException('appearance.invalid');
    }
    final result = <String, ChatBubbleSelection>{};
    for (final item in items) {
      if (item is! Map) throw const FormatException('appearance.invalid');
      final ref = item['ref'], id = item['itemId'], version = item['version'];
      if (ref is! String ||
          !asked.contains(ref) ||
          id is! String ||
          !id.startsWith('bubble.') ||
          version is! int ||
          version < 0) {
        throw const FormatException('appearance.invalid');
      }
      result[ref] = (itemId: id, version: version);
    }
    return result;
  }
}

/// Lets the primary window's detached chat binding ask for one partner.
class OthersChatBubblesScope extends InheritedWidget {
  const OthersChatBubblesScope({
    required this.others,
    required super.child,
    super.key,
  });

  final BridgeOthersChatBubbles others;

  static BridgeOthersChatBubbles? find(BuildContext context) =>
      context.getInheritedWidgetOfExactType<OthersChatBubblesScope>()?.others;

  @override
  bool updateShouldNotify(OthersChatBubblesScope oldWidget) =>
      others != oldWidget.others;
}
