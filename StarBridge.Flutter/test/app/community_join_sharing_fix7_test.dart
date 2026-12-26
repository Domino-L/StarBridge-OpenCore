import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/runtime/community_join_pending_store.dart';
import 'package:starbridge_flutter/app/runtime/community_sharing_recovery.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_checkbox_tile.dart';
import 'package:starbridge_flutter/features/communities/community_hangar_sharing_port.dart';
import 'package:starbridge_flutter/features/communities/community_organization_sharing_adapter.dart';
import 'package:starbridge_flutter/features/settings/community_sharing.dart';
import 'package:starbridge_flutter/features/settings/community_sharing_dialog.dart';
import 'package:starbridge_flutter/features/settings/event_sharing_controller.dart';
import 'package:starbridge_flutter/features/settings/event_scope_editor.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_port.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_settings.dart';
import 'package:starbridge_flutter/features/settings/privacy_publication_port.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_request_operation.dart';

import '../features/settings/community_join_hangar_choice_test.dart'
    show JoinHangarFixture;
import '../features/settings/community_sharing_test.dart'
    show SharingFixture, membershipTime, target;
import '../features/settings/event_sharing_controller_test.dart'
    as event_fixture;
import 'community_sharing_flow_test.dart' show Harness;

const _owner = 'initial-account';
const _membership = ('b', membershipTime);
const _enabledEvents = EventSharingChoice(enabled: true, selectedTypes: 1);
const _disabledEvents = EventSharingChoice(enabled: false, selectedTypes: 1);
const _rejected = CommunityHangarSharingOutcome(
  'rejected',
  error: 'unavailable',
);
const _accepted = CommunityHangarSharingOutcome('accepted');

