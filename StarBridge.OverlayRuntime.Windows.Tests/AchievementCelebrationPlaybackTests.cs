using StarBridge.HostRuntime.Achievements;
using StarBridge.HostRuntime.Notifications;
using StarBridge.Core.Achievements;
using StarBridge.NativeBridge;
using System.IO;
using StarBridge.OverlayRuntime.Windows;

internal static class AchievementCelebrationPlaybackTests
{
    private sealed class Surface : IAchievementCelebrationSurface
    {
        public double EntryMilliseconds { get; init; } = 760;
        public double LifetimeMilliseconds => 5980;
        public bool IsVisible { get; private set; }
        internal double Elapsed;
        internal bool Disposed;
        internal bool FailShow;
        internal bool FailDispose;
        internal int Remaining;
        public void Show() { if (FailShow) throw new InvalidOperationException("Synthetic show race"); IsVisible = true; }
        public void Hide() => IsVisible = false;
        public void Advance(double elapsed, int remaining) { Elapsed = elapsed; Remaining = remaining; }
        public void UpdatePosition() { }
        public void Dispose() { Disposed = true; Hide(); if (FailDispose) throw new IOException("Synthetic dispose failure"); }
    }
    private static void PlaysTheDisplayedQuality()
    {
        var earnedAt = DateTimeOffset.UnixEpoch.AddDays(1);
        var cases = new (AchievementCelebration Notice, AchievementQuality Quality)[]
        {
            (new("first-entry", earnedAt, 1, () => true), AchievementQuality.Steel),
            (new("journey-stanton", earnedAt, 1, () => true), AchievementQuality.Cyan),
            (new("hangar-home", earnedAt, 1, () => true, Rank: 5), AchievementQuality.Gold),
            (new("scm-1", earnedAt, 1, () => true, DisplayName: "\u661f\u9645\u5723\u8bde\uff01") { ScmType = "HOLIDAY" }, AchievementQuality.Gold)
        };
        var received = new List<AchievementQuality?>();
        using var playback = new AchievementCelebrationPlayback(_ => new Surface(), () => true,
            (notice, current) => NativeAchievementCelebrationRuntime.PlayNotice(notice, current, (quality, owns) =>
            {
                if (!owns()) return false;
                received.Add(quality);
                return true;
            }), () => { });

        foreach (var (notice, _) in cases) playback.Submit(notice);
        for (var i = 0; i < 300; i++) playback.Advance(100);

        var expected = cases.Select(item => (AchievementQuality?)item.Quality);
        Require(received.SequenceEqual(expected) && received.SequenceEqual(cases.Select(item =>
            (AchievementQuality?)AchievementQualityPolicy.Resolve(
                item.Notice.AchievementId, item.Notice.Rank, item.Notice.DisplayName, item.Notice.ScmType).Quality)),
            "Queued playback receives each card's Core quality in presentation order");
    }

