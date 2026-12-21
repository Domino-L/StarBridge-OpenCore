import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:starbridge_flutter/features/communities/community_hangar_sharing_port.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/features/settings/organization_hangar_switch_row.dart';
import 'package:starbridge_flutter/features/settings/privacy_publication_port.dart';
import 'package:starbridge_flutter/features/settings/sharing_consent_view.dart';
import 'package:starbridge_flutter/features/settings/v2/settings_layout.dart';

import 'community_sharing_test.dart' show target;
import 'local_privacy_page_test.dart' show MemoryPrivacy, app;

// Rotate every reference on every read so reusing the display snapshot or
// sending the first draft after the adapter's membership refresh is observable.
final class _Port implements CommunityHangarSharingPort {
  bool explicit = true;
  bool failRead = false;
  final changes = StreamController<void>.broadcast();
  String outcome = 'accepted';
  final selected = <String>{'B'};
  int reads = 0;
  final saves = <({int read, String edit, List<String> refs, bool images})>[];

  @override
  bool get hangarSharingAvailable => true;
  @override
  Stream<void> get invalidations => changes.stream;

  String ref(String code, int read) =>
      code.toLowerCase() + read.toRadixString(16).padLeft(31, '0');

  @override
  Future<CommunityHangarSharing> readHangarSharing() async {
    reads++;
    if (failRead) throw StateError('read failed');
    return CommunityHangarSharing.parse({
      'schemaVersion': 1,
      'maximumTargets': CommunityHangarSharing.maximumTargets,
      'editRef': ref('e', reads),
      'usesExplicitTargets': explicit,
      'options': [
        for (final code in ['A', 'B', 'C'])
          {
            'communityCode': code,
            'name': 'Organization $code',
            'targetRef': ref(code, reads),
            'selected': explicit && selected.contains(code),
          },
      ],
    });
  }

  @override
  Future<CommunityHangarSharingOutcome> saveHangarSharing(
    String editRef,
    List<String> selectedRefs, {
    bool includeImages = false,
  }) async {
    saves.add((
      read: reads,
      edit: editRef,
      refs: List.of(selectedRefs),
      images: includeImages,
    ));
    if (outcome == 'accepted') {
      selected
        ..clear()
        ..addAll(
          [
            'A',
            'B',
            'C',
          ].where((code) => selectedRefs.contains(ref(code, reads))),
        );
    }
    return CommunityHangarSharingOutcome(outcome);
  }
}

Finder get _switch => find.byWidgetPredicate(
  (w) =>
      w is StarBridgeSwitch && w.controlKey == const Key('org-privacy-hangar'),
);

StarBridgeSwitch _control(WidgetTester tester) =>
    tester.widget<StarBridgeSwitch>(_switch);

