import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design_system/interaction/starbridge_field_frame.dart';
import '../../design_system/interaction/starbridge_select_form_field.dart';
import 'overlay_appearance_options.dart';
import 'overlay_workspace_module.dart';
import 'overlay_workspace_rules.dart';

typedef _Copy = (String, String, String);

const _profile = OverlayAppearanceOptions.nightfallProfileId;
const _defaultLettering = '夜幕之声';
const _choices = <(String, String, _Copy, Map<String, _Copy>)>[
  (
    'hologram',
    'AtEdge',
    ('全息位置', '全息位置', 'Hologram position'),
    {
      'Above': ('上方', '上方', 'Above'),
      'AtEdge': ('贴边', '貼邊', 'At edge'),
      'Below': ('下方', '下方', 'Below'),
    },
  ),
  (
    'lightbox',
    'Stereo',
    ('灯箱内容', '燈箱內容', 'Lightbox display'),
    {
      'Stereo': ('立体声频谱', '立體聲頻譜', 'Stereo spectrum'),
      'Scope': ('示波器', '示波器', 'Oscilloscope'),
      'Waterfall': ('瀑布频谱', '瀑布頻譜', 'Spectrogram'),
      'Mixer': ('混音台', '混音台', 'Mixer'),
      'Lettering': ('自定义字', '自訂文字', 'Custom text'),
      'Trim': ('饰条', '飾條', 'Trim'),
    },
  ),
  (
    'beatSource',
    'FullRange',
    ('节拍来源', '節拍來源', 'Beat source'),
    {
      'FullRange': ('主拍', '主拍', 'Main beat'),
      'Kick': ('底鼓', '大鼓', 'Kick'),
      'Snare': ('军鼓', '小鼓', 'Snare'),
      'Cymbal': ('镲片', '鈸', 'Cymbal'),
    },
  ),
  (
    'sensitivity',
    'Medium',
    ('灵敏度', '靈敏度', 'Sensitivity'),
    {
      'Low': ('低', '低', 'Low'),
      'Medium': ('中', '中', 'Medium'),
      'High': ('高', '高', 'High'),
    },
  ),
  (
    'titleBeat',
    'Step',
    ('歌名跟节拍', '歌名跟節拍', 'Track title motion'),
    {
      'Still': ('静止', '靜止', 'Still'),
      'Step': ('跳动', '跳動', 'Bounce'),
      'Shake': ('抖动', '抖動', 'Shake'),
    },
  ),
  (
    'audioSource',
    'Media',
    ('律动声音来源', '律動聲音來源', 'Rhythm audio source'),
    {
      'Media': ('音乐软件', '音樂軟體', 'Music apps'),
      'AllAudio': ('全部声音', '全部聲音', 'All audio'),
      'Game': ('游戏声音', '遊戲聲音', 'Game audio'),
    },
  ),
];

/// Windows 10 cannot listen to one app: the overlay uses all audio (D243).
const _allAudioOnly = (
  '当前系统不支持只听单个软件，现在听的是全部声音，游戏和语音的声音也会带动律动',
  '目前系統不支援只聽單一軟體，現在聽的是全部聲音，遊戲和語音的聲音也會帶動律動',
  "This version of Windows can't listen to a single app, so all audio is used. "
      'Game and voice sound also drives the rhythm.',
);

String _text(BuildContext context, _Copy copy) {
  final locale = Localizations.localeOf(context);
  if (locale.languageCode != 'zh') return copy.$3;
  return locale.scriptCode == 'Hant' ||
          const {'TW', 'HK', 'MO'}.contains(locale.countryCode)
      ? copy.$2
      : copy.$1;
}

Map<String, Object?> _values(OverlayAppearanceOptions options) {
  final profile = options.profile(_profile);
  if (profile?['version'] != 1) return const {};
  return (profile!['values'] as Map).cast<String, Object?>();
}

class OverlayNightfallSettings extends StatelessWidget {
  const OverlayNightfallSettings({super.key, required this.module});

  final OverlayWorkspaceModule module;

  static OverlayNightfallSettings? forModule(OverlayWorkspaceModule module) =>
      _isVisible(module.projection.value)
      ? OverlayNightfallSettings(module: module)
      : null;

  static bool _isVisible(OverlayWorkspaceProjection projection) {
    final settings = projection.settings;
    return settings != null &&
        projection.snapshot?.appearanceOptionsEnabled == true &&
        overlayWorkspaceShownSkin(settings) == 'NightfallSignal';
  }

