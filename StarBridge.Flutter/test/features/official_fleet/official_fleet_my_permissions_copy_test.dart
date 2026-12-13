// Main fleet settings audit D2 (11-25): with activities visible the Host
// projects six capabilities (adds polls.create and events.create). "我的权限"
// looked every capability up in its copy table and threw for the two new
// ones, so the whole section became an error widget.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/common/organization_governance_port.dart';
import 'package:starbridge_flutter/features/common/organization_governance_settings.dart';

const _source = 'officialFleet:7';

Map<String, Object?> _context(List<String> capabilities) => {
  'schemaVersion': 1,
  'sourceRef': _source,
  'policyRevision': 1,
  'capabilities': [
    for (final capability in capabilities)
      {'capability': capability, 'state': 'allowed', 'reason': 'fixture'},
  ],
  'rootAuthority': {
    'providerState': 'observed',
    'controls': [
      for (final action in OrganizationGovernanceContext.rootKeys)
        {'action': action, 'state': 'denied', 'reason': 'fixture'},
    ],
  },
};

final class _Port implements OrganizationGovernancePort {
  _Port(this.row);
  final Map<String, Object?> row;
  @override
  bool get available => true;
  @override
  bool get canActivate => false;
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<OrganizationGovernanceContext> read(String sourceRef) async =>
      OrganizationGovernanceContext.parse(row, sourceRef);
  @override
  Future<OrganizationActivationOutcome> setActivation(
    String sourceRef, {
    required bool active,
    required String operationId,
    required int expectedPolicyRevision,
  }) => throw UnimplementedError();
  @override
  Future<void> close() async {}
}

Future<void> _show(WidgetTester tester, Locale locale, _Port port) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        AppStringsDelegate(),
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: buildStarBridgeTheme(
        FutureRestraintStyle.resolve(AppearanceMode.dark),
        locale,
      ),
      home: Scaffold(
        body: SizedBox(
          width: 1200,
          height: 800,
          child: OrganizationGovernanceSettings(
            port: port,
            sourceRef: _source,
            name: 'Fleet',
            onBack: () async {},
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final locale in const [
    Locale('zh', 'CN'),
    Locale('zh', 'TW'),
    Locale('en'),
  ]) {
    testWidgets('my permissions renders the six-capability projection '
        '(${locale.toLanguageTag()})', (tester) async {
      final port = _Port(
        _context([
          ...OrganizationGovernanceContext.capabilityKeys,
          'rally.manage',
          'polls.create',
          'events.create',
        ]),
      );
      await _show(tester, locale, port);
      expect(tester.takeException(), isNull);
      expect(find.byType(ErrorWidget), findsNothing);
      for (final key in ['polls.create', 'events.create']) {
        expect(
          find.byKey(ValueKey('governance-$key')),
          findsOneWidget,
          reason: '$key is listed with a label',
        );
      }
    });
  }
}
