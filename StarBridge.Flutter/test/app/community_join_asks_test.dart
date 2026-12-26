import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_checkbox_tile.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/communities/community_hangar_sharing_port.dart';
import 'package:starbridge_flutter/features/communities/community_invite_dialog.dart';
import 'package:starbridge_flutter/features/settings/community_member_override.dart';
import 'package:starbridge_flutter/features/settings/community_member_sharing.dart';
import 'package:starbridge_flutter/features/settings/community_sharing.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_settings.dart';
import 'package:starbridge_flutter/features/settings/privacy_publication_port.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';

import '../features/communities/community_admission_test.dart'
    show AdmissionInvites;
import '../features/settings/community_join_hangar_choice_test.dart'
    show JoinHangarFixture;
import '../features/settings/community_sharing_test.dart'
    show SharingFixture, hostSaves, membershipTime, target;
import '../features/settings/event_sharing_controller_test.dart' as fixture;
import 'community_sharing_flow_test.dart' show Harness;

/// Joining shares nothing by itself, and the dialog before joining does not ask
/// about sharing. He is asked once he is a member. Every way of joining is
/// walked from its first click until the five-minute check has run, with the
/// Host's revision rule.
void main() {
  for (final user in _User.values) {
    for (final invited in [true, false]) {
      for (final page in [false, true]) {
        final name =
            '${user.name}, ${invited ? 'invitation' : 'let in'}, page $page';
        final first = user == _User.fresh || user == _User.earlier;

        testWidgets('nothing is shared until he says so: $name', (
          tester,
        ) async {
          final j = await _Join.start(tester, user, page: page);
          await j.join(invited: invited);
          j.expectNothingShared();
          await tester.tap(find.byKey(const Key('community-sharing-later')));
          await j.h.settle(tester);
          await tester.pump(const Duration(minutes: 5));
          await j.h.settle(tester);
          j.expectNothingShared();
          expect(_asked, findsNothing, reason: 'asked once');
          await j.close();
        });

        testWidgets('one tap saves what is ticked: $name', (tester) async {
          final j = await _Join.start(tester, user, page: page);
          await j.join(invited: invited);
          expect(_ticks(tester), {
            for (final key in ['1', '2', '4', '8', 'hangar']) key: first,
            'events': false,
          });
          // What it says is ticked is ticked.
          expect(
            find.textContaining('已经勾好'),
            first ? findsOneWidget : findsNothing,
          );
          expect(
            find.textContaining('请勾选要共享'),
            first ? findsNothing : findsOneWidget,
          );
          if (!first) {
            await tester.tap(
              find.byKey(const Key('community-sharing-confirm')),
            );
            await j.h.settle(tester);
            j.expectNothingShared();
            await j.tick('1');
          }
          await tester.tap(find.byKey(const Key('community-sharing-confirm')));
          await j.h.settle(tester);
          expect(_asked, findsNothing);
          expect(
            j.row!.toJson(),
            j.joined.choice(fields: first ? 15 : 1).toJson(),
          );
          expect(j.hangar.selected.contains('B'), first);
          expect(j.sharedActivity, isEmpty);
          await j.close();
        });
      }
    }
  }

  testWidgets('one tap saves with status sharing switched off', (tester) async {
    final j = await _Join.start(tester, _User.fresh, publication: false);
    await j.join(invited: true);
    expect(find.textContaining('状态共享已关闭'), findsOneWidget);
    await tester.tap(find.byKey(const Key('community-sharing-confirm')));
    await j.h.settle(tester);
    expect(_asked, findsNothing);
    expect(j.row!.fields, 15);
    expect(j.port.store.settings.publicationEnabled, isFalse);
    await j.close();
  });

  for (final user in [_User.fresh, _User.unclear]) {
    testWidgets('a refusal waiting yields to a later choice: ${user.name}', (
      tester,
    ) async {
      final j = await _Join.start(tester, user, page: true);
      await j.join(invited: false);
      j.port.failSave = true;
      await tester.tap(find.byKey(const Key('community-sharing-none')));
      await j.h.settle(tester);
      j.port.failSave = false;
      expect(
        await tester.runAsync(
          () => j.h.controller.organizationPrivacy.setSelection([j.joined], 3),
        ),
        isTrue,
      );
      expect(j.row!.fields, 3);
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 6));
        await j.h.settle(tester);
      }
      expect(j.row!.fields, 3);
      await j.close();
    });
  }

  for (final share in [true, false]) {
    testWidgets('one tap saves after another window saved, share: $share', (
      tester,
    ) async {
      final j = await _Join.start(tester, _User.earlier);
      await j.join(invited: false);
      // Its news has not reached this window.
      j.port.store
        ..revision += 1
        ..settings = j.port.store.settings.copyWith(
          roomFields: 1,
          communities: [target('A').choice(fields: 4)],
        );
      await tester.tap(
        find.byKey(Key('community-sharing-${share ? 'confirm' : 'none'}')),
      );
      await j.h.settle(tester);
      expect(j.row?.fields, share ? 15 : 0);
      expect(_asked, findsNothing);
      // What the other window saved stays.
      expect(j.port.store.settings.roomFields, 1);
      expect(
        j.port.store.settings.communities!
            .firstWhere((row) => row.code == 'A')
            .fields,
        4,
      );
      await j.close();
    });
  }

  testWidgets('it says so when another window is first again', (tester) async {
    final j = await _Join.start(tester, _User.earlier);
    await j.join(invited: false);
    var tries = 0;
    j.port.beforeSave = () {
      tries++;
      j.port.store.revision++;
    };
    await tester.tap(find.byKey(const Key('community-sharing-confirm')));
    await j.h.settle(tester);
    expect(tries, 2, reason: 'once more, not on and on');
    j.expectNothingShared();
    expect(_asked, findsOneWidget);
    // Ships are not shared without the four items, and it says that too.
    expect(find.textContaining('共享范围 · 未能保存'), findsOneWidget);
    expect(find.textContaining('个人机库 · 未能保存'), findsOneWidget);
    j.port.beforeSave = null;
    await tester.tap(find.byKey(const Key('community-sharing-confirm')));
    await j.h.settle(tester);
    expect(j.row?.fields, 15, reason: 'one tap');
    await j.close();
  });

  testWidgets('a refusal being written yields to a later choice', (
    tester,
  ) async {
    final j = await _Join.start(
      tester,
      _User.rejoins,
      page: true,
      earlier: _earlier.copyWith(
        memberOverrides: [
          CommunityMemberOverride(
            accountId: 'hidden',
            joinedAt: membershipTime,
            fields: 0,
          ),
        ],
      ),
    );
    j.port.members = '2026-10-01T00:00:00+00:00';
    await j.join(invited: false);
    j.port.failSave = true;
    await tester.tap(find.byKey(const Key('community-sharing-none')));
    await j.h.settle(tester);
    j.port.failSave = false;
    // The next try is held while it reads the members.
    final held = j.port.held = Completer<void>();
    await tester.pump(const Duration(seconds: 6));
    await j.h.settle(tester);
    expect(j.port.held, isNull, reason: 'it is reading');
    expect(
      await tester.runAsync(
        () => j.h.controller.organizationPrivacy.setSelection([j.joined], 3),
      ),
      isTrue,
    );
    held.complete();
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 6));
      await j.h.settle(tester);
    }
    expect(j.row!.fields, 3);
    await j.close();
  });

  for (final only in ['hangar', 'events']) {
    testWidgets('nothing is shared while nobody can be read: only $only', (
      tester,
    ) async {
      final j = await _Join.start(
        tester,
        _User.rejoins,
        earlier: _earlier.copyWith(
          memberOverrides: [
            CommunityMemberOverride(
              accountId: 'hidden',
              joinedAt: membershipTime,
              fields: 0,
            ),
          ],
        ),
      );
      await j.join(invited: false);
      await j.tick(only);
      await tester.tap(find.byKey(const Key('community-sharing-confirm')));
      await j.h.settle(tester);
      j.expectNothingShared();
      expect(j.row, isNull);
      expect(_asked, findsOneWidget);
      expect(find.textContaining('· 未能保存'), findsOneWidget);
      // Saying no is never held up.
      await tester.tap(find.byKey(const Key('community-sharing-none')));
      await j.h.settle(tester);
      expect(_asked, findsNothing);
      expect(j.row!.fields, 0);
      j.expectNothingShared();
      await j.close();
    });
  }

  testWidgets('people he had set up by name see nothing at first', (
    tester,
  ) async {
    final j = await _Join.start(
      tester,
      _User.rejoins,
      earlier: _earlier.copyWith(
        memberOverrides: [
          CommunityMemberOverride(
            accountId: 'hidden',
            joinedAt: membershipTime,
            fields: 1,
          ),
        ],
      ),
    );
    j.port.members = '2026-10-01T00:00:00+00:00';
    await j.join(invited: false);
    expect(find.textContaining('单独设置过的人先都看不到，要重新设置'), findsOneWidget);
    await j.tick('1');
    await tester.tap(find.byKey(const Key('community-sharing-confirm')));
    await j.h.settle(tester);
    expect(j.row!.fields, 1);
    expect(j.row!.allMembersCanView, isTrue);
    expect(j.row!.memberOverrides!.single.fields, 0);
    await j.close();
  });

  for (final share in [true, false]) {
    testWidgets('answering for one does not answer for another: $share', (
      tester,
    ) async {
      final j = await _Join.start(tester, _User.unclear);
      await j.join(invited: false);
      if (share) await j.tick('1');
      await tester.tap(
        find.byKey(Key('community-sharing-${share ? 'confirm' : 'none'}')),
      );
      await j.h.settle(tester);
      expect(j.row!.fields, share ? 1 : 0);
      expect(
        j.port.store.settings.communities!
            .where(target('A').matches)
            .map((row) => row.fields),
        isEmpty,
        reason: 'he has not answered for A',
      );
      j.events
        ..codes.add('A')
        ..joinedAt = membershipTime;
      j.h.controller.requestCommunityConfirmation!();
      await j.h.settle(tester);
      expect(_asked, findsOneWidget, reason: 'he is asked about A');
      expect(_ticks(tester).values, everyElement(isFalse));
      await tester.tap(find.byKey(const Key('community-sharing-none')));
      await j.h.settle(tester);
      expect(_asked, findsNothing);
      expect(j.row!.fields, share ? 1 : 0);
      await j.close();
    });
  }

  testWidgets('the dialog goes on when activity does not know him yet', (
    tester,
  ) async {
    final j = await _Join.start(tester, _User.fresh);
    await j.join(invited: false);
    j.events.codes.clear();
    await tester.tap(find.byKey(const Key('community-sharing-none')));
    await j.h.settle(tester);
    expect(j.row!.fields, 0);
    j.events.codes.add('B');
    await tester.pump(const Duration(seconds: 6));
    await j.h.settle(tester);
    j.expectNothingShared();
    await j.close();
  });

  testWidgets('people let in by name before have to be let in again', (
    tester,
  ) async {
    final j = await _Join.start(
      tester,
      _User.rejoins,
      earlier: _earlier.copyWith(
        allMembersCanView: false,
        administratorsCanView: true,
        memberOverrides: [
          CommunityMemberOverride(
            accountId: 'hidden',
            joinedAt: membershipTime,
            fields: 15,
          ),
        ],
      ),
    );
    j.port.members = '2026-10-01T00:00:00+00:00';
    await j.join(invited: false);
    expect(find.textContaining('以前限制过谁能看'), findsOneWidget);
    await j.tick('1');
    await tester.tap(find.byKey(const Key('community-sharing-confirm')));
    await j.h.settle(tester);
    expect(j.row!.administratorsCanView, isTrue);
    expect(j.row!.memberOverrides!.single.fields, 0);
    await j.close();
  });

  testWidgets('earlier limits come along with what he ticks', (tester) async {
    final j = await _Join.start(
      tester,
      _User.rejoins,
      earlier: _earlier.copyWith(
        allMembersCanView: false,
        administratorsCanView: true,
      ),
    );
    await j.join(invited: false);
    await j.tick('2');
    await tester.tap(find.byKey(const Key('community-sharing-confirm')));
    await j.h.settle(tester);
    expect(j.row!.toJson(), {
      ...j.joined.choice(fields: 2).toJson(),
      'allMembersCanView': false,
      'administratorsCanView': true,
    });
    await j.close();
  });

  testWidgets('somebody hidden stays hidden when he shares after a refusal', (
    tester,
  ) async {
    final j = await _Join.start(
      tester,
      _User.rejoins,
      earlier: _earlier.copyWith(
        memberOverrides: [
          CommunityMemberOverride(
            accountId: 'hidden',
            joinedAt: membershipTime,
            fields: 0,
          ),
        ],
      ),
    );
    // Nobody can be read, and the ships cannot be switched off.
    j.port.members = null;
    j.hangar
      ..selected.add('B')
      ..outcome = const CommunityHangarSharingOutcome('unknown');
    await j.join(invited: false);
    await tester.tap(find.byKey(const Key('community-sharing-none')));
    await j.h.settle(tester);
    expect(_asked, findsOneWidget);
    expect(j.row!.fields, 0);
    // Still nobody can be read: neither the status nor ships are shared.
    j.hangar
      ..selected.remove('B')
      ..outcome = const CommunityHangarSharingOutcome('accepted');
    final writes = j.hangar.writes;
    await j.tick('hangar');
    await tester.tap(find.byKey(const Key('community-sharing-confirm')));
    await j.h.settle(tester);
    expect(j.hangar.writes, writes);
    await j.tick('1');
    expect(find.text('确认后，组织管理员能看到你的状态。'), findsOneWidget);
    await tester.tap(find.byKey(const Key('community-sharing-confirm')));
    await j.h.settle(tester);
    expect(j.row!.fields, 0);
    expect(j.hangar.writes, writes);
    expect(_asked, findsOneWidget);
    j.port.members = '2026-10-01T00:00:00+00:00';
    await tester.tap(find.byKey(const Key('community-sharing-confirm')));
    await j.h.settle(tester);
    expect(_asked, findsNothing);
    expect(j.row!.fields, 1);
    // As the dialog says, and that one person nothing.
    expect(j.row!.allMembersCanView, isFalse);
    expect(j.row!.administratorsCanView, isTrue);
    expect(j.row!.memberOverrides!.single.fields, 0);
    expect(
      j.row!.memberOverrides!.single.joinedAt,
      '2026-10-01T00:00:00+00:00',
      reason: 'hidden in the membership that person has now',
    );
    await j.close();
  });

  testWidgets('nothing is shared while the members stay unreadable', (
    tester,
  ) async {
    final j = await _Join.start(
      tester,
      _User.rejoins,
      earlier: _earlier.copyWith(
        memberOverrides: [
          CommunityMemberOverride(
            accountId: 'hidden',
            joinedAt: membershipTime,
            fields: 0,
          ),
        ],
      ),
    );
    j.port.members = null;
    j.hangar
      ..selected.add('B')
      ..outcome = const CommunityHangarSharingOutcome('unknown');
    await j.join(invited: false);
    await tester.tap(find.byKey(const Key('community-sharing-none')));
    await j.h.settle(tester);
    expect(_asked, findsOneWidget);
    // The refusal is saved all the same.
    expect(j.row!.fields, 0);
    j.hangar
      ..selected.remove('B')
      ..outcome = const CommunityHangarSharingOutcome('accepted');
    final writes = j.hangar.writes;
    for (final key in ['1', 'hangar', 'events']) {
      await j.tick(key);
    }
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byKey(const Key('community-sharing-confirm')));
      await j.h.settle(tester);
      expect(_asked, findsOneWidget);
      expect(find.textContaining('· 已保存'), findsNothing);
      expect(j.hangar.writes, writes);
      j.expectNothingShared();
    }
    await j.close();
  });

  for (final readable in [true, false]) {
    for (final share in [true, false]) {
      testWidgets(
        'somebody hidden stays hidden, readable: $readable, share: $share',
        (tester) async {
          final j = await _Join.start(
            tester,
            _User.rejoins,
            earlier: _earlier.copyWith(
              memberOverrides: [
                CommunityMemberOverride(
                  accountId: 'hidden',
                  joinedAt: membershipTime,
                  fields: 0,
                ),
              ],
            ),
          );
          j.port.members = readable ? '2026-10-01T00:00:00+00:00' : null;
          await j.join(invited: false);
          if (share) await j.tick('1');
          await tester.tap(
            find.byKey(Key('community-sharing-${share ? 'confirm' : 'none'}')),
          );
          await j.h.settle(tester);
          // Saying no is never held up, and lets nobody in by accident.
          if (!share && !readable) {
            expect(j.row!.fields, 0);
            expect(j.row!.allMembersCanView, isFalse);
            expect(j.row!.administratorsCanView, isFalse);
          } else if (readable) {
            expect(j.row!.fields, share ? 1 : 0);
            // Hidden in the membership that person has now.
            expect(j.row!.memberOverrides!.single.toJson(), {
              'accountId': 'hidden',
              'joinedAt': '2026-10-01T00:00:00+00:00',
              'fields': 0,
            });
          } else {
            j.expectNothingShared();
            // The earlier row still tells the limits.
            expect(j.port.store.settings.communities!.last.toJson(), {
              ...j.earlier!.toJson(),
            });
          }
          await j.close();
        },
      );
    }
  }

  testWidgets('the privacy page shows it as off and keeps the limits', (
    tester,
  ) async {
    final j = await _Join.start(
      tester,
      _User.rejoins,
      page: true,
      earlier: _earlier.copyWith(
        allMembersCanView: false,
        administratorsCanView: true,
      ),
    );
    await j.join(invited: false);
    await tester.tap(find.byKey(const Key('community-sharing-later')));
    await j.h.settle(tester);
    final editor = j.h.controller.organizationPrivacy;
    expect(editor.choice(j.joined).fields, 0);
    // A new default is for the organizations he has chosen for.
    expect(await tester.runAsync(() => editor.setDefault(7)), isTrue);
    j.expectNothingShared();
    // Saving another organization keeps the earlier row with its limits.
    expect(
      await tester.runAsync(() => editor.setSelection([target('A')], 5)),
      isTrue,
    );
    expect(
      j.port.store.settings.communities!
          .firstWhere((row) => row.code == 'B')
          .toJson(),
      j.earlier!.toJson(),
    );
    expect(
      await tester.runAsync(() => editor.setSelection([j.joined], 3)),
      isTrue,
    );
    expect(j.row!.toJson(), {
      ...j.joined.choice(fields: 3).toJson(),
      'allMembersCanView': false,
      'administratorsCanView': true,
    });
    await j.close();
  });
}

