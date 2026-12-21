import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../platform/bridge/bridge_account_access.dart';
import '../../platform/bridge/bridge_client_session.dart';
import 'community_sharing.dart';
import 'event_scope_editor.dart';
import 'event_sharing_settings.dart';
import 'event_save_settlement.dart';
import 'event_conflict_settlement.dart';
export 'event_save_settlement.dart' show EventSaveBasis, EventSaveOutcome;
import 'sharing_consent_view.dart';
import 'event_sharing_payload.dart';
import 'privacy_editor_queue.dart';
export 'event_instant_editor.dart';
export 'event_sharing_payload.dart';

final class EventSharingController extends ChangeNotifier {
  EventSharingController(this.session, {this.scmOnly}) {
    scmOnly?.addListener(notifyListeners);
    _subscription = session.events.listen((event) {
      if (event.name == 'account.changed' ||
          event.name == 'bootstrap.invalidated') {
        changes.retire();
        _epoch++;
        eventSaveLedgers[session] = null;
        eventSettlementNotices[session] = null;
        snapshot = null;
        _widening = EventWidening.unknown;
        targets = null;
        _ownerKey = null;
        error = null;
        busy = false;
        notifyListeners();
        unawaited(refresh());
      }
    });
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      // The relay keeps event sharing only for linked accounts; rechecking a
      // SCM-only account every 15 seconds would only repeat the same refusal.
      if (scmOnlyUnavailable) return;
      unawaited(refresh());
    });
    unawaited(refresh());
  }
  final changes = PrivacyEditorQueue<Map<String?, EventSharingChoice>>();
  final BridgeClientSession session;

  /// True for a SCM account without a linked legacy account.
  final ValueListenable<bool>? scmOnly;
  late final StreamSubscription _subscription;
  late final Timer _timer;
  int _epoch = 0;
  Future<void>? _refreshing;
  int? _refreshEpoch;
  bool _closed = false, busy = false;
  String? error;
  String? _ownerKey;
  String? get accountKey => _ownerKey;

  /// The account is SCM-only and the relay refused it, so this is not a
  /// passing failure.
  bool get scmOnlyUnavailable =>
      error == 'events.identity_unavailable' && scmOnly?.value == true;
  String state = 'inactive';
  EventWidening _widening = EventWidening.unknown;
  EventWidening get widening => _widening;
  bool _consentReadbackConfirmed = false;
  List<dynamic> get _communityRows =>
      (snapshot?['settings'] as Map?)?['communities'] as List? ?? const [];

  bool hasCommunityRow(String code) => _communityRows.any(
    (row) => (row['code'] as String).toLowerCase() == code.toLowerCase(),
  );

  bool hasCommunityChoice(CommunitySharingTarget target) => _communityRows.any(
    (row) =>
        (row['code'] as String).toLowerCase() == target.code.toLowerCase() &&
        row['joinedAt'] == target.joinedAt,
  );

  Future<bool> saveJoinedCommunityChoice(
    CommunitySharingTarget target,
    EventSharingChoice next, {
    Future<bool> Function()? membershipCurrent,
    bool preserveExisting = false,
    bool Function(int)? acceptRevision,
    bool Function()? beforeWrite,
    int? expectedPublicationRevision,
    int? basisRevision,
  }) async {
    await refresh();
    final observed = snapshot?['revision'];
    if (membershipCurrent != null && !await membershipCurrent()) return false;
    if (!canEdit) return false;
    if (acceptRevision != null) {
      if (observed is! int || snapshot!['revision'] != observed) return false;
    }
    final current = targets!.communities
        .where((row) => row.matches(target.choice()))
        .firstOrNull;
    if (current == null) return false;
    final revisionAccepted =
        acceptRevision == null || acceptRevision(observed as int);
    final missingRowOnly =
        preserveExisting || expectedPublicationRevision != null;
    if ((missingRowOnly && hasCommunityChoice(current)) ||
        (hasCommunityChoice(current) && choice(current.code) == next)) {
      return true;
    }
    if (!revisionAccepted) return false;
    // No await before _saveChoices: this is the same snapshot used by its CAS.
    final revision = snapshot!['revision'] as int;
    if (revision > 0 && !authorizesEventDefaults(snapshot!, targets!)) {
      return true;
    }
    return _saveChoices(
      {current.code: next},
      basisRevision: basisRevision,
      allowPublicationEnable: revision == 0,
      omitUnconfirmedCommunities: true,
      beforeWrite: beforeWrite,
      expectedPublicationRevision: expectedPublicationRevision,
    );
  }

  Map<String, Object?>? snapshot;
  CommunitySharingTargets? targets;
  bool get canEdit =>
      !busy &&
      snapshot != null &&
      targets != null &&
      (error == null ||
          error == 'events.server_upgrade_required' ||
          sharingBlockedKey(error) != null);
  EventSharingChoice choice(String? code) {
    final stored = _storedChoice(code);
    return snapshot?['publicationEnabled'] == true
        ? stored
        : stored.copyWith(enabled: false);
  }

  EventSharingChoice _storedChoice(String? code) {
    final settings = snapshot?['settings'] as Map?;
    if (settings == null) return EventSharingChoice.unconfirmed;
    if (code == null) {
      return EventSharingChoice.fromJson((settings['room'] as Map).cast());
    }
    final target = targets!.communities.singleWhere((t) => t.code == code);
    for (final row in settings['communities'] as List) {
      if ((row['code'] as String).toLowerCase() == code.toLowerCase() &&
          row['joinedAt'] == target.joinedAt) {
        return EventSharingChoice.fromJson((row['choice'] as Map).cast());
      }
    }
    return EventSharingChoice.unconfirmed;
  }

  Future<Map<String, Object?>> _request(
    String name,
    Map<String, Object?> payload,
    int epoch, {
    bool Function()? beforeWrite,
  }) async {
    if (!session.hostCapabilities.contains('eventSharing.settings')) {
      throw const BridgeClientException('events.unavailable');
    }
    final account = await session.request(
      'account.getCurrent',
      payload: const {'schemaVersion': 1},
    );
    if (_closed || epoch != _epoch || !hasRelayAccount(account)) {
      throw const BridgeClientException('events.account_changed');
    }
    final ownerKey =
        '${account.sessionGeneration}:${jsonEncode(account.accountContext?.toJson())}';
    if (eventSaveLedgers[session]?.owner != ownerKey) {
      eventSaveLedgers[session] = null;
    }
    if (_ownerKey != null && _ownerKey != ownerKey) {
      eventSaveLedgers[session] = null;
      snapshot = null;
      _widening = EventWidening.unknown;
      targets = null;
      _ownerKey = null;
      throw const BridgeClientException('events.account_changed');
    }
    if (name == 'eventSharing.save' && _ownerKey == null) {
      throw const BridgeClientException('events.account_changed');
    }
    if (beforeWrite?.call() == false) {
      throw const BridgeClientException('events.account_changed');
    }
    final response = await session.request(
      name,
      payload: payload,
      accountContext: account.accountContext,
    );
    if (_closed ||
        epoch != _epoch ||
        response.sessionGeneration != account.sessionGeneration ||
        jsonEncode(response.accountContext?.toJson()) !=
            jsonEncode(account.accountContext?.toJson())) {
      throw const BridgeClientException('events.account_changed');
    }
    _ownerKey = ownerKey;
    return response.payload;
  }

  static Map<String, Object?> validate(Map<String, Object?> payload) =>
      validateEventSharingPayload(payload);

  Future<void> refresh() {
    if (_refreshing != null && _refreshEpoch == _epoch) return _refreshing!;
    if (_closed || busy) return Future<void>.value();
    final epoch = _epoch;
    final task = _refreshCore();
    _refreshEpoch = epoch;
    _refreshing = task;
    unawaited(
      task.whenComplete(() {
        if (_refreshEpoch == epoch) _refreshing = null;
      }),
    );
    return task;
  }

  Future<void> _refreshCore() async {
    if (_closed || busy) return;
    final epoch = _epoch;
    busy = true;
    notifyListeners();
    try {
      final result = await _request('eventSharing.read', const {
        'schemaVersion': 1,
      }, epoch);
      final settings = validate(result);
      final directory = CommunitySharingTargets.fromJson(
        await _request('privacy.communityTargets', const {
          'schemaVersion': 1,
        }, epoch),
      );
      if (_closed || epoch != _epoch) return;
      snapshot = settings;
      targets = directory;
      state = result['state'] as String;
      _widening = EventWidening.values.byName(result['widening'] as String);
      error = null;
    } catch (e) {
      if (!_closed && epoch == _epoch) {
        error = e is BridgeClientException ? e.code : 'events.response_invalid';
      }
    } finally {
      if (!_closed && epoch == _epoch) {
        busy = false;
        notifyListeners();
      }
    }
  }

  Future<void> change(String? code, EventSharingChoice next) async {
    await saveChoices({code: next});
  }

  /// Existing callers keep the boolean contract; the page reads the outcome.
  Future<bool> saveChoices(
    Map<String?, EventSharingChoice> choices, {
    bool omitUnconfirmedCommunities = false,
    Iterable<String>? displayedCodes,
  }) async =>
      await saveChoicesOutcome(
        choices,
        omitUnconfirmedCommunities: omitUnconfirmedCommunities,
        displayedCodes: displayedCodes,
      ) ==
      EventSaveOutcome.saved;

  Future<EventSaveOutcome> saveChoicesOutcome(
    Map<String?, EventSharingChoice> choices, {
    bool omitUnconfirmedCommunities = false,
    Iterable<String>? displayedCodes,
    Map<String, String>? originalMemberships,
    Map<String?, EventSharingChoice>? originalChoices,
    int? originalRevision,
    bool? originalPublicationEnabled,
    EventSaveBasis? basis,
    bool Function()? retryCurrent,
    void Function(int)? retryObserveRevision,
    bool recoveredWithoutBasis = false,
    int? recoveredRevision,
    EventSaveAttempt? attempt,
    void Function() Function()? conflictTermination,
    bool Function()? conflictCurrent,
  }) async {
    final owner = _ownerKey;
    final directory = targets;
    final wrap = retryCurrent == null
        ? eventExplicitSave[session]
        : (_, _, save) => save(retryObserveRevision ?? (_) {}, retryCurrent);
    // Unwrapped editors retain their direct CAS path, including busy admission,
    // row defaults and the absence of an extra settings/directory read.
    if (wrap == null ||
        owner == null ||
        directory == null ||
        snapshot == null) {
      final terminate = conflictTermination?.call();
      final saved = await _saveChoices(
        choices,
        basisRevision: recoveredWithoutBasis
            ? null
            : basis != null
            ? basis.basisRevision
            : originalRevision ?? snapshot?['revision'] as int?,
        allowPublicationEnable: choices.entries.any(
          (entry) =>
              entry.value.effectiveTypes != 0 &&
              (originalPublicationEnabled == false
                      ? 0
                      : (basis?.choices[entry.key] ??
                                originalChoices?[entry.key] ??
                                choice(entry.key))
                            .effectiveTypes) ==
                  0,
        ),
        omitUnconfirmedCommunities: omitUnconfirmedCommunities,
        // A draft may have outlived a membership even without a queue wrapper.
        // Do not create a replacement row from that expired editor's defaults.
        excludedCodes: {
          if (directory != null)
            for (final entry
                in (basis?.memberships ??
                        originalMemberships ??
                        const <String, String>{})
                    .entries)
              if (!directory.communities.any(
                (row) => row.code == entry.key && row.joinedAt == entry.value,
              ))
                entry.key,
        },
      );
      if (!saved && error == 'events.server_upgrade_required') {
        return EventSaveOutcome.serverUpgradeRequired;
      }
      if (!saved && error == 'events.conflict') {
        eventSettlementNotices[session] = true;
        await _settleHostConflict(
          choices,
          () => !_closed && _ownerKey == owner,
          terminate,
          memberships:
              basis?.memberships ??
              originalMemberships ??
              {
                for (final row
                    in directory?.communities ?? <CommunitySharingTarget>[])
                  row.code: row.joinedAt,
              },
        );
        return EventSaveOutcome.conflict;
      }
      return saved ? EventSaveOutcome.saved : EventSaveOutcome.failed;
    }
    final submitted =
        basis ??
        EventSaveBasis(
          revision: originalRevision ?? snapshot!['revision'] as int,
          memberships: recoveredWithoutBasis
              ? {
                  for (final target in directory.communities)
                    target.code: target.joinedAt,
                  ...?originalMemberships,
                }
              : originalMemberships ??
                    {
                      for (final target in directory.communities)
                        target.code: target.joinedAt,
                    },
          choices:
              originalChoices ??
              {
                null: choice(null),
                for (final target in directory.communities)
                  target.code: choice(target.code),
              },
          edits: choices,
        );
    final organizations = {
      for (final entry in submitted.memberships.entries)
        if (submitted.edits.containsKey(entry.key) ||
            displayedCodes?.contains(entry.key) == true)
          CommunitySharingTarget(
            code: entry.key,
            name: entry.key,
            joinedAt: entry.value,
          ): submitted.edits[entry.key],
    };
    eventExplicitDisplayedChoices[organizations] = {
      for (final target in organizations.keys)
        target:
            submitted.choices[target.code] ?? EventSharingChoice.unconfirmed,
    };
    eventExplicitBases[organizations] = submitted;
    final epoch = _epoch;
    final generation = session.activeGeneration;
    var outcome = EventSaveOutcome.stale;
    Future<EventSaveOutcome> save(
      void Function(int) observeRevision,
      bool Function() scopeCurrent,
    ) async {
      bool active() =>
          !_closed &&
          _epoch == epoch &&
          session.activeGeneration == generation &&
          _ownerKey == owner;
      bool current() => scopeCurrent() && active();
      if (!current()) return EventSaveOutcome.stale;
      final reading = _refreshEpoch == _epoch ? _refreshing : null;
      if (reading != null) await reading;
      if (!current()) return EventSaveOutcome.stale;
      await refresh();
      if (!current()) return EventSaveOutcome.stale;
      if (!canEdit) return EventSaveOutcome.failed;
      final expired = {
        for (final entry in submitted.memberships.entries)
          if (!targets!.communities.any(
            (row) => row.code == entry.key && row.joinedAt == entry.value,
          ))
            entry.key,
      };
      final membershipsChanged = !mapEquals(submitted.memberships, {
        for (final row in targets!.communities) row.code: row.joinedAt,
      });
      final revision = snapshot!['revision'] as int;
      final ledger = eventSaveLedgers[session];
      final conflicts = eventConflictScopes[organizations] = <String?>{
        ...?eventInvalidScopes[organizations],
      };
      var conflict = conflicts.isNotEmpty;
      var membershipExpansion = false;
      var narrowing = false;
      var settlingChangedScopes = membershipsChanged;
      final edits = <String?, EventSharingChoice>{};
      for (final entry in submitted.edits.entries) {
        if (eventInvalidScopes[organizations]?.contains(entry.key) == true) {
          continue;
        }
        final baseline =
            submitted.choices[entry.key] ?? EventSharingChoice.unconfirmed;
        final requested = entry.value;
        if (expired.contains(entry.key)) {
          final adds = requested.effectiveTypes & ~baseline.effectiveTypes != 0;
          conflict |= adds;
          membershipExpansion |= adds;
          conflicts.add(entry.key);
          continue;
        }
        final server = choice(entry.key);
        final local =
            ledger?.owner == owner &&
            ledger!.confirms(submitted, entry.key, server, revision);
        // A persisted refusal has only a revision, while positive pending
        // choices keep their existing confirmation gates without a Basis.
        final external = recoveredWithoutBasis
            ? recoveredRevision != null && revision != recoveredRevision
            : server != baseline && !local;
        settlingChangedScopes |= external;
        final additions = requested.effectiveTypes & ~server.effectiveTypes;
        narrowing |= server.effectiveTypes & ~requested.effectiveTypes != 0;
        membershipExpansion |= membershipsChanged && additions != 0;
        // Changed displayed memberships cannot authorize any new audience.
        if (external || membershipsChanged && additions != 0) {
          conflict |= additions != 0;
          if (additions != 0) conflicts.add(entry.key);
          final mask = requested.effectiveTypes & server.effectiveTypes;
          // Retain the authoritative representation when the intersection
          // already matches it (disabled rows may retain selected type bits).
          edits[entry.key] = mask == server.effectiveTypes
              ? server
              : mask == requested.effectiveTypes
              ? requested
              : EventSharingChoice(enabled: mask != 0, selectedTypes: mask);
        } else {
          edits[entry.key] = requested;
        }
      }
      observeRevision(revision);
      eventSettledEdits[organizations] = edits;
      if (attempt != null) {
        attempt.edits = Map.unmodifiable(edits);
        attempt.conflict = conflict;
        attempt.revision = revision;
      }
      // Expired recovery intents must not manufacture replacement membership.
      if (conflicts.isNotEmpty && edits.isEmpty) {
        eventSettlementNotices[session] = true;
        notifyListeners();
        return EventSaveOutcome.conflict;
      }
      // A purely expanding stale editor must not write even row pruning.
      if (membershipExpansion && !narrowing) {
        eventSettlementNotices[session] = true;
        notifyListeners();
        return EventSaveOutcome.conflict;
      }
      final terminate =
          (conflictTermination ?? eventConflictTermination[organizations])
              ?.call();
      final saved = await _saveChoices(
        edits,
        basisRevision: recoveredWithoutBasis ? null : submitted.basisRevision,
        allowPublicationEnable: submitted.edits.entries.any(
          (entry) =>
              entry.value.effectiveTypes != 0 &&
              (submitted.choices[entry.key] ?? EventSharingChoice.unconfirmed)
                      .effectiveTypes ==
                  0,
        ),
        // Preserve ordinary payloads; when reconciling changed scopes, absent
        // untouched rows stay absent instead of acquiring old draft defaults.
        omitUnconfirmedCommunities:
            settlingChangedScopes || omitUnconfirmedCommunities,
        skipUnchanged: basis != null || conflict || retryCurrent != null,
        excludedCodes: expired,
        beforeWrite: current,
      );
      if (!current()) return EventSaveOutcome.stale;
      if (saved || _consentReadbackConfirmed) {
        eventExplicitReadbacks[organizations] = {
          for (final target in organizations.keys)
            if (hasCommunityChoice(target)) target: choice(target.code),
        };
      }
      if (!saved && error == 'events.server_upgrade_required') {
        return EventSaveOutcome.serverUpgradeRequired;
      }
      if (!saved && error == 'events.conflict') {
        conflicts.addAll(submitted.edits.keys);
        eventSettlementNotices[session] = true;
        await _settleHostConflict(
          edits,
          () => (conflictCurrent?.call() ?? scopeCurrent()) && active(),
          terminate,
          memberships: submitted.memberships,
        );
        return EventSaveOutcome.conflict;
      }
      if (conflict) {
        eventSettlementNotices[session] = true;
        if (!saved) await refresh();
        notifyListeners();
      }
      if (!saved) return EventSaveOutcome.failed;
      return conflict ? EventSaveOutcome.conflict : EventSaveOutcome.saved;
    }

    final accepted = await wrap(owner, organizations, (observe, current) async {
      outcome = await save(observe, current);
      // EVSET-2: settlement must distinguish invalidated intent from failure.
      return outcome;
    });
    if (_closed ||
        _epoch != epoch ||
        session.activeGeneration != generation ||
        _ownerKey != owner) {
      return EventSaveOutcome.stale;
    }
    return accepted;
  }

  Future<bool> _saveChoices(
    Map<String?, EventSharingChoice> choices, {
    bool omitUnconfirmedCommunities = false,
    bool Function()? beforeWrite,
    int? expectedPublicationRevision,
    Set<String> excludedCodes = const {},
    bool skipUnchanged = false,
    int? basisRevision,
    bool allowPublicationEnable = true,
  }) async {
    if (!canEdit) return false;
    _consentReadbackConfirmed = false;
    final epoch = _epoch;
    final revision = snapshot!['revision'] as int;
    final wasEnabled = snapshot!['publicationEnabled'] == true;
    final explicitlyOpened =
        allowPublicationEnable &&
        choices.entries.any(
          (entry) =>
              !excludedCodes.contains(entry.key) &&
              entry.value.effectiveTypes != 0 &&
              choice(entry.key).effectiveTypes == 0,
        );
    final mayPublish = wasEnabled || explicitlyOpened;
    // Keep dormant choices verbatim while disabled. On explicit activation only
    // the newly opened scopes may publish; other dormant scopes remain off.
    EventSharingChoice untouched(EventSharingChoice stored) =>
        !wasEnabled && mayPublish ? stored.copyWith(enabled: false) : stored;
    final room = choices[null] ?? untouched(_storedChoice(null));
    final rows = <Map<String, Object?>>[
      // Missing-row publication retains only exact, still-current memberships.
      // Keep their stored representation and order, including code casing.
      if (expectedPublicationRevision != null)
        for (final raw in _communityRows)
          if (targets!.communities.any(
            (target) =>
                target.code.toLowerCase() ==
                    (raw['code'] as String).toLowerCase() &&
                target.joinedAt == raw['joinedAt'],
          ))
            {
              ...(raw as Map).cast<String, Object?>(),
              'choice': untouched(
                EventSharingChoice.fromJson((raw['choice'] as Map).cast()),
              ).toJson(),
            },
      for (final target in targets!.communities)
        if (!excludedCodes.contains(target.code) &&
            (choices.containsKey(target.code) ||
                expectedPublicationRevision == null &&
                    (!omitUnconfirmedCommunities ||
                        hasCommunityChoice(target))))
          {
            'code': target.code,
            'joinedAt': target.joinedAt,
            'choice':
                (choices[target.code] ?? untouched(_storedChoice(target.code)))
                    .toJson(),
          },
    ];
    final settings = {'room': room.toJson(), 'communities': rows};
    final enabled = finalEventPublication(settings, mayPublish);
    final receiptEdits = <EventSaveScope, EventSaveEdit>{
      for (final entry in choices.entries)
        if (!excludedCodes.contains(entry.key) &&
            entry.value != choice(entry.key))
          (
            code: entry.key?.toLowerCase(),
            joinedAt: entry.key == null
                ? null
                : targets!.communities
                      .singleWhere((row) => row.code == entry.key)
                      .joinedAt,
          ): (
            before: choice(entry.key),
            after: entry.value,
          ),
    };
    // Unchanged settings (incl. pruning) skip unless this save opens publication.
    if (skipUnchanged &&
        (wasEnabled || !enabled) &&
        sameEventSettings(settings, snapshot!['settings'])) {
      return true;
    }
    final random = Random.secure();
    final operation = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    busy = true;
    notifyListeners();
    try {
      final result = await _request(
        'eventSharing.save',
        {
          'schemaVersion': 1,
          'expectedRevision': revision,
          'basisRevision': basisRevision,
          'operationId': operation,
          'publicationEnabled': enabled,
          'settings': settings,
          'expectedPublicationRevision': ?expectedPublicationRevision,
        },
        epoch,
        beforeWrite: beforeWrite,
      );
      final value = validate(result);
      final confirmedSettings = value['settings'] as Map;
      if ((value['revision'] as int) <= revision ||
          value['operationId'] != operation ||
          value['publicationEnabled'] !=
              finalEventPublication(confirmedSettings, enabled) ||
          !confirmsEventSharingSettings(settings, confirmedSettings, enabled)) {
        throw const FormatException();
      }
      snapshot = value;
      // A disabled receipt may normalize or remove rows. Chain to the actual
      // confirmed value, and never credit incidental readbacks of other scopes.
      for (final scope in receiptEdits.keys.toList()) {
        final edit = receiptEdits[scope]!;
        final row = (confirmedSettings['communities'] as List)
            .where(
              (row) =>
                  (row['code'] as String).toLowerCase() == scope.code &&
                  row['joinedAt'] == scope.joinedAt,
            )
            .firstOrNull;
        final after = scope.code == null
            ? EventSharingChoice.fromJson(
                (confirmedSettings['room'] as Map).cast(),
              )
            : row == null
            ? EventSharingChoice.unconfirmed
            : EventSharingChoice.fromJson((row['choice'] as Map).cast());
        if (edit.before == after) {
          receiptEdits.remove(scope);
        } else {
          receiptEdits[scope] = (before: edit.before, after: after);
        }
      }
      var ledger = eventSaveLedgers[session];
      if (ledger == null || ledger.owner != _ownerKey) {
        ledger = EventSaveLedger(_ownerKey!);
        eventSaveLedgers[session] = ledger;
      }
      ledger.receipts.add(
        EventSaveReceipt(revision, value['revision'] as int, receiptEdits),
      );
      state = result['state'] as String;
      _widening = EventWidening.values.byName(result['widening'] as String);
      error = null;
      return true;
    } catch (e) {
      if (!_closed && epoch == _epoch) {
        error = e is BridgeClientException
            ? e.code
            : 'events.write_unconfirmed';
        if (error == 'events.server_upgrade_required') {
          _widening = EventWidening.serverUpgradeRequired;
        }
        if (sharingBlockedKey(error) != null) {
          try {
            final result = await _request('eventSharing.read', const {
              'schemaVersion': 1,
            }, epoch);
            final value = validate(result);
            if (!_closed && epoch == _epoch) {
              snapshot = value;
              state = result['state'] as String;
              _widening = EventWidening.values.byName(
                result['widening'] as String,
              );
              _consentReadbackConfirmed = true;
            }
          } on Object {
            // Preserve the refusal if readback cannot confirm narrowing.
          }
        }
      }
      return false;
    } finally {
      if (!_closed && epoch == _epoch) {
        busy = false;
        notifyListeners();
      }
    }
  }

  Future<void> _settleHostConflict(
    Map<String?, EventSharingChoice> edits,
    bool Function() current,
    void Function()? terminate, {
    required Map<String, String> memberships,
  }) => settleEventHostConflict(
    terminate: terminate,
    refresh: refresh,
    current: () => current() && canEdit,
    edits: edits,
    exists: (code) =>
        code == null ||
        targets!.communities.any(
          (row) => row.code == code && row.joinedAt == memberships[code],
        ),
    choice: (code) => snapshot!['publicationEnabled'] == true
        ? choice(code)
        : EventSharingChoice.unconfirmed,
    save: (narrowed) => _saveChoices(
      narrowed,
      allowPublicationEnable: false,
      basisRevision: snapshot!['revision'] as int,
      omitUnconfirmedCommunities: true,
      skipUnchanged: true,
      beforeWrite: current,
    ),
  );
  @override
  void dispose() {
    changes.dispose();
    _closed = true;
    _epoch++;
    _timer.cancel();
    scmOnly?.removeListener(notifyListeners);
    unawaited(_subscription.cancel());
    super.dispose();
  }
}
