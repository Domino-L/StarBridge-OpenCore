/// Two reads carry more than the hall shows: the account read needs only its
/// state and owner, and the contact number stays out of this engine.
Map<String, Object?> menuVisiblePayload(
  String name,
  Map<String, Object?> payload,
) => switch (name) {
  'account.getCurrent' => {
    'schemaVersion': payload['schemaVersion'],
    'state': payload['state'],
  },
  // Image bytes carry no person; everything else loses the private keys.
  _
      when name.startsWith('imageCache.') ||
          _images.contains(name.split('.').last) =>
    payload,
  _ => menuWithoutContact(payload) as Map<String, Object?>,
};

/// Contact details and account ids (a legacy account's id included) never
/// enter the menu engine, wherever they sit in a reply or push. None of the
/// three pages reads these keys.
const _contactKeys = {
  'userMobile',
  'email',
  'accountId',
  'legacyAccountId',
  'userId',
  'scmUserId',
  'scmMemberId',
  'memberId',
};
const _images = {'shipImage', 'logo', 'wideImage', 'media'};

/// C6: Core groups and rooms tell people apart by user id (members, owner,
/// sender, the reader). Those are account ids, so the menu gets stable opaque
/// numbers from [opaque] instead; contact keys are dropped as everywhere.
const _spacePersonKeys = {'userId', 'actorId', 'ownerId', 'senderId'};

Object? menuSpacePayload(Object? value, int Function(int real) opaque) =>
    switch (value) {
      final Map<dynamic, dynamic> row => <String, Object?>{
        for (final entry in row.entries)
          if (_spacePersonKeys.contains(entry.key))
            entry.key as String: switch (entry.value) {
              final int id => opaque(id),
              final String id when int.tryParse(id) != null => opaque(
                int.parse(id),
              ),
              _ => null,
            }
          else if (!_contactKeys.contains(entry.key))
            entry.key as String: menuSpacePayload(entry.value, opaque),
      },
      final List<dynamic> rows => [
        for (final row in rows) menuSpacePayload(row, opaque),
      ],
      _ => value,
    };

Object? menuWithoutContact(Object? value) => switch (value) {
  final Map<dynamic, dynamic> row => <String, Object?>{
    for (final entry in row.entries)
      if (!_contactKeys.contains(entry.key))
        entry.key as String: menuWithoutContact(entry.value),
  },
  final List<dynamic> rows => [for (final row in rows) menuWithoutContact(row)],
  _ => value,
};
