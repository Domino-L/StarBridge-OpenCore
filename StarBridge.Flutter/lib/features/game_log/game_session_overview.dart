import 'package:flutter/material.dart';

import '../../design_system/components/starbridge_card_heading.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/surfaces/starbridge_surface.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../account/account_models.dart';
import '../settings/v2/settings_layout.dart';
import 'game_log_controller.dart';

class GameSessionOverview extends StatelessWidget {
  const GameSessionOverview({this.controller, this.grouped = false, super.key});

  final GameLogController? controller;

  /// Drawn as a settings group (title above the card, description below)
  /// instead of a stand-alone card with an icon heading.
  final bool grouped;

  @override
  Widget build(BuildContext context) {
    final source = controller;
    if (source == null) {
      return _GameSessionOverviewBody(
        value: const GameLogView(visible: true, error: 'unsupported'),
        grouped: grouped,
      );
    }
    return ValueListenableBuilder<GameLogView>(
      valueListenable: source,
      builder: (context, value, _) => _GameSessionOverviewBody(
        value: value,
        grouped: grouped,
        blockedMessage: switch (source.account.value.sessionState) {
          AccountSessionState.reauthorizationRequired => 'sessionSignIn',
          AccountSessionState.credentialTemporarilyUnavailable ||
          AccountSessionState.legacyUnavailable => 'sessionAccountUnavailable',
          _ => null,
        },
      ),
    );
  }
}

class _GameSessionOverviewBody extends StatelessWidget {
  const _GameSessionOverviewBody({
    required this.value,
    this.blockedMessage,
    this.grouped = false,
  });

  final GameLogView value;
  final String? blockedMessage;
  final bool grouped;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    final locale = Localizations.localeOf(context);
    String text(String key) => strings.text('gameLog.$key');

