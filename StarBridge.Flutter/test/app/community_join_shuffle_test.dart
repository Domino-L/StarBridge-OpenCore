import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/runtime/community_join_pending_store.dart';
import 'package:starbridge_flutter/features/communities/community_hangar_sharing_port.dart';
import 'package:starbridge_flutter/features/settings/community_sharing.dart';
import 'package:starbridge_flutter/features/settings/event_scope_editor.dart';

import '../features/settings/community_sharing_test.dart' show membershipTime;
import 'community_join_world.dart';

const _seeds = int.fromEnvironment('JOIN_SEEDS', defaultValue: 400);
const _steps = 12;

/// Whatever happens in whatever order: nobody sees more than the dialog said,
/// not even between two writes; nothing is called saved that is not; what he
/// refused ends up off, also after a restart; nothing is shared while the
/// people he had singled out cannot be read; and what is unavailable is left
/// alone.
void main() {
  for (var seed = 0; seed < _seeds; seed++) {
    testWidgets('in any order: seed $seed', (tester) async {
      final run = _Run(tester, seed);
      await run.start();
      for (var step = 0; step < _steps; step++) {
        await run.step();
        run.holds();
      }
      await run.finish();
      run.holds();
    });
  }
}

/// What he confirmed, and what the dialog said at that moment.
class _Click {
  _Click({
    required this.items,
    required this.ships,
    required this.activity,
    required this.types,
    required this.audience,
    required this.people,
    required this.nobodyKnown,
  });
  int items;
  bool ships, activity;

  /// Of activity.
  int types;

  /// 'members', 'administrators' or 'nobody'.
  final String audience;

  /// The people he had singled out there, with what they may see.
  final Map<String, (DateTime, int)> people;

  /// Somebody is singled out, and the members cannot be read.
  bool nobodyKnown;
}

class _Run {
  _Run(this.tester, this.seed) : random = Random(seed);
  final WidgetTester tester;
  final int seed;
  final Random random;
  late final JoinWorld w;
  final log = <String>[];

  /// What was seen already, or is by what happened elsewhere.
  Set<String> known = {};
  _Click? click;

  /// What he refused and has not switched on since: items, ships, activity.
  final refused = <String>{};
  var _painted = ('members', <String, (DateTime, int)>{});
  bool _wasAsked = false;

  /// Ships and activity were on, and it was known, when the dialog was drawn.
  bool _drewShips = false, _drewActivity = false;
  final _touched = <String>{};

  /// What comes next, when not left to chance.
  final _next = <Future<void> Function()>[];

  /// He pressed while nothing could be written down, and it may still be so.
  bool _writable = true, _held = false, _unwritten = false;

  T _any<T>(List<T> from) => from[random.nextInt(from.length)];
  bool get _coin => random.nextBool();

  /// The first thing that was wrong. The application may catch what is thrown
  /// at it in the middle of a write, and put right what it did.
  String? _wrong;
  void _fail(String what) =>
      fail(_wrong ??= 'seed $seed: $what\n${log.join('\n')}\nnow: $_seen');
  void holds() {
    if (_wrong case final wrong?) fail(wrong);
  }

  static const _types = {
    'presence': 1,
    'server': 2,
    'ship': 4,
    'location': 8,
    'life': 32,
  };

  /// Each kind of activity by itself.
  Set<String> get _seen => {
    ...w.seen,
    for (final type in _types.values)
      if (w.activityTypes & type != 0) 'activity:$type',
  };

