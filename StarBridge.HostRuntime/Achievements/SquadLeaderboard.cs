using System.Text.Json.Serialization;
using static StarBridge.HostRuntime.Achievements.TsgSwiftLeaderboard;

namespace StarBridge.HostRuntime.Achievements;

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed record SquadLeaderboardMember(
    [property: JsonRequired] string Role,
    [property: JsonRequired] string State,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? Handle = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? Avatar = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] bool Left = false);

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed record SquadLeaderboardEntry(
    [property: JsonRequired] int Rank,
    [property: JsonRequired] long BestMs,
    [property: JsonRequired] DateOnly AchievedOn,
    [property: JsonRequired] int MemberCount,
    [property: JsonRequired] bool HasUnclaimed,
    [property: JsonRequired] SquadLeaderboardMember[] Members,
    [property: JsonRequired] int MoreMembers);

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed record SquadLeaderboardMe(
    [property: JsonRequired, JsonIgnore(Condition = JsonIgnoreCondition.Never)] int? Rank,
    [property: JsonRequired, JsonIgnore(Condition = JsonIgnoreCondition.Never)] long? BestMs,
    [property: JsonRequired] bool OptedIn);

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed record SquadLeaderboard(
    [property: JsonRequired] int SchemaVersion,
    [property: JsonRequired] DateTimeOffset ComputedAt,
    [property: JsonRequired] SquadLeaderboardEntry[] Entries,
    [property: JsonRequired] SquadLeaderboardMe Me)
{
    public void Validate(SwiftTrack track)
    {
        if (SchemaVersion != 1 || !ValidTime(ComputedAt) || Entries is not { Length: <= 100 } ||
            Me is null || Me.Rank is <= 0 || Me.BestMs is not null && !ValidMs(track, Me.BestMs) ||
            Me.Rank is not null && (!Me.OptedIn || Me.BestMs is null))
            throw new InvalidDataException("Invalid squad leaderboard.");

        var today = DateOnly.FromDateTime(DateTime.UtcNow);
        SquadLeaderboardEntry? previous = null;
        foreach (var entry in Entries)
        {
            if (entry is null || entry.Rank != (previous?.Rank ?? 0) + 1 || !ValidMs(track, entry.BestMs) ||
                entry.AchievedOn <= DateOnly.FromDateTime(DateTime.UnixEpoch) || entry.AchievedOn > today ||
                previous is not null && (previous.BestMs > entry.BestMs ||
                    previous.BestMs == entry.BestMs && previous.AchievedOn > entry.AchievedOn) ||
                entry.Members is not { Length: >= 1 and <= 4 } || entry.MemberCount < 2 ||
                entry.MoreMembers < 0 || entry.MoreMembers > entry.MemberCount - entry.Members.Length)
                throw new InvalidDataException("Invalid squad leaderboard entry.");

            var unclaimed = false;
            for (var i = 0; i < entry.Members.Length; i++)
            {
                var member = entry.Members[i];
                if (member is null || member.Role != (i == 0 ? "leader" : "member") ||
                    member.State is not ("public" or "anonymous" or "unclaimed") ||
                    (member.State == "public"
                        ? !ValidHandle(member.Handle) || member.Avatar is { Length: > 4096 }
                        : member.Handle is not null || member.Avatar is not null))
                    throw new InvalidDataException("Invalid squad member.");
                unclaimed |= member.State == "unclaimed";
            }
            if (entry.HasUnclaimed != unclaimed && (unclaimed || entry.MoreMembers == 0))
                throw new InvalidDataException("Inconsistent unclaimed members.");
            previous = entry;
        }
    }
}
