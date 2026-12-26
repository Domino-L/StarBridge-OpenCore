using System.Diagnostics;
using System.Net;
using System.Net.Http;
using System.Net.NetworkInformation;
using StarBridge.HostRuntime.Auth;
using Adapter = StarBridge.HostRuntime.Auth.NetworkPathProbe.Adapter;

internal static class RtNetPathTests
{
    private static readonly Uri Api = new("https://192.0.2.10/");
    private static readonly ScmEnvironmentSettings Settings = new("production", true, false, null,
        Api, Api, Api, Api, new HashSet<string>(), TimeSpan.FromSeconds(3));

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }

    public static Task Classification()
    {
        static void Expect(NetworkInterfaceType type, NetworkPathKind expected,
            string name = "nic", string description = "device")
        {
            var result = NetworkPathProbe.Classify(new Adapter(type, name, description), false);
            Check(result == new NetworkPath(false, expected), $"{type} {name} {description}");
        }

        Expect(NetworkInterfaceType.Ethernet, NetworkPathKind.Physical);
        Expect(NetworkInterfaceType.Wireless80211, NetworkPathKind.Physical);
        Expect(NetworkInterfaceType.Tunnel, NetworkPathKind.Virtual);
        Expect(NetworkInterfaceType.Ppp, NetworkPathKind.Virtual);
        Expect(NetworkInterfaceType.Unknown, NetworkPathKind.Virtual);
        Expect(NetworkInterfaceType.Loopback, NetworkPathKind.Unknown);
        foreach (var marker in new[] { "Wintun", "TAP-Windows", "TAP Adapter", "TUN", "WireGuard",
            "VPN", "Virtual Adapter", "LeiGod", "UU", "XunYou", "QiYou", "NetEase" })
        {
            Expect(NetworkInterfaceType.Ethernet, NetworkPathKind.Virtual, description: $"driver {marker}");
            Expect(NetworkInterfaceType.Wireless80211, NetworkPathKind.Virtual, $"nic {marker}");
        }
        return Task.CompletedTask;
    }

    public static async Task ProxyAndPrivacy()
    {
        var proxy = new WebProxy(new Uri("http://proxy.invalid:8080/"));
        Check(!NetworkPathProbe.UsesSystemProxy(Api, new WebProxy(Api)), "same destination");
        Check(!NetworkPathProbe.UsesSystemProxy(Api, new WebProxy()), "bypass");
        var calls = 0;
        var probe = new NetworkPathProbe(uri => NetworkPathProbe.UsesSystemProxy(uri, proxy),
            (uri, _) =>
            {
                calls++;
                Check(uri == Api, "selected root");
                return Task.FromResult<Adapter?>(new Adapter(NetworkInterfaceType.Ethernet,
                    "private-name", "WireGuard private-description 192.0.2.11"));
            });
        var lines = new List<string>();
        using var http = new HttpClient(new OfflineHandler());
        var router = new ScmRegionRouter(http, lines.Add, pathProbe: probe);
        var route = await router.ResolveAsync(Settings, default);
        Check(calls == 1 && route.NetworkPath == new NetworkPath(true, NetworkPathKind.Virtual), "snapshot");
        Check(lines.Single() == "source=environment rule=environment apiHost=redacted resourceHost=redacted wsHost=redacted proxy=system path=virtual",
            "only approved fields");
    }

    public static async Task Failures()
    {
        var proxyError = new NetworkPathProbe(_ => throw new InvalidOperationException(),
            (_, _) => throw new InvalidOperationException());
        Check((await proxyError.MeasureAsync(Api, default)).Fields == "proxy=none path=unknown", "proxy error");
        var adapterError = new NetworkPathProbe(_ => true, (_, _) => throw new NetworkInformationException());
        Check((await adapterError.MeasureAsync(Api, default)).Fields == "proxy=system path=unknown", "adapter error");
    }

    public static async Task Timeout()
    {
        var pending = new TaskCompletionSource<Adapter?>(TaskCreationOptions.RunContinuationsAsynchronously);
        var probe = new NetworkPathProbe(_ => true, (_, _) => pending.Task);
        using var http = new HttpClient(new OfflineHandler());
        var lines = new List<string>();
        var router = new ScmRegionRouter(http, lines.Add, pathProbe: probe);
        var timer = Stopwatch.StartNew();
        try
        {
            var route = await router.ResolveAsync(Settings, default).WaitAsync(TimeSpan.FromSeconds(2));
            Check(timer.ElapsedMilliseconds is >= 900 and < 1800, "one second budget");
            Check(route.ApiBaseUri == Api && route.NetworkPath == new NetworkPath(true, NetworkPathKind.Unknown)
                && lines.Single().EndsWith("proxy=system path=unknown", StringComparison.Ordinal), "timeout fallback");
        }
        finally
        {
            pending.TrySetResult(null);
        }
    }

    private sealed class OfflineHandler : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) =>
            throw new NotSupportedException("Unexpected HTTP request");
    }
}