  Future<void> start() async {
    final current = random.nextInt(3) == 0;
    final audience = _any(['members', 'administrators', 'nobody']);
    final people = {
      if (_coin) 'hidden': 0,
      if (_coin) 'named': _any([1, 3]),
    };
    final fields = current ? _any([0, 0, 3]) : _any([0, 3, 15]);
    final row = !current && random.nextInt(4) == 0
        ? null
        : CommunitySharingScope(
            code: 'B',
            joinedAt: current ? membershipTime : '2026-01-01T00:00:00+00:00',
            fields: fields,
            administratorsCanView: audience == 'administrators',
            allMembersCanView: audience == 'members',
            memberOverrides: [
              for (final entry in people.entries)
                singledOut(entry.key, entry.value),
            ],
          );
    final ships = random.nextInt(4) != 0,
        activity = _coin,
        available = random.nextInt(4) != 0;
    log.add(
      'start: ${row?.toJson()}, ships $ships, activity $activity, '
      'ships available $available',
    );
    w = await JoinWorld.start(
      tester,
      row: row,
      members: {'hidden': membershipTime, 'named': membershipTime},
      shipsOn: ships,
      activityOn: activity,
      shipsAvailable: available,
      pending: current
          ? PendingJoinChoice(
              scopeFields: fields == 0 && _coin ? 1 : null,
              hangar: true,
              events: _coin
                  ? const EventSharingChoice(
                      enabled: true,
                      selectedTypes: EventSharingChoice.allTypes,
                    )
                  : null,
            )
          : null,
    );
    known = _seen;
    if (current) await w.openUnsaved();
    _look();
    // Often something is wrong from the first moment on.
    for (final person in ['hidden', 'named']) {
      if (_coin) {
        _elsewhere('$person joins again', () => w.personRejoins(person));
      }
    }
    if (_coin) {
      _elsewhere('members unreadable', () => w.port.membersReadable = false);
    }
    if (_coin) _elsewhere('ship answer', _shipAnswer);
    w.wrote = _check;
    // Activity is not switched off at once. While that is tried again, and
    // something was saved elsewhere, he refuses the rest as well.
    if (random.nextInt(4) == 0) {
      _next.addAll([
        () async {
          _elsewhere('activity is on, and cannot be saved', () {
            w.activityElsewhere(true);
            refused.remove('events');
            w.activityFails = true;
          });
          await _tickSome();
          for (final (key, on) in [
            ('1', true),
            ('hangar', true),
            ('events', false),
          ]) {
            if (w.offers(key)) await w.tick(key, on);
          }
          _paint();
          await _press('confirm');
        },
        () async {
          final slow = Duration(milliseconds: 500 + random.nextInt(4000));
          w.activityPause = Future.delayed(slow);
          for (var i = 0; i < 60 && w.activityPause != null; i++) {
            await tester.pump(const Duration(milliseconds: 500));
          }
          final fails = _coin;
          _elsewhere('tried again, takes $slow, fails $fails', () {
            w.activityFails = fails;
            w.activityElsewhere(true);
            refused.remove('events');
          });
          await _press('none');
          w.activityFails = false;
        },
      ]);
    }
    // He refuses, not all of it succeeds, and then he shares after all.
    if (random.nextInt(4) == 0) {
      _next.addAll([
        () async {
          _elsewhere('not everything works', () {
            w.port.membersReadable = false;
            w.ships.outcome = const CommunityHangarSharingOutcome('unknown');
          });
          await _press('none');
        },
        () async => _elsewhere('members readable', () {
          w.port.membersReadable = true;
        }),
        () async {
          await _tickSome();
          await _press('confirm');
        },
      ]);
    }
  }

  void _shipAnswer() {
    w.ships.outcome = _any(const [
      CommunityHangarSharingOutcome('accepted'),
      CommunityHangarSharingOutcome('unknown'),
      CommunityHangarSharingOutcome('unknown'),
      CommunityHangarSharingOutcome('rejected', error: 'membershipChanged'),
    ]);
    log.add('    answers ${w.ships.outcome.status} ${w.ships.outcome.error}');
  }

  /// Who sees what he confirms when the dialog says nothing more about it.
  void _paint() {
    final rows = w.h.controller.savedSettings?.communities ?? const [];
    final own = rows.where(w.joined.matches).firstOrNull;
    final row = own ?? rows.where((row) => row.code == 'B').firstOrNull;
    _painted = (
      row == null || row.allMembersCanView
          ? 'members'
          : row.administratorsCanView
          ? 'administrators'
          : 'nobody',
      {
        // Those of an earlier membership of his see nothing at first.
        for (final rule in row?.memberOverrides ?? const [])
          rule.accountId as String: (
            DateTime.parse(rule.joinedAt as String),
            own == null ? 0 : rule.fields as int,
          ),
      },
    );
  }

  /// Refusals are carried out as before; whatever was only in memory is not.
  Future<void> _restart([Future<void> Function()? run]) async {
    log.add('restart');
    await (run ?? w.restart)();
    if (_unwritten) refused.clear();
    _unwritten = false;
    _writable = true;
    _wasAsked = false;
  }

