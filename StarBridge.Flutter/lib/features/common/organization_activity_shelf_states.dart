import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../../app/runtime/frame_governor.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'organization_activity_copy.dart';
import 'organization_activity_metrics.dart';
import 'organization_activity_page.dart' show ActivityAnnouncement;

/// One shelf while the activity read is pending: its label over breathing
/// bars. The breath matches the chat page's placeholder
/// (CommunityChatHoloSkeleton): one 1.4 s cycle, paused with reduced motion,
/// while a game runs or the window is not in front.
class ActivityShelfSkeleton extends StatefulWidget {
  const ActivityShelfSkeleton(this.title, {super.key});

  /// The shelf's copy key, e.g. `schedule` or `poll`.
  final String title;

  @override
  State<ActivityShelfSkeleton> createState() => _ShelfSkeletonState();
}

class _ShelfSkeletonState extends State<ActivityShelfSkeleton>
    with SingleTickerProviderStateMixin {
  late final _shine = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );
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
    final colors = context.tokens.colors;
    final s = ActivityMetrics.of(context);
    return Column(
      key: ValueKey('activity-shelf-skeleton-${widget.title}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          activityText(context, widget.title),
          style: TextStyle(
            fontSize: s(ActivityPx.shelfLabel),
            letterSpacing: s(ActivityPx.shelfTracking),
            color: colors.textPrimary,
          ),
        ),
        ExcludeSemantics(
          child: AnimatedBuilder(
            animation: _shine,
            builder: (context, _) {
              final glow = _shine.isAnimating
                  ? .05 + .04 * math.sin(_shine.value * 2 * math.pi)
                  : .06;
              final fill = colors.textPrimary.withValues(alpha: glow);
              Widget bar((double, double) width) => Container(
                width: s(width),
                height: s((10.0, 12.8)),
                margin: EdgeInsets.only(top: s((7.0, 9.0))),
                color: fill,
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [bar((220.0, 282.0)), bar((140.0, 179.0))],
              );
            },
          ),
        ),
      ],
    );
  }
}

/// One shelf after the activity read failed: its label, the real reason and,
/// when the read can succeed later, its own retry.
class ActivityShelfFailure extends StatelessWidget {
  const ActivityShelfFailure(
    this.title, {
    required this.reason,
    this.retry,
    this.retryDisabled = false,
    super.key,
  });

  /// The shelf's copy key, e.g. `schedule` or `poll`.
  final String title;
  final String reason;
  final VoidCallback? retry;
  final bool retryDisabled;

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    final s = ActivityMetrics.of(context);
    final retry = this.retry;
    return Column(
      key: ValueKey('activity-shelf-failure-$title'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          activityText(context, title),
          style: TextStyle(
            fontSize: s(ActivityPx.shelfLabel),
            letterSpacing: s(ActivityPx.shelfTracking),
            color: colors.textPrimary,
          ),
        ),
        const SizedBox(height: 5),
        Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              reason,
              style: TextStyle(
                fontSize: s(ActivityPx.small),
                color: colors.textSecondary,
              ),
            ),
            if (retryDisabled || retry != null)
              StarBridgeActionButton(
                controlKey: ValueKey('activity-retry-$title'),
                kind: StarBridgeActionKind.secondary,
                onActivate: retryDisabled || retry == null
                    ? null
                    : (_) => retry(),
                child: Text('${activityText(context, 'retry')} ›'),
              ),
          ],
        ),
      ],
    );
  }
}

/// The announcement shelf: who posted it and when, the title, and the start
/// of the body, so the row is not a lone title over empty glass (D501).
class ActivityAnnouncementShelf extends StatelessWidget {
  const ActivityAnnouncementShelf({required this.announcement, super.key});

  final ActivityAnnouncement announcement;

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    final s = ActivityMetrics.of(context);
    final small = TextStyle(
      fontSize: s(ActivityPx.small),
      color: colors.textSecondary,
    );
    final content = Column(
      key: const ValueKey('activity-shelf-announcement'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Only the shelf label is tracked; the attribution reads normally.
        Text.rich(
          TextSpan(
            text: activityText(context, 'announcement'),
            style: TextStyle(letterSpacing: s(ActivityPx.shelfTracking)),
            children: [
              if (announcement.attribution.isNotEmpty)
                TextSpan(
                  text: ' · ${announcement.attribution}',
                  style: TextStyle(
                    letterSpacing: 0,
                    color: colors.textSecondary,
                  ),
                ),
            ],
          ),
          style: TextStyle(
            fontSize: s(ActivityPx.shelfLabel),
            color: colors.textPrimary,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          announcement.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: s(ActivityPx.small) * 1.25,
            fontWeight: FontWeight.w700,
            color: colors.textPrimary,
          ),
        ),
        if (announcement.body.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              announcement.body,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: small,
            ),
          ),
      ],
    );
    return announcement.open == null
        ? content
        : InkWell(onTap: announcement.open, child: content);
  }
}