void main() {
  for (final rejoined in [false, true]) {
    for (final addB in [false, true]) {
      testWidgets(
        'CONSENT-STATE #26: withdraw A despite C ${rejoined ? "rejoining" : "leaving"}, add B=$addB',
        (tester) async {
          final hangar = _VersionedHangar()
            ..options.add('C')
            ..selected.add('C');
          addTearDown(hangar.events.close);
          final fixture = SharingFixture()
            ..targets = CommunitySharingTargets(
              communities: [target('A'), target('B'), target('C')],
            );
          final recovery = await _recovery(
            _pendingStore(),
            hangar: hangar,
            fixture: fixture,
          );
          hangarExplicitSave[hangar] = recovery.captureHangarSave;
          final editor = CommunityOrganizationSharingAdapter(hangar);
          final draft = await editor.read(null);
          fixture.targets = CommunitySharingTargets(
            communities: [
              target('A'),
              target('B', time: '2026-10-01T00:00:00+00:00'),
              if (rejoined) target('C', time: '2026-10-01T00:00:00+00:00'),
            ],
          );
          // The fresh host editor omits the old C grant, including after rejoin.
          hangar.selected.remove('C');
          if (!rejoined) hangar.options.remove('C');
          final result = await editor.save(draft.editRef, null, null, [
            for (final row in draft.page.options)
              if (row.reference == '3'.padLeft(32, '0') ||
                  addB && row.reference == '2'.padLeft(32, '0'))
                row.reference,
          ]);
          expect(hangar.attemptedVersions, [0]);
          expect(hangar.selected, isEmpty);
          expect(result.status, addB ? 'rejected' : 'accepted');
          if (addB) expect(result.error, 'refreshRequired');
        },
      );
    }
  }
  for (final displayedEnabled in [false, true]) {
    testWidgets(
      'CONSENT-STATE #12: failed event save settles unchanged display $displayedEnabled asymmetrically',
      (tester) async {
        final events = event_fixture.Harness()..joinedAt = membershipTime;
        await events.controller.refresh();
        if (displayedEnabled) {
          await events.controller.saveChoices({'B': _enabledEvents});
        }
        final store = _pendingStore();
        final recovery = await _recovery(store, events: events.controller);
        eventExplicitSave[events.session] = recovery.saveExplicitEvents;
        addTearDown(() => eventExplicitSave[events.session] = null);
        recovery.rememberPending(
          _owner,
          target('B'),
          PendingJoinChoice(
            events: displayedEnabled ? _disabledEvents : _enabledEvents,
          ),
        );
        if (displayedEnabled) {
          await recovery.saveEvents(
            _owner,
            target('B'),
            _disabledEvents,
            defer: true,
          );
        }
        events.failSave = true;
        expect(
          await events.controller.saveChoices(
            {'A': _enabledEvents},
            displayedCodes: ['A', 'B'],
          ),
          isFalse,
        );
        expect(store.read(_owner)[_membership]?.events?.effectiveTypes, 0);
        expect(recovery.hasRetry(_membership), isTrue);
        recovery.dispose(); // cancel the queued refusal retry timer
        await tester.runAsync(events.close);
      },
    );
  }
  for (final directoryFails in [false, true]) {
    testWidgets(
      'CONSENT-STATE #12: unchanged hangar refusal survives ${directoryFails ? 'directory outage' : 'another organization save'}',
      (tester) async {
        final hangar = _VersionedHangar()..selected.add('B');
        addTearDown(hangar.events.close);
        final fixture = SharingFixture();
        final store = _pendingStore();
        final recovery = await _recovery(
          store,
          hangar: hangar,
          fixture: fixture,
        );
        hangarExplicitSave[hangar] = recovery.captureHangarSave;
        recovery.rememberPending(
          _owner,
          target('B'),
          const PendingJoinChoice(hangar: false),
        );
        await recovery.saveHangar(_owner, target('B'), false, defer: true);
        final editor = CommunityOrganizationSharingAdapter(hangar);
        final draft = await editor.read(null);
        fixture.failTargets = directoryFails;
        final result = await editor.save(draft.editRef, null, null, [
          draft.page.options[1].reference,
        ]);
        expect(result.status, directoryFails ? 'rejected' : 'accepted');
        expect(store.read(_owner)[_membership]?.hangar, isFalse);
        expect(recovery.hasRetry(_membership), isTrue);
        fixture.failTargets = false;
        await tester.pump(const Duration(seconds: 6));
        expect(hangar.selected, isEmpty);
        expect(store.read(_owner), isEmpty);
      },
    );
  }

  testWidgets(
    'CONSENT-STATE #12: event save of A retains unchanged B refusal',
    (tester) async {
      final events = event_fixture.Harness()..joinedAt = membershipTime;
      await events.controller.refresh();
      await events.controller.saveChoices({'B': _enabledEvents});
      final store = _pendingStore();
      final recovery = await _recovery(store, events: events.controller);
      eventExplicitSave[events.session] = recovery.saveExplicitEvents;
      recovery.rememberPending(
        _owner,
        target('B'),
        const PendingJoinChoice(events: _disabledEvents, explicitEvents: true),
      );
      await recovery.saveEvents(
        _owner,
        target('B'),
        _disabledEvents,
        defer: true,
      );
      final settings = EventSharingController(events.session);
      await settings.refresh();
      expect(
        await settings.saveChoices(
          {'A': _enabledEvents},
          displayedCodes: ['A', 'B'],
        ),
        isTrue,
      );
      expect(store.read(_owner)[_membership]?.events, _disabledEvents);
      expect(recovery.hasRetry(_membership), isTrue);
      await tester.pump(const Duration(seconds: 6));
      expect(events.controller.choice('B').effectiveTypes, 0);
      expect(store.read(_owner), isEmpty);
      settings.dispose();
      await tester.runAsync(events.close);
    },
  );

  testWidgets('CONSENT-STATE #41: event refusal submits the fresh revision', (
    tester,
  ) async {
    final events = event_fixture.Harness()..joinedAt = membershipTime;
    await events.controller.refresh();
    await events.controller.saveChoices({'B': _enabledEvents});
    final store = _pendingStore();
    final recovery = await _recovery(store, events: events.controller);
    recovery.rememberPending(
      _owner,
      target('B'),
      const PendingJoinChoice(
        events: _disabledEvents,
        eventRevision: 0,
        explicitEvents: true,
      ),
    );
    await recovery.saveEvents(
      _owner,
      target('B'),
      _disabledEvents,
      defer: true,
    );
    await tester.pump(const Duration(seconds: 6));
    expect(events.writes, hasLength(2));
    expect(events.writes.last.payload['expectedRevision'], 1);
    expect(events.controller.choice('B').effectiveTypes, 0);
    expect(store.read(_owner), isEmpty);
    await tester.runAsync(events.close);
  });

  testWidgets(
    'CONSENT-STATE #26: rejected mixed hangar save confirms A closed and holds B for confirmation',
    (tester) async {
      final hangar = _VersionedHangar()
        ..outcome = const CommunityHangarSharingOutcome(
          'rejected',
          error: 'privacy_publication.consent_required',
        );
      addTearDown(hangar.events.close);
      final store = _pendingStore();
      final recovery = await _recovery(store, hangar: hangar);
      hangarExplicitSave[hangar] = recovery.captureHangarSave;
      recovery.rememberPending(
        _owner,
        target('A'),
        const PendingJoinChoice(hangar: false),
      );
      final editor = CommunityOrganizationSharingAdapter(hangar);
      final draft = await editor.read(null);
      hangar.beforeSave = () async {
        hangar.selected.remove('A');
      };
      final result = await editor.save(draft.editRef, null, null, [
        draft.page.options[1].reference,
      ]);
      expect(result.error, 'privacy_publication.consent_required');
      expect(store.read(_owner)[('a', membershipTime)], isNull);
      expect(store.read(_owner)[_membership]?.hangar, isTrue);
      expect(recovery.isRecovered(_membership), isTrue);
      expect(recovery.hasRetry(_membership), isFalse);
      await tester.pump(const Duration(seconds: 6));
      expect(hangar.attemptedVersions, [0]);
    },
  );
  testWidgets(
    'CONSENT-STATE #26: expired retained C still settles withdrawn A and never expands B',
    (tester) async {
      final hangar = _VersionedHangar()
        ..outcome = const CommunityHangarSharingOutcome(
          'rejected',
          error: 'membershipChanged',
        );
      hangar.options.add('C');
      hangar.selected.add('C');
      addTearDown(hangar.events.close);
      final fixture = SharingFixture()
        ..targets = CommunitySharingTargets(
          primaryFleetCode: 'A',
          communities: [target('A'), target('B'), target('C')],
        );
      final store = _pendingStore();
      final recovery = await _recovery(store, hangar: hangar, fixture: fixture);
      hangarExplicitSave[hangar] = recovery.captureHangarSave;
      recovery.rememberPending(
        _owner,
        target('A'),
        const PendingJoinChoice(hangar: false),
      );
      recovery.rememberPending(
        _owner,
        target('C'),
        const PendingJoinChoice(hangar: true),
      );
      final editor = CommunityOrganizationSharingAdapter(hangar);
      final draft = await editor.read(null);
      // Model the host's confirmed narrowing PUT followed by membershipChanged.
      hangar.beforeSave = () async {
        hangar.selected.clear();
        hangar.revision++;
        fixture.targets = CommunitySharingTargets(
          primaryFleetCode: 'A',
          communities: [
            target('A'),
            target('B'),
            target('C', time: '2026-09-13T12:34:56.1234567+00:00'),
          ],
        );
      };
      final result = await editor.save(draft.editRef, null, null, [
        for (final row in draft.page.options.skip(1)) row.reference,
      ]);
      expect(result.error, 'refreshRequired');
      expect(hangar.writes, 1);
      expect(hangar.selected, isEmpty);
      expect(store.read(_owner)[('a', membershipTime)], isNull);
      expect(store.read(_owner)[('c', membershipTime)], isNull);
      expect(
        store.read(_owner)[('c', '2026-09-13T12:34:56.1234567+00:00')],
        isNull,
      );
      expect(store.read(_owner)[_membership]?.hangar, isTrue);
      expect(recovery.isRecovered(_membership), isTrue);
      expect(recovery.hasRetry(_membership), isFalse);
      await tester.pump(const Duration(seconds: 6));
      expect(hangar.attemptedVersions, [0]);
      expect(hangar.selected, isEmpty);
    },
  );
  for (final (label, share, directoryFails) in [
    ('#11: failed hangar editor read retains a refusal', false, false),
    (
      "#11': failed hangar enable still needs confirmation after restart",
      true,
      false,
    ),
    (
      '#14: unavailable directory replaces the pending hangar choice',
      false,
      true,
    ),
    ('#14: unavailable directory retains enable for confirmation', true, true),
  ]) {
    testWidgets('CONSENT-STATE $label', (tester) async {
      final hangar = _VersionedHangar();
      if (!share) hangar.selected.add('B');
      addTearDown(hangar.events.close);
      final fixture = SharingFixture();
      final store = _pendingStore();
      final recovery = await _recovery(store, hangar: hangar, fixture: fixture);
      hangarExplicitSave[hangar] = recovery.captureHangarSave;
      recovery.rememberPending(
        _owner,
        target('B'),
        PendingJoinChoice(hangar: !share),
      );
      if (share) {
        expect(
          await recovery.saveHangar(_owner, target('B'), false, defer: true),
          isFalse,
        );
        expect(recovery.hasRetry(_membership), isTrue);
      }
      final editor = CommunityOrganizationSharingAdapter(hangar);
      final draft = await editor.read(null);
      fixture.failTargets = directoryFails;
      hangar.failRead = !directoryFails;
      final result = await editor.save(draft.editRef, null, null, [
        draft.selectedRefs.first,
        if (share) draft.page.options[1].reference,
      ]);
      expect(result.error, 'refreshRequired');
      expect(hangar.attemptedVersions, isEmpty);
      expect(store.read(_owner)[_membership]?.hangar, share);
      expect(recovery.hasRetry(_membership), !share);

      fixture.failTargets = false;
      hangar.failRead = false;
      if (share) {
        recovery.dispose();
        final restored = await _recovery(
          store,
          hangar: hangar,
          fixture: fixture,
        );
        await restored.restore(_owner);
        await tester.pump(const Duration(seconds: 6));
        expect(restored.isRecovered(_membership), isTrue);
        expect(restored.hasRetry(_membership), isFalse);
        expect(hangar.attemptedVersions, isEmpty);
        expect(store.read(_owner)[_membership]?.hangar, isTrue);
      } else {
        await tester.pump(const Duration(seconds: 6));
        expect(hangar.selected, {'A'});
        expect(hangar.attemptedVersions, [0]);
        expect(store.read(_owner), isEmpty);
      }
    });
  }

  testWidgets(
    'CONSENT-STATE #41: a new hangar version resubmits refusal until closed',
    (tester) async {
      final hangar = _VersionedHangar()
        ..selected.add('B')
        ..outcome = _rejected;
      addTearDown(hangar.events.close);
      final store = _pendingStore();
      final recovery = await _recovery(store, hangar: hangar);
      hangarExplicitSave[hangar] = recovery.captureHangarSave;
      expect((await _saveHangarRefusal(hangar)).status, 'rejected');
      expect(store.read(_owner)[_membership]?.hangarVersion, isNotNull);

      hangar.revision++;
      hangar
        ..selected.remove('A')
        ..outcome = _accepted;
      await tester.pump(const Duration(seconds: 6));
      expect(store.read(_owner), isEmpty);
      expect(recovery.hasRetry(_membership), isFalse);
      expect(hangar.selected, isEmpty);

      hangar.revision++;
      hangar.selected.remove('B');
      await tester.pump(const Duration(seconds: 6));
      expect(store.read(_owner), isEmpty);
      expect(hangar.attemptedVersions, [0, 1]);
    },
  );

  testWidgets(
    'CONSENT-STATE #28: a silent settings read cannot verify a new grant',
    (tester) async {
      final hangar = _VersionedHangar();
      addTearDown(hangar.events.close);
      final fixture = _SilentReadFixture();
      final store = _pendingStore();
      final recovery = await _recovery(store, hangar: hangar, fixture: fixture);
      hangarExplicitSave[hangar] = recovery.captureHangarSave;
      final editor = CommunityOrganizationSharingAdapter(hangar);
      final draft = await editor.read(null);
      final read = _SaveBarrier();
      fixture.beforeRead = read.wait;
      final silent = recovery.privacy.refresh(silently: true);
      await read.expectEntered(tester);
      fixture.targets = CommunitySharingTargets(
        communities: [
          target('A'),
          target('B', time: '2026-10-01T00:00:00+00:00'),
        ],
      );
      final result = await editor.save(draft.editRef, null, null, [
        for (final row in draft.page.options) row.reference,
      ]);
      expect(result.error, 'refreshRequired');
      expect(hangar.attemptedVersions, isEmpty);
      fixture.beforeRead = null;
      read.release.complete();
      await silent;
      await tester.pump(const Duration(seconds: 6));
      expect(hangar.attemptedVersions, isEmpty);
      expect(hangar.selected, {'A'});
      expect(store.read(_owner), isEmpty);
    },
  );

  testWidgets(
    'CONSENT-STATE #27: unknown owner cannot settle a retired generation',
    (tester) async {
      final hangar = _VersionedHangar()..selected.add('B');
      addTearDown(hangar.events.close);
      final store = _pendingStore();
      var generation = 1;
      String? readableOwner = _owner;
      final recovery = await _recovery(
        store,
        hangar: hangar,
        readOwner: () async => readableOwner,
        sessionGeneration: () => generation,
      );
      hangarExplicitSave[hangar] = recovery.captureHangarSave;
      final save = _SaveBarrier();
      hangar.beforeSave = save.wait;
      final old = _saveHangarRefusal(hangar);
      await save.expectEntered(tester);
      generation++;
      readableOwner = null;
      store.replace(_owner, {
        _membership: const PendingJoinChoice(hangar: true),
      });
      recovery.readInitialPending(_owner);
      save.release.complete();
      expect((await old).error, 'refreshRequired');
      expect(store.read(_owner)[_membership]?.hangar, isTrue);
      expect(recovery.pendingChoice(_membership)?.hangar, isTrue);
      expect(recovery.hasRetry(_membership), isFalse);
    },
  );

  // CONSENT-STATE #12: without an explicit-save wrapper there is no pending or
  // retry state to coordinate, so the editor saves directly; the Host rechecks
  // code + joinedAt at send time (#28).
  testWidgets('CONSENT-STATE #12: an unbound hangar editor saves directly', (
    tester,
  ) async {
    final hangar = _VersionedHangar()..selected.add('B');
    addTearDown(hangar.events.close);
    final editor = CommunityOrganizationSharingAdapter(hangar);
    final draft = await editor.read(null);
    final result = await editor.save(draft.editRef, null, null, []);
    expect(result.status, 'accepted');
    expect(hangar.attemptedVersions, hasLength(1));
    expect(hangar.selected, isEmpty);
  });

  testWidgets('CONSENT-STATE #31: unknown owner holds the latest refusal', (
    tester,
  ) async {
    final hangar = _VersionedHangar()
      ..selected.add('B')
      ..outcome = _rejected;
    addTearDown(hangar.events.close);
    final store = _pendingStore();
    String? readableOwner = _owner;
    final recovery = await _recovery(
      store,
      hangar: hangar,
      readOwner: () async => readableOwner,
    );
    hangarExplicitSave[hangar] = recovery.captureHangarSave;
    recovery.rememberPending(
      _owner,
      target('B'),
      const PendingJoinChoice(hangar: true),
    );
    final save = _SaveBarrier();
    hangar.beforeSave = save.wait;
    final refusal = _saveHangarRefusal(hangar);
    await save.expectEntered(tester);
    readableOwner = null;
    hangar.beforeSave = null;
    save.release.complete();
    expect((await refusal).status, 'rejected');
    expect(store.read(_owner)[_membership]?.hangar, isFalse);
    await tester.pump(const Duration(seconds: 6));
    expect(hangar.attemptedVersions, [0]);
    readableOwner = _owner;
    hangar.outcome = _accepted;
    await tester.pump(const Duration(seconds: 6));
    expect(hangar.attemptedVersions, [0, 0]);
    expect(hangar.selected, {'A'});
    expect(store.read(_owner), isEmpty);
  });

  testWidgets(
    'CONSENT-STATE #28: rejoining invalidates a new grant in the open hangar editor',
    (tester) async {
      final hangar = _VersionedHangar();
      addTearDown(hangar.events.close);
      final store = _pendingStore();
      final fixture = SharingFixture();
      final recovery = await _recovery(store, hangar: hangar, fixture: fixture);
      hangarExplicitSave[hangar] = recovery.captureHangarSave;
      recovery.rememberPending(
        _owner,
        target('B'),
        const PendingJoinChoice(hangar: false),
      );
      final editor = CommunityOrganizationSharingAdapter(hangar);
      final draft = await editor.read(null);
      fixture.targets = CommunitySharingTargets(
        primaryFleetCode: 'A',
        communities: [
          target('A'),
          target('B', time: '2026-10-01T00:00:00+00:00'),
        ],
      );
      final result = await editor.save(draft.editRef, null, null, [
        for (final row in draft.page.options) row.reference,
      ]);
      expect(result.error, 'refreshRequired');
      expect(hangar.attemptedVersions, isEmpty);
      expect(hangar.selected, {'A'});
      expect(store.read(_owner), isEmpty);
    },
  );

  for (final restart in [false, true]) {
    testWidgets(
      'CONSENT-STATE #11: refusal without an earlier edit ref retries '
      '(${restart ? 'restart' : 'timer'})',
      (tester) async {
        final hangar = _FailingHangarRead()..selected.add('B');
        addTearDown(hangar.events.close);
        final store = _pendingStore();
        final recovery = await _recovery(store, hangar: hangar);
        final joined = target('B');
        recovery.rememberPending(
          _owner,
          joined,
          const PendingJoinChoice(hangar: false),
        );
        expect(await recovery.saveHangar(_owner, joined, false), isFalse);
        expect(store.read(_owner)[_membership]?.hangarVersion, isNull);
        expect(hangar.writes, 0);

        hangar.failRead = false;
        if (restart) {
          recovery.dispose();
          final restored = await _recovery(store, hangar: hangar);
          await restored.restore(_owner);
        } else {
          await tester.pump(const Duration(seconds: 6));
        }
        expect(hangar.writes, 1);
        expect(hangar.selected, {'A'});
        expect(store.read(_owner), isEmpty);
      },
    );

    testWidgets('CONSENT-STATE #13: positive choices require confirmation '
        '(${restart ? 'restart' : 'timer'})', (tester) async {
      final events = event_fixture.Harness()
        ..joinedAt = membershipTime
        ..failSave = true;
      final hangar = _VersionedHangar()..outcome = _rejected;
      addTearDown(hangar.events.close);
      final store = _pendingStore();
      final recovery = await _recovery(
        store,
        events: events.controller,
        hangar: hangar,
      );
      final joined = target('B');
      recovery.rememberPending(
        _owner,
        joined,
        const PendingJoinChoice(events: _enabledEvents, hangar: true),
      );
      expect(
        await recovery.saveEvents(_owner, joined, _enabledEvents),
        isFalse,
      );
      expect(await recovery.saveHangar(_owner, joined, true), isFalse);
      events.failSave = false;
      hangar.outcome = _accepted;
      var active = recovery;
      if (restart) {
        events.writes.clear(); // Count only requests after restart.
        recovery.dispose();
        active = await _recovery(
          store,
          events: events.controller,
          hangar: hangar,
        );
        await active.restore(_owner);
      }
      await tester.pump(const Duration(seconds: 6));
      if (restart) {
        expect(events.writes, isEmpty);
      } else {
        expect(events.writes, hasLength(1));
      }
      expect(hangar.attemptedVersions, [0]);
      expect(active.hasRetry(_membership), isFalse);
      expect(active.isRecovered(_membership), isTrue);
      expect(store.read(_owner)[_membership]?.events, _enabledEvents);
      expect(store.read(_owner)[_membership]?.hangar, isTrue);
      if (restart) {
        await tester.pump(const Duration(seconds: 6));
        expect(events.writes, isEmpty);
        expect(active.isRecovered(_membership), isTrue);
        // The existing confirmation action submits the reviewed choice.
        active.rememberPending(_owner, joined,
          const PendingJoinChoice(events: _enabledEvents, hangar: true));
        expect(await active.saveEvents(_owner, joined, _enabledEvents), isTrue);
        expect(events.writes, hasLength(1));
        expect(store.read(_owner)[_membership]?.events, isNull);
      }
      await tester.runAsync(events.close);
    });
  }

  testWidgets("CONSENT-STATE #11': failed explicit enable replaces a refusal", (
    tester,
  ) async {
    final events = event_fixture.Harness()
      ..joinedAt = membershipTime
      ..failSave = true;
    final store = _pendingStore();
    final recovery = await _recovery(store, events: events.controller);
    eventExplicitSave[events.session] = recovery.saveExplicitEvents;
    final joined = target('B');
    recovery.rememberPending(
      _owner,
      joined,
      const PendingJoinChoice(events: _disabledEvents),
    );
    expect(await recovery.saveEvents(_owner, joined, _disabledEvents), isFalse);
    expect(recovery.hasRetry(_membership), isTrue);
    final settings = EventSharingController(events.session);
    try {
      await settings.refresh();
      expect(await settings.saveChoices({'B': _enabledEvents}), isFalse);
      expect(recovery.hasRetry(_membership), isFalse);
    } finally {
      settings.dispose();
    }
    events.failSave = false;
    await tester.pump(const Duration(seconds: 6));
    expect(events.writes, hasLength(2));
    expect(store.read(_owner)[_membership]?.events, _enabledEvents);
    expect(recovery.hasRetry(_membership), isFalse);
    expect(recovery.isRecovered(_membership), isTrue);
    await tester.runAsync(events.close);
  });

  testWidgets(
    'CONSENT-STATE #15: scope recovery holds positive dependent choices',
    (tester) async {
      final events = event_fixture.Harness()..joinedAt = membershipTime;
      final hangar = _VersionedHangar();
      addTearDown(hangar.events.close);
      final store = _pendingStore();
      final fixture = SharingFixture()..failSave = true;
      final recovery = await _recovery(
        store,
        events: events.controller,
        hangar: hangar,
        fixture: fixture,
        savedScope: false,
      );
      final joined = target('B');
      recovery.rememberPending(
        _owner,
        joined,
        const PendingJoinChoice(
          scopeFields: 0,
          events: _enabledEvents,
          hangar: true,
        ),
      );
      expect((await recovery.refuseScope(_owner, joined)).off, isFalse);
      expect(events.writes, isEmpty);
      expect(hangar.attemptedVersions, isEmpty);
      fixture.failSave = false;
      await tester.pump(const Duration(seconds: 6));
      expect(
        fixture.settings.communities!.singleWhere(joined.matches).fields,
        0,
      );
      expect(events.writes, isEmpty);
      expect(hangar.attemptedVersions, isEmpty);
      expect(recovery.isRecovered(_membership), isTrue);
      expect(store.read(_owner)[_membership]?.events, _enabledEvents);
      expect(store.read(_owner)[_membership]?.hangar, isTrue);
      await tester.runAsync(events.close);
    },
  );

  testWidgets(
    'CONSENT-STATE #15: recovered scope resumes both dependent refusals',
    (tester) async {
      final events = event_fixture.Harness()..joinedAt = membershipTime;
      final hangar = _VersionedHangar()..selected.add('B');
      addTearDown(hangar.events.close);
      final store = _pendingStore();
      final fixture = SharingFixture()..failSave = true;
      final recovery = await _recovery(
        store,
        events: events.controller,
        hangar: hangar,
        fixture: fixture,
        savedScope: false,
      );
      final joined = target('B');
      recovery.rememberPending(
        _owner,
        joined,
        const PendingJoinChoice(
          scopeFields: 0,
          events: _disabledEvents,
          hangar: false,
        ),
      );
      expect((await recovery.refuseScope(_owner, joined)).off, isFalse);
      expect(events.writes, isEmpty);
      expect(hangar.attemptedVersions, isEmpty);
      fixture.failSave = false;
      await tester.pump(const Duration(seconds: 6));
      expect(
        fixture.settings.communities!.singleWhere(joined.matches).fields,
        0,
      );
      expect(events.writes, hasLength(1));
      expect(events.controller.choice('B'), _disabledEvents);
      expect(hangar.attemptedVersions, [0]);
      expect(hangar.selected, {'A'});
      expect(store.read(_owner), isEmpty);
      await tester.runAsync(events.close);
    },
  );

  testWidgets(
    'CONSENT-STATE #11: a new event revision does not prove refusal',
    (tester) async {
      final events = event_fixture.Harness()..joinedAt = membershipTime;
      final store = _pendingStore();
      final recovery = await _recovery(store, events: events.controller);
      await events.controller.refresh();
      expect(
        await events.controller.saveChoices({'B': _enabledEvents}),
        isTrue,
      );
      events.failSave = true;
      recovery.rememberPending(
        _owner,
        target('B'),
        const PendingJoinChoice(events: _disabledEvents),
      );
      expect(
        await recovery.saveEvents(_owner, target('B'), _disabledEvents),
        isFalse,
      );
      events.failSave = false;
      await events.controller.refresh();
      expect(
        await events.controller.saveChoices({'A': _enabledEvents}),
        isTrue,
      );
      // CONSENT-STATE #41: a new revision alone does not confirm the refusal.
      expect(store.read(_owner)[_membership]?.events, _disabledEvents);
      expect(recovery.hasRetry(_membership), isTrue);
      expect(events.writes, hasLength(3));
      await tester.pump(const Duration(seconds: 6));
      expect(events.controller.choice('B'), _disabledEvents);
      expect(events.writes.last.payload['expectedRevision'], 2);
      expect(store.read(_owner), isEmpty);
      expect(recovery.hasRetry(_membership), isFalse);
      expect(events.writes, hasLength(4));
      await tester.runAsync(events.close);
    },
  );

  for (final (scenario, error, storesScope) in <(String, String?, bool)>[
    ('positive scope saved', null, true),
    ('save failed', 'privacy_local.write_failed', false),
    ('publication changed', 'privacy_local.publication_changed', false),
    ('saved snapshot has no scope', null, false),
  ]) {
    testWidgets(
      '#15 a confirmed join requires a positive saved scope ($scenario)',
      (tester) async {
        final port = _GuardedScopeFixture()
          ..saveError = error
          ..storesScope = storesScope;
        final events = event_fixture.Harness();
        final hangar = JoinHangarFixture();
        addTearDown(hangar.events.close);
        final h = await Harness.create(
          tester,
          fixture: port,
          eventSession: events.session,
          hangar: hangar,
        );
        port.targets = CommunitySharingTargets(
          primaryFleetCode: 'A',
          communities: [target('A')],
        );
        await h.controller.refresh();
        await h.settle(tester);
        final joined = target(
          'B',
          time: DateTime.now()
              .toUtc()
              .add(const Duration(seconds: 1))
              .toIso8601String()
              .replaceFirst('Z', '+00:00'),
        );
        events.joinedAt = joined.joinedAt;
        port.targets = CommunitySharingTargets(
          primaryFleetCode: 'A',
          communities: [target('A'), joined],
        );
        h.memberships.value++;
        await tester.pump(const Duration(milliseconds: 100));
        await h.settle(tester);
        expect(port.attempts, 0, reason: 'He has not answered yet.');
        expect(events.writes, isEmpty);
        expect(hangar.writes, 0);
        await tester.tap(find.byKey(const Key('community-sharing-confirm')));
        await h.settle(tester);

        final expectedWrites = storesScope ? 1 : 0;
        expect(port.attempts, 1);
        expect(
          port.settings.communities!.where(joined.matches).map((s) => s.fields),
          storesScope ? [15] : isEmpty,
        );
        // Not ticked, so it is switched off whatever becomes of the rest.
        expect(events.writes, hasLength(1));
        expect(events.controller.choice('B').effectiveTypes, 0);
        expect(hangar.writes, expectedWrites);
        await h.dispose(tester);
        await tester.runAsync(events.close);
      },
    );
  }

  for (final fields in [null, 0, 1]) {
    testWidgets('#16 recovered prompt uses saved scope fields ($fields)', (
      tester,
    ) async {
      final store = _pendingStore();
      store.replace(_owner, {
        _membership: const PendingJoinChoice(hangar: true),
      });
      final hangar = JoinHangarFixture();
      addTearDown(hangar.events.close);
      final port = SharingFixture()..publicationState = 'withdrawn';
      final h = await Harness.create(
        tester,
        fixture: port,
        hangar: hangar,
        pendingStore: store,
      );
      final joined = target('B');
      port.targets = CommunitySharingTargets(
        primaryFleetCode: 'A',
        communities: [target('A'), joined],
      );
      if (fields != null) {
        port.settings = port.settings.copyWith(
          communities: [
            ...port.settings.communities!,
            joined.choice(fields: fields),
          ],
        );
      }
      await h.controller.refresh();
      await h.settle(tester);

      // CONSENT-STATE D599A
      h.controller.requestCommunityConfirmation!.call();
      await h.settle(tester);
      final dialog = tester.widget<CommunitySharingDialog>(
        find.byType(CommunitySharingDialog),
      );
      expect(dialog.shown().locked, fields == 1);
      if (fields == 0) {
        final presence = find.byKey(const Key('community-sharing-1'));
        await tester.ensureVisible(presence);
        await tester.tap(presence);
        await tester.pump();
      }
      await tester.tap(find.byKey(const Key('community-sharing-confirm')));
      await h.settle(tester);
      expect(port.writes, fields == 1 ? 0 : 1);
      expect(
        port.settings.communities!.singleWhere(joined.matches).fields,
        fields == null ? 15 : 1,
      );
      await h.dispose(tester);
    });
  }

  testWidgets('#9 event save waits for a retry and reads its new revision', (
    tester,
  ) async {
    final events = event_fixture.Harness()
      ..joinedAt = membershipTime
      ..failSave = true;
    final store = _pendingStore();
    final recovery = await _recovery(store, events: events.controller);
    eventExplicitSave[events.session] = recovery.saveExplicitEvents;
    final settings = EventSharingController(events.session);
    await settings.refresh();
    final joined = target('B');
    recovery.rememberPending(
      _owner,
      joined,
      // CONSENT-STATE D599A
      const PendingJoinChoice(events: _disabledEvents),
    );
    expect(await recovery.saveEvents(_owner, joined, _disabledEvents), isFalse);

    final retry = _SaveBarrier();
    events
      ..failSave = false
      ..beforeSave = retry.wait;
    await tester.pump(const Duration(seconds: 5));
    await retry.expectEntered(tester);
    final explicit = settings.saveChoices({'B': _disabledEvents});
    await tester.pump();
    expect(events.writes, hasLength(2));

    events.beforeSave = null;
    retry.release.complete();
    expect(await explicit, isTrue);
    expect(events.writes.map((write) => write.payload['expectedRevision']), [
      0,
      0,
      1,
    ]);
    expect(settings.choice('B'), _disabledEvents);
    expect(store.read(_owner), isEmpty);
    settings.dispose();
    await tester.runAsync(events.close);
  });

  testWidgets('CONSENT-STATE #12: event save settles an unchanged audience', (
    tester,
  ) async {
    final events = event_fixture.Harness()..joinedAt = membershipTime;
    final store = _pendingStore();
    final recovery = await _recovery(store, events: events.controller);
    addTearDown(() => eventExplicitSave[events.session] = null);
    eventExplicitSave[events.session] = recovery.saveExplicitEvents;
    await events.controller.refresh();
    recovery.rememberPending(
      _owner,
      target('B'),
      const PendingJoinChoice(events: _enabledEvents, hangar: true),
    );

    expect(
      await events.controller.saveChoices(
        {'A': _enabledEvents},
        displayedCodes: ['A', 'B'],
      ),
      isTrue,
    );
    expect(events.controller.choice('B'), EventSharingChoice.unconfirmed);
    expect(recovery.pendingChoice(_membership)?.events, isNull);
    expect(store.read(_owner)[_membership]?.events, isNull);
    expect(store.read(_owner)[_membership]?.hangar, isTrue);
    await tester.runAsync(events.close);
  });

  testWidgets(
    'CONSENT-STATE #9: hangar save changes A and preserves the retried B refusal',
    (tester) async {
      final hangar = _VersionedHangar()
        ..outcome = _rejected
        ..rotateRefs = true;
      hangar.selected.add('B');
      addTearDown(hangar.events.close);
      final store = _pendingStore();
      final recovery = await _recovery(store, hangar: hangar);
      hangarExplicitSave[hangar] = recovery.captureHangarSave;
      final editor = CommunityOrganizationSharingAdapter(hangar);
      final draft = await editor.read(null);
      final joined = target('B');
      recovery.rememberPending(
        _owner,
        joined,
        // CONSENT-STATE D599A
        const PendingJoinChoice(hangar: false),
      );
      expect(await recovery.saveHangar(_owner, joined, false), isFalse);

      final retry = _SaveBarrier();
      hangar
        ..outcome = _accepted
        ..beforeSave = retry.wait;
      await tester.pump(const Duration(seconds: 5));
      await retry.expectEntered(tester);
      final explicit = editor.save(draft.editRef, null, null, [
        draft.selectedRefs.last,
      ]);
      await tester.pump();
      expect(hangar.attemptedVersions, [0, 0]);

      hangar.beforeSave = null;
      retry.release.complete();
      expect((await explicit).status, 'accepted');
      expect(hangar.attemptedVersions, [0, 0, 1]);
      expect(hangar.selected, isEmpty);
      expect(store.read(_owner), isEmpty);
    },
  );

  testWidgets(
    'CONSENT-STATE #24: enable then disable holds retries until the last save',
    (tester) async {
      final events = event_fixture.Harness()
        ..joinedAt = membershipTime
        ..failSave = true;
      final store = _pendingStore();
      final recovery = await _recovery(store, events: events.controller);
      eventExplicitSave[events.session] = recovery.saveExplicitEvents;
      final settings = EventSharingController(events.session);
      await settings.refresh();
      final joined = target('B');
      recovery.rememberPending(
        _owner,
        joined,
        // CONSENT-STATE D599A
        const PendingJoinChoice(events: _disabledEvents),
      );
      expect(
        await recovery.saveEvents(_owner, joined, _disabledEvents),
        isFalse,
      );

      final first = _SaveBarrier();
      events
        ..failSave = false
        ..beforeSave = first.wait;
      final on = settings.saveChoices({'B': _enabledEvents});
      await first.expectEntered(tester);
      final off = settings.saveChoices({'B': _disabledEvents});
      await tester.pump(const Duration(seconds: 5));
      expect(events.writes, hasLength(2));

      final last = _SaveBarrier();
      events.beforeSave = last.wait;
      first.release.complete();
      expect(await on, isTrue);
      await last.expectEntered(tester);
      expect(store.read(_owner)[_membership]?.events, _disabledEvents);
      await tester.pump(const Duration(seconds: 5));
      expect(events.writes, hasLength(3));

      last.release.complete();
      expect(await off, isTrue);
      expect(events.writes.map((write) => write.payload['expectedRevision']), [
        0,
        0,
        1,
      ]);
      expect(settings.choice('B'), _disabledEvents);
      expect(recovery.pendingChoice(_membership), isNull);
      expect(store.read(_owner), isEmpty);
      settings.dispose();
      await tester.runAsync(events.close);
    },
  );

  testWidgets(
    'CONSENT-STATE #25: a retry waking after enable cannot replay the old refusal',
    (tester) async {
      final hangar = _VersionedHangar()..outcome = _rejected;
      hangar.selected.add('B');
      addTearDown(hangar.events.close);
      final store = _pendingStore();
      _SaveBarrier? nextOwnerRead;
      final recovery = await _recovery(
        store,
        hangar: hangar,
        readOwner: () async {
          final wake = nextOwnerRead;
          nextOwnerRead = null;
          await wake?.wait();
          return _owner;
        },
      );
      hangarExplicitSave[hangar] = recovery.captureHangarSave;
      final joined = target('B');
      recovery.rememberPending(
        _owner,
        joined,
        // CONSENT-STATE D599A
        const PendingJoinChoice(hangar: false),
      );
      expect(await recovery.saveHangar(_owner, joined, false), isFalse);

      hangar.selected.remove('B');
      final editor = CommunityOrganizationSharingAdapter(hangar);
      final draft = await editor.read(null);
      final wake = _SaveBarrier();
      // Pause the retry before it reads the directory. The editor verifies its
      // own membership without joining a blocked directory refresh.
      nextOwnerRead = wake;
      await tester.pump(const Duration(seconds: 5));
      await wake.expectEntered(tester);
      hangar.outcome = _accepted;
      final explicit = await editor.save(draft.editRef, null, null, [
        draft.selectedRefs.first,
        draft.page.options[1].reference,
      ]);
      expect(explicit.status, 'accepted');
      expect(store.read(_owner), isEmpty);
      final reads = hangar.reads;
      wake.release.complete();
      await tester.pump(const Duration(seconds: 6));
      expect(hangar.reads, reads);
      expect(hangar.attemptedVersions, [0, 0]);
      expect(hangar.selected, {'A', 'B'});
    },
  );

  for (final restart in [false, true]) {
    testWidgets('#11 a failed explicit refusal replaces enable '
        '(${restart ? 'restart' : 'timer'})', (tester) async {
      final events = event_fixture.Harness()
        ..joinedAt = membershipTime
        ..failSave = true;
      final hangar = _VersionedHangar()
        ..selected.add('B')
        ..outcome = _rejected;
      addTearDown(hangar.events.close);
      final store = _pendingStore();
      final recovery = await _recovery(
        store,
        events: events.controller,
        hangar: hangar,
      );
      eventExplicitSave[events.session] = recovery.saveExplicitEvents;
      hangarExplicitSave[hangar] = recovery.captureHangarSave;
      final joined = target('B');
      recovery.rememberPending(
        _owner,
        joined,
        PendingJoinChoice(
          events: _enabledEvents,
          eventRevision: 0,
          hangar: true,
          hangarVersion: (await hangar.readHangarSharing()).version,
          automatic: true,
        ),
      );
      final settings = EventSharingController(events.session);
      await settings.refresh();
      expect(await settings.saveChoices({'B': _disabledEvents}), isFalse);
      expect((await _saveHangarRefusal(hangar)).status, 'rejected');
      final replacement = store.read(_owner)[_membership]!;
      expect(replacement.events, _disabledEvents);
      expect(replacement.hangar, isFalse);
      expect(replacement.automaticFor('events'), isFalse);
      expect(replacement.automaticFor('hangar'), isFalse);
      settings.dispose();

      events.failSave = false;
      hangar.outcome = _accepted;
      if (restart) {
        recovery.dispose();
        final restored = await _recovery(
          store,
          events: events.controller,
          hangar: hangar,
        );
        await restored.restore(_owner);
      } else {
        await tester.pump(const Duration(seconds: 5));
      }
      expect(events.controller.choice('B'), _disabledEvents);
      expect(events.writes, hasLength(2));
      expect(hangar.selected, {'A'});
      expect(hangar.attemptedVersions, [0, 0]);
      expect(store.read(_owner), isEmpty);
      await tester.runAsync(events.close);
    });
  }

  for (final withdrawn in [false, true]) {
    testWidgets(
      withdrawn
          ? '#26 withdrawn consent keeps positive restart choices for confirmation'
          : '#13 restart leaves choices without a baseline for confirmation',
      (tester) async {
        final events = event_fixture.Harness()..joinedAt = membershipTime;
        final hangar = _VersionedHangar();
        addTearDown(hangar.events.close);
        final store = _pendingStore();
        store.replace(_owner, {
          _membership: PendingJoinChoice(
            events: _enabledEvents,
            eventRevision: withdrawn ? 0 : null,
            hangar: true,
            hangarVersion: withdrawn
                ? (await hangar.readHangarSharing()).version
                : null,
          ),
        });
        final recovery = await _recovery(
          store,
          events: events.controller,
          hangar: hangar,
          fixture: SharingFixture()
            ..publicationState = (withdrawn ? 'withdrawn' : 'applied'),
        );
        await recovery.restore(_owner);
        await tester.pump(const Duration(seconds: 6));
        expect(events.writes, isEmpty);
        expect(hangar.attemptedVersions, isEmpty);
        expect(recovery.isRecovered(_membership), isTrue);
        expect(recovery.hasRetry(_membership), isFalse);
        expect(store.read(_owner)[_membership]?.events, _enabledEvents);
        expect(store.read(_owner)[_membership]?.hangar, isTrue);
        await tester.runAsync(events.close);
      },
    );
  }

  for (final switchAccount in [false, true]) {
    testWidgets('#27 stale explicit hangar success leaves the current journal '
        '(${switchAccount ? 'account' : 'generation'})', (tester) async {
      final hangar = _VersionedHangar()..selected.add('B');
      addTearDown(hangar.events.close);
      final store = _pendingStore();
      var owner = _owner;
      var generation = 1;
      final recovery = await _recovery(
        store,
        hangar: hangar,
        ownerKey: () => owner,
        sessionGeneration: () => generation,
      );
      hangarExplicitSave[hangar] = recovery.captureHangarSave;
      final joined = target('B');
      recovery.rememberPending(
        owner,
        joined,
        const PendingJoinChoice(hangar: true),
      );

      final save = _SaveBarrier();
      hangar.beforeSave = save.wait;
      final result = _saveHangarRefusal(hangar);
      await save.expectEntered(tester);
      if (switchAccount) {
        owner = 'other-fixture-owner';
      } else {
        generation++;
      }
      recovery.clearPending();
      store.replace(owner, {
        _membership: const PendingJoinChoice(hangar: true),
      });
      recovery.readInitialPending(owner);
      hangar.beforeSave = null;
      save.release.complete();
      expect((await result).error, 'refreshRequired');
      expect(store.read(owner)[_membership]?.hangar, isTrue);
      expect(recovery.pendingChoice(_membership)?.hangar, isTrue);

      expect((await _saveHangarRefusal(hangar)).status, 'accepted');
      expect(store.read(owner), isEmpty);
    });
  }

  for (final accepted in [false, true]) {
    testWidgets(
      'JOIN-SHARING FIX7: ${accepted ? 'confirmed event save cancels' : 'failed event save preserves'} the join refusal',
      (tester) async {
        final events = event_fixture.Harness()
          ..joinedAt = membershipTime
          ..failSave = true;
        final store = _pendingStore();
        final h = await Harness.create(
          tester,
          eventSession: events.session,
          pendingStore: store,
        );
        await _deferJoinRefusal(tester, h, 'events');
        expect(events.writes, hasLength(1));

        final settings = EventSharingController(events.session);
        await settings.refresh();
        final accountKey = settings.accountKey!;
        final owner = accountKey.substring(accountKey.indexOf(':') + 1);
        final pending = store.read(owner)[_membership]!;
        expect(pending.events?.enabled, isFalse);
        expect(pending.eventRevision, 0);

        events.failSave = !accepted;
        expect(await settings.saveChoices({'B': pending.events!}), accepted);
        settings.dispose();
        expect(events.writes, hasLength(2));
        if (accepted) {
          expect(store.file.existsSync(), isFalse);
        } else {
          final retained = store.read(owner)[_membership];
          expect(retained?.events, pending.events);
          expect(retained?.eventRevision, pending.eventRevision);
          expect(events.snapshot['revision'], 0);
        }

        events.failSave = false;
        await tester.pump(const Duration(seconds: 6));
        await h.settle(tester);
        expect(events.writes, hasLength(accepted ? 2 : 3));
        final rows =
            (events.snapshot['settings'] as Map)['communities'] as List;
        final row = rows.cast<Map>().singleWhere((row) => row['code'] == 'B');
        expect(row['joinedAt'], membershipTime);
        expect((row['choice'] as Map)['enabled'], isFalse);
        expect(store.file.existsSync(), isFalse);
        await h.dispose(tester);
        await tester.runAsync(events.close);
      },
    );
  }

  testWidgets(
    'JOIN-SHARING FIX7: rejected hangar save preserves the join refusal',
    (tester) async {
      final hangar = JoinHangarFixture()
        ..options.remove('C')
        ..selected.add('B')
        ..outcome = _rejected;
      addTearDown(hangar.events.close);
      final store = _pendingStore();
      final h = await Harness.create(
        tester,
        hangar: hangar,
        pendingStore: store,
      );
      await _deferJoinRefusal(tester, h, 'hangar');
      expect(hangar.writes, 1);
      final pending = store.read(h.owner)[_membership]!;
      expect(pending.hangar, isFalse);
      expect(pending.hangarVersion, isNotNull);

      expect((await _saveHangarRefusal(hangar)).status, 'rejected');
      expect(hangar.writes, 2);
      final retained = store.read(h.owner)[_membership];
      expect(retained?.hangar, isFalse);
      expect(retained?.hangarVersion, pending.hangarVersion);
      expect(hangar.selected, {'A', 'B'});

      hangar.outcome = _accepted;
      await tester.pump(const Duration(seconds: 6));
      await h.settle(tester);
      expect(hangar.writes, 3);
      expect(hangar.selected, {'A'});
      expect(store.file.existsSync(), isFalse);
      await h.dispose(tester);
    },
  );

  testWidgets(
    'JOIN-SHARING FIX7: event retry requires confirmation after a failed version read',
    (tester) async {
      final events = event_fixture.Harness()..joinedAt = membershipTime;
      final snapshot = events.snapshot;
      events.snapshot = {...snapshot, 'revision': null};
      final store = _pendingStore();
      final recovery = await _recovery(store, events: events.controller);
      final joined = target('B');
      recovery.rememberPending(
        _owner,
        joined,
        const PendingJoinChoice(events: _enabledEvents),
      );
      expect(
        await recovery.saveEvents(_owner, joined, _enabledEvents),
        isFalse,
      );
      expect(events.controller.error, 'events.response_invalid');
      expect(events.writes, isEmpty);
      // CONSENT-STATE D599A
      expect(recovery.hasRetry(_membership), isFalse);
      expect(recovery.isRecovered(_membership), isTrue);
      expect(store.read(_owner)[_membership]?.eventRevision, isNull);

      events.snapshot = snapshot;
      await events.controller.refresh();
      expect(events.controller.canEdit, isTrue);
      await tester.pump(const Duration(seconds: 6));

      expect(events.writes, isEmpty);
      expect(recovery.hasRetry(_membership), isFalse);
      expect(recovery.isRecovered(_membership), isTrue);
      final memory = recovery.pendingChoice(_membership)!;
      final disk = store.read(_owner)[_membership]!;
      expect(memory.events, _enabledEvents);
      expect(memory.eventRevision, isNull);
      expect(disk.events, _enabledEvents);
      expect(disk.eventRevision, isNull);
      await tester.runAsync(events.close);
    },
  );

  testWidgets(
    'JOIN-SHARING FIX7: hangar retry requires confirmation after a failed version read',
    (tester) async {
      final hangar = _FailingHangarRead();
      addTearDown(hangar.events.close);
      final store = _pendingStore();
      final recovery = await _recovery(store, hangar: hangar);
      final joined = target('B');
      recovery.rememberPending(
        _owner,
        joined,
        const PendingJoinChoice(hangar: true),
      );
      expect(await recovery.saveHangar(_owner, joined, true), isFalse);
      expect(hangar.writes, 0);
      // CONSENT-STATE D599A
      expect(recovery.hasRetry(_membership), isFalse);
      expect(recovery.isRecovered(_membership), isTrue);
      expect(store.read(_owner)[_membership]?.hangarVersion, isNull);

      hangar.failRead = false;
      await tester.pump(const Duration(seconds: 6));

      expect(hangar.writes, 0);
      expect(hangar.selected, {'A'});
      expect(recovery.hasRetry(_membership), isFalse);
      expect(recovery.isRecovered(_membership), isTrue);
      final memory = recovery.pendingChoice(_membership)!;
      final disk = store.read(_owner)[_membership]!;
      expect(memory.hangar, isTrue);
      expect(memory.hangarVersion, isNull);
      expect(disk.hangar, isTrue);
      expect(disk.hangarVersion, isNull);
    },
  );

  testWidgets(
    'CONSENT-STATE #28: unavailable directory requires refresh before hangar save',
    (tester) async {
      final hangar = JoinHangarFixture()
        ..options.remove('C')
        ..outcome = _rejected;
      addTearDown(hangar.events.close);
      final store = _pendingStore();
      final fixture = SharingFixture();
      final recovery = await _recovery(store, hangar: hangar, fixture: fixture);
      hangarExplicitSave[hangar] = recovery.captureHangarSave;
      addTearDown(() {
        hangarExplicitSave[hangar] = null;
      });
      final joined = target('B');
      recovery.rememberPending(
        _owner,
        joined,
        const PendingJoinChoice(hangar: true),
      );
      expect(await recovery.saveHangar(_owner, joined, true), isFalse);
      expect(hangar.writes, 1);
      // CONSENT-STATE D599A
      expect(recovery.hasRetry(_membership), isFalse);
      expect(recovery.pendingChoice(_membership)?.hangar, isTrue);
      expect(store.read(_owner)[_membership]?.hangarVersion, isNull);
      final writesBeforeRefusal = hangar.writes;

      fixture.failTargets = true;
      await recovery.privacy.refreshCommunityTargets();
      expect(recovery.privacy.communityTargetsFailed, isTrue);
      hangar.outcome = _accepted;
      expect((await _saveHangarRefusal(hangar)).error, 'refreshRequired');
      expect(recovery.privacy.communityTargetsFailed, isTrue);
      // CONSENT-STATE #14
      expect(recovery.pendingChoice(_membership)?.hangar, isFalse);
      expect(recovery.hasRetry(_membership), isTrue);
      expect(store.file.existsSync(), isTrue);

      fixture.failTargets = false;
      await recovery.privacy.refreshCommunityTargets();
      expect(recovery.privacy.communityTargetsFailed, isFalse);
      await tester.pump(const Duration(seconds: 6));
      expect(hangar.writes - writesBeforeRefusal, 0);
      expect(hangar.selected, {'A'});
      expect(recovery.pendingChoice(_membership), isNull);
      expect(store.file.existsSync(), isFalse);
      expect((await _saveHangarRefusal(hangar)).status, 'accepted');
      expect(hangar.writes - writesBeforeRefusal, 1);
      expect(hangar.selected, {'A'});
      expect(store.file.existsSync(), isFalse);
    },
  );
}