    internal static void Run()
    {
        PlaysTheDisplayedQuality();
        ReminderPreferences();
        CornerPlacement();
        var current = true; var allowed = true; var calls = 0; var plays = 0; var stops = 0;
        var surfaces = new List<Surface>();
        using var playback = new AchievementCelebrationPlayback(_ =>
        {
            calls++;
            var surface = new Surface(); surfaces.Add(surface);
            if (calls == 1) allowed = false; // Windows switched desktops during hidden HWND creation.
            return surface;
        }, () => allowed, (_, check) => { if (!check()) return false; plays++; return true; }, () => stops++);
        var notice = new AchievementCelebration("first-entry", DateTimeOffset.UnixEpoch.AddDays(1), 1, () => current);
        playback.Submit(notice); playback.Advance(250);
        Require(!playback.HasActive && surfaces[0].Disposed && plays == 0,
            "Desktop transition before show disposes the hidden surface and emits no sound");
        allowed = true; playback.Advance(250);
        Require(calls == 2 && playback.HasActive && plays == 1,
            "A desktop race retains the earned notice for unlock instead of dropping it");
        playback.Advance(600);
        allowed = false; playback.Advance(16);
        Require(!surfaces[1].IsVisible && stops == 1, "Lock hides the card and stops its soundtrack");
        playback.Advance(100000);
        allowed = true; playback.Advance(250);
        Require(surfaces[1].IsVisible && surfaces[1].Elapsed == 0 && plays == 2,
            "An interrupted entrance restarts the same presentation with its full soundtrack");
        for (var i = 0; i < 20; i++) playback.Advance(100); // Beyond the complete 1.65-second sound.
        allowed = false; playback.Advance(16);
        allowed = true; playback.Advance(250);
        Require(surfaces[1].Elapsed == 2000 && plays == 2,
            "Unlock during the readable hold preserves remaining time without replaying completed sound");
        playback.Advance(100000); // A sleeping or stalled dispatcher must not consume the entire hold.
        Require(playback.HasActive && surfaces[1].Elapsed == 2000,
            "Long scheduling gaps do not silently expire the achievement");
        playback.Advance(16);
        current = false; playback.Advance(16);
        Require(!playback.HasActive && surfaces[1].Disposed, "Account expiry clears presentation even when desktop is blocked");
        SerialAndFailure();
        SeriesQueue();
        BacklogTiming();
        FreshPriority();
        BacklogRestart();
        ResumeTickKeepsShortGap();
        FailureOwnership();
        GlassCompletion();
        Placement();
        Console.WriteLine("PASS achievement playback: desktop race, locked entrance/hold, suspend and account expiry");
    }
    private static AchievementCelebration OwnCard(string key, int day, bool backlog, Action? presented = null)
    {
        var (id, rank) = OwnAchievementCelebrationStore.Card(key)!.Value;
        return new(id, DateTimeOffset.UnixEpoch.AddDays(day), 1, () => true, rank, Receipt: "own:" + key)
            { Backlog = backlog, Presented = presented };
    }

    private static void Tick(AchievementCelebrationPlayback playback, double milliseconds)
    {
        while (milliseconds > 0)
        {
            var step = Math.Min(milliseconds, 1000);
            playback.Advance(step);
            milliseconds -= step;
        }
    }

    private static void BacklogTiming()
    {
        foreach (var (startForeground, endForeground, gap) in new[]
        {
            (true, true, 30_000), (false, false, 220), (true, false, 220), (false, true, 30_000)
        })
        {
            var foreground = startForeground;
            var allowed = true;
            var shown = new List<string>();
            var presented = 0;
            using var playback = new AchievementCelebrationPlayback(card =>
            {
                shown.Add(card.AchievementId);
                return new Surface();
            }, () => allowed, (_, check) => check(), () => { }, gameForeground: () => foreground);
            playback.Submit(OwnCard("journey-levski", 2, true));
            playback.Submit(OwnCard("first-entry", 1, true, () => presented++));
            playback.Advance(0);
            Tick(playback, 2000);
            allowed = false;
            Tick(playback, 40_000);
            Require(presented == 0, "An inactive desktop contributes no visible dwell");
            allowed = true;
            playback.Advance(250);
            Tick(playback, 3980);
            Require(presented == 1 && shown.SequenceEqual(["first-entry"]),
                "Only complete visible dwell marks the oldest backlog card");
            Tick(playback, 100);
            foreground = endForeground;
            allowed = false;
            Tick(playback, 40_000);
            allowed = true;
            playback.Advance(0);
            Tick(playback, gap - 101);
            Require(shown.Count == 1, "Pause time never shortens the gap and the last foreground state controls spacing");
            Tick(playback, 1);
            Require(shown.SequenceEqual(["first-entry", "journey-levski"]), $"Backlog advances at {gap} ms");
        }
    }

