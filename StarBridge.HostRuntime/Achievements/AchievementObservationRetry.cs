namespace StarBridge.HostRuntime.Achievements;

internal static class AchievementObservationRetry
{
    internal static int ContractDelaySeconds(Exception error, int failures, DateTimeOffset completedAt, DateTimeOffset now)
    {
        if (error is HttpRequestException { StatusCode: System.Net.HttpStatusCode.BadRequest } &&
            (now - completedAt).Duration() < TimeSpan.FromMinutes(10))
            return failures switch { 1 => 15, 2 => 30, 3 => 60, 4 => 120, _ => 300 };
        return DelaySeconds(error, failures);
    }

    // A gateway may briefly serve a missing route during rollout. Probe at most five minutes apart.
    internal static int RouteDelaySeconds(int failures) => failures switch
    {
        1 => 4, 2 => 8, 3 => 16, 4 => 30, 5 => 60, 6 => 120, 7 => 240, _ => 300
    };

    // Four-city policy shared by contract observations: 4/8/16/30/30 seconds,
    // or one normal read period for a lasting rejection/unsupported receipt.
    internal static int DelaySeconds(Exception error, int failures)
    {
        var rejected = error is Auth.ScmApiRateLimitException or Auth.ScmApiProtocolException or InvalidDataException ||
            error is HttpRequestException { StatusCode: >= System.Net.HttpStatusCode.BadRequest and < System.Net.HttpStatusCode.InternalServerError }
                and not HttpRequestException { StatusCode: System.Net.HttpStatusCode.Unauthorized };
        return rejected ? 300 : Math.Min(30, 1 << Math.Min(failures + 1, 5));
    }
}
