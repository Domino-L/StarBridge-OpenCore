import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_segmented_control.dart';
import 'profile_wallpaper_packs.dart';

class ProfileWallpaperSettings extends StatefulWidget {
  const ProfileWallpaperSettings({required this.port, super.key});
  final ProfileWallpaperPacks port;

  @override
  State<ProfileWallpaperSettings> createState() => _ProfileWallpaperSettingsState();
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

  /// A line this build has no sites for is greyed out with a reason, not
  /// hidden (11-28). Unknown lines (older Host) are all offered.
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 16,
          children: [
            Text(strings.text('profile.wallpaper.route')),
            StarBridgeSegmentedControl<String>(
              controlKey: const Key('settings-wallpaper-line'),
              segments: [
                for (final line in const ['auto', 'hk', 'jp'])
                  StarBridgeSegment(
                    value: line,
                    label: strings.text('profile.wallpaper.$line'),
                    enabled: _offered(line),
                  ),
              ],
              value: shown,
              onChanged: _busy || settings == null
                  ? null
                  : (line) => _load((line: line, autoDownloadUnlocked: settings.autoDownloadUnlocked)),
            ),
          ],
        ),
        // A build without any download site says so, not "Japan retired" (review P3).
        if (_settings?.lines?.isEmpty ?? false)
          Text(
            strings.text('profile.wallpaper.noSites'),
            key: const Key('settings-wallpaper-no-sites'),
            style: Theme.of(context).textTheme.bodySmall,
          )
        else if (!_offered('jp'))
          Text(
            strings.text('profile.wallpaper.jpRetired'),
            key: const Key('settings-wallpaper-jp-retired'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        SwitchListTile(
          key: const Key('settings-wallpaper-auto-pack'),
          contentPadding: EdgeInsets.zero,
          title: Text(strings.text('profile.wallpaper.autoPack')),
          value: settings?.autoDownloadUnlocked ?? true,
          onChanged: _busy || settings == null
              ? null
              : (enabled) => _load((line: settings.line, autoDownloadUnlocked: enabled)),
        ),
        if (_failed)
          TextButton(
            onPressed: () => _load(),
            child: Text(strings.text('profile.wallpaper.operationFailed')),
          ),
      ],
    );
  }
}
