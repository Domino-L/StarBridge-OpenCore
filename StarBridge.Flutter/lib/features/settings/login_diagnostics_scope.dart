import 'package:flutter/widgets.dart';

/// Makes the existing application support owner available to every login entry.
class LoginDiagnosticsScope extends InheritedWidget {
  const LoginDiagnosticsScope({
    required this.readReport,
    required super.child,
    super.key,
  });

  final Future<String> Function() readReport;

  static Future<String> Function()? maybeReader(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<LoginDiagnosticsScope>()
      ?.readReport;

  @override
  bool updateShouldNotify(LoginDiagnosticsScope oldWidget) =>
      readReport != oldWidget.readReport;
}
