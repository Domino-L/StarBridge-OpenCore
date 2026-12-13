import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/routing/local_records_entry.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_side_rail.dart';

import '../local_records/local_records_test_support.dart';

void main() {
  testWidgets('the playtime showcase links only for the actual self view', (
    tester,
  ) async {
    for (final (self, supported, expected) in [
      (true, true, true),
      (false, true, false),
      (true, false, false),
    ]) {
      await tester.pumpWidget(
        recordsApp(
          LocalRecordsEntryScope(
            available: supported,
            child: SingleChildScrollView(
              child: PersonalProfileSideRail(
                projection: const PersonalProfileProjection.loading(),
                isSelf: self,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('profile-showcase-gameplay')),
        findsOneWidget,
      );
      expect(find.text('查看我的记录'), expected ? findsOneWidget : findsNothing);
    }
  });
}
