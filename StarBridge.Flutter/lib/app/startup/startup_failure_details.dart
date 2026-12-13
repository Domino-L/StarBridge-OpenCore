import 'dart:io';

import 'package:flutter/services.dart' show PlatformException;

import '../../platform/bridge/bridge_request_operation.dart';
import '../../platform/host/native_host_connector.dart';
import '../localization/startup_strings.dart';

final class StartupFailure {
  const StartupFailure(this.code, [this.systemCode]);

  factory StartupFailure.fromError(Object? error, String fallback) =>
      switch (error) {
        NativeHostConnectionException() => StartupFailure(error.code),
        BridgeClientException() => StartupFailure(error.code),
        PlatformException() => StartupFailure(error.code),
        ProcessException() => StartupFailure(fallback, error.errorCode),
        FileSystemException() => StartupFailure(
          fallback,
          error.osError?.errorCode,
        ),
        _ => StartupFailure(fallback),
      };

  final String code;
  final int? systemCode;
}

// Defense in depth for the allowlisted diagnostic fields.
String sanitizeStartupError(String text) {
  var safe = text.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ');
  safe = safe.replaceAll(
    RegExp(r'https?://[^ \t]+', caseSensitive: false),
    '<redacted>',
  );
  safe = safe.replaceAll(
    RegExp(
      r'''["']?(?:access[ _-]?token|refresh[ _-]?token|id[ _-]?token|token|bearer|authorization|api[ _-]?key|secret|password|cookie|set-cookie|session(?:[ _-]?id)?|account(?:[ _-]?id)?|owner[ _-]?id|scm[ _-]?(?:user(?:name)?|id)|user(?:name|[ _-]?id)|(?:organization|org)[ _-]?id|call[ _-]?sign|email|令牌|密钥|金鑰|账号|帳號|呼号|呼號|邮箱|郵箱)["']?\s*[:=]\s*.*''',
      caseSensitive: false,
    ),
    '<redacted>',
  );
  safe = safe.replaceAll(
    RegExp(r'\bBearer\s+\S+', caseSensitive: false),
    '<redacted>',
  );
  safe = safe.replaceAll(RegExp(r'''[A-Za-z]:[\\/][^"'<>|\r\n]+'''), '<path>');
  safe = safe.replaceAll(RegExp(r'''\\\\[^"'<>|\r\n]+'''), '<path>');
  safe = safe.replaceAll(
    RegExp(r'[A-Z0-9._%+\-]+@[A-Z0-9.\-]+\.[A-Z]{2,}', caseSensitive: false),
    '<redacted>',
  );
  safe = safe.replaceAll(RegExp(r'[^ \t<>"@]+@[^ \t<>"@]+'), '<redacted>');
  safe = safe.replaceAll(
    RegExp(r'\b(?:eyJ[\w-]*|[\w-]{8,})\.[\w-]+\.[\w-]+\b'),
    '<redacted>',
  );
  safe = safe.replaceAll(
    RegExp(
      r'\b[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\b',
      caseSensitive: false,
    ),
    '<redacted>',
  );
  safe = safe.replaceAll(RegExp(r'[A-Za-z0-9+/_=-]{24,}'), '<redacted>');
  safe = safe.replaceAllMapped(
    RegExp(r'(%USERPROFILE%|%LOCALAPPDATA%)[\\/][^%"<>|,;()]+'),
    (match) => '${match[1]}\\<redacted> ',
  );
  // A free-form error that still mentions an identity or authentication
  // field can embed an unlabeled value. Keep the separate error code.
  if (RegExp(
    r'\b(?:account|username|call[ -]?sign|organi[sz]ation|cookie|session[ -]?id|password|secret|token)\b|令牌|密钥|金鑰|账号|帳號|呼号|呼號|邮箱|郵箱',
    caseSensitive: false,
  ).hasMatch(safe)) {
    return '<redacted>';
  }
  return String.fromCharCodes(safe.runes.take(900));
}

/// `0.7.4` or `0.7.4+109`; anything else is dropped.
String? startupClientVersion(String? raw) {
  final value = raw?.trim();
  return value != null &&
          RegExp(r'^\d{1,4}(\.\d{1,6}){2,3}(\+\d{1,9})?$').hasMatch(value)
      ? value
      : null;
}

/// Only the numeric Windows version, e.g. `10.0.26200` from
/// `"Windows 11 Home" 10.0 (Build 26200)`; edition names and other text are dropped.
String? startupWindowsVersion(String raw) {
  // The whole string must be Dart's Windows format; a version-like piece
  // inside other text (a path, say) is not accepted.
  final match = RegExp(
    r'^\s*(?:"[A-Za-z0-9 .()-]{1,60}"\s+)?(\d{1,3})\.(\d{1,3})\s*\(Build (\d{1,6})\)\s*$',
  ).firstMatch(raw);
  return match == null ? null : '${match[1]}.${match[2]}.${match[3]}';
}

