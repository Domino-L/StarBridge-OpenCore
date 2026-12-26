import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import '../../design_system/components/starbridge_avatar.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../shared/embedded_avatar.dart';
import 'squad_leaderboard_panel.dart';
import 'swift_leaderboard.dart';
import '../settings/privacy_v2_scope.dart';
import '../settings/v2/settings_layout.dart';

String _failureKey(SwiftLeaderboardController c) => c.rateLimited
    ? 'rateLimited'
    : c.writeFailed
    ? 'saveFailed'
    : 'loadFailed';
String _s(BuildContext context, String key) =>
    AppStrings.of(context).text('leaderboard.$key');
String _name(BuildContext context, SwiftLeaderboardController c) =>
    AppStrings.of(context).text('achievements.${c.track.label}.name');
String swiftTime(BuildContext context, int ms) =>
    '${(ms ~/ 60000).toString().padLeft(2, "0")}:${(ms ~/ 1000 % 60).toString().padLeft(2, "0")}.${(ms % 1000).toString().padLeft(3, "0")}';
String _date(DateTime at) =>
    '${at.year}-${at.month.toString().padLeft(2, '0')}-${at.day.toString().padLeft(2, '0')}';
Widget _action(BuildContext context, String key, VoidCallback? run) =>
    StarBridgeActionButton(
      onActivate: run == null ? null : (_) => run(),
      child: Text(_s(context, key)),
    );

Future<void> askSwiftConsent(
  BuildContext context,
  SwiftLeaderboardController c, {
  bool explicit = false,
}) async {
  if (!explicit && !await c.claimPrompt()) return;
  if (!context.mounted) return;
  final epoch = c.epoch;
  StarBridgeDialogRoute<void>? route;
  void guard() {
    if (c.epoch != epoch || c.supported == false) {
      retireStarBridgeDialog(route, includeClosing: true);
    }
  }

  c.addListener(guard);
  try {
    await showStarBridgeDialog<void>(
      context,
      barrierDismissible: false,
      onRouteCreated: (value) => route = value,
      builder: (context) => ListenableBuilder(
        listenable: c,
        builder: (context, _) => AlertDialog(
          title: Text(_name(context, c)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_s(context, 'disclosure')),
                if (c.failed) Text(_s(context, _failureKey(c))),
              ],
            ),
          ),
          actions: [
            for (final optIn in [true, false])
              _action(
                context,
                optIn ? 'join' : 'later',
                c.busy
                    ? null
                    : () async {
                        final ok = await c.choose(optIn);
                        if (ok && context.mounted && c.epoch == epoch) {
                          dismissStarBridgeDialog(context);
                        }
                      },
              ),
          ],
        ),
      ),
    );
  } finally {
    c.removeListener(guard);
  }
}

class SwiftLeaderboardEntry extends StatelessWidget {
  const SwiftLeaderboardEntry({
    required this.controller,
    this.track,
    super.key,
  });
  final SwiftLeaderboardController? controller;
  final SwiftTrack? track;

  Future<void> _open(
    BuildContext context,
    SwiftLeaderboardController root,
  ) async {
    final epoch = root.epoch;
    StarBridgeDialogRoute<void>? route;
    void guard() {
      if (root.epoch != epoch) {
        retireStarBridgeDialog(route, includeClosing: true);
      }
    }

    root.addListener(guard);
    try {
      await showStarBridgeDialog<void>(
        context,
        onRouteCreated: (value) => route = value,
        builder: (_) =>
            SwiftLeaderboardPage(controller: root, initialTrack: track),
      );
    } finally {
      root.removeListener(guard);
    }
  }