/// [fresh] has only been through first use. [unclear] has settings from before
/// organizations had their own, so nobody knows whether he was here already.
enum _User { fresh, earlier, rejoins, unclear }

final _earlier = target('B').choice(fields: 15);
final _asked = find.byKey(const Key('community-sharing-dialog'));

Map<String, bool> _ticks(WidgetTester tester) => {
  for (final key in ['1', '2', '4', '8', 'hangar', 'events'])
    key: tester
        .widget<StarBridgeCheckboxTile>(
          find.byKey(Key('community-sharing-$key')),
        )
        .value,
};

class _Join {
  _Join(this.tester, this.h, this.port, this.hangar, this.events, this.earlier);
  final WidgetTester tester;
  final Harness h;
  final _MainPort port;
  final JoinHangarFixture hangar;
  final fixture.Harness events;
  final CommunitySharingScope? earlier;
  late CommunitySharingTarget joined;
  late final VoidCallback _release;
  bool get _member => hangar.selected.contains('A');

  CommunitySharingScope? get row =>
      port.store.settings.communities?.where(joined.matches).firstOrNull;

  static Future<_Join> start(
    WidgetTester tester,
    _User user, {
    bool page = false,
    bool publication = true,
    CommunitySharingScope? earlier,
  }) async {
    tester.view.physicalSize = const Size(1200, 1900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final port = _MainPort();
    final hangar = JoinHangarFixture();
    addTearDown(hangar.events.close);
    final host = fixture.Harness();
    final h = await Harness.create(
      tester,
      fixture: port,
      hangar: hangar,
      eventSession: host.session,
    );
    if (user == _User.rejoins) earlier ??= _earlier;
    if (user == _User.fresh) hangar.selected.clear();
    // The first-use dialog leaves an empty list and no common items.
    port.store.settings = LocalPrivacySettings.editorDefaults.copyWith(
      publicationEnabled: publication,
      fleetFields: user == _User.fresh ? 0 : 3,
      communities: [
        if (user != _User.fresh) target('A').choice(fields: 15),
        ?earlier,
      ],
    );
    if (user == _User.unclear) {
      port.store.settings = LocalPrivacySettings.fromJson(
        port.store.settings.toJson()..remove('communities'),
      );
    }
    final j = _Join(tester, h, port, hangar, host, earlier);
    j._targets();
    j._release = h.controller.monitorPublication();
    await h.controller.refresh();
    await h.settle(tester);
    if (page) {
      h.controller.organizationPrivacy.initialize();
      h.controller.open();
      await h.settle(tester);
    }
    if (user == _User.unclear) {
      // The organization he was in already is asked about first.
      await tester.tap(find.byKey(const Key('community-sharing-later')));
      await h.settle(tester);
    }
    expect(_asked, findsNothing);
    return j;
  }

  void _targets([CommunitySharingTarget? joined]) {
    port.targets = CommunitySharingTargets(
      primaryFleetCode: _member ? 'A' : joined?.code,
      communities: [if (_member) target('A'), ?joined],
    );
    events.codes
      ..clear()
      ..addAll([?joined?.code]);
    events.joinedAt = joined?.joinedAt ?? membershipTime;
  }

  /// Through the invitation dialog, or let in by somebody else.
  Future<void> join({required bool invited}) async {
    if (invited) await _invitation();
    joined = target(
      'B',
      time: DateTime.now()
          .toUtc()
          .add(const Duration(seconds: 1))
          .toIso8601String()
          .replaceFirst('Z', '+00:00'),
    );
    _targets(joined);
    h.memberships.value++;
    await tester.pump(const Duration(milliseconds: 100));
    await h.settle(tester);
    expect(_asked, findsOneWidget, reason: 'he is asked');
  }

  Future<void> _invitation() async {
    final before = port.store.snapshot;
    unawaited(
      showDialog<void>(
        context: h.key.currentContext!,
        barrierDismissible: false,
        builder: (_) => Theme(
          data: buildStarBridgeTheme(
            FutureRestraintStyle.resolve(AppearanceMode.dark),
            const Locale('zh', 'CN'),
          ),
          child: CommunityInviteDialog(port: AdmissionInvites()),
        ),
      ),
    );
    await h.settle(tester);
    await tester.enterText(find.byType(TextField), 'code');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('加入后会问你要共享哪些。'), findsOneWidget);
    expect(find.byType(StarBridgeSwitch), findsNothing);
    expect(find.byType(StarBridgeCheckboxTile), findsNothing);
    await tester.tap(find.byKey(const Key('community-admission-join-review')));
    await h.settle(tester);
    expect(find.byType(CommunityInviteDialog), findsNothing);
    // Joining changes no setting.
    expect(port.store.revision, before.revision);
    expect(port.store.settings.toJson(), before.settings!.toJson());
  }

