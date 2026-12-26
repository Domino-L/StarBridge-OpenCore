import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:starbridge_flutter/app/runtime/community_join_confirm.dart';
import 'package:starbridge_flutter/app/runtime/community_join_pending_store.dart';
import 'package:starbridge_flutter/app/runtime/community_sharing_explicit_save.dart'
    show activityChoice;
import 'package:starbridge_flutter/app/runtime/community_sharing_recovery.dart';
import 'package:starbridge_flutter/features/communities/community_hangar_sharing_port.dart';
import 'package:starbridge_flutter/features/settings/community_join_answer.dart';
import 'package:starbridge_flutter/features/settings/community_join_offer.dart';
import 'package:starbridge_flutter/features/settings/community_sharing.dart';
import 'package:starbridge_flutter/features/settings/event_scope_editor.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_settings.dart';

import '../features/settings/community_join_hangar_choice_test.dart'
    show JoinHangarFixture;
import '../features/settings/community_sharing_test.dart'
    show SharingFixture, membershipTime, target;
import '../features/settings/event_sharing_controller_test.dart' as fixture;
import 'community_join_world.dart' show widensOnOldBasis;

/// Every order there is for one item of the dialog, one after the other, with
/// one rule: what was taken back elsewhere and he has not been shown is not
/// put back by his next press, and what he refused is not lost.
///
/// Every read works or not; every save is done, refused, or done without an
/// answer. Once, at any moment from his first press to the end of his second,
/// the item is changed elsewhere to any other value. Before the second press
/// he may change his tick, and each press is either button. Then everything
/// works again and he presses once more.
///
/// With [Bounds] it can be changed elsewhere twice, also back to what it was,
/// and the list of organizations can fail after the settings were read. That
/// is only possible with a limit to how many reads and saves go wrong in one
/// order; within it, every order is tried.
///
/// With [Again] he leaves the dialog once after a press, while something is
/// not saved, and comes back to it: later in the same run, or after the program
/// was closed and started again, when only his settings, the servers and the
/// file of his choices are left. It can be changed elsewhere meanwhile, and he
/// is asked again with what was not saved ticked, as CommunitySharingFlow does.
///
/// Not in here: another account in between, as nothing of what was not saved is
/// kept then and he is asked as if for the first time; a file that
/// cannot be written, several items disturbed at once. Those are left to
/// community_join_shuffle_test.dart, which picks them at random.
///
/// Everything below the dialog is the application's own; the settings, the
/// ship list, the server's activity and the file are kept in memory. The
/// dialog itself is [_Dialog], a copy of what its state does, so each kind of
/// failure is also in community_join_order_kinds_test.dart, with the real one.
enum Lane { events, hangar, scope }

/// How he comes back to the dialog.
enum Again { never, later, restarted }

/// What became of a save.
enum _Save { done, refused, unconfirmed }

/// Goes through every combination of answers to the questions a run asks.
final class Choices {
  /// The first answers can be given; then only the others change.
  Choices([List<int> given = const []]) : _given = given.length {
    _path.addAll(given);
  }
  final int _given;
  final _path = <int>[], _sizes = <int>[];
  int _at = 0;
  int pick(int size) {
    if (_at == _path.length) {
      _path.add(0);
    }
    if (_at == _sizes.length) _sizes.add(size);
    assert(_sizes[_at] == size, 'A run has to be the same every time.');
    return _path[_at++];
  }

  T of<T>(List<T> values) => values[pick(values.length)];
  bool next() {
    _at = 0;
    while (_path.length > _given && _path.last + 1 == _sizes.last) {
      _path.removeLast();
      _sizes.removeLast();
    }
    if (_path.length == _given) return false;
    _path.last++;
    return true;
  }

  List<int> get path => List.of(_path);
}

final class Orders {
  int runs = 0;

  /// What went wrong, how often, and the shortest run that shows it.
  final wrong = <String, (int, List<String>)>{};
  void add(String what, List<String> log, [int times = 1]) {
    final (count, shortest) = wrong[what] ?? (0, log);
    wrong[what] = (
      count + times,
      log.length < shortest.length ? log : shortest,
    );
  }

