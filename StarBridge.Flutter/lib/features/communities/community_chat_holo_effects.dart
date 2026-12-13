import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../../app/runtime/frame_governor.dart';
import '../../design_system/icons/standard_icon.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../common/organization_holo.dart';
import 'community_chat_controller.dart';
import 'community_chat_copy.dart';

/// Holo chat send/receive effects (user decision 2026-10-29, option one,
/// tuned): only the newest arrival plays, text is fully readable within
/// 0.2 s, nothing plays for history, catch-up batches or while the reader is
/// scrolled up, and reduced motion turns every effect off.
enum CommunityChatHoloArrivalKind { incoming, ownReveal }

const _arrivalLength = Duration(milliseconds: 1300);

/// Shared by every holo effect: the light edge colour, between the accent
/// and the primary text.
Color communityChatHoloLight(BuildContext context) => Color.lerp(
  context.tokens.colors.accent,
  context.tokens.colors.textPrimary,
  .55,
)!;

mixin CommunityChatHoloEffects<T extends StatefulWidget>
    on State<T>, TickerProvider {
  late final AnimationController holoArrival = AnimationController(
    vsync: this,
    duration: _arrivalLength,
  );
  Object? _arrivalId;
  CommunityChatHoloArrivalKind _arrivalKind =
      CommunityChatHoloArrivalKind.incoming;

  /// The first message that was unread when this visit's first read landed.
  String? holoUnreadRef;
  bool _unreadCaptured = false;
  bool holoLoadingOlder = false;
  Set<String> _localIds = const {};

  /// Request id → the sequence the send returned, for copies confirmed by
  /// sequence rather than by request id (as the controller reconciles).
  Map<String, int?> _localSequences = const {};

  /// The order of send attempts (a retry counts as a new one), per copy.
  final _attempts = Expando<int>();
  final _wasSending = Expando<bool>();
  int _attemptCount = 0;

  /// D543 (方向 A): your newest confirmed message keeps "✓ 已发送" (fading)
  /// and its 20 px slot until you send again, whatever arrives meanwhile.
  /// Set even while scrolled up or with reduced motion (then it stays still).
  String? holoSentRef;
  late final AnimationController holoSentFade = AnimationController(
    vsync: this,
    duration: _arrivalLength,
  );

  bool get _holoActive =>
      mounted &&
      OrganizationHolo.of(context) &&
      !resolveStarBridgeInteraction(context).reduceMotion;

  void holoReset(CommunityChatController model) {
    holoArrival.value = 0;
    _arrivalId = null;
    holoUnreadRef = null;
    _unreadCaptured = false;
    holoLoadingOlder = false;
    _localIds = _requestIds(model);
    _localSequences = _sequences(model);
    _noteAttempts(model);
    holoSentRef = null;
    holoSentFade.value = 0;
    holoCaptureUnread(model);
  }

  void holoCaptureUnread(CommunityChatController model) {
    if (_unreadCaptured || !model.hasLoaded || model.loading) return;
    _unreadCaptured = true;
    final unread = model.unreadCount, messages = model.messages;
    if (unread > 0 && unread <= messages.length && !model.hasNewer) {
      holoUnreadRef = messages[messages.length - unread].messageRef;
    }
  }

  /// Called after each model change with the newest sequence before it.
  void holoObserve(
    CommunityChatController model, {
    required int? previousLast,
    required bool following,
  }) {
    final settled = _unreadCaptured;
    holoCaptureUnread(model);
    _noteAttempts(model);
    final ids = _requestIds(model);
    // A copy going through (new or retried) carries the line; no receipt.
    if (model.localMessages.any(_going)) holoSentRef = null;
    final added = ids.difference(_localIds), gone = _localIds.difference(ids);
    final sequences = _localSequences;
    _localIds = ids;
    _localSequences = _sequences(model);
    final grewLocal = added.isNotEmpty;
    // A new local copy shows its own "发送中…"; the old receipt goes.
    if (grewLocal) holoSentRef = null;
    final confirmed = gone.isEmpty ? null : _matched(model, gone, sequences);
    // While a later message of yours is still going through, it keeps its
    // own "发送中…"; an earlier copy read back late gets no receipt.
    if (confirmed != null &&
        !model.localMessages.any(
          (local) => local.state == 'sending' || local.state == 'sent',
        )) {
      holoSentRef = confirmed;
      if (_holoActive) {
        holoSentFade.forward(from: 0);
      } else {
        holoSentFade.value = 0;
      }
    }
    // Nothing for the first read, history, or a reader scrolled up.
    if (!settled || !following) return;
    if (grewLocal) {
      _arrive(model.localMessages.last, CommunityChatHoloArrivalKind.ownReveal);
      return;
    }
    final newest = model.messages.lastOrNull;
    if (newest == null || previousLast == null) return;
    if (newest.sequence <= previousLast) return;
    // The local copy already played; its server copy does not play again.
    if (newest.messageRef == confirmed) return;
    _arrive(
      newest.messageRef,
      newest.isSelf
          ? CommunityChatHoloArrivalKind.ownReveal
          : CommunityChatHoloArrivalKind.incoming,
    );
  }

  void _noteAttempts(CommunityChatController model) {
    for (final local in model.localMessages) {
      final sending = local.state == 'sending';
      if (sending && _wasSending[local] != true || _attempts[local] == null) {
        _attempts[local] = ++_attemptCount;
      }
      _wasSending[local] = sending;
    }
  }

  /// D543: of your copies still going through, the latest send attempt (a
  /// retry counts) carries the "发送中…" / "已发送" line.
  CommunityLocalMessage? holoNewestGoing(CommunityChatController model) {
    CommunityLocalMessage? newest;
    for (final local in model.localMessages.where(_going)) {
      if (newest == null ||
          (_attempts[local] ?? 0) > (_attempts[newest] ?? 0)) {
        newest = local;
      }
    }
    return newest;
  }

  static bool _going(CommunityLocalMessage local) =>
      local.state == 'sending' || local.state == 'sent';

  static Set<String> _requestIds(CommunityChatController model) => {
    for (final local in model.localMessages) local.intent.requestId,
  };

  static Map<String, int?> _sequences(CommunityChatController model) => {
    for (final local in model.localMessages)
      local.intent.requestId: local.sequence,
  };

  /// The server copy that replaced a local one, matched as the controller
  /// reconciles (request id or returned sequence), never by position.
  static String? _matched(
    CommunityChatController model,
    Set<String> gone,
    Map<String, int?> sequences,
  ) {
    final returned = {for (final id in gone) ?sequences[id]};
    for (final message in model.messages.reversed) {
      if (message.isSelf &&
          (gone.contains(message.localRequestId) ||
              returned.contains(message.sequence))) {
        return message.messageRef;
      }
    }
    return null;
  }

  void _arrive(Object id, CommunityChatHoloArrivalKind kind) {
    if (!_holoActive) return;
    _arrivalId = id;
    _arrivalKind = kind;
    holoArrival.forward(from: 0);
  }

  /// Wraps the tile that is arriving now, and adds the receipt under your
  /// newest confirmed message; every other tile is returned as is.
  Widget holoTile(Object id, Widget tile) {
    final shown = id == holoSentRef && OrganizationHolo.of(context)
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              tile,
              CommunityChatSendNote(
                sent: true,
                animation: _holoActive ? holoSentFade : null,
              ),
            ],
          )
        : tile;
    return id == _arrivalId
        ? CommunityChatHoloArrival(
            animation: holoArrival,
            kind: _arrivalKind,
            child: shown,
          )
        : shown;
  }

  /// The signal line under the chat title, swept by an incoming message.
  Widget holoSignal() => SizedBox(
    height: 1,
    child: AnimatedBuilder(
      animation: holoArrival,
      builder: (context, _) {
        final ms = holoArrival.value * _arrivalLength.inMilliseconds;
        if (_arrivalKind != CommunityChatHoloArrivalKind.incoming ||
            !holoArrival.isAnimating ||
            ms > 500) {
          return const SizedBox.shrink();
        }
        return CustomPaint(
          painter: _SweepPainter(ms / 500, communityChatHoloLight(context)),
        );
      },
    ),
  );

  int holoNewCount(CommunityChatController model, int observedLatest) => model
      .messages
      .where((m) => !m.isSelf && m.sequence > observedLatest)
      .length;

  @override
  void dispose() {
    holoArrival.dispose();
    holoSentFade.dispose();
    super.dispose();
  }
}

