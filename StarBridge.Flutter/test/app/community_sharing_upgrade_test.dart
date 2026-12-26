import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/runtime/community_join_pending_store.dart';
import 'package:starbridge_flutter/app/runtime/sharing_status_monitor.dart';
import 'package:starbridge_flutter/app/shell/widgets/sharing_status_notice.dart';
import 'package:starbridge_flutter/features/settings/community_member_override.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_request_operation.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_checkbox_tile.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/communities/community_hangar_sharing_port.dart';
import 'package:starbridge_flutter/features/settings/community_join_offer.dart';
import 'package:starbridge_flutter/features/settings/community_sharing.dart';
import 'package:starbridge_flutter/features/settings/community_sharing_dialog.dart';
import 'package:starbridge_flutter/features/settings/event_scope_editor.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_settings.dart';

import '../features/settings/community_join_hangar_choice_test.dart'
    show JoinHangarFixture;
import '../features/settings/community_sharing_test.dart'
    show SharingFixture, membershipTime, target;
import '../features/settings/event_sharing_controller_test.dart' as fixture;
import 'community_sharing_flow_test.dart' show Harness;

final _asked = find.byKey(const Key('community-sharing-dialog'));

/// A new start of the application on what was saved, until the five-minute
/// check has run twice and the privacy page has been opened.
Future<Harness> _run(
  WidgetTester tester, {
  required List<CommunitySharingScope> rows,
  required JoinHangarFixture hangar,
  required fixture.Harness events,
  required CommunityJoinPendingStore store,
  bool answer = false,
}) async {
  final h = await Harness.create(
    tester,
    hangar: hangar,
    eventSession: events.session,
    pendingStore: store,
  );
  h.port
    ..targets = CommunitySharingTargets(
      primaryFleetCode: 'A',
      communities: [target('A'), target('B')],
    )
    ..settings = h.port.settings.copyWith(communities: rows);
  await h.controller.refresh();
  await h.settle(tester);
  if (answer) {
    expect(_asked, findsOneWidget);
    await tester.tap(find.byKey(const Key('community-sharing-none')));
    await h.settle(tester);
  }
  expect(_asked, findsNothing);
  await tester.pump(const Duration(minutes: 5));
  await h.settle(tester);
  expect(_asked, findsNothing);
  h.controller.organizationPrivacy.initialize();
  h.controller.open();
  await h.settle(tester);
  h.memberships.value++;
  await tester.pump(const Duration(milliseconds: 100));
  await h.settle(tester);
  await tester.pump(const Duration(minutes: 5));
  await h.settle(tester);
  expect(_asked, findsNothing);
  return h;
}

Map<String, Object?> _activity(Map<String, bool> shared) => {
  'schemaVersion': 1,
  'revision': 3,
  'operationId': '3' * 32,
  'appliedAt': '2026-12-06T00:00:00Z',
  'publicationEnabled': true,
  'settings': {
    'room': {'enabled': false, 'selectedTypes': 47},
    'communities': [
      for (final entry in shared.entries)
        {
          'code': entry.key,
          'joinedAt': membershipTime,
          'choice': {'enabled': entry.value, 'selectedTypes': 47},
        },
    ],
  },
};

bool _sharesActivity(fixture.Harness events, String code) =>
    events.snapshot['publicationEnabled'] == true &&
    ((events.snapshot['settings'] as Map)['communities'] as List).any(
      (row) =>
          (row as Map)['code'] == code &&
          (row['choice'] as Map)['enabled'] == true,
    );

