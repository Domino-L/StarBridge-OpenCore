import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/presence/account_presence_scope.dart';
import 'package:starbridge_flutter/app/presence/bridge_manual_presence.dart';
import 'package:starbridge_flutter/app/presence/connected_manual_presence.dart';
import 'package:starbridge_flutter/app/presence/manual_presence.dart';
import 'package:starbridge_flutter/app/presence/manual_presence_widgets.dart';
import 'package:starbridge_flutter/app/presence/own_presence_builder.dart';
import 'package:starbridge_flutter/app/shell/chrome/presence_label.dart';
import 'package:starbridge_flutter/app/shell/chrome/shell_chrome_projection.dart';
import 'package:starbridge_flutter/app/shell/widgets/account_menu.dart';
import 'package:starbridge_flutter/app/tray/tray_application_binding.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/common/chat_receipt_scope.dart';
import 'package:starbridge_flutter/features/onboarding/connection_mode_controller.dart';
import 'package:starbridge_flutter/shared/profile_card_header.dart';

import '../../features/onboarding/connection_mode_test.dart'
    show ModePort, modeFact;
import 'realtime_hints_test.dart' show app;

ManualPresenceSnapshot live(
  PresenceVisibility? mode,
  int? status, {
  bool authority = true,
  String automatic = 'presence.online',
  Object scope = 1,
}) => ManualPresenceSnapshot(
  scope: scope,
  confirmedMode: mode,
  canChange: true,
  automaticKey: automatic,
  hasRealtimeAuthority: authority,
  realtimeStatus: status,
);

/// The own status as it was before D05: decisions must still get this value.
String before(ManualPresenceSnapshot s) => s.hasRealtimeAuthority
    ? switch (s.realtimeStatus) {
        0 => 'presence.offline',
        1 =>
          const {'presence.away', 'presence.inGame'}.contains(s.automaticKey)
              ? s.automaticKey
              : 'presence.online',
        2 => 'presence.inGame',
        3 => 'presence.invisible',
        _ => 'presence.unknown',
      }
    : switch (s.confirmedMode) {
        PresenceVisibility.invisible => 'presence.invisible',
        PresenceVisibility.inGame => 'presence.inGame',
        PresenceVisibility.online =>
          const {
                'presence.online',
                'presence.inGame',
                'presence.away',
                'presence.offline',
              }.contains(s.automaticKey)
              ? s.automaticKey
              : 'presence.unknown',
        null => 'presence.unknown',
      };

final everySnapshot = [
  for (final mode in [null, ...PresenceVisibility.values])
    for (final authority in [false, true])
      for (final status in [null, 0, 1, 2, 3])
        for (final automatic in [
          'presence.online',
          'presence.away',
          'presence.inGame',
          'presence.offline',
          'presence.unknown',
        ])
          live(mode, status, authority: authority, automatic: automatic),
];

class _Source extends Fake implements BridgeManualPresence {
  _Source(this.controller);
  @override
  final ManualPresenceController controller;
  @override
  ManualPresenceSnapshot get value => controller.snapshot;
}

class _Connected extends Fake implements ConnectedManualPresence {
  _Connected(ManualPresenceController controller, this.connectionMode)
    : source = _Source(controller);
  @override
  final BridgeManualPresence source;
  @override
  final ConnectionModeController connectionMode;
}

const _chrome = ShellChromeProjection(
  overlay: OverlaySceneProjection(
    options: [],
    preferredSceneId: null,
    actualSceneId: null,
    canChange: false,
  ),
  accountLabel: 'Test',
  presenceKey: 'presence.online',
  syncKey: 'sync.idle',
  friendAttentionCount: 0,
  notificationCount: 0,
  accountSignedIn: true,
  gamePresence: GamePresenceState.running,
);

