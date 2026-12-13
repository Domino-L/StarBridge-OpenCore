using System.Net;
using System.Runtime.CompilerServices;
using System.Text.Json;

namespace StarBridge.HostRuntime.Account;

internal static class ActivityBridgeErrors
{
    private static readonly ConditionalWeakTable<AccountBridgeHostException, FailureDetails> AttachedDetails = new();

    internal sealed class FailureDetails
    {
        internal string? OperationId { get; set; }
        internal int? RetryAfterSeconds { get; set; }
        internal JsonElement? PermissionsReadBack { get; set; }
        internal bool ScopeDenied { get; set; }
        internal bool NativeWriteReplayed { get; set; }
    }

    internal static FailureDetails Details(AccountBridgeHostException error) => AttachedDetails.GetOrCreateValue(error);
    internal static FailureDetails? ReadDetails(AccountBridgeHostException error) =>
        AttachedDetails.TryGetValue(error, out var details) ? details : null;

    internal const string ResultUnknown = "ACTIVITY_WRITE_RESULT_UNKNOWN";
    internal const string NotStarted = "ACTIVITY_WRITE_NOT_STARTED";
    internal const string RolledBack = "ACTIVITY_WRITE_ROLLED_BACK";
    internal const string RateLimited = "ACTIVITY_CREATE_RATE_LIMITED";
    internal const string EventNotFound = "ACTIVITY_EVENT_NOT_FOUND";
    // Schedule routes are not mapped. Unlike activities.unavailable, this does not close polls in the client.
    internal const string EventsUnavailable = "activities.eventsUnavailable";

    internal static bool IsRelayPollError(HttpStatusCode status, string? code) => ((int)status, code) switch
    {
        (400, "ACTIVITIES_INVALID_REQUEST") or
        (401, "ACTIVITIES_UNAUTHENTICATED") or
        (403, "ACTIVITIES_SCOPE_REQUIRED" or "ACTIVITY_MEMBERSHIP_REQUIRED" or "ACTIVITY_FORBIDDEN") or
        (404, "ACTIVITY_POLL_NOT_FOUND") or
        (409, "ACTIVITY_OPERATION_CONFLICT" or "ACTIVITY_OPEN_POLL_LIMIT" or "ACTIVITY_POLL_CLOSED" or
            "ACTIVITY_POLL_REVISION_CONFLICT" or "ACTIVITY_BALLOT_REVISION_CONFLICT") or
        (429, RateLimited) or
        (503, "ACTIVITIES_UNAVAILABLE" or "ACTIVITY_AUTHORITY_UNAVAILABLE" or NotStarted or RolledBack or ResultUnknown) => true,
        _ => false
    };

    // Schedule writes share the activity envelope errors. Their own codes follow Java events-v1.
    internal static bool IsRelayEventError(HttpStatusCode status, string? code) => ((int)status, code) switch
    {
        (400, "ACTIVITIES_INVALID_REQUEST") or
        (401, "ACTIVITIES_UNAUTHENTICATED") or
        (403, "ACTIVITIES_SCOPE_REQUIRED" or "ACTIVITY_MEMBERSHIP_REQUIRED" or "ACTIVITY_FORBIDDEN") or
        (404, EventNotFound or "ACTIVITY_POLL_NOT_FOUND") or
        (409, "ACTIVITY_OPERATION_CONFLICT" or "ACTIVITY_EVENT_LIMIT" or "ACTIVITY_EVENT_CLOSED" or "ACTIVITY_SIGNUP_CLOSED" or
            "ACTIVITY_EVENT_FULL" or "ACTIVITY_EVENT_CAPACITY_BELOW_SIGNUPS" or "ACTIVITY_EVENT_REVISION_CONFLICT" or
            "ACTIVITY_SIGNUP_REVISION_CONFLICT" or "ACTIVITY_POLL_ALREADY_CONVERTED" or "ACTIVITY_POLL_NOT_CONVERTIBLE" or
            "ACTIVITY_POLL_SLOT_NOT_CONVERTIBLE") or
        (429, RateLimited) or
        (503, "ACTIVITIES_UNAVAILABLE" or "ACTIVITY_AUTHORITY_UNAVAILABLE" or NotStarted or RolledBack or ResultUnknown) => true,
        _ => false
    };
}
