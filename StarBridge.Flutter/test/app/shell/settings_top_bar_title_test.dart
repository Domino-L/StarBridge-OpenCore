import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/composition/shell_top_bar_composition.dart';
import 'package:starbridge_flutter/app/feature_registry.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/shell/shell_layout_mode.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../../features/friends/social_layout_test.dart' show size;

/// Every settings entry opens the same settings page, whose rail can move to
/// another section without a route change; the bar names the page (设置),
/// never the entry the page was opened from (it read 账号与识别 on 常规).
void main() {
  testWidgets('settings entries all title the top bar 设置', (t) async {
    size(t, const Size(1600, 900));
    final app = AppComposition.forShellReview(
      windowChrome: InMemoryWindowChrome(),
    );
    addTearDown(app.dispose);
    Future<String> titleFor(FeatureDescriptor feature) async {
      await t.pumpWidget(
        scopedApp(
          Scaffold(
            body: Builder(
              builder: (context) => composeShellTopBar(
                composition: app,
                selected: feature,
                projection: app.shellChrome.projection.value,
                mode: ShellLayoutMode.wide,
                context: context,
                onSelect: (_) {},
                onPrivacy: () {},
              ),
            ),
          ),
          InteractionSuite.standard,
        ),
      );
      await t.pump();
      final text = find.descendant(
        of: find.byKey(const Key('shell-title-switcher')),
        matching: find.byType(Text),
      );
      return t.widget<Text>(text.first).data!;
    }

    final settings = [
      for (final f in app.features.all)
        if (f.navigationParentId == 'settings') f,
    ];
    expect(settings, isNotEmpty);
    expect(settings.map((f) => f.route), contains('/settings/account'));
    for (final feature in settings) {
      expect(await titleFor(feature), '设置', reason: feature.route);
    }
    expect(await titleFor(app.features.byRoute('/settings')), '设置');
    final other = app.features.all.firstWhere(
      (f) => f.navigationParentId != 'settings' && f.route != '/settings',
    );
    final element = t.element(find.byKey(const Key('shell-title-switcher')));
    expect(
      await titleFor(other),
      AppStrings.of(element).text(other.labelKey),
      reason: 'other pages keep their own name',
    );
    await t.pumpWidget(const SizedBox.shrink());
  });
}