    if (blockedMessage case final message? when grouped) {
      return SettingsGroupCard(
        key: const Key('game-session-overview'),
        title: text('sessionTitle'),
        child: Text(text(message)),
      );
    }
    if (blockedMessage case final message?) {
      return StarBridgeSurface(
        key: const Key('game-session-overview'),
        role: SurfaceRole.status,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              text('sessionTitle'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            SizedBox(height: tokens.space.sm),
            Text(text(message)),
          ],
        ),
      );
    }

    final gameStatus = _gameStatus(text);
    final active = value.visible && value.state == 'identified';
    final needsAttention = value.error != null || value.match == 'mismatch';
    // Game closed and nothing wrong: one waiting line instead of a page of
    // "unknown" facts; the fact names stay visible so nothing looks missing.
    final idle =
        value.visible &&
        value.error == null &&
        const {'notRunning', 'stopped'}.contains(value.state);
    final statusColor = active
        ? tokens.colors.success
        : needsAttention
        ? tokens.colors.warning
        : tokens.colors.textSecondary;
    final version = _version(text);
    final identity = _identity(text);
    final server = _server(text);
    final serverArea = _serverArea(text);
    final location = _location(text, locale);
    final ship = _ship(text, locale);
    final facts = [
      _SessionFactData(
        keyName: 'state',
        label: text('sessionState'),
        value: gameStatus,
        color: statusColor,
      ),
      _SessionFactData(
        keyName: 'version',
        label: text('sessionVersion'),
        value: version,
        color: value.verifiedChannels.contains(value.channel)
            ? tokens.colors.stateAccent
            : tokens.colors.textSecondary,
      ),
      _SessionFactData(
        keyName: 'identity',
        label: text('sessionIdentity'),
        value: identity,
        color: value.match == 'match'
            ? tokens.colors.success
            : value.match == 'mismatch'
            ? tokens.colors.warning
            : tokens.colors.textSecondary,
      ),
      _SessionFactData(
        keyName: 'server',
        label: text('server'),
        value: server,
        color: value.serverState == 'connected'
            ? tokens.colors.success
            : tokens.colors.textSecondary,
      ),
      _SessionFactData(
        keyName: 'server-area',
        label: text('serverArea'),
        value: serverArea,
        color: value.serverState == 'connected' && value.serverShard != null
            ? tokens.colors.stateAccent
            : tokens.colors.textSecondary,
      ),
      _SessionFactData(
        keyName: 'location',
        label: text('location'),
        value: location,
        color: value.locationState == 'confirmed'
            ? tokens.colors.stateAccent
            : tokens.colors.textSecondary,
      ),
      _SessionFactData(
        keyName: 'ship',
        label: text('ship'),
        value: ship,
        color: value.shipState == 'confirmed'
            ? tokens.colors.stateAccent
            : tokens.colors.textSecondary,
      ),
    ];

    final Widget body = idle
        ? _SessionIdle(
            lead: facts.take(2).toList(),
            waiting: facts.skip(2).toList(),
            title: text('sessionIdleTitle'),
            body: text('sessionIdleBody'),
          )
        : LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 900
                  ? 3
                  : constraints.maxWidth >= 500
                  ? 2
                  : 1;
              final gap = tokens.space.md;
              final itemWidth =
                  (constraints.maxWidth - gap * (columns - 1)) / columns;
              return Wrap(
                spacing: gap,
                runSpacing: tokens.space.md,
                children: [
                  for (final fact in facts)
                    SizedBox(
                      width: itemWidth,
                      child: _SessionFact(fact: fact),
                    ),
                ],
              );
            },
          );
    if (grouped) {
      // The state is the first fact, so no badge in the group form.
      return SettingsGroupCard(
        key: const Key('game-session-overview'),
        title: text('sessionTitle'),
        footnote: text('sessionDescription'),
        child: body,
      );
    }
    return StarBridgeSurface(
      key: const Key('game-session-overview'),
      role: SurfaceRole.status,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StarBridgeCardHeading(
            semantic: StarBridgeIconSemantic.statusGame,
            title: text('sessionTitle'),
            subtitle: text('sessionDescription'),
            color: statusColor,
            trailing: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 160),
              child: _SessionStateBadge(value: gameStatus, color: statusColor),
            ),
          ),
          SizedBox(height: tokens.space.lg),
          body,
        ],
      ),
    );
  }

  String _gameStatus(String Function(String key) text) {
    if (!value.visible) return text('sessionLoading');
    if (value.error == 'ownerPending') return text('ownerPendingShort');
    if (value.error != null) return text('sessionUnavailable');
    return switch (value.state) {
      'identified' => text('sessionPlaying'),
      'notRunning' => text('sessionNotRunning'),
      'stopped' => text('sessionStopped'),
      'reading' || 'waiting' => text('sessionDetecting'),
      'notSelected' => text('sessionNotConfigured'),
      'unknown' => text('sessionDetecting'),
      _ => text('sessionNeedsAttention'),
    };
  }

  String _version(String Function(String key) text) {
    final known =
        value.path != null ||
        value.verifiedChannels.contains(value.channel) ||
        value.enabled && value.localIdentityConfirmed == true;
    if (!known) return text('versionUnknown');
    final label = const {'LIVE', 'PTU'}.contains(value.channel)
        ? text(value.channel)
        : value.channel;
    final state = value.verifiedChannels.contains(value.channel)
        ? text('versionConfirmed')
        : text('versionUnconfirmed');
    return '$label · $state';
  }

  String _identity(String Function(String key) text) {
    final handle = value.handle;
    if (handle == null || handle.trim().isEmpty) {
      return text('identityWaiting');
    }
    return switch (value.match) {
      'match' => '$handle · ${text('identityMatched')}',
      'mismatch' => '$handle · ${text('identityMismatch')}',
      _ => '$handle · ${text('identityWaiting')}',
    };
  }

  String _server(String Function(String key) text) =>
      switch (value.serverState) {
        'connected' when value.serverRegion != null => text(
          'region${value.serverRegion!}',
        ),
        'connected' => text('serverConnected'),
        'notConnected' => text('serverNotConnected'),
        _ => text('serverUnknown'),
      };

  String _serverArea(String Function(String key) text) =>
      switch (value.serverState) {
        'connected' when value.serverShard != null => value.serverShard!,
        'connected' => text('serverAreaUnknown'),
        'notConnected' => text('serverNotConnected'),
        _ => text('serverAreaUnknown'),
      };

  String _location(String Function(String key) text, Locale locale) {
    final name =
        value.locationDisplayName(locale.languageCode, locale.countryCode) ??
        text('locationUnknown');
    return switch (value.locationState) {
      'confirmed' => '$name · ${text('locationConfirmed')}',
      'likely' => '$name · ${text('locationLikely')}',
      'possible' => '$name · ${text('locationPossible')}',
      _ => text('locationUnknown'),
    };
  }

  String _ship(String Function(String key) text, Locale locale) {
    final name =
        value.shipDisplayName(locale.languageCode, locale.countryCode) ??
        text('shipUnknown');
    return switch (value.shipState) {
      'confirmed' => '$name · ${text('shipConfirmed')}',
      'likely' => '$name · ${text('shipLikely')}',
      'possible' => '$name · ${text('shipPossible')}',
      _ => text('shipUnknown'),
    };
  }
}