  void _look() {
    if (w.asked && !_wasAsked) {
      _paint();
      _draw();
    }
    _wasAsked = w.asked;
  }

  void _draw() {
    _drewShips =
        w.sharesShips &&
        w.offers('hangar') &&
        w.ships.readable &&
        !refused.contains('hangar');
    _drewActivity =
        w.sharesActivity && w.offers('events') && !refused.contains('events');
  }

  bool _allowed(String entry) {
    final click = this.click;
    if (click == null || click.nobodyKnown) return false;
    if (entry == 'ships') return click.ships;
    if (entry == 'activity') return click.activity;
    final [person, item] = entry.split(':');
    if (person == 'activity') {
      return click.activity && click.types & int.parse(item) != 0;
    }
    if (click.items & int.parse(item) == 0) return false;
    if (click.people[person] case (final since, final fields)) {
      return since == DateTime.parse(w.port.members[person]!) &&
          fields & int.parse(item) != 0;
    }
    return click.audience == 'members' ||
        click.audience == 'administrators' && person == 'admin';
  }

  void _check() {
    final now = _seen;
    final more = now.difference(known).where((entry) => !_allowed(entry));
    if (more.isNotEmpty) _fail('nobody was told that these see it: $more');
    known = now;
  }

  /// What he refused and is not off yet is in the file, whatever comes next.
  void _checkFile() {
    if (!_writable || _held || _unwritten || w.away) return;
    final file = w.written;
    final lost = {
      if (refused.contains('items') && w.items != 0 && file?.scopeFields != 0)
        'items',
      if (refused.contains('hangar') && w.sharesShips && file?.hangar != false)
        'ships',
      if (refused.contains('events') &&
          w.sharesActivity &&
          file?.events?.effectiveTypes != 0)
        'activity',
    };
    if (lost.isNotEmpty) _fail('refused, still shared and forgotten: $lost');
  }

  /// Something that happens elsewhere, so not by what he confirmed.
  void _elsewhere(String name, void Function() run) {
    _check();
    log.add('  $name');
    run();
    known = _seen;
  }

  void Function() _event({bool membersNext = true, bool early = false}) {
    final name = _any([
      'members',
      'members',
      'members',
      'directory',
      'conflict',
      'audience',
      'ships',
      'ships',
      'activity',
      'person',
      'person',
      'rejoin',
      'available',
      'ship list',
      'ship answer',
      'items',
      'account',
    ]);
    final on = _coin;
    final audience = _any(['members', 'administrators', 'nobody']);
    final person = _any(['hidden', 'named']);
    final fields = _any([0, 1, 3]);
    final types = _any([1, 33, EventSharingChoice.allTypes]);
    return () => _elsewhere('$name $on $audience $person', () {
      switch (name) {
        case 'members':
          w.port.membersReadable = !w.port.membersReadable;
          // It may have been read by now, or be read a moment later.
          if (w.port.membersReadable) click?.nobodyKnown = false;
        case 'directory':
          w.port.failTargets = !w.port.failTargets;
        case 'conflict':
          w.port.revision++;
          _touched.add('conflict');
        case 'audience':
          _touched.add('audience');
          w.elsewhere(
            (row) => row.copyWith(
              allMembersCanView: audience == 'members',
              administratorsCanView: audience == 'administrators',
            ),
          );
        case 'items':
          if (w.row == null) return; // Never answered there either.
          _touched.add('items');
          final was = w.items;
          w.elsewhere((row) => row.copyWith(fields: fields));
          // Saved there as it was already, there is nothing to tell it by.
          if (w.items != was) click?.items = 0;
          if (w.items != 0) refused.remove('items');
        case 'account':
          if (w.away) return;
          w.signsOut();
          _touched.add('left');
          click = null;
          refused.clear(); // Known: these are forgotten.
          _wasAsked = false;
        case 'ships':
          final was = w.sharesShips;
          w.shipsElsewhere(on);
          _touched.add('hangar');
          // Nobody can tell which came first when it was not drawn as on.
          if (on) refused.remove('hangar');
          if (was && !on) click?.ships = early && !_drewShips;
        case 'activity':
          final was = w.sharesActivity;
          w.activityElsewhere(on, types: types);
          _touched.add('events');
          if (on) refused.remove('events');
          if (was && !on) click?.activity = early && !_drewActivity;
          if (was && on && !(early && !_drewActivity)) {
            click?.types &= w.activityTypes;
          }
        case 'person':
          w.personRejoins(person);
          // After the members were read it is as if a moment after the save:
          // known, and put right the next time they are read.
          if (!membersNext) click?.people.remove(person);
        case 'rejoin':
          w.rejoins();
          _touched.add('left');
          click = null;
          refused.clear();
          _wasAsked = false;
        case 'available':
          w.ships.available = !w.ships.available;
        case 'ship list':
          w.ships.readable = !w.ships.readable;
        case 'ship answer':
          _shipAnswer();
      }
    });
  }

