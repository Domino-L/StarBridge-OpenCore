import 'dart:ui';

import 'package:flutter/material.dart';

/// Fixed activity dimensions, from the existing client to the 2560-wide
/// logical size. The right-hand values are preview pixels × 1.28, rounded
/// as specified by the activity preview. Panel proportions use their own
/// geometry and do not go through these dimensions.
abstract final class ActivityPx {
  static const glassHighlight = (1.0, 1.28);
  static const eventClock = (236.0, 302.08);
  static const eventCompactClock = (150.0, 192.0);
  static const eventShelfClock = (112.0, 143.36);
  static const eventListDay = (54.0, 69.12);
  static const eventPreviewClock = (30.0, 38.4);
  static const eventClockStroke = (2.5, 3.2);
  static const eventShelfStroke = (2.0, 2.56);
  static const eventListStroke = (1.5, 1.92);
  static const eventPreviewStroke = (1.2, 1.536);
  static const eventStrike = (3.0, 3.84);
  static const eventInfo = (20.0, 25.6);
  static const eventMeta = (14.0, 17.92);
  static const eventShelfTitle = (23.0, 29.44);
  static const eventRosterGap = (56.0, 71.68);
  static const eventShelfStep = (16.0, 20.48);
  static const eventListGap = (22.0, 28.16);
  static const eventListRow = (76.0, 97.28);
  static const middleDeckStart = .62;
  static const middleDeckEnd = .48;
  static const allEventsReferenceWidth = 1786.0;
  static const allEventsReferenceHeight = 955.0;
  static const allEventsGlassTop = 56 / allEventsReferenceHeight;
  static const allEventsGlassStart = 720 / allEventsReferenceWidth;
  static const allEventsGlassEnd = 358 / allEventsReferenceWidth;
  static const allEventsHeadingY = 74 / allEventsReferenceHeight;
  static const allEventsListStart = 770 / allEventsReferenceWidth;
  static const allEventsListEnd = 1756 / allEventsReferenceWidth;
  static const allEventsCurrentInset = (70.0, 89.6);
  static const allEventsCurrentRuleInset = (40.0, 51.2);
  static const allEventsCurrentRuleTop = (30.0, 38.4);
  static const allEventsCurrentRowPadTop = (12.0, 15.36);
  static const allEventsCurrentStep = (100.0, 128.0);
  static const allEventsCurrentWidths = [
    (563.0, 720.64),
    (512.0, 655.36),
    (467.0, 597.76),
    (423.0, 541.44),
  ];
  static const allEventsCurrentMeta = (11.5, 14.72);
  static const allEventsCurrentTitle = (18.0, 23.04);
  static const allEventsTitleGap = (3.0, 3.84);
  static const allEventsStatusGap = (2.0, 2.56);
  static const allEventsSectionGap = (10.0, 12.8);
  static const allEventsTabsTop = (38.0, 48.64);
  static const allEventsTabsGap = (26.0, 33.28);
  static const allEventsTabsText = (14.0, 17.92);
  static const allEventsTabPadding = (6.0, 7.68);
  static const allEventsMonthLinkInset = (59.0, 75.52);
  static const allEventsTabUnderline = (2.0, 2.56);
  static const allEventsFirstMonthGap = (54.0, 69.12);
  static const allEventsMonthHeight = (34.0, 43.52);
  static const allEventsMonthGap = (10.0, 12.8);
  static const allEventsLabel = (12.5, 16.0);
  static const allEventsDetail = (12.0, 15.36);
  static const allEventsNumber = (19.0, 24.32);
  static const allEventsCount = (13.0, 16.64);
  static const allEventsListWidth = (986.0, 1262.08);
  static const allEventsTableMinWidth = (605.0, 774.4);
  static const allEventsDayColumn = (74.0, 94.72);
  static const allEventsTimeColumn = (120.0, 153.6);
  static const allEventsTitleColumn = (300.0, 384.0);
  static const allEventsChevronColumn = (60.0, 76.8);
  static const allEventsChevronInset = (14.0, 17.92);
  static const allEventsRowPadding = (8.0, 10.24);
  static const allEventsRule = (1.0, 1.28);
  static const allEventsTracking = (2.0, 2.56);
  static const allEventsHintTracking = (.5, .64);
  static const eventListTitle = (17.0, 21.76);
  static const panelHeading = (13.0, 16.5);
  static const headingInset = (14.0, 18.0);
  static const headingTop = (12.0, 15.5);
  static const stackedHeading = (38.0, 48.5);
  static const shelfLabel = (12.5, 16.0);
  static const shelfTracking = (2.0, 2.5);
  static const small = (12.0, 15.5);
  static const stageTitle = (44.0, 56.0);
  static const stageTitleGap = (0.0, 10.0);
  static const stageOption = [(30.0, 38.5), (26.0, 33.5), (22.0, 28.0)];
  static const stageNumber = [(104.0, 133.0), (84.0, 107.5), (64.0, 82.0)];
  static const stageBands = (570.0, 730.0);
  static const stageBandTop = (192.0, 320.0);
  static const stageHeadingTop = (108.0, 136.0);
  static const stageInset = (44.0, 89.5);
  static const stageCountStart = (330.0, 422.5);
  static const stageSelectedCountShift = (17.0, 22.0);
  static const stageExpandedNamesHeight = (160.0, 160.0);
  static const stageGap = (12.0, 15.5);
  static const stageRight = (18.0, 51.0);
  static const footerHeight = (62.0, 79.5);
  static const footerInset = (14.0, 18.0);
  static const footerItemInset = (10.0, 13.0);
  static const footerDividerInset = (23.0, 29.5);
  static const footerLabel = (11.0, 14.0);
  static const footerTracking = (3.0, 4.0);
  static const diagonalStroke = (1.5, 2.0);
  static const rule = (1.0, 1.5);
  static const buttonHeight = (34.0, 43.5);
  static const stageButtonHeight = (28.0, 43.5);
  static const buttonText = (12.0, 18.0);
  static const buttonInset = (14.0, 23.0);
  static const buttonCut = (8.0, 10.0);
  static const shelfPadY = (0.0, 25.5);
  static const shelfPadX = (0.0, 28.0);
  static const shelfOffset = (36.0, 46.0);
  static const shelfRight = (20.0, 25.5);
  static const shelfTitle = (20.0, 28.0);
  static const shelfTitleGap = (0.0, 5.0);
  static const gridTop = (8.0, 18.0);
  static const gridGap = (5.0, 13.0);
  static const gridPadY = (6.0, 15.5);
  static const gridPadBottom = (5.0, 15.5);
  static const gridPadX = (9.0, 18.0);
  static const gridOption = (14.0, 19.0);
  static const gridHalfNumber = (26.0, 43.5);
  static const gridFullNumber = (30.0, 66.5);
  static const gridNames = (11.0, 14.5);
  static const gridCountGap = (3.0, 7.5);
  static const gridNamesGap = (0.0, 2.5);
  static const gridRight = (8.0, 15.5);
  static const gridBottom = (4.0, 13.0);
  static const gridLead = (1.5, 2.0);
  static const selectionMark = (3.0, 4.0);
  static const selectedText = (11.0, 16.5);
  static const composeWidth = (808.0, 1100.0);
  static const composePadTop = (24.0, 28.0);
  static const composePadX = (24.0, 33.0);
  static const composePadBottom = (16.0, 23.0);
  static const composeRadius = (28.0, 15.5);
  static const composeTitle = (24.0, 28.0);
  static const composeSmall = (12.0, 16.0);
  static const composeLabel = (12.0, 16.5);
  static const composeLabelGap = (6.0, 9.0);
  static const fieldHeight = (40.0, 51.0);
  static const fieldText = (14.0, 18.5);
  static const fieldRadius = (4.0, 7.5);
  static const fieldPad = (12.0, 15.5);
  static const segmentPad = (0.0, 4.0);
  static const segmentGap = (0.0, 4.0);
  static const segmentInsetY = (4.0, 7.5);
  static const segmentInsetX = (8.0, 18.0);
  static const segmentText = (12.0, 17.5);
  static const segmentRadius = (0.0, 6.5);
  static const trackRadius = (0.0, 9.0);
  static const optionRowGap = (6.0, 10.0);
  static const removeWidth = (32.0, 36.0);
  static const removeText = (14.0, 20.5);
  static const previewPadY = (12.0, 13.0);
  static const previewPadX = (12.0, 18.0);
  static const previewTitle = (14.0, 19.0);
  static const previewRadius = (6.0, 10.0);
  static const composeBarMargin = (0.0, 20.5);
  static const composeBarPadding = (12.0, 15.5);
  static const eventComposeWidth = (900.0, 1152.0);
  static const eventComposeEditWidth = (940.0, 1203.2);
  static const eventComposePadTop = (20.0, 25.6);
  static const eventComposePadX = (26.0, 33.28);
  static const eventComposePadBottom = (16.0, 20.48);
  static const eventComposeRadius = (12.0, 15.36);
  static const eventComposeTitle = (22.0, 28.16);
  static const eventComposeSmall = (12.5, 16.0);
  static const eventComposeLabel = (13.0, 16.64);
  static const eventComposeLabelTop = (12.0, 15.36);
  static const eventComposeLabelGap = (6.0, 7.68);
  static const eventComposeFieldHeight = (38.0, 48.64);
  static const eventComposeFieldText = (14.5, 18.56);
  static const eventComposeFieldPad = (12.0, 15.36);
  static const eventComposeFieldRadius = (6.0, 7.68);
  static const eventComposeBorder = (1.0, 1.28);
  static const eventComposeActiveBorder = (1.5, 1.92);
  static const eventComposeNotesHeight = (58.0, 74.24);
  static const eventComposeNotesTop = (8.0, 10.24);
  static const eventComposeCounter = (12.0, 15.36);
  static const eventComposeDateWidth = (300.0, 384.0);
  static const eventComposeTimeWidth = (120.0, 153.6);
  static const eventComposeCapacityWidth = (80.0, 102.4);
  static const eventComposeRowGap = (10.0, 12.8);
  static const eventComposeGroupGap = (40.0, 51.2);
  static const eventComposeSegmentText = (13.5, 17.28);
  static const eventComposeSegmentPadY = (5.0, 6.4);
  static const eventComposeSegmentPadX = (13.0, 16.64);
  static const eventComposeSegmentInset = (3.0, 3.84);
  static const eventComposeSegmentRadius = (5.0, 6.4);
  static const eventComposeTrackRadius = (7.0, 8.96);
  static const eventComposePreviewPadY = (9.0, 11.52);
  static const eventComposePreviewPadX = (14.0, 17.92);
  static const eventComposePreviewTitle = (15.0, 19.2);
  static const eventComposePreviewRadius = (8.0, 10.24);
  static const eventComposePreviewGap = (4.0, 5.12);
  static const eventComposeBarMargin = (14.0, 17.92);
  static const eventComposeBarPad = (12.0, 15.36);
  static const eventComposeBarGap = (8.0, 10.24);
  static const eventComposeButtonHeight = (34.0, 43.52);
  static const eventComposeButtonText = (14.0, 17.92);
  static const eventComposeButtonPad = (18.0, 23.04);
}

class ActivityMetrics extends InheritedWidget {
  ActivityMetrics({required double width, required super.child, super.key})
    : sizing = forWidth(width);

  final double Function((double, double)) sizing;

  static double Function((double, double)) forWidth(double width) {
    // Widths below 1250 use the existing dimensions. The same progress
    // applies to every fixed dimension as the panel grows toward 1600.
    final scale = (width / 1600).clamp(1 / 1.28, 1.0);
    final progress = (scale - 1 / 1.28) / (1 - 1 / 1.28);
    return (value) => lerpDouble(value.$1, value.$2, progress)!;
  }

  static double Function((double, double)) of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ActivityMetrics>()?.sizing ??
      forWidth(MediaQuery.sizeOf(context).width);

  @override
  bool updateShouldNotify(ActivityMetrics oldWidget) =>
      sizing != oldWidget.sizing;
}

/// Button label style that keeps the theme family and its CJK fallback;
/// a bare TextStyle in ButtonStyle.textStyle drops both.
TextStyle activityButtonText(BuildContext context, double size) =>
    (Theme.of(context).textTheme.labelLarge ?? const TextStyle()).copyWith(
      fontSize: size,
      fontWeight: FontWeight.w600,
    );
