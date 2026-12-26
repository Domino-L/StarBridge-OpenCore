import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../shared/visible_surface.dart';
import 'swift_leaderboard.dart';

const leaderboardPlaceEvent = 'achievements.leaderboardPlace';

/// One confirmed top-100 place, sent by the Host only while the game is not
/// running (in game the visor shows it instead).
final class LeaderboardPlace {
  const LeaderboardPlace(this.track, this.place, this.bestMs);
  final SwiftTrack track;
  final int place, bestMs;

  static LeaderboardPlace? tryParse(Map<String, Object?> json) {
    final track = SwiftTrack.values
        .where((track) => track.id == json['boardId'])
        .firstOrNull;
    final place = json['place'], ms = json['bestMs'];
    if (json['schemaVersion'] != 1 ||
        track == null ||
        place is! int ||
        place < 1 ||
        place > 100 ||
        !track.valid(ms)) {
      return null;
    }
    return LeaderboardPlace(track, place, ms as int);
  }
}

/// Shows each place once, at the top of the page, for [shownFor] of visible
/// time: a place that arrives while the window is hidden waits for it.
class LeaderboardPlaceNotice extends StatefulWidget {
  const LeaderboardPlaceNotice({required this.session, super.key});
  final BridgeClientSession? session;
  static const shownFor = Duration(seconds: 5);

  @override
  State<LeaderboardPlaceNotice> createState() => _LeaderboardPlaceNoticeState();
}

class _LeaderboardPlaceNoticeState extends State<LeaderboardPlaceNotice>
    with VisibleSurface {
  final _waiting = Queue<LeaderboardPlace>();
  StreamSubscription<Object?>? _events;
  LeaderboardPlace? _shown;
  int? _generation;
  Timer? _end;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(LeaderboardPlaceNotice oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.session, widget.session)) return;
    unawaited(_events?.cancel());
    _clear();
    _listen();
  }

  void _listen() => _events = widget.session?.events.listen((event) {
    if (event.name == 'account.changed' &&
        _generation != null &&
        event.sessionGeneration != _generation) {
      setState(_clear);
      return;
    }
    if (event.name != leaderboardPlaceEvent) return;
    final place = LeaderboardPlace.tryParse(event.payload);
    if (place == null ||
        event.sessionGeneration != widget.session?.activeGeneration) {
      return;
    }
    _generation = event.sessionGeneration;
    while (_waiting.length >= 5) {
      _waiting.removeFirst();
    }
    _waiting.add(place);
    _next();
  });

  void _clear() {
    _end?.cancel();
    _end = null;
    _waiting.clear();
    _shown = null;
    _generation = null;
  }

  void _next() {
    if (!mounted || !surfaceVisible || _shown != null || _waiting.isEmpty) {
      return;
    }
    setState(() => _shown = _waiting.removeFirst());
    _end = Timer(LeaderboardPlaceNotice.shownFor, _finish);
  }

  void _finish() {
    if (!mounted) return;
    setState(() => _shown = null);
    _next();
  }

  @override
  void surfaceVisibilityChanged(bool visible, bool initial) {
    if (!visible) return;
    // Called while dependencies are being resolved, so act after the frame.
    // Coming back to a still window draws nothing by itself: ask for the frame.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => _next())
      ..ensureVisualUpdate();
  }

  @override
  void dispose() {
    _end?.cancel();
    unawaited(_events?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final place = _shown;
    if (place == null) return const SizedBox.shrink();
    return IgnorePointer(
      child: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: LeaderboardPlaceCard(key: ObjectKey(place), place: place),
      ),
    );
  }
}

/// The in-game notice's own parts (heading, large rank, ticks, open corners
/// and the centre line) on the client's surface. The place shows only in the
/// colour: accent 11–100, gold 4–10, red top 3 (D1506/D1511).
class LeaderboardPlaceCard extends StatefulWidget {
  const LeaderboardPlaceCard({required this.place, super.key});
  final LeaderboardPlace place;

  @override
  State<LeaderboardPlaceCard> createState() => _LeaderboardPlaceCardState();
}