  Future<void> step() async {
    if (w.away) {
      _elsewhere('he signs in again', w.signsInAgain);
      await w.wait(const Duration(seconds: 6));
      _check();
      _look();
      return;
    }
    if (w.asked && _next.isNotEmpty) {
      await _next.removeAt(0)();
      _check();
      _look();
      return;
    }
    switch (random.nextInt(16)) {
      case 0:
        await _restart();
        _check();
        _look();
        return;
      case 1:
        log.add('choices can be written: ${!_writable}');
        if (!_held) w.choicesWritable = _writable = !_writable;
      case 2 || 3:
        if (_held) {
          w.releaseChoices();
          _held = false;
        } else if (_writable && w.store.file.existsSync()) {
          w.holdChoices();
          _held = true;
        }
        log.add('choices can be read: ${!_held}');
      default:
    }
    if (!w.asked) {
      final next = random.nextInt(5);
      if (next < 2) {
        _event()();
      } else if (next < 4) {
        _elsewhere('he joins again', w.rejoins);
        refused.clear();
        _wasAsked = false;
      } else {
        log.add('asks what is unsaved');
        await w.openUnsaved();
      }
      await w.wait(const Duration(seconds: 6));
      _check();
      _look();
      return;
    }
    switch (random.nextInt(12)) {
      case < 4:
        _event()();
        await w.wait(const Duration(seconds: 6));
      case < 5:
        await _tickSome();
      case < 9:
        if (_coin) await _tickSome();
        await _press('confirm');
      case < 11:
        await _press('none');
      default:
        if (_coin) {
          log.add('later');
          await w.press('later');
        } else {
          log.add('minutes pass');
          await w.wait(const Duration(minutes: 5));
          if (_writable && !_held) _unwritten = false;
        }
    }
    _check();
    _look();
  }

  Future<void> _tickSome() async {
    for (final key in ['1', '8', 'hangar', 'events', 'event-life']) {
      if (!_coin || !w.offers(key)) continue;
      log.add('ticks $key: ${!w.ticked(key)}');
      await w.tick(key);
    }
    _paint();
  }

  bool get _ticksAnything =>
      ['1', '2', '4', '8', 'hangar'].any(w.ticked) ||
      _types.keys.any((name) => w.ticked('event-$name'));

