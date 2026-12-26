import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/icons/icon_semantic.dart';
import 'package:starbridge_flutter/design_system/icons/starbridge_icon.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_tooltip.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_sender_offset.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skin.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skin_source.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skins.dart';
import 'package:starbridge_flutter/features/common/user_interaction.dart';
import 'package:starbridge_flutter/features/direct_messages/chat_message_bubble.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_public_header.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

PersonalProfileSnapshot _visitor({
  String zone = '',
  int? hostOffset,
  int? account,
  int? trade,
  bool restricted = false,
}) {
  final facts = PersonalProfilePublicFacts(utcOffsetMinutes: account);
  return PersonalProfileSnapshot.available(
    allowEditing: false,
    restricted: restricted,
    callSign: '',
    gameHandle: '',
    about: '',
    avatarStyle: 0,
    wallpaperId: 'none',
    visibility: PersonalProfileVisibility.everyone,
    presenceIntent: PersonalProfilePresenceIntent.none,
    affiliations: const [],
    availabilityWindows: const [],
    timeZoneLabel: zone,
    availabilityUtcOffsetMinutes: hostOffset,
    gameplayMinutes: null,
    activityRhythm: PersonalProfileActivityRhythm.casual,
    roles: const [],
    participationInterests: const [],
    supportCapabilities: const [],
    shipWishlist: const [],
    favoriteShips: const [],
    hangarSummary: const PersonalProfileHangarSummary.empty(),
    moduleLayout: const [],
    publicFacts: restricted ? facts : null,
    accountFacts: restricted ? null : facts,
    publicTradeWindow: PersonalProfilePublicTradeWindow(
      days: const [true, false, false, false, false, false, false],
      start: '09:00',
      end: '17:00',
      ownerOffsetMinutes: trade,
    ),
  );
}

class _Profiles extends Fake implements UserInteractionPort {
  final calls = <UserTarget>[];
  Future<PersonalProfileSnapshot> Function() reply = () async =>
      _visitor(zone: 'Asia/Kolkata');

  @override
  Future<PersonalProfileSnapshot> profile(UserTarget target) {
    calls.add(target);
    return reply();
  }
}

ChatBubbleSkinSource _source({ChatBubbleSkinLookup? lookup}) {
  final source = ChatBubbleSkinSource(
    lookup:
        lookup ??
        (refs) async => {
          for (final ref in refs)
            ref: (
              itemId: ref == 'other' ? 'bubble.nebula' : 'bubble.sky',
              version: 1,
            ),
        },
    resolve: (_, _) => _skin.withTiming((_, _, _) => _skin),
  )..setAccount(1);
  addTearDown(source.dispose);
  return source;
}

const _skin = ChatBubbleSkin(
  ownFill: Colors.black,
  ownBorder: Colors.black,
  otherFill: Colors.black,
  otherBorder: Colors.black,
  timeColor: Colors.white,
);

