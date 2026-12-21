using System.Globalization;
using StarBridge.HostRuntime.Hangar;
using StarBridge.HostRuntime.Presence;
using StarBridge.HostRuntime.Support;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Records;

internal sealed partial class LocalRecordsRuntime
{
    internal object Journal(BridgeAccountContext owner, bool history, string? month,
        Func<MissionRecordsSnapshot?> readMissions, Func<bool> current)
    {
        var today = Today;
        var start = new DateOnly(today.Year, today.Month, 1);
        if (month is not null && (month.Length != 7 || !DateOnly.TryParseExact(month + "-01", "yyyy-MM-dd",
                CultureInfo.InvariantCulture, DateTimeStyles.None, out start)))
            return new { state = "unavailable" };

        try
        {
            JournalIndex index;
            lock (_gate)
            {
                if (!CanUse(owner, current)) return new { state = "unavailable" };
                // Get can persist an inherited choice. LoadGameplay schedules projection repairs.
                // Use an unleased reader and include live, unflushed data without changing either cache.
                using var reader = new LocalRecordsStore(_root, owner);
                _entries.TryGetValue(owner, out var entry);
                var data = entry is { Writable: true } ? entry.Data :
                    reader.ReadForInstalledAccount(persistInheritance: false);
                if (data.SetupChoiceUnconfirmed) return new { state = "confirmationRequired" };
                if (data.ChoiceConfirmed && !data.Enabled) return new { state = "off" };
                if (!data.ChoiceConfirmed || data.ReadOnly || data.DetailsUnavailable)
                    return new { state = "unavailable" };

                var gameplay = entry?.Gameplay ?? reader.ReadShips();
                index = new JournalIndex(today, data, gameplay, readMissions(), _time.LocalTimeZone);
            }
            index.CalculateHighlights();
            var result = history ? index.History() : index.Month(start);
            lock (_gate)
            {
                if (!CanUse(owner, current)) return new { state = "unavailable" };
                if (!history && result is Dictionary<string, object?> reply &&
                    _entries.GetValueOrDefault(owner)?.Import is
                        { Running: true, WaitingForGame: true, Stop.IsCancellationRequested: false })
                    reply["backfill"] = "waitingForGame";
                return result;
            }
        }
        catch (OverflowException) { return new { state = "unavailable" }; }
    }

    private sealed record ShipFigures(long SecondsEstimate, long Boardings, long Destroyed);
    private sealed record JournalShip(string ModelId, int ActiveDays, long? SecondsEstimate, long? Boardings,
        long? Destroyed, DateOnly FirstKnownDrive, bool Partial);
    private sealed record JournalStar(string Kind, string? SubjectId, long? Value);
    private sealed record JournalMoment(string Id, DateOnly Date, string Kind, string? SubjectId, long? Value);
    private sealed record JournalShipDisplay(string Name, string EnglishName, string? Image, string? Thumbnail);
    private sealed record JournalPlaceDisplay(string Name, string EnglishName, string? Art);

    private sealed class JournalDay(DateOnly date)
    {
        internal DateOnly Date { get; } = date;
        internal long? PlaySeconds, Missions, QuantumJumps, Downs, ShipsDestroyed;
        internal bool Login, HasGameplay, Complete;
        internal bool Active => PlaySeconds > 0 || HasGameplay || Missions > 0;
        internal string[] ShipIds = [];
        internal readonly Dictionary<string, ShipFigures> Figures = new(StringComparer.Ordinal);
        internal readonly SortedDictionary<string, long> Places = new(StringComparer.Ordinal);
        internal readonly List<string> Added = [];
        internal readonly List<string> Earned = [];
        internal JournalStar? Star;
        internal readonly List<JournalMoment> Moments = [];
    }

    // Only copy journal fields. No account, inventory, instance or receipt objects leave the lock.
    private sealed class JournalIndex
    {
        private readonly DateOnly _today;
        private readonly SortedDictionary<DateOnly, JournalDay> _days = [];
        private readonly Dictionary<string, DateOnly> _firstDrive = new(StringComparer.Ordinal);
        private readonly Dictionary<string, DateOnly> _firstVisit = new(StringComparer.Ordinal);
        private readonly DateOnly? _shipHoursSince;

        private JournalDay Day(DateOnly date)
        {
            if (!_days.TryGetValue(date, out var day)) _days.Add(date, day = new(date));
            return day;
        }

        private static void First(Dictionary<string, DateOnly> dates, string id, DateOnly date)
        {
            if (!dates.TryGetValue(id, out var first) || date < first) dates[id] = date;
        }

