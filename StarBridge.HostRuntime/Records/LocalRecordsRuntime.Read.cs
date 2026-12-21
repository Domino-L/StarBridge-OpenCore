using StarBridge.HostRuntime.Presence;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Records;

internal sealed partial class LocalRecordsRuntime
{
    internal bool Enabled(BridgeAccountContext owner)
    {
        lock (_gate) return CanUse(owner) && Get(owner).Data is { Enabled: true, ReadOnly: false, DetailsUnavailable: false };
    }

    internal object Summary(BridgeAccountContext owner, bool consent, int? missions, DateOnly? from, DateOnly? to,
        Hangar.LocalHangarSnapshot? inventory = null, Func<bool>? current = null)
    {
        lock (_gate)
        {
            if (!CanUse(owner, current)) return new { state = "unavailable" };
            var entry = Get(owner);
            if (entry.Data is { Enabled: true, ReadOnly: false, DetailsUnavailable: false })
                Ignore(() => { if (entry.Store.HasShips && entry.Gameplay is null) RefreshGameplay(entry); });
            var data = entry.Data;
            if (data.SetupChoiceUnconfirmed) return new { state = "confirmationRequired" };
            if (data.ChoiceConfirmed && !data.Enabled) return new { state = "off" };
            var today = Today;
            var week = today.AddDays(-((int)today.DayOfWeek + 6) % 7);
            var month = new DateOnly(today.Year, today.Month, 1);
            var year = new DateOnly(today.Year, 1, 1);
            var hangarStart = today.AddDays(-29);
            var historicalHangar = data.Hangar.LastOrDefault();
            var hangar = inventory is { Revision: > 0 } ? HangarRow(today, inventory.Ships,
                historicalHangar?.Basis ?? "inferred", [], [], currentValuation: true)
                : historicalHangar is null ? null : historicalHangar with { ValueEstimate = null };
            long? Count(string key, DateOnly start, DateOnly end) => Sum(data.Days
                .Where(row => row.Date >= start && row.Date <= end).Select(row => row.Counts.GetValueOrDefault(key)));
            long? Duration(DateOnly start, DateOnly end) => Sum(data.Days.Where(row => row.Date >= start && row.Date <= end)
                .Select(row => row.Counts.GetValueOrDefault("playtime") + row.Counts.GetValueOrDefault("history")));
            var since = data.Days.Where(row => row.Counts.ContainsKey("playtime") || row.Counts.ContainsKey("history"))
                .Select(row => (DateOnly?)row.Date).Min();
            LocalShipRecords? detailed = null;
            if (data.ChoiceConfirmed && !data.ReadOnly && !data.DetailsUnavailable)
                Ignore(() => detailed = LoadGameplay(entry));
            var gameplay = detailed ?? new LocalShipRecords();
            var played = gameplay.GameplayDays.Values.Where(row => row.Date >= month && row.Date <= today).ToArray();
            long? GameplayCount(string key) => Sum(played.Select(row => row.Counts.GetValueOrDefault(key)));
            var models = inventory?.Ships.Where(ship => ship.RemovedAt is null)
                .Select(LocalShipRecords.Model).ToHashSet(StringComparer.Ordinal);
            var offShips = LocalShipRecords.IsComplete(inventory) ? gameplay.Instances
                .Where(pair => pair.Value.IsOwn && gameplay.Assignments.GetValueOrDefault(pair.Key) is null &&
                    models?.Contains(pair.Value.Model) == false).Select(pair => pair.Value).ToArray() : [];
            var offShipsTop = offShips.GroupBy(row => row.Model, StringComparer.Ordinal)
                .Select(group => new { model = GameShipNames.Find(group.Key)?.EnglishName ?? group.Key,
                    boardings = group.Sum(row => row.Boardings) })
                .OrderByDescending(row => row.boardings).ThenBy(row => row.model, StringComparer.Ordinal).Take(3).ToArray();
            return new {
                state = gameplay.GameplayDays.Count > 0 || gameplay.Instances.Count > 0 || data.Days.Count > 0 || hangar is not null || missions > 0 ||
                    data.OrganizationHistory.Count > 0 || data.Achievements.Count > 0 ? "ok" : "empty",
                readOnly = data.ReadOnly || data.DetailsUnavailable || !data.ChoiceConfirmed,
                playtime = new {
                    available = consent, since, backfilledBefore = data.BackfilledBefore,
                    weekSeconds = Duration(week, today), monthSeconds = Duration(month, today),
                    yearSeconds = Duration(year, today),
                    last30 = since is null ? null : Enumerable.Range(0, 30).Select(i => today.AddDays(i - 29))
                        .Select(date => new { date, seconds = Duration(date, date) ?? 0 }).ToArray(),
                    range = from is { } start && to is { } end ? new { from = start, to = end, seconds = Duration(start, end) } : null
                },
                month = new {
                    missions, quantumJumps = GameplayCount("quantumJumps"),
                    places = Nonzero(played.SelectMany(row => row.Places.Keys).Distinct(StringComparer.Ordinal).Count()),
                    ships = Nonzero(played.SelectMany(row => row.Ships).Distinct(StringComparer.Ordinal).Count()),
                    downs = GameplayCount("downs"), deaths = GameplayCount("deaths"),
                    othersShipBoardings = GameplayCount("othersShipBoardings"),
                    tradesBuy = Count("tradesBuy", month, today), tradesSell = Count("tradesSell", month, today),
                    ralliesStarted = Count("ralliesStarted", month, today), ralliesJoined = Count("ralliesJoined", month, today),
                    roomsCreated = Count("roomsCreated", month, today), roomsJoined = Count("roomsJoined", month, today),
                    roomSecondsEstimate = Count("roomSecondsEstimate", month, today), overlaySeconds = Count("overlaySeconds", month, today)
                },
                hangar = hangar is null ? null : new {
                    hangar.Ships, hangar.Models, hangar.ValueEstimate, currency = "USD", hangar.Basis,
                    deltaShips30d = data.Hangar.LastOrDefault(row => row.Date < hangarStart) is { } baseline
                        ? hangar.Ships - baseline.Ships : (int?)null,
                    added = data.Hangar.Where(row => row.Date >= hangarStart && row.Date <= today)
                        .SelectMany(row => row.Added.Select(model => new ModelChange(model, row.Date))).ToArray(),
                    removed = data.Hangar.Where(row => row.Date >= hangarStart && row.Date <= today)
                        .SelectMany(row => row.Removed.Select(model => new ModelChange(model, row.Date))).ToArray()
                },
                offShipsCount = LocalShipRecords.IsComplete(inventory) && detailed is not null ? (int?)offShips.Length : null,
                offShipsTop = offShipsTop.Length == 0 ? null : offShipsTop,
                import = new { running = entry.Import?.Running == true, lastFinished = data.LastImport }
            };
        }
    }

