import 'dart:io';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../app/preferences/user_background_preference.dart';
import '../../design_system/appearance/user_background.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_slider.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'v2/settings_layout.dart';

/// 设置 › 外观里的"背景图片"。没有挂 [UserBackgroundScope] 时什么都不显示。
class UserBackgroundSetting extends StatefulWidget {
  const UserBackgroundSetting({super.key});

  @override
  State<UserBackgroundSetting> createState() => _UserBackgroundSettingState();
}

class _UserBackgroundSettingState extends State<UserBackgroundSetting> {
  UserBackgroundChoice _result = UserBackgroundChoice.ok;

  @override
  Widget build(BuildContext context) {
    final preference = UserBackgroundScope.maybeOf(context);
    if (preference == null) return const SizedBox.shrink();
    return ValueListenableBuilder<UserBackgroundImage?>(
      valueListenable: preference,
      builder: (context, image, _) => _content(context, preference, image),
    );
  }

  Widget _content(
    BuildContext context,
    UserBackgroundPreference preference,
    UserBackgroundImage? image,
  ) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    final text = Theme.of(context).textTheme;
    final missing = image != null && !File(image.path).existsSync();
    Future<void> choose() async {
      final result = await preference.choose(
        strings.text('settings.general.background.dialogTitle'),
      );
      if (mounted) setState(() => _result = result);
    }

    final problem = switch (_result) {
      UserBackgroundChoice.pickerFailed => 'pickFailed',
      UserBackgroundChoice.unreadable => 'unreadable',
      UserBackgroundChoice.tooLarge => 'tooLarge',
      UserBackgroundChoice.ok => missing ? 'missing' : null,
    };

    return KeyedSubtree(
      key: const Key('general-user-background'),
      child: SettingsRow(
        id: 'general-background',
        title: strings.text('settings.general.background.title'),
        hint: strings.text('settings.general.background.description'),
        below: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: tokens.space.sm,
              runSpacing: tokens.space.xs,
              children: [
                StarBridgeActionButton(
                  controlKey: const Key('general-background-choose'),
                  onActivate: (_) => choose(),
                  child: Text(
                    strings.text(
                      image == null
                          ? 'settings.general.background.choose'
                          : 'settings.general.background.change',
                    ),
                  ),
                ),
                if (image != null)
                  StarBridgeActionButton(
                    controlKey: const Key('general-background-remove'),
                    onActivate: (_) {
                      setState(() => _result = UserBackgroundChoice.ok);
                      preference.save(null);
                    },
                    child: Text(
                      strings.text('settings.general.background.remove'),
                    ),
                  ),
              ],
            ),
            if (problem != null) ...[
              SizedBox(height: tokens.space.xs),
              Text(
                strings.text('settings.general.background.$problem'),
                style: text.bodySmall?.copyWith(color: tokens.colors.warning),
              ),
            ],
            if (image != null) ...[
              SizedBox(height: tokens.space.sm),
              _slider(
                context,
                preference,
                keyName: 'frame',
                value: image.frameBlur,
                max: UserBackgroundImage.maxFrameBlur,
                apply: (v) => image.copyWith(frameBlur: v),
                show: (v) => '${v.round()}',
              ),
              _slider(
                context,
                preference,
                keyName: 'core',
                value: image.coreBlur,
                max: UserBackgroundImage.maxCoreBlur,
                apply: (v) => image.copyWith(coreBlur: v),
                show: (v) => '${v.round()}',
              ),
              _slider(
                context,
                preference,
                keyName: 'dim',
                value: image.extraDim,
                max: UserBackgroundImage.maxExtraDim,
                apply: (v) => image.copyWith(extraDim: v),
                show: (v) => '+${(v * 100).round()}%',
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _slider(
    BuildContext context,
    UserBackgroundPreference preference, {
    required String keyName,
    required double value,
    required double max,
    required UserBackgroundImage Function(double) apply,
    required String Function(double) show,
  }) {
    final label = AppStrings.of(context)
        .text('settings.general.background.$keyName');
    final style = Theme.of(context).textTheme.bodySmall;
    return Row(
      children: [
        SizedBox(width: 128, child: Text(label, style: style)),
        Expanded(
          child: StarBridgeSlider(
            controlKey: Key('general-background-$keyName'),
            value: value,
            max: max,
            keyboardStep: max / 20,
            semanticLabel: label,
            valueLabel: show,
            onChanged: (v) => preference.preview(apply(v)),
            onChangeEnd: (v) => preference.save(apply(v)),
          ),
        ),
        SizedBox(
          width: 48,
          child: Text(show(value), textAlign: TextAlign.end, style: style),
        ),
      ],
    );
  }
}
