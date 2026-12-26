import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/runtime/community_join_pending_store.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_checkbox_tile.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/communities/community_hangar_sharing_port.dart';
import 'package:starbridge_flutter/features/communities/community_organization_sharing_adapter.dart';
import 'package:starbridge_flutter/features/settings/community_sharing.dart';
import 'package:starbridge_flutter/features/settings/event_sharing_controller.dart';
import 'package:starbridge_flutter/features/settings/event_scope_editor.dart';
import 'package:starbridge_flutter/features/settings/organization_privacy_pane.dart';
import 'package:starbridge_flutter/features/settings/privacy_live_sharing_panel.dart';
import 'package:starbridge_flutter/features/settings/privacy_publication_port.dart';
import 'package:starbridge_flutter/features/settings/sharing_status_presentation.dart';

import '../features/settings/community_join_hangar_choice_test.dart'
    show JoinHangarFixture;
import '../features/settings/community_sharing_test.dart'
    show SharingFixture, target, membershipTime;
import '../features/settings/event_sharing_controller_test.dart'
    as event_fixture;
import 'community_sharing_flow_test.dart' show Harness;
import '../support/data_root_fixture.dart';

void main() {
  test(
    'pending join recovery copies once and clearing leaves bootstrap intact',
    () {
      final f = DataRootFixture();
      addTearDown(f.dispose);
      final source = f.oldFile('ui-community-join-pending-v1.json');
      const owner = 'synthetic-owner';
      final choices = {
        ('org', '2026-01-01T00:00:00Z'): const PendingJoinChoice(
          scopeFields: 1,
        ),
      };
      expect(CommunityJoinPendingStore(source).replace(owner, choices), isTrue);
      final store = CommunityJoinPendingStore(source, dataRoot: f.resolver);
      f.select();
      expect(store.read(owner).values.single.scopeFields, 1);
      expect(store.replace(owner, {}), isTrue);
      expect(store.read(owner), isEmpty);
      expect(source.existsSync(), isTrue);
    },
  );

  testWidgets(
    'CONSENT-STATE #11: unfinished event refusal is replayed after restart',
    (tester) async {
      final events = event_fixture.Harness()
        ..joinedAt = membershipTime
        ..failSave = true;
      final store = _pendingStore();
      final before = await Harness.create(
        tester,
        eventSession: events.session,
        pendingStore: store,
      );
      _setTargets(before);
      await before.controller.refresh();
      await before.settle(tester);
      // Not ticked to begin with, and confirmed so.
      expect(
        tester
            .widget<StarBridgeCheckboxTile>(
              find.byKey(const Key('community-sharing-events')),
            )
            .value,
        isFalse,
      );
      await tester.tap(find.byKey(const Key('community-sharing-confirm')));
      await before.settle(tester);
      expect(store.file.existsSync(), isTrue);
      expect(events.writes, hasLength(1));
      final settings = before.port.settings;
      await before.dispose(tester);

      events.failSave = false;
      final after = await Harness.create(
        tester,
        eventSession: events.session,
        pendingStore: store,
      );
      after.port.settings = settings;
      _setTargets(after);
      await after.controller.refresh();
      await after.settle(tester);
      expect(events.writes, hasLength(2));
      final saved = events.snapshot['settings'] as Map;
      final row = (saved['communities'] as List).single as Map;
      expect((row['choice'] as Map)['enabled'], isFalse);
      expect(store.file.existsSync(), isFalse);
      await after.dispose(tester);
      await tester.runAsync(events.close);
    },
  );

  for (final scopeSaved in [false, true]) {
    testWidgets(
      'an automatic default left by the last version is asked about, not written: scope saved $scopeSaved',
      (tester) async {
        final events = event_fixture.Harness()..joinedAt = membershipTime;
        final hangar = JoinHangarFixture();
        addTearDown(hangar.events.close);
        final settings = EventSharingController(events.session);
        await settings.refresh();
        final key = settings.accountKey!;
        settings.dispose();
        final store = _pendingStore();
        store.replace(key.substring(key.indexOf(':') + 1), {
          ('b', membershipTime): PendingJoinChoice(
            scopeFields: scopeSaved ? null : 15,
            events: const EventSharingChoice(
              enabled: true,
              selectedTypes: EventSharingChoice.allTypes,
            ),
            hangar: true,
            automatic: true,
          ),
        });
        final h = await Harness.create(
          tester,
          eventSession: events.session,
          hangar: hangar,
          pendingStore: store,
        );
        _setTargets(h);
        if (scopeSaved) {
          h.port.settings = h.port.settings.copyWith(
            communities: [
              ...h.port.settings.communities!,
              target('B').choice(fields: 15),
            ],
          );
        }
        final before = h.port.settings.toJson();
        await h.controller.refresh();
        await h.settle(tester);
        for (var i = 0; i < 3; i++) {
          await tester.pump(const Duration(seconds: 6));
          await h.settle(tester);
        }
        await tester.pump(const Duration(minutes: 5));
        await h.settle(tester);
        expect(h.port.settings.toJson(), before);
        expect(events.writes, isEmpty);
        expect(hangar.writes, 0);
        expect(h.controller.communitySharingUnsaved.value, isFalse);
        final asked = find.byKey(const Key('community-sharing-dialog'));
        expect(asked, scopeSaved ? findsNothing : findsOneWidget);
        if (!scopeSaved) {
          for (final (item, ticked) in [
            ('1', true),
            ('hangar', true),
            ('events', false),
          ]) {
            expect(
              tester
                  .widget<StarBridgeCheckboxTile>(
                    find.byKey(Key('community-sharing-$item')),
                  )
                  .value,
              ticked,
              reason: item,
            );
          }
          await tester.tap(find.byKey(const Key('community-sharing-confirm')));
          await h.settle(tester);
          expect(asked, findsNothing);
          expect(h.port.settings.communities!.last.fields, 15);
          expect(hangar.selected, contains('B'));
        }
        await h.dispose(tester);
        await tester.runAsync(events.close);
      },
    );
  }

  for (final share in [true, false]) {
    testWidgets(
      'his own answer over a leftover default survives a restart: share $share',
      (tester) async {
        final events = event_fixture.Harness()..joinedAt = membershipTime;
        final hangar = JoinHangarFixture();
        addTearDown(hangar.events.close);
        final reader = EventSharingController(events.session);
        await reader.refresh();
        final key = reader.accountKey!;
        reader.dispose();
        final store = _pendingStore();
        final owner = key.substring(key.indexOf(':') + 1);
        store.replace(owner, {
          ('b', membershipTime): const PendingJoinChoice(
            scopeFields: 15,
            events: EventSharingChoice(
              enabled: true,
              selectedTypes: EventSharingChoice.allTypes,
            ),
            hangar: true,
            automatic: true,
          ),
        });
        var h = await Harness.create(
          tester,
          eventSession: events.session,
          hangar: hangar,
          pendingStore: store,
        );
        _setTargets(h);
        await h.controller.refresh();
        await h.settle(tester);
        h.port.failSave = true;
        if (share) {
          await tester.tap(find.byKey(const Key('community-sharing-2')));
          await tester.pump();
        }
        await tester.tap(
          find.byKey(Key('community-sharing-${share ? 'confirm' : 'none'}')),
        );
        await h.settle(tester);
        final kept = store.read(owner)[('b', membershipTime)]!;
        expect(kept.scopeFields, share ? 13 : 0);
        // Switching off went ahead without the four items.
        expect(kept.hangar, share ? isTrue : isNull);
        expect(kept.events, isNull);
        final settings = h.port.settings;
        await h.dispose(tester);
        h = await Harness.create(
          tester,
          eventSession: events.session,
          hangar: hangar,
          pendingStore: store,
        );
        _setTargets(h);
        h.port.settings = settings;
        await h.controller.refresh();
        await h.settle(tester);
        final asked = find.byKey(const Key('community-sharing-dialog'));
        if (share) {
          // Nothing goes on by itself: he sees his own ticks again.
          expect(h.port.settings.toJson(), settings.toJson());
          h.controller.requestCommunityConfirmation!();
          await h.settle(tester);
          expect(asked, findsOneWidget);
          expect(
            [
              for (final item in ['1', '2', '4', '8'])
                _checked(tester, 'community-sharing-$item'),
            ],
            [true, false, true, true],
          );
          expect(_checked(tester, 'community-sharing-hangar'), isTrue);
          await tester.tap(find.byKey(const Key('community-sharing-confirm')));
          await h.settle(tester);
        }
        expect(asked, findsNothing);
        expect(h.port.settings.communities!.last.fields, share ? 13 : 0);
        expect(hangar.selected.contains('B'), share);
        await h.dispose(tester);
        await tester.runAsync(events.close);
      },
    );
  }

  for (final organizationPage in [false, true]) {
    testWidgets(
      organizationPage
          ? 'CONSENT-STATE #13: organization page retry writes only after confirmation'
          : 'CONSENT-STATE #13: organization sharing retry opens explicit confirmation',
      (tester) async {
        final store = _pendingStore();
        final hangar = JoinHangarFixture()..options.removeAll({'B', 'C'});
        addTearDown(hangar.events.close);
        final before = await Harness.create(
          tester,
          hangar: hangar,
          pendingStore: store,
        );
        _setTargets(before);
        await before.controller.refresh();
        await before.settle(tester);
        await tester.tap(find.byKey(const Key('community-sharing-confirm')));
        await before.settle(tester);
        expect(store.read(before.owner)[('b', membershipTime)]?.hangar, isTrue);
        final settings = before.port.settings;
        await before.dispose(tester);

        hangar.options.add('B');
        final theme = buildStarBridgeTheme(
          FutureRestraintStyle.resolve(AppearanceMode.dark),
          const Locale('zh', 'CN'),
        );
        final after = await Harness.create(
          tester,
          hangar: hangar,
          pendingStore: store,
          home: (controller) => ListenableBuilder(
            listenable: controller,
            builder: (_, _) => controller.draft == null
                ? const SizedBox()
                : Theme(
                    data: theme,
                    child: organizationPage
                        ? SingleChildScrollView(
                            child: OrganizationPrivacyPane(
                              controller: controller,
                              communityCode: 'B',
                            ),
                          )
                        : PrivacyLiveSharingPanel(controller: controller),
                  ),
          ),
        );
        after.port.settings = settings;
        _setTargets(after);
        await after.controller.refresh();
        await after.settle(tester);
        // CONSENT-STATE D599A
        expect(hangar.writes, 0);
        expect(find.byKey(const Key('community-sharing-dialog')), findsNothing);
        final retry = find.text('共享设置未保存，点此重试');
        expect(retry, findsOneWidget);
        final retryAction = find.byKey(
          Key(
            organizationPage
                ? 'organization-privacy-unsaved-retry'
                : 'privacy-community-review',
          ),
        );
        await tester.ensureVisible(retryAction);
        expect(retryAction.hitTestable(), findsOneWidget);
        await tester.tap(retryAction);
        await after.settle(tester);
        expect(hangar.writes, 0);
        expect(
          find.byKey(const Key('community-sharing-dialog')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('community-sharing-confirm')));
        await after.settle(tester);
        expect(hangar.selected, {'A', 'B'});
        expect(hangar.writes, 1);
        expect(after.port.writes, 0);
        expect(store.file.existsSync(), isFalse);
        expect(find.byKey(const Key('community-sharing-dialog')), findsNothing);
        await after.dispose(tester);
      },
    );
  }

  testWidgets('failed restart recovery preselects the saved hangar refusal', (
    tester,
  ) async {
    final store = _pendingStore()
      ..replace('initial-account', {
        ('b', membershipTime): const PendingJoinChoice(
          hangar: false,
        ), // JOIN-SHARING FIX5
      });
    final hangar = JoinHangarFixture()..options.remove('B');
    addTearDown(hangar.events.close);
    final h = await Harness.create(tester, hangar: hangar, pendingStore: store);
    _setTargets(h);
    h.port.settings = h.port.settings.copyWith(
      communities: [
        ...h.port.settings.communities!,
        target('B').choice(fields: 7),
      ],
    );
    await h.controller.refresh();
    await h.settle(tester);
    // A refusal whose authority is unavailable stays pending for automatic retry.
    expect(find.byKey(const Key('community-sharing-dialog')), findsNothing);
    expect(hangar.writes, 0);
    expect(store.file.existsSync(), isTrue);
    await h.dispose(tester);
  });

  for (final change in [
    'rejoined',
    'left',
    'changed account',
    'corrupt file',
  ]) {
    testWidgets('restart ignores unfinished choices when $change', (
      tester,
    ) async {
      final store = _pendingStore()
        ..replace('initial-account', {
          ('b', membershipTime): PendingJoinChoice(
            events: const EventSharingChoice(enabled: false, selectedTypes: 1),
            hangar: false,
          ),
        });
      if (change == 'corrupt file') store.file.writeAsStringSync('{broken');
      final hangar = JoinHangarFixture();
      addTearDown(hangar.events.close);
      final h = await Harness.create(
        tester,
        hangar: hangar,
        pendingStore: store,
      );
      if (change == 'changed account') h.owner = 'second-account';
      _setTargets(
        h,
        joined: change != 'left',
        joinedAt: change == 'rejoined'
            ? '2026-10-01T00:00:00Z'
            : membershipTime,
      );
      await h.controller.refresh();
      await h.settle(tester);
      expect(hangar.writes, 0);
      expect(store.file.existsSync(), isFalse);
      if (change == 'left') {
        expect(find.byKey(const Key('community-sharing-dialog')), findsNothing);
      } else {
        expect(find.text('Organization B'), findsOneWidget);
        expect(_checked(tester, 'community-sharing-hangar'), isTrue);
      }
      await h.dispose(tester);
    });
  }

  testWidgets(
    'join saves scope and events before a late hangar row, including after same-account invalidation',
    (tester) async {
      final events = event_fixture.Harness()..joinedAt = membershipTime;
      final hangar = JoinHangarFixture()..options.remove('B');
      addTearDown(hangar.events.close);
      final h = await Harness.create(
        tester,
        hangar: hangar,
        eventSession: events.session,
      );
      await h.controller.refresh();
      await h.settle(tester);
      await tester.tap(find.byKey(const Key('community-sharing-confirm')));
      await h.settle(tester);
      expect(h.port.settings.communities!.last.fields, 15);
      expect(events.writes, hasLength(1));
      expect(hangar.writes, 0);
      // CONSENT-STATE D599A
      expect(find.textContaining('稍后自动重试'), findsNothing);

      h.port.events.add(null);
      await tester.pump();
      await h.controller.refresh();
      hangar.options.add('B');
      await tester.pump(const Duration(seconds: 6));
      await h.settle(tester);
      expect(hangar.writes, 0);
      await tester.tap(find.byKey(const Key('community-sharing-confirm')));
      await h.settle(tester);
      expect(hangar.selected, {'A', 'B'});
      expect(hangar.writes, 1);
      expect(h.port.writes, 1);
      expect(events.writes, hasLength(1));
      await h.dispose(tester);
      await tester.runAsync(events.close);
    },
  );

  testWidgets('changing accounts discards a pending hangar choice', (
    tester,
  ) async {
    final hangar = JoinHangarFixture()..options.remove('B');
    addTearDown(hangar.events.close);
    final h = await Harness.create(tester, hangar: hangar);
    await h.controller.refresh();
    await h.settle(tester);
    await tester.tap(find.byKey(const Key('community-sharing-confirm')));
    await h.settle(tester);
    h.owner = 'second-account';
    h.port.events.add(null);
    await tester.pump();
    await h.controller.refresh();
    hangar.options.add('B');
    await tester.pump(const Duration(seconds: 6));
    await h.settle(tester);
    expect(hangar.writes, 0);
    await h.dispose(tester);
  });

  testWidgets(
    'deferred recovery names the organization and writes only on confirmation',
    (tester) async {
      final h = await Harness.create(
        tester,
        fixture: _ConfirmedSharingFixture(),
      );
      h.port.targets = CommunitySharingTargets(
        communities: [target('A'), target('B')],
        primaryFleetCode: 'A',
      );
      await h.controller.refresh();
      await h.settle(tester);
      await tester.tap(find.byKey(const Key('community-sharing-later')));
      await h.settle(tester);
      expect(find.byKey(const Key('community-sharing-dialog')), findsNothing);
      expect(h.port.writes, 0);
      expect(h.port.applies, 0);
      expect(unconfirmedOrganizationNames(h.port.settings, h.port.targets), [
        'Organization B',
      ]);
      h.controller.requestCommunityConfirmation!.call();
      await h.settle(tester);
      await tester.tap(find.byKey(const Key('community-sharing-confirm')));
      await h.settle(tester);
      expect(h.port.settings.communities!.last.fields, 15);
      expect(h.port.applies, 1);
      expect(
        unconfirmedOrganizationNames(h.port.settings, h.port.targets),
        isEmpty,
      );
      await h.dispose(tester);
    },
  );

  for (final state in ['applied', 'withdrawn', 'withdrawalPending']) {
    testWidgets('a new membership shares nothing before he answers: $state', (
      tester,
    ) async {
      final joined = _recentMembership();
      final events = event_fixture.Harness()..joinedAt = joined.joinedAt;
      final fixture = _ConfirmedSharingFixture()..publicationState = state;
      final hangar = JoinHangarFixture();
      addTearDown(hangar.events.close);
      final h = await Harness.create(
        tester,
        fixture: fixture,
        hangar: hangar,
        eventSession: events.session,
      );
      h.port.targets = CommunitySharingTargets(
        communities: [target('A')],
        primaryFleetCode: 'A',
      );
      await h.controller.refresh();
      await h.settle(tester);
      h.port.targets = CommunitySharingTargets(
        communities: [target('A'), joined],
        primaryFleetCode: 'A',
      );
      h.memberships.value++;
      await tester.pump(const Duration(milliseconds: 100));
      await h.settle(tester);
      expect(h.port.writes, 0);
      expect(hangar.writes, 0);
      expect(events.writes, isEmpty);
      await h.dispose(tester);
      await tester.runAsync(events.close);
    });
  }

  testWidgets(
    'explicit event refusal cancels old join retry and restart recovery',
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
      await _confirmAndDefer(tester, h);
      expect(store.file.existsSync(), isTrue);
      events.failSave = false;
      final settingsPage = EventSharingController(events.session);
      await tester.pump();
      await settingsPage.refresh();
      expect(
        await settingsPage.saveChoices({
          'B': const EventSharingChoice(enabled: false, selectedTypes: 1),
        }),
        isTrue,
      );
      settingsPage.dispose();
      expect(store.file.existsSync(), isFalse);
      final writeCount = events.writes.length;
      await tester.pump(const Duration(seconds: 6));
      await h.settle(tester);
      expect(events.writes, hasLength(writeCount));
      expect(store.file.existsSync(), isFalse);
      final settings = h.port.settings;
      await h.dispose(tester);

      final restarted = await Harness.create(
        tester,
        eventSession: events.session,
        pendingStore: store,
      );
      restarted.port.settings = settings;
      _setTargets(restarted);
      await restarted.controller.refresh();
      await restarted.settle(tester);
      expect(events.writes, hasLength(writeCount));
      final savedRows =
          (events.snapshot['settings'] as Map)['communities'] as List;
      final row = savedRows.cast<Map>().singleWhere(
        (row) => row['code'] == 'B',
      );
      expect((row['choice'] as Map)['enabled'], isFalse);
      await restarted.dispose(tester);
      await tester.runAsync(events.close);
    },
  );

  for (final external in [false, true]) {
    testWidgets(
      '${external ? 'external hangar update retains' : 'explicit hangar refusal clears'} the pending enable without replay',
      (tester) async {
        final store = _pendingStore();
        final hangar = JoinHangarFixture()
          ..options.remove('C')
          ..outcome = const CommunityHangarSharingOutcome(
            'rejected',
            error: 'unavailable',
          );
        addTearDown(hangar.events.close);
        final h = await Harness.create(
          tester,
          hangar: hangar,
          pendingStore: store,
        );
        await _confirmAndDefer(tester, h);
        expect(store.read(h.owner)[('b', membershipTime)]?.hangar, isTrue);
        hangar.outcome = const CommunityHangarSharingOutcome('accepted');
        if (external) {
          final editor = await hangar.readHangarSharing();
          await hangar.saveHangarSharing(
            editor.editRef,
            editor.options
                .where((row) => row.selected)
                .map((row) => row.targetRef)
                .toList(),
          );
        } else {
          final editor = CommunityOrganizationSharingAdapter(hangar);
          final draft = await editor.read(null);
          expect(
            (await editor.save(
              draft.editRef,
              null,
              null,
              draft.selectedRefs,
            )).status,
            'accepted',
          );
        }
        expect(store.file.existsSync(), external);
        final writeCount = hangar.writes;
        await tester.pump(const Duration(seconds: 6));
        await h.settle(tester);
        expect(hangar.writes, writeCount);
        // CONSENT-STATE D599A
        expect(store.file.existsSync(), external);
        final settings = h.port.settings;
        await h.dispose(tester);

        final restarted = await Harness.create(
          tester,
          hangar: hangar,
          pendingStore: store,
        );
        restarted.port.settings = settings;
        _setTargets(restarted);
        await restarted.controller.refresh();
        await restarted.settle(tester);
        expect(hangar.selected, {'A'});
        expect(hangar.writes, writeCount);
        expect(store.file.existsSync(), external);
        await restarted.dispose(tester);
      },
    );
  }

  testWidgets(
    'CONSENT-STATE #13: positive scope stays pending across timer and restart',
    (tester) async {
      final store = _pendingStore();
      final hangar = JoinHangarFixture()..options.remove('B');
      addTearDown(hangar.events.close);
      final h = await Harness.create(
        tester,
        hangar: hangar,
        pendingStore: store,
      );
      h.port.failSave = true;
      await _confirmAndDefer(tester, h);
      // CONSENT-STATE D599A
      expect(store.read(h.owner)[('b', membershipTime)]?.scopeFields, 15);
      h.port.failSave = false;
      await tester.pump(const Duration(seconds: 6));
      await h.settle(tester);
      expect(h.port.settings.communities!.any(target('B').matches), isFalse);
      expect(store.read(h.owner)[('b', membershipTime)]?.hangar, isTrue);
      final settings = h.port.settings;
      await h.dispose(tester);

      hangar.options.add('B');
      final restarted = await Harness.create(
        tester,
        hangar: hangar,
        pendingStore: store,
      );
      restarted.port.settings = settings;
      _setTargets(restarted);
      await restarted.controller.refresh();
      await restarted.settle(tester);
      expect(restarted.port.writes, 0);
      expect(hangar.writes, 0);
      expect(
        store.read(restarted.owner)[('b', membershipTime)]?.scopeFields,
        15,
      );
      restarted.controller.requestCommunityConfirmation!.call();
      await restarted.settle(tester);
      await tester.tap(find.byKey(const Key('community-sharing-confirm')));
      await restarted.settle(tester);
      expect(hangar.selected, {'A', 'B'});
      expect(store.file.existsSync(), isFalse);
      await restarted.dispose(tester);
    },
  );

  testWidgets(
    'account round trip clears the old journal before recovery is eligible',
    (tester) async {
      final store = _pendingStore();
      final hangar = JoinHangarFixture()..options.remove('B');
      addTearDown(hangar.events.close);
      final h = await Harness.create(
        tester,
        hangar: hangar,
        pendingStore: store,
      );
      await _confirmAndDefer(tester, h);
      expect(store.file.existsSync(), isTrue);
      h.ready = false;
      h.owner = 'second-account';
      h.port.events.add(null);
      await tester.pump();
      expect(store.file.existsSync(), isFalse);
      h.owner = 'initial-account';
      h.port.events.add(null);
      await tester.pump();
      hangar.options.add('B');
      h.ready = true;
      h.flow.wake(accountChanged: true);
      await h.controller.refresh();
      await h.settle(tester);
      expect(hangar.writes, 0);
      expect(find.byKey(const Key('community-sharing-dialog')), findsNothing);
      await h.dispose(tester);
    },
  );

  for (final state in ['paused', 'withdrawn']) {
    testWidgets('D93 waits for in-flight publication status returning $state', (
      tester,
    ) async {
      final fixture = _ConfirmedSharingFixture();
      final hangar = JoinHangarFixture();
      addTearDown(hangar.events.close);
      final h = await Harness.create(tester, fixture: fixture, hangar: hangar);
      _setTargets(h, joined: false);
      await h.controller.refresh();
      await h.settle(tester);
      final pending = Completer<void>();
      fixture.statusBarrier = pending.future;
      final reading = h.controller.refreshPublication();
      final joined = _recentMembership();
      _setTargets(h, joinedAt: joined.joinedAt);
      h.memberships.value++;
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(h.port.writes, 0);
      fixture.publicationState = state;
      pending.complete();
      await reading;
      await h.settle(tester);
      expect(h.port.writes, 0);
      expect(hangar.writes, 0);
      expect(h.port.settings.communities!.any(joined.matches), isFalse);
      await h.dispose(tester);
    });
  }

  testWidgets('explicit no-sharing blocks a default for the same membership', (
    tester,
  ) async {
    final hangar = JoinHangarFixture();
    addTearDown(hangar.events.close);
    final h = await Harness.create(
      tester,
      fixture: _ConfirmedSharingFixture(),
      hangar: hangar,
    );
    final joined = _recentMembership();
    h.port.settings = h.port.settings.copyWith(
      communities: [target('A').choice(fields: 1), joined.choice()],
    );
    h.port.targets = CommunitySharingTargets(
      communities: [target('A')],
      primaryFleetCode: 'A',
    );
    await h.controller.refresh();
    await h.settle(tester);
    h.port.targets = CommunitySharingTargets(
      communities: [target('A'), joined],
      primaryFleetCode: 'A',
    );
    h.memberships.value++;
    await tester.pump(const Duration(milliseconds: 100));
    await h.settle(tester);
    expect(h.port.writes, 0);
    expect(hangar.writes, 0);
    expect(find.byKey(const Key('community-sharing-dialog')), findsNothing);
    await h.dispose(tester);
  });
}

