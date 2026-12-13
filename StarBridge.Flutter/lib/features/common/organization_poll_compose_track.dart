import 'package:flutter/material.dart';

import '../../design_system/styles/organization_activity_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../official_fleet/official_fleet_rally_compose.dart' show RallyChoice;
import 'organization_activity_metrics.dart';
import 'organization_holo.dart';

class PollComposeTrack<T> extends StatelessWidget {
  const PollComposeTrack({
    required this.s,
    required this.keyPrefix,
    required this.labelWidget,
    required this.options,
    required this.value,
    required this.changed,
    this.optionKeySuffix,
    this.detail,
    this.schedule = false,
    super.key,
  });

  final double Function((double, double)) s;
  final String keyPrefix;
  final Widget labelWidget;
  final Map<T, String> options;
  final T value;
  final ValueChanged<T>? changed;
  final String Function(T)? optionKeySuffix;
  final Widget? detail;
  final bool schedule;

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        labelWidget,
        if (schedule) SizedBox(height: s(ActivityPx.eventComposeLabelGap)),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: s(
            schedule ? ActivityPx.eventComposeRowGap : ActivityPx.small,
          ),
          runSpacing: s(
            schedule
                ? ActivityPx.eventComposeLabelGap
                : ActivityPx.composeLabelGap,
          ),
          children: [
            Container(
              key: ValueKey('poll-compose-track-$keyPrefix'),
              padding: EdgeInsets.all(
                s(
                  schedule
                      ? ActivityPx.eventComposeSegmentInset
                      : ActivityPx.segmentPad,
                ),
              ),
              decoration: BoxDecoration(
                color: OrganizationActivityPalette.fieldFill,
                borderRadius: BorderRadius.circular(
                  s(
                    schedule
                        ? ActivityPx.eventComposeTrackRadius
                        : ActivityPx.trackRadius,
                  ),
                ),
                border: Border.all(
                  color: OrganizationActivityPalette.dialogBorder,
                ),
              ),
              child: ExcludeFocus(
                excluding: changed == null,
                child: IgnorePointer(
                  ignoring: changed == null,
                  child: Opacity(
                    opacity: changed == null ? .5 : 1,
                    child: OrganizationHoloFace(
                      outsideSurface: true,
                      child: Wrap(
                        spacing: s(
                          schedule
                              ? ActivityPx.eventComposeSegmentInset
                              : ActivityPx.segmentGap,
                        ),
                        runSpacing: s(
                          schedule
                              ? ActivityPx.eventComposeSegmentInset
                              : ActivityPx.segmentGap,
                        ),
                        children: [
                          for (final (index, entry) in options.entries.indexed)
                            RallyChoice(
                              order: index.toDouble(),
                              controlKey: ValueKey(
                                'poll-compose-$keyPrefix-${optionKeySuffix?.call(entry.key) ?? entry.key}',
                              ),
                              label: entry.value,
                              selected: entry.key == value,
                              minHeight: 0,
                              labelStyle: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    fontSize: s(
                                      schedule
                                          ? ActivityPx.eventComposeSegmentText
                                          : ActivityPx.segmentText,
                                    ),
                                    color: entry.key == value
                                        ? Colors.white
                                        : colors.textSecondary,
                                  ),
                              nativeStyle:
                                  TextButton.styleFrom(
                                    minimumSize: Size.zero,
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    padding: EdgeInsets.symmetric(
                                      horizontal: s(
                                        schedule
                                            ? ActivityPx.eventComposeSegmentPadX
                                            : ActivityPx.segmentInsetX,
                                      ),
                                      vertical: s(
                                        schedule
                                            ? ActivityPx.eventComposeSegmentPadY
                                            : ActivityPx.segmentInsetY,
                                      ),
                                    ),
                                    backgroundColor: entry.key == value
                                        ? OrganizationActivityPalette
                                              .selectedTrack
                                        : Colors.transparent,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(
                                        s(
                                          schedule
                                              ? ActivityPx
                                                    .eventComposeSegmentRadius
                                              : ActivityPx.segmentRadius,
                                        ),
                                      ),
                                    ),
                                  ).copyWith(
                                    side: WidgetStateProperty.resolveWith(
                                      (states) =>
                                          states.contains(
                                                WidgetState.focused,
                                              ) ||
                                              entry.key == value
                                          ? BorderSide(color: colors.accent)
                                          : BorderSide.none,
                                    ),
                                  ),
                              onTap: () => changed?.call(entry.key),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            ?detail,
          ],
        ),
      ],
    );
  }
}