    // R1 P2-2: the tick that crosses an unlock does not spend an own card's short gap.
    private static void ResumeTickKeepsShortGap()
    {
        var allowed = true;
        var shown = new List<string>();
        var presented = 0;
        using var playback = new AchievementCelebrationPlayback(card =>
        {
            shown.Add(card.AchievementId);
            return new Surface();
        }, () => allowed, (_, check) => check(), () => { }, gameForeground: () => false);
        playback.Submit(OwnCard("first-entry", 1, true, () => presented++));
        playback.Submit(OwnCard("journey-levski", 2, true));
        playback.Advance(0);
        Tick(playback, 5980);
        Require(presented == 1 && shown.Count == 1, "The first backlog card completes its dwell");
        allowed = false;
        playback.Advance(16);
        allowed = true;
        playback.Advance(250);
        Require(shown.Count == 1, "A resume tick longer than the remaining gap does not start the next card");
        Tick(playback, 220);
        Require(shown.SequenceEqual(["first-entry", "journey-levski"]), "The full short gap follows the unlock");
    }

    private static void FreshPriority()
    {
        var started = new List<string>();
        using var playback = new AchievementCelebrationPlayback(card =>
        {
            started.Add(card.AchievementId);
            return new Surface();
        }, () => true, (_, check) => check(), () => { }, gameForeground: () => true);
        playback.Submit(OwnCard("first-entry", 1, true));
        playback.Submit(OwnCard("journey-levski", 2, true));
        playback.Advance(0);
        playback.Submit(OwnCard("journey-pyro-all", 4, false));
        playback.Submit(OwnCard("journey-pyro-majors", 3, false));
        Tick(playback, 5979);
        Require(started.SequenceEqual(["first-entry"]) && playback.HasActive, "Fresh receipts never interrupt the active backlog card");
        Tick(playback, 1);
        Tick(playback, 220);
        Require(started.SequenceEqual(["first-entry", "journey-pyro-majors"]), "Fresh receipts take priority by earned time without the 30-second delay");
        Tick(playback, 5980);
        Tick(playback, 220);
        Require(started.SequenceEqual(["first-entry", "journey-pyro-majors", "journey-pyro-all"]),
            "All fresh receipts precede the next backlog card");
        Tick(playback, 5980);
        Tick(playback, 30_000 - 2 * (5980 + 220));
        Require(started.Last() == "journey-levski", "The interrupted backlog schedule resumes");
    }

    private static void BacklogRestart()
    {
        var root = Path.Combine(Path.GetTempPath(), "sb-playback-own-" + Guid.NewGuid().ToString("N"));
        var account = new BridgeAccountContext("fixture", "scm", "synthetic-twenty-backlog");
        var keys = HangarAchievementPolicy.Ids.SelectMany(id => Enumerable.Range(1, 5).Select(rank => $"{id}-{rank}"))
            .Concat(JourneyAchievementPolicy.AwardIds).Take(20).ToArray();
        var firstStart = new List<string>();
        var secondStart = new List<string>();
        AchievementCelebrationPlayback OpenPlayback(List<string> started) => new(card =>
        {
            started.Add(card.Receipt!);
            return new Surface();
        }, () => true, (_, check) => check(), () => { });
        try
        {
            var store = new OwnAchievementCelebrationStore(root);
            for (var index = 0; index < keys.Length; index++)
                store.RecordEarned(account, new(keys[index], DateTimeOffset.UnixEpoch.AddDays(index + 1)), [], () => true);
            using (var playback = OpenPlayback(firstStart))
            using (var delivery = new AchievementCelebrationDelivery(() => (account, 1), ownStore: new(root)))
            {
                delivery.Configure(new PlaybackSink(playback));
                playback.Advance(0);
                for (var index = 0; index < 6; index++)
                {
                    Tick(playback, 5980);
                    Tick(playback, 220);
                }
                Tick(playback, 2000);
                Require(keys.Length == 20 && firstStart.SequenceEqual(keys.Take(7).Select(key => "own:" + key)) &&
                    store.Read(account).Seen.Length == 6 && store.Read(account).Pending.Length == 14,
                    "Closing during the seventh card saves the six completed presentations");
            }
            using var restarted = OpenPlayback(secondStart);
            using var rebuilt = new AchievementCelebrationDelivery(() => (account, 2), ownStore: new(root));
            rebuilt.Configure(new PlaybackSink(restarted));
            restarted.Advance(0);
            for (var index = 6; index < keys.Length; index++)
            {
                Tick(restarted, 5980);
                Tick(restarted, 220);
            }
            Require(secondStart.SequenceEqual(keys.Skip(6).Select(key => "own:" + key)) &&
                store.Read(account).Seen.Length == 20 && store.Read(account).Pending.Length == 0,
                "Recreated host and playback resume the seventh through twentieth cards, in order");
        }
        finally { if (Directory.Exists(root)) Directory.Delete(root, true); }
    }

