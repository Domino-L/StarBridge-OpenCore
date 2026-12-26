using StarBridge.Core.Locations;

namespace StarBridge.HostRuntime.Presence;

/// <summary>
/// 5.0 writes a quantum target as an entity number only. The same log names some of those
/// numbers: planets while their terrain loads, ground hubs once the player is near them.
/// Learned per log file and dropped with it, because the numbers change between servers.
/// </summary>
internal sealed class GameLogQuantumPoints
{
    private const int Capacity = 4096; // Only planets and hubs written with a name take a place.
    private const string Planet = "> Planet '";
    private const string PlanetEntity = "' (entity ";
    private const string Host = " Harvestable Slot Host [";
    private const string HostEntity = "][";
    private readonly Dictionary<string, string> _names = new(StringComparer.Ordinal);

    internal static bool MightName(string line) =>
        line.Contains(Planet, StringComparison.Ordinal) || line.Contains(Host, StringComparison.Ordinal);

    internal void Clear() => _names.Clear();

    internal void Observe(string line)
    {
        if (!Read(line, Planet, PlanetEntity, ')', named: false)) Read(line, Host, HostEntity, ']', named: true);
    }

    /// <summary>A catalog code, else the log's own English name, else null.</summary>
    internal string? Find(string? target, Func<string, GameLogLocationName?> catalog)
    {
        if (target is null || !_names.TryGetValue(target.Trim(), out var written)) return null;
        var (code, name) = GameLogLocationNameIndex.SplitWrittenName(written);
        return catalog(code) is not null ? code : name;
    }

    private bool Read(string line, string before, string between, char end, bool named)
    {
        var start = line.IndexOf(before, StringComparison.Ordinal);
        if (start < 0) return false;
        start += before.Length;
        var split = line.IndexOf(between, start, StringComparison.Ordinal);
        if (split <= start || split - start > 200) return true;
        var number = split + between.Length;
        var close = line.IndexOf(end, number);
        if (close < 0) return true;
        var id = line[number..close];
        var name = line[start..split];
        if (!QuantumPointNumber.Is(id) || name.Any(char.IsControl)) return true;
        if (named && GameLogLocationNameIndex.SplitWrittenName(name).Name is null) return true;
        if (_names.Count < Capacity || _names.ContainsKey(id)) _names[id] = name;
        return true;
    }
}
