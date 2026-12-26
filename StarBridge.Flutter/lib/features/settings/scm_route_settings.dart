import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_segmented_control.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../platform/bridge/bridge_client_session.dart';
import 'scm_route_port.dart';
import 'v2/settings_layout.dart';

String scmRouteCopy(BuildContext context, String key) {
  final locale = Localizations.localeOf(context);
  final value = _copy[key]!;
  return locale.languageCode == 'en'
      ? value.$3
      : locale.countryCode == 'TW' || locale.scriptCode == 'Hant'
      ? value.$2
      : value.$1;
}

const _copy = <String, (String, String, String)>{
  'panel': ('网络线路', '網路線路', 'Network route'),
  'panelHint': (
    '自动模式会检测可用线路，连续连接失败时尝试切换。',
    '自動模式會偵測可用線路，連續連線失敗時嘗試切換。',
    'Automatic mode checks available routes and tries switching after repeated connection failures.',
  ),
  'title': ('SCM 线路', 'SCM 線路', 'SCM route'),
  'description': (
    '连接 SCM 交易市场和主舰队时使用的线路。',
    '連接 SCM 交易市場和主艦隊時使用的線路。',
    'The route used to reach the SCM marketplace and the main fleet.',
  ),
  'autoDomestic': (
    '自动（国内）',
    '自動（國內）',
    'Automatic (Mainland China)',
  ),
  'autoOverseas': (
    '自动（海外）',
    '自動（海外）',
    'Automatic (Overseas)',
  ),
  'runtimeDomestic': (
    '海外线路连不上，已自动改用国内线路。',
    '海外線路連不上，已自動改用國內線路。',
    'The overseas route failed. Automatically switched to the mainland China route.',
  ),
  'runtimeOverseas': (
    '国内线路也连不上，已自动切回海外线路，下次启动会重新检测。',
    '國內線路也連不上，已自動切回海外線路，下次啟動會重新偵測。',
    'The mainland China route also failed. Switched back to the overseas route and will check again next time.',
  ),
  'auto': ('自动', '自動', 'Automatic'),
  'overseas': ('海外', '海外', 'Overseas'),
  'current': ('当前线路', '目前線路', 'Current route'),
  'domestic': ('国内线', '國內線', 'Mainland China route'),
  'overseasRoute': ('海外线', '海外線', 'Overseas route'),
  'domesticUnavailable': (
    '国内线暂时不可用，已自动换回海外线。',
    '國內線暫時無法使用，已自動換回海外線。',
    'The mainland China route is unavailable right now, so the overseas route is used.',
  ),
  'domesticLoginFailed': (
    '上次在国内线上登录没成功，这次先用海外线。',
    '上次在國內線上登入沒成功，這次先用海外線。',
    'Sign-in on the mainland China route failed last time, so the overseas route is used this time.',
  ),
  'userOverseas': (
    '你选了一直使用海外线。',
    '你選了一直使用海外線。',
    'You chose to always use the overseas route.',
  ),
  'restart': (
    '改动会在重启应用后生效。',
    '變更會在重新啟動應用程式後生效。',
    'The change takes effect after you restart the app.',
  ),
  'loading': ('正在读取当前线路…', '正在讀取目前線路…', 'Reading the current route…'),
  'failed': ('暂时读不到线路状态。', '暫時讀不到線路狀態。', 'Could not read the route status.'),
  'signInRequired': ('登录后可用', '登入後可用', 'Available after sign-in'),
  'saveFailed': ('没能保存，请再试一次。', '沒能儲存，請再試一次。', 'Could not save. Try again.'),
  'retry': ('重试', '重試', 'Retry'),
};

/// One row: the route choice, the route this run actually uses, and why.
/// Status only — no dialog, nothing hidden (user rule: don't hide settings).
class ScmRouteSettings extends StatefulWidget {
  const ScmRouteSettings({required this.port, super.key});
  final ScmRoutePort port;

