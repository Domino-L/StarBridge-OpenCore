import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/communities/communities_module.dart';
import 'package:starbridge_flutter/features/communities/communities_page.dart';
import 'package:starbridge_flutter/features/communities/community_chat_port.dart';
import 'package:starbridge_flutter/features/communities/community_recent_opens.dart';
import 'package:starbridge_flutter/features/communities/community_shortcut_row.dart';
import 'package:starbridge_flutter/features/communities/community_shortcuts.dart';

import '../friends/social_layout_test.dart' show loadFonts;
import 'community_shortcuts_test.dart' show QueuedPort;
import 'community_unread_attention_test.dart' show UnreadPort;
import '../../support/data_root_fixture.dart';

const _locale = Locale('zh', 'CN');
const _allKey = Key('community-shortcuts-all');
const _accountA = 'community-recent-test-account-A';
const _accountB = 'community-recent-test-account-B';
final _epoch = DateTime.utc(2026, 9, 7);

void main() {
  test(
    'account-scoped recent opens carry over at bind and save in the new root',
    () async {
      final f = DataRootFixture();
      addTearDown(f.dispose);
      final digest = sha256
          .convert(utf8.encode(_accountA))
          .toString()
          .substring(0, 16);
      final name = 'ui-org-recent-$digest';
      final source = f.oldFile(name)
        ..writeAsStringSync(jsonEncode({'org': _epoch.millisecondsSinceEpoch}));
      final opens = CommunityRecentOpens(
        f.oldFile('ui-org-recent'),
        dataRoot: f.resolver,
      );
      addTearDown(opens.dispose);
      f.select();
      opens.bindAccount(_accountA);
      expect(opens.lastOpened('org'), _epoch);
      opens.markOpened('new-org', at: _epoch);
      final target = f.newFile(name);
      for (var i = 0; i < 100; i++) {
        if ((jsonDecode(target.readAsStringSync()) as Map).containsKey(
          'new-org',
        )) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(
        (jsonDecode(target.readAsStringSync()) as Map)['new-org'],
        _epoch.millisecondsSinceEpoch,
      );
      expect(
        (jsonDecode(source.readAsStringSync()) as Map).containsKey('new-org'),
        isFalse,
      );
    },
  );
  setUpAll(loadFonts);

  test('ranking is stable within unread and read groups', () {
    const joined = [
      'read-never-2',
      'unread-never-2',
      'read-old',
      'read-new-2',
      'unread-old',
      'read-never-1',
      'unread-new',
      'read-new-1',
      'unread-never-1',
    ];
    final opened = {
      'read-old': _epoch,
      'read-new-2': _epoch.add(const Duration(days: 3)),
      'read-new-1': _epoch.add(const Duration(days: 3)),
      'unread-old': _epoch,
      'unread-new': _epoch.add(const Duration(days: 1)),
    };

    expect(
      rankCommunityShortcuts(
        joined,
        keyOf: (key) => key,
        hasUnread: (key) => key.startsWith('unread-'),
        lastOpened: (key) => opened[key],
      ),
      [
        'unread-new',
        'unread-old',
        'unread-never-2',
        'unread-never-1',
        'read-new-2',
        'read-new-1',
        'read-old',
        'read-never-2',
        'read-never-1',
      ],
    );
  });

  test('markOpened records the timestamp before notifying listeners', () {
    final opens = CommunityRecentOpens(null)..bindAccount(_accountA);
    addTearDown(opens.dispose);
    final observed = <DateTime?>[];
    opens.addListener(() => observed.add(opens.lastOpened('organization')));

    expect(opens.lastOpened('organization'), isNull);
    opens.markOpened('organization', at: _epoch);

    expect(opens.lastOpened('organization'), _epoch);
    expect(observed, [_epoch]);
  });

  test('adding a 65th organization evicts the oldest timestamp', () {
    final opens = CommunityRecentOpens(null)..bindAccount(_accountA);
    addTearDown(opens.dispose);
    for (var i = 1; i <= 63; i++) {
      opens.markOpened('org-$i', at: _epoch.add(Duration(minutes: i)));
    }
    opens.markOpened('org-0', at: _epoch);
    expect(opens.lastOpened('org-0'), _epoch);

    opens.markOpened('org-64', at: _epoch.add(const Duration(minutes: 64)));

    expect(opens.lastOpened('org-0'), isNull);
    for (var i = 1; i <= 64; i++) {
      expect(opens.lastOpened('org-$i'), _epoch.add(Duration(minutes: i)));
    }
  });

  group('recent opens file', () {
    late File legacyFile;
    late File accountFile;
    final json = '{"organization":${_epoch.millisecondsSinceEpoch}}';

    CommunityRecentOpens newOpens() {
      final opens = CommunityRecentOpens(legacyFile);
      addTearDown(opens.dispose);
      return opens;
    }

    setUp(() async {
      final directory = await Directory.systemTemp.createTemp(
        'community-shortcuts-recent-',
      );
      addTearDown(() async {
        await for (final entry in directory.list()) {
          await entry.delete();
        }
        await directory.delete();
      });
      legacyFile = File('${directory.path}/ui-org-recent');
      final digest = sha256.convert(utf8.encode(_accountA)).toString();
      accountFile = File('${legacyFile.path}-${digest.substring(0, 16)}');
    });

    test(
      'a fresh instance reads the timestamp written by markOpened',
      () async {
        final opens = newOpens()..bindAccount(_accountA);
        opens.markOpened('organization', at: _epoch);
        await _waitForSave(accountFile);

        final reloaded = newOpens();
        expect(reloaded.lastOpened('organization'), isNull);
        reloaded.bindAccount(_accountA);
        expect(reloaded.lastOpened('organization'), _epoch);
      },
    );

    test('malformed JSON is treated as empty', () async {
      await accountFile.writeAsString(
        '{"organization":${_epoch.millisecondsSinceEpoch},',
      );
      final opens = newOpens()..bindAccount(_accountA);

      expect(opens.lastOpened('organization'), isNull);
    });

    test('valid JSON exceeding 8 KiB is treated as empty', () async {
      await accountFile.writeAsString(json.padRight(8 * 1024 + 1));
      expect(await accountFile.length(), 8 * 1024 + 1);

      final opens = newOpens()..bindAccount(_accountA);
      expect(opens.lastOpened('organization'), isNull);
    });

    test('another account cannot read a saved opening', () async {
      final opens = newOpens()..bindAccount(_accountA);
      opens.markOpened('organization', at: _epoch);
      await _waitForSave(accountFile);

      final reloaded = newOpens()..bindAccount(_accountB);
      expect(reloaded.lastOpened('organization'), isNull);
      reloaded.bindAccount(_accountA);
      expect(reloaded.lastOpened('organization'), _epoch);
    });

    test('switching clears memory and unbinding prevents writes', () async {
      final opens = newOpens()..bindAccount(_accountA);
      opens.markOpened('organization', at: _epoch);
      expect(opens.lastOpened('organization'), _epoch);
      await _waitForSave(accountFile);

      opens.bindAccount(_accountB);
      expect(opens.lastOpened('organization'), isNull);
      opens.bindAccount(null);
      opens.markOpened('signed-out-organization', at: _epoch);
      expect(opens.lastOpened('signed-out-organization'), isNull);

      // Disk saves are asynchronous. Check for new files and overwrites.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final files = await legacyFile.parent
          .list()
          .map((e) => e.uri.pathSegments.last)
          .toList();
      expect(files, [accountFile.uri.pathSegments.last]);
      expect(await accountFile.readAsString(), json);
    });

    test('binding ignores and preserves the legacy shared file', () async {
      await legacyFile.writeAsString(json);

      final opens = newOpens()..bindAccount(_accountA);

      expect(opens.lastOpened('organization'), isNull);
      expect(await legacyFile.readAsString(), json);
    });

    test('the persisted name and contents omit the raw account key', () async {
      final opens = newOpens()..bindAccount(_accountA);
      opens.markOpened('organization', at: _epoch);
      await _waitForSave(accountFile);

      final files = await legacyFile.parent.list().toList();
      expect(files.map((entry) => entry.uri.pathSegments.last), [
        accountFile.uri.pathSegments.last,
      ]);
      expect(files.single.uri.pathSegments.last, isNot(contains(_accountA)));
      final contents = await accountFile.readAsString();
      expect(contents, isNot(contains(_accountA)));
      expect(jsonDecode(contents), {
        'organization': _epoch.millisecondsSinceEpoch,
      });
    });
  });

  testWidgets('eight memberships show five shortcuts and an all row', (
    tester,
  ) async {
    final module = CommunitiesModule(QueuedPort()..rows = _cards(8));
    var activations = 0;
    await _withShortcuts(
      tester,
      module,
      (opens) async {
        expect(_visibleKeys(tester), [
          'org-0',
          'org-1',
          'org-2',
          'org-3',
          'org-4',
        ]);
        final all = find.byKey(_allKey);
        expect(all, findsOneWidget);
        expect(
          find.descendant(of: all, matching: find.text('全部组织 · 8')),
          findsOneWidget,
        );
        expect(
          tester.getTopLeft(all).dy,
          greaterThan(tester.getTopLeft(_shortcut('org-4')).dy),
        );
        expect(activations, 0);

        await tester.tap(all);
        await tester.pumpAndSettle();

        expect(activations, 1);
        expect(module.selected, isNull);
      },
      activate: () async {
        activations++;
        return true;
      },
    );
  });

  testWidgets('all row opens the joined directory after activation succeeds', (
    tester,
  ) async {
    final module = CommunitiesModule(QueuedPort()..rows = _cards(6));
    final activation = Completer<bool>();
    var activations = 0;
    await _withShortcuts(
      tester,
      module,
      (opens) async {
        final selected = module.joined.first;
        module.view = 'discover';
        module.open(selected);
        await tester.pumpAndSettle();

        await tester.tap(find.text('全部组织 · 6'));
        await tester.pumpAndSettle();

        expect(activations, 1);
        expect(module.selected, same(selected));
        expect(module.view, 'discover');

        activation.complete(true);
        await tester.pumpAndSettle();

        expect(module.selected, isNull);
        expect(module.view, 'mine');
      },
      activate: () {
        activations++;
        return activation.future;
      },
      selected: true,
    );
  });

  testWidgets('joined directory request survives page mount and is consumed', (
    tester,
  ) async {
    final model = CommunitiesModule(QueuedPort()..rows = _cards(6));
    addTearDown(model.dispose);
    await model.refresh(newView: 'discover');

    expect(await model.openJoinedDirectory(), isTrue);
    expect(model.joinedDirectoryRequested, isTrue);

    await _mountCommunitiesPage(tester, model);

    expect(model.view, 'mine');
    expect(model.joinedDirectoryRequested, isFalse);
  });

  testWidgets('a mounted page takes the request, so a remount is ordinary', (
    tester,
  ) async {
    final model = CommunitiesModule(QueuedPort()..rows = _cards(6));
    addTearDown(model.dispose);
    await model.refresh(newView: 'discover');
    await _mountCommunitiesPage(tester, model);

    expect(await model.openJoinedDirectory(), isTrue);
    await tester.pumpAndSettle();
    expect(model.joinedDirectoryRequested, isFalse);
    expect(model.view, 'mine');

    // Closing and reopening the panel reuses the module: back to 发现.
    await tester.pumpWidget(const SizedBox.shrink());
    await _mountCommunitiesPage(tester, model);
    expect(model.view, 'discover');
  });

  testWidgets('an account change drops an unconsumed request', (tester) async {
    final port = QueuedPort()..rows = _cards(6);
    final model = CommunitiesModule(port);
    addTearDown(model.dispose);
    await model.refresh(newView: 'discover');

    expect(await model.openJoinedDirectory(), isTrue);
    expect(model.joinedDirectoryRequested, isTrue);
    port.changes.add(null);
    await tester.pump();
    expect(model.joinedDirectoryRequested, isFalse);
  });

  testWidgets('communities page opens discovery on ordinary mount', (
    tester,
  ) async {
    final model = CommunitiesModule(QueuedPort()..rows = _cards(6));
    addTearDown(model.dispose);
    await model.refresh(newView: 'mine');
    expect(model.view, 'mine');

    await _mountCommunitiesPage(tester, model);

    expect(model.view, 'discover');
  });

  testWidgets('all row keeps the selection when activation is declined', (
    tester,
  ) async {
    final module = CommunitiesModule(QueuedPort()..rows = _cards(6));
    var activations = 0;
    var leaveChecks = 0;
    await _withShortcuts(
      tester,
      module,
      (opens) async {
        final selected = module.joined.first;
        module.view = 'discover';
        module.open(selected);
        await tester.pumpAndSettle();
        module.confirmWorkspaceLeave = () async {
          leaveChecks++;
          return true;
        };

        await tester.tap(find.text('全部组织 · 6'));
        await tester.pumpAndSettle();

        expect(activations, 1);
        expect(leaveChecks, 0);
        expect(module.selected, same(selected));
        expect(module.view, 'discover');
      },
      activate: () async {
        activations++;
        return false;
      },
      selected: true,
    );
  });

  testWidgets('four memberships show no all row', (tester) async {
    final module = CommunitiesModule(QueuedPort()..rows = _cards(4));
    await _withShortcuts(tester, module, (opens) async {
      expect(_visibleKeys(tester), ['org-0', 'org-1', 'org-2', 'org-3']);
      expect(find.byKey(_allKey), findsNothing);
    });
  });

  testWidgets('shortcuts use unread counts and scoped recent opens', (
    tester,
  ) async {
    final module = _moduleWithUnread(8, [4, 6]);
    await _withShortcuts(
      tester,
      module,
      (opens) async {
        expect(_visibleKeys(tester), [
          'org-6',
          'org-4',
          'org-5',
          'org-3',
          'org-0',
        ]);

        opens.markOpened('org-2', at: _epoch.add(const Duration(days: 5)));
        await tester.pumpAndSettle();

        expect(_visibleKeys(tester), [
          'org-6',
          'org-4',
          'org-2',
          'org-5',
          'org-3',
        ]);
      },
      seedOpens: (opens) {
        opens.markOpened('org-4', at: _epoch);
        opens.markOpened('org-6', at: _epoch.add(const Duration(days: 1)));
        opens.markOpened('org-3', at: _epoch.add(const Duration(days: 2)));
        opens.markOpened('org-5', at: _epoch.add(const Duration(days: 3)));
      },
    );
  });

  testWidgets(
    'an open organization outside the top five is appended temporarily',
    (tester) async {
      final module = _moduleWithUnread(8, [0, 1, 2, 3, 4]);
      await _withShortcuts(tester, module, (opens) async {
        const topFive = ['org-0', 'org-1', 'org-2', 'org-3', 'org-4'];
        expect(_visibleKeys(tester), topFive);

        final outside = module.joined.last;
        module.open(outside);
        await tester.pumpAndSettle();

        expect(module.selected, same(outside));
        expect(_visibleKeys(tester), [...topFive, 'org-7']);
        final rows = tester.widgetList<CommunityShortcutRow>(
          find.byType(CommunityShortcutRow),
        );
        expect(
          rows.where((row) => row.selected).single.community,
          same(outside),
        );

        module.open(null);
        await tester.pumpAndSettle();

        expect(_visibleKeys(tester), topFive);
      }, selected: true);
    },
  );

  testWidgets('opening a shortcut records it only after activation succeeds', (
    tester,
  ) async {
    final module = CommunitiesModule(QueuedPort()..rows = _cards(4));
    var allow = false;
    await _withShortcuts(tester, module, (opens) async {
      final row = _shortcut('org-2');
      expect(opens.lastOpened('org-2'), isNull);

      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(module.selected, isNull);
      expect(opens.lastOpened('org-2'), isNull);

      allow = true;
      await tester.tap(row);
      await tester.pumpAndSettle();

      expect(module.selected?.key, 'org-2');
      expect(opens.lastOpened('org-2'), isNotNull);
    }, activate: () async => allow);
  });
}

Future<void> _waitForSave(File file) async {
  // The save publishes the file after the asynchronous write completes.
  final elapsed = Stopwatch()..start();
  while (!await file.exists() && elapsed.elapsed < const Duration(seconds: 5)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(
    await file.exists(),
    isTrue,
    reason: 'The recent opens save did not finish.',
  );
}

Future<void> _mountCommunitiesPage(
  WidgetTester tester,
  CommunitiesModule model,
) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: _locale,
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        AppStringsDelegate(),
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: buildStarBridgeTheme(
        FutureRestraintStyle.resolve(AppearanceMode.dark),
        _locale,
      ),
      home: Scaffold(
        body: CommunitiesPage(createPort: QueuedPort.new, module: model),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

List<CommunityCard> _cards(int count) => List.generate(
  count,
  (i) => CommunityCard(
    targetRef: i.toRadixString(16).padLeft(32, '0'),
    organizationRef: 'org-$i',
    name: '组织 $i',
    relationship: 'member',
    actions: const ['leave'],
  ),
);

CommunitiesModule _moduleWithUnread(int count, List<int> unread) {
  final cards = _cards(count);
  final port = UnreadPort()
    ..directoryRead = (Completer<CommunityDirectory>()
      ..complete(CommunityDirectory('mine', '', cards)));
  for (var i = 0; i < cards.length; i++) {
    final targetRef = cards[i].targetRef;
    port.previews[targetRef] = CommunityChatPage.parse({
      'schemaVersion': 1,
      'targetRef': targetRef,
      'unreadCount': unread.contains(i) ? 1 : 0,
      'latestSequence': 1,
      'oldestSequence': 0,
      'canSend': true,
      'hasOlder': false,
      'serverTime': _epoch.toIso8601String(),
      'messages': <Object?>[],
    });
  }
  return CommunitiesModule(port);
}

Finder _shortcut(String key) => find.byKey(ValueKey('community-shortcut-$key'));

List<String> _visibleKeys(WidgetTester tester) {
  final keys = tester
      .widgetList<CommunityShortcutRow>(find.byType(CommunityShortcutRow))
      .map((row) => row.community.key)
      .toList();
  double top(String key) => tester.getTopLeft(_shortcut(key)).dy;
  keys.sort((a, b) => top(a).compareTo(top(b)));
  return keys;
}

Future<void> _withShortcuts(
  WidgetTester tester,
  CommunitiesModule module,
  Future<void> Function(CommunityRecentOpens) run, {
  Future<bool> Function()? activate,
  bool selected = false,
  void Function(CommunityRecentOpens)? seedOpens,
}) async {
  final opens = CommunityRecentOpens(null)..bindAccount(_accountA);
  try {
    seedOpens?.call(opens);
    await tester.pumpWidget(
      MaterialApp(
        locale: _locale,
        supportedLocales: AppStrings.supportedLocales,
        localizationsDelegates: const [
          AppStringsDelegate(),
          ...GlobalMaterialLocalizations.delegates,
        ],
        theme: buildStarBridgeTheme(
          FutureRestraintStyle.resolve(AppearanceMode.dark),
          _locale,
        ),
        home: Scaffold(
          body: SizedBox(
            width: 260,
            child: CommunityRecentOpensScope(
              opens: opens,
              child: CommunityShortcuts(
                module: module,
                iconOnly: false,
                selected: selected,
                activate: activate ?? () async => true,
                showPresence: false,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await run(opens);
  } finally {
    await tester.pumpWidget(const SizedBox());
    module.dispose();
    opens.dispose();
  }
}
