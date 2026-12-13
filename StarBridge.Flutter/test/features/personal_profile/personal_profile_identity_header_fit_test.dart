import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_profile_view.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_identity_header.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';

import '../../app/menu_overlay/menu_profiles_session_test.dart'
    show fixtureProfile;
import '../gameplay_time/gameplay_time_test.dart' as support;

final _longIntroduction = List.generate(
  12,
  (index) => '第${index + 1}行：一起探索星海。',
).join('\n');

void main() {
  testWidgets('宽布局长介绍折叠四行，展开后分隔线仍撑满整行', (tester) async {
    await _pumpHeader(tester, width: 1280, about: _longIntroduction);

    final body = find.text(_longIntroduction);
    expect(tester.widget<Text>(body).maxLines, 4);
    expect(find.text('展开全文'), findsOneWidget);
    expect(find.text('收起'), findsNothing);
    expect(tester.takeException(), isNull);
    final collapsedHeight = _expectFullHeightDividers(tester);

    await tester.tap(find.text('展开全文'));
    await tester.pumpAndSettle();

    expect(tester.widget<Text>(body).maxLines, isNull);
    expect(find.text('展开全文'), findsNothing);
    expect(find.text('收起'), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(_expectFullHeightDividers(tester), greaterThan(collapsedHeight));

    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(body).maxLines, 4);
    expect(find.text('展开全文'), findsOneWidget);
    expect(find.text('收起'), findsNothing);
    expect(_expectFullHeightDividers(tester), closeTo(collapsedHeight, 0.01));
    expect(tester.takeException(), isNull);
  });

  testWidgets('宽布局短介绍整段显示，不出现展开按钮', (tester) async {
    const introduction = '一起探索星海。';
    await _pumpHeader(tester, width: 1280, about: introduction);

    expect(find.text(introduction), findsOneWidget);
    expect(tester.widget<Text>(find.text(introduction)).maxLines, isNull);
    expect(find.text('展开全文'), findsNothing);
    expect(find.text('收起'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('仅公开资料的宽布局不显示介绍列', (tester) async {
    await _pumpHeader(
      tester,
      width: 1280,
      about: _longIntroduction,
      publicOnly: true,
    );

    expect(find.text('星海旅人'), findsOneWidget);
    expect(find.text(_longIntroduction), findsNothing);
    final strings = AppStrings.of(
      tester.element(find.byType(PersonalProfileIdentityHeader)),
    );
    expect(find.text(strings.text('profile.about.title')), findsNothing);
    expect(find.text('展开全文'), findsNothing);
    expect(find.byType(VerticalDivider), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄布局长介绍同样折叠四行并能展开', (tester) async {
    // 600 减去卡片内边距后低于 LayoutBuilder 的 820 分界。
    await _pumpHeader(tester, width: 600, about: _longIntroduction);

    final body = find.text(_longIntroduction);
    expect(find.byType(VerticalDivider), findsNothing);
    expect(find.byType(Divider), findsNWidgets(2));
    expect(tester.widget<Text>(body).maxLines, 4);
    expect(find.text('展开全文'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('展开全文'));
    await tester.pumpAndSettle();

    expect(tester.widget<Text>(body).maxLines, isNull);
    expect(find.text('展开全文'), findsNothing);
    expect(find.text('收起'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _pumpHeader(
  WidgetTester tester, {
  required double width,
  required String about,
  bool publicOnly = false,
}) async {
  await tester.binding.setSurfaceSize(Size(width, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final profile = PersonalProfileProjection.fromSnapshot(
    MenuProfileView.parse({
      ...MenuProfileView.encode(fixtureProfile),
      'name': '星海旅人',
      'about': about,
      'affiliations': <Object?>[],
    }).snapshot!,
  );
  await tester.pumpWidget(
    support.app(
      PersonalProfileIdentityHeader(
        projection: profile,
        isSelf: false,
        publicOnly: publicOnly,
      ),
      locale: const Locale('zh', 'CN'),
    ),
  );
  await tester.pumpAndSettle();
}

double _expectFullHeightDividers(WidgetTester tester) {
  final header = find.byType(PersonalProfileIdentityHeader);
  final table = find.descendant(of: header, matching: find.byType(Table));
  expect(table, findsOneWidget);
  final row = tester.getRect(table);
  expect(row.height, greaterThan(0));
  final dividers = find.descendant(
    of: header,
    matching: find.byType(VerticalDivider),
  );
  expect(dividers, findsNWidgets(2));
  for (final divider in dividers.evaluate()) {
    final rect = tester.getRect(find.byWidget(divider.widget));
    expect(rect.height, closeTo(row.height, 0.01));
    expect(rect.top, closeTo(row.top, 0.01));
    expect(rect.bottom, closeTo(row.bottom, 0.01));
  }
  return row.height;
}
