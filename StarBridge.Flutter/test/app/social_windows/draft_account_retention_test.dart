import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/window_draft_authority.dart';
import 'package:starbridge_flutter/app/social_windows/window_draft_store.dart';
import 'package:starbridge_flutter/app/social_windows/window_drafts.dart';
import 'package:starbridge_flutter/app/social_windows/window_generation.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/account/account_module.dart';
import 'package:starbridge_flutter/features/account/account_port.dart';
import 'package:starbridge_flutter/shared/draft_submission.dart';

import 'window_drafts_test.dart' as dm;

// Local synthetic account transitions; this port never opens a transport.
class SwitchingAccountPort implements AccountPort {
  var subject = 'A';
  var snapshot = const AccountHostSnapshot.signedOut(generation: 0);
  Completer<void>? logoutHold;
  @override
  Stream<AccountInvalidation> get invalidations => const Stream.empty();
  @override
  Future<AccountPortResult> read() async =>
      AccountPortResult.completed(snapshot);
  @override
  Future<AccountPortResult> execute(AccountPortCommand command) async {
    if (command is LogoutAccount) {
      await logoutHold?.future;
      snapshot = AccountHostSnapshot.signedOut(
        generation: snapshot.generation + 1,
      );
    } else if (command is BeginAccountLogin) {
      snapshot = AccountHostSnapshot(
        generation: snapshot.generation + 1,
        sessionState: AccountSessionState.signedIn,
        route: AccountRoute(
          environment: 'fixture',
          authority: 'fixture',
          subject: subject,
        ),
        profileFreshness: snapshot.profileFreshness,
        identity: snapshot.identity,
        compatibility: snapshot.compatibility,
        localeOptions: const [],
        timeZoneOptions: const [],
      );
    }
    return AccountPortResult.completed(snapshot);
  }

  @override
  Future<void> close() async {}
}

void main() {
  test(
    'sign-out in flight keeps accepting edits for its current account',
    () async {
      final port = SwitchingAccountPort();
      final account = createAccountModule(port);
      final authority = WindowDraftAuthority(store: WindowDraftStore(null));
      addTearDown(account.dispose);
      await account.initialize();
      await account.beginLogin();
      final owner = authority.owner(account.projection.value)!;
      port.logoutHold = Completer<void>();
      final signingOut = account.logout();
      expect(account.projection.value.operation, AccountOperation.signingOut);
      expect(
        authority.handle('draftWrite', {
          'key': 'dm:one',
          'value': {'text': 'last edit'},
        }, account.projection.value),
        {'accepted': true, 'persisted': true},
      );
      port.logoutHold!.complete();
      await signingOut;
      expect(authority.owner(account.projection.value), isNull);
      expect(authority.store.read(owner, 'dm:one')['text'], 'last edit');
      await account.beginLogin();
      expect(
        authority.handle('draftRead', {
          'key': 'dm:one',
        }, account.projection.value),
        {'text': 'last edit'},
      );
    },
  );

  for (final reopenStore in [false, true]) {
    test('A signs out, B edits, A returns with draft and pending; '
        'reopenStore=$reopenStore', () async {
      final directory = Directory('.dart_tool/cx-d637/r12a-$reopenStore')
        ..createSync(recursive: true);
      final port = SwitchingAccountPort();
      final account = createAccountModule(port);
      var authority = WindowDraftAuthority(store: WindowDraftStore(directory));
      void follow() => authority.follow(account.projection.value);
      account.projection.addListener(follow);
      addTearDown(() {
        authority.flush();
        account.projection.removeListener(follow);
        account.dispose();
        directory.deleteSync(recursive: true);
      });
      WindowDrafts client() => WindowDrafts(
        (op, args) async =>
            authority.handle(op, args, account.projection.value),
        WindowGeneration(),
      );
      await account.initialize();
      expect(
        (await account.beginLogin()).outcome,
        AccountActionOutcome.completed,
      );
      var drafts = client();
      var composer = await dm.openDm(drafts);
      composer.editDraft('A unsent');
      await drafts.begin(
        DraftSubmission('pending-A', 'dm:one', {
          'text': 'A earlier send',
          'revision': 'original',
        }),
      );
      await drafts.flush();
      final aFile = directory.listSync().whereType<File>().single;
      final aBytes = aFile.readAsBytesSync();
      final aModified = aFile.lastModifiedSync();
      composer.dispose();
      expect((await account.logout()).outcome, AccountActionOutcome.completed);
      if (reopenStore) {
        authority = WindowDraftAuthority(store: WindowDraftStore(directory));
      }
      port.subject = 'B';
      expect(
        (await account.beginLogin()).outcome,
        AccountActionOutcome.completed,
      );
      drafts = client();
      composer = await dm.openDm(drafts);
      expect(composer.draft, isEmpty);
      expect(composer.outgoing, isEmpty);
      expect(await drafts.pendingSubmissions('dm:one'), isEmpty);
      composer.editDraft('B only');
      await drafts.flush();
      composer.editDraft('');
      await drafts.flush();
      composer.dispose();
      await account.logout();
      expect(aFile.readAsBytesSync(), aBytes);
      expect(aFile.lastModifiedSync(), aModified);
      if (reopenStore) {
        authority = WindowDraftAuthority(store: WindowDraftStore(directory));
      }
      port.subject = 'A';
      expect(
        (await account.beginLogin()).outcome,
        AccountActionOutcome.completed,
      );
      drafts = client();
      composer = await dm.openDm(drafts);
      expect(composer.draft, 'A unsent');
      final pending = await drafts.pendingSubmissions('dm:one');
      expect(pending.single.id, 'pending-A');
      expect(pending.single.value['text'], 'A earlier send');
      expect(composer.outgoing.single.id, 'pending-A');
      composer.dispose();
      await drafts.flush();
    });
  }

  test('dev intent and cleanup markers are ignored and never processed', () {
    final directory = Directory('.dart_tool/cx-d637/r12a-markers')
      ..createSync(recursive: true);
    addTearDown(() => directory.deleteSync(recursive: true));
    final store = WindowDraftStore(directory);
    store.write('A', 'dm:one', {'text': 'kept'});
    store.flush();
    final file = directory.listSync().whereType<File>().single;
    const markerValue =
        '{"account":"A","op":"clearDrafts","state":"confirmed"}';
    final markers = [
      for (final suffix in ['intent', 'cleanup'])
        File('${file.path.replaceFirst('.json', '')}.$suffix')
          ..writeAsStringSync(markerValue),
    ];
    final reopened = WindowDraftStore(directory);
    expect(reopened.read('A', 'dm:one')['text'], 'kept');
    reopened.write('A', 'dm:one', {'text': 'editable'});
    reopened.flush();
    for (final marker in markers) {
      expect(marker.readAsStringSync(), markerValue);
    }
    expect(WindowDraftStore(directory).read('A', 'dm:one')['text'], 'editable');
  });
}