    private sealed class PlaybackSink(AchievementCelebrationPlayback playback) : IAchievementCelebrationSink
    {
        public void Submit(AchievementCelebration notice) => playback.Submit(notice);
        public void Clear() => playback.Clear();
    }
    private static void GlassCompletion()
    {
        var at = DateTimeOffset.UnixEpoch;
        foreach (var (rarity, entry) in new[] { ((string?)null, 760), ("COMMON", 760), ("RARE", 820), ("EPIC", 1100) })
        foreach (var reduced in new[] { false, true })
        {
            var allowed = true;
            var presented = 0;
            var surface = new GlassSurface(reduced ? 0 : entry, reduced ? 4500 : entry + 4800);
            using var playback = new AchievementCelebrationPlayback(_ => surface, () => allowed, (_, check) => check(), () => { });
            playback.Submit(new("scm-1", at, 1, () => true, DisplayName: "SCM fixture")
                { RarityTier = rarity, Presented = () => presented++ });
            playback.Advance(0);
            void Tick(double duration)
            {
                while (duration > 0)
                {
                    var step = Math.Min(duration, 100);
                    playback.Advance(step);
                    duration -= step;
                }
            }
            void LockAndResume()
            {
                allowed = false; playback.Advance(20);
                allowed = true; playback.Advance(20);
            }

            if (!reduced)
            {
                Tick(entry - 1);
                LockAndResume();
                Require(surface.Elapsed == 0 && presented == 0, $"Interrupted {rarity} entry restarts before its own threshold");
            }
            Tick(reduced ? 300 : entry);
            LockAndResume();
            Require(surface.Elapsed == (reduced ? 300 : entry), "A settled card resumes without resetting visible time");
            Tick(surface.LifetimeMilliseconds - surface.Elapsed - 1);
            LockAndResume();
            Require(surface.IsVisible && presented == 0, "Interrupted exit or reduced-motion hold cannot acknowledge early");
            Tick(1);
            Require(!surface.IsVisible && presented == 1, "Acknowledgement happens at the end of the complete visible timeline");
            playback.Clear();
            Require(presented == 1, "Clear never acknowledges a second time");
        }
        Console.WriteLine("PASS G1 playback: exact entry, pause, hold and exit-completion boundaries in eight configurations");
    }