Future<void> _show(
  WidgetTester tester,
  ChatBubbleSkinSource source,
  _Profiles profiles, {
  bool visible = true,
  int account = 1,
  List<String> refs = const ['sky'],
}) async {
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: UserInteractionScope(
        navigation: UserPageNavigation(),
        port: profiles,
        child: ChatBubbleSkinSourceScope(
          source: source,
          account: account,
          selfRef: 'self',
          child: TickerMode(
            enabled: visible,
            child: Column(
              children: [
                for (final ref in refs)
                  ChatBubbleSkinBinding(
                    senderRef: ref,
                    profileTarget: ref == 'disabled'
                        ? null
                        : UserTarget('market', 'profile-$ref'),
                    builder: (context, skin) => Builder(
                      builder: (context) {
                        final offset = ChatBubbleSenderOffset.of(context)?.zone;
                        return Text('$ref: ${offset?.inMinutes ?? "unknown"}');
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

final _globe = find.byWidgetPredicate(
  (w) => w is StarBridgeIcon && w.semantic == StarBridgeIconSemantic.localTime,
);

void main() {
  test('personal fixed offsets take priority without guessing DST', () {
    for (final (zone, minutes) in const [
      ('Asia/Shanghai', 480),
      ('Tokyo Standard Time', 540),
      ('Etc/GMT+6', -360),
      ('UTC', 0),
      ('Asia/Kathmandu', 345),
    ]) {
      expect(
        chatBubbleSenderOffset(_visitor(zone: zone, account: -60, trade: 120))
            ?.inMinutes,
        minutes,
      );
    }
    for (final zone in [
      '',
      'Europe/London',
      'Pacific Standard Time',
      'Etc/GMTbad',
      'UTC+05:80',
      'UTC+15:00',
    ]) {
      expect(
        chatBubbleSenderOffset(_visitor(zone: zone, account: -60, trade: 120)),
        isNull,
      );
    }
  });

  test('the Host offset covers every zone and wins over the fixed names', () {
    for (final (zone, minutes) in const [
      ('America/New_York', -240),
      ('Europe/London', 60),
      ('Australia/Sydney', 660),
      ('Asia/Shanghai', 480),
      ('Etc/GMT+6', -360),
    ]) {
      final page = _visitor(
        zone: zone,
        hostOffset: minutes,
        account: -60,
        trade: 120,
      );
      expect(chatBubbleSenderOffset(page)?.inMinutes, minutes, reason: zone);
      expect(chatBubbleSkyOffset(page)?.inMinutes, minutes, reason: zone);
    }
    expect(
      chatBubbleSenderOffset(_visitor(zone: 'Asia/Shanghai', hostOffset: 420))
          ?.inMinutes,
      420,
    );
    expect(
      chatBubbleSenderOffset(
        _visitor(restricted: true, zone: 'Europe/London', hostOffset: 60),
      ),
      isNull,
    );
  });

  test('public facts and trade offsets remain exclusive to sky painting', () {
    expect(
      chatBubbleSenderOffset(
        _visitor(restricted: true, zone: 'UTC', account: 540, trade: -60),
      ),
      isNull,
    );
    expect(
      chatBubbleSkyOffset(
        _visitor(restricted: true, zone: 'UTC', account: 540, trade: -60),
      )?.inMinutes,
      540,
    );
    expect(
      chatBubbleSkyOffset(_visitor(account: 841, trade: -60))?.inMinutes,
      -60,
    );
    expect(chatBubbleSenderOffset(_visitor(trade: -841)), isNull);
    expect(chatBubbleSenderOffset(_visitor()), isNull);
    expect(
      chatBubbleSenderOffset(const PersonalProfileSnapshot.unavailable()),
      isNull,
    );
  });

  testWidgets('a zone outside the fixed names reaches the bubble', (
    tester,
  ) async {
    final profiles = _Profiles()
      ..reply = () async =>
          _visitor(zone: 'America/New_York', hostOffset: -300);
    await _show(tester, _source(), profiles);
    expect(find.text('sky: -300'), findsOneWidget);
  });

  testWidgets('only visible senders read once using the visitor reference', (
    tester,
  ) async {
    final source = _source();
    final profiles = _Profiles();
    const refs = ['sky', 'sky', 'other', 'disabled', 'self'];
    await _show(tester, source, profiles, visible: false, refs: refs);
    expect(profiles.calls, isEmpty);
    await _show(tester, source, profiles, refs: refs);
    expect(profiles.calls.map((t) => t.source), everyElement('market'));
    expect(profiles.calls.map((t) => t.reference), [
      'profile-sky',
      'profile-other',
    ]);
    expect(find.text('sky: 330'), findsNWidgets(2));
    expect(find.text('other: 330'), findsOneWidget);
    await _show(tester, source, profiles, refs: const []);
    await _show(tester, source, profiles, refs: const ['sky', 'second']);
    expect(profiles.calls.map((t) => t.reference), [
      'profile-sky',
      'profile-other',
      'profile-second',
    ]);
    expect(find.text('sky: 330'), findsOneWidget);
  });

  testWidgets(
    'old server without a zone keeps message painting but never shows a clock',
    (tester) async {
      final profiles = _Profiles()
        ..reply = () async => _visitor(account: 330, trade: 120);
      final at = DateTime.utc(2026, 1, 1, 22, 5);
      final reader = at.toLocal().timeZoneOffset;
      final other = reader == Duration.zero
          ? const Duration(minutes: -225)
          : Duration.zero;
      final resolved = <Duration>[];
      final source = ChatBubbleSkinSource(
        lookup: (refs) async => {
          for (final ref in refs) ref: (itemId: 'bubble.sky', version: 1),
        },
        resolve: (_, _) => _skin.withTiming((_, offset, _) {
          resolved.add(offset);
          return _skin;
        }),
      )..setAccount(1);
      addTearDown(source.dispose);

      Future<void> show(int? minutes, {bool own = false}) async {
        resolved.clear();
        await tester.pumpWidget(
          scopedApp(
            UserInteractionScope(
              navigation: UserPageNavigation(),
              port: profiles,
              child: ChatBubbleSkinSourceScope(
                source: source,
                account: 1,
                selfRef: 'self',
                child: ChatBubbleSkinBinding(
                  senderRef: own ? 'self' : 'peer',
                  senderUtcOffsetMinutes: minutes,
                  profileTarget: const UserTarget('market', 'profile-peer'),
                  builder: (context, skin) => ChatMessageBubble(
                    incoming: !own,
                    sender: '成员',
                    time: '22:05',
                    avatarWidget: const SizedBox.shrink(),
                    sentAt: at,
                    skin: skin,
                    child: const Text('正文'),
                  ),
                ),
              ),
            ),
            InteractionSuite.standard,
            reduce: true,
          ),
        );
        await tester.pumpAndSettle();
      }

      await show(other.inMinutes);
      expect(resolved.last, other);
      expect(find.byType(StarBridgeTooltip), findsNothing);
      expect(_globe, findsNothing);
      expect(profiles.calls, hasLength(1));
      await show(reader.inMinutes);
      expect(resolved.last, reader);
      expect(find.byType(StarBridgeTooltip), findsNothing);
      expect(profiles.calls, hasLength(1));

      await show(null);
      expect(_globe, findsNothing);
      expect(find.byType(StarBridgeTooltip), findsNothing);
      expect(resolved.last, const Duration(minutes: 330));
      expect(profiles.calls, hasLength(1));
      await show(other.inMinutes);
      expect(resolved.last, other);
      await show(null);
      expect(resolved.last, const Duration(minutes: 330));
      await show(other.inMinutes, own: true);
      expect(resolved.last, reader);
      expect(find.byType(StarBridgeTooltip), findsNothing);
      expect(profiles.calls, hasLength(1));
    },
  );

  testWidgets('profile read is independent of a delayed skin lookup', (
    tester,
  ) async {
    final selection = Completer<Map<String, ChatBubbleSelection>>();
    final source = _source(lookup: (_) => selection.future);
    final profiles = _Profiles();
    await _show(tester, source, profiles);
    await _show(tester, source, profiles, visible: false);
    selection.complete({'sky': (itemId: 'bubble.sky', version: 1)});
    await tester.pump();
    await tester.pumpAndSettle();
    expect(profiles.calls, hasLength(1));
    await _show(tester, source, profiles);
    expect(profiles.calls, hasLength(1));
    expect(find.text('sky: 330'), findsOneWidget);
  });

  testWidgets(
    'carbon, sky and standard show the same profile clock from one read',
    (tester) async {
      final sentAt = DateTime.utc(2026, 1, 1, 22, 5);
      final useTokyo =
          sentAt.toLocal().timeZoneOffset == const Duration(hours: 8);
      final profiles = _Profiles()
        ..reply = () async =>
            _visitor(zone: useTokyo ? 'Asia/Tokyo' : 'Asia/Shanghai');
      var version = 1;
      final source = ChatBubbleSkinSource(
        lookup: (_) async => {
          'member': (
            itemId: version == 1 ? 'bubble.carbon' : 'bubble.sky',
            version: version,
          ),
        },
        resolve: resolveChatBubbleSkin,
      )..setAccount(1);
      addTearDown(source.dispose);
      await tester.pumpWidget(
        scopedApp(
          UserInteractionScope(
            navigation: UserPageNavigation(),
            port: profiles,
            child: ChatBubbleSkinSourceScope(
              source: source,
              account: 1,
              child: ChatBubbleSkinBinding(
                senderRef: 'member',
                profileTarget: const UserTarget.community('group', 'member'),
                builder: (context, skin) => ChatMessageBubble(
                  incoming: true,
                  sender: '成员',
                  time: '22:05',
                  avatarWidget: const SizedBox.shrink(),
                  sentAt: sentAt,
                  skin: skin,
                  child: const Text('正文'),
                ),
              ),
            ),
          ),
          InteractionSuite.standard,
          reduce: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(profiles.calls, hasLength(1));
      final globe = tester.widget<StarBridgeIcon>(_globe);
      expect(globe.size, 12);
      expect(globe.color, tester.widget<Text>(find.text('22:05')).style!.color);
      expect(
        tester.getTopLeft(_globe).dx -
            tester.getTopRight(find.text('22:05')).dx,
        closeTo(4, .01),
      );
      expect(find.byType(StarBridgeTooltip), findsOneWidget);
      source.updateVersion('member', ++version);
      await tester.pumpAndSettle();
      expect(_globe, findsOneWidget);
      expect(profiles.calls.single.source, 'community');
      expect(profiles.calls.single.contextRef, 'group');
      expect(
        tester
            .widget<StarBridgeTooltip>(find.byType(StarBridgeTooltip))
            .message,
        useTokyo ? '对方当地 07:05' : '对方当地 06:05',
      );
      source.updateVersion('member', (itemId: null, version: 3));
      await tester.pumpAndSettle();
      expect(find.byType(StarBridgeTooltip), findsOneWidget);
      expect(_globe, findsOneWidget);
      expect(profiles.calls, hasLength(1));
    },
  );

  testWidgets('failed read is cached as null until account change', (
    tester,
  ) async {
    final source = _source();
    final profiles = _Profiles()
      ..reply = () async => throw StateError('unavailable');
    await _show(tester, source, profiles);
    await _show(tester, source, profiles, refs: const []);
    profiles.reply = () async => _visitor(zone: 'UTC');
    await _show(tester, source, profiles);
    expect(profiles.calls, hasLength(1));
    expect(find.text('sky: unknown'), findsOneWidget);
    source.setAccount(2);
    await _show(tester, source, profiles, account: 2);
    expect(profiles.calls, hasLength(2));
    expect(find.text('sky: 0'), findsOneWidget);
  });

  testWidgets(
    'concurrent rows share a read and stale account results are ignored',
    (tester) async {
      final first = Completer<PersonalProfileSnapshot>();
      final source = _source();
      final profiles = _Profiles()..reply = () => first.future;
      await _show(tester, source, profiles, refs: const ['sky', 'sky']);
      expect(profiles.calls, hasLength(1));
      source.setAccount(2);
      profiles.reply = () async => _visitor(zone: 'Etc/GMT-1');
      await _show(tester, source, profiles, account: 2);
      expect(profiles.calls, hasLength(2));
      first.complete(_visitor(account: 480));
      await tester.pumpAndSettle();
      expect(find.text('sky: 60'), findsOneWidget);
    },
  );
}
