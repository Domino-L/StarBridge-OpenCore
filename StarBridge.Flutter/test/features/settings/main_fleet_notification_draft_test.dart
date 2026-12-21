import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/settings/notification_organization_preset.dart';
import 'package:starbridge_flutter/features/settings/bridge_notification_sources.dart';
import 'package:starbridge_flutter/features/settings/notification_organization_options.dart';
import 'package:starbridge_flutter/features/settings/notification_settings_models.dart';
import 'package:starbridge_flutter/features/settings/organization_notification_pane.dart';

import '../friends/social_layout_test.dart' show app, loadFonts, size;
import 'organization_notification_finders.dart';

final _community = 'organization:${'a' * 64}';
final _official = 'officialFleet:${'b' * 64}';
NotificationSourceRule _rule(String key, {bool official = false}) =>
    NotificationSourceRule(
      sourceRef: key,
      kind: official
          ? NotificationSourceKind.officialFleet
          : NotificationSourceKind.community,
      displayName: 'Synthetic',
      contextLabel: '',
      mode: NotificationSourceMode.normal,
      organizationCode: official ? null : 'SYNTHETIC',
    );

class _Port implements OrganizationNotificationSourcesPort {
  NotificationSourcesValue value = NotificationSourcesValue(0, [
    _rule(_community),
    _rule(_official, official: true),
  ], supportsOrganizationOptions: true);
  final events = StreamController<void>.broadcast();
  final writes = <Map<String, NotificationOrganizationOptions>>[];
  Object? readFailure, saveFailure;
  int reads = 0;
  @override
  Stream<void> get invalidations => events.stream;
  @override
  Future<NotificationSourcesValue> read() async {
    reads++;
    if (readFailure case final error?) throw error;
    return value;
  }

  @override
  Future<NotificationSourcesValue> save(
    NotificationSourcesValue original,
    Map<String, NotificationSourceMode> modes,
  ) => saveOrganizationOptions(original, modes, const {});
  @override
  Future<NotificationSourcesValue> saveOrganizationOptions(
    NotificationSourcesValue original,
    Map<String, NotificationSourceMode> modes,
    Map<String, NotificationOrganizationOptions> options,
  ) async {
    writes.add(Map.of(options));
    if (saveFailure case final error?) throw error;
    return value = NotificationSourcesValue(original.revision + 1, [
      for (final source in original.sources)
        source.copyWith(
          mode: modes[source.sourceRef],
          organizationOptions: options[source.sourceRef],
        ),
    ], supportsOrganizationOptions: true);
  }

  @override
  void dispose() {}
}

void main() {
  setUpAll(loadFonts);
  testWidgets('main fleet only shows the notification save bar for a draft', (
    tester,
  ) async {
    size(tester, const Size(1440, 900));
    final port = _Port();
    addTearDown(port.events.close);
    await tester.pumpWidget(
      app(OrganizationNotificationPane(create: () => port, mainFleet: true)),
    );
    await tester.pumpAndSettle();
    final save = find.byKey(
      const Key('organization-notification-save-options'),
    );
    final quiet = organizationSwitch(_official, 'quiet');
    expect(save, findsNothing);
    expect(selectedPreset(tester, _official), OrganizationPreset.all);
    expect(organizationSwitch(_official, 'tasks'), findsNothing);
    expect(find.text('仅关键变化'), findsNothing);
    final x = tester.getCenter(quiet).dx;
    for (final item in ['chat', 'announcement']) {
      expect(
        tester.getCenter(organizationSwitch(_official, item)).dx,
        closeTo(x, 0.5),
      );
    }

    await tester.tap(quiet);
    await tester.pumpAndSettle();
    expect(save, findsOneWidget);
    expect(save.hitTestable(), findsOneWidget);
    expect(find.text('有 1 项改动还没保存'), findsOneWidget);
    expect(port.writes, isEmpty);

    final discard = find.byKey(
      const Key('organization-notification-discard-options'),
    );
    expect(discard.hitTestable(), findsOneWidget);
    await tester.tap(discard);
    await tester.pumpAndSettle();
    expect(save, findsNothing);
    expect(port.writes, isEmpty);

    await tester.tap(quiet);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(port.writes, hasLength(1));
    expect(port.writes.single[_official]?.quietEnabled, isTrue);
    expect(port.writes.single[_community], isNull);
    expect(save, findsNothing);
  });
}