class CommunityChatHoloArrival extends StatelessWidget {
  const CommunityChatHoloArrival({
    required this.animation,
    required this.kind,
    required this.child,
    super.key,
  });

  final Animation<double> animation;
  final CommunityChatHoloArrivalKind kind;
  final Widget child;

  @override
  Widget build(BuildContext context) => switch (kind) {
    CommunityChatHoloArrivalKind.incoming => _incoming(context),
    // D543 (方向 A): your own bubble rises 10 px and fades in (200 ms).
    CommunityChatHoloArrivalKind.ownReveal => AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) {
        final rise = _ease(
          animation.value * _arrivalLength.inMilliseconds / 200,
        );
        return Opacity(
          opacity: rise,
          child: Transform.translate(
            offset: Offset(0, 10 * (1 - rise)),
            child: child,
          ),
        );
      },
    ),
  };

  Widget _incoming(BuildContext context) {
    final light = communityChatHoloLight(context);
    final accent = context.tokens.colors.accent;
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) {
        final ms = animation.value * _arrivalLength.inMilliseconds;
        // The tree keeps its shape after the arrival; only painting stops.
        final reveal = _ease(ms / 200);
        return CustomPaint(
          foregroundPainter: _ArrivalPainter(
            ms: ms,
            reveal: reveal,
            light: light,
            accent: accent,
          ),
          child: ClipRect(clipper: _RevealClipper(reveal), child: child),
        );
      },
    );
  }
}

