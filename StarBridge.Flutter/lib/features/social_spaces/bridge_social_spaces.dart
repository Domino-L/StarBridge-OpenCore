import '../../platform/bridge/bridge_account_access.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';
import '../common/message_utc_offset.dart';
import '../communities/menu_directory_failure_policy.dart';

enum SocialSpaceKind {
  group('GROUP', 'group', 100),
  party('PARTY', 'party', 16);

  const SocialSpaceKind(this.wire, this.label, this.maxCapacity);
  final String wire, label;
  final int maxCapacity;
  static SocialSpaceKind parse(Object? value) =>
      values.singleWhere((kind) => kind.wire == value);
}

typedef SpaceRef = ({SocialSpaceKind kind, String key});
typedef SocialPage<T> = ({List<T> items, int? next});

final class SocialSpace {
  SocialSpace.fromJson(Map json)
    : ref = (
        kind: SocialSpaceKind.parse(json['kind']),
        key: json['spaceKey'] as String,
      ),
      isOwner = json['isOwner'] == true,
      name = json['name'] as String,
      description = json['description'] as String? ?? '',
      joinMode = json['joinMode'] as String,
      capacity = readInt(json['capacity']),
      expiresAt = date(json['expiresAt']),
      createdAt = date(json['createdAt']);

  final SpaceRef ref;
  final int capacity;
  final bool isOwner;
  final String name, description, joinMode;
  final DateTime? expiresAt, createdAt;
}

final class SocialSpaceMessage {
  SocialSpaceMessage.fromJson(Map json)
    : id = readInt(json['id']),
      sequence = readInt(json['sequence']),
      isSelf = json['isSelf'] == true,
      senderRef = json['senderRef'] as String?,
      senderUtcOffsetMinutes = parseSenderUtcOffsetMinutes(
        json['senderUtcOffsetMinutes'],
      ),
      profileRef = _optionalUserReference(json['profileRef']),
      clientMessageId = json['clientMessageId'] as String?,
      senderName = json['senderName'] as String?,
      body = json['body'] as String,
      createdAt = DateTime.parse(json['createdAt'] as String),
      replyToId = json['replyToId'] == null ? null : readInt(json['replyToId']);

  final int id, sequence;
  final bool isSelf;
  final int? replyToId;
  final int? senderUtcOffsetMinutes;
  final String body;
  final String? senderName, senderRef, profileRef, clientMessageId;
  final DateTime createdAt;
}

final class SocialSpaceHistory {
  SocialSpaceHistory.fromJson(Map json)
    : generation = readInt(json['generation']),
      conversationId = optionalInt(json['conversationId']),
      messages = (json['messages'] as List)
          .map((row) => SocialSpaceMessage.fromJson(row as Map))
          .toList(),
      latest = readInt(json['latestSequence']),
      lastRead = readInt(json['lastReadSequence']);

  final int generation, latest, lastRead;
  final int? conversationId;
  final List<SocialSpaceMessage> messages;
}

final class SocialSpaceMember {
  SocialSpaceMember.fromJson(Map json)
    : memberRef = json['memberRef'] as String?,
      profileRef = _optionalUserReference(json['profileRef']),
      manageRef = _optionalUserReference(json['manageRef']),
      version = json['membershipVersion'] as String,
      name = person(json),
      online = json['onlineInRoom'] == true,
      isSelf = json['isSelf'] == true,
      isOwner = json['isOwner'] == true,
      joinedAt = date(json['joinedAt']),
      // D434: Core's roster avatar link, shown as is (https only).
      avatar = switch (json['avatar']) {
        final String link when link.startsWith('https://') => link,
        _ => null,
      };

  final String version;
  final String? name, avatar, memberRef, profileRef, manageRef;
  final bool online, isSelf, isOwner;
  final DateTime? joinedAt;
}

final _userReferencePattern = RegExp(r'^[0-9a-f]{32}$');

String? _optionalUserReference(Object? value) =>
    value is String &&
        value.length == 32 &&
        _userReferencePattern.hasMatch(value)
    ? value
    : null;

final class SocialSpaceRequest {
  SocialSpaceRequest.fromJson(Map json)
    : id = readInt(json['id']),
      state = json['state'] as String,
      kind = json['kind'] as String?,
      createdAt = date(json['createdAt']),
      expiresAt = date(json['expiresAt']);

  final int id;
  final String state;
  final String? kind;
  final DateTime? createdAt, expiresAt;
}

final class SocialSpaceInvitation {
  SocialSpaceInvitation.fromJson(Map json)
    : ref = (
        kind: SocialSpaceKind.parse(json['kind']),
        key: json['spaceKey'] as String,
      ),
      name = json['spaceName'] as String,
      request = SocialSpaceRequest.fromJson(json['request'] as Map);