        private static bool Code(string? id) => id is { Length: > 0 and <= 128 } &&
            id.All(c => char.IsAsciiLetterOrDigit(c) || c is '_' or '-');

        // Old snapshots can still have display markers. Do not run the mutating
        // NormalizeStoredPlaces repair, or require a catalog to read a retained code.
        private static bool PlaceCode(string id) => Code(id) &&
            !id.StartsWith("EntityMarker_", StringComparison.OrdinalIgnoreCase) &&
            !id.StartsWith("PartyMemberMarker_", StringComparison.OrdinalIgnoreCase);

        internal JournalIndex(DateOnly today, RecordsSnapshot data, LocalShipRecords gameplay,
            MissionRecordsSnapshot? missions, TimeZoneInfo zone)
        {
            _today = today;
            foreach (var row in data.Days.Where(row => row.Date <= today))
            {
                var seconds = checked(row.Counts.GetValueOrDefault("playtime") + row.Counts.GetValueOrDefault("history"));
                if (seconds > 0) Day(row.Date).PlaySeconds = seconds;
            }
            // First dates may predate the retained daily window.
            foreach (var ship in gameplay.Instances.Values.Concat(gameplay.Others.Values))
                if (ship.FirstDriven is { } first && Code(ship.Model)) First(_firstDrive, ship.Model, first);
            foreach (var (id, date) in gameplay.FirstVisits)
                if (PlaceCode(id)) First(_firstVisit, id, date);
            foreach (var row in gameplay.GameplayDays.Values.Where(row => row.Date <= today))
            {
                var day = Day(row.Date);
                day.HasGameplay = true;
                day.Login = row.Counts.GetValueOrDefault("login") > 0;
                day.QuantumJumps = Positive(row.Counts.GetValueOrDefault("quantumJumps"));
                day.Downs = Positive(row.Counts.GetValueOrDefault("downs"));
                // A boarding alone (including as passenger) does not establish a drive.
                day.ShipIds = row.Ships.Where(Code).Order(StringComparer.Ordinal).ToArray();
                foreach (var model in day.ShipIds) First(_firstDrive, model, row.Date);
                foreach (var (id, visit) in row.Places)
                {
                    if (!PlaceCode(id) || visit.Visits <= 0) continue;
                    day.Places[id] = visit.Visits;
                    First(_firstVisit, id, visit.First < row.Date ? visit.First : row.Date);
                }
                if (row.ShipBreakdown is { } detail)
                {
                    if (_shipHoursSince is null || row.Date < _shipHoursSince) _shipHoursSince = row.Date;
                    day.Complete = detail.Complete;
                    foreach (var (model, ship) in detail.Models)
                        day.Figures[model] = new(ship.SecondsEstimate, ship.Boardings, ship.OwnDestroyed);
                }
                // The same destruction can appear in both the older reason counts and model detail.
                var byReason = row.Counts.Where(pair => pair.Key.StartsWith("destroy:", StringComparison.Ordinal))
                    .Sum(pair => pair.Value);
                day.ShipsDestroyed = Positive(Math.Max(byReason, day.Figures.Values.Sum(ship => ship.Destroyed)));
            }
            foreach (var mission in missions?.Records ?? [])
            {
                var date = Date(mission.CompletedAt, zone);
                if (date > today) continue;
                var day = Day(date);
                day.Missions = (day.Missions ?? 0) + 1;
            }
            foreach (var row in data.Achievements)
                if (row.Date is { } date && date <= today && row.Achievement is { } id && ValidId(id))
                    Day(date).Earned.Add(id);
            foreach (var row in data.Hangar.Where(row => row.Basis == "recorded" && row.Date <= today))
                foreach (var name in row.Added ?? [])
                    if (LocalShipRecords.Model(name) is { } model && Code(model)) Day(row.Date).Added.Add(model);
        }

        private static long? Positive(long value) => value > 0 ? value : null;
        private static string MonthKey(DateOnly date) => date.ToString("yyyy-MM", CultureInfo.InvariantCulture);