    private static long? Sum(IEnumerable<long> values)
    {
        var total = values.Sum();
        return total > 0 ? total : null;
    }

    internal object Import(BridgeAccountContext owner, string action, Func<bool> consent, Func<bool> current,
        string? path, string? handle, Func<Action, bool> commitWithConsent, CancellationToken requestToken = default, Func<Hangar.LocalHangarSnapshot?>? inventory = null,
        Func<bool>? gameRunning = null)
    {
        var mayStart = action == "start" && consent();
        var waiting = mayStart && gameRunning?.Invoke() == true;
        lock (_gate)
        {
            requestToken.ThrowIfCancellationRequested();
            if (!CanUse(owner, current)) return new { running = false, refused = "unavailable" };
            var entry = Get(owner);
            if (action == "cancel" && entry.Import is { Running: true } cancel) cancel.Stop.Cancel();
            if (action == "start")
            {
                if (!entry.Data.ChoiceConfirmed || entry.Data.ReadOnly || entry.Data.DetailsUnavailable)
                    return new { running = false, refused = "unavailable" };
                if (!entry.Data.Enabled) return new { running = false, refused = "off" };
                if (!mayStart) return new { running = false, refused = "consentMissing" };
                if (path is null || handle is null || !current()) return new { running = false, refused = "unavailable" };
                // A deliberately requested import can take over from a parked automatic job.
                if (gameRunning is null && entry.Import is { Running: true, WaitingForGame: true } parked)
                {
                    parked.Stop.Cancel();
                    entry.Import = null;
                }
                if (entry.Import?.Running != true)
                {
                    var seen = gameRunning is null ? null : PendingLogs(entry, path);
                    if (gameRunning is not null && seen is null) return new { running = false };
                    if (!waiting && !Begin(entry)) return new { running = false, refused = "off" };
                    var job = new ImportJob { WaitingForGame = waiting };
                    entry.Import = job;
                    var zone = _time.LocalTimeZone;
                    var now = _time.GetUtcNow();
                    var cutoff = entry.FirstLive ?? (entry.Data.FirstLiveDay is { } day
                        ? new DateTimeOffset(day.ToDateTime(TimeOnly.MinValue), TimeSpan.FromHours(14)) : now);
                    // Freeze a historical boundary before scanning so a live sample
                    // admitted during scanning cannot overlap the imported archive.
                    if (entry.Data.FirstLiveDay is null && entry.FirstLive is null)
                        cutoff = now - GameplayTimeAccumulator.MaximumSampleGap;
                    // Events are read from every finished log (receipts keep them
                    // single); only play time is split at the boundary.
                    var through = now - GameplayTimeAccumulator.MaximumSampleGap;
                    if (through < cutoff) through = cutoff;
                    void Run() => RunImport(owner, entry, job, path, handle, cutoff, through, zone, consent, current,
                        commitWithConsent, inventory, seen, gameRunning);
                    if (seen is null) _ = Task.Run(Run);
                    else StartCatchUpThread(job, Run);
                }
            }
            var status = entry.Import;
            return new { running = status?.Running == true, filesDone = status?.Done ?? 0,
                filesTotal = status?.Total ?? 0, filesSkipped = status?.DetailedFilesSkipped ?? 0,
                lastFinished = entry.Data.LastImport, refused = status?.Refused };
        }
    }

