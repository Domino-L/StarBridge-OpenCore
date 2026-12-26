using System.Net;
using System.Net.Http;
using System.Net.NetworkInformation;
using System.Net.Sockets;

namespace StarBridge.HostRuntime.Auth;

internal readonly record struct NetworkPath(bool SystemProxy, NetworkPathKind Kind)
{
    internal string Fields =>
        $"proxy={(SystemProxy ? "system" : "none")} path={Kind.ToString().ToLowerInvariant()}";
}

internal enum NetworkPathKind { Unknown, Physical, Virtual }

internal sealed class NetworkPathProbe(
    Func<Uri, bool> usesProxy,
    Func<Uri, CancellationToken, Task<NetworkPathProbe.Adapter?>> findAdapter)
{
    internal readonly record struct Adapter(NetworkInterfaceType Type, string Name, string Description);
    internal static readonly NetworkPathProbe SystemDefault = new(api => UsesSystemProxy(api, HttpClient.DefaultProxy), FindAdapterAsync);
    private static readonly string[] VirtualMarkers =
    [
        "wintun", "tap-windows", "tap adapter", "tun", "wireguard", "vpn", "virtual adapter",
        "leigod", "uu", "xunyou", "qiyou", "netease"
    ];

    internal static NetworkPath Classify(Adapter? adapter, bool systemProxy)
    {
        if (adapter is not { } nic) return new(systemProxy, NetworkPathKind.Unknown);
        if (nic.Type is NetworkInterfaceType.Tunnel or NetworkInterfaceType.Ppp or NetworkInterfaceType.Unknown ||
            VirtualMarkers.Any(marker => nic.Name.Contains(marker, StringComparison.OrdinalIgnoreCase) ||
                nic.Description.Contains(marker, StringComparison.OrdinalIgnoreCase)))
            return new(systemProxy, NetworkPathKind.Virtual);

        return new(systemProxy, nic.Type is NetworkInterfaceType.Ethernet or NetworkInterfaceType.Wireless80211
            or NetworkInterfaceType.FastEthernetFx or NetworkInterfaceType.FastEthernetT
            or NetworkInterfaceType.GigabitEthernet ? NetworkPathKind.Physical : NetworkPathKind.Unknown);
    }

    internal async Task<NetworkPath> MeasureAsync(Uri api, CancellationToken cancellationToken)
    {
        // Proxy auto-discovery and adapter enumeration may block synchronously.
        using var budget = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        budget.CancelAfter(TimeSpan.FromSeconds(1));
        var token = budget.Token;
        var proxy = false;
        try
        {
            proxy = await Task.Run(() => usesProxy(api), token).WaitAsync(token).ConfigureAwait(false);
            var adapter = await Task.Run(() => findAdapter(api, token), token)
                .WaitAsync(token).ConfigureAwait(false);
            return Classify(adapter, proxy);
        }
        catch
        {
            return new(proxy, NetworkPathKind.Unknown);
        }
    }

    internal static bool UsesSystemProxy(Uri api, IWebProxy proxy)
    {
        return !proxy.IsBypassed(api) && proxy.GetProxy(api) is { } destination && destination != api;
    }

    // Estimates the direct OS route to the first DNS result. UDP Connect sends no payload.
    private static async Task<Adapter?> FindAdapterAsync(Uri api, CancellationToken token)
    {
        var addresses = await Dns.GetHostAddressesAsync(api.IdnHost, token).ConfigureAwait(false);
        token.ThrowIfCancellationRequested();
        if (addresses.FirstOrDefault() is not { } remote) return null;
        using var socket = new Socket(remote.AddressFamily, SocketType.Dgram, ProtocolType.Udp);
        socket.Connect(remote, 443);
        if (socket.LocalEndPoint is not IPEndPoint local) return null;
        foreach (var nic in NetworkInterface.GetAllNetworkInterfaces())
        {
            token.ThrowIfCancellationRequested();
            if (nic.GetIPProperties().UnicastAddresses.Any(entry => entry.Address.Equals(local.Address)))
                return new Adapter(nic.NetworkInterfaceType, nic.Name, nic.Description);
        }
        return null;
    }
}