Future<void> _deferJoinRefusal(
  WidgetTester tester,
  Harness h,
  String lane,
) async {
  h.port.targets = CommunitySharingTargets(
    primaryFleetCode: 'A',
    communities: [target('A'), target('B')],
  );
  await h.controller.refresh();
  await h.settle(tester);
  final checkbox = find.byKey(Key('community-sharing-$lane'));
  await tester.ensureVisible(checkbox);
  await tester.pumpAndSettle();
  // Activity is not ticked to begin with; the ship list is.
  if (lane != 'events') await tester.tap(checkbox.hitTestable());
  await tester.pump();
  expect(tester.widget<StarBridgeCheckboxTile>(checkbox).value, isFalse);
  // Ships were shared before he had answered: only they had been ticked.
  final online = find.byKey(const Key('community-sharing-1'));
  if (!tester.widget<StarBridgeCheckboxTile>(online).value) {
    await tester.ensureVisible(online);
    await tester.pumpAndSettle();
    await tester.tap(online);
    await tester.pump();
    expect(tester.widget<StarBridgeCheckboxTile>(online).value, isTrue);
  }
  await tester.tap(find.byKey(const Key('community-sharing-confirm')));
  await h.settle(tester);
  await tester.tap(find.byKey(const Key('community-sharing-later')));
  await h.settle(tester);
}