        // Walk the retained calendar once, before selecting a month or applying history limits.
        // The first qualifying event in each day wins the star, including star-only returns.
        internal void CalculateHighlights()
        {
            var previousDrives = new Dictionary<string, DateOnly>(StringComparer.Ordinal);
            var visits = new Dictionary<string, (int Last, int Length)>(StringComparer.Ordinal);
            int? lastOnline = null;
            var online = 0;
            var knownDays = 0;
            long record = 0;
            foreach (var day in _days.Values)
            {
                var date = day.Date;
                void Add(string kind, string? subject = null, long? value = null)
                {
                    day.Star ??= new(kind, subject, value);
                    var id = date.ToString("yyyyMMdd", CultureInfo.InvariantCulture) + ":" + kind +
                        (subject is null ? "" : ":" + subject);
                    day.Moments.Add(new(id, date, kind, subject, value));
                }

                foreach (var id in day.Places.Keys)
                    if (_firstVisit[id] == date) Add("firstPlace", id);
                foreach (var model in day.ShipIds)
                    if (_firstDrive[model] == date) Add("firstShip", model);
                foreach (var model in day.ShipIds)
                {
                    if (previousDrives.TryGetValue(model, out var previous) && date.DayNumber - previous.DayNumber > 30)
                        day.Star ??= new("returnShip", model, date.DayNumber - previous.DayNumber);
                    previousDrives[model] = date;
                }
                foreach (var group in day.Added.Order(StringComparer.Ordinal).GroupBy(id => id))
                    Add("shipAdded", group.Key, group.Count() > 1 ? group.Count() : null);
                foreach (var id in day.Earned.Distinct(StringComparer.Ordinal).Order(StringComparer.Ordinal))
                    Add("achievement", id);
                foreach (var id in day.Places.Keys)
                {
                    var prior = visits.GetValueOrDefault(id);
                    var length = prior.Last == date.DayNumber - 1 ? prior.Length + 1 : 1;
                    visits[id] = (date.DayNumber, length);
                    if (length >= 3) Add("streakPlace", id, length);
                }
                if (day.Login || day.PlaySeconds > 0)
                {
                    online = lastOnline == date.DayNumber - 1 ? online + 1 : 1;
                    lastOnline = date.DayNumber;
                    if (online == 7) Add("streakOnline", value: online);
                }
                if (day.PlaySeconds is { } seconds)
                {
                    if (knownDays >= 7 && seconds > record) Add("longestDay", value: seconds);
                    record = Math.Max(record, seconds);
                    knownDays++;
                }
            }
        }

        private static JournalMoment[] Highlights(JournalDay[] days)
        {
            // Reserve the leading moment for each date before filling the remaining slots.
            var newest = days.Reverse().Where(d => d.Moments.Count > 0).ToArray();
            return newest.Select(d => d.Moments[0]).Concat(newest.SelectMany(d => d.Moments.Skip(1)))
                .Take(200).OrderByDescending(m => m.Date).ToArray();
        }

        private IEnumerable<JournalShip> Ships(JournalDay[] days)
        {
            var partial = days.Any(day => !day.Complete);
            var figures = days.SelectMany(day => day.Figures).ToLookup(pair => pair.Key, pair => pair.Value,
                StringComparer.Ordinal);
            return days.SelectMany(day => day.ShipIds).GroupBy(id => id, StringComparer.Ordinal)
                .Select(group =>
                {
                    var rows = figures[group.Key];
                    var known = rows.Any();
                    return new JournalShip(group.Key, group.Count(),
                        known ? rows.Sum(row => row.SecondsEstimate) : null,
                        known ? rows.Sum(row => row.Boardings) : null,
                        known ? rows.Sum(row => row.Destroyed) : null,
                        _firstDrive[group.Key], partial || !known);
                })
                .OrderByDescending(ship => ship.SecondsEstimate).ThenByDescending(ship => ship.ActiveDays)
                .ThenBy(ship => ship.ModelId, StringComparer.Ordinal);
        }

        private static JournalShipDisplay ShipDisplay(string id)
        {
            var game = GameShipNames.Find(id);
            var ship = game is null ? HangarShipNames.Lookup(id) : HangarShipNames.Lookup(id, game.EnglishName);
            var english = game?.EnglishName ?? ship.EnglishName ??
                (GameplayLogObservation.LogShipClass.IsMatch(id) ? id[(id.IndexOf('_') + 1)..].Replace('_', ' ') : id);
            var name = game?.ChineseName is { Length: > 0 } chinese ? chinese :
                ship.ChineseName is { Length: > 0 } translated ? translated : english;
            return new(name, english, HangarShipNames.Image(ship.ImageKey), HangarShipNames.Thumbnail(ship.ImageKey));
        }

        private static JournalPlaceDisplay PlaceDisplay(string id)
        {
            var place = GameLogSessionTracker.FindSharedLocationName(id);
            var english = place?.EnglishName ?? id;
            // Only canonical ancestry establishes artwork. Display aliases alone are insufficient.
            var city = GameLogSessionTracker.FindSharedLocationCity(id);
            var art = city is "area18" or "grimhex" or "levski" or "lorville" or "new-babbage" or "orison" ? city : null;
            return new(place?.ChineseName ?? english, english, art);
        }

