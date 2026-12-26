using StarBridge.NativeBridge;
using static StarBridge.HostRuntime.Achievements.EscapeAchievementOutbox;

namespace StarBridge.HostRuntime.Achievements;

/// <summary>Per account: every listed item seen on this computer, and whether the server has the set yet.</summary>
internal sealed class CollectionItemsOutbox(string root)
{
    internal const string Directory = "achievements-collection-items-v1";
    /// <param name="CaughtUp">The waiting set holds names credited by a corrected table, not by a pickup just now.</param>
    internal sealed record Entry(CollectionItemsObservation? Latest, bool Pending, Retry? Backoff = null, bool CaughtUp = false)
    {
        internal bool Valid() => Latest is { IsValid: true } && (Backoff is null || Pending && Backoff.Valid()) && (Pending || !CaughtUp);
    }

    private readonly AchievementStateFile<Entry> _file =
        new(root, Directory, new(null, false), entry => entry.Valid(), recoverCorruption: true);

    /// <summary>
    /// Harvested classes no card lists, names only and never uploaded. If a listed name turns out to be spelled
    /// differently, the corrected build finds what this account already held here instead of reading old game logs.
    /// </summary>
    internal sealed record Names(string? HandleHash, string[] Classes)
    {
        // The state file holds 8 KB, roughly two hundred names. When it is full the names already kept stay and new
        // ones are dropped: a name leaves only when the table starts to list it.
        internal const int Capacity = 6000;
        internal static int Size(IEnumerable<string> classes) => classes.Sum(name => name.Length + 3);
        internal bool Valid() => Classes is not null && (Classes.Length == 0 || HandleHash is { Length: 64 }) && Size(Classes) <= Capacity &&
            Classes.All(name => name.Length is > 0 and <= 64 && name.All(c => c is >= 'a' and <= 'z' or >= '0' and <= '9' or '_')) &&
            Classes.Distinct().Count() == Classes.Length;
    }

    internal const string NamesDirectory = "achievements-collection-names-v1";
    private readonly AchievementStateFile<Names> _names =
        new(root, NamesDirectory, new(null, []), names => names.Valid(), recoverCorruption: true);

    internal AchievementStateFile<Names>.Lease OpenNames(BridgeAccountContext owner) => _names.Open(owner);
    internal AchievementStateFile<Entry>.Lease Open(BridgeAccountContext owner) => _file.Open(owner);
}