Future<CommunityHangarSharingOutcome> _saveHangarRefusal(
  JoinHangarFixture hangar,
) async {
  final selected = (await hangar.readHangarSharing()).options
      .where((row) => row.selected && row.communityCode != 'B')
      .map((row) => row.targetRef)
      .toList();
  final editor = CommunityOrganizationSharingAdapter(hangar);
  final draft = await editor.read(null);
  return editor.save(draft.editRef, null, null, selected);
}

Future<CommunitySharingRecovery> _recovery(
  CommunityJoinPendingStore store, {
  EventSharingController? events,
  JoinHangarFixture? hangar,
  SharingFixture? fixture,
  String Function()? ownerKey,
  Future<String?> Function()? readOwner,
  bool savedScope = true,
  int? Function()? sessionGeneration,
}) async {
  final port = fixture ?? SharingFixture();
  final activeOwner = ownerKey ?? () => _owner;
  port.settings = port.settings.copyWith(
    communities: [if (savedScope) target('B').choice(fields: 1)],
  );
  final privacy = LocalPrivacyController(port);
  addTearDown(privacy.dispose);
  await privacy.refresh();
  final recovery = CommunitySharingRecovery(
    privacy: privacy,
    ready: () => true,
    hangarSharing: hangar,
    accountKey: activeOwner,
    pendingStore: store,
    eventController: events,
    readOwner: readOwner ?? () async => activeOwner(),
    acceptOwner: (owner) => owner == activeOwner(),
    currentOwner: activeOwner,
    sessionGeneration: sessionGeneration,
    isDisposed: () => false,
    promptMembership: () => null,
    onChanged: () {},
  );
  addTearDown(recovery.dispose);
  return recovery;
}