    private sealed class GlassSurface(double entry, double lifetime) : IAchievementCelebrationSurface
    {
        public double EntryMilliseconds => entry;
        public double LifetimeMilliseconds => lifetime;
        public bool IsVisible { get; private set; }
        internal double Elapsed { get; private set; }
        public void Show() => IsVisible = true;
        public void Hide() => IsVisible = false;
        public void Advance(double elapsed, int remaining) => Elapsed = elapsed;
        public void UpdatePosition() { }
        public void Dispose() => Hide();
    }
    private static void FailureOwnership()
    {
        var activity = new AchievementCelebrationActivity();
        var current = true; var failCreate = true; var stops = 0;
        var notice = new AchievementCelebration("first-entry", DateTimeOffset.UnixEpoch.AddDays(1), 1, () => current);
        var surfaces = new List<Surface>();
        using var playback = new AchievementCelebrationPlayback(_ => {
            if (failCreate) return null;
            var surface = new Surface { FailDispose = true }; surfaces.Add(surface); return surface;
        }, () => true, (_, check) => check(), () => { stops++; throw new IOException("Synthetic stop failure"); }, activity);
        playback.Submit(notice with { Receipt = "synthetic-retry-receipt" });
        playback.Submit(notice with { Receipt = "synthetic-retry-receipt" });
        for (var i = 0; i < 8; i++) playback.Advance(250);
        Require(!activity.IsActive && !playback.HasActive, "Persistent create failure releases Activity while retaining the receipt");
        failCreate = false; playback.Advance(250);
        Require(activity.IsActive && playback.HasActive && surfaces[0].Remaining == 0, "Successful retry reacquires Activity and deduplicates its receipt");
        playback.Clear();
        Require(!activity.IsActive && !playback.HasActive && stops == 1 && surfaces[0].Disposed,
            "Clear isolates dispose and stop failures and always releases Activity");
        playback.Submit(notice); playback.Advance(250); current = false; playback.Advance(16);
        Require(!activity.IsActive && !playback.HasActive && stops == 2, "Account invalidation releases Activity despite failing cleanup");
        current = true; playback.Submit(notice); playback.Advance(250); playback.Dispose();
        Require(!activity.IsActive && !playback.HasActive && stops == 3, "Dispose always releases Activity despite both cleanup failures");
        Console.WriteLine("PASS R3 FailureOwnership: persistent create failure, cleanup faults, account invalidation");
    }
    private static void SeriesQueue()
    {
        var current = true;
        var activity = new AchievementCelebrationActivity();
        var transitions = new List<bool>(); activity.Changed += transitions.Add;
        var notices = new List<AchievementCelebration>();
        var surfaces = new List<Surface>();
        using var playback = new AchievementCelebrationPlayback(notice =>
        {
            notices.Add(notice); var surface = new Surface(); surfaces.Add(surface); return surface;
        }, () => true, (_, check) => check(), () => { }, activity);
        var first = new AchievementCelebration("hangar-home", DateTimeOffset.UnixEpoch.AddDays(1), 1, () => current, 1);
        playback.Submit(first);
        playback.Submit(first with { Rank = 2 });
        playback.Submit(first with { AchievementId = "hangar-paths", Rank = 1 });
        playback.Advance(100);
        Require(notices.Count == 1 && notices[0].Rank == 1 && surfaces[0].Remaining == 2,
            "Every earned rank retains its own complete celebration");
        for (var i = 0; i < 60; i++) playback.Advance(100);
        playback.Advance(200);
        Require(notices.Count == 1 && activity.IsActive && transitions.SequenceEqual(new[] { true }), "Multiple series retain the protected inter-card pause");
        playback.Advance(20);
        Require(notices.Count == 2 && notices[1].AchievementId == "hangar-home" && notices[1].Rank == 2 && surfaces[1].Remaining == 1,
            "Separate series start in receipt order after a complete card");
        for (var i = 0; i < 60; i++) playback.Advance(100);
        playback.Advance(220);
        Require(notices.Count == 3 && notices[2].AchievementId == "hangar-paths" && notices[2].Rank == 1,
            "The third series is displayed without losing its rank");
        for (var i = 0; i < 60; i++) playback.Advance(100);
        Require(!playback.HasActive && surfaces.All(s => s.Disposed && s.Elapsed >= s.LifetimeMilliseconds) && !activity.IsActive &&
            transitions.SequenceEqual(new[] { true, false }), "All three achievements finish their full dwell without an unprotected gap");
        playback.Submit(first); current = false; playback.Advance(100);
        Require(!playback.HasActive && !activity.IsActive, "Expired pending receipts release presentation ownership");
    }
    private static void SerialAndFailure()
    {
        var current = true; var calls = 0; var plays = 0;
        var surfaces = new List<Surface>();
        using var playback = new AchievementCelebrationPlayback(_ =>
        {
            var surface = new Surface { FailShow = calls++ == 0 }; surfaces.Add(surface); return surface;
        }, () => true, (_, check) => { if (!check()) return false; plays++; return true; }, () => { });
        var first = new AchievementCelebration("first-entry", DateTimeOffset.UnixEpoch.AddDays(1), 1, () => current);
        playback.Submit(first);
        playback.Submit(first with { EarnedAt = first.EarnedAt.AddSeconds(1) });
        playback.Advance(250);
        Require(!playback.HasActive && surfaces[0].Disposed && plays == 0, "Failed show retains receipts without sounding");
        playback.Advance(250);
        Require(playback.HasActive && plays == 1 && surfaces[1].Remaining == 1,
            "Retry consumes exactly one notice, without duplicating the failed head");
        for (var i = 0; i < 60; i++) playback.Advance(100);
        Require(!playback.HasActive && surfaces[1].Disposed && plays == 1, "Full card completes before the next presentation");
        playback.Advance(200);
        Require(!playback.HasActive && plays == 1, "Serial queue preserves its 220ms inter-card breath");
        playback.Advance(20);
        Require(playback.HasActive && plays == 2 && surfaces[2].Remaining == 0, "Next queued notice starts once, after the gap");
        current = false; playback.Advance(100);
        playback.Clear(); playback.Dispose(); playback.Submit(first); playback.Advance(100);
        Require(!playback.HasActive && plays == 2, "Clear/dispose never resurrect expired notices");
    }
    private static void ReminderPreferences()
    {
        var preferences = new AchievementReminderSettings();
        var positions = new List<string>();
        var plays = 0;
        var seen = 0;
        var allowed = true;
        using var playback = new AchievementCelebrationPlayback(notice =>
        {
            positions.Add(notice.Reminders.Position);
            return new Surface();
        }, () => allowed, (_, _) => { plays++; return true; }, () => { });
        foreach (var (key, day) in new[] { ("first-entry", 1), ("hangar-home-1", 2), ("hangar-home-2", 3) })
            playback.Submit(OwnCard(key, day, false, () => seen++) with { ReadReminders = () => preferences });

        playback.Advance(0);
        Require(plays == 1 && positions.Single() == "bottomRight", "Default unlock plays in the original corner");
        preferences = new(Sound: false, Position: "topLeft");
        Tick(playback, 5980);
        playback.Advance(AchievementCelebrationPlayback.CardGapMilliseconds);
        Require(playback.HasActive && seen == 1 && plays == 1 && positions.SequenceEqual(new[] { "bottomRight", "topLeft" }),
            "The next already queued card uses the new corner and skips the audio callback");
        allowed = false; playback.Advance(16);
        allowed = true; playback.Advance(16);
        Require(plays == 1 && playback.HasActive, "A muted entrance restart is silent too");
        preferences = new(Card: false);
        Tick(playback, 5980);
        playback.Advance(AchievementCelebrationPlayback.CardGapMilliseconds);
        Require(seen == 3 && !playback.HasActive && plays == 1 && positions.Count == 2,
            "A queued disabled card retires without a surface or audio");
        preferences = new();
        Tick(playback, 1000);
        Require(positions.Count == 2 && plays == 1, "Enabling cards never replays suppressed receipts");
    }

