import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/personal_profile/bridge_local_personal_profile_rebase.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_editor.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_module.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_owner_lock.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_page.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_presentation.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

import '../friends/social_layout_test.dart' show app, size;
import 'local_personal_profile_test.dart' show Harness, RemoteProfile;

const _draftIntroduction = 'Draft introduction';
const _completed = PersonalProfileActionResult(
  PersonalProfileActionOutcome.completed,
);

void main() {
  test('refresh before save rebases onto the latest page and saves', () async {
    final h = _RebaseHarness();
    final revisions = <int>[];
    h.remote.onPageSave = (expected, edits) {
      revisions.add(expected.revision);
      expect(edits, _RebaseHarness.groups);
      if (revisions.length == 1) {
        h.remote.presentation = _page(8, wallpaper: 'formation-flight');
        return staleProfileEdit;
      }
      expect(expected.wallpaperId, 'formation-flight');
      return _completed;
    };

    final result = await h.save();

    expect(result.outcome, PersonalProfileActionOutcome.completed);
    expect(result.requiresReload, isFalse);
    expect(h.remote.reads, 2);
    expect(revisions, [7, 8]);
  });

  test('refresh before save asks to confirm a changed draft group', () async {
    final h = _RebaseHarness();
    h.remote.onPageSave = (_, _) {
      h.remote.presentation = _page(8, introduction: 'Another editor');
      return staleProfileEdit;
    };

    final result = await h.save();

    expect(result, same(confirmProfileEditConflict));
    expect(result.requiresReload, isFalse);
    expect(h.remote.reads, 2);
    expect(h.remote.writes, 1);
  });

  test('two refresh requests leave the draft retryable', () async {
    final h = _RebaseHarness();
    // Rereading can renew the lease even if the revision is unchanged.
    h.remote.onPageSave = (_, _) => staleProfileEdit;

    final result = await h.save();

    expect(result.outcome, PersonalProfileActionOutcome.rejected);
    expect(result.failureKey, 'profile.error.retryCurrentDraft');
    expect(result.requiresReload, isFalse);
    // R1: one more owner-checked read before the draft is called retryable.
    expect(h.remote.reads, 3);
    expect(h.remote.writes, 2);
  });

  for (final change in ['owner', 'session']) {
    test('a $change change seen only after a second refresh request still '
        'requires a reload (R1)', () async {
      final h = _RebaseHarness();
      h.remote.onPageSave = (_, _) {
        // The second write check saw another account, but the module's own
        // owner and session state only change with the next read.
        if (h.remote.writes == 2) {
          h.onRead = () => change == 'owner'
              ? h.sameOwner = false
              : h.current = false;
        }
        return staleProfileEdit;
      };

      final result = await h.save();

      expect(result, same(staleProfileEdit));
      expect(result.requiresReload, isTrue);
      expect(h.remote.reads, 3);
      expect(h.remote.writes, 2);
    });

    test('a $change change during the re-read after a refresh request '
        'requires a reload (R1 P3)', () async {
      final h = _RebaseHarness();
      h.remote.onPageSave = (_, _) {
        h.onRead = () =>
            change == 'owner' ? h.sameOwner = false : h.current = false;
        return staleProfileEdit;
      };

      final result = await h.save();

      expect(result, same(staleProfileEdit));
      expect(result.requiresReload, isTrue);
      expect(h.remote.reads, 2);
      expect(h.remote.writes, 1);
    });
  }

  test('refresh before save still rejects an owner change', () async {
    final h = _RebaseHarness();
    h.remote.onPageSave = (_, _) {
      h.sameOwner = false;
      return staleProfileEdit;
    };

    final result = await h.save();

    expect(result, same(staleProfileEdit));
    expect(result.requiresReload, isTrue);
    expect(h.remote.reads, 1);
    expect(h.remote.writes, 1);
  });

  test('refresh before save still rejects a session change', () async {
    final h = _RebaseHarness();
    h.remote.onPageSave = (_, _) {
      h.current = false;
      return staleProfileEdit;
    };

    final result = await h.save();

    expect(result, same(staleProfileEdit));
    expect(result.requiresReload, isTrue);
    expect(h.remote.reads, 1);
    expect(h.remote.writes, 1);
  });

  testWidgets(
    'editor keeps callsign and introduction after a refresh request',
    (tester) async {
      const draftCallSign = 'Draft Ace';
      final h = Harness();
      addTearDown(h.close);
      h.remote
        ..about = 'Original introduction'
        ..presentation = _page(7)
        ..onPageSave = (expected, edits) {
          expect(edits['introduction'], {'introduction': _draftIntroduction});
          if (h.remote.writes == 1) {
            h.remote
              ..about = 'Another editor'
              ..presentation = _page(8, introduction: 'Another editor');
            return staleProfileEdit;
          }
          expect(expected.revision, 8);
          h.remote
            ..about = _draftIntroduction
            ..presentation = _page(9, introduction: _draftIntroduction);
          return _completed;
        };
      final module = createPersonalProfileModule(h.port);
      addTearDown(module.dispose);
      size(tester, const Size(1600, 1400));
      await module.initialize();
      await tester.pumpWidget(app(PersonalProfilePage(module: module)));
      await tester.pumpAndSettle();

      final edit = find.byKey(const Key('profile-edit'));
      await tester.tap(edit);
      await tester.pumpAndSettle();
      final callSign = find.byKey(const Key('profile-call-sign-field'));
      final about = find.byKey(const Key('profile-about-field'));
      await tester.ensureVisible(callSign);
      await tester.enterText(callSign, draftCallSign);
      await tester.ensureVisible(about);
      await tester.enterText(about, _draftIntroduction);
      await tester.pumpAndSettle();

      final save = find.byKey(const Key('profile-save'));
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(find.byType(PersonalProfileEditorPanel), findsOneWidget);
      expect(
        module.projection.value.failureKey,
        confirmProfileEditConflict.failureKey,
      );
      expect(tester.widget<TextField>(callSign).controller!.text, draftCallSign);
      expect(tester.widget<TextField>(about).controller!.text, _draftIntroduction);
      expect(h.connection.callSign, isNull);
      expect(h.remote.writes, 1);

      await tester.ensureVisible(save);
      await tester.pump();
      expect(save.hitTestable(), findsOneWidget);
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(find.byType(PersonalProfileEditorPanel), findsNothing);
      expect(h.remote.writes, 2);
      expect(h.connection.callSign, draftCallSign);
      expect(h.remote.about, _draftIntroduction);
    },
  );
}