  final SpaceRef ref;
  final String name;
  final SocialSpaceRequest request;
}

final class SocialSpaceCandidate {
  SocialSpaceCandidate.fromJson(Map json)
    : candidateRef = json['candidateRef'] as String?,
      alreadyMember = json['alreadyMember'] == true,
      name = person(json) ?? '',
      handle = json['handle'] as String? ?? '';

  final String? candidateRef;
  final bool alreadyMember;
  final String name, handle;
}

String? person(Map json) {
  for (final field in ['name', 'displayName', 'handle']) {
    if (json[field] case final String value when value.trim().isNotEmpty) {
      return value;
    }
  }
  return null;
}

int readInt(Object? value) => switch (value) {
  final int value => value,
  final String value => int.parse(value),
  _ => throw const FormatException(),
};

int? optionalInt(Object? value) => value == null ? null : readInt(value);

DateTime? date(Object? value) =>
    value == null ? null : DateTime.parse(value as String);

SocialPage<T> _page<T>(Object? body, T Function(Map) toItem) {
  final data = body as Map;
  final cursor = data['nextAfter'];
  final after = cursor == null ? 0 : readInt(cursor);
  return (
    items: (data['items'] as List).map((row) => toItem(row as Map)).toList(),
    next: after > 0 ? after : null,
  );
}

/// Core owns all authorization. No operation on this port uses a Relay route.
final class BridgeSocialSpaces {
  BridgeSocialSpaces(
    this.session, {
    this.onReminder,
    this.forward,
    this.captureMenuReadScope,
  });

  final bool Function() Function()? captureMenuReadScope;
  bool menuListNeedsRetry = false;

  /// Detached UI transport. The primary retains account resolution and all
  /// authorization; only group operation data crosses the window channel.
  final Future<Object?> Function(
    bool write,
    String operation,
    Map<String, Object?> fields,
  )?
  forward;

  static const capability = 'socialSpaces.core';
  final BridgeClientSession session;

  /// Receives the Host's room reminder metadata of a completed read (D381).
  final void Function(Object?)? onReminder;
  ({int generation, BridgeAccountContext context})? _owner;
  bool get available =>
      !session.isClosed &&
      !session.connectionModeChanging &&
      session.hostCapabilities.contains(capability);

  Future<SocialPage<SocialSpace>> list(
    SocialSpaceKind kind, [
    int? after,
  ]) async {
    final current = captureMenuReadScope?.call();
    menuListNeedsRetry = false;
    try {
      return await read(
        'list',
        (body) => _page(body, SocialSpace.fromJson),
        kind: kind,
        fields: {'after': ?after, 'limit': 30},
        current: current,
      );
    } on Object catch (error) {
      menuListNeedsRetry =
          !session.isClosed &&
          current?.call() == true &&
          (MenuDirectoryFailurePolicy.retries(error) ||
              error is BridgeClientException &&
                  (error.code == 'spaces.unavailable' ||
                      error.code == 'socialSpaces.unavailable' &&
                          error.retryable));
      // Retry classification does not change the controller's visible error.
      if (error is MenuAccountReadFailure) throw error.error;
      rethrow;
    }
  }

  Future<SocialSpaceHistory> history(
    SpaceRef ref, {
    int? after,
    int? before,
    required bool Function() current,
  }) => read(
    'history',
    (body) => SocialSpaceHistory.fromJson(body as Map),
    ref: ref,
    fields: {'after': ?after, 'before': ?before, 'limit': 30},
    current: current,
  );

  /// D413: the newest message only, read in the background after a Core chat
  /// hint. Passive: it does not open the room (no presence or keepalive).
  Future<SocialSpaceHistory> latest(SpaceRef ref) => read(
    'history',
    (body) => SocialSpaceHistory.fromJson(body as Map),
    ref: ref,
    fields: const {'limit': 1, 'passive': true},
  );

  Future<void> deactivate(SpaceRef ref) async {
    final owner = _owner;
    if (ref.kind != SocialSpaceKind.party ||
        session.isClosed ||
        owner == null ||
        owner.generation != session.activeGeneration) {
      return;
    }
    try {
      await session.request(
        'socialSpaces.write',
        accountContext: owner.context,
        payload: {
          'schemaVersion': 1,
          'operation': 'deactivate',
          'kind': ref.kind.wire,
          'spaceKey': ref.key,
        },
      );
    } on BridgeClientException {
      // A retired Host or account can't inherit this selection.
    }
  }

  Future<List<SocialSpaceMember>> members(SpaceRef ref) => read(
    'members',
    (body) => (body as List)
        .map((row) => SocialSpaceMember.fromJson(row as Map))
        .toList(),
    ref: ref,
  );

