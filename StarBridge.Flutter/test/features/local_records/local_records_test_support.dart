import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/local_records/local_records_port.dart';

Widget recordsApp(
  Widget child, {
  List<NavigatorObserver> observers = const [],
  Locale locale = const Locale('zh', 'CN'),
  AppearanceMode appearance = AppearanceMode.dark,
}) {
  return MaterialApp(
    theme: buildStarBridgeTheme(
      FutureRestraintStyle.resolve(appearance),
      locale,
    ),
    locale: locale,
    supportedLocales: AppStrings.supportedLocales,
    localizationsDelegates: const [
      AppStringsDelegate(),
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    navigatorObservers: observers,
    home: Scaffold(body: child),
  );
}

LocalRecordsData summaryWire({bool playtimeAvailable = true}) => {
  'state': 'ok',
  'playtime': {
    'available': playtimeAvailable,
    'since': '2026-09-14',
    'backfilledBefore': '2026-12-02',
    'weekSeconds': 25200,
    'monthSeconds': 97200,
    'yearSeconds': 1260000,
    'last30': [
      {'date': '2026-12-14', 'seconds': 7200},
      {'date': '2026-12-15', 'seconds': 0},
    ],
    'range': {'from': '2026-12-01', 'to': '2026-12-15', 'seconds': 97200},
  },
  'month': {
    'missions': 42,
    'quantumJumps': 130,
    'places': null,
    'ships': 6,
    'downs': 9,
    'deaths': 4,
    'tradesBuy': 3,
    'tradesSell': 5,
    'ralliesStarted': 1,
    'ralliesJoined': 4,
    'roomsCreated': 2,
    'roomsJoined': 6,
    'roomSecondsEstimate': 10800,
    'overlaySeconds': 5400,
    'othersShipBoardings': 7,
  },
  'hangar': {
    'ships': 38,
    'models': 31,
    'valueEstimate': 12450,
    'currency': 'USD',
    'deltaShips30d': 2,
    'basis': 'inferred',
    'added': [
      {'model': 'Cutlass Black', 'date': '2026-12-10'},
    ],
    'removed': [
      {'model': 'Aurora MR', 'date': '2026-12-10'},
    ],
  },
  'offShipsCount': 3,
  'offShipsTop': [
    {'model': 'Prospector', 'boardings': 12},
  ],
  'import': {'running': false, 'lastFinished': '2026-12-02'},
};

final class FakeRecordsPort implements LocalRecordsPort {
  final changes = StreamController<void>.broadcast(sync: true);
  bool enabled = true;
  bool consent = true;
  bool pending = true;
  bool confirmationRequired = false;
  bool persistNotice = true;
  int notices = 0;
  bool running = false;
  String? refused;

  /// These actions throw while the import keeps running.
  final failing = <LocalRecordsImportAction>{};
  String? lastFinished;
  final writes = <bool>[];
  final imports = <LocalRecordsImportAction>[];
  final summaryRanges = <DateTimeRangeSelection?>[];
  LocalRecordsSummary projection = LocalRecordsSummary(
    LocalRecordsState.ok,
    summaryWire(),
  );

  @override
  int generation = 3;
  @override
  Stream<void> get ownerChanges => changes.stream;
  @override
  bool get supported => true;

  @override
  Future<LocalRecordsSettings> settings() async => LocalRecordsSettings(
    enabled: enabled,
    gameplayConsent: consent,
    noticePending: pending,
    confirmationRequired: confirmationRequired,
  );

  @override
  Future<LocalRecordsSettings> setEnabled(bool value) {
    writes.add(value);
    enabled = value;
    confirmationRequired = false;
    return settings();
  }

  @override
  Future<void> noticeShown(int expectedGeneration) async {
    if (generation != expectedGeneration) throw StateError('Stale fixture');
    notices++;
    if (!persistNotice) throw StateError('Receipt write failed');
    pending = false;
  }

  @override
  Future<LocalRecordsSummary> summary({DateTimeRangeSelection? range}) async {
    summaryRanges.add(range);
    return projection;
  }

  @override
  Future<LocalRecordsImport> import(LocalRecordsImportAction action) async {
    imports.add(action);
    if (failing.contains(action)) throw StateError('Import read failed');
    if (action == LocalRecordsImportAction.start) running = refused == null;
    if (action == LocalRecordsImportAction.cancel) running = false;
    if (refused != null) return LocalRecordsImport(running: false, refused: refused);
    return LocalRecordsImport(
      running: running,
      filesDone: 12,
      filesTotal: 40,
      lastFinished: running ? null : lastFinished,
    );
  }
}