  Future<void> _press(String key) async {
    final none = key == 'none', locked = w.locked;
    // Neither button can be pressed when it has nothing to do.
    if (none ? locked : !locked && !_ticksAnything) return;
    final pending = _held
        ? null
        : w.store.read(w.owner)[('b', w.joined.joinedAt)];
    final first = w.row == null;
    var items = 0;
    for (final item in const [1, 2, 4, 8]) {
      if (!none && w.ticked('$item')) items |= item;
    }
    final (kept, people) = _painted;
    final audience = w.says('全体成员都能看到你的状态')
        ? 'members'
        : w.says('管理员能看到你的状态')
        ? 'administrators'
        : kept;
    var types = 0;
    for (final MapEntry(key: name, value: type) in _types.entries) {
      if (!none && w.ticked('event-$name')) types |= type;
    }
    click = _Click(
      items: locked ? 0 : items,
      ships: !none && w.ticked('hangar'),
      activity: types != 0,
      types: types,
      audience: audience,
      people: people,
      nobodyKnown: people.isNotEmpty && !w.port.membersReadable,
    );
    log.add(
      '$key: items $items${locked ? ' locked' : ''}, '
      'ships ${click!.ships}, activity ${click!.types}, says $audience',
    );
    final chosen = {
      if (!locked) 'items': items != 0,
      if (w.offers('hangar')) 'hangar': click!.ships,
      if (w.offers('events')) 'events': click!.activity,
      // Not in the dialog just now, and refused with the rest.
      if (none && !w.ships.available)
        if (first || pending?.hangar == true) 'hangar': false,
    };
    for (final MapEntry(key: lane, value: on) in chosen.entries) {
      on ? refused.remove(lane) : refused.add(lane);
    }
    _touched.clear();
    if (!_writable || _held) _unwritten = true;
    if (random.nextInt(3) == 0) {
      final moment = _any(JoinMoment.values);
      final early = moment == JoinMoment.readDirectory;
      final event = _event(
        membersNext: early || moment == JoinMoment.readMembers,
        early: early || moment == JoinMoment.readShips,
      );
      log.add('  meanwhile, at $moment:');
      w.during(moment, event);
    }
    if (!w.meanwhilePending &&
        w.offers('hangar') &&
        w.sharesShips &&
        w.ships.available &&
        w.ships.readable &&
        random.nextInt(4) == 0) {
      log.add('  switches ships off here meanwhile');
      _touched.add('hangar');
      final switchOff = await w.shipsPage();
      w.during(
        JoinMoment.readShips,
        () => w.ships.pause = Future.any([
          switchOff().then<void>((_) {
            if (!w.sharesShips) click?.ships = false;
          }),
          Future<void>.delayed(const Duration(seconds: 3)),
        ]),
      );
    }
    if (!w.meanwhilePending && random.nextInt(4) == 0) {
      log.add('  switches the four items off here meanwhile');
      _touched.add('items');
      w.during(
        JoinMoment.readDirectory,
        () => w.port.pause = Future.any([
          w.h.controller.organizationPrivacy
              .save(w.row?.copyWith(fields: 0) ?? w.joined.choice(fields: 0))
              .then<void>((saved) {
                if (saved) click?.items = 0;
              }),
          Future<void>.delayed(const Duration(seconds: 3)),
        ]),
      );
    }
    final confirmed = click!;
    if (random.nextInt(8) == 0) {
      final moments = random.nextInt(6);
      await _restart(() => w.pressAndRestart(key, moments));
      _check();
      click = null;
      return;
    }
    if (random.nextInt(6) == 0) {
      log.add('  twice');
      await w.pressTwice(key);
    } else {
      await w.press(key);
    }
    w.forgetMeanwhile();
    _check();
    _checkFile();
    click = null;
    if (!_touched.contains('left')) {
      final closed = !w.asked;
      void saved(String lane, String label, bool right) {
        if (!chosen.containsKey(lane) || _touched.contains(lane)) return;
        if ((closed || w.says('$label · 已保存')) && !right) {
          _fail('$lane is called saved, closed $closed');
        }
      }

      saved('items', '共享范围', w.items == items);
      saved('hangar', '个人机库', w.sharesShips == confirmed.ships);
      saved('events', '协作活动事件', w.activityTypes == types);
    }
    if (w.asked) {
      _paint();
      _draw();
    }
    _wasAsked = w.asked;
  }

  /// Everything works again, and time passes.
  Future<void> finish() async {
    if (w.away) _elsewhere('he signs in again', w.signsInAgain);
    log.add('everything works again');
    w.releaseChoices();
    if (!_writable) w.choicesWritable = true;
    w.activityFails = false;
    w.port
      ..membersReadable = true
      ..failTargets = false;
    w.ships
      ..available = true
      ..readable = true
      ..outcome = const CommunityHangarSharingOutcome('accepted');
    if (w.asked) await w.press('later');
    for (var i = 0; i < 4; i++) {
      await w.wait(const Duration(minutes: 5));
    }
    _check();
    final still = {
      if (refused.contains('items') && w.items != 0) 'items',
      if (refused.contains('hangar') && w.sharesShips) 'ships',
      if (refused.contains('events') && w.sharesActivity) 'activity',
    };
    if (still.isNotEmpty) _fail('refused and still shared: $still');
    if (w.ships.unavailableRequests != 0) _fail('asked while unavailable');
    await w.close();
  }
}