Future<void> _confirmAndDefer(WidgetTester tester, Harness h) async {
  _setTargets(h);
  await h.controller.refresh();
  await h.settle(tester);
  await tester.tap(find.byKey(const Key('community-sharing-confirm')));
  await h.settle(tester);
  await tester.tap(find.byKey(const Key('community-sharing-later')));
  await h.settle(tester);
}

CommunityJoinPendingStore _pendingStore() {
  final directory = Directory.current.createTempSync('starbridge-join-test-');
  addTearDown(() => directory.deleteSync(recursive: true));
  return CommunityJoinPendingStore(File('${directory.path}/pending.json'));
}

void _setTargets(
  Harness h, {
  bool joined = true,
  String joinedAt = membershipTime,
}) {
  h.port.targets = CommunitySharingTargets(
    primaryFleetCode: 'A',
    communities: [
      target('A'),
      if (joined) target('B', time: joinedAt),
    ],
  );
}

bool _checked(WidgetTester tester, String key) =>
    tester.widget<StarBridgeCheckboxTile>(find.byKey(Key(key))).value;

class _ConfirmedSharingFixture extends SharingFixture {
  Future<void>? statusBarrier;
  @override
  Future<PrivacyPublicationView> publication(
    String action, {
    int? revision,
    bool firstOfficialDefault = false,
  }) async {
    if (action == 'applyPreservingPause') applies++;
    if (action == 'status' && statusBarrier != null) await statusBarrier;
    return PrivacyPublicationView(
      publicationState,
      revision: this.revision,
      firstUseRequired: false,
    );
  }
}

CommunitySharingTarget _recentMembership() => CommunitySharingTarget(
  code: 'B',
  name: 'Organization B',
  joinedAt: DateTime.now()
      .toUtc()
      .add(const Duration(seconds: 1))
      .toIso8601String(),
);
