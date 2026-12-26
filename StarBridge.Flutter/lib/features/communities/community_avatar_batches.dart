import 'dart:async';
import 'dart:typed_data';

import 'communities_port.dart';
import 'community_member_avatar_batch_port.dart';

/// The read was never sent: every surface that asked for it is gone.
final class CommunityAvatarUnsent implements Exception {
  const CommunityAvatarUnsent();
}

/// Collects the portraits asked for in one microtask into Host batches.
/// One person and version is read once; later callers join that read.
final class CommunityAvatarBatches {
  CommunityAvatarBatches(this._inReadSlot, {required this.maximumQueued});

  /// Each batch takes one of the cache's physical read slots.
  final Future<List<CommunityMemberAvatar>> Function(
    Future<List<CommunityMemberAvatar>> Function() read,
  )
  _inReadSlot;

  /// Bounds everyone without an answer, so people a batch hands back always
  /// find their place again.
  final int maximumQueued;

  /// One slot stays free for the logo, the banner and chat pictures.
  static const maximumActive = 2;

  final _people = <(String, String, String), _Person>{};
  final _queue = <_Person>[];
  final _paused = <Object>{};

  /// Surfaces that are gone, until one asks again.
  final _gone = Expando<bool>();
  int _active = 0, _generation = 0;
  bool _scheduled = false;

  /// Null means the person has no portrait to show. People of another [group]
  /// never share a batch: one withdrawn reference fails its whole batch. Who
  /// joined another group's read asks again for itself after such a failure.
  Future<Uint8List?> read(
    CommunityMemberAvatarBatchPort port,
    String target,
    String memberRef,
    String? version, {
    Object? group,
  }) {
    final key = (target, memberRef, version ?? '');
    if (_people[key] case final known?) {
      final joined = known.group != group;
      want(target, memberRef, version, group, joined: joined);
      if (!joined) return known.result.future;
      final generation = _generation;
      return known.result.future.then(
        (bytes) => bytes,
        onError: (Object error, StackTrace stack) {
          if (generation != _generation || !retiredReference(error)) {
            Error.throwWithStackTrace(error, stack);
          }
          // Whoever waits here waits on: someone may have joined [group]'s
          // read, and must still get it when [group] hides or closes.
          final waiting = {
            for (final other in known.joined)
              if (!gone(other)) other,
          };
          if (waiting.isEmpty) throw const CommunityAvatarUnsent();
          final again = read(
            port,
            target,
            memberRef,
            version,
            group: waiting.contains(group) ? group : waiting.first,
          );
          for (final other in waiting) {
            want(target, memberRef, version, other, joined: true);
          }
          return again;
        },
      );
    }
    if (_people.length >= maximumQueued) {
      return Future.error(StateError('Avatar read queue is full'));
    }
    final person = _Person(key, port, group);
    _people[key] = person;
    _queue.add(person);
    _schedulePump();
    return person.result.future;
  }

  /// Fails a batch without saying which of its people it means.
  static bool retiredReference(Object error) =>
      error is CommunityFailure && error.code == 'refreshRequired';

  bool gone(Object? group) => group != null && _gone[group] == true;

  /// The surface [group] asks by itself, so it is there.
  void present(Object? group) {
    if (group != null) _gone[group] = null;
  }

  void _schedulePump() {
    if (_scheduled) return;
    _scheduled = true;
    scheduleMicrotask(() {
      _scheduled = false;
      _pump();
    });
  }

  /// Another surface asks for a read that is still open. [joined] when it
  /// waits on another surface's read instead of its own: that may even be the
  /// surface whose batch carries the person.
  void want(
    String target,
    String memberRef,
    String? version,
    Object? group, {
    bool joined = false,
  }) {
    final person = _people[(target, memberRef, version ?? '')];
    if (person == null) return;
    if (joined || person.group != group) person.joined.add(group);
    if (person.wanted.add(group)) _schedulePump();
  }

  /// People only a hidden surface asked for wait unsent until it shows again.
  void pause(Object group, bool paused) {
    if (paused) {
      _paused.add(group);
    } else if (_paused.remove(group)) {
      _schedulePump();
    }
  }