final class StartupFailureDetails {
  StartupFailureDetails({
    required this.language,
    required this.host,
    required this.failure,
    required this.totalSeconds,
    required this.failureSeconds,
    required this.automaticRetries,
    required this.manualRetries,
    String? clientVersion,
    String? systemVersion,
    DateTime? now,
  }) : clientVersion = startupClientVersion(clientVersion),
       systemVersion = startupWindowsVersion(
         systemVersion ?? Platform.operatingSystemVersion,
       ),
       _now = now ?? DateTime.now();

  final String language;
  final bool host;
  final StartupFailure? failure;
  final int totalSeconds, failureSeconds, automaticRetries, manualRetries;

  /// Allowlisted: digits only, never free text, so no path can come back.
  final String? clientVersion, systemVersion;
  final DateTime _now;

  Map<String, String> get _strings => switch (language) {
    'zh-Hans' => simplifiedStartupStrings,
    'zh-Hant' => traditionalStartupStrings,
    _ => englishStartupStrings,
  };

  String _text(String key) => _strings['startup.$key']!;
  (String, String) get _reason {
    final code = failure?.code;
    if (host) {
      return switch (code) {
        'host.executable_missing' => ('host.executable_missing', 'hostMissing'),
        'host.platform_unsupported' => (
          'host.platform_unsupported',
          'hostUnsupported',
        ),
        'host.pipe.connect_failed' => (
          'host.pipe.connect_failed',
          'hostConnection',
        ),
        'host.pipe.connect_timeout' => (
          'host.pipe.connect_timeout',
          'hostConnection',
        ),
        'host.pipe.disconnected' => (
          'host.pipe.disconnected',
          'hostConnection',
        ),
        'bridge.timeout' => ('bridge.timeout', 'hostConnection'),
        'bridge.disconnected' => ('bridge.disconnected', 'hostConnection'),
        'host.process_exited' => ('host.process_exited', 'hostExited'),
        _ => ('host.start_failed', 'hostStartFailed'),
      };
    }
    return switch (code) {
      'bridge.timeout' => ('bridge.timeout', 'settingsReadFailed'),
      'bridge.disconnected' => ('bridge.disconnected', 'settingsReadFailed'),
      'applicationPreferences.read_failed' => (
        'applicationPreferences.read_failed',
        'settingsReadFailed',
      ),
      _ => ('preferences.readFailed', 'settingsReadFailed'),
    };
  }

  String get body {
    final buffer = StringBuffer();
    final step = host ? 1 : 2;
    buffer.writeln(
      _text('details.stuck')
          .replaceFirst('{step}', '$step')
          .replaceFirst(
            '{action}',
            _text(host ? 'details.hostAction' : 'details.settingsAction'),
          ),
    );
    buffer.writeln();
    final labels = ['host', 'settings', 'accountLabel', 'details.home'];
    for (var i = 0; i < labels.length; i++) {
      final state = i + 1 < step
          ? 'done'
          : i + 1 == step
          ? 'failed'
          : 'waiting';
      buffer.writeln(
        '${i + 1}. ${_text(labels[i])} — ${_text('details.$state')}',
      );
    }
    buffer.writeln();
    final (code, reason) = _reason;
    final number = failure?.systemCode;
    buffer.writeln('${_text('details.code')} ${sanitizeStartupError(code)}');
    buffer.writeln('${_text('details.error')} ${_text('details.$reason')}');
    if (number != null) {
      buffer.writeln('${_text('details.systemCode')} $number');
    }
    buffer.writeln();
    buffer.writeln(
      _text('details.elapsed')
          .replaceFirst('{total}', '$totalSeconds')
          .replaceFirst('{failure}', '$failureSeconds'),
    );
    buffer.writeln(
      _text('details.retries')
          .replaceFirst('{automatic}', '$automaticRetries')
          .replaceFirst('{manual}', '$manualRetries'),
    );
    buffer.writeln();
    buffer.writeln(_text('details.suggestions'));
    for (final key in [
      'retry',
      host ? 'security' : 'disk',
      'restart',
      if (host) 'reinstall',
    ]) {
      buffer.writeln('• ${_text('details.$key')}');
    }
    return buffer.toString().trimRight();
  }

  String get diagnostics => [
    _text('details.safe'),
    '${_text('details.version')} ${clientVersion ?? '—'}',
    '${_text('details.windows')} ${systemVersion ?? '—'}',
    '${_text('details.language')} ${_text('details.languageName')}',
    '${_text('details.utc')} ${_now.toUtc().toIso8601String()}',
    '',
    body,
  ].join('\n');
}
