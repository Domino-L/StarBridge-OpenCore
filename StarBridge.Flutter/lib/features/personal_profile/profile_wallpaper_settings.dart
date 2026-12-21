import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_switch.dart';
import '../settings/v2/settings_layout.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_segmented_control.dart';
import 'profile_wallpaper_packs.dart';

class ProfileWallpaperSettings extends StatefulWidget {
  const ProfileWallpaperSettings({required this.port, super.key});
  final ProfileWallpaperPacks port;

  @override
  State<ProfileWallpaperSettings> createState() =>
      _ProfileWallpaperSettingsState();
}

class _ProfileWallpaperSettingsState extends State<ProfileWallpaperSettings> {
  WallpaperSettings? _settings;
  bool _busy = false, _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load([WallpaperPreferences? preferences]) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final settings = preferences == null
          ? await widget.port.settings()
          : await widget.port.saveSettings(preferences);
      if (mounted) setState(() => _settings = settings);
    } on Object {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Only lines this build has sites for are shown (user D793, 12-11,
  /// replacing the 11-28 "grey with a reason" rule: a line that can never be
  /// used here is not shown at all). Unknown lines (older Host) are all
  /// offered.
  bool _offered(String line) =>
      line == 'auto' || (_settings?.lines?.contains(line) ?? true);

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final settings = _settings?.saved;
    // A saved line that is no longer offered runs as automatic on the Host;
    // show that, without writing the saved choice back.
    final shown = settings == null
        ? 'auto'
        : _offered(settings.line)
        ? settings.line
        : 'auto';
    // A build without any download site has nothing to choose or download:
    // the whole wallpaper download group is not shown (D793).
    if (_settings?.lines?.isEmpty ?? false) return const SizedBox.shrink();
    final autoPack = strings.text('profile.wallpaper.autoPack');
    return SettingsGroup(
      title: strings.text('settings.v2.group.wallpaper'),
      rows: [
        SettingsRow(
          id: 'settings-wallpaper-line',
          title: strings.text('profile.wallpaper.route'),
          trailing: StarBridgeSegmentedControl<String>(
            controlKey: const Key('settings-wallpaper-line'),
            segments: [
              for (final line in const ['auto', 'hk', 'jp'])
                if (_offered(line))
                  StarBridgeSegment(
                    value: line,
                    label: strings.text('profile.wallpaper.$line'),
                  ),
            ],
            value: shown,
            onChanged: _busy || settings == null
                ? null
                : (line) => _load((
                    line: line,
                    autoDownloadUnlocked: settings.autoDownloadUnlocked,
                  )),
          ),
        ),
        SettingsRow(
          id: 'settings-wallpaper-auto-pack',
          title: autoPack,
          trailing: StarBridgeSwitch(
            key: const Key('settings-wallpaper-auto-pack'),
            label: autoPack,
            value: settings?.autoDownloadUnlocked ?? true,
            onChanged: _busy || settings == null
                ? null
                : (enabled) => _load((
                    line: settings.line,
                    autoDownloadUnlocked: enabled,
                  )),
          ),
          below: _failed
              ? Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    onPressed: () => _load(),
                    child: Text(
                      strings.text('profile.wallpaper.operationFailed'),
                    ),
                  ),
                )
              : null,
        ),
      ],
    );
  }
}