CommunityJoinPendingStore _pendingStore() {
  final directory = Directory.current.createTempSync('starbridge-join-fix7-');
  addTearDown(() => directory.deleteSync(recursive: true));
  return CommunityJoinPendingStore(File('${directory.path}/pending.json'));
}

class _SaveBarrier {
  _SaveBarrier() {
    addTearDown(() {
      if (!release.isCompleted) release.complete();
    });
  }

  bool _entered = false;
  final release = Completer<void>();

  Future<void> expectEntered(WidgetTester tester) async {
    // The save path does real file I/O before reaching the mock, so give it
    // real time as well as fake-clock pumps (bounded, then fail).
    for (var i = 0; i < 200 && !_entered; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(
      _entered,
      isTrue,
      reason: 'The expected mock operation was not reached.',
    );
  }

  Future<void> wait() {
    if (_entered) throw StateError('The mock operation entered twice.');
    _entered = true;
    return release.future;
  }
}

class _VersionedHangar extends JoinHangarFixture {
  _VersionedHangar() {
    options.remove('C');
  }

  final _versions = <String, int>{};
  final _originalRefs = <String, Map<String, String>>{};
  final attemptedVersions = <int?>[];
  Future<void> Function()? beforeSave;
  bool rotateRefs = false;
  bool failRead = false;