  Future<void> _tap(Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> tick(String key) =>
      _tap(find.byKey(Key('community-sharing-$key')));

  void expectNothingShared() {
    expect(row?.fields ?? 0, 0, reason: 'online, ship, place and server');
    expect(hangar.selected.contains('B'), isFalse, reason: 'ship list');
    expect(sharedActivity, isEmpty, reason: 'activity');
  }

  /// The organizations his activity is shared with, by the last write.
  Iterable<Object?> get sharedActivity => events.writes.isEmpty
      ? const []
      : ((events.writes.last.payload['settings'] as Map)['communities'] as List)
            .where((row) => ((row as Map)['choice'] as Map)['enabled'] == true);

  Future<void> close() async {
    h.controller.closeEditor();
    _release();
    await h.dispose(tester);
    await tester.runAsync(events.close);
  }
}

/// The settings file on the Host. A save needs the revision its own reader last
/// read, like LocalPrivacyStore. The Host publishes the new revision by itself.
class _Store {
  final published = StreamController<void>.broadcast();
  int revision = 1;
  LocalPrivacySettings settings = LocalPrivacySettings.editorDefaults;
  LocalPrivacySnapshot get snapshot => LocalPrivacySnapshot(
    revision: revision,
    settings: LocalPrivacySettings.fromJson(
      jsonDecode(jsonEncode(settings.toJson())) as Map<String, Object?>,
    ),
  );
  LocalPrivacySnapshot save(int? lease, LocalPrivacySettings next) {
    if (lease != revision) {
      throw const BridgeClientException('privacy_local.conflict');
    }
    revision++;
    hostSaves(next, (saved) => settings = saved);
    published.add(null);
    return snapshot;
  }
}

class _MainPort extends SharingFixture
    implements PrivacyPublicationChangePort, CommunityMemberSharingPort {
  final store = _Store();
  int? _lease;

  /// When the hidden person joined, or null while nobody can be read.
  String? members;

  /// Holds the next read of the members.
  Completer<void>? held;

  /// What another window does just before this one saves.
  VoidCallback? beforeSave;
  @override
  bool get publicationEventsSupported => true;
  @override
  Stream<void> get publicationChanges => store.published.stream;
  @override
  bool get communityMemberSharingSupported => true;
  @override
  Future<CommunityMemberPage> readCommunityMembers(
    CommunitySharingScope scope, {
    int offset = 0,
    String? revision,
  }) async {
    final wait = held;
    held = null;
    await wait?.future;
    if (members == null) throw StateError('unavailable');
    return CommunityMemberPage.fromJson(
      {
        'schemaVersion': 3,
        'code': scope.code,
        'joinedAt': scope.joinedAt,
        'revision': 'a' * 64,
        'offset': 0,
        'total': 1,
        'members': [
          {
            'accountId': 'hidden',
            'joinedAt': members,
            'legacyGroupFields': 0,
            'name': 'Hidden',
            'handle': 'hidden',
            'defaultCanView': true,
            'isSelf': false,
          },
        ],
      },
      scope,
      offset,
      revision,
    );
  }

  @override
  Future<LocalPrivacySnapshot> read() async {
    _lease = store.revision;
    return store.snapshot;
  }

  @override
  Future<LocalPrivacySnapshot> save(LocalPrivacySettings value) async {
    if (failSave) {
      throw const BridgeClientException('privacy_local.write_failed');
    }
    beforeSave?.call();
    final saved = store.save(_lease, value);
    _lease = saved.revision;
    return saved;
  }

  @override
  Future<PrivacyPublicationView> publication(
    String action, {
    int? revision,
    bool firstOfficialDefault = false,
  }) async => PrivacyPublicationView(
    'applied',
    revision: store.revision,
    firstUseRequired: false,
  );
}
