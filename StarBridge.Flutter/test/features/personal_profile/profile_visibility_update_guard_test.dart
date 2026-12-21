import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/runtime/automatic_update_guard.dart';
import 'package:starbridge_flutter/features/personal_profile/in_memory_personal_profile_adapter.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_module.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_port.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_visibility.dart';

void main() {
  for (final finish in ['success', 'failure', 'disposed', 'invalidated']) {
    test('visibility save holds exit guard through $finish', () async {
      final guard = AutomaticUpdateGuard.instance;
      guard.finishExit();
      final port = HeldVisibility();
      final module = createPersonalProfileModule(port);
      addTearDown(() {
        module.dispose();
        guard.finishExit();
      });
      await module.initialize();
      expect(guard.blocked, isFalse);
      final pending = (module as ProfileVisibilityAccess).saveVisibility(
        const ProfileVisibilityState(1, PersonalProfileVisibility.everyone),
        PersonalProfileVisibility.onlyMe,
      );
      final settled = pending.then<Object>(
        (state) => state,
        onError: (Object error) => error,
      );
      expect(port.writes, 1);
      expect(guard.blocked, isTrue);
      if (finish == 'disposed') module.dispose();
      if (finish == 'invalidated') {
        port.events.add(null);
        await Future<void>.delayed(Duration.zero);
      }
      expect(guard.blocked, isTrue);
      var exits = 0;
      await guard.onExit(() async => exits++);
      expect(exits, 0);
      if (finish == 'failure') {
        port.gate.completeError(StateError('save failed'));
      } else {
        port.gate.complete(
          const ProfileVisibilityState(2, PersonalProfileVisibility.onlyMe),
        );
      }
      final result = await settled;
      expect(result is ProfileVisibilityState, finish == 'success');
      expect(guard.blocked, isFalse);
    });
  }

  test('pending exit rejects visibility save before port sends', () async {
    final guard = AutomaticUpdateGuard.instance;
    guard.finishExit();
    final port = HeldVisibility();
    final module = createPersonalProfileModule(port);
    addTearDown(() {
      module.dispose();
      guard.finishExit();
    });
    await module.initialize();
    await guard.onExit(() async {});
    await expectLater(
      (module as ProfileVisibilityAccess).saveVisibility(
        const ProfileVisibilityState(1, PersonalProfileVisibility.everyone),
        PersonalProfileVisibility.onlyMe,
      ),
      throwsStateError,
    );
    expect(port.writes, 0);
  });
}

final class HeldVisibility
    implements PersonalProfilePort, ProfileVisibilityAccess {
  final events = StreamController<void>.broadcast(sync: true);
  final gate = Completer<ProfileVisibilityState>();
  final source = InMemoryPersonalProfileAdapter.forReview(signedIn: true);
  int writes = 0;
  @override
  Stream<void> get invalidations => events.stream;
  @override
  Future<PersonalProfileSnapshot> read() => source.read();
  @override
  Future<PersonalProfileActionResult> save(PersonalProfileEdit edit) =>
      source.save(edit);
  @override
  Future<ProfileVisibilityState> readVisibility() async =>
      const ProfileVisibilityState(1, PersonalProfileVisibility.everyone);
  @override
  Future<ProfileVisibilityState> saveVisibility(
    ProfileVisibilityState expected,
    PersonalProfileVisibility visibility,
  ) {
    writes++;
    return gate.future;
  }

  @override
  Future<void> close() async {
    await events.close();
    await source.close();
  }
}