  @override
  State<ScmRouteSettings> createState() => _ScmRouteSettingsState();
}

class _ScmRouteSettingsState extends State<ScmRouteSettings> {
  ScmRouteStatus? _status;
  bool _failed = false, _saving = false, _saveFailed = false;
  bool _detecting = false;
  ScmRouteRedetection? _detection;
  Object? _detectionError;
  bool _localMode = false;
  int _revision = 0;
  Timer? _checkingTimer;
  StreamSubscription<void>? _invalidationSubscription;

  StreamSubscription<void>? _presenceSubscription;

  Future<void> _refreshRoute() async {
    final before = _status;
    if (before == null || before.mode != ScmRouteMode.auto ||
        before.checking || _saving || _detecting) {
      return;
    }
    try {
      final next = await widget.port.read();
      if (!mounted || before != _status || _saving || _detecting) return;
      if (next.active != before.active || next.reason != before.reason) {
        setState(() {
          _status = next;
          _detection = null;
          _detectionError = null;
        });
      }
    } on Object {
      // A transient refresh failure leaves the last explicit read intact.
    }
  }

  void _listen() {
    if (widget.port case final BridgeScmRoute bridge) {
      _presenceSubscription = bridge.presenceChanges.listen((_) => _refreshRoute());
    }
    if (widget.port case final ScmRouteInvalidationPort port) {
      _invalidationSubscription = port.invalidations.listen((_) => _load());
    }
  }

  ScmRouteRedetectionPort? get _redetection => switch (widget.port) {
    final ScmRouteRedetectionPort port when port.supportsRedetection => port,
    _ => null,
  };

  @override
  void initState() {
    super.initState();
    _listen();
    _load();
  }

