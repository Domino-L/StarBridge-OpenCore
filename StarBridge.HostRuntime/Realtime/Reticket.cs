namespace StarBridge.HostRuntime.Realtime;

internal static class Reticket
{
    internal static TimeSpan Delay(int failure) =>
        TimeSpan.FromSeconds(failure switch { 1 => 2, 2 => 5, 3 => 10, _ => 20 });

    internal static bool Transient(Exception error) => error is
        TimeoutException or OperationCanceledException or IOException or
        HttpRequestException { StatusCode: null or >= (System.Net.HttpStatusCode)500 and <= (System.Net.HttpStatusCode)599 }
        and not Auth.ScmApiRateLimitException;
}
