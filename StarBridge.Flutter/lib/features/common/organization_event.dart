import 'dart:ui' show Locale;

import 'optional_user_reference.dart';
import 'organization_activity_source.dart';
import 'organization_activity_strings.dart';
import 'organization_poll.dart';

DateTime? _instant(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;

enum EventResponse {
  going('GOING'),
  declined('DECLINED');

  const EventResponse(this.wire);
  final String wire;
}

enum EventPhase { upcoming, soon, running, cancelled, past }

final class OrganizationEventPage {
  const OrganizationEventPage({this.events = const [], this.cursor});

  OrganizationEventPage.fromWire(
    Map row, {
    String? profileSourceRef,
    Object? activitySource,
  }) : events = [
         for (final event
             in (row['events'] as List? ?? const []).whereType<Map>())
           if (event['status'] != 'DELETED')
             OrganizationEvent.fromWire(
               event,
               profileSourceRef: profileSourceRef,
               activitySource: activitySource,
             ),
       ],
       cursor = (row['nextEventHistory'] as Map?)?.cast<String, Object?>();

  final List<OrganizationEvent> events;
  final Map<String, Object?>? cursor;
}

final class OrganizationEvent {
  OrganizationEvent.fromWire(
    Map row, {
    this.profileSourceRef,
    Object? activitySource,
  }) : activitySource = OrganizationActivitySource.fromWire(activitySource),
       id = row['eventId'] as String,
       revision = row['eventRevision'] as int,
       title = row['title'] as String,
       authorName = parseActivityDisplayName(row['authorDisplayName']),
       authorRef = optionalOfficialFleetReference(row['authorRef']),
       started = _instant(row['startsAt'])!,
       closes = _instant(row['signupClosesAt']) ?? _instant(row['startsAt'])!,
       durationMinutes = row['durationMinutes'] as int?,
       location = row['location'] as String?,
       notes = row['notes'] as String?,
       capacity = row['capacity'] as int?,
       timeZone = row['timeZone'] as String,
       zoneOffsetMinutes = row['timeZoneOffsetMinutes'] as int?,
       zoneSource = row['timeZoneSource'] as String?,
       status = row['status'] as String,
       cancelledAt = _instant(row['cancelledAt']),
       cancelledBy = parseActivityDisplayName(row['cancelledByDisplayName']),
       cancelledByRef = optionalOfficialFleetReference(row['cancelledByRef']),
       goingAtCancellation = row['goingCountAtCancellation'] as int?,
       previousStart = _instant(row['previousStartsAt']),
       previousDuration = row['previousDurationMinutes'] as int?,
       fromPollId = row['fromPollId'] as String?,
       going = row['goingCount'] as int? ?? 0,
       declined = row['declinedCount'] as int? ?? 0,
       _goingNames = [
         for (final name in row['goingDisplayNames'] as List? ?? const [])
           parseActivityDisplayName(name),
       ],
       namesComplete =
           row['goingAccountsComplete'] != false &&
           row['goingNamesComplete'] != false,
       nextGoingAfter = row['nextGoingAfter'] as String?,
       response = EventResponse.values
           .where((value) => value.wire == row['viewerResponse'])
           .firstOrNull,
       signupRevision = row['signupRevision'] as int?,
       canSignup = row['canSignup'] == true,
       canEdit = row['canEdit'] == true,
       canCancel = row['canCancel'] == true,
       canDelete = row['canDelete'] == true;

  final String id, title, status, timeZone;
  final String? authorName, authorRef, cancelledByRef, profileSourceRef;
  final OrganizationActivitySource activitySource;
  final String? location,
      notes,
      cancelledBy,
      fromPollId,
      nextGoingAfter,
      zoneSource;
  final int revision, going, declined;
  final int? durationMinutes,
      capacity,
      signupRevision,
      previousDuration,
      goingAtCancellation,
      zoneOffsetMinutes;
  final DateTime started, closes;
  final DateTime? cancelledAt, previousStart;
  final List<String?> _goingNames;
  final EventResponse? response;
  final bool canSignup, canEdit, canCancel, canDelete, namesComplete;

  bool get joined => response == EventResponse.going;
  bool get full => capacity != null && going >= capacity!;
  bool get cancelled => status == 'CANCELLED';
  DateTime get ends => started.add(Duration(minutes: durationMinutes ?? 120));

  bool signupOpen(DateTime now) =>
      canSignup && !cancelled && now.isBefore(closes) && now.isBefore(started);

  EventPhase phase(DateTime now) {
    if (cancelled) {
      return now.isBefore(started) ? EventPhase.cancelled : EventPhase.past;
    }
    if (!now.isBefore(ends)) return EventPhase.past;
    if (!now.isBefore(started)) return EventPhase.running;
    return started.difference(now) <= const Duration(minutes: 30)
        ? EventPhase.soon
        : EventPhase.upcoming;
  }

  double progress(DateTime now) =>
      (1 -
              started.difference(now).inMilliseconds /
                  const Duration(minutes: 30).inMilliseconds)
          .clamp(0.0, 1.0);

  String get author => localizedAuthor();
  String localizedAuthor([Locale? locale]) =>
      pollDisplayName(authorName, locale);

  List<String> get goingNames => localizedGoingNames();
  List<String> localizedGoingNames([Locale? locale]) => [
    for (final name in _goingNames)
      name ?? activityString(locale, 'activity.common.member'),
  ];

  List<String> get roster => localizedRoster();

  List<String> localizedRoster([Locale? locale]) => [
    if (joined) activityString(locale, 'activity.roster.you'),
    ...localizedGoingNames(locale),
  ];

  Map<String, Object?> signup(EventResponse value) => {
    'eventId': id,
    'response': value.wire,
    'expectedSignupRevision': signupRevision,
  };

  Map<String, Object?> get revisionCommand => {
    'eventId': id,
    'expectedEventRevision': revision,
  };
}

Iterable<PollOption> convertibleEventSlots(
  OrganizationPoll poll,
  DateTime now,
) => poll.schedule && poll.closed(now)
    ? poll.leaders.where((option) {
        final start = option.startsAt, end = option.endsAt;
        return start != null && end != null && start.isAfter(now);
      })
    : const [];