  @override
  Widget build(BuildContext context) {
    final root = controller;
    final target = root?.tracks.where((c) => c.track == track).firstOrNull;
    final enabled = root != null && (track == null || target != null);
    final colors = context.tokens.colors;
    final color = enabled ? colors.accent : colors.textSecondary;
    final button = StarBridgeActionButton(
      onActivate: enabled ? (_) => _open(context, root) : null,
      nativeStyle: OutlinedButton.styleFrom(
        side: BorderSide(color: color.withValues(alpha: .65)),
        foregroundColor: color,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const StarBridgeIcon(StarBridgeIconSemantic.achievement, size: 20),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              _s(context, track == null ? 'open' : 'trackRanking'),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(width: 12),
          const StarBridgeIcon(StarBridgeIconSemantic.forward, size: 18),
        ],
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: track == null
          ? CrossAxisAlignment.stretch
          : CrossAxisAlignment.start,
      children: [
        if (track != null) const SizedBox(height: 12),
        button,
        if (target != null) _DetailBest(target, key: ObjectKey(target)),
        if (!enabled)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              _s(context, 'noConnection'),
              style: TextStyle(color: colors.textSecondary, fontSize: 12),
            ),
          ),
        if (track == null) const Divider(height: 32),
      ],
    );
  }
}

String _best(BuildContext context, int? ms) => _s(
  context,
  'myBest',
).replaceAll('{time}', ms == null ? '—' : swiftTime(context, ms));

int? _publicRank(SwiftLeaderboardController c) =>
    c.consent?.optedIn == true && c.board?.optedIn == true
    ? c.board?.rank
    : null;

class _DetailBest extends StatefulWidget {
  const _DetailBest(this.controller, {super.key});
  final SwiftLeaderboardController controller;

  @override
  State<_DetailBest> createState() => _DetailBestState();
}

class _DetailBestState extends State<_DetailBest> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(widget.controller.loadDetail());
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        if (c.supported != true || c.board == null && c.bestMs == null) {
          return const SizedBox.shrink();
        }
        final rank = _publicRank(c);
        return Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Wrap(
            spacing: 12,
            children: [
              Text(_best(context, c.bestMs)),
              if (rank != null)
                Text(
                  _s(context, 'rank').replaceAll('{rank}', '$rank'),
                  style: TextStyle(color: context.tokens.colors.accent),
                ),
            ],
          ),
        );
      },
    );
  }
}

class SwiftLeaderboardPage extends StatefulWidget {
  const SwiftLeaderboardPage({
    required this.controller,
    this.initialTrack,
    super.key,
  });
  final SwiftTrack? initialTrack;
  final SwiftLeaderboardController controller;
  @override
  State<SwiftLeaderboardPage> createState() => _SwiftLeaderboardPageState();
}