    // Finished logs already read, with the played interval each one gave. A log
    // never changes once archived, so only new ones are read again.
    internal sealed class CatchUpLogs(string file)
    {
        internal sealed record Row(DateTimeOffset? Start, DateTimeOffset? End);
        private readonly string _file = file;
        internal Dictionary<string, Row> Read { get; private set; } = new(StringComparer.OrdinalIgnoreCase);
        internal HashSet<string> Pending { get; } = new(StringComparer.OrdinalIgnoreCase);
        internal static string Key(string path, long length) => Path.GetFileName(path) + "|" + length;

        internal static CatchUpLogs Load(string file)
        {
            var logs = new CatchUpLogs(file);
            try
            {
                if (File.Exists(file) &&
                    System.Text.Json.JsonSerializer.Deserialize<Dictionary<string, Row>>(File.ReadAllText(file)) is { } rows)
                    logs.Read = new(rows, StringComparer.OrdinalIgnoreCase);
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException or System.Text.Json.JsonException) { }
            return logs;
        }

        internal void Save()
        {
            Directory.CreateDirectory(Path.GetDirectoryName(_file)!);
            File.WriteAllText(_file + ".tmp", System.Text.Json.JsonSerializer.Serialize(Read));
            File.Move(_file + ".tmp", _file, overwrite: true);
        }
    }

    private CatchUpLogs? PendingLogs(Entry entry, string path)
    {
        var backups = new DirectoryInfo(Path.Combine(Path.GetDirectoryName(path)!, "logbackups"));
        if (!backups.Exists) return null;
        var logs = CatchUpLogs.Load(Path.Combine(Path.GetFullPath(_root), "gameplay-records-v1",
            entry.Store.OwnerHash, "catchup.json"));
        // Keep the archive set paired with this job's frozen cutoff. A log rotated while
        // waiting belongs to the next request, which can see its full interval.
        foreach (var file in backups.EnumerateFiles("*.log"))
        {
            var key = CatchUpLogs.Key(file.Name, file.Length);
            if (!logs.Read.ContainsKey(key)) logs.Pending.Add(key);
        }
        return logs.Pending.Count == 0 ? null : logs;
    }

    internal void CatchUp(BridgeAccountContext owner, Func<bool> consent, Func<bool> current, string? path,
        string? handle, Func<Action, bool> commitWithConsent, Func<Hangar.LocalHangarSnapshot?>? inventory = null,
        Func<bool>? gameRunning = null) => Ignore(() =>
    {
        if (path is null || handle is null) return;
        Import(owner, "start", consent, current, path, handle, commitWithConsent, inventory: inventory,
            gameRunning: gameRunning ?? (() => false));
    });

