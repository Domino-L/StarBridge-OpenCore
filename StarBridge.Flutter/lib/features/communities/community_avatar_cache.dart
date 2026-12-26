import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals, visibleForTesting;

import 'communities_port.dart';
import 'community_avatar_batches.dart';
import 'community_image_decoder.dart';
import 'community_member_avatar_batch_port.dart';
import 'community_workspace_port.dart';
import 'community_own_avatar.dart';

/// Owned by one authorized organization workspace, not by an individual tab.
/// Reuse requires the same authorized opaque member reference and image version,
/// never a display name or a matching picture belonging to a different user.
class CommunityAvatarCache {
  CommunityAvatarCache({this.now = DateTime.now})
    : images = CommunityImageDecodeCache(now: now, capacity: decodedFrames);
  final DateTime Function() now;
  final _entries = <(String, String), _CommunityAvatarRead>{};
  final _byteSizes = <(String, String), int>{};
  final _retryAt = <(String, String), DateTime>{};
  int _retainedBytes = 0;
  @visibleForTesting
  int get retainedPictures => _entries.length + _held.length;
  @visibleForTesting
  int get retainedBytes => _retainedBytes;
  static const _maximumRetainedBytes = 16 * 1024 * 1024;
  static const maximumEntries = 256, _maximumActive = 3;
  // Not tied to the entry limit: more kept pictures must not mean more
  // queued reads.
  static const _maximumQueued = 96 - _maximumActive;
  // Missing content versions cannot certify an unchanged portrait forever.
  static const unversionedLifetime = Duration(minutes: 1);

  /// A replaced picture stays displayable this long after its last good read.
  static const heldLifetime = Duration(minutes: 10);

  /// Member pictures whose next read has not settled yet, by member. Display
  /// only: never fresh, and gone as soon as that read gives an answer.
  final _held = <String, _HeldPortrait>{};
  Timer? _heldExpiry;

  /// Last good read of the pictures without a content version, by member. Kept
  /// after eviction too: a row may still be showing its own copy.
  final _unversioned = <String, DateTime>{};
  final _watchers = <void Function(String memberRef)>{};

  /// The relay refused a portrait read to the reader, whichever surface
  /// ([member]'s group) asked for it.
  void Function(String code, Object? group)? onDenied;

  /// A read delivered [bytes] for a member. A list keeping its own copy of a
  /// picture without a content version must show these instead.
  void Function(String memberRef, Uint8List bytes)? onPortrait;
  late final _batches = CommunityAvatarBatches(
    (read) => _read(read, _generation),
    maximumQueued: _maximumQueued,
  );

  /// Tells a view that a shown portrait must leave the screen now. Returns
  /// the way to stop listening.
  void Function() watchWithdrawals(void Function(String memberRef) watcher) {
    _watchers.add(watcher);
    return () => _watchers.remove(watcher);
  }

  bool isFresh(String identity, String? version) {
    final key = (identity, version ?? '');
    final expires = _retryAt[key];
    return _entries.containsKey(key) &&
        _byteSizes.containsKey(key) &&
        (expires == null || now().isBefore(expires));
  }

  /// Decoded portraits (about 36 KB each at 96 px), so a large member list
  /// scrolled back shows already seen avatars in the same frame.
  static const decodedFrames = 256;
  final _waiting = <Completer<void>>[];
  CommunityImageDecodeCache images;
  int _generation = 0, _active = 0;
  bool _disposed = false;

  /// Downloadable decorations share the existing physical media budget without
  /// becoming avatar cache entries. Retiring a view cannot release active IO.
  Future<Uint8List?> readUncachedMedia(Future<Uint8List?> Function() read) =>
      _read(read, _generation);

  Future<Uint8List?> get(
    String identity,
    String? version,
    Future<Uint8List?> Function() read, {
    bool retry = false,
  }) => _get(identity, version, read, retry: retry);

