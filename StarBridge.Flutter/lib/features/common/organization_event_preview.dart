import 'package:flutter/material.dart';

import '../../design_system/styles/organization_activity_palette.dart';
import 'organization_activity_strings.dart';
import 'organization_activity_metrics.dart';
import 'organization_event_form_fields.dart';
import 'organization_event_view.dart';

class EventComposePreview extends StatelessWidget {
  const EventComposePreview({
    required this.title,
    required this.clock,
    required this.details,
    super.key,
  });

  final String title, clock, details;

  @override
  Widget build(BuildContext context) {
    final s = ActivityMetrics.of(context);
    final hint = eventFormHintStyle(context);
    return Container(
      decoration: BoxDecoration(
        color: OrganizationActivityPalette.fieldFill,
        border: Border.all(color: OrganizationActivityPalette.divider),
        borderRadius: BorderRadius.circular(
          s(ActivityPx.eventComposePreviewRadius),
        ),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: s(ActivityPx.eventComposePreviewPadX),
        vertical: s(ActivityPx.eventComposePreviewPadY),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: s(ActivityPx.eventComposePreviewGap),
        children: [
          Text(
            activityStringOf(context, 'activity.preview.label'),
            style: hint,
          ),
          Row(
            spacing: s(ActivityPx.eventComposeRowGap),
            children: [
              EventClock(
                clock,
                size: s(ActivityPx.eventPreviewClock),
                stroke: s(ActivityPx.eventPreviewStroke),
              ),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: title.isEmpty
                            ? activityStringOf(
                                context,
                                'activity.preview.title',
                              )
                            : title,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurface,
                          fontSize: s(ActivityPx.eventComposePreviewTitle),
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (details.isNotEmpty) TextSpan(text: '  $details'),
                    ],
                  ),
                  style: hint,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