  @override
  String toString() => [
    '$runs orders, ${wrong.values.fold(0, (sum, row) => sum + row.$1)} wrong',
    for (final MapEntry(:key, value: (count, log)) in wrong.entries)
      '$count x $key\n    ${log.join('\n    ')}',
  ].join('\n');
}

/// All of them for one item, on several processors at once.
typedef Bounds = ({int changes, int failures, bool lists});
const Bounds every = (changes: 1, failures: 1000, lists: false);

Future<Orders> everyOrder(
  Lane lane, [
  Bounds bounds = every,
  Again again = Again.never,
]) async {
  final starts = [
    for (var start = 0; start < _starts(lane).length; start++)
      for (final known in const [0, 1])
        for (final others in const [0, 1])
          for (final press in const [0, 1]) [start, known, others, press],
  ];
  final all = Orders();
  final parts = await Future.wait([
    for (final given in starts)
      Isolate.run(() => _from(lane, given, bounds, again)),
  ]);
  for (final part in parts) {
    all.runs += part.runs;
    for (final MapEntry(:key, value: (count, log)) in part.wrong.entries) {
      all.add(key, log, count);
    }
  }
  return all;
}

Orders _from(Lane lane, List<int> given, Bounds bounds, Again again) {
  final orders = Orders(), choices = Choices(given);
  do {
    orders.runs++;
    fakeAsync((async) {
      final run = _Run(lane, choices, async, bounds, again);
      IOOverrides.runZoned(run.go, createFile: _MemoryFile.new);
      for (final what in run.wrong) {
        orders.add(what, run.log);
      }
    });
  } while (choices.next());
  return orders;
}

List<int> _starts(Lane lane) => switch (lane) {
  Lane.events => const [0, 15, 47],
  Lane.hangar => const [0, 1],
  Lane.scope => const [0, 3, 15],
};

/// What he sees and presses, as `_CommunitySharingDialogState` has it.
final class _Dialog {
  _Dialog(
    this.confirm,
    this.fields,
    this.hangar,
    this.events, {
    this.locked = false,
  }) {
    shown = confirm.draw(locked: locked);
  }

  /// The four items are saved, and not asked for again.
  final bool locked;
  final JoinConfirm confirm;
  int fields;
  bool hangar;
  EventSharingChoice events;
  late JoinShown shown;
  JoinResult? result;
  bool open = true;

  Future<void> press({required bool nothing}) async {
    if (nothing) {
      fields = 0;
      hangar = false;
      events = events.copyWith(enabled: false);
    }
    final from = shown;
    shown = confirm.draw(locked: locked);
    try {
      result = await confirm.press(
        JoinAnswer(fields: fields, hangar: hangar, events: events),
        from,
      );
    } on Object {
      result = JoinResult()
        ..scope = false
        ..hangar = false
        ..events = false;
    }
    if (result != null && result!.saved) {
      open = false;
      return;
    }
    fields = result?.fields ?? fields;
    hangar = result?.hangarNow ?? hangar;
    events = result?.eventsNow ?? events;
    shown = confirm.draw(locked: locked);
  }
}

final class _Run {
  _Run(this.lane, this.choices, this.async, Bounds bounds, this._comesBack)
    : _changes = bounds.changes,
      _failures = bounds.failures,
      _lists = bounds.lists;
  final bool _lists;

  /// How often it can still be changed elsewhere, and something go wrong.
  int _changes, _failures;
  Again _comesBack;
  final Lane lane;
  final Choices choices;
  final FakeAsync async;
  final log = <String>[];
  final wrong = <String>{};

  /// What the application has read of the item and what it has saved, with an
  /// answer or without one, before it was changed elsewhere.
  int _read = 0, _savedHere = 0, _unanswered = 0;

  /// What of it was taken back elsewhere, by how the application knew it.
  int _hiddenRead = 0, _hiddenSaved = 0, _hiddenUnanswered = 0;
  bool _hadRefused = false;