  @override
  void didUpdateWidget(covariant ScmRouteSettings oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.port != widget.port) {
      _invalidationSubscription?.cancel();
      _presenceSubscription?.cancel();
      _listen();
      _load();
    }
  }

  @override
  void dispose() {
    _revision++;
    _checkingTimer?.cancel();
    _invalidationSubscription?.cancel();
    _presenceSubscription?.cancel();
    super.dispose();
  }

  Future<void> _load() {
    _checkingTimer?.cancel();
    final revision = ++_revision;
    setState(() {
      _failed = false;
      _status = null;
      _detection = null;
      _detectionError = null;
      _saveFailed = false;
      _saving = false;
      _detecting = false;
    });
    return _readStatus(revision);
  }

  Future<void> _readStatus(int revision) async {
    try {
      final status = await widget.port.read();
      if (!mounted || revision != _revision) return;
      setState(() {
        _status = status;
        _localMode = false;
      });
      if (status.checking) {
        _checkingTimer = Timer(const Duration(seconds: 1), () {
          _checkingTimer = null;
          if (mounted && revision == _revision) {
            unawaited(_readStatus(revision));
          }
        });
      }
    } catch (error) {
      if (mounted && revision == _revision) {
        setState(() {
          _status = null;
          _localMode =
              error is BridgeClientException &&
              error.code == 'account.local_mode';
          _failed = !_localMode;
        });
      }
    }
  }

  Future<void> _save(ScmRouteMode mode) async {
    if (_localMode ||
        _status == null ||
        _saving ||
        _detecting ||
        _status?.mode == mode) {
      return;
    }
    final revision = _revision;
    setState(() {
      _saving = true;
      _saveFailed = false;
    });
    try {
      final status = await widget.port.save(mode);
      if (mounted && revision == _revision) {
        if (_status?.checking == true) {
          return await _load();
        }
        setState(() {
          _status = status;
          _detection = null;
          _detectionError = null;
        });
      }
    } catch (_) {
      if (mounted && revision == _revision) setState(() => _saveFailed = true);
    } finally {
      if (mounted && revision == _revision) setState(() => _saving = false);
    }
  }

  Future<void> _redetect(ScmRouteRedetectionPort port) async {
    if (_localMode || _status == null || _saving || _detecting) return;
    final revision = _revision;
    setState(() {
      _detecting = true;
      _detection = null;
      _detectionError = null;
      _saveFailed = false;
    });
    try {
      final result = await port.redetect();
      if (mounted && revision == _revision) {
        // A confirmed redetection supersedes any scheduled or in-flight read.
        _checkingTimer?.cancel();
        _revision++;
        setState(() {
          _detecting = false;
          _detection = result;
          _status = result.status;
        });
      }
    } catch (error) {
      if (mounted && revision == _revision) {
        setState(() => _detectionError = error);
      }
    } finally {
      if (mounted && revision == _revision) setState(() => _detecting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final theme = Theme.of(context);
    final status = _status;
    final redetection = _redetection;
    final strings = AppStrings.of(context);
    final control = StarBridgeSegmentedControl<ScmRouteMode>(
      controlKey: const Key('settings-scm-route-mode'),
      segments: [
        StarBridgeSegment(
          value: ScmRouteMode.auto,
          label: scmRouteCopy(context, 'auto'),
        ),
        if (redetection != null || status?.mode == ScmRouteMode.domestic)
          StarBridgeSegment(
            value: ScmRouteMode.domestic,
            label: strings.text('settings.scmRoute.domestic'),
          ),
        StarBridgeSegment(
          value: ScmRouteMode.overseas,
          label: scmRouteCopy(context, 'overseas'),
        ),
      ],
      value: status?.mode ?? ScmRouteMode.auto,
      onChanged: _localMode || status == null || _saving || _detecting
          ? null
          : _save,
    );
    final details = <Widget>[
      if (_localMode)
        const SizedBox.shrink()
      else if (status != null)
        _StatusLine(status: status)
      else if (_failed)
        Row(
          children: [
            Expanded(
              child: Text(
                scmRouteCopy(context, 'failed'),
                key: const Key('settings-scm-route-failed'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.colors.warning,
                ),
              ),
            ),
            StarBridgeActionButton(
              controlKey: const Key('settings-scm-route-retry'),
              onActivate: (_) => _load(),
              child: Text(scmRouteCopy(context, 'retry')),
            ),
          ],
        )
      else
        Text(
          scmRouteCopy(context, 'loading'),
          style: theme.textTheme.bodySmall,
        ),
      if ((status?.restartRequired ?? false) && _detection == null) ...[
        SizedBox(height: tokens.space.xxs),
        Text(
          scmRouteCopy(context, 'restart'),
          key: const Key('settings-scm-route-restart'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: tokens.colors.warning,
          ),
        ),
      ],
      if (redetection != null) ...[
        SizedBox(height: tokens.space.sm),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: StarBridgeActionButton(
            controlKey: const Key('settings-scm-route-redetect'),
            onActivate: _localMode || status == null || _saving || _detecting
                ? null
                : (_) => _redetect(redetection),
            child: Text(strings.text('settings.scmRoute.redetect')),
          ),
        ),
        ScmRouteDetectionFeedback(
          detecting: _detecting,
          result: _detection,
          error: _detectionError,
        ),
      ],
      if (_saveFailed) ...[
        SizedBox(height: tokens.space.xxs),
        Text(
          scmRouteCopy(context, 'saveFailed'),
          key: const Key('settings-scm-route-save-failed'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: tokens.colors.danger,
          ),
        ),
      ],
    ];
    // v2 row: title + one hint line, the mode control on the right; status,
    // restart, redetect and failures stay under it.
    return SettingsRow(
      key: const Key('settings-scm-route'),
      id: 'settings-scm-route-mode',
      title: scmRouteCopy(context, 'title'),
      hint: scmRouteCopy(
        context,
        _localMode ? 'signInRequired' : 'description',
      ),
      enabled: !_localMode,
      trailing: control,
      below: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: details,
      ),
    );
  }
}

class ScmRouteDetectionFeedback extends StatelessWidget {
  const ScmRouteDetectionFeedback({
    required this.detecting,
    required this.result,
    required this.error,
    super.key,
  });

