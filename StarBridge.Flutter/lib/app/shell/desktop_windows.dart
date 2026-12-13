import 'package:flutter/foundation.dart';

/// Detached desktop popups (friends, notifications) exist only on Windows.
bool get shellDesktopWindows =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
