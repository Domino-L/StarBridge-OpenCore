import 'dart:io';

import 'package:flutter/widgets.dart';

import '../../design_system/interaction/starbridge_text_context_menu.dart';
import '../diagnostics/loading_diagnostics.dart';
import '../../shared/diagnostics/loading_metrics.dart';
import 'menu_overlay_surface_app.dart';

// No account/bootstrap, plugins or Host. Only the existing explicit diagnostic
// opt-in may write a bounded trace, just as for the other auxiliary engines.
void runMenuOverlaySurface({bool workspacePreview = false}) {
  LoadingDiagnostics.runAuxiliary(
    Platform.environment,
    LoadingAuxiliarySurface.menu,
    // The overlay keeps Flutter's own text menus this version (plan 3.5,
    // D112): pages it shares with the client opt out of the shared one.
    () => runApp(
      StarBridgeTextMenuScope(
        enabled: false,
        child: MenuOverlaySurfaceApp(workspacePreview: workspacePreview),
      ),
    ),
  );
}