    private static void CornerPlacement()
    {
        foreach (var (position, left, top) in new[] {
            ("topLeft", true, true), ("topRight", false, true),
            ("bottomLeft", true, false), ("bottomRight", false, false) })
        foreach (var (area, dpi) in new[] {
            (new System.Drawing.Rectangle(-1872, 0, 1872, 1080), 120u), // left taskbar
            (new System.Drawing.Rectangle(0, 48, 1920, 1032), 144u), // top taskbar
            (new System.Drawing.Rectangle(115, -500, 320, 200), 384u),
            (new System.Drawing.Rectangle(-800, 60, 800, 96), 288u) })
        {
            var placement = AchievementCelebrationPlacement.ForWorkArea(area, dpi, position);
            var plate = placement.CardBounds;
            var window = placement.Bounds;
            bool Flush(System.Drawing.Rectangle r) =>
                (left ? r.Left == area.Left : r.Right == area.Right) &&
                (top ? r.Top == area.Top : r.Bottom == area.Bottom);
            Require(area.Contains(window) && window.Contains(plate) && Flush(window) && Flush(plate),
                $"Window and body stay flush within {area} at {position}");
            var edge = left ? plate.Left : plate.Right - 1;
            var cut = left ? plate.Right - 1 : plate.Left;
            var outerY = top ? plate.Top : plate.Bottom - 1;
            var midY = plate.Top + plate.Height / 2;
            Require(placement.ContainsCard(new(edge, outerY)) && placement.ContainsCard(new(edge, midY)) &&
                !placement.ContainsCard(new(cut, plate.Top)) && !placement.ContainsCard(new(cut, plate.Bottom - 1)) &&
                !placement.ContainsCard(new(left ? window.Right - 1 : window.Left, midY)) &&
                !placement.ContainsCard(new(edge, top ? window.Bottom - 1 : window.Top)),
                $"Square edge, inward cuts and both bleed strips follow {position}");
            if (dpi == 144)
                Require(placement.ContainsCard(new(cut, midY)) &&
                    placement.ContainsCard(new(cut + (left ? -36 : 36), outerY)),
                    "The middle of the cut edge and the plate beyond the bevel remain interactive");
        }
    }