/// A member of B from before, with ships or activity on, who has never
/// answered for its four items, in front of the question.
Future<Harness> _ask(
  WidgetTester tester, {
  required JoinHangarFixture hangar,
  required fixture.Harness events,
  List<CommunitySharingScope> rows = const [],
  SharingFixture? port,
  Widget Function(LocalPrivacyController)? home,
}) async {
  tester.view.physicalSize = const Size(1200, 1900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final h = await Harness.create(
    tester,
    hangar: hangar,
    eventSession: events.session,
    pendingStore: _store(),
    fixture: port,
    home: home,
  );
  h.port
    ..targets = CommunitySharingTargets(
      primaryFleetCode: 'A',
      communities: [target('A'), target('B')],
    )
    ..settings = h.port.settings.copyWith(
      communities: [target('A').choice(fields: 15), ...rows],
    );
  await h.controller.refresh();
  await h.settle(tester);
  expect(_asked, findsOneWidget);
  return h;
}

/// Settings from before organizations had their own.
LocalPrivacySettings _before({
  bool administrators = false,
  bool members = false,
  List<String> groups = const [],
}) {
  final json =
      LocalPrivacySettings.editorDefaults
          .copyWith(
            publicationEnabled: true,
            fleetFields: 3,
            fleetAllMembersCanView: members,
            fleetAdministratorsCanView: administrators,
            communities: const [],
          )
          .toJson()
        ..remove('communities');
  json['fleet'] = {
    ...(json['fleet'] as Map).cast<String, Object?>(),
    'visibilityGroupIds': groups,
  };
  return LocalPrivacySettings.fromJson(json);
}

/// Counts how often the organizations are read.
class _Counting extends SharingFixture {
  int targetReads = 0;
  @override
  Future<CommunitySharingTargets> readCommunityTargets() {
    targetReads++;
    return super.readCommunityTargets();
  }
}

/// The ship list cannot be read for a while.
class _Unreadable extends JoinHangarFixture {
  bool failRead = false;
  @override
  Future<CommunityHangarSharing> readHangarSharing() => failRead
      ? Future.error(StateError('unavailable'))
      : super.readHangarSharing();
}

/// A write waits until it is let go.
class _HeldHangar extends JoinHangarFixture {
  Completer<void>? held;
  bool waiting = false;
  @override
  Future<CommunityHangarSharingOutcome> saveHangarSharing(
    String editRef,
    List<String> refs, {
    bool includeImages = false,
  }) async {
    waiting = held != null;
    await held?.future;
    waiting = false;
    return super.saveHangarSharing(editRef, refs);
  }
}

/// Another window saves [meanwhile] just before the next save of this one.
class _ConflictPort extends SharingFixture {
  List<CommunitySharingScope>? meanwhile;
  @override
  Future<LocalPrivacySnapshot> save(LocalPrivacySettings value) async {
    final rows = meanwhile;
    if (rows == null) return super.save(value);
    meanwhile = null;
    revision++;
    settings = settings.copyWith(communities: rows);
    throw const BridgeClientException('privacy_local.conflict');
  }
}

class _HeldPort extends SharingFixture {
  Completer<void>? held;
  bool waiting = false;
  @override
  Future<LocalPrivacySnapshot> save(LocalPrivacySettings value) async {
    waiting = held != null;
    await held?.future;
    waiting = false;
    return super.save(value);
  }
}

/// The strip of the main window.
Widget _strip(LocalPrivacyController controller) {
  final monitor = SharingStatusMonitor(controller: controller);
  addTearDown(monitor.dispose);
  return Theme(
    data: buildStarBridgeTheme(
      FutureRestraintStyle.resolve(AppearanceMode.dark),
      const Locale('zh', 'CN'),
    ),
    child: Align(
      alignment: Alignment.topCenter,
      child: SharingStatusNotice(
        status: monitor,
        onOpenSettings: () {},
        unconfirmedNames: () => monitor.unconfirmedNames,
        onReviewOrganizations: () =>
            controller.requestCommunityConfirmation?.call(),
      ),
    ),
  );
}

CommunityJoinPendingStore _store() {
  final directory = Directory.current.createTempSync('starbridge-upgrade-');
  addTearDown(() => directory.deleteSync(recursive: true));
  return CommunityJoinPendingStore(File('${directory.path}/pending.json'));
}

void main() {
  for (final answers in const [
    ['confirm', 'none', 'later'],
    ['later', 'confirm', 'none'],
    ['none', 'later', 'confirm'],
  ]) {
    testWidgets('settings from before: every organization is asked: $answers', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 1900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const codes = ['A', 'B', 'C'];
      final store = _store();
      final hangar = JoinHangarFixture()..selected.clear();
      addTearDown(hangar.events.close);
      final events = fixture.Harness()..joinedAt = membershipTime;
      events.codes.add('C');
      var stored = LocalPrivacySettings.fromJson(
        LocalPrivacySettings.editorDefaults
            .copyWith(
              publicationEnabled: true,
              fleetFields: 3,
              fleetAllMembersCanView: false,
              fleetAdministratorsCanView: true,
              communities: const [],
            )
            .toJson()
          ..remove('communities'),
      );
      Future<Harness> start() async {
        final h = await Harness.create(
          tester,
          hangar: hangar,
          eventSession: events.session,
          pendingStore: store,
        );
        h.port
          ..targets = CommunitySharingTargets(
            primaryFleetCode: 'A',
            communities: [for (final code in codes) target(code)],
          )
          ..settings = stored;
        await h.controller.refresh();
        await h.settle(tester);
        return h;
      }

      Future<void> answer(Harness h, int i, String how) async {
        expect(_asked, findsOneWidget, reason: codes[i]);
        final dialog = tester.widget<CommunitySharingDialog>(
          find.byType(CommunitySharingDialog),
        );
        expect(dialog.target.code, codes[i]);
        expect(find.textContaining('请勾选要共享给这个组织的项目'), findsOneWidget);
        expect(find.textContaining('不会改变'), findsNothing);
        for (final tile in tester.widgetList<StarBridgeCheckboxTile>(
          find.byType(StarBridgeCheckboxTile),
        )) {
          if (tile.onChanged != null) expect(tile.value, isFalse);
        }
        if (how == 'confirm') {
          await tester.tap(find.byKey(const Key('community-sharing-1')));
          await tester.pump();
        }
        await tester.tap(find.byKey(Key('community-sharing-$how')));
        await h.settle(tester);
      }

      Map<String, int> saved(Harness h) => {
        for (final code in codes)
          for (final row in h.port.settings.communities ?? const [])
            if (target(code).matches(row)) code: row.fields,
      };

      var h = await start();
      final expected = <String, int>{};
      for (final (i, how) in answers.indexed) {
        await answer(h, i, how);
        if (how != 'later') expected[codes[i]] = how == 'confirm' ? 1 : 0;
        expect(saved(h), expected);
        // Nothing for the others, not even as leftovers.
        for (final row in h.port.settings.communities ?? const []) {
          if (!codes.any((code) => target(code).matches(row))) {
            expect(row.fields, 0);
          }
        }
        expect(hangar.selected, isEmpty);
      }
      expect(_asked, findsNothing);
      await tester.pump(const Duration(minutes: 5));
      await h.settle(tester);
      expect(_asked, findsNothing);
      if (answers.first == 'confirm') {
        // The limit he had for everybody stays with the organization it was for.
        final row = h.port.settings.communities!.firstWhere(
          target('A').matches,
        );
        expect(row.administratorsCanView, isTrue);
        expect(row.allMembersCanView, isFalse);
      }
      stored = h.port.settings;
      await h.dispose(tester);
      h = await start();
      await answer(h, answers.indexOf('later'), 'none');
      expect(_asked, findsNothing, reason: 'the others have answered');
      expect(saved(h), {...expected, codes[answers.indexOf('later')]: 0});
      await h.dispose(tester);
      await tester.runAsync(events.close);
    });
  }

  for (final how in ['confirm', 'none']) {
    testWidgets('the primary one stops and is asked about after B: $how', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 1900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = _store();
      final hangar = JoinHangarFixture()
        ..selected.clear()
        ..selected.add('A');
      addTearDown(hangar.events.close);
      final events = fixture.Harness()
        ..joinedAt = membershipTime
        ..snapshot = _activity({'A': true, 'B': false});
      final old = _before(members: true);
      var stored = old;
      Future<Harness> start() async {
        final h = await Harness.create(
          tester,
          hangar: hangar,
          eventSession: events.session,
          pendingStore: store,
          home: _strip,
        );
        h.port
          ..targets = CommunitySharingTargets(
            primaryFleetCode: 'A',
            communities: [target('B'), target('A')],
          )
          ..settings = stored;
        await h.controller.refresh();
        await h.settle(tester);
        return h;
      }

      Future<void> tap(Harness h, String key) async {
        await tester.tap(find.byKey(Key('community-sharing-$key')));
        await h.settle(tester);
      }

      void asks(String? code) {
        expect(
          tester
              .widgetList<CommunitySharingDialog>(
                find.byType(CommunitySharingDialog),
              )
              .map((dialog) => dialog.target.code),
          [?code],
        );
      }

      // The strip names what is unanswered and leads to the question.
      Future<void> review(Harness h, List<String> names, String code) async {
        asks(null);
        await tester.pump(const Duration(minutes: 5));
        await h.settle(tester);
        asks(null);
        final strip = find.byType(SharingStatusNotice);
        for (final name in ['A', 'B']) {
          expect(
            find.descendant(
              of: strip,
              matching: find.textContaining('Organization $name'),
            ),
            names.contains(name) ? findsOneWidget : findsNothing,
            reason: name,
          );
        }
        await tester.tap(find.text('去确认'));
        await h.settle(tester);
        asks(code);
      }

      void nothingWritten(Harness h) {
        expect(h.port.writes, 0);
        expect(h.port.settings.toJson(), old.toJson());
        expect(hangar.writes, 0);
        expect(hangar.selected, {'A'});
        expect(events.writes, isEmpty);
        expect(_sharesActivity(events, 'A'), isTrue);
      }

      // Before any answer everything stays as it was.
      var h = await start();
      asks('B');
      nothingWritten(h);
      await tap(h, 'later');
      asks('A');
      nothingWritten(h);
      await tap(h, 'later');
      nothingWritten(h);
      await review(h, ['A', 'B'], 'B');
      nothingWritten(h);

      // B is answered for: A stops, and is asked about right after.
      if (how == 'confirm') await tap(h, '1');
      await tap(h, how);
      void onlyB(Harness h) {
        final rows = h.port.settings.communities!;
        expect(
          rows.firstWhere(target('B').matches).fields,
          how == 'confirm' ? 1 : 0,
        );
        expect(rows.where(target('A').matches), isEmpty);
        expect(rows.where((row) => row.code == 'A').map((row) => row.fields), [
          0,
        ]);
      }

      onlyB(h);
      asks('A');

      // Later: the strip goes on saying so.
      await tap(h, 'later');
      onlyB(h);
      await review(h, ['A'], 'A');
      // Closed without an answer: asked again after a restart.
      stored = h.port.settings;
      await h.dispose(tester);
      h = await start();
      asks('A');
      await tap(h, 'later');
      onlyB(h);
      await review(h, ['A'], 'A');
      await tap(h, '1');
      await tap(h, 'confirm');
      asks(null);
      expect(
        h.port.settings.communities!.firstWhere(target('A').matches).fields,
        1,
      );
      expect(find.text('去确认'), findsNothing);
      await h.dispose(tester);
      await tester.pump(const Duration(seconds: 31));
      await tester.runAsync(events.close);
    });
  }

  testWidgets('an organization left unanswered stays so whatever is saved', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var stored = _before(members: true);
    Future<Harness> start() async {
      final h = await Harness.create(tester);
      h.port
        ..targets = CommunitySharingTargets(
          primaryFleetCode: 'A',
          communities: [target('A'), target('B'), target('C')],
        )
        ..settings = stored;
      await h.controller.refresh();
      await h.settle(tester);
      return h;
    }

    Future<void> tap(Harness h, String key) async {
      await tester.tap(find.byKey(Key('community-sharing-$key')));
      await h.settle(tester);
    }

    var h = await start();
    await tap(h, 'later');
    await tap(h, '1');
    await tap(h, 'confirm');
    await tap(h, 'none');
    expect(_asked, findsNothing);
    // The whole page, with a change for B and one that is for no organization.
    final b = h.port.settings.communities!.firstWhere(target('B').matches);
    expect(h.controller.editCommunity(b.copyWith(fields: 3)), isTrue);
    h.controller.edit(h.controller.draft!.copyWith(roomFields: 1));
    expect(await tester.runAsync(h.controller.save), isTrue);
    await h.settle(tester);
    expect(h.port.settings.roomFields, 1);
    // Saving one organization by itself.
    h.controller.organizationPrivacy.initialize();
    h.controller.open();
    await h.settle(tester);
    expect(
      await tester.runAsync(
        () => h.controller.organizationPrivacy.setSelection([target('C')], 2),
      ),
      isTrue,
    );
    h.controller.closeEditor();
    stored = h.port.settings;
    expect(stored.communities!.where(target('A').matches), isEmpty);
    await h.dispose(tester);
    h = await start();
    expect(_asked, findsOneWidget);
    expect(
      tester
          .widget<CommunitySharingDialog>(find.byType(CommunitySharingDialog))
          .target
          .code,
      'A',
    );
    for (final key in ['1', '2', '4', '8']) {
      expect(
        tester
            .widget<StarBridgeCheckboxTile>(
              find.byKey(Key('community-sharing-$key')),
            )
            .value,
        isFalse,
        reason: key,
      );
    }
    await h.dispose(tester);
  });

  for (final groups in [
    const <String>[],
    ['officers'],
  ]) {
    testWidgets('confirming shares though nobody could see before: $groups', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 1900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final h = await Harness.create(tester);
      h.port
        ..targets = CommunitySharingTargets(
          primaryFleetCode: 'A',
          communities: [target('A')],
        )
        ..settings = _before(groups: groups);
      await h.controller.refresh();
      await h.settle(tester);
      // It says who will see it once one of the four is ticked, right below
      // them, and nothing about earlier limits.
      final says = find.text(
        groups.isEmpty ? '确认后，组织全体成员都能看到你的状态。' : '确认后，组织管理员能看到你的状态。',
      );
      expect(says, findsNothing);
      expect(find.textContaining('这次照旧'), findsNothing);
      for (final key in ['hangar', '1', '1', '8']) {
        await tester.tap(find.byKey(Key('community-sharing-$key')));
        await tester.pump();
      }
      await tester.tap(find.byKey(const Key('community-sharing-8')));
      await tester.pump();
      expect(says, findsNothing);
      await tester.tap(find.byKey(const Key('community-sharing-1')));
      await tester.pump();
      expect(says, findsOneWidget);
      expect(find.textContaining('这次照旧'), findsNothing);
      final place = tester.getRect(says);
      expect(
        place.top,
        greaterThanOrEqualTo(
          tester.getRect(find.byKey(const Key('community-sharing-8'))).bottom,
        ),
      );
      expect(
        place.bottom,
        lessThanOrEqualTo(
          tester.getRect(find.byKey(const Key('community-sharing-hangar'))).top,
        ),
      );
      await tester.tap(find.byKey(const Key('community-sharing-confirm')));
      await h.settle(tester);
      final row = h.port.settings.communities!.firstWhere(target('A').matches);
      expect(row.fields, 1);
      // Groups are gone, so the narrowest that still shows it to somebody.
      expect(row.allMembersCanView, groups.isEmpty);
      expect(row.administratorsCanView, groups.isNotEmpty);
      await h.dispose(tester);
    });
  }

  for (final (locale, text) in const [
    (Locale('zh', 'CN'), '确认后，组织管理员能看到你的状态。'),
    (Locale('zh', 'TW'), '確認後，組織管理員能看到你的狀態。'),
    (
      Locale('en'),
      'After you confirm, organization administrators can see your status.',
    ),
  ]) {
    testWidgets('a small window shows who will see it and the rest: $locale', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(400, 520);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final hangar = JoinHangarFixture();
      addTearDown(hangar.events.close);
      final events = fixture.Harness()..joinedAt = membershipTime;
      final h = await Harness.create(
        tester,
        hangar: hangar,
        eventSession: events.session,
        locale: locale,
      );
      h.port
        ..targets = CommunitySharingTargets(
          primaryFleetCode: 'A',
          communities: [target('A')],
        )
        ..settings = _before(groups: ['officers']);
      await h.controller.refresh();
      await h.settle(tester);
      Finder item(String key) => find.byKey(Key('community-sharing-$key'));
      await tester.ensureVisible(item('1'));
      await tester.pumpAndSettle();
      await tester.tap(item('1'));
      await tester.pumpAndSettle();
      final body = tester.getRect(
        find.ancestor(of: item('1'), matching: find.byType(Scrollable)).first,
      );
      final buttons = [
        for (final key in ['confirm', 'none', 'later'])
          tester.getRect(item(key)),
      ];
      for (final button in buttons) {
        expect(body.overlaps(button), isFalse);
      }
      // Each can be scrolled to its first and its last line.
      for (final part in [find.text(text), item('hangar'), item('events')]) {
        for (final end in [0.0, 1.0]) {
          await Scrollable.ensureVisible(tester.element(part), alignment: end);
          await tester.pumpAndSettle();
          final rect = tester.getRect(part);
          end == 0
              ? expect(rect.top, greaterThanOrEqualTo(body.top - 0.1))
              : expect(rect.bottom, lessThanOrEqualTo(body.bottom + 0.1));
        }
      }
      for (final key in ['confirm', 'none', 'later']) {
        expect(item(key).hitTestable(), findsOneWidget);
        final rect = tester.getRect(item(key));
        expect((Offset.zero & const Size(400, 520)).intersect(rect), rect);
      }
      expect(tester.takeException(), isNull);
      await h.dispose(tester);
      await tester.runAsync(events.close);
    });
  }

  for (final groups in [
    const <String>[],
    ['officers'],
  ]) {
    testWidgets('a refusal lets nobody in who could not see before: $groups', (
      tester,
    ) async {
      final h = await Harness.create(tester);
      h.port
        ..targets = CommunitySharingTargets(
          primaryFleetCode: 'A',
          communities: [target('A')],
        )
        ..settings = _before(groups: groups);
      await h.controller.refresh();
      await h.settle(tester);
      await tester.tap(find.byKey(const Key('community-sharing-none')));
      await h.settle(tester);
      expect(_asked, findsNothing);
      final row = h.port.settings.communities!.firstWhere(target('A').matches);
      expect(row.fields, 0);
      expect(row.allMembersCanView, isFalse);
      expect(row.administratorsCanView, isFalse);
      expect(row.visibilityGroupIds, groups);
      await h.dispose(tester);
    });
  }

  testWidgets('sharing after a refusal lets in whom the dialog says', (
    tester,
  ) async {
    final hangar = JoinHangarFixture()
      ..outcome = const CommunityHangarSharingOutcome('unknown');
    hangar.selected.add('A');
    addTearDown(hangar.events.close);
    final h = await Harness.create(tester, hangar: hangar);
    h.port
      ..targets = CommunitySharingTargets(
        primaryFleetCode: 'A',
        communities: [target('A')],
      )
      ..settings = _before();
    await h.controller.refresh();
    await h.settle(tester);
    CommunitySharingScope row() =>
        h.port.settings.communities!.firstWhere(target('A').matches);
    await tester.tap(find.byKey(const Key('community-sharing-none')));
    await h.settle(tester);
    expect(_asked, findsOneWidget, reason: 'ships could not be switched off');
    expect(row().allMembersCanView, isFalse);
    expect(find.textContaining('确认后，组织'), findsNothing);
    await tester.tap(find.byKey(const Key('community-sharing-1')));
    await h.settle(tester);
    expect(find.text('确认后，组织全体成员都能看到你的状态。'), findsOneWidget);
    await tester.tap(find.byKey(const Key('community-sharing-confirm')));
    await h.settle(tester);
    expect(row().fields, 1);
    expect(row().allMembersCanView, isTrue);
    await h.dispose(tester);
  });

  for (final groups in [
    const <String>[],
    ['officers'],
  ]) {
    testWidgets(
      'ships left to confirm change nothing about who sees: $groups',
      (tester) async {
        final hangar = JoinHangarFixture();
        addTearDown(hangar.events.close);
        final store = _store()
          ..replace('initial-account', {
            ('b', membershipTime): const PendingJoinChoice(hangar: true),
          });
        final h = await Harness.create(
          tester,
          hangar: hangar,
          pendingStore: store,
        );
        h.port
          ..targets = CommunitySharingTargets(communities: [target('B')])
          ..settings = h.port.settings.copyWith(
            communities: [
              CommunitySharingScope(
                code: 'B',
                joinedAt: membershipTime,
                fields: 0,
                administratorsCanView: false,
                allMembersCanView: false,
                visibilityGroupIds: groups,
              ),
            ],
          );
        await h.controller.refresh();
        await h.settle(tester);
        expect(_asked, findsNothing);
        h.controller.requestCommunityConfirmation!();
        await h.settle(tester);
        expect(_asked, findsOneWidget);
        expect(find.textContaining('确认后，组织'), findsNothing);
        await tester.tap(find.byKey(const Key('community-sharing-confirm')));
        await h.settle(tester);
        expect(_asked, findsNothing);
        expect(hangar.selected, contains('B'));
        final row = h.port.settings.communities!.single;
        expect(row.fields, 0);
        expect(row.allMembersCanView, isFalse);
        expect(row.administratorsCanView, isFalse);
        await h.dispose(tester);
      },
    );
  }

  for (final activity in [false, true]) {
    testWidgets('organizations are read again while saving: $activity', (
      tester,
    ) async {
      // Ships are to be shared, and activity, where it is on, is not any more.
      final hangar = JoinHangarFixture();
      addTearDown(hangar.events.close);
      final events = fixture.Harness()
        ..joinedAt = membershipTime
        ..snapshot = _activity({'A': false, 'B': activity});
      final h = await _ask(tester, hangar: hangar, events: events);
      Future<void> toggle(String key, bool on) async {
        final tile = find.byKey(Key('community-sharing-$key'));
        if (tester.widget<StarBridgeCheckboxTile>(tile).value != on) {
          await tester.tap(tile);
          await tester.pump();
        }
      }

      for (final key in ['1', '2', '4', '8']) {
        await toggle(key, false);
      }
      await toggle('hangar', true);
      await toggle('events', false);
      h.port.failTargets = true;
      await h.controller.refreshCommunityTargets();
      await tester.pump();
      final confirm = find.byKey(const Key('community-sharing-confirm'));
      await tester.tap(confirm);
      await h.settle(tester);
      expect(_asked, findsOneWidget);
      expect(find.textContaining('· 已保存'), findsNothing);
      // What he refuses is kept; what he shares is not.
      expect(find.textContaining('个人机库 · 未能保存'), findsOneWidget);
      expect(find.textContaining('自动重试'), findsWidgets);
      expect(hangar.selected, isNot(contains('B')));
      expect(_sharesActivity(events, 'B'), activity);
      expect(h.port.writes, 0);
      h.port.failTargets = false;
      await tester.tap(confirm);
      await h.settle(tester);
      expect(_asked, findsNothing);
      expect(hangar.selected, contains('B'));
      expect(_sharesActivity(events, 'B'), isFalse);
      expect(h.port.settings.communities!.last.fields, 0);
      await h.dispose(tester);
      await tester.runAsync(events.close);
    });
  }

  for (final groups in [
    const <String>[],
    ['officers'],
  ]) {
    testWidgets('ships alone after a refusal let nobody in: $groups', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 1900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final hangar = JoinHangarFixture()
        ..outcome = const CommunityHangarSharingOutcome('unknown');
      addTearDown(hangar.events.close);
      final h = await Harness.create(tester, hangar: hangar);
      h.port
        ..targets = CommunitySharingTargets(
          primaryFleetCode: 'A',
          communities: [target('A')],
        )
        ..settings = _before(groups: groups);
      await h.controller.refresh();
      await h.settle(tester);
      CommunitySharingScope row() =>
          h.port.settings.communities!.firstWhere(target('A').matches);
      await tester.tap(find.byKey(const Key('community-sharing-none')));
      await h.settle(tester);
      expect(_asked, findsOneWidget, reason: 'ships could not be switched off');
      expect(row().allMembersCanView, isFalse);
      expect(row().administratorsCanView, isFalse);
      expect(find.textContaining('确认后，组织'), findsNothing);
      await tester.tap(find.byKey(const Key('community-sharing-hangar')));
      await h.settle(tester);
      await tester.tap(find.byKey(const Key('community-sharing-confirm')));
      await h.settle(tester);
      expect(_asked, findsNothing);
      expect(hangar.selected, contains('A'));
      expect(row().fields, 0);
      expect(row().allMembersCanView, isFalse);
      expect(row().administratorsCanView, isFalse);
      await h.dispose(tester);
    });
  }

  testWidgets('activity alone changes nothing about who sees', (tester) async {
    final hangar = JoinHangarFixture();
    addTearDown(hangar.events.close);
    final events = fixture.Harness()..joinedAt = membershipTime;
    final h = await _ask(
      tester,
      hangar: hangar,
      events: events,
      rows: [
        CommunitySharingScope(
          code: 'B',
          joinedAt: '2026-01-01T00:00:00+00:00',
          fields: 3,
          administratorsCanView: false,
          allMembersCanView: false,
          visibilityGroupIds: const ['officers'],
        ),
      ],
    );
    await tester.tap(find.byKey(const Key('community-sharing-events')));
    await h.settle(tester);
    expect(find.textContaining('确认后，组织'), findsNothing);
    await tester.tap(find.byKey(const Key('community-sharing-confirm')));
    await h.settle(tester);
    expect(_asked, findsNothing);
    expect(_sharesActivity(events, 'B'), isTrue);
    expect(hangar.selected, isNot(contains('B')));
    final row = h.port.settings.communities!.firstWhere(target('B').matches);
    expect(row.fields, 0);
    expect(row.allMembersCanView, isFalse);
    expect(row.administratorsCanView, isFalse);
    await h.dispose(tester);
    await tester.runAsync(events.close);
  });

  for (final missing in ['hangar', 'events']) {
    testWidgets('不共享 also drops what is unavailable just now: $missing', (
      tester,
    ) async {
      final hangar = JoinHangarFixture();
      addTearDown(hangar.events.close);
      final events = fixture.Harness()..joinedAt = membershipTime;
      final owner = missing == 'events'
          ? 'initial-account'
          : jsonEncode(
              BridgeAccountContext(
                environment: 'test',
                authority: 'scm',
                subject: events.subject,
              ).toJson(),
            );
      final store = _store()
        ..replace(owner, {
          ('b', membershipTime): const PendingJoinChoice(
            hangar: true,
            events: EventSharingChoice(
              enabled: true,
              selectedTypes: EventSharingChoice.allTypes,
            ),
          ),
        });
      final h = await Harness.create(
        tester,
        hangar: missing == 'hangar' ? null : hangar,
        eventSession: missing == 'events' ? null : events.session,
        pendingStore: store,
      );
      h.port
        ..targets = CommunitySharingTargets(communities: [target('B')])
        ..settings = h.port.settings.copyWith(
          communities: [
            target('B')
                .choice(fields: 0)
                .copyWith(
                  allMembersCanView: false,
                  administratorsCanView: false,
                ),
          ],
        );
      await h.controller.refresh();
      await h.settle(tester);
      h.controller.requestCommunityConfirmation!();
      await h.settle(tester);
      expect(_asked, findsOneWidget);
      await tester.tap(find.byKey(const Key('community-sharing-none')));
      await h.settle(tester);
      // It is still to be switched off, and that is what he is told.
      final kept = store.read(owner).values.single;
      expect(kept.shares, isFalse);
      expect(kept.scopeFields, isNull);
      expect(kept.hangar, missing == 'hangar' ? isFalse : isNull);
      expect(kept.events?.effectiveTypes, missing == 'events' ? 0 : isNull);
      expect(_asked, findsOneWidget);
      expect(find.textContaining('· 没存上，稍后自动重试'), findsOneWidget);
      await tester.tap(find.byKey(const Key('community-sharing-later')));
      await h.settle(tester);
      expect(_asked, findsNothing);
      final row = h.port.settings.communities!.single;
      expect(row.allMembersCanView, isFalse);
      expect(row.administratorsCanView, isFalse);
      await h.dispose(tester);
      await tester.runAsync(events.close);
    });
  }

  for (final (name, before, meanwhile, all) in [
    ('groups gone', (false, ['officers']), (false, <String>[]), false),
    ('open to all', (false, ['officers']), (true, <String>[]), true),
  ]) {
    testWidgets('a conflict lets in no more than he was told: $name', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 1900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      CommunitySharingScope row((bool, List<String>) who) =>
          CommunitySharingScope(
            code: 'A',
            joinedAt: membershipTime,
            fields: 0,
            administratorsCanView: false,
            allMembersCanView: who.$1,
            visibilityGroupIds: who.$2,
          );
      final port = _ConflictPort();
      final store = _store()
        ..replace('initial-account', {
          ('a', membershipTime): const PendingJoinChoice(scopeFields: 1),
        });
      final h = await Harness.create(
        tester,
        fixture: port,
        pendingStore: store,
      );
      port
        ..targets = CommunitySharingTargets(communities: [target('A')])
        ..settings = port.settings.copyWith(communities: [row(before)]);
      await h.controller.refresh();
      await h.settle(tester);
      h.controller.requestCommunityConfirmation!();
      await h.settle(tester);
      expect(find.text('确认后，组织管理员能看到你的状态。'), findsOneWidget);
      port.meanwhile = [row(meanwhile)];
      await tester.tap(find.byKey(const Key('community-sharing-confirm')));
      await h.settle(tester);
      expect(port.meanwhile, isNull);
      final saved = port.settings.communities!.single;
      expect(saved.allMembersCanView, all);
      expect(saved.administratorsCanView, isFalse);
      // Not the row he was shown: not shared, and he is asked again with it.
      expect(saved.fields, 0);
      expect(_asked, findsOneWidget);
      await h.dispose(tester);
    });
  }

  testWidgets('nothing is called unsaved that is saved', (tester) async {
    final hangar = _HeldHangar()
      ..selected.add('B')
      ..outcome = const CommunityHangarSharingOutcome('unknown');
    addTearDown(hangar.events.close);
    final events = fixture.Harness()..joinedAt = membershipTime;
    final h = await _ask(tester, hangar: hangar, events: events);
    final none = find.byKey(const Key('community-sharing-none'));
    await tester.tap(none);
    await h.settle(tester);
    expect(_asked, findsOneWidget);
    expect(find.text('共享范围 · 已保存'), findsOneWidget);
    // Once more: what was saved is neither written again nor called unsaved.
    final writes = h.port.writes;
    await tester.tap(none);
    await h.settle(tester);
    expect(find.text('共享范围 · 已保存'), findsOneWidget);
    expect(h.port.writes, writes);
    // The next try by itself succeeds while the dialog is still open.
    hangar.outcome = const CommunityHangarSharingOutcome('accepted');
    await tester.pump(const Duration(seconds: 6));
    await h.settle(tester);
    expect(hangar.selected, isNot(contains('B')));
    expect(_asked, findsOneWidget);
    await tester.tap(none);
    await h.settle(tester);
    expect(_asked, findsNothing);
    await h.dispose(tester);
    await tester.runAsync(events.close);
  });

  testWidgets('a try that succeeds while he confirms is not called unsaved', (
    tester,
  ) async {
    final hangar = _HeldHangar()
      ..selected.add('B')
      ..outcome = const CommunityHangarSharingOutcome('unknown');
    addTearDown(hangar.events.close);
    final port = _HeldPort()..failSave = true;
    final events = fixture.Harness()..joinedAt = membershipTime;
    final h = await _ask(tester, hangar: hangar, events: events, port: port);
    final none = find.byKey(const Key('community-sharing-none'));
    await tester.tap(none);
    await h.settle(tester);
    expect(find.textContaining('· 没存上，稍后自动重试'), findsNWidgets(2));
    // Switching the ships off is on its way when he confirms again.
    final ships = hangar.held = Completer<void>();
    hangar.outcome = const CommunityHangarSharingOutcome('accepted');
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(milliseconds: 100));
    expect(hangar.waiting, isTrue);
    port.failSave = false;
    final items = port.held = Completer<void>();
    await tester.tap(none);
    await tester.pump(const Duration(milliseconds: 100));
    // That ends first.
    expect(port.waiting, isFalse);
    ships.complete();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(port.waiting, isTrue);
    expect(hangar.selected, isNot(contains('B')));
    items.complete();
    await h.settle(tester);
    expect(_asked, findsNothing);
    expect(
      h.port.settings.communities!.firstWhere(target('B').matches).fields,
      0,
    );
    await h.dispose(tester);
    await tester.runAsync(events.close);
  });

  testWidgets('ships are not called shared when the membership has changed', (
    tester,
  ) async {
    final hangar = JoinHangarFixture()
      ..outcome = const CommunityHangarSharingOutcome(
        'rejected',
        error: 'membershipChanged',
      );
    addTearDown(hangar.events.close);
    final h = await Harness.create(tester, hangar: hangar);
    h.port
      ..targets = CommunitySharingTargets(communities: [target('B')])
      ..settings = h.port.settings.copyWith(communities: const []);
    await h.controller.refresh();
    await h.settle(tester);
    await tester.tap(find.byKey(const Key('community-sharing-confirm')));
    await h.settle(tester);
    expect(hangar.writes, 1);
    expect(hangar.selected, isNot(contains('B')));
    expect(_asked, findsOneWidget);
    expect(find.text('个人机库 · 未能保存，选择已保留。请重试。'), findsOneWidget);
    await h.dispose(tester);
  });

  testWidgets('the privacy page keeps what lets nobody in', (tester) async {
    final h = await Harness.create(tester);
    await h.controller.refresh();
    final first = await h.controller.withCurrentLimits(
      target('B')
          .choice(fields: 1)
          .copyWith(allMembersCanView: false, administratorsCanView: false),
    );
    expect(first!.allMembersCanView, isFalse);
    expect(first.administratorsCanView, isFalse);
    await h.dispose(tester);
  });

  for (final activity in [true, false]) {
    testWidgets('不共享 while the organizations cannot be read: $activity', (
      tester,
    ) async {
      final hangar = _Unreadable()..selected.add('B');
      addTearDown(hangar.events.close);
      final events = fixture.Harness()
        ..joinedAt = membershipTime
        ..snapshot = _activity({'A': false, 'B': activity});
      final h = await _ask(
        tester,
        hangar: hangar,
        events: events,
        home: _strip,
      );
      h.port.failTargets = true;
      await h.controller.refreshCommunityTargets();
      await h.settle(tester);
      await tester.tap(find.byKey(const Key('community-sharing-none')));
      await h.settle(tester);
      expect(_asked, findsOneWidget, reason: 'nothing was switched off');
      expect(find.textContaining('· 已保存'), findsNothing);
      expect(find.textContaining('· 没存上，稍后自动重试'), findsNWidgets(3));
      expect(hangar.selected, contains('B'));
      expect(_sharesActivity(events, 'B'), activity);
      await tester.tap(find.byKey(const Key('community-sharing-later')));
      await h.settle(tester);
      // What was read before he chose says nothing about now.
      expect(find.text('暂时读不到现在的共享范围，请稍后再看'), findsOneWidget);
      h.port.failTargets = false;
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 6));
        await h.settle(tester);
      }
      expect(hangar.selected, isNot(contains('B')));
      expect(_sharesActivity(events, 'B'), isFalse);
      expect(
        h.port.settings.communities!.firstWhere(target('B').matches).fields,
        0,
      );
      expect(find.text('还在共享，这次没停成'), findsNothing);
      expect(find.text('暂时读不到现在的共享范围，请稍后再看'), findsNothing);
      await h.dispose(tester);
      await tester.runAsync(events.close);
    });
  }

  testWidgets('sharing is not started while the organizations cannot be read', (
    tester,
  ) async {
    final hangar = JoinHangarFixture();
    addTearDown(hangar.events.close);
    final events = fixture.Harness()..joinedAt = membershipTime;
    final h = await _ask(tester, hangar: hangar, events: events);
    h.port.failTargets = true;
    await h.controller.refreshCommunityTargets();
    await h.settle(tester);
    await tester.tap(find.byKey(const Key('community-sharing-confirm')));
    await h.settle(tester);
    expect(_asked, findsOneWidget);
    expect(find.textContaining('· 已保存'), findsNothing);
    // Activity was not ticked: only that is still to be switched off.
    expect(find.text('协作活动事件 · 没存上，稍后自动重试'), findsOneWidget);
    expect(find.textContaining('自动重试'), findsOneWidget);
    h.port.failTargets = false;
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 6));
      await h.settle(tester);
    }
    expect(hangar.selected, isNot(contains('B')));
    expect(h.port.settings.communities!.any(target('B').matches), isFalse);
    await h.dispose(tester);
    await tester.runAsync(events.close);
  });

  testWidgets('an earlier reading does not speak for one that failed', (
    tester,
  ) async {
    final hangar = _Unreadable()
      ..selected.add('B')
      ..outcome = const CommunityHangarSharingOutcome('unknown');
    addTearDown(hangar.events.close);
    final events = fixture.Harness()
      ..joinedAt = membershipTime
      ..snapshot = _activity({'A': false, 'B': false});
    final h = await _ask(tester, hangar: hangar, events: events, home: _strip);
    await tester.tap(find.byKey(const Key('community-sharing-none')));
    await h.settle(tester);
    await tester.tap(find.byKey(const Key('community-sharing-later')));
    await h.settle(tester);
    expect(find.text('还在共享，这次没停成'), findsOneWidget);
    hangar.failRead = true;
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 6));
      await h.settle(tester);
      expect(find.text('还在共享，这次没停成'), findsNothing);
      expect(find.text('暂时读不到现在的共享范围，请稍后再看'), findsOneWidget);
    }
    expect(find.text('Organization B'), findsOneWidget);
    await h.dispose(tester);
    // The strip of this test still waits for the publication.
    await tester.pump(const Duration(seconds: 31));
    await tester.runAsync(events.close);
  });

  testWidgets('what cannot be switched off is tried less and less often', (
    tester,
  ) async {
    final hangar = JoinHangarFixture()
      ..selected.add('B')
      ..outcome = const CommunityHangarSharingOutcome('unknown');
    addTearDown(hangar.events.close);
    final events = fixture.Harness()..joinedAt = membershipTime;
    final h = await _ask(tester, hangar: hangar, events: events);
    await tester.tap(find.byKey(const Key('community-sharing-none')));
    await h.settle(tester);
    await tester.tap(find.byKey(const Key('community-sharing-later')));
    await h.settle(tester);
    hangar.writes = 0;
    for (var i = 0; i < 24; i++) {
      await tester.pump(const Duration(seconds: 10));
      await h.settle(tester);
    }
    expect(hangar.writes, inInclusiveRange(3, 10));
    await h.dispose(tester);
    await tester.runAsync(events.close);
  });

  for (final what in ['hangar', 'activity']) {
    testWidgets('a member with only $what on is asked and nothing changes', (
      tester,
    ) async {
      final hangar = JoinHangarFixture();
      if (what == 'hangar') hangar.selected.add('B');
      addTearDown(hangar.events.close);
      final events = fixture.Harness()..joinedAt = membershipTime;
      if (what == 'activity') {
        events.snapshot = _activity({'A': false, 'B': true});
      }
      final selected = {...hangar.selected};
      final activity = events.snapshot;
      final h = await _ask(tester, hangar: hangar, events: events);
      void unchanged() {
        expect(hangar.selected, selected);
        expect(hangar.writes, 0);
        expect(events.snapshot, activity);
        expect(events.writes, isEmpty);
        expect(h.port.writes, 0);
      }

      unchanged();
      // Only what is on already is ticked.
      expect(
        {
          for (final key in ['1', '2', '4', '8', 'hangar', 'events'])
            key: tester
                .widget<StarBridgeCheckboxTile>(
                  find.byKey(Key('community-sharing-$key')),
                )
                .value,
        },
        {
          for (final key in ['1', '2', '4', '8']) key: false,
          'hangar': what == 'hangar',
          'events': what == 'activity',
        },
      );
      expect(find.textContaining('已经勾好'), findsNothing);
      await tester.tap(find.byKey(const Key('community-sharing-later')));
      await h.settle(tester);
      await tester.pump(const Duration(minutes: 5));
      await h.settle(tester);
      expect(_asked, findsNothing);
      unchanged();
      await h.dispose(tester);
      await tester.runAsync(events.close);
    });
  }

  for (final again in [true, false]) {
    testWidgets('switching off yields only to a later choice: $again', (
      tester,
    ) async {
      final hangar = JoinHangarFixture();
      addTearDown(hangar.events.close);
      final events = fixture.Harness()
        ..joinedAt = membershipTime
        ..snapshot = _activity({'A': false, 'B': true})
        ..failCode = 'events.conflict'
        ..failSave = true;
      final h = await _ask(
        tester,
        hangar: hangar,
        events: events,
        home: _strip,
      );
      await tester.tap(find.byKey(const Key('community-sharing-none')));
      await h.settle(tester);
      expect(_sharesActivity(events, 'B'), isTrue);
      await tester.tap(find.byKey(const Key('community-sharing-later')));
      await h.settle(tester);
      expect(find.text('还在共享，这次没停成'), findsOneWidget);
      // Another device: B once more with other items, or only A.
      final changed = _activity({'A': !again, 'B': true})..['revision'] = 4;
      if (again) {
        final rows = (changed['settings'] as Map)['communities'] as List;
        ((rows[1] as Map)['choice'] as Map)['selectedTypes'] = 3;
      }
      events
        ..snapshot = changed
        ..failSave = false;
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 6));
        await h.settle(tester);
      }
      expect(_sharesActivity(events, 'B'), again);
      expect(_sharesActivity(events, 'A'), !again);
      expect(find.text('还在共享，这次没停成'), findsNothing);
      await h.dispose(tester);
      await tester.runAsync(events.close);
    });
  }

  for (final what in ['hangar', 'activity']) {
    testWidgets(
      'it goes on saying that $what is still shared until it is off',
      (tester) async {
        final hangar = JoinHangarFixture();
        if (what == 'hangar') {
          hangar
            ..selected.add('B')
            ..outcome = const CommunityHangarSharingOutcome('unknown');
        }
        addTearDown(hangar.events.close);
        final events = fixture.Harness()
          ..joinedAt = membershipTime
          ..snapshot = _activity({'A': false, 'B': what == 'activity'})
          ..failSave = what == 'activity';
        final h = await _ask(
          tester,
          hangar: hangar,
          events: events,
          home: _strip,
        );
        bool shared() => what == 'hangar'
            ? hangar.selected.contains('B')
            : _sharesActivity(events, 'B');
        await tester.tap(find.byKey(const Key('community-sharing-none')));
        await h.settle(tester);
        expect(find.textContaining('· 没存上，稍后自动重试'), findsOneWidget);
        await tester.tap(find.byKey(const Key('community-sharing-later')));
        await h.settle(tester);
        expect(_asked, findsNothing);
        for (var i = 0; i < 5; i++) {
          expect(shared(), isTrue);
          expect(find.text('还在共享，这次没停成'), findsOneWidget);
          expect(find.text('Organization B'), findsOneWidget);
          await tester.pump(const Duration(seconds: 6));
          await h.settle(tester);
        }
        events.failSave = false;
        hangar.outcome = const CommunityHangarSharingOutcome('accepted');
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(seconds: 6));
          await h.settle(tester);
        }
        expect(shared(), isFalse, reason: 'it was retried');
        expect(find.text('还在共享，这次没停成'), findsNothing);
        expect(_asked, findsNothing);
        await h.dispose(tester);
        await tester.runAsync(events.close);
      },
    );
  }

  testWidgets('without a connection it is tried less and less often', (
    tester,
  ) async {
    final port = _Counting();
    final hangar = JoinHangarFixture()
      ..selected.add('B')
      ..outcome = const CommunityHangarSharingOutcome('unknown');
    addTearDown(hangar.events.close);
    final events = fixture.Harness()..joinedAt = membershipTime;
    final h = await _ask(tester, hangar: hangar, events: events, port: port);
    await tester.tap(find.byKey(const Key('community-sharing-none')));
    await h.settle(tester);
    await tester.tap(find.byKey(const Key('community-sharing-later')));
    await h.settle(tester);
    port
      ..failTargets = true
      ..targetReads = 0;
    for (var i = 0; i < 24; i++) {
      await tester.pump(const Duration(seconds: 10));
      await h.settle(tester);
    }
    expect(port.targetReads, inInclusiveRange(3, 10));
    // Back again: it is finished.
    port.failTargets = false;
    hangar.outcome = const CommunityHangarSharingOutcome('accepted');
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(seconds: 10));
      await h.settle(tester);
    }
    expect(hangar.selected, isNot(contains('B')));
    await h.dispose(tester);
    await tester.runAsync(events.close);
  });

  for (final readable in [false, true]) {
    testWidgets(
      'activity already on is switched off after a conflict: readable $readable',
      (tester) async {
        final hangar = JoinHangarFixture();
        addTearDown(hangar.events.close);
        final events = fixture.Harness()
          ..joinedAt = membershipTime
          ..snapshot = _activity({'A': false, 'B': true});
        var saves = 0;
        events
          ..failCode = 'events.conflict'
          ..beforeSave = () async {
            // Another device was first; then the connection is lost.
            events
              ..failSave = ++saves <= 2
              ..targetsFailure = readable ? null : 'unavailable';
          };
        final h = await _ask(tester, hangar: hangar, events: events);
        await tester.tap(find.byKey(const Key('community-sharing-none')));
        await h.settle(tester);
        expect(_asked, findsOneWidget, reason: 'he is told');
        expect(_sharesActivity(events, 'B'), isTrue);
        expect(find.textContaining('· 没存上，稍后自动重试'), findsOneWidget);
        events
          ..beforeSave = null
          ..failSave = false
          ..targetsFailure = null;
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(seconds: 6));
          await h.settle(tester);
        }
        expect(_sharesActivity(events, 'B'), isFalse, reason: 'it was retried');
        await h.dispose(tester);
        await tester.runAsync(events.close);
      },
    );
  }

  testWidgets('what is on is switched off though the items cannot be saved', (
    tester,
  ) async {
    final hangar = JoinHangarFixture()..selected.add('B');
    addTearDown(hangar.events.close);
    final events = fixture.Harness()
      ..joinedAt = membershipTime
      ..snapshot = _activity({'A': false, 'B': true});
    final h = await _ask(
      tester,
      hangar: hangar,
      events: events,
      // As many as fit.
      rows: [for (var i = 0; i < 63; i++) target('LEFT$i').choice(fields: 0)],
    );
    await tester.tap(find.byKey(const Key('community-sharing-none')));
    await h.settle(tester);
    expect(h.port.settings.communities!.any(target('B').matches), isFalse);
    expect(_asked, findsOneWidget, reason: 'the items were not saved');
    expect(hangar.selected, isNot(contains('B')));
    expect(_sharesActivity(events, 'B'), isFalse);
    expect(find.textContaining('· 没存上'), findsOneWidget);
    // Only switching off goes ahead.
    await tester.tap(find.byKey(const Key('community-sharing-hangar')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('community-sharing-confirm')));
    await h.settle(tester);
    expect(hangar.selected, isNot(contains('B')));
    await h.dispose(tester);
    await tester.runAsync(events.close);
  });

  testWidgets('after 不共享 he is not asked again and nothing is shared', (
    tester,
  ) async {
    final hangar = JoinHangarFixture();
    addTearDown(hangar.events.close);
    final events = fixture.Harness()..joinedAt = membershipTime;
    final store = _store();
    var rows = [target('A').choice(fields: 15)];
    // Answered in the first run; the next two are restarts.
    for (final answer in [true, false, false]) {
      final h = await _run(
        tester,
        rows: rows,
        hangar: hangar,
        events: events,
        store: store,
        answer: answer,
      );
      rows = h.port.settings.communities!;
      expect(rows.map((row) => (row.code, row.fields)), [('A', 15), ('B', 0)]);
      expect(hangar.selected, {'A'});
      final activity =
          (events.snapshot['settings'] as Map?)?['communities'] as List? ?? [];
      expect(
        activity.where(
          (row) =>
              (row as Map)['code'] == 'B' &&
              (row['choice'] as Map)['enabled'] == true,
        ),
        isEmpty,
      );
      h.controller.closeEditor();
      await h.dispose(tester);
    }
    await tester.runAsync(events.close);
  });

  for (final chosen in [true, false]) {
    testWidgets(
      chosen
          ? 'a member keeps every choice he had made'
          : 'a member who never chose about activity or ships is not opted in',
      (tester) async {
        final hangar = JoinHangarFixture()
          ..selected.clear()
          ..selected.addAll(chosen ? {'B'} : const <String>{});
        addTearDown(hangar.events.close);
        final events = fixture.Harness()..joinedAt = membershipTime;
        if (chosen) {
          events.snapshot = {
            'schemaVersion': 1,
            'revision': 3,
            'operationId': '3' * 32,
            'appliedAt': '2026-12-06T00:00:00Z',
            'publicationEnabled': true,
            'settings': {
              'room': {'enabled': false, 'selectedTypes': 47},
              'communities': [
                for (final (code, enabled, types) in [
                  ('A', true, 39),
                  ('B', false, 47),
                ])
                  {
                    'code': code,
                    'joinedAt': membershipTime,
                    'choice': {'enabled': enabled, 'selectedTypes': types},
                  },
              ],
            },
          };
        }
        final activity = events.snapshot;
        final rows = [
          target('A')
              .choice(fields: 5)
              .copyWith(
                allMembersCanView: false,
                administratorsCanView: true,
                memberOverrides: [
                  CommunityMemberOverride(
                    accountId: 'let-in',
                    joinedAt: membershipTime,
                    fields: 5,
                  ),
                ],
              ),
          target('B')
              .choice(fields: 15)
              .copyWith(
                memberOverrides: [
                  CommunityMemberOverride(
                    accountId: 'hidden',
                    joinedAt: membershipTime,
                    fields: 0,
                  ),
                ],
              ),
        ];
        final selected = {...hangar.selected};
        final h = await _run(
          tester,
          rows: rows,
          hangar: hangar,
          events: events,
          store: _store(),
        );
        // Four items, who can see them, and the people singled out.
        expect(
          [for (final row in h.port.settings.communities!) row.toJson()],
          [for (final row in rows) row.toJson()],
        );
        expect(h.port.writes, 0);
        expect(hangar.selected, selected);
        expect(hangar.writes, 0);
        expect(events.snapshot, activity);
        expect(events.writes, isEmpty);
        h.controller.closeEditor();
        await h.dispose(tester);
        await tester.runAsync(events.close);
      },
    );
  }
}
