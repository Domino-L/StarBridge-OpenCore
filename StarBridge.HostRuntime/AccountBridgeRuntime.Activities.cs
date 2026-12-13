using StarBridge.HostRuntime.Account;

namespace StarBridge.HostRuntime;

public sealed partial class AccountBridgeRuntime
{
    // The bridge advertises its methods independently of the current account's activity access.
    private static IReadOnlyList<string> RegisterActivityMethods(HashSet<string> enabled)
    {
        enabled.UnionWith(ActivitySupport.Methods);
        return ActivitySupport.Capabilities;
    }

    private static class ActivitySupport
    {
        internal static readonly string[] Methods =
        [
            ActivityBridgeRequestNames.SetOrganizationActivitiesScope,
            ActivityBridgeRequestNames.ReadOrganizationActivities,
            ActivityBridgeRequestNames.CreateActivityPoll,
            ActivityBridgeRequestNames.SubmitActivityBallot,
            ActivityBridgeRequestNames.EndActivityPoll,
            ActivityBridgeRequestNames.DeleteActivityPoll,
            ActivityBridgeRequestNames.ReadActivityReminder,
            ActivityBridgeRequestNames.SetActivityReminder,
            ActivityBridgeRequestNames.ResolveActivityNotification,
            ActivityBridgeRequestNames.ReadCommunityActivityPermissions,
            ActivityBridgeRequestNames.SaveCommunityActivityPermissions,
            ActivityBridgeRequestNames.CreateActivityEvent,
            ActivityBridgeRequestNames.SignupActivityEvent,
            ActivityBridgeRequestNames.UpdateActivityEvent,
            ActivityBridgeRequestNames.CancelActivityEvent,
            ActivityBridgeRequestNames.DeleteActivityEvent
        ];

        // Declared statically (contract section 7): the client gates schedules on this and on the read's "features".
        internal static readonly string[] Capabilities =
            [.. Methods, ActivityBridgeRequestNames.ActivityEventsCapability, ActivityBridgeRequestNames.FleetActivityPermissionsCapability];
    }

    internal static bool IsActivityMethod(string name) => Array.IndexOf(ActivitySupport.Methods, name) >= 0;

    internal void RetireActivities() => (_host as ScmAccountBridgeHost)?.RetireAttachedActivities();
}