Future<void> _mount(WidgetTester tester, _Port port) async {
  await tester.pumpWidget(
    app(
      OrganizationHangarSwitchRow(
        port: port,
        target: target('a'),
        enabled: true,
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(port.reads, 1);
  expect(port.saves, isEmpty);
}

Future<void> _toggle(WidgetTester tester) async {
  await tester.tap(_switch);
  await tester.pumpAndSettle();
}

void _expectHint(WidgetTester tester, String key) {
  final row = find.byType(SettingsRow);
  final hint = AppStrings.of(tester.element(row)).text(key);
  expect(hint, isNot(key));
  expect(find.descendant(of: row, matching: find.text(hint)), findsOneWidget);
}

void main() {
  testWidgets(
    'a failed read is not reported as a failed save and clears on reread',
    (tester) async {
      final port = _Port()..failRead = true;
      await _mount(tester, port);
      _expectHint(tester, 'settings.v2.orgPrivacy.hangarReadFailed');
      port.failRead = false;
      port.changes.add(null);
      await tester.pumpAndSettle();
      expect(port.reads, 2);
      _expectHint(tester, 'settings.v2.orgPrivacy.hangarHint');
      expect(_control(tester).onChanged, isNotNull);
    },
  );

  testWidgets(
    'each toggle saves fresh refs through the adapter and keeps other audiences',
    (tester) async {
      final port = _Port();
      final changes = <Set<String>>[];
      Future<CommunityHangarSharingOutcome> wrap(
        Map<String, bool> choices,
        Set<String> changed,
        Future<CommunityHangarSharingOutcome> Function(
          void Function(String?),
          bool Function(),
          Future<bool> Function(Set<String>),
        )
        save,
      ) async {
        changes.add(changed);
        // A concurrent selection by another editor must survive the second read.
        if (changes.length == 1) port.selected.add('C');
        return save((_) {}, () => true, (_) async => true);
      }

      hangarExplicitSave[port] = () async => wrap;
      await _mount(tester, port);
      expect(_control(tester).value, isFalse);
      for (final enable in [true, false]) {
        final displayed = port.reads;
        final before = port.saves.length;
        await _toggle(tester);
        expect(port.saves, hasLength(before + 1));
        expect(changes, hasLength(before + 1));
        expect(changes.last, {'a'});
        final saved = port.saves.last;
        // One read for the edit, one for the adapter's membership check.
        expect(saved.read, displayed + 2);
        expect(saved.edit, port.ref('e', saved.read));
        expect(
          saved.refs,
          unorderedEquals([
            if (enable) port.ref('A', saved.read),
            port.ref('B', saved.read),
            port.ref('C', saved.read),
          ]),
        );
        expect(saved.images, isFalse);
        expect(port.reads, greaterThan(saved.read));
        expect(_control(tester).value, enable);
        _expectHint(tester, 'settings.v2.orgPrivacy.hangarHint');
      }
    },
  );

  for (final status in ['rejected', 'unknown']) {
    testWidgets(
      '$status restores the read value and shows hangarFailed until retry',
      (tester) async {
        final port = _Port()..outcome = status;
        await _mount(tester, port);
        await _toggle(tester);
        expect(port.saves, hasLength(1));
        expect(_control(tester).value, isFalse);
        _expectHint(tester, 'settings.v2.orgPrivacy.hangarFailed');
        port.outcome = 'accepted';
        await _toggle(tester);
        expect(port.saves, hasLength(2));
        expect(_control(tester).value, isTrue);
        _expectHint(tester, 'settings.v2.orgPrivacy.hangarHint');
      },
    );
  }

  testWidgets(
    'legacy boolean sharing cannot be narrowed from one organization',
    (tester) async {
      final port = _Port()..explicit = false;
      await _mount(tester, port);
      expect(_control(tester).onChanged, isNull);
      expect(
        tester.widget<SettingsRow>(find.byType(SettingsRow)).enabled,
        isFalse,
      );
      _expectHint(tester, 'settings.v2.orgPrivacy.hangarLegacy');
      expect(port.saves, isEmpty);
    },
  );

  for (final selected in [false, true]) {
    testWidgets(
      'paused sharing permits only withdrawal when selected=$selected',
      (tester) async {
        final port = _Port();
        if (selected) port.selected.add('A');
        final privacy = LocalPrivacyController(MemoryPrivacy())
          ..publicationView = const PrivacyPublicationView(
            'inactive',
            errorCode: 'privacy_local.sharing_paused',
          );
        addTearDown(privacy.dispose);
        sharingConsentViews[port] = SharingConsentView(privacy);
        await _mount(tester, port);
        expect(_control(tester).value, selected);
        if (selected) {
          expect(_control(tester).onChanged, isNotNull);
          await _toggle(tester);
          final saved = port.saves.single;
          expect(saved.refs, [port.ref('B', saved.read)]);
          expect(saved.images, isFalse);
        } else {
          expect(port.saves, isEmpty);
        }
        expect(_control(tester).value, isFalse);
        expect(_control(tester).onChanged, isNull);
        _expectHint(tester, 'privacy.sharingBlocked.paused');
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