  /// What it was before it was first changed elsewhere, and whether it has
  /// been changed back to that.
  int? _first;
  bool _back = false;
  void _putBack(int types) => wrong.add(
    'put back${_back ? ' after it was changed there and back' : ''}, '
    'and he was not shown that it was taken back; before that '
    '${types & _hiddenRead != 0
        ? _hadRefused
              ? 'it was read here, after he had refused it'
              : 'it was read here'
        : types & _hiddenSaved != 0
        ? 'it was saved here'
        : types & _hiddenUnanswered != 0
        ? 'it was saved here without an answer'
        : 'it was never known here'}',
  );

  late final _Settings settings;
  late final _Ships ships;
  late fixture.Harness activity;
  late LocalPrivacyController privacy;
  late CommunitySharingRecovery recovery;
  late _Dialog dialog;
  late CommunityJoinPendingStore store;
  final joined = target('B');
  static const _owner = 'owner';

  /// What of the item is taken back elsewhere, and he has not been shown.
  int _hidden = 0;

  /// He refused it, and nobody has shared it again elsewhere since.
  bool _refused = false;
  bool _pressing = false, _healthy = true;
  int _ticked = 0;
  bool _sharesNothing = false;

  /// The item as a set of bits; ships are one.
  int get now => switch (lane) {
    Lane.events => _activity,
    Lane.hangar => ships.selected.contains('B') ? 1 : 0,
    Lane.scope => _row?.fields ?? 0,
  };
  int get _ticks =>
      _closed ??
      switch (lane) {
        Lane.events => dialog.events.effectiveTypes,
        Lane.hangar => dialog.hangar ? 1 : 0,
        Lane.scope => dialog.locked ? dialog.shown.row.fields : dialog.fields,
      };

  /// What he wants and is not saved, while the dialog is closed.
  int? _closed;
  bool get _isShown => switch (lane) {
    Lane.events => dialog.result?.eventsNow != null,
    Lane.hangar => dialog.result?.hangarNow != null,
    Lane.scope => dialog.result?.fields != null,
  };

  CommunitySharingScope? get _row =>
      settings.settings.communities?.where(joined.matches).firstOrNull;
  int get _activity {
    final rows =
        (activity.snapshot['settings'] as Map?)?['communities'] as List?;
    final row = rows?.cast<Map<Object?, Object?>>().firstOrNull;
    final choice = row?['choice'] as Map?;
    return choice?['enabled'] == true ? choice!['selectedTypes'] as int : 0;
  }

  void _write(int value) {
    switch (lane) {
      case Lane.events:
        _writeActivity(value);
      case Lane.hangar:
        ships.revision++;
        value == 1 ? ships.selected.add('B') : ships.selected.remove('B');
      case Lane.scope:
        settings
          ..revision += 1
          ..settings = settings.settings.copyWith(
            communities: [
              target('A').choice(fields: 15),
              (_row ?? joined.choice(fields: 0)).copyWith(fields: value),
            ],
          );
    }
  }

  void _writeActivity(int types) => activity.snapshot = {
    'schemaVersion': 1,
    'revision': (activity.snapshot['revision'] as int) + 1,
    'operationId': '3' * 32,
    'appliedAt': '2026-12-06T00:00:00Z',
    'publicationEnabled': true,
    'settings': {
      'room': {'enabled': false, 'selectedTypes': 47},
      'communities': [
        {
          'code': 'B',
          'joinedAt': joined.joinedAt,
          'choice': {
            'enabled': types != 0,
            'selectedTypes': types == 0 ? 47 : types,
          },
        },
      ],
    },
  };

  /// What it may be changed to elsewhere, at any moment.
  late final List<int> _values;
  void _elsewhere(String when) {
    if (_changes == 0 || _healthy && !_pressing) return;
    final others = [
      for (final value in _values)
        if (value != now) value,
    ];
    final at = choices.pick(others.length + 1);
    if (at == 0) return;
    _changes--;
    final value = others[at - 1], before = now;
    _back = value == _first;
    _first ??= before;
    log.add('elsewhere $before -> $value, $when');
    _write(value);
    final taken = before & ~value & _ticks;
    _hidden = (_hidden | taken) & ~value;
    _hiddenRead = (_hiddenRead | taken & _read) & _hidden;
    _hiddenSaved = (_hiddenSaved | taken & _savedHere) & _hidden;
    _hiddenUnanswered = (_hiddenUnanswered | taken & _unanswered) & _hidden;
    if (value != 0) _refused = false;
  }

  /// Whether the item can be read this time.
  bool _reads() {
    if (_healthy) return true;
    _elsewhere('before it is read');
    final fine = _failures == 0 || choices.pick(2) == 0;
    if (!fine) _failures--;
    if (fine) _read = now;
    log.add(fine ? 'read: $now' : 'cannot be read');
    return fine;
  }

  /// Whether the list of organizations can be read this time.
  bool lists() {
    if (_healthy || !_lists) return true;
    final fine = _failures == 0 || choices.pick(2) == 0;
    if (!fine) _failures--;
    if (!fine) log.add('the organizations cannot be read');
    return fine;
  }

  _Save _saves() {
    if (_healthy) return _Save.done;
    _elsewhere('before it is saved');
    final answer = _failures == 0 ? _Save.done : choices.of(_Save.values);
    if (answer != _Save.done) _failures--;
    log.add('save: ${answer.name}');
    return answer;
  }

  /// After the application has written the item.
  void _wrote(int before, _Save answer) {
    if (answer == _Save.done) {
      _savedHere = now;
    } else {
      _unanswered = now;
    }
    final added = now & ~before;
    if (added == 0) return;
    log.add('written: $before -> $now');
    if (!_pressing || _sharesNothing || added & ~_ticked != 0) {
      wrong.add('shared and not ticked');
    } else if (added & _hidden != 0) {
      _putBack(added & _hidden);
    }
  }

  T _wait<T>(Future<T> Function() run) {
    late T value;
    Object? error;
    var done = false;
    run().then(
      (it) {
        value = it;
        done = true;
      },
      onError: (Object it) {
        error = it;
        done = true;
      },
    );
    async.flushMicrotasks();
    for (var i = 0; !done && i < 600; i++) {
      async.elapse(const Duration(milliseconds: 100));
    }
    if (!done) throw StateError('It never ends.\n${log.join('\n')}');
    if (error != null) throw error!;
    return value;
  }

  void go() {
    _MemoryFile.clear();
    settings = _Settings(this);
    ships = _Ships(this);
    activity = fixture.Harness()
      ..joinedAt = membershipTime
      ..codes.clear()
      ..codes.add('B');
    settings
      ..targets = CommunitySharingTargets(
        primaryFleetCode: 'A',
        communities: [target('A'), joined],
      )
      ..settings = LocalPrivacySettings.editorDefaults.copyWith(
        publicationEnabled: true,
        communities: [target('A').choice(fields: 15)],
      );
    final start = choices.of(_starts(lane));
    _values = switch (lane) {
      Lane.events => const [0, 1, 15, 47],
      Lane.hangar => const [0, 1],
      Lane.scope => const [0, 1, 3, 15],
    };
    if (start != 0) _write(start);
    log.add('starts as $start');
    _connectActivity();
    _start();
    final known = _readAll();
    late final _Dialog face;
    face = _Dialog(
      JoinConfirm(
        recovery,
        _owner,
        joined,
        open: () => face.open,
        offersHangar: true,
        offersEvents: true,
        hangar: lane == Lane.hangar && !known
            ? null
            : ships.selected.contains('B'),
        events: lane == Lane.events && !known
            ? null
            : activityChoice(activity.controller, joined),
      ),
      3,
      true,
      const EventSharingChoice(enabled: true, selectedTypes: 47),
    );
    dialog = face;
    // How the rest of the dialog fares, so that it stays open or not.
    _others = choices.pick(2) == 0;
    log.add(_others ? 'the rest is saved' : 'the rest is not saved');

    _press(1);
    _again();
    if (dialog.open) {
      _healthy = false;
      _pressing = true;
      _elsewhere('while it is open');
      _pressing = false;
      if (choices.pick(2) == 1) _tick();
      _press(2);
    }
    _again();
    // Everything works again.
    _healthy = _others = true;
    if (dialog.open && !_refused) _press(3);
    // The main window reads the settings again after it could not.
    privacy.monitorPublication();
    if (_refused && now != 0) {
      async.elapse(const Duration(minutes: 10));
      if (_refused && now != 0) wrong.add('refused, and shared for good');
    }
    recovery.dispose();
    privacy.dispose();
    activity.controller.dispose();
    async.flushMicrotasks();
  }

  bool _others = true;

  /// The program starts.
  void _start() {
    privacy = LocalPrivacyController(settings);
    store = CommunityJoinPendingStore(File('memory/pending.json'));
    recovery = CommunitySharingRecovery(
      privacy: privacy,
      ready: () => true,
      hangarSharing: ships,
      accountKey: () => _owner,
      pendingStore: store,
      eventController: activity.controller,
      readOwner: () async => _owner,
      acceptOwner: (_) => true,
      currentOwner: () => _owner,
      sessionGeneration: () => 4,
      isDisposed: () => false,
      promptMembership: () => null,
      onChanged: () {},
      asksEvents: true,
    );
  }

  /// Before he is asked. Whether it can be read how the item is.
  bool _readAll() {
    final known = choices.pick(2) == 0;
    if (known) _read = now;
    if (!known) log.add('he could not be told how it is');
    _opening = !known && lane == Lane.events;
    _wait(() async {
      if (!await privacy.refresh(silently: true)) await privacy.refresh();
      await privacy.refreshCommunityTargets();
      await activity.controller.refresh();
      await recovery.restore(_owner);
    });
    _opening = false;
    return known;
  }

  /// He leaves the open dialog and comes back to it.
  void _again() {
    if (_comesBack == Again.never || !dialog.open || choices.pick(2) == 0) {
      return;
    }
    final restarted = _comesBack == Again.restarted;
    _comesBack = Again.never;
    log.add(restarted ? 'the program is closed' : 'he leaves it for later');
    _healthy = true;
    dialog.open = false;
    if (restarted) {
      recovery.dispose();
      privacy.dispose();
      activity.controller.dispose();
    }
    async.flushMicrotasks();
    final key = communityJoinMembership(joined);
    final left = restarted
        ? store.read(_owner)[key]
        : recovery.pendingChoice(key);
    _closed =
        switch (lane) {
          Lane.events => left?.events?.effectiveTypes,
          Lane.hangar => left?.hangar == true ? 1 : 0,
          Lane.scope => left?.scopeFields,
        } ??
        0;
    _hidden &= _closed!;
    _pressing = true;
    _elsewhere('while it is closed');
    _pressing = false;
    if (restarted) {
      activity = fixture.Harness()
        ..joinedAt = membershipTime
        ..codes.clear()
        ..codes.add('B')
        ..snapshot = activity.snapshot;
      _connectActivity();
      _start();
    }
    final known = _readAll();
    // From here as CommunitySharingFlow._show has it.
    final recovered = recovery.isRecovered(key)
        ? recovery.pendingChoice(key)
        : null;
    final row = savedScope(privacy, joined);
    _closed = null;
    if (recovered == null &&
        (row != null || recovery.pendingChoice(key)?.scopeFields == 0)) {
      log.add('he is not asked again');
      return;
    }
    final scopePending = recovered?.scopeFields;
    bool offers(String lane, Object? choice) =>
        recovered == null ||
        choice != null && (scopePending != null || recovered.isPositive(lane));
    final offersEvents = offers('events', recovered?.events);
    final offersHangar = offers('hangar', recovered?.hangar);
    if (lane == Lane.events && !offersEvents ||
        lane == Lane.hangar && !offersHangar) {
      log.add('he is not asked for it again');
      return;
    }
    final hangar = lane == Lane.hangar && !known
        ? null
        : ships.selected.contains('B');
    final events = activityChoice(activity.controller, joined);
    final asksFirst = row == null && !privacy.joinsUnticked(joined);
    final before =
        asksFirst &&
        privacy.joinedBefore(
          joined,
          activity: events?.effectiveTypes.sign == 1,
          hangar: hangar,
        );
    final blank = before || row == null && !asksFirst;
    late final _Dialog face;
    face = _Dialog(
      JoinConfirm(
        recovery,
        _owner,
        joined,
        open: () => face.open,
        offersHangar: offersHangar,
        offersEvents: offersEvents,
        hangar: hangar,
        events: events,
      ),
      recovered?.scopeFields ?? row?.fields ?? (blank ? 0 : 15),
      recovered?.hangar ?? (before ? hangar == true : !blank),
      recovered?.events ??
          events ??
          const EventSharingChoice(enabled: false, selectedTypes: 47),
      locked: scopePending == null && (row?.fields ?? 0) != 0,
    );
    dialog = face;
    // What was not saved is ticked, not what is so now.
    final fromFile = switch (lane) {
      Lane.events => recovered?.events != null,
      Lane.hangar => recovered?.hangar != null,
      Lane.scope => scopePending != null,
    };
    _hidden = fromFile ? _hidden & _ticks : 0;
    log.add('asked again, ticked: $_ticks');
  }

  /// He changes what is ticked: another kind of activity, or all of it.
  void _tick() {
    final before = _ticks;
    switch (lane) {
      case Lane.events:
        final events = dialog.events;
        dialog.events = events.enabled
            ? events.copyWith(selectedTypes: events.selectedTypes ^ 2)
            : events.copyWith(enabled: true);
      case Lane.hangar:
        dialog.hangar = !dialog.hangar;
      case Lane.scope:
        if (dialog.locked) return;
        dialog.fields ^= 1;
    }
    // What he ticks himself just now he has decided just now.
    _hidden &= before;
    log.add('ticks: $_ticks');
    dialog.shown = dialog.confirm.draw(locked: dialog.locked);
  }

  void _press(int count) {
    _sharesNothing = count != 3 && choices.pick(2) == 1;
    if (!_sharesNothing &&
        dialog.fields == 0 &&
        !dialog.hangar &&
        dialog.events.effectiveTypes == 0) {
      return; // Nothing to confirm.
    }
    _ticked = _sharesNothing ? 0 : _ticks;
    log.add(_sharesNothing ? 'press: nothing' : 'press: $_ticked');
    _refused = _ticked == 0 && !(lane == Lane.scope && dialog.locked);
    _hadRefused |= _refused;
    _hidden &= _ticked;
    _healthy = count == 3;
    _pressing = true;
    _wait(() => dialog.press(nothing: _sharesNothing));
    _healthy = true;
    _pressing = false;
    if (dialog.open && _isShown) {
      log.add('shown: $_ticks');
      _hidden = 0;
    }
    if (_refused && now != 0 && !_written) {
      wrong.add('refused, still shared and not written down');
    }
  }

  bool get _written {
    final pending = store.read(_owner)[communityJoinMembership(joined)];
    return switch (lane) {
      Lane.events => pending?.events?.effectiveTypes == 0,
      Lane.hangar => pending?.hangar == false,
      Lane.scope => pending?.scopeFields == 0,
    };
  }

  bool _opening = false;
  void _connectActivity() {
    final mine = lane == Lane.events;
    var before = 0;
    activity
      ..onRequest = (name) {
        if (name == 'eventSharing.read') {
          activity.eventsFailure = !_opening && (!mine || _reads())
              ? null
              : 'events.unavailable';
        } else if (name == 'eventSharing.save') {
          activity.eventsFailure = null;
        }
      }
      ..beforeSave = () async {
        final answer = !mine
            ? _others
                  ? _Save.done
                  : _Save.refused
            : _saves();
        before = _activity;
        final stale =
            activity.writes.last.payload['expectedRevision'] !=
                activity.snapshot['revision'] ||
            widensOnOldBasis(activity);
        activity
          ..failSave = stale || answer == _Save.refused
          ..failCode = stale ? 'events.conflict' : 'events.write_unconfirmed';
        _lost = !stale && answer == _Save.unconfirmed;
      }
      ..afterSave = () {
        if (mine) _wrote(before, _lost ? _Save.unconfirmed : _Save.done);
        if (_lost) activity.eventsFailure = 'events.write_unconfirmed';
      };
  }

  bool _lost = false;
}

