import 'package:flutter/widgets.dart';

import '../personal_profile/personal_profile_models.dart';
import 'organization_activity_time.dart';

/// Only the visitor projection is eligible. Keep neither the profile nor
/// the target in the session cache.
Duration? chatBubbleSenderOffset(PersonalProfileSnapshot profile) {
  if (profile.allowEditing ||
      profile.restricted ||
      profile.availability != PersonalProfileAvailability.available) {
    return null;
  }
  // The Host knows every system zone and daylight saving; the names below only
  // serve an older Host and fixed offsets it does not recognize.
  final minutes = profile.availabilityUtcOffsetMinutes;
  return minutes != null
      ? Duration(minutes: minutes)
      : _fixedZone(profile.timeZoneLabel.trim());
}

/// Existing sky colors can also use public facts, never the clock label.
Duration? chatBubbleSkyOffset(PersonalProfileSnapshot profile) {
  if (profile.allowEditing ||
      profile.availability != PersonalProfileAvailability.available) {
    return null;
  }
  final local = chatBubbleSenderOffset(profile);
  if (local != null) return local;
  for (final minutes in [
    profile.publicFacts?.utcOffsetMinutes,
    if (!profile.restricted) profile.accountFacts?.utcOffsetMinutes,
    profile.publicTradeWindow?.ownerOffsetMinutes,
  ]) {
    if (minutes != null && minutes.abs() <= 14 * 60) {
      return Duration(minutes: minutes);
    }
  }
  return null;
}

Duration? _fixedZone(String zone) {
  // The poll helper treats malformed Etc/GMT suffixes as zero and accepts
  // overflowing minutes. Neither represents a known sender offset.
  if (zone.isEmpty ||
      zone.startsWith('Etc/GMT') &&
          !RegExp(r'^Etc/GMT(?:[+-]\d{1,2})?$').hasMatch(zone) ||
      zone.contains(':') && !RegExp(r':[0-5]\d$').hasMatch(zone)) {
    return null;
  }
  final offset = activityZoneOffset(zone);
  return offset != null && offset.abs() <= const Duration(hours: 14)
      ? offset
      : null;
}

typedef ChatBubbleOffsets = ({Duration? zone, Duration? sky});

class ChatBubbleSenderOffset
    extends InheritedNotifier<ValueNotifier<ChatBubbleOffsets>> {
  const ChatBubbleSenderOffset({
    required super.notifier,
    this.messageOffset,
    required super.child,
    super.key,
  });

  // A historical offset belongs only to this row's painting.
  final Duration? messageOffset;

  @override
  bool updateShouldNotify(ChatBubbleSenderOffset oldWidget) =>
      messageOffset != oldWidget.messageOffset ||
      super.updateShouldNotify(oldWidget);

  static ChatBubbleSenderOffset? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatBubbleSenderOffset>();
  Duration? get zone => notifier?.value.zone;
  Duration? get sky => messageOffset ?? notifier?.value.sky;
}
