using System.Security.Cryptography;
using System.Text.Json;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Achievements;

internal sealed record LeaderboardPlaceNotice(SwiftTrack Track, int Place, long BestMs, DateOnly AchievedOn)
{
    public string BoardId => Track.Id();
    public string AchievementId => "contract-" + BoardId;
}

internal sealed class LeaderboardPlaceNotifier(
    string root, Func<BridgeAccountContext, long, bool> current,
    Func<BridgeAccountContext, long, SwiftTrack, CancellationToken, Task<TsgSwiftLeaderboard>> read,
    Action<long, LeaderboardPlaceNotice> publish,
    Action<TimeSpan, Func<Task>>? schedule = null, TimeProvider? time = null,
    Lifecycle.AsyncWorkRetirement? retirement = null)
{
    private readonly string _directory = Path.Combine(Path.GetFullPath(root), "leaderboard-places-v1");
    private readonly object _gate = new();

    // Pending observations live only in memory. Restart drops retries without catch-up.
    internal void Observe(BridgeAccountContext owner, long generation, SwiftTrack track, long bestMs,
        DateTimeOffset completedAt)
    {
        if (!owner.IsComplete || !TsgSwiftLeaderboard.ValidMs(track, bestMs)) return;
        var day = DateOnly.FromDateTime(completedAt.UtcDateTime);
        // The board id leads the key, so the tracks never claim each other's score and a file
        // written when TSG was the only track still counts.
        var key = FormattableString.Invariant($"{track.Id()}|{bestMs}|{day:yyyy-MM-dd}");
        var finished = 0;
        bool Active() => Volatile.Read(ref finished) == 0 && current(owner, generation);

        // Absolute offsets from acknowledgement, independent of previous request latency.
        foreach (var seconds in new[] { 5, 30, 120, 600 })
        {
            var delay = TimeSpan.FromSeconds(seconds);
            if (schedule is null) _ = Attempt(delay);
            else schedule(delay, () => Attempt(TimeSpan.Zero));
        }

        async Task Attempt(TimeSpan delay)
        {
            try
            {
                using var work = retirement?.Enter(default);
                if (retirement is not null && work is null) return;
                var token = work?.Token ?? default;
                await Task.Delay(delay, time ?? TimeProvider.System, token).ConfigureAwait(false);
                if (!Active()) return;
                var me = (await read(owner, generation, track, token).ConfigureAwait(false)).Me;
                if (me is not { OptedIn: true, Rank: int place, BestMs: long score } ||
                    place is < 1 or > 100 || !TsgSwiftLeaderboard.ValidMs(track, score) ||
                    score < bestMs || score - bestMs > 1000) return;

                lock (_gate)
                {
                    if (!Active()) return;
                    var claimed = Claim(owner, key, Active);
                    Volatile.Write(ref finished, 1);
                    if (!claimed) return;
                }
                if (current(owner, generation)) publish(generation, new(track, place, bestMs, day));
            }
            catch (Exception)
            {
                // Best effort only. Transport/storage failures leave the next slot eligible.
                // A failed handoff after commit must never replay.
            }
        }
    }

    private bool Claim(BridgeAccountContext owner, string key, Func<bool> active)
    {
        var hash = Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(
            new[] { owner.Environment, owner.Authority, owner.Subject })));
        Directory.CreateDirectory(_directory);
        var path = Path.Combine(_directory, hash + ".json");
        foreach (var item in new[] { _directory, path, path + ".lock" })
            if ((File.Exists(item) || Directory.Exists(item)) &&
                File.GetAttributes(item).HasFlag(FileAttributes.ReparsePoint)) throw new IOException();
        using var lease = new FileStream(path + ".lock", FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
        var exists = File.Exists(path);
        string[] seen = [];
        if (exists && new FileInfo(path).Length <= 32768)
        {
            try { seen = JsonSerializer.Deserialize<string[]>(File.ReadAllBytes(path)) ?? []; }
            catch (JsonException) { /* Corrupt history is empty. */ }
        }
        if (seen.Contains(key)) return false;
        var temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            using (var stream = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            {
                JsonSerializer.Serialize(stream, seen.TakeLast(199).Append(key).ToArray());
                stream.Flush(true);
            }
            if (!active()) return false;
            if (exists) File.Replace(temporary, path, null);
            else File.Move(temporary, path);
            return true;
        }
        finally { if (File.Exists(temporary)) File.Delete(temporary); }
    }
}