        internal Dictionary<string, object?> Month(DateOnly start)
        {
            var month = MonthKey(start);
            var days = _days.Values.Where(d => d.Date.Year == start.Year && d.Date.Month == start.Month).ToArray();
            var longest = days.Where(d => d.PlaySeconds.HasValue).MaxBy(d => d.PlaySeconds);
            var elapsedDays = Math.Clamp(_today.DayNumber - start.DayNumber + 1, 0,
                DateTime.DaysInMonth(start.Year, start.Month));
            var moments = Highlights(days);
            var visible = moments.Select(m => m.Id).ToHashSet(StringComparer.Ordinal);
            // The daily IDs include every ranked row, even beyond the top 200.
            // Hangar additions can appear only as a visible moment or star.
            var models = days.SelectMany(d => d.ShipIds).ToHashSet(StringComparer.Ordinal);
            var places = days.SelectMany(d => d.Places.Keys).ToHashSet(StringComparer.Ordinal);
            void IncludeSubject(string kind, string? id)
            {
                if (id is null) return;
                if (kind is "firstShip" or "returnShip" or "shipAdded") models.Add(id);
                if (kind is "firstPlace" or "streakPlace") places.Add(id);
            }
            foreach (var moment in moments) IncludeSubject(moment.Kind, moment.SubjectId);
            foreach (var day in days)
                if (day.Star is { } star) IncludeSubject(star.Kind, star.SubjectId);
            return new()
            {
                ["state"] = days.Length == 0 ? "empty" : "ok", ["month"] = month, ["today"] = _today,
                // Dated achievements or hangar rows can predate recording; they do not start it.
                ["firstRecordedDate"] = _days.Values.FirstOrDefault(d => d.PlaySeconds > 0 || d.HasGameplay)?.Date,
                ["shipHoursSince"] = _shipHoursSince,
                ["totals"] = new
                {
                    playSeconds = Sum(days.Select(d => d.PlaySeconds ?? 0)), activeDays = Nonzero(days.Count(d => d.Active)),
                    elapsedDays, longestDay = longest is null ? null : new { longest.Date, seconds = longest.PlaySeconds },
                    missions = Sum(days.Select(d => d.Missions ?? 0)), achievements = Positive(days.Sum(d => d.Earned.Count)),
                    quantumJumps = Sum(days.Select(d => d.QuantumJumps ?? 0)), downs = Sum(days.Select(d => d.Downs ?? 0)),
                    shipsDestroyed = Sum(days.Select(d => d.ShipsDestroyed ?? 0))
                },
                ["days"] = days.Select(d => new
                {
                    d.Date, d.PlaySeconds, d.ShipIds, placeIds = d.Places.Keys.ToArray(), d.Missions,
                    achievements = Positive(d.Earned.Count), d.Downs, d.ShipsDestroyed, d.Star,
                    momentIds = d.Moments.Select(m => m.Id).Where(visible.Contains).ToArray()
                }).ToArray(),
                ["ships"] = Ships(days).Take(200).ToArray(),
                ["places"] = days.SelectMany(d => d.Places).GroupBy(pair => pair.Key, StringComparer.Ordinal)
                    .Select(group => new { placeId = group.Key, visits = group.Sum(pair => pair.Value),
                        firstKnownVisit = _firstVisit[group.Key] })
                    .OrderByDescending(place => place.visits).ThenBy(place => place.placeId, StringComparer.Ordinal)
                    .Take(200).ToArray(),
                ["moments"] = moments,
                ["shipCatalog"] = models.ToDictionary(id => id, ShipDisplay, StringComparer.Ordinal),
                ["placeCatalog"] = places.ToDictionary(id => id, PlaceDisplay, StringComparer.Ordinal)
            };
        }

        internal object History()
        {
            var months = _days.Values.GroupBy(d => MonthKey(d.Date))
                .Where(group => group.Any(d => d.Active)).Reverse().Take(120).Select(group =>
            {
                var days = group.ToArray();
                return new
                {
                    month = group.Key, playSeconds = Sum(days.Select(d => d.PlaySeconds ?? 0)),
                    activeDays = days.Count(d => d.Active), topModelId = Ships(days).FirstOrDefault()?.ModelId,
                    momentCount = days.Sum(d => d.Moments.Count)
                };
            }).ToArray();
            var shipCatalog = months.Select(m => m.topModelId).OfType<string>().Distinct(StringComparer.Ordinal)
                .ToDictionary(id => id, ShipDisplay, StringComparer.Ordinal);
            return new { state = months.Length == 0 ? "empty" : "ok", months, shipCatalog };
        }
    }
}