/// D543 (方向 A 清晰回执): the status line under your newest bubble, in
/// readable grey: "发送中…", then "✓ 已发送". With [animation] (the
/// confirmed arrival) it fades out after 0.9 s; the 20 px slot stays.
class CommunityChatSendNote extends StatelessWidget {
  const CommunityChatSendNote({required this.sent, this.animation, super.key});

  final bool sent;
  final Animation<double>? animation;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final style = Theme.of(context).textTheme.bodySmall
        ?.copyWith(fontSize: 11.5, color: tokens.colors.textSecondary);
    final label = communityChatText(
      context,
      sent ? 'localSent' : 'localSending',
    );
    Widget note = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (sent) ...[
          StandardIcon(
            StandardIconSemantic.checkCircle,
            size: 13,
            color: tokens.colors.success,
          ),
          const SizedBox(width: 4),
        ],
        Text(sent ? label : '$label…', style: style),
      ],
    );
    final fade = animation;
    if (fade != null) {
      note = AnimatedBuilder(
        animation: fade,
        child: note,
        builder: (context, child) => Opacity(
          opacity: _fade(fade.value * _arrivalLength.inMilliseconds, 900, 400),
          child: child,
        ),
      );
    }
    return SizedBox(
      key: const Key('community-chat-send-note'),
      height: 20,
      child: Align(
        alignment: Alignment.bottomRight,
        // Under the bubble: past the 36 px avatar and its 14 px gap.
        child: Padding(padding: const EdgeInsets.only(right: 50), child: note),
      ),
    );
  }
}

double _ease(double x) => 1 - math.pow(1 - x.clamp(0.0, 1.0), 3).toDouble();
double _fade(double ms, double start, double length) =>
    1 - ((ms - start) / length).clamp(0.0, 1.0);

class _RevealClipper extends CustomClipper<Rect> {
  const _RevealClipper(this.fraction);
  final double fraction;

  @override
  Rect getClip(Size size) => fraction >= 1
      ? Offset.zero & size
      : Rect.fromLTWH(0, 0, size.width, size.height * fraction);

  @override
  bool shouldReclip(_RevealClipper old) => old.fraction != fraction;
}

class _ArrivalPainter extends CustomPainter {
  _ArrivalPainter({
    required this.ms,
    required this.reveal,
    required this.light,
    required this.accent,
  });
  final double ms, reveal;
  final Color light, accent;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    _scanlines(canvas, rect, .6 * _fade(ms, 100, 300));
    if (reveal < 1) {
      final y = size.height * reveal;
      _edge(canvas, Offset(0, y), Offset(size.width, y));
    }
    final bar = _fade(ms, 200, 1000);
    if (bar > 0) {
      canvas.drawRect(
        Rect.fromLTWH(0, 6, 2, math.max(0, size.height - 12)),
        Paint()..color = accent.withValues(alpha: bar),
      );
    }
  }

  void _edge(Canvas canvas, Offset a, Offset b) {
    // The glow is a blurred pass; while a game runs (performance mode) only
    // the sharp line is drawn. Read at paint time: the arrival repaints every
    // frame while it runs.
    if (!lightVisuals().value) {
      canvas.drawLine(
        a,
        b,
        Paint()
          ..color = light.withValues(alpha: .6)
          ..strokeWidth = 4
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
      );
    }
    canvas.drawLine(
      a,
      b,
      Paint()
        ..color = light
        ..strokeWidth = 1.5,
    );
  }

  void _scanlines(Canvas canvas, Rect rect, double alpha) {
    if (alpha <= 0) return;
    final paint = Paint()..color = light.withValues(alpha: .22 * alpha);
    for (var y = rect.top; y < rect.bottom; y += 3) {
      canvas.drawRect(Rect.fromLTWH(rect.left, y, rect.width, 1), paint);
    }
  }

  @override
  bool shouldRepaint(_ArrivalPainter old) =>
      old.ms != ms || old.reveal != reveal;
}

class _SweepPainter extends CustomPainter {
  const _SweepPainter(this.progress, this.color);
  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width * .3;
    final left = progress * (size.width + width) - width;
    final rect = Rect.fromLTWH(left, 0, width, size.height);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          colors: [
            color.withValues(alpha: 0),
            color,
            color.withValues(alpha: 0),
          ],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_SweepPainter old) => old.progress != progress;
}