  @override
  Widget build(BuildContext context) {
    final projection = module.projection.value;
    if (!_isVisible(projection)) return const SizedBox.shrink();
    final snapshot = projection.snapshot!;

    final profile = projection.appearanceOptions.profile(_profile);
    final values = _values(projection.appearanceOptions);
    final enabled =
        !projection.busy &&
        snapshot.storageState != 'corrupt' &&
        (profile == null || profile['version'] == 1);
    final owner = snapshot.activePresetId;
    void change(String field, String value) {
      final current = module.projection.value;
      final currentSettings = current.settings;
      final options = current.appearanceOptions;
      final existing = options.profile(_profile);
      if (current.snapshot?.activePresetId != owner ||
          currentSettings == null ||
          overlayWorkspaceShownSkin(currentSettings) != 'NightfallSignal' ||
          (existing != null && existing['version'] != 1)) {
        return;
      }
      final saved = _values(options);
      if (saved[field] == value) return;
      module.updateAppearanceOptions(
        options.withProfile(_profile, {
          'version': 1,
          'values': {...saved, field: value},
        }),
      );
    }

    final lettering = values['lettering'];
    return Column(
      key: const Key('overlay-nightfall-settings'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _text(context, ('夜幕之声设置', '夜幕之聲設定', 'Nightfall Signal settings')),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        for (final (field, fallback, label, choices) in _choices) ...[
          const SizedBox(height: 12),
          StarBridgeSelectFormField<String>(
            identity: (owner, field),
            key: Key('overlay-nightfall-$field'),
            initialValue: choices.containsKey(values[field])
                ? values[field] as String
                : fallback,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: _text(context, label),
              helperText:
                  field == 'audioSource' &&
                      !snapshot.appAudioSupported &&
                      values[field] != 'AllAudio'
                  ? _text(context, _allAudioOnly)
                  : null,
              helperMaxLines: 5,
            ),
            items: [
              for (final choice in choices.entries)
                DropdownMenuItem(
                  value: choice.key,
                  child: Text(_text(context, choice.value)),
                ),
            ],
            onChanged: enabled
                ? (value) {
                    if (value != null) change(field, value);
                  }
                : null,
          ),
          if (field == 'lightbox') ...[
            const SizedBox(height: 12),
            _LetteringField(
              key: ValueKey(owner),
              value: lettering is String
                  ? _lettering(lettering)
                  : _defaultLettering,
              enabled: enabled,
              onChanged: (value) => change('lettering', value),
            ),
          ],
        ],
      ],
    );
  }
}

String _fitLettering(String text) {
  final result = StringBuffer();
  var remaining = 12;
  for (final character in text.characters) {
    remaining -= character.length == 1 && character.codeUnitAt(0) < 128 ? 1 : 2;
    if (remaining < 0) break;
    result.write(character);
  }
  return result.toString();
}

String _lettering(String text) {
  final fitted = _fitLettering(text.trim());
  return fitted.isEmpty ? _defaultLettering : fitted;
}

class _LetteringField extends StatefulWidget {
  const _LetteringField({
    super.key,
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final String value;
  final bool enabled;
  final ValueChanged<String> onChanged;

  @override
  State<_LetteringField> createState() => _LetteringFieldState();
}

class _LetteringFieldState extends State<_LetteringField> {
  late final _controller = TextEditingController(text: widget.value);
  late final _focus = FocusNode()..addListener(_syncAfterEditing);

  void _syncAfterEditing() {
    if (!_focus.hasFocus && widget.enabled) {
      final value = _lettering(_controller.text);
      if (value != widget.value) widget.onChanged(value);
      if (value != _controller.text) _controller.text = value;
    }
  }

  @override
  void didUpdateWidget(covariant _LetteringField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_focus.hasFocus && oldWidget.value != widget.value) {
      _controller.text = widget.value;
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => StarBridgeFieldFrame(
    focusNode: _focus,
    enabled: widget.enabled,
    builder: (_, focus) => TextField(
      key: const Key('overlay-nightfall-lettering'),
      controller: _controller,
      contextMenuBuilder: starBridgeTextContextMenu,
      focusNode: focus,
      enabled: widget.enabled,
      decoration: InputDecoration(
        labelText: _text(context, ('自定义字', '自訂文字', 'Custom text')),
        helperText: _text(context, (
          '最多 6 个汉字或 12 个英文字母',
          '最多 6 個漢字或 12 個英文字母',
          'Up to 6 Chinese characters or 12 English letters',
        )),
      ),
      inputFormatters: [
        TextInputFormatter.withFunction((oldValue, newValue) {
          if (!newValue.composing.isCollapsed) return newValue;
          final text = _fitLettering(newValue.text);
          return text == newValue.text
              ? newValue
              : TextEditingValue(
                  text: text,
                  selection: TextSelection.collapsed(offset: text.length),
                );
        }),
      ],
      onChanged: (value) {
        if (_controller.value.composing.isCollapsed) {
          widget.onChanged(_lettering(value));
        }
      },
    ),
  );
}