/// The settings on this computer.
final class _Settings extends SharingFixture {
  _Settings(this.run);
  final _Run run;
  int? _lease;
  bool get _mine => run.lane == Lane.scope;
  @override
  Future<LocalPrivacySnapshot> read() async {
    if (_mine && !run._reads()) throw StateError('unavailable');
    _lease = revision;
    return super.read();
  }

  @override
  Future<CommunitySharingTargets> readCommunityTargets() async {
    if (_mine && !run.lists()) throw StateError('unavailable');
    return super.readCommunityTargets();
  }

  @override
  Future<LocalPrivacySnapshot> save(LocalPrivacySettings value) async {
    final answer = _mine ? run._saves() : _Save.done;
    if (answer == _Save.refused || _lease != revision) {
      throw StateError('not saved');
    }
    final before = run.now;
    writes++;
    revision++;
    settings = value;
    if (_mine) run._wrote(before, answer);
    if (answer == _Save.unconfirmed) throw StateError('no answer');
    _lease = revision;
    return super.read();
  }
}

final class _Ships extends JoinHangarFixture {
  _Ships(this.run);
  final _Run run;
  final _edits = <String, int>{};
  bool get _mine => run.lane == Lane.hangar;
  @override
  Future<CommunityHangarSharing> readHangarSharing() async {
    if (_mine && !run._reads()) throw StateError('unavailable');
    final editor = await super.readHangarSharing();
    _edits[editor.editRef] = revision;
    return editor;
  }