  /// The surface is gone: what only it asked for is not sent any more.
  void release(Object group) {
    _paused.remove(group);
    _gone[group] = true;
    for (final person in _people.values) {
      person.wanted.remove(group);
      person.joined.remove(group);
    }
    for (final person in _queue.toList()) {
      if (person.wanted.isEmpty) _drop(person);
    }
    _schedulePump();
  }

  void _drop(_Person person) {
    _queue.remove(person);
    _people.remove(person.key);
    person.result.completeError(const CommunityAvatarUnsent());
  }

  bool _sendable(_Person person) =>
      person.wanted.any((group) => !_paused.contains(group));

  /// Ends every waiting caller now. Unsent people are never sent and the
  /// answer of a batch already sent is dropped.
  void reset() {
    _generation++;
    final waiting = _people.values.toList();
    _people.clear();
    _queue.clear();
    for (final person in waiting) {
      person.result.completeError(StateError('Expired avatar scope'));
    }
  }

  void _pump() {
    while (_active < maximumActive) {
      final first = _queue.where(_sendable).firstOrNull;
      if (first == null) return;
      final batch = <_Person>[], rest = <_Person>[], refs = <String>{};
      for (final person in _queue) {
        final fits =
            batch.length < CommunityMemberAvatarBatchPort.maximumPeople &&
            _sendable(person) &&
            person.sharesBatchWith(first) &&
            refs.add(person.memberRef);
        (fits ? batch : rest).add(person);
      }
      _queue
        ..clear()
        ..addAll(rest);
      _active++;
      unawaited(_send(batch));
    }
  }

  Future<void> _send(List<_Person> batch) async {
    final generation = _generation;
    try {
      final port = batch.first.port, target = batch.first.target;
      final items = await _inReadSlot(() async {
        // The surfaces may have hidden or closed while this batch waited.
        final unsent = batch.where((person) => !_sendable(person)).toList();
        batch.removeWhere(unsent.contains);
        for (final person in unsent.reversed) {
          person.wanted.isEmpty ? _drop(person) : _queue.insert(0, person);
        }
        if (batch.isEmpty) return const [];
        return port.readMemberAvatars(target, [
          for (final person in batch) person.memberRef,
        ]);
      });
      if (generation != _generation) return;
      if (items.length != batch.length) {
        throw const CommunityFailure('dataInvalid');
      }
      // Without one settled person another round could repeat forever.
      final progressed = items.any(
        (item) =>
            item.status == CommunityMemberAvatarStatus.ok ||
            item.status == CommunityMemberAvatarStatus.none,
      );
      final again = <_Person>[];
      for (final (index, person) in batch.indexed) {
        final item = items[index];
        if (item.status == CommunityMemberAvatarStatus.later && progressed) {
          person.wanted.isEmpty ? _drop(person) : again.add(person);
          continue;
        }
        _people.remove(person.key);
        switch (item.status) {
          case CommunityMemberAvatarStatus.ok:
          case CommunityMemberAvatarStatus.none:
            person.result.complete(item.bytes);
          case CommunityMemberAvatarStatus.failed:
          case CommunityMemberAvatarStatus.later:
            person.result.completeError(const CommunityFailure('unavailable'));
        }
      }
      _queue.insertAll(0, again);
    } catch (error, stack) {
      if (generation != _generation) return;
      for (final person in batch) {
        _people.remove(person.key);
        person.result.completeError(error, stack);
      }
    } finally {
      _active--;
      _pump();
    }
  }
}

final class _Person {
  _Person(this.key, this.port, this.group);
  final (String, String, String) key;
  final CommunityMemberAvatarBatchPort port;
  final Object? group;
  late final wanted = <Object?>{group};

  /// Those of [wanted] that ask again when this batch fails on someone else.
  final joined = <Object?>{};
  final result = Completer<Uint8List?>();
  String get target => key.$1;
  String get memberRef => key.$2;
  bool sharesBatchWith(_Person other) =>
      identical(port, other.port) &&
      target == other.target &&
      group == other.group;
}