  @override
  Future<CommunityHangarSharing> readHangarSharing() async {
    if (failRead) throw StateError('Fixture edit read failed');
    final value = await super.readHangarSharing();
    _versions[value.editRef] = int.parse(value.version!, radix: 16);
    if (!rotateRefs) return value;
    final refs = <String, String>{};
    final options = [
      for (final (index, row) in value.options.indexed)
        {
          'targetRef': (reads * 100 + index).toRadixString(16).padLeft(32, '0'),
          'communityCode': row.communityCode,
          'name': row.name,
          'selected': row.selected,
        },
    ];
    for (final (index, row) in value.options.indexed) {
      refs[options[index]['targetRef']! as String] = row.targetRef;
    }
    _originalRefs[value.editRef] = refs;
    return CommunityHangarSharing.parse({
      'schemaVersion': 1,
      'maximumTargets': CommunityHangarSharing.maximumTargets,
      'editRef': value.editRef,
      'version': value.version,
      'usesExplicitTargets': value.usesExplicitTargets,
      'options': options,
    });
  }

  @override
  Future<CommunityHangarSharingOutcome> saveHangarSharing(
    String editRef,
    List<String> refs, {
    bool includeImages = false,
  }) async {
    final expected = _versions[editRef];
    attemptedVersions.add(expected);
    if (expected != revision) {
      return const CommunityHangarSharingOutcome(
        'rejected',
        error: 'refreshRequired',
      );
    }
    await beforeSave?.call();
    final original = _originalRefs[editRef];
    return super.saveHangarSharing(
      editRef,
      original == null ? refs : refs.map((ref) => original[ref]!).toList(),
      includeImages: includeImages,
    );
  }
}

class _SilentReadFixture extends SharingFixture {
  Future<void> Function()? beforeRead;