  @override
  Future<CommunityHangarSharingOutcome> saveHangarSharing(
    String editRef,
    List<String> refs, {
    bool includeImages = false,
  }) async {
    final answer = _mine
        ? run._saves()
        : run._others
        ? _Save.done
        : _Save.refused;
    if (_edits[editRef] != revision) {
      return const CommunityHangarSharingOutcome(
        'rejected',
        error: 'refreshRequired',
      );
    }
    if (answer == _Save.refused) {
      return const CommunityHangarSharingOutcome('unknown');
    }
    final before = run.now;
    final outcome = await super.saveHangarSharing(editRef, refs);
    if (_mine) run._wrote(before, answer);
    return answer == _Save.done
        ? outcome
        : const CommunityHangarSharingOutcome('unknown');
  }
}

/// A file of his choices that is only in memory.
final class _MemoryFile implements File {
  _MemoryFile(this.path);
  static final _files = <String, Uint8List>{};
  @override
  final String path;
  @override
  bool existsSync() => _files.containsKey(path);
  @override
  int lengthSync() => _files[path]!.length;
  @override
  Uint8List readAsBytesSync() => _files[path]!;
  @override
  String readAsStringSync({Encoding encoding = utf8}) =>
      encoding.decode(_files[path]!);
  @override
  void writeAsBytesSync(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) => _files[path] = Uint8List.fromList(bytes);
  @override
  File renameSync(String newPath) {
    _files[newPath] = _files.remove(path)!;
    return _MemoryFile(newPath);
  }

  @override
  void deleteSync({bool recursive = false}) => _files.remove(path);
  @override
  Directory get parent => _MemoryFolder();
  static void clear() => _files.clear();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _MemoryFolder implements Directory {
  @override
  void createSync({bool recursive = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