void main() {
  test('confirmed invisible wins over live online, away and in game', () {
    for (final (status, automatic) in [
      (1, 'presence.online'),
      (1, 'presence.away'),
      (1, 'presence.inGame'),
      (2, 'presence.inGame'),
      (3, 'presence.online'),
    ]) {
      final value = live(
        PresenceVisibility.invisible,
        status,
        automatic: automatic,
      );
      expect(value.selfKey, 'presence.invisible', reason: '$status $automatic');
    }
  });

  test('a disconnection or a missing observation is not hidden', () {
    expect(live(PresenceVisibility.invisible, 0).selfKey, 'presence.offline');
    expect(
      live(PresenceVisibility.invisible, null).selfKey,
      'presence.unknown',
    );
  });

  test('without a confirmed invisible nothing changes', () {
    for (final value in everySnapshot) {
      if (value.confirmedInvisible) continue;
      expect(value.selfKey, before(value));
    }
  });

  test('decisions keep the observation they had', () {
    for (final value in everySnapshot) {
      expect(value.observedKey, before(value));
    }
  });

  test('switching is unknown, then invisible, then back online', () async {
    final source = ValueNotifier(live(PresenceVisibility.online, 1));
    addTearDown(source.dispose);
    var written = Completer<void>();
    final control = ManualPresenceController(
      source: source,
      write: (mode, _) async {
        await written.future;
        source.value = live(mode, 1);
      },
    );
    addTearDown(control.dispose);
    expect(control.selfKey, 'presence.online');
    final hide = control.select(PresenceVisibility.invisible);
    expect(control.selfKey, 'presence.unknown');
    expect(control.observedKey, 'presence.online');
    written.complete();
    await hide;
    expect(control.selfKey, 'presence.invisible');
    expect(trayDotForPresence(control), 'offline');
    written = Completer<void>();
    final show = control.select(PresenceVisibility.online);
    expect(control.selfKey, 'presence.unknown');
    written.complete();
    await show;
    expect(control.selfKey, 'presence.online');
    expect(trayDotForPresence(control), 'online');
  });

  test('another account does not inherit invisible', () {
    final source = ValueNotifier(live(PresenceVisibility.invisible, 2));
    addTearDown(source.dispose);
    final control = ManualPresenceController(source: source);
    addTearDown(control.dispose);
    expect(control.selfKey, 'presence.invisible');
    source.value = live(null, 2, scope: 2);
    expect(control.selfKey, 'presence.inGame');
    expect(trayDotForPresence(control), isNull);
    source.value = live(PresenceVisibility.online, 1, scope: 2);
    expect(control.selfKey, 'presence.online');
  });

  testWidgets('read receipts are never sent more than before', (tester) async {
    final port = ModePort()..current = modeFact('online');
    final mode = ConnectionModeController(port);
    addTearDown(port.events.close);
    addTearDown(mode.dispose);
    await tester.runAsync(mode.refresh);
    expect(mode.allowsOnlineTraffic, isTrue);
    for (final value in everySnapshot) {
      final source = ValueNotifier(value);
      final control = ManualPresenceController(source: source);
      expect(
        ChatReceiptScope.canPublish(_Connected(control, mode)),
        !const {'presence.invisible', 'presence.offline'}.contains(
          before(value),
        ),
      );
      control.dispose();
      source.dispose();
    }
  });

  testWidgets('avatar menu header reads invisible while the game runs', (
    tester,
  ) async {
    final source = ValueNotifier(live(PresenceVisibility.invisible, 2));
    final control = ManualPresenceController(source: source);
    addTearDown(source.dispose);
    addTearDown(control.dispose);
    await tester.pumpWidget(
      app(
        AccountMenu(
          destinations: const [],
          onIssueAction: () {},
          projection: _chrome,
          expanded: true,
          onSelect: (_) {},
          onLogin: () {},
          onLogout: () {},
          manualPresence: control,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final badge = find.byKey(const Key('manual-presence-self'));
    expect(tester.widget<Text>(badge).data, '隐身');
    await tester.tap(find.byKey(const Key('account-identity-command')));
    await tester.pumpAndSettle();
    ProfileCardHeader header() =>
        tester.widget(find.byType(ProfileCardHeader));
    String status() =>
        tester
            .widget<Text>(find.byKey(const Key('profile-card-status')))
            .data ??
        '';
    expect(header().presenceKey, 'presence.invisible');
    expect(status(), '隐身');
    source.value = live(PresenceVisibility.invisible, 0);
    await tester.pumpAndSettle();
    expect(header().presenceKey, 'presence.offline');
    source.value = live(PresenceVisibility.online, 2);
    await tester.pumpAndSettle();
    expect(header().presenceKey, 'presence.inGame');
    expect(status(), isNot('隐身'));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a change being written never reads online or in game', (
    tester,
  ) async {
    final source = ValueNotifier(live(PresenceVisibility.invisible, 2));
    late Completer<void> written;
    final control = ManualPresenceController(
      source: source,
      write: (mode, _) async {
        await written.future;
        source.value = live(mode, 2);
      },
    );
    final mode = ConnectionModeController(ModePort());
    final account = ValueNotifier(const AccountProjection.loading());
    final presence = ValueNotifier(_chrome);
    var game = true;
    var profile = '';
    await tester.pumpWidget(
      app(
        AccountPresenceScope(
          account: account,
          connection: _Connected(control, mode),
          child: Column(
            children: [
              OwnPresenceBuilder(
                presence: presence,
                builder: (context, _, key, showsGame) {
                  profile = manualPresenceText(context, key);
                  game = showsGame;
                  return const SizedBox();
                },
              ),
              ListenableBuilder(
                listenable: control,
                builder: (context, _) => Text(
                  ownStatusText(context, _chrome, control, offline: false),
                  key: const Key('card'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    // The localized texts load first; the page is built in the next frame.
    await tester.pump();
    String? card() => tester.widget<Text>(find.byKey(const Key('card'))).data;
    void reads(String text) {
      expect(profile, text);
      expect(card(), text);
      expect(game, isFalse);
    }

    reads('隐身');
    written = Completer<void>();
    var change = control.select(PresenceVisibility.online);
    await tester.pump();
    reads('连接待确认');
    await tester.pump(const Duration(seconds: 8));
    reads('连接待确认');
    written.completeError(StateError('refused'));
    await change;
    await tester.pump();
    expect(control.failed, isTrue);
    reads('隐身');

    written = Completer<void>();
    change = control.select(PresenceVisibility.online);
    await tester.pump();
    reads('连接待确认');
    written.complete();
    await change;
    await tester.pump();
    expect(profile, isNot(anyOf('隐身', '连接待确认')));
    expect(card(), contains(' · '));
    expect(game, isTrue);

    // An unconfirmed or lost connection keeps saying so during a change.
    written = Completer<void>();
    change = control.select(PresenceVisibility.invisible);
    presence.value = _chrome.copyWith(presenceKey: 'presence.offline');
    await tester.pump();
    expect(profile, isNot('连接待确认'));
    written.complete();
    await change;
    await tester.pumpWidget(const SizedBox());
    presence.dispose();
    account.dispose();
    mode.dispose();
    control.dispose();
    source.dispose();
  });

  testWidgets('own profile reads invisible and follows changes', (
    tester,
  ) async {
    final source = ValueNotifier(live(PresenceVisibility.invisible, 2));
    final control = ManualPresenceController(source: source);
    final mode = ConnectionModeController(ModePort());
    final account = ValueNotifier(const AccountProjection.loading());
    final presence = ValueNotifier(_chrome);
    final keys = <String>[];
    await tester.pumpWidget(
      app(
        AccountPresenceScope(
          account: account,
          connection: _Connected(control, mode),
          child: OwnPresenceBuilder(
            presence: presence,
            builder: (_, _, key, _) {
              keys.add(key);
              return Text(key);
            },
          ),
        ),
      ),
    );
    // The localized texts load first; the page is built in the next frame.
    await tester.pump();
    expect(keys.last, 'presence.invisible');
    source.value = live(PresenceVisibility.online, 2);
    await tester.pump();
    expect(keys.last, 'presence.online');
    source.value = live(PresenceVisibility.invisible, 1);
    await tester.pump();
    expect(keys.last, 'presence.invisible');
    presence.value = _chrome.copyWith(presenceKey: 'presence.offline');
    await tester.pump();
    expect(keys.last, 'presence.offline');
    await tester.pumpWidget(const SizedBox());
    presence.dispose();
    account.dispose();
    mode.dispose();
    control.dispose();
    source.dispose();
  });
}