  /// [portrait] entries belong to the member rows: their picture is held while
  /// it is read again. Only [pooled] reads take a physical slot of their own.
  Future<Uint8List?> _get(
    String identity,
    String? version,
    Future<Uint8List?> Function() read, {
    bool retry = false,
    bool portrait = false,
    bool pooled = true,
    Object? group,
    void Function(bool joined)? want,
  }) {
    if (_disposed) return Future.error(StateError('Disposed avatar scope'));
    final key = (identity, version ?? '');
    final retryAt = _retryAt[key];
    if (retry || retryAt != null && !now().isBefore(retryAt)) _replace(key);
    final existing = _entries.remove(key);
    if (existing != null) {
      _entries[key] = existing;
      if (!portrait) return existing.future;
      existing.portrait = true;
      want?.call(existing.group != group);
      return _join(
        key,
        existing,
        group,
        () => _get(
          identity,
          version,
          read,
          portrait: true,
          pooled: pooled,
          group: group,
          want: want,
        ),
      );
    }
    while (_entries.length + _held.length >= maximumEntries) {
      _evictOldest();
    }
    final generation = _generation;
    final entry = _CommunityAvatarRead()
      ..portrait = portrait
      ..group = group;
    Future<Uint8List?> run() async {
      if (entry.retired) return null;
      return await read();
    }

    entry.future =
        (pooled ? _read(run, _generation) : _scoped(run, _generation)).then(
          (bytes) {
            if (entry.retired) return null;
            // A cleared, evicted or retried request must not charge a newer entry.
            if (!identical(_entries[key], entry)) return bytes;
            final held = entry.portrait ? _held[identity] : null;
            // The same unversioned bytes keep their object, so nothing decodes
            // or fades again.
            final shown =
                bytes != null &&
                    held != null &&
                    held.version == key.$2 &&
                    listEquals(held.bytes, bytes)
                ? held.bytes
                : bytes;
            if (entry.portrait) {
              bytes != null
                  ? _releaseHeld(identity)
                  : _withdraw(identity, except: key);
              bytes != null && key.$2.isEmpty
                  ? _unversioned[identity] = now()
                  : _unversioned.remove(identity);
            }
            final size = shown?.lengthInBytes ?? 0;
            entry
              ..bytes = shown
              ..readAt = now();
            _byteSizes[key] = size;
            if (key.$2.isEmpty) {
              _retryAt[key] = now().add(unversionedLifetime);
            }
            _retainedBytes += size;
            while (_retainedBytes > _maximumRetainedBytes &&
                _entries.isNotEmpty) {
              _evictOldest();
            }
            if (entry.portrait && shown != null) {
              onPortrait?.call(identity, shown);
            }
            return shown;
          },
          onError: (Object error, StackTrace stack) {
            if (entry.retired) {
              // The person is gone, but a refusal is about the reader.
              if (portrait &&
                  generation == _generation &&
                  error is CommunityFailure &&
                  _refused.contains(error.code)) {
                onDenied?.call(error.code, group);
              }
              return null;
            }
            if (identical(_entries[key], entry) &&
                error is CommunityAvatarUnsent) {
              _remove(key);
            } else if (identical(_entries[key], entry)) {
              _retryAt[key] = now().add(const Duration(seconds: 10));
              if (entry.portrait &&
                  error is CommunityFailure &&
                  _withdrawing.contains(error.code)) {
                _withdraw(identity, except: key);
              }
            }
            if (portrait &&
                generation == _generation &&
                error is CommunityFailure &&
                _denied.contains(error.code)) {
              onDenied?.call(error.code, group);
            }
            Error.throwWithStackTrace(error, stack);
          },
        );
    _entries[key] = entry;
    return entry.future;
  }

  /// One person who left fails the whole batch of the list that asked. That
  /// says nothing about the others, so whoever joined asks again for itself.
  /// The list that asked keeps the wait after its own failed read.
  Future<Uint8List?> _join(
    (String, String) key,
    _CommunityAvatarRead entry,
    Object? group,
    Future<Uint8List?> Function() again,
  ) {
    if (_byteSizes.containsKey(key) || entry.group == group) {
      return entry.future;
    }
    final generation = _generation;
    return entry.future.then(
      (bytes) => bytes,
      onError: (Object error, StackTrace stack) {
        if (_disposed ||
            generation != _generation ||
            !CommunityAvatarBatches.retiredReference(error)) {
          Error.throwWithStackTrace(error, stack);
        }
        if (_batches.gone(group)) throw const CommunityAvatarUnsent();
        if (identical(_entries[key], entry)) _remove(key);
        return again();
      },
    );
  }

  /// Explicit person retirement only. Ordinary eviction/retry keep their
  /// historical Future semantics and do not mark an entry retired.
  void retire(String identity, String? version) {
    final key = (identity, version ?? '');
    final entry = _entries[key];
    if (entry == null) return;
    entry.retired = true;
    _remove(key);
  }

  void _remove((String, String) key) {
    _entries.remove(key);
    _retryAt.remove(key);
    _retainedBytes -= _byteSizes.remove(key) ?? 0;
  }

  // The relay's own answer that this picture may not be shown any more.
  static const _withdrawing = {'notFound', ..._denied};

  static const _denied = {..._refused, 'refreshRequired'};
  static const _refused = {'notAllowed', 'identityUnavailable'};