class _LeaderboardPlaceCardState extends State<LeaderboardPlaceCard>
    with SingleTickerProviderStateMixin {
  late final _enter = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) ||
        context.tokens.motion.surfaceEnter == Duration.zero) {
      _enter.value = 1;
    } else if (!_enter.isAnimating && _enter.value == 0) {
      _enter.forward();
    }
  }

  @override
  void dispose() {
    _enter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final colors = context.tokens.colors;
    final text = Theme.of(context).textTheme;
    final surface = context.tokens.surfaces.floating;
    final place = widget.place;
    final tone = place.place <= 3
        ? colors.danger
        : place.place <= 10
        ? colors.warning
        : colors.accent;
    final name = strings.text('achievements.${place.track.label}.name');
    final title = strings
        .text('leaderboard.placeTitle')
        .replaceAll('{name}', name);
    final parts = strings.text('leaderboard.rank').split('{rank}');
    final seconds = place.bestMs ~/ 1000;
    final time = strings
        .text('leaderboard.placeTime')
        .replaceAll('{minutes}', '${seconds ~/ 60}')
        .replaceAll('{seconds}', '${seconds % 60}');
    final small = text.titleMedium?.copyWith(
      fontSize: 20,
      height: 1,
      fontWeight: FontWeight.w600,
      color: colors.textSecondary,
    );
    return Semantics(
      key: const ValueKey('leaderboard-place-notice'),
      container: true,
      liveRegion: true,
      label:
          '$title ${strings.text('leaderboard.rank').replaceAll('{rank}', '${place.place}')} $time',
      excludeSemantics: true,
      child: FadeTransition(
        opacity: CurvedAnimation(
          parent: _enter,
          curve: const Interval(0, .35, curve: Curves.easeOut),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: surface.fill,
            border: Border.all(color: surface.border),
            boxShadow: kElevationToShadow[6],
          ),
          child: CustomPaint(
            foregroundPainter: _PlaceLines(tone, _enter),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(40, 14, 40, 18),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 440, maxWidth: 520),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: text.titleSmall?.copyWith(
                        color: tone,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _Ticks(tone, mirrored: true),
                        const SizedBox(width: 18),
                        Text.rich(
                          TextSpan(
                            style: small,
                            children: [
                              TextSpan(text: parts.first),
                              TextSpan(
                                text: '${place.place}',
                                style: TextStyle(
                                  fontSize: 52,
                                  fontWeight: FontWeight.w700,
                                  color: colors.textPrimary,
                                ),
                              ),
                              TextSpan(text: parts.last),
                            ],
                          ),
                        ),
                        const SizedBox(width: 18),
                        _Ticks(tone),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      time,
                      style: text.bodyMedium?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Ticks extends StatelessWidget {
  const _Ticks(this.color, {this.mirrored = false});
  final Color color;
  final bool mirrored;

  @override
  Widget build(BuildContext context) {
    final ticks = [
      for (var i = 0; i < 3; i++)
        Container(
          width: 1.5,
          height: 14,
          margin: const EdgeInsets.symmetric(horizontal: 2.75),
          color: color.withValues(alpha: .9 * (1 - i * .22)),
        ),
    ];
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: mirrored ? ticks.reversed.toList() : ticks,
    );
  }
}

class _PlaceLines extends CustomPainter {
  _PlaceLines(this.color, this.enter) : super(repaint: enter);
  final Color color;
  final Animation<double> enter;

  @override
  void paint(Canvas canvas, Size size) {
    final lit = Curves.easeOut.transform(
      const Interval(.3, .7).transform(enter.value),
    );
    final grow = Curves.easeOutCubic.transform(
      const Interval(0, .5).transform(enter.value),
    );
    Paint pen(double alpha, [double width = 1]) => Paint()
      ..color = color.withValues(alpha: alpha)
      ..strokeWidth = width;
    const inset = 8.0, arm = 12.0;
    final left = inset, right = size.width - inset;
    final top = inset, bottom = size.height - inset;
    final centre = size.width / 2;
    if (lit > 0) {
      final corner = pen(.7 * lit, 1.2);
      for (final (x, side) in [(left, 1.0), (right, -1.0)]) {
        canvas
          ..drawLine(Offset(x, top), Offset(x + side * arm, top), corner)
          ..drawLine(Offset(x, top), Offset(x, top + 8), corner)
          ..drawLine(Offset(x, bottom), Offset(x, bottom - 8), corner);
      }
      canvas.drawLine(
        Offset(centre - 14, top),
        Offset(centre + 14, top),
        pen(.85 * lit, 2),
      );
    }
    if (grow > 0) {
      final half = (right - left) / 2 * grow;
      canvas.drawLine(
        Offset(centre - half, bottom),
        Offset(centre + half, bottom),
        pen(.8, 1.4),
      );
    }
    // One light runs along the line, then everything is still.
    if (enter.value > 0 && enter.value < 1) {
      final x = left + (right - left) * enter.value;
      canvas.drawLine(
        Offset(math.max(left, x - 60), bottom),
        Offset(x, bottom),
        pen(1, 2.4),
      );
    }
  }

  @override
  bool shouldRepaint(_PlaceLines oldDelegate) => oldDelegate.color != color;
}
