import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../features/personal_profile/bridge_profile_auto_zone.dart';
import '../../features/personal_profile/personal_profile_module.dart';
import '../../features/personal_profile/profile_auto_zone.dart';
import '../preferences/device_preference_file.dart';
import 'app_composition.dart';

class ProfileAutoZoneHost extends StatefulWidget {
  const ProfileAutoZoneHost({
    required this.app,
    required this.child,
    super.key,
  });
  final AppComposition app;
  final Widget child;

  @override
  State<ProfileAutoZoneHost> createState() => _ProfileAutoZoneHostState();
}

class _ProfileAutoZoneHostState extends State<ProfileAutoZoneHost>
    with WidgetsBindingObserver {
  late final account = widget.app.account.projection;
  late final schedule =
      (widget.app.personalProfile as ProfileScheduleSource).scheduleState;
  late final ProfileAutoZone controller;
  int? _generation;

  @override
  void initState() {
    super.initState();
    final file = DevicePreferenceFile.source('ui-profile-auto-zone');
    final session = widget.app.firstUseSession;
    final bridge = session == null ? null : BridgeProfileAutoZone(session);
    controller = ProfileAutoZone(
      store: file == null || bridge == null ? null : DevicePreferenceFile(file),
      localZone: bridge?.localZone ?? () async => '',
      synchronize: bridge?.synchronize ?? (_, _, _) async => null,
    );
    account.addListener(_accountChanged);
    schedule.addListener(_scheduleChanged);
    _accountChanged();
    WidgetsBinding.instance.addObserver(this);
    unawaited(controller.initialize());
  }

  void _accountChanged() {
    final current = account.value;
    final generation = current.isSignedIn ? current.generation : null;
    if (generation == _generation) return;
    _generation = generation;
    controller.accountChanged(generation);
    if (generation != null) _scheduleChanged();
  }

  void _scheduleChanged() => controller.scheduleChanged(schedule.value);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(controller.refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    account.removeListener(_accountChanged);
    schedule.removeListener(_scheduleChanged);
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ProfileAutoZoneScope(notifier: controller, child: widget.child);
}