class _SessionStateBadge extends StatelessWidget {
  const _SessionStateBadge({required this.value, required this.color});

  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: tokens.space.sm,
        vertical: tokens.space.xs,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        border: Border.all(
          color: color.withValues(alpha: 0.45),
          width: tokens.stroke.hairline,
        ),
        borderRadius: tokens.shape.small,
      ),
      child: Text(
        value,
        maxLines: 1,
        overflow: TextOverflow.fade,
        softWrap: false,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(color: color),
      ),
    );
  }
}

class _SessionFactData {
  const _SessionFactData({
    required this.keyName,
    required this.label,
    required this.value,
    required this.color,
  });

  final String keyName;
  final String label;
  final String value;
  final Color color;
}

class _SessionFact extends StatelessWidget {
  const _SessionFact({required this.fact});

  final _SessionFactData fact;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Container(
      key: Key('game-session-${fact.keyName}'),
      constraints: const BoxConstraints(minHeight: 50),
      padding: EdgeInsetsDirectional.only(start: tokens.space.sm),
      decoration: BoxDecoration(
        border: BorderDirectional(
          start: BorderSide(
            color: fact.color.withValues(alpha: 0.72),
            width: tokens.stroke.regular,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            fact.label,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: tokens.colors.textSecondary),
          ),
          SizedBox(height: tokens.space.xxs),
          Text(
            fact.value,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: tokens.colors.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _SessionIdle extends StatelessWidget {
  const _SessionIdle({
    required this.lead,
    required this.waiting,
    required this.title,
    required this.body,
  });

  final List<_SessionFactData> lead;
  final List<_SessionFactData> waiting;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final theme = Theme.of(context).textTheme;
    final muted = tokens.colors.textSecondary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth >= 500 ? 2 : 1;
            final gap = tokens.space.md;
            final width =
                (constraints.maxWidth - gap * (columns - 1)) / columns;
            return Wrap(
              spacing: gap,
              runSpacing: tokens.space.md,
              children: [
                for (final fact in lead)
                  SizedBox(
                    width: width,
                    child: _SessionFact(fact: fact),
                  ),
              ],
            );
          },
        ),
        SizedBox(height: tokens.space.md),
        DecoratedBox(
          key: const Key('game-session-idle'),
          decoration: BoxDecoration(
            color: tokens.surfaces.ground.fill.withValues(alpha: 0.55),
            border: Border.all(
              color: tokens.surfaces.panel.border,
              width: tokens.stroke.hairline,
            ),
            borderRadius: tokens.shape.small,
          ),
          child: Padding(
            padding: EdgeInsets.all(tokens.space.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    StarBridgeIcon(
                      StarBridgeIconSemantic.statusGame,
                      size: tokens.icons.small,
                      color: muted,
                    ),
                    SizedBox(width: tokens.space.xs),
                    Expanded(
                      child: Text(
                        title,
                        style: theme.bodyMedium?.copyWith(
                          color: tokens.colors.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: tokens.space.xxs),
                Text(body, style: theme.bodySmall?.copyWith(color: muted)),
                SizedBox(height: tokens.space.sm),
                Wrap(
                  spacing: tokens.space.xs,
                  runSpacing: tokens.space.xxs,
                  children: [
                    for (final (i, fact) in waiting.indexed)
                      Text(
                        i == waiting.length - 1
                            ? fact.label
                            : '${fact.label}  ·',
                        key: Key('game-session-${fact.keyName}'),
                        style: theme.bodySmall?.copyWith(
                          color: tokens.colors.textSecondary,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