/// The faint static scanline texture behind holo messages. Off with
/// reduced motion, so the surface is plain.
class CommunityChatHoloAmbient extends StatelessWidget {
  const CommunityChatHoloAmbient({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!OrganizationHolo.of(context) ||
        resolveStarBridgeInteraction(context).reduceMotion) {
      return child;
    }
    return CustomPaint(
      painter: _TexturePainter(communityChatHoloLight(context)),
      child: child,
    );
  }
}

class _TexturePainter extends CustomPainter {
  const _TexturePainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color.withValues(alpha: .035);
    for (var y = 0.0; y < size.height; y += 4) {
      canvas.drawRect(Rect.fromLTWH(0, y, size.width, 1), paint);
    }
  }

  @override
  bool shouldRepaint(_TexturePainter old) => old.color != color;
}

/// "New messages below": drawn once at the first message that was unread
/// when the chat opened; the line draws out from the centre.
class CommunityChatUnreadBreak extends StatelessWidget {
  const CommunityChatUnreadBreak({super.key});

  @override
  Widget build(BuildContext context) {
    final accent = context.tokens.colors.accent;
    final reduce = resolveStarBridgeInteraction(context).reduceMotion;
    Widget line(Alignment from) => Expanded(
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: reduce ? 1 : 0, end: 1),
        duration: reduce ? Duration.zero : const Duration(milliseconds: 320),
        curve: Curves.easeOut,
        builder: (context, value, _) => Align(
          alignment: from,
          child: FractionallySizedBox(
            widthFactor: value,
            child: Container(height: 1, color: accent.withValues(alpha: .6)),
          ),
        ),
      ),
    );
    return Padding(
      key: const Key('community-chat-unread-break'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          line(Alignment.centerRight),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Text(
              communityChatText(context, 'unreadBelow'),
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(letterSpacing: 2, color: accent),
            ),
          ),
          line(Alignment.centerLeft),
        ],
      ),
    );
  }
}

/// First open without anything to show yet: quiet placeholder rows instead
/// of a blank list. A light passes over them unless motion is reduced.
class CommunityChatHoloSkeleton extends StatefulWidget {
  const CommunityChatHoloSkeleton({super.key});
  @override
  State<CommunityChatHoloSkeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<CommunityChatHoloSkeleton>
    with SingleTickerProviderStateMixin {
  late final _shine = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );
  // A placeholder that never gets data (offline) would loop forever; it
  // pauses while a game runs or the window is not in front.
  late final ValueListenable<bool> _motion = decorativeMotion();
  bool _reduced = false;

  @override
  void initState() {
    super.initState();
    _motion.addListener(_update);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = resolveStarBridgeInteraction(context).reduceMotion;
    _update();
  }

  void _update() {
    if (_reduced || !_motion.value) {
      _shine.stop();
    } else if (!_shine.isAnimating) {
      _shine.repeat();
    }
  }

  @override
  void dispose() {
    _motion.removeListener(_update);
    _shine.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = context.tokens.colors.textPrimary;
    const rows = [
      (320.0, 120.0, false),
      (260.0, 90.0, false),
      (380.0, 110.0, true),
      (220.0, 80.0, false),
      (300.0, 100.0, false),
    ];
    return AnimatedBuilder(
      key: const Key('community-chat-skeleton'),
      animation: _shine,
      builder: (context, _) {
        final glow = _shine.isAnimating
            ? .05 + .04 * math.sin(_shine.value * 2 * math.pi)
            : .06;
        final fill = base.withValues(alpha: glow);
        Widget bar(double width) => Container(
          width: width,
          height: 10,
          margin: const EdgeInsets.only(top: 6),
          color: fill,
        );
        return ExcludeSemantics(
          child: ListView(
            primary: false,
            children: [
              for (final (text, meta, self) in rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    textDirection: self ? TextDirection.rtl : null,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(width: 36, height: 36, color: fill),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Column(
                          crossAxisAlignment: self
                              ? CrossAxisAlignment.end
                              : CrossAxisAlignment.start,
                          children: [bar(meta), bar(text)],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Loading older messages: a thin line in place of the button, so the row
/// above the list never disappears and comes back.
class CommunityChatOlderProgress extends StatelessWidget {
  const CommunityChatOlderProgress({super.key});

  @override
  Widget build(BuildContext context) => Center(
    child: SizedBox(
      key: const Key('community-chat-older-progress'),
      width: 160,
      height: 36,
      child: Center(
        child: LinearProgressIndicator(
          minHeight: 2,
          value: resolveStarBridgeInteraction(context).reduceMotion ? .5 : null,
          color: context.tokens.colors.accent,
          backgroundColor: OrganizationHoloColors(context).hair,
        ),
      ),
    ),
  );
}