class _SwiftLeaderboardPageState extends State<SwiftLeaderboardPage>
    with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_read());
  }

  late final tracks = widget.controller.tracks;
  late var selected =
      tracks.where((c) => c.track == widget.initialTrack).firstOrNull ??
      widget.controller;
  final _activeCard = GlobalKey();

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final c in tracks) {
      c.closePage();
    }
    super.dispose();
  }

  Future<void> _read() async {
    await Future.wait([for (final c in tracks) c.load(includeBoard: true)]);
  }

  @override
  void initState() {
    super.initState();
    for (final c in tracks) {
      c.openPage();
    }
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_read());
      if (_activeCard.currentContext case final card?) {
        Scrollable.ensureVisible(card, alignment: .5);
      }
    });
  }

  Widget _card(BuildContext context, SwiftLeaderboardController c) {
    final active = selected == c;
    final colors = context.tokens.colors;
    return StarBridgeActionButton(
      onActivate: (_) => setState(() => selected = c),
      kind: active
          ? StarBridgeActionKind.primary
          : StarBridgeActionKind.secondary,
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          Image.asset(
            'assets/achievements/contract-${c.track.id}-earned-192.webp',
            width: 56,
            height: 56,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _name(context, c),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                Text(
                  _s(context, 'me'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: active ? null : colors.textSecondary,
                  ),
                ),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    c.supported == false
                        ? _s(context, 'unavailable')
                        : c.bestMs == null
                        ? '—'
                        : swiftTime(context, c.bestMs!),
                    style: const TextStyle(
                      fontSize: 20,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _line(BuildContext context, SwiftEntry? e) {
    final tokens = context.tokens;
    final own = e != null && e.rank == _publicRank(selected);
    final fallback = StarBridgeAvatar(size: 32, initial: e?.handle);
    Widget cell(String value, {bool right = false}) => Text(
      value,
      textAlign: right ? TextAlign.right : TextAlign.left,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: own
            ? tokens.colors.accent
            : e == null
            ? tokens.colors.textSecondary
            : null,
        fontWeight: own ? FontWeight.bold : FontWeight.w500,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    return Container(
      key: e == null ? null : ValueKey('swift-rank-${e.rank}'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: own
            ? tokens.colors.accentSoft
            : e == null
            ? tokens.surfaces.raised.fill
            : null,
        border: Border(bottom: BorderSide(color: tokens.surfaces.panel.border)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 64,
            child: cell(e == null ? _s(context, 'place') : '${e.rank}'),
          ),
          Expanded(
            child: e == null
                ? cell(_s(context, 'handle'))
                : Row(
                    children: [
                      if (e.avatar == null)
                        fallback
                      else
                        StarBridgeAvatar(
                          size: 32,
                          // The avatar frame cover-fits its picture, which passes
                          // unbounded constraints; give the inline image a size.
                          image: SizedBox.square(
                            dimension: 32,
                            child: EmbeddedAvatar(
                              source: e.avatar,
                              fallback: fallback,
                            ),
                          ),
                        ),
                      const SizedBox(width: 10),
                      Expanded(child: cell(e.handle)),
                    ],
                  ),
          ),
          SizedBox(
            width: 104,
            child: cell(
              e == null ? _s(context, 'elapsed') : swiftTime(context, e.bestMs),
              right: true,
            ),
          ),
          SizedBox(
            width: 128,
            child: cell(
              e == null ? _s(context, 'date') : _date(e.achievedOn),
              right: true,
            ),
          ),
        ],
      ),
    );
  }

  Widget _table(BuildContext context) {
    final c = selected, b = c.board;
    final joined = c.consent?.optedIn == true;
    final rank = _publicRank(c);
    final status = c.supported == false
        ? 'unavailable'
        : c.failed
        ? _failureKey(c)
        : b == null
        ? 'loading'
        : b.entries.isEmpty
        ? 'empty'
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: status != null
              ? Center(
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        Text(_s(context, status)),
                        if (c.failed)
                          _action(
                            context,
                            'retry',
                            c.busy ? null : () => c.load(includeBoard: true),
                          ),
                      ],
                    ),
                  ),
                )
              : LayoutBuilder(
                  builder: (context, box) {
                    final width = box.maxWidth.clamp(510.0, double.infinity);
                    return SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SizedBox(
                        width: width,
                        height: box.maxHeight,
                        child: MediaQuery.withClampedTextScaling(
                          maxScaleFactor: 1.25,
                          child: Column(
                            children: [
                              _line(context, null),
                              Expanded(
                                child: ListView.builder(
                                  key: ValueKey(c.track),
                                  primary: false,
                                  itemCount: b!.entries.length,
                                  itemBuilder: (context, i) =>
                                      _line(context, b.entries[i]),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
        const Divider(height: 20),
        if (c.supported == true)
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Text(
                _s(context, 'myRank'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Text(
                !joined
                    ? _s(context, 'notJoined')
                    : rank == null
                    ? _s(context, 'unranked')
                    : _s(context, 'rank').replaceAll('{rank}', '$rank'),
              ),
              if (b != null || c.bestMs != null) Text(_best(context, c.bestMs)),
              _action(
                context,
                joined ? 'withdraw' : 'join',
                c.busy
                    ? null
                    : () async {
                        if (joined) {
                          await c.choose(false);
                        } else {
                          await askSwiftConsent(context, c, explicit: true);
                        }
                      },
              ),
            ],
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Dialog(
    insetPadding: const EdgeInsets.all(12),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 1160, maxHeight: 820),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: ListenableBuilder(
          listenable: widget.controller.changes,
          builder: (context, _) => Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _s(context, 'title'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  _action(
                    context,
                    'close',
                    () => dismissStarBridgeDialog(context),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) {
                    final wide = box.maxWidth >= 830;
                    final cards = SingleChildScrollView(
                      scrollDirection: wide ? Axis.vertical : Axis.horizontal,
                      child: Flex(
                        direction: wide ? Axis.vertical : Axis.horizontal,
                        mainAxisSize: MainAxisSize.min,
                        spacing: 12,
                        children: [
                          for (final c in tracks)
                            SizedBox(
                              key: c.track == widget.initialTrack
                                  ? _activeCard
                                  : null,
                              width: wide
                                  ? 290
                                  : box.maxWidth.clamp(200.0, 255.0),
                              child: _card(context, c),
                            ),
                        ],
                      ),
                    );
                    return Flex(
                      direction: wide ? Axis.horizontal : Axis.vertical,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 16,
                      children: [
                        if (wide)
                          cards
                        else
                          SizedBox(
                            height: 150,
                            child: MediaQuery.withClampedTextScaling(
                              maxScaleFactor: 1.2,
                              child: cards,
                            ),
                          ),
                        Expanded(
                          child: LeaderboardPanel(
                            controller: selected,
                            solo: _table(context),
                            formatTime: (ms) => swiftTime(context, ms),
                            join: () => askSwiftConsent(
                              context,
                              selected,
                              explicit: true,
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class SwiftLeaderboardSetting extends StatefulWidget {
  const SwiftLeaderboardSetting({required this.controller, super.key});
  final SwiftLeaderboardController controller;
  @override
  State<SwiftLeaderboardSetting> createState() =>
      _SwiftLeaderboardSettingState();
}

class _SwiftLeaderboardSettingState extends State<SwiftLeaderboardSetting> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        for (final c in widget.controller.tracks) {
          unawaited(c.load());
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final c in widget.controller.tracks)
        ListenableBuilder(
          listenable: c,
          builder: (context, _) => _setting(context, c),
        ),
    ],
  );

  Widget _setting(BuildContext context, SwiftLeaderboardController c) {
    final queue = PrivacyV2Scope.of(context);
    if (queue != null) {
      final strings = AppStrings.of(context);
      final id = c.track == SwiftTrack.tsg
          ? 'privacy-leaderboard'
          : 'privacy-leaderboard-${c.track.id}';
      final pending = queue.pending(id);
      return SettingsRow(
        id: id,
        title: _name(context, c),
        hint: _s(context, c.supported == true ? 'disclosure' : 'unavailable'),
        trailing: StarBridgeSwitch(
          controlKey: Key(id),
          label: _name(context, c),
          value: queue.value(id, c.consent?.optedIn == true),
          onChanged: c.supported == true && (!c.busy || pending)
              ? (next) => queue.change(
                  field: id,
                  group: 'contact',
                  value: next,
                  confirmed: () => c.consent?.optedIn == true,
                  submit: c.choose,
                  failure: () => 'leaderboard.${_failureKey(c)}',
                )
              : null,
        ),
        below: pending
            ? Text(strings.text('privacy.local.saving'))
            : c.failed
            ? Text(_s(context, _failureKey(c)))
            : null,
      );
    }
    if (c.supported != true) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StarBridgeSwitch.tile(
            value: c.consent?.optedIn == true,
            label: _name(context, c),
            subtitle: _s(context, 'disclosure'),
            onChanged: c.busy
                ? null
                : (value) async {
                    if (value) {
                      await askSwiftConsent(context, c, explicit: true);
                    } else {
                      await c.choose(false);
                    }
                  },
          ),
          if (c.failed) Text(_s(context, _failureKey(c))),
        ],
      ),
    );
  }
}

/// Watches the shared account-scoped state without activating a destination.
class SwiftAwardPrompt extends StatefulWidget {
  const SwiftAwardPrompt({
    required this.controller,
    required this.child,
    super.key,
  });
  final SwiftLeaderboardController? controller;
  final Widget child;
  @override
  State<SwiftAwardPrompt> createState() => _SwiftAwardPromptState();
}

class _SwiftAwardPromptState extends State<SwiftAwardPrompt> {
  bool scheduled = false;
  @override
  void initState() {
    super.initState();
    widget.controller?.changes.addListener(_changed);
    _changed();
  }

  @override
  void didUpdateWidget(SwiftAwardPrompt oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.changes.removeListener(_changed);
      widget.controller?.changes.addListener(_changed);
      _changed();
    }
  }

  SwiftLeaderboardController? get pending => widget.controller?.tracks
      .where((c) => c.awardPending && !c.busy && !c.failed)
      .firstOrNull;
  void _changed() {
    if (!mounted || scheduled || pending == null) return;
    scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (mounted && pending != null) {
          await askSwiftConsent(context, pending!);
        }
      } finally {
        scheduled = false;
        _changed();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    widget.controller?.changes.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