  /// Takes the entry out for another read, keeping a member's picture shown.
  void _replace((String, String) key) {
    final entry = _entries[key], bytes = entry?.bytes;
    _remove(key);
    if (entry == null || !entry.portrait || bytes == null) return;
    final identity = key.$1, readAt = entry.readAt!;
    final held = _held[identity];
    if (held != null && held.readAt.isAfter(readAt)) return;
    _releaseHeld(identity);
    _held[identity] = (version: key.$2, bytes: bytes, readAt: readAt);
    _retainedBytes += bytes.lengthInBytes;
    _scheduleHeldExpiry();
  }

  void _releaseHeld(String identity) {
    final held = _held.remove(identity);
    if (held == null) return;
    _retainedBytes -= held.bytes.lengthInBytes;
    _scheduleHeldExpiry();
  }

  void _evictOldest() => _held.isNotEmpty
      ? _releaseHeld(_held.keys.first)
      : _remove(_entries.keys.first);

  bool _displayable(DateTime readAt) {
    final age = now().difference(readAt);
    return !age.isNegative && age < heldLifetime;
  }

  void _scheduleHeldExpiry() {
    _heldExpiry?.cancel();
    _heldExpiry = null;
    if (_held.isEmpty) return;
    final first = _held.values
        .map((held) => held.readAt)
        .reduce((a, b) => b.isBefore(a) ? b : a);
    final left = heldLifetime - now().difference(first);
    _heldExpiry = Timer(left.isNegative ? Duration.zero : left, () {
      _heldExpiry = null;
      final expired = [
        for (final MapEntry(:key, :value) in _held.entries)
          if (!_displayable(value.readAt)) key,
      ];
      expired.forEach(_releaseHeld);
      expired.forEach(_unversioned.remove);
      _scheduleHeldExpiry();
      expired.forEach(_announceWithdrawal);
    });
  }

  /// The roster could not be read again: pictures without a content version
  /// leave every surface once nothing confirmed them for [heldLifetime].
  void expireUnconfirmed() {
    final expired = [
      for (final MapEntry(:key, :value) in _unversioned.entries)
        if (!_displayable(value)) key,
    ];
    for (final identity in expired) {
      _unversioned.remove(identity);
      if (_held[identity] case final held? when !_displayable(held.readAt)) {
        _releaseHeld(identity);
      }
      if (_entries[(identity, '')]?.bytes != null) _remove((identity, ''));
      _announceWithdrawal(identity);
    }
  }

  void _announceWithdrawal(String identity) {
    for (final watcher in _watchers.toList()) {
      watcher(identity);
    }
  }

  void _withdraw(String identity, {(String, String)? except}) {
    _releaseHeld(identity);
    _unversioned.remove(identity);
    for (final key in _entries.keys.toList()) {
      if (key.$1 == identity && key != except) retire(key.$1, key.$2);
    }
    _announceWithdrawal(identity);
  }

  /// This member has no portrait for the reader any more.
  void drop(String memberRef) {
    if (_held.containsKey(memberRef) ||
        _entries.keys.any((key) => key.$1 == memberRef)) {
      _withdraw(memberRef);
    }
  }

  /// The previous picture of a member whose next read is still open.
  Uint8List? held(String memberRef) {
    final held = _held[memberRef];
    return held != null && _displayable(held.readAt) ? held.bytes : null;
  }

  /// What a row can show in this very frame, without waiting for [member].
  Uint8List? portrait(Object port, CommunityWorkspaceMember member) {
    final own = ownMemberAvatarBytes(port, member);
    if (own != null) return own;
    if (!member.hasAvatar) return null;
    final version = member.avatarVersion ?? '';
    final entry = _entries[(member.memberRef, version)];
    final bytes = entry?.bytes;
    return bytes != null && (version.isNotEmpty || _displayable(entry!.readAt!))
        ? bytes
        : held(member.memberRef);
  }

  /// Holds pictures of other versions. True when an unversioned picture has
  /// outlived its minute and must be read again.
  bool outdated(String memberRef, String? version) {
    final key = (memberRef, version ?? '');
    for (final other in _entries.keys.toList()) {
      if (other.$1 == memberRef &&
          other != key &&
          _entries[other]!.portrait &&
          _entries[other]!.bytes != null) {
        _replace(other);
      }
    }
    final expires = _retryAt[key];
    if (_entries[key]?.bytes == null ||
        expires == null ||
        now().isBefore(expires)) {
      return false;
    }
    _replace(key);
    return true;
  }

  /// True when a row must ask for its picture again: the unversioned minute or
  /// the wait after a failed read is over.
  bool due(String memberRef, String? version) {
    if (outdated(memberRef, version)) return true;
    final key = (memberRef, version ?? '');
    final retryAt = _retryAt[key];
    return _entries.containsKey(key) &&
        retryAt != null &&
        !now().isBefore(retryAt);
  }

