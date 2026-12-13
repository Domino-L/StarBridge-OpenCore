using System.Runtime.CompilerServices;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime;

internal static class BridgeArrivalOrder
{
    private static readonly ConditionalWeakTable<BridgeEnvelope, StrongBox<long>> Arrivals = new();
    private static long _sequence;

    internal static void Stamp(BridgeEnvelope request) =>
        Arrivals.AddOrUpdate(request, new StrongBox<long>(Next()));

    internal static long Of(BridgeEnvelope request) =>
        Arrivals.TryGetValue(request, out var order) ? order.Value : Next();

    private static long Next() => Interlocked.Increment(ref _sequence);
}
