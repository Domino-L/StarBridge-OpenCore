using System.Text.Json.Serialization;

namespace StarBridge.HostRuntime.Achievements;

public enum SwiftTrack { Tsg, Hyperion, Orison }

internal static class SwiftTracks
{
    internal static string Id(this SwiftTrack track) => track switch
    {
        SwiftTrack.Tsg => "tsg-swift",
        SwiftTrack.Hyperion => "hyperion-swift",
        SwiftTrack.Orison => "orison-swift",
        _ => throw new ArgumentOutOfRangeException(nameof(track))
    };
}

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed record LeaderboardEntry([property: JsonRequired] int Rank, [property: JsonRequired] string Handle, [property: JsonRequired] long BestMs, [property: JsonRequired] DateOnly AchievedOn, string? Avatar = null);
public sealed record LeaderboardMe([property: JsonRequired] int? Rank, [property: JsonRequired] long? BestMs, [property: JsonRequired] bool OptedIn);
public sealed record TsgSwiftLeaderboard([property: JsonRequired] int SchemaVersion, [property: JsonRequired] DateTimeOffset ComputedAt,
    [property: JsonRequired] LeaderboardEntry[] Entries, [property: JsonRequired] LeaderboardMe Me)
{
    internal static bool ValidTime(DateTimeOffset at) => at > DateTimeOffset.UnixEpoch &&
        at.Offset == TimeSpan.Zero && at <= DateTimeOffset.UtcNow.AddMinutes(5);
    public void Validate() => Validate(SwiftTrack.Tsg);
    internal static bool ValidHandle(string? handle) => handle is { Length: >= 1 and <= 60 } &&
        handle.All(c => char.IsAsciiLetterOrDigit(c) || c is '_' or '-');
    internal static bool ValidMs(SwiftTrack track, long? ms) => track switch
    {
        SwiftTrack.Tsg => ms is >= 300000 and <= 5400000,
        SwiftTrack.Hyperion => ms is > 0 and <= 1800000,
        SwiftTrack.Orison => ms is > 0 and <= 5400000,
        _ => false
    };
    public void Validate(SwiftTrack track)
    {
        if (SchemaVersion != 1 || !ValidTime(ComputedAt) || Entries is null || Entries.Length > 100 || Me is null ||
            Me.Rank is <= 0 || Me.BestMs is not null && !ValidMs(track, Me.BestMs) ||
            Me.Rank is not null && (!Me.OptedIn || Me.BestMs is null)) throw new InvalidDataException("Invalid leaderboard.");

        for (var i = 0; i < Entries.Length; i++)
        {
            var e = Entries[i];
            if (e is null || e.Avatar is { Length: > 4096 } || e.Rank != i + 1 || !ValidMs(track, e.BestMs) || (e.AchievedOn <= DateOnly.FromDateTime(DateTime.UnixEpoch) || e.AchievedOn > DateOnly.FromDateTime(DateTime.UtcNow)) ||
                !ValidHandle(e.Handle) ||
                i > 0 && (Entries[i-1].BestMs > e.BestMs ||
                    Entries[i-1].BestMs == e.BestMs && Entries[i-1].AchievedOn > e.AchievedOn))
                throw new InvalidDataException("Invalid leaderboard entry.");
        }
    }
}

public sealed record LeaderboardConsent([property: JsonRequired] int SchemaVersion, [property: JsonRequired] string State, [property: JsonRequired] bool OptedIn, [property: JsonRequired] DateTimeOffset? DecidedAt)
{
    public void Validate()
    {
        if (SchemaVersion != 1 || State is not ("undecided" or "opted-in" or "withdrawn") ||
            OptedIn != (State == "opted-in") || (State == "undecided") != (DecidedAt is null) ||
            DecidedAt is { } at && !TsgSwiftLeaderboard.ValidTime(at)) throw new InvalidDataException("Invalid leaderboard consent.");
    }
}
