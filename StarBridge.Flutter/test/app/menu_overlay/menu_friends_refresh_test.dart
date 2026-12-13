import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_session.dart';
import 'package:starbridge_flutter/features/friends/friends_module.dart';

import 'menu_friends_session_test.dart' show Port, ready;

void main() {
  testWidgets('BUILD128 waits for a 13-second roster and retains it on retry', (
    tester,
  ) async {
    final port = Port(), views = <Map<String, Object?>>[];
    final session = MenuFriendsSession(port, views.add);
    addTearDown(session.dispose);
    session.show(true);
    await tester.pump(const Duration(seconds: 13));
    port.reads.first.complete(ready('Roster pilot'));
    await tester.pump();
    expect(views.last['state'], 'ready');
    await tester.pump(const Duration(seconds: 10));
    port.reads.last.complete(
      const FriendsReadResult(
        FriendsReadState.unavailable,
        transientFailure: true,
      ),
    );
    await tester.pump();
    expect(views.last['state'], 'unavailable');
    expect(views.last['retrying'], true);
    expect(views.last['rows'], [
      {'name': 'Roster pilot', 'presence': 'unknown'},
    ]);
    expect(views.last['chatKeys'], isEmpty);
    session.dispose();
  });
  testWidgets(
    'background refresh skips identical views, never changed or reopened ones',
    (tester) async {
      final port = Port(), views = <Map<String, Object?>>[];
      final session = MenuFriendsSession(port, views.add);
      session.show(true);
      port.reads.last.complete(ready('Alpha'));
      await tester.pump();
      final shown = views.length;
      expect(views.last.toString(), contains('Alpha'));

      await tester.pump(const Duration(seconds: 10));
      expect(port.reads, hasLength(2), reason: 'silent refresh still reads');
      port.reads.last.complete(ready('Alpha'));
      await tester.pump();
      expect(views, hasLength(shown), reason: 'identical refresh not resent');

      await tester.pump(const Duration(seconds: 10));
      port.reads.last.complete(ready('Beta'));
      await tester.pump();
      expect(views, hasLength(shown + 1));
      expect(views.last.toString(), contains('Beta'));

      await tester.pump(const Duration(seconds: 10));
      port.reads.last.complete(ready('Beta', presence: 'InGame'));
      await tester.pump();
      expect(views, hasLength(shown + 2), reason: 'presence change is sent');

      // A new menu opening always receives the current view again.
      session.show(false);
      final hidden = views.length;
      session.show(true);
      port.reads.last.complete(ready('Beta', presence: 'InGame'));
      await tester.pump();
      expect(views.length, greaterThan(hidden));
      expect(views.last.toString(), contains('Beta'));

      session.show(false);
      session.dispose();
    },
  );
}