  @override
  Future<LocalPrivacySnapshot> read() async {
    await beforeRead?.call();
    return super.read();
  }
}

class _GuardedScopeFixture extends SharingFixture
    implements GuardedLocalPrivacyPort {
  String? saveError;
  bool storesScope = true;
  int attempts = 0;

  @override
  Future<LocalPrivacySnapshot> saveExpectingPublication(
    LocalPrivacySettings settings, {
    required int publicationRevision,
  }) async {
    return save(settings);
  }

  @override
  Future<LocalPrivacySnapshot> save(LocalPrivacySettings settings) async {
    attempts++;
    if (saveError case final error?) throw BridgeClientException(error);
    return super.save(
      storesScope
          ? settings
          : settings.copyWith(communities: this.settings.communities),
    );
  }

  @override
  Future<PrivacyPublicationView> publication(
    String action, {
    int? revision,
    bool firstOfficialDefault = false,
  }) async => PrivacyPublicationView(
    publicationState,
    revision: this.revision,
    firstUseRequired: false,
  );
}

class _FailingHangarRead extends JoinHangarFixture {
  bool failRead = true;

  @override
  Future<CommunityHangarSharing> readHangarSharing() async {
    if (failRead) throw StateError('Fixture read failed');
    return super.readHangarSharing();
  }
}
