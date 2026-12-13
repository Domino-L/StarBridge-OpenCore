namespace StarBridge.HostRuntime.Account;

internal static class ActivityBridgeRequestNames
{
    internal const string SetOrganizationActivitiesScope = "organizationActivities.setScope";
    internal const string ReadOrganizationActivities = "organizationActivities.read";
    internal const string CreateActivityPoll = "organizationActivities.createPoll";
    internal const string SubmitActivityBallot = "organizationActivities.submitBallot";
    internal const string EndActivityPoll = "organizationActivities.endPoll";
    internal const string DeleteActivityPoll = "organizationActivities.deletePoll";
    internal const string CreateActivityEvent = "organizationActivities.createEvent";
    internal const string SignupActivityEvent = "organizationActivities.signupEvent";
    internal const string UpdateActivityEvent = "organizationActivities.updateEvent";
    internal const string CancelActivityEvent = "organizationActivities.cancelEvent";
    internal const string DeleteActivityEvent = "organizationActivities.deleteEvent";
    // A capability only: the Host forwards schedules. Whether the relay serves them is the read's "features".
    internal const string ActivityEventsCapability = "organizationActivities.events";
    // A capability only: the permission methods route main fleet grants to the HK fleet-permissions resource.
    // Older Hosts send the same methods to the relay, which has no main fleet grants (review P2-1).
    internal const string FleetActivityPermissionsCapability = "officialFleet.activityPermissions";
    internal const string ReadActivityReminder = "organizationActivities.readReminder";
    internal const string SetActivityReminder = "organizationActivities.setReminder";
    internal const string ResolveActivityNotification = "notificationInbox.resolveActivity";
    internal const string ReadCommunityActivityPermissions = "communities.readActivityPermissions";
    internal const string SaveCommunityActivityPermissions = "communities.saveActivityPermissions";
}