  final bool detecting;
  final ScmRouteRedetection? result;
  final Object? error;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final detection = result;
    final messageKey = switch ((detecting, error, detection)) {
      (true, _, _) => 'settings.scmRoute.detecting',
      (_, BridgeClientException(code: 'account.operation_in_progress'), _) =>
        'settings.scmRoute.loginBusy',
      (_, Object(), _) => 'settings.scmRoute.redetectFailed',
      (
        _,
        _,
        ScmRouteRedetection(
          isDomestic: true,
          status: ScmRouteStatus(mode: ScmRouteMode.domestic),
        ),
      ) =>
        'settings.scmRoute.fixedDomestic',
      (
        _,
        _,
        ScmRouteRedetection(
          isDomestic: true,
          status: ScmRouteStatus(mode: ScmRouteMode.overseas),
        ),
      ) =>
        'settings.scmRoute.fixedOverseas',
      (_, _, ScmRouteRedetection(domesticPreflightFailed: true)) =>
        'settings.scmRoute.detectedDomesticUnavailable',
      (_, _, ScmRouteRedetection(isDomestic: true)) =>
        'settings.scmRoute.detectedDomestic',
      (_, _, ScmRouteRedetection(isDomestic: false)) =>
        'settings.scmRoute.detectedOverseas',
      // Overseas mode keeps the overseas route whatever the region (R2 P2).
      (
        _,
        _,
        ScmRouteRedetection(
          status: ScmRouteStatus(mode: ScmRouteMode.overseas),
        ),
      ) =>
        'settings.scmRoute.unknownOverseas',
      (_, _, ScmRouteRedetection()) => 'settings.scmRoute.detectedUnknown',
      _ => null,
    };
    if (messageKey == null) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(top: context.tokens.space.xxs),
      child: Semantics(
        liveRegion: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(strings.text(messageKey)),
            if (detection != null)
              Text(
                detection.status.restartRequired
                    ? scmRouteCopy(context, 'restart')
                    : strings.text('settings.scmRoute.noRestart'),
              ),
          ],
        ),
      ),
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.status});
  final ScmRouteStatus status;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final theme = Theme.of(context);
    final fellBack =
        status.reason is ScmRouteReason &&
        status.reason != ScmRouteReason.userOverseas;
    final active = scmRouteCopy(
      context,
      switch ((status.mode, status.active)) {
        (ScmRouteMode.auto, ScmRouteActive.domestic) => 'autoDomestic',
        (ScmRouteMode.auto, ScmRouteActive.overseas) => 'autoOverseas',
        (_, ScmRouteActive.domestic) => 'domestic',
        (_, ScmRouteActive.overseas) => 'overseasRoute',
      },
    );
    return Wrap(
      key: const Key('settings-scm-route-status'),
      spacing: tokens.space.sm,
      runSpacing: tokens.space.xxs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          scmRouteCopy(context, 'current'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: tokens.colors.textSecondary,
          ),
        ),
        if (status.checking)
          Text(
            AppStrings.of(context).text('settings.scmRoute.checking'),
            key: const Key('settings-scm-route-active'),
          )
        else Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: fellBack ? tokens.colors.warning : tokens.colors.success,
              ),
            ),
            SizedBox(width: tokens.space.xs),
            Text(
              active,
              key: const Key('settings-scm-route-active'),
              style: theme.textTheme.bodyMedium,
            ),
          ],
        ),
        if (status.reason case final ScmRouteReason reason when !status.checking)
          SizedBox(
            width: double.infinity,
            child: Text(
              reason == ScmRouteReason.forcedDomesticUnavailable
                  ? AppStrings.of(context)
                        .text('account.error.domesticRouteUnreachable')
                  : scmRouteCopy(context, reason.name),
              key: const Key('settings-scm-route-reason'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.colors.textSecondary,
              ),
            ),
          ),
      ],
    );
  }
}