  Future<SocialPage<SocialSpaceInvitation>> invitations([int? after]) => read(
    'invitations',
    (body) => _page(body, SocialSpaceInvitation.fromJson),
    fields: {'after': ?after, 'limit': 30},
  );

  /// User 11-29: the rooms page lists party invitations; the messages page's
  /// group chat lists group invitations.
  Future<SocialPage<SocialSpaceInvitation>> Function([int?]) invitationsOf(
    SocialSpaceKind kind,
  ) => ([after]) async {
    final page = await invitations(after);
    return (
      items: [
        for (final invite in page.items)
          if (invite.ref.kind == kind) invite,
      ],
      next: page.next,
    );
  };

  Future<SocialPage<SocialSpaceCandidate>> candidates(
    SpaceRef ref, [
    int? after,
  ]) => read(
    'inviteCandidates',
    (body) => _page(body, SocialSpaceCandidate.fromJson),
    ref: ref,
    fields: {'after': ?after, 'limit': 30},
  );

  Future<SocialPage<SocialSpaceRequest>> applications(
    SpaceRef ref, [
    int? after,
  ]) => read(
    'applications',
    (body) => _page(body, SocialSpaceRequest.fromJson),
    ref: ref,
    fields: {'after': ?after, 'limit': 30},
  );

  Future<T> read<T>(
    String operation,
    T Function(Object?) decode, {
    SpaceRef? ref,
    SocialSpaceKind? kind,
    Map<String, Object?> fields = const {},
    bool Function()? current,
  }) => _request(
    operation,
    decode,
    ref,
    kind,
    fields,
    write: false,
    current: current,
  );

  Future<T> write<T>(
    String operation,
    T Function(Object?) decode, {
    SpaceRef? ref,
    SocialSpaceKind? kind,
    Map<String, Object?> fields = const {},
    bool Function()? current,
  }) => _request(
    operation,
    decode,
    ref,
    kind,
    fields,
    write: true,
    current: current,
  );

  Future<T> _request<T>(
    String operation,
    T Function(Object?) decode,
    SpaceRef? ref,
    SocialSpaceKind? kind,
    Map<String, Object?> fields, {
    required bool write,
    bool Function()? current,
  }) async {
    final menuCurrent = !write ? captureMenuReadScope?.call() : null;
    if (!available) {
      const error = BridgeClientException('spaces.unavailable');
      if (!write &&
          operation == 'list' &&
          captureMenuReadScope != null &&
          !session.isClosed) {
        throw const MenuAccountReadFailure(error);
      }
      throw error;
    }
    final generation = session.activeGeneration;
    final mode = session.connectionModeRevision;
    void checkCurrent() {
      if (!available ||
          current?.call() == false ||
          menuCurrent?.call() == false ||
          session.activeGeneration != generation ||
          session.connectionModeRevision != mode) {
        throw const BridgeClientException('spaces.unavailable');
      }
    }

    final relay = forward;
    if (relay != null) {
      final result = await relay(write, operation, {
        'kind': ?(ref?.kind ?? kind)?.wire,
        'spaceKey': ?ref?.key,
        ...fields,
      });
      checkCurrent();
      return decode(result);
    }

    if (menuCurrent != null) checkCurrent();
    final BridgeEnvelope account;
    try {
      account = await session.request(
        'account.getCurrent',
        payload: const {'schemaVersion': 1},
      );
    } on Object catch (error) {
      if (!write && operation == 'list' && captureMenuReadScope != null) {
        throw MenuAccountReadFailure(error);
      }
      rethrow;
    }
    checkCurrent();
    if (accountTemporarilyUnavailable(account)) {
      if (!write && operation == 'list' && captureMenuReadScope != null) {
        throw const MenuAccountReadFailure(
          BridgeClientException('spaces.unavailable'),
        );
      }
      throw const BridgeClientException('spaces.unavailable');
    }
    if (account.payload['schemaVersion'] != 1 ||
        account.payload['state'] != 'signedIn' ||
        account.accountContext == null) {
      throw const BridgeClientException('spaces.sign_in');
    }

    _owner = (generation: generation, context: account.accountContext!);
    final response = await session.request(
      write ? 'socialSpaces.write' : 'socialSpaces.read',
      accountContext: account.accountContext,
      payload: {
        'schemaVersion': 1,
        'operation': operation,
        'kind': ?(ref?.kind ?? kind)?.wire,
        'spaceKey': ?ref?.key,
        ...fields,
      },
    );
    checkCurrent();
    if (response.payload['schemaVersion'] != 1 ||
        !response.payload.containsKey('data')) {
      throw const FormatException();
    }
    final value = decode(response.payload['data']);
    if (!write) onReminder?.call(response.payload['localReminder']);
    return value;
  }
}
