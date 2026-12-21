import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/settings/application_update_dialog.dart';
import 'package:starbridge_flutter/features/settings/application_update_status.dart';

Map<String, dynamic> status(String state) => {
  'schemaVersion': 1,
  'state': state,
  'currentVersion': '0.7.4',
  'availableVersion': state == 'recovery-required' ? '0.7.4' : null,
  'notes': null,
};

Widget app(Widget child, [Locale locale = const Locale('zh', 'CN')]) =>
    MaterialApp(
      locale: locale,
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        AppStringsDelegate(),
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: Scaffold(body: child),
    );

void main() {
  testWidgets('manual check remains pending beyond the old 35 second limit', (
    tester,
  ) async {
    final pending = Completer<Map<String, dynamic>>();
    var calls = 0;
    await tester.pumpWidget(
      app(
        ApplicationUpdateDialog(
          read: () {
            calls++;
            return pending.future;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 36));
    expect(calls, 1);
    expect(find.text('正在检查更新…'), findsOneWidget);
    pending.complete(status('up-to-date'));
    await tester.pumpAndSettle();
    expect(find.text('当前已是最新版本。'), findsOneWidget);
  });

  testWidgets(
    'interrupted update prepares recovery and keeps cancellation immediate',
    (tester) async {
      final pending = Completer<Map<String, dynamic>>();
      var calls = 0, cancellations = 0;
      await tester.pumpWidget(
        app(
          ApplicationUpdateDialog(
            initialStatus: ApplicationUpdateStatus.parse(
              status('recovery-required'),
            ),
            prepare: (version) {
              expect(version, '0.7.4');
              calls++;
              return pending.future;
            },
            cancelPreparation: () => cancellations++,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(calls, 1);
      await tester.tap(find.byKey(const Key('update-cancel')));
      await tester.pump();
      expect(cancellations, 1);
      pending.complete({
        'schemaVersion': 1,
        'version': '0.7.4',
        'ticket': 'a' * 32,
      });
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('update-install')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  const locales = [Locale('zh', 'CN'), Locale('zh', 'TW'), Locale('en')];
  const restored = [
    '已恢复上次可用的版本',
    '已恢復上次可用的版本',
    'The previous version has been restored',
  ];
  for (var i = 0; i < locales.length; i++) {
    testWidgets('recovery result is readable in ${locales[i]}', (tester) async {
      await tester.pumpWidget(
        app(
          ApplicationUpdateDialog(
            initialStatus: ApplicationUpdateStatus.parse(
              status('recovery-completed'),
            ),
          ),
          locales[i],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining(restored[i]), findsOneWidget);
      expect(find.byKey(const Key('update-download')), findsNothing);
    });
  }

  test('disabled startup check is a valid terminal status', () {
    expect(
      ApplicationUpdateStatus.parse(status('auto-disabled')).state,
      'auto-disabled',
    );
  });
}
