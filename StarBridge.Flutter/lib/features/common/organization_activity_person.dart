import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_tooltip.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'organization_activity_source.dart';
import 'organization_activity_strings.dart';
import 'organization_activity_time.dart';
import 'organization_event.dart';
import 'user_avatar_menu.dart';

final _fleetSource = RegExp(r'^officialFleet:[1-9][0-9]*$');

InlineSpan localizedActivityPerson(
  BuildContext context,
  String key,
  String? name, {
  String? reference,
  String? sourceRef,
  required OrganizationActivitySource activitySource,
  required TextStyle style,
  String personArgument = 'author',
  Map<String, Object> args = const {},
}) {
  final locale = Localizations.maybeLocaleOf(context);
  if (name == null) {
    return TextSpan(
      text: activityString(locale, key, {
        ...args,
        personArgument: activityString(locale, 'activity.common.member'),
      }),
    );
  }
  final relay = activitySource == OrganizationActivitySource.relay;
  final nameStyle = DefaultTextStyle.of(context).style
      .merge(style)
      .copyWith(inherit: false);
  final Widget child;
  if (relay) {
    child = StarBridgeTooltip(
      message: AppStrings.of(context).text('profile.visitor.relayActivity'),
      // Keep the enclosing card from opening when the disabled name is pressed.
      child: GestureDetector(
        excludeFromSemantics: true,
        onTapDown: (_) {},
        child: Text(
          name,
          textScaler: TextScaler.noScaling,
          style: nameStyle.copyWith(color: context.tokens.colors.textDisabled),
        ),
      ),
    );
  } else if (activitySource == OrganizationActivitySource.native &&
      reference != null &&
      sourceRef != null &&
      _fleetSource.hasMatch(sourceRef)) {
    child = UserAvatarMenu(
      name: name,
      target: UserTarget('officialFleet', reference, contextRef: sourceRef),
      child: Text(name, textScaler: TextScaler.noScaling, style: nameStyle),
    );
  } else {
    return TextSpan(
      text: activityString(locale, key, {...args, personArgument: name}),
    );
  }
  final parts = activityString(locale, key, args).split('{$personArgument}');
  return TextSpan(
    children: [
      for (final (index, part) in parts.indexed) ...[
        if (index > 0)
          WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: child,
          ),
        if (part.isNotEmpty) TextSpan(text: part),
      ],
    ],
  );
}

InlineSpan eventCancellation(
  BuildContext context,
  OrganizationEvent event,
  TextStyle style, {
  bool schedule = true,
}) {
  final wall = OrganizationActivityTime.of(context);
  final cancelledAt = event.cancelledAt;
  final cancelled = cancelledAt == null ? null : wall(cancelledAt);
  final time = cancelled == null
      ? null
      : schedule
      ? activityClock(cancelled)
      : activityStringOf(context, 'activity.history.cancelledAt', {
          'month': activityDateMonth(
            cancelled,
            Localizations.maybeLocaleOf(context),
          ),
          'day': cancelled.day,
          'time': activityClock(cancelled),
        });
  final variant = schedule ? 'schedule' : 'history';
  final timing = time == null ? 'untimed' : 'timed';
  return localizedActivityPerson(
    context,
    'activity.event.cancellation.$variant.$timing',
    event.cancelledBy,
    reference: event.cancelledByRef,
    sourceRef: event.profileSourceRef,
    activitySource: event.activitySource,
    style: style,
    args: {'time': ?time},
  );
}