    private static void Placement()
    {
        foreach (var work in new[] {
            new System.Drawing.Rectangle(0, 0, 1920, 1040),
            new System.Drawing.Rectangle(-2560, -180, 2560, 1392),
            new System.Drawing.Rectangle(1920, 120, 800, 480) })
        foreach (var dpi in new uint[] { 96, 120, 144, 192, 288 })
        {
            var placement = AchievementCelebrationPlacement.ForWorkArea(work, dpi);
            Require(work.Contains(placement.Bounds) && placement.Bounds.Contains(placement.CardBounds) &&
                placement.CardBounds.Right == work.Right && placement.CardBounds.Bottom == work.Bottom &&
                placement.Bounds.Right == work.Right && placement.Bounds.Bottom == work.Bottom,
                "Every DPI and negative-coordinate monitor anchors the whole card within its work area");
        }
        var standard = AchievementCelebrationPlacement.ForWorkArea(new(0, 0, 1920, 1040), 144);
        Require(standard.Bounds.Size == new System.Drawing.Size(582, 198) && standard.CardBounds.Size == new System.Drawing.Size(546, 162) &&
            standard.CardBounds.Left - standard.Bounds.Left == 36 && standard.CardBounds.Top - standard.Bounds.Top == 36,
            "150 percent scaling adds exactly 36 pixels of bleed to the left and top");
        var plate = standard.CardBounds;
        Require(!standard.ContainsCard(standard.Bounds.Location) &&
            !standard.ContainsCard(plate.Location) && !standard.ContainsCard(new(plate.Left, plate.Bottom - 1)) &&
            standard.ContainsCard(new(plate.Right - 1, plate.Top)) &&
            standard.ContainsCard(new(plate.Right - 1, plate.Bottom - 1)),
            "Hover excludes bleed and transparent left cuts while including both square right corners");
        Console.WriteLine("PASS achievement placement: 15 work-area/DPI cases, whole-card fitting and flush right/taskbar edges");
    }
    private static void Require(bool value, string message) { if (!value) throw new InvalidOperationException(message); }
}