    private void RunImport(BridgeAccountContext owner, Entry entry, ImportJob job, string path, string handle, DateTimeOffset cutoff,
        DateTimeOffset through, TimeZoneInfo zone, Func<bool> consent, Func<bool> current, Func<Action, bool> commitWithConsent, Func<Hangar.LocalHangarSnapshot?>? inventory,
        CatchUpLogs? seen, Func<bool>? gameRunning)
    {
        var intervals = new List<(DateTimeOffset Start, DateTimeOffset End)>();
        // Play time of logs read before still counts towards their days.
        foreach (var row in seen?.Read.Values ?? Enumerable.Empty<CatchUpLogs.Row>())
            if (row is { Start: { } from, End: { } to }) intervals.Add((from, to));
        var foundDetailed = false;
        void Check()
        {
            job.Stop.Token.ThrowIfCancellationRequested();
            if (!current() || !consent()) throw new OperationCanceledException();
        }
        void Commit(Action body)
        {
            var applied = false;
            var allowed = commitWithConsent(() =>
            {
                lock (_gate)
                {
                    job.Stop.Token.ThrowIfCancellationRequested();
                    if (!CanUse(owner, current) || !_entries.TryGetValue(owner, out var active) ||
                        !ReferenceEquals(active, entry) || !entry.Data.Enabled || entry.Data.ReadOnly || entry.Data.DetailsUnavailable) return;
                    body();
                    applied = true;
                }
            });
            if (seen is not null && (!allowed || !applied)) throw new OperationCanceledException();
        }

        void Batch(IReadOnlyList<GameplayRecordChange> changes)
        {
            foreach (var batch in changes.Chunk(512))
            {
                Check();
                foundDetailed = true;
                void Apply()
                {
                    if (_withInventory is null) entry.LastInventory = inventory?.Invoke();
                    WithInventory(entry, snapshot => AddGameplay(entry, batch, snapshot, zone, "import", token: job.Stop.Token));
                    SaveGameplay(entry);
                }
                if (seen is null) Commit(() => Ignore(Apply));
                else Commit(Apply);
            }
        }
        void ApplyTime()
        {
            AddUncoveredHistory(entry, intervals.Where(row => row.Start < cutoff)
                .Select(row => (row.Start, End: row.End < cutoff ? row.End : cutoff)), zone, cumulative: seen is not null);
            AddMissedPlayTime(entry, intervals, zone, Date(cutoff, zone));
        }
        void Completed(string file, long length, DateTimeOffset? start, DateTimeOffset? end)
        {
            Check();
            Commit(() =>
            {
                if (start is { } from && end is { } to)
                {
                    intervals.Add((from, to));
                    ApplyTime();
                    Changed(entry);
                    Save(entry);
                }
                // Every detail batch and the cumulative time must be durable before the cursor.
                var key = CatchUpLogs.Key(file, length);
                seen!.Read[key] = new(start, end);
                seen.Save();
                seen.Pending.Remove(key);
            });
        }
        void Progress(GameplayHistoryProgress progress)
        {
            Check();
            lock (_gate) (job.Done, job.Total, job.DetailedFilesSkipped) =
                (progress.ProcessedFiles, progress.TotalFiles, progress.DetailedFilesSkipped);
        }
        try
        {
            try
            {
                if (seen is null)
                    GameplayHistoryScanner.ScanIntervals(path, handle, through, job.Stop.Token, Progress,
                        (_, start, end) => intervals.Add((start, end)), zone, Batch);
                else
                    ScanCatchUp(entry, job, gameRunning!, Check, seen, checkpoints =>
                        GameplayHistoryScanner.ScanIntervals(path, handle, through, job.Stop.Token, Progress,
                            (_, _, _) => { }, zone, Batch, checkpoints), Completed);
            }
            // Nothing playable in the new logs still leaves them read.
            catch (GameplayTimeException error) when (error.Code == "gameplay.history_empty" &&
                (foundDetailed || seen is not null)) { }
            Check();
            Commit(() =>
            {
                if (seen is null) ApplyTime();
                if (job.DetailedFilesSkipped == 0)
                {
                    entry.Data.BackfilledBefore = Date(cutoff, zone);
                    entry.Data.LastImport = Today;
                }
                else job.Refused = "unavailable";
                Changed(entry);
                Ignore(() => { if (entry.Gameplay is { } records) entry.GameplayDirty |= records.IssueLabels(); });
                Save(entry);
            });
        }
        catch (OperationCanceledException) { }
        catch (GameplayTimeException error) { lock (_gate) job.Refused = error.Code == "gameplay.history_empty" ? "empty" : "unavailable"; }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or ArgumentException or InvalidOperationException)
        { lock (_gate) job.Refused = "unavailable"; }
        finally
        {
            lock (_gate)
            {
                job.Running = false;
                job.Stop.Dispose();
            }
        }
    }

    // From the first live day on, a day's finished logs may hold more time than
    // was sampled while the app ran. Raise history to cover it; never add twice.
    private static void AddMissedPlayTime(Entry entry,
        IEnumerable<(DateTimeOffset Start, DateTimeOffset End)> intervals, TimeZoneInfo zone, DateOnly from)
    {
        var logged = new Dictionary<DateOnly, long>();
        foreach (var (start, end) in MergeIntervals(intervals))
            foreach (var part in Split(start, end, (long)Math.Round((end - start).TotalSeconds), zone))
                if (part.Date >= from) logged[part.Date] = logged.GetValueOrDefault(part.Date) + part.Seconds;
        foreach (var (date, seconds) in logged)
        {
            var row = entry.Data.Days.Find(day => day.Date == date);
            var missed = seconds - (row?.Counts.GetValueOrDefault("playtime") ?? 0) -
                (row?.Counts.GetValueOrDefault("history") ?? 0);
            if (missed > 0) Add(entry.Data, date, "history", missed);
        }
    }

    private static void AddUncoveredHistory(Entry entry,
        IEnumerable<(DateTimeOffset Start, DateTimeOffset End)> intervals, TimeZoneInfo zone, bool cumulative)
    {
        const string coverageVersion = "utc-day-v1";
        var data = entry.Data;
        var covered = data.Receipts.Where(row => row.CoverageDigest == coverageVersion)
            .Select(row => row.Digest).ToHashSet(StringComparer.Ordinal);
        // W1 stored local day totals without durable interval boundaries. A
        // timezone change can shift the same second by up to two calendar days.
        var legacyDays = data.LegacyHistoryDays ??= data.Days
            .Where(row => row.Counts.GetValueOrDefault("history") > 0).Select(row => row.Date).ToArray();
        var uncertain = legacyDays.SelectMany(day => Enumerable.Range(-1, 3).Select(day.AddDays)).ToHashSet();
        var scanDays = new Dictionary<DateOnly, List<(DateTimeOffset Start, DateTimeOffset End)>>();
        foreach (var interval in MergeIntervals(intervals))
        {
            var start = interval.Start.ToUniversalTime();
            while (start < interval.End)
            {
                var utcDay = DateOnly.FromDateTime(start.UtcDateTime);
                var midnight = new DateTimeOffset(utcDay.AddDays(1).ToDateTime(TimeOnly.MinValue), TimeSpan.Zero);
                var end = midnight < interval.End ? midnight : interval.End;
                if (!scanDays.TryGetValue(utcDay, out var parts)) scanDays.Add(utcDay, parts = []);
                parts.Add((start, end));
                start = end;
            }
        }
        // A UTC receipt can already exist for the first file of a partly scanned day.
        // Retain that receipt and raise the local history floor from the whole known
        // union, using exactly the same UTC splits and rounding as a single pass.
        var totals = cumulative ? new Dictionary<DateOnly, long>() : null;
        foreach (var (day, parts) in scanDays)
        {
            if (uncertain.Contains(day)) continue;
            var digest = entry.Store.Digest(coverageVersion, day.DayNumber.ToString(System.Globalization.CultureInfo.InvariantCulture));
            var fresh = covered.Add(digest);
            if (!fresh && totals is null) continue;
            foreach (var (start, end) in parts)
            {
                var seconds = (long)Math.Round((end - start).TotalSeconds, MidpointRounding.AwayFromZero);
                foreach (var part in Split(start, end, seconds, zone))
                {
                    if (fresh) Add(data, part.Date, "history", part.Seconds);
                    if (totals is not null) totals[part.Date] = totals.GetValueOrDefault(part.Date) + part.Seconds;
                }
            }
            if (fresh) data.Receipts.Add(new(day, digest, CoverageDigest: coverageVersion));
        }
        if (totals is null) return;
        foreach (var (date, seconds) in totals)
        {
            var recorded = data.Days.Find(row => row.Date == date)?.Counts.GetValueOrDefault("history") ?? 0;
            if (seconds > recorded) Add(data, date, "history", seconds - recorded);
        }
    }

    private static IEnumerable<(DateTimeOffset Start, DateTimeOffset End)> MergeIntervals(
        IEnumerable<(DateTimeOffset Start, DateTimeOffset End)> intervals)
    {
        (DateTimeOffset Start, DateTimeOffset End)? pending = null;
        foreach (var next in intervals.OrderBy(row => row.Start).ThenBy(row => row.End))
        {
            if (pending is { } previous && next.Start <= previous.End)
                pending = (previous.Start, next.End > previous.End ? next.End : previous.End);
            else
            {
                if (pending is { } finished) yield return finished;
                pending = next;
            }
        }
        if (pending is { } last) yield return last;
    }
}
