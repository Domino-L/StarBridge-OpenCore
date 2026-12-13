import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';
import '../common/chat_bubble_skin_source.dart';
import '../points_shop/bridge_points_client.dart';

enum ChatBubbleEquipResult {
  equipped,
  notOwned,
  unknownItem,
  unavailable,
  superseded,
}

const chatBubbleSlot = 'chat_bubble';

final class BridgeChatBubbleAppearance {
  const BridgeChatBubbleAppearance(this.session);

  static const readCapability = 'appearance.readEquipped';
  static const equipCapability = 'appearance.equip';
  static const changedEvent = 'appearance.changed';

  final BridgeClientSession session;

  bool get canRead =>
      !session.isClosed && session.hostCapabilities.contains(readCapability);
  bool get canEquip =>
      !session.isClosed && session.hostCapabilities.contains(equipCapability);

  Future<BridgeAccountContext?> readOwner(int generation) =>
      BridgePointsClient(session).readOwner(generation);

  Future<ChatBubbleSelection?> read(BridgeAccountContext owner) async {
    final payload = await _request(readCapability, owner, const {});
    if (_notLive(payload)) return null;
    final slots = payload['slots'];
    if (payload['schemaVersion'] != 1 || slots is! List) {
      throw const FormatException('appearance.invalid');
    }
    for (final slot in slots) {
      if (slot is Map && slot['slot'] == chatBubbleSlot) {
        return parseSelection(slot) ??
            (throw const FormatException('appearance.invalid'));
      }
    }
    return (itemId: null, version: null);
  }

  Future<(ChatBubbleEquipResult, ChatBubbleSelection?)> equip(
    BridgeAccountContext owner, {
    required String? itemId,
    required String requestId,
  }) async {
    final payload = await _request(equipCapability, owner, {
      'slot': chatBubbleSlot,
      'itemId': itemId,
      'requestId': requestId,
    });
    if (_notLive(payload)) return (ChatBubbleEquipResult.unavailable, null);
    switch (payload['rejected']) {
      case 'not_owned':
        return (ChatBubbleEquipResult.notOwned, null);
      case 'unknown_item':
        return (ChatBubbleEquipResult.unknownItem, null);
    }
    final selection = parseChange(payload);
    if (selection == null || selection.itemId != itemId) {
      throw const FormatException('appearance.invalid');
    }
    return (ChatBubbleEquipResult.equipped, selection);
  }

  static bool _notLive(Map<String, Object?> payload) =>
      payload['state'] == 'notLive';

  static ChatBubbleSelection? parseChange(Map<String, Object?> payload) =>
      payload['schemaVersion'] == 1 ? parseSelection(payload) : null;

  static ChatBubbleSelection? parseSelection(Map<Object?, Object?> payload) {
    final id = payload['itemId'];
    final version = payload['version'];
    if (payload['slot'] != chatBubbleSlot ||
        !payload.containsKey('itemId') ||
        (id != null && (id is! String || !id.startsWith('bubble.'))) ||
        version is! int ||
        version < 0) {
      return null;
    }
    return (itemId: id as String?, version: version);
  }

  Future<Map<String, Object?>> _request(
    String name,
    BridgeAccountContext owner,
    Map<String, Object?> fields,
  ) async {
    if (!session.hostCapabilities.contains(name)) {
      return const {'state': 'notLive'};
    }
    final generation = session.activeGeneration;
    final response = await session.request(
      name,
      accountContext: owner,
      payload: {'schemaVersion': 1, ...fields},
    );
    if (session.activeGeneration != generation ||
        response.sessionGeneration != generation ||
        !BridgePointsClient.ownerMatches(response.accountContext, owner)) {
      throw const BridgeClientException('appearance.stale');
    }
    return response.payload;
  }
}