PersonalProfilePresentation _page(
  int revision, {
  String introduction = 'Original introduction',
  String wallpaper = 'none',
}) => PersonalProfilePresentation.fromProfile({
  'revision': revision,
  'avatarStyle': 0,
  'wallpaperId': wallpaper,
  'content': {'introduction': introduction},
  'presentation': {
    'schemaVersion': 1,
    'sourceVersion': 'a' * 64,
    'origins': {
      for (final group in PersonalProfilePresentation.groups) group: 'custom',
    },
  },
})!;

final class _RebaseHarness {
  _RebaseHarness() {
    remote.presentation = _page(7);
    baseline = VersionedProfileEditBaseline(remote.presentation!);
  }

  static const groups = {
    'introduction': {'introduction': _draftIntroduction},
  };
  final remote = RemoteProfile();
  late final VersionedProfileEditBaseline baseline;
  bool current = true;
  bool sameOwner = true;

  /// Runs after each page read, as an account or session change that only
  /// the read itself reveals.
  void Function()? onRead;

  Future<PersonalProfileActionResult> save() => baseline.save(
    owner: PersonalProfileOwnerLock(
      const BridgeAccountContext(
        environment: 'test',
        authority: 'fixture',
        subject: 'owner',
      ),
      7,
    ),
    writer: remote,
    readLatest: () async {
      final latest = await remote.read();
      onRead?.call();
      return latest;
    },
    current: () => current,
    sameOwner: () => sameOwner,
    groups: groups,
  );
}