  /// Another surface already asked for a newer picture than [shown].
  bool superseded(String memberRef, String? version, Uint8List? shown) {
    final entry = _entries[(memberRef, version ?? '')];
    return shown != null && entry != null && !identical(entry.bytes, shown);
  }

  /// Portraits only the hidden surface [group] asked for wait for its return.
  void pausePortraits(Object group, bool paused) =>
      _batches.pause(group, paused);

  /// The surface [group] is gone; what only it still waits for is not read.
  void releasePortraits(Object group) => _batches.release(group);

  bool readsBatches(CommunityWorkspacePort port) => _batchPort(port) != null;

  static CommunityMemberAvatarBatchPort? _batchPort(Object port) =>
      port is CommunityMemberAvatarBatchPort && port.memberAvatarBatchAvailable
      ? port
      : null;

  Future<Uint8List?> member(
    CommunityWorkspacePort port,
    String target,
    CommunityWorkspaceMember member, {
    bool retry = false,
    Object? group,
  }) {
    if (_disposed) return Future.error(StateError('Disposed avatar scope'));
    final own = ownMemberAvatarBytes(port, member);
    if (own != null) {
      // Same key as the own chat messages; a new account picture is a new key.
      return _get(
        '${member.memberRef}:current-account',
        ownMemberAvatarVersion(port, member),
        () async => own,
        pooled: false,
      );
    }
    outdated(member.memberRef, member.avatarVersion);
    final generation = _generation, batches = _batchPort(port);
    _batches.present(group);
    return _get(
      member.memberRef,
      member.avatarVersion,
      batches != null
          ? () => _batches.read(
              batches,
              target,
              member.memberRef,
              member.avatarVersion,
              group: group,
            )
          : () => assembleCommunityMedia(
              (offset, version) => port.readMedia(
                target,
                'avatar',
                memberRef: member.memberRef,
                offset: offset,
                version: version,
              ),
              'avatar',
              memberRef: member.memberRef,
              checkCurrent: () => _checkScope(generation),
            ),
      retry: retry,
      portrait: true,
      pooled: batches == null,
      group: group,
      want: (joined) => _batches.want(
        target,
        member.memberRef,
        member.avatarVersion,
        group,
        joined: joined,
      ),
    );
  }

  void _checkScope(int generation) {
    if (_disposed || generation != _generation) {
      throw StateError('Expired avatar scope');
    }
  }

  Future<Uint8List?> _scoped(
    Future<Uint8List?> Function() read,
    int generation,
  ) async {
    _checkScope(generation);
    final value = await read();
    _checkScope(generation);
    return value;
  }

  Future<T> _read<T>(Future<T> Function() read, int generation) async {
    void current() => _checkScope(generation);

    current();
    if (_active >= _maximumActive) {
      if (_waiting.length >= _maximumQueued) {
        throw StateError('Avatar read queue is full');
      }
      final ready = Completer<void>();
      _waiting.add(ready);
      await ready.future;
    } else {
      _active++;
    }
    try {
      current();
      final value = await read();
      current();
      return value;
    } finally {
      if (_waiting.isEmpty) {
        _active--;
      } else {
        _waiting.removeAt(0).complete();
      }
    }
  }

  void clear() {
    _generation++;
    _heldExpiry?.cancel();
    _heldExpiry = null;
    _held.clear();
    _unversioned.clear();
    _entries.clear();
    _byteSizes.clear();
    _retryAt.clear();
    _retainedBytes = 0;
    images.dispose();
    images = CommunityImageDecodeCache(now: now, capacity: decodedFrames);
    _batches.reset();
  }

  /// Reference renewal may keep verified, versioned bytes, never an old
  /// request or a failed entry tied to the previous access ref. A member's
  /// unversioned picture is only held until its next read.
  void retainCompleted() {
    _generation++;
    for (final key in _entries.keys.toList()) {
      if ((_byteSizes[key] ?? 0) == 0) {
        _remove(key);
      } else if (key.$2.isEmpty) {
        _replace(key);
      }
    }
    _batches.reset();
  }

  void dispose() {
    clear();
    _disposed = true;
    _watchers.clear();
    images.dispose();
  }
}

typedef _HeldPortrait = ({String version, Uint8List bytes, DateTime readAt});

final class _CommunityAvatarRead {
  late final Future<Uint8List?> future;
  bool retired = false, portrait = false;

  /// The list whose batch carries this read.
  Object? group;

  /// Set once the read delivered a picture.
  Uint8List? bytes;
  DateTime? readAt;
}
