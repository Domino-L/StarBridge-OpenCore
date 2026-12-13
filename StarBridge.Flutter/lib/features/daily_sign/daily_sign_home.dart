import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../home/home_shelf_data.dart';
import 'daily_sign_controller.dart';
import 'daily_sign_dialogs.dart';
import 'daily_sign_tile.dart';

final class DailySignHome implements ValueListenable<HomeDailySign?> {
  DailySignHome(this.controller, {required this.openRoom});

  final DailySignController controller;
  final void Function(BuildContext, String) openRoom;
  BuildContext? _anchor;

  @override
  HomeDailySign? get value {
    if (!controller.visible) {
      _anchor = null;
      return null;
    }
    return (
      card: HomeShelfCard(
        id: 'daily-sign',
        builder: (context) {
          _anchor = context;
          return DailySignTile(controller, still: HomeShelfMotion.of(context));
        },
        onOpen: controller.phase == DailySignPhase.shown ? _open : null,
      ),
      drawn: controller.drawn,
    );
  }

  void _open() {
    final context = _anchor;
    if (context != null && context.mounted) {
      unawaited(showFullDailySign(context, controller, openRoom));
    }
  }

  @override
  void addListener(VoidCallback listener) => controller.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      controller.removeListener(listener);
}
