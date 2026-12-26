using System.Collections.Frozen;
using System.IO;
using System.Windows;
using StarBridge.Core.Overlay;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Overlay;
using StarBridge.HostRuntime.Presence;
using StarBridge.NativeBridge;
using StarBridge.Desktop;

namespace StarBridge.Desktop.Tests;

// 0.7.4 W5 (夜影 entry, effects spec 12; package W5V3-P1): 夜影 is saved as the visor plus requestedSkin NightShadow,
// drawn by the visor renderer. D231 requires ownership during beta. Off screen, no window shown.
internal static class OverlayVisorAppearanceEntryTests
{
    private static void Check(bool value, string name)
    {
        if (!value) throw new InvalidOperationException("FAIL " + name);
    }

    private sealed class Ledger(IReadOnlySet<string>? owned) : IOverlayAppearanceOwnershipSource
    {
        public IReadOnlySet<string>? OwnedItemIds => owned;
        public bool Pending => owned is null;
    }

    private static void WithFree(bool free, IReadOnlySet<string>? owned, Action check)
    {
        var (before, source) = (OverlayAppearanceUnlockPolicy.FreeDuringBeta, OverlayAppearanceOwnership.Source);
        OverlayAppearanceUnlockPolicy.FreeDuringBeta = free;
        OverlayAppearanceOwnership.Source = new Ledger(owned);
        try { check(); }
        finally { (OverlayAppearanceUnlockPolicy.FreeDuringBeta, OverlayAppearanceOwnership.Source) = (before, source); }
    }

    internal static void Run()
    {
        // D441 adds Nightfall Signal to the shared visor/ledger allowlist.
        Check(OverlayAppearanceOwnership.ItemIds.Count == 4 &&
            OverlayAppearanceOwnership.ItemIds[OverlaySkin.Visor] == "visor.default" &&
            OverlayAppearanceOwnership.ItemIds[OverlaySkin.NightShadow] == "visor.nightshade-v2" &&
            OverlayAppearanceOwnership.ItemIds[OverlaySkin.Verdict] == "visor.verdict-v2" &&
            OverlayAppearanceOwnership.ItemIds[OverlaySkin.NightfallSignal] == OverlayAppearanceOwnership.NightfallSignalItemId, "item IDs");
        CheckNightfallSignal();
        CheckParse();
        CheckPointsChanges().GetAwaiter().GetResult();

        var built = OverlaySkinCatalog.All.Any(p => p.Id == OverlaySkin.NightShadow);
        var look = built ? OverlayVisorAppearance.Alternate : OverlayVisorAppearance.Default;
        var chosen = OverlayDisplaySettings.Default with { Skin = OverlaySkin.Visor, RequestedSkin = OverlaySkin.NightShadow };
        var earlier = OverlayDisplaySettings.Default with
        {
            Skin = OverlaySkin.NightShadow, RequestedSkin = OverlaySkin.NightShadow, Theme = OverlayVisualTheme.NightShadow,
        };

        WithFree(true, new HashSet<string> { "visor.nightshade-v2" }, () =>
        {
            Check(OverlaySkinCatalog.CanUse(OverlaySkin.NightShadow, null) == built, "D231: the ledger owns it during beta");
            Check(OverlayAppearanceOwnership.OwnedAppearanceItemIds(null).SequenceEqual(["visor.default", "visor.nightshade-v2"]),
                "D231: owned IDs include the visor and ledger-owned 夜影");
            // Every drawing path maps the choice to 夜影's look: the native runtime (ResolveForDrawing), the WPF window
            // (ResolveForDrawing of projected settings) and an earlier saved form.
            var paths = new (string Name, OverlayDisplaySettings Drawn)[]
            {
                ("native runtime", OverlaySkinCatalog.ResolveForDrawing(chosen, []).Settings),
                ("WPF window", OverlaySkinCatalog.ResolveForDrawing(OverlaySkinCatalog.Resolve(chosen, []).Settings, []).Settings),
                ("earlier saved form, native", OverlaySkinCatalog.ResolveForDrawing(earlier, []).Settings),
                ("earlier saved form, WPF", OverlaySkinCatalog.ResolveForDrawing(OverlaySkinCatalog.Resolve(earlier, []).Settings, []).Settings),
                ("round trip", OverlaySkinCatalog.ResolveForDrawing(OverlayDisplaySettings.Parse(chosen.Serialize()), []).Settings),
            };
            foreach (var (name, drawn) in paths)
            {
                Check(drawn.Skin == OverlaySkin.Visor && OverlaySkinCatalog.VisorAppearanceOf(drawn) == look, name + ": drawn as 夜影");
                Check(drawn.Theme != OverlayVisualTheme.NightShadow, name + ": the earlier 夜影 palette is not drawn");
                Check(drawn.StartupTransitionStyle == OverlayStartupTransition(drawn), name + ": the visor's startup");
            }
            // Saving keeps the choice and the user's palette (it comes back with the visor projection).
            var kept = OverlaySkinCatalog.Resolve(chosen with { Theme = OverlayVisualTheme.Drake }, []).Settings;
            Check(kept.Skin == OverlaySkin.Visor && kept.RequestedSkin == OverlaySkin.NightShadow && kept.Theme == OverlayVisualTheme.Drake,
                "saving keeps the visor, the choice and the palette");
            // The window reads the saved look (no test override).
            var scene = OverlayVisorTests.SceneFor(OverlaySkinCatalog.ResolveForDrawing(chosen, []).Settings);
            Check(scene.Style.Appearance == look, "the window draws the saved look");
            var visor = OverlayVisorTests.SceneFor(OverlayDisplaySettings.Default with { Skin = OverlaySkin.Visor, RequestedSkin = OverlaySkin.Visor });
            Check(visor.Style.Appearance == OverlayVisorAppearance.Default, "the visor projection stays the default look");
        });

        // P1b: The module atmosphere switch affects 夜影 rendering.
        WithFree(true, new HashSet<string> { "visor.nightshade-v2" }, () =>
        {
            var off = OverlaySkinCatalog.ResolveForDrawing(chosen with { VisorModuleAtmosphere = false }, []).Settings;
            var scene = OverlayVisorTests.SceneFor(off);
            Check(!scene.Style.ModuleAtmosphere, "the switch reaches the scene");
            var on = OverlayVisorTests.SceneFor(OverlaySkinCatalog.ResolveForDrawing(chosen, []).Settings);
            Check(on.Style.ModuleAtmosphere, "on by default");
            if (built)
            {
                Check(OverlayVisorTests.SettledHash(on) != OverlayVisorTests.SettledHash(on with { Style = on.Style with { ModuleAtmosphere = false } }),
                    "夜影 without its module atmosphere draws differently");
            }
            var visor = OverlayVisorTests.SceneFor(OverlayDisplaySettings.Default with { Skin = OverlaySkin.Visor, RequestedSkin = OverlaySkin.Visor });
            Check(OverlayVisorTests.SettledHash(visor) == OverlayVisorTests.SettledHash(visor with
            {
                Style = visor.Style with { ModuleAtmosphere = false },
            }), "the visor projection ignores the atmosphere switch, pixel for pixel");
        });

        WithFree(true, null, () =>
        {
            Check(!OverlaySkinCatalog.CanUse(OverlaySkin.NightShadow, []), "D231: the beta switch grants no ownership");
            var projected = OverlaySkinCatalog.Resolve(chosen, []).Settings;
            Check(OverlaySkinCatalog.VisorAppearanceOf(OverlaySkinCatalog.ResolveForDrawing(projected, []).Settings) == OverlayVisorAppearance.Default &&
                projected.RequestedSkin == OverlaySkin.NightShadow, "D231: WPF draws the visor and preserves the Night Shadow request");
            var drawn = OverlaySkinCatalog.ResolveForDrawing(chosen, []);
            Check(OverlaySkinCatalog.VisorAppearanceOf(drawn.Settings) == OverlayVisorAppearance.Default, "not owned: drawn as the visor");
            Check(OverlaySkinCatalog.Resolve(chosen, []).Settings.RequestedSkin == OverlaySkin.NightShadow, "not owned: the saved choice is unchanged");
            Check(OverlaySkinCatalog.CanUse(OverlaySkin.NightShadow, [OverlaySkinCatalog.NightShadowEntitlement]) == built, "the earlier entitlement owns it");
            Check(OverlayAppearanceOwnership.OwnedAppearanceItemIds([OverlaySkinCatalog.VerdictEntitlement]).SequenceEqual(["visor.default", "visor.verdict-v2"]),
                "the earlier 裁决 entitlement counts as owning 裁决 (shop shows owned, never a redeem button)");
        });
        WithFree(false, new HashSet<string> { "visor.nightshade-v2" }, () =>
        {
            Check(OverlaySkinCatalog.CanUse(OverlaySkin.NightShadow, []) == built, "the ledger owns it");
            Check(OverlaySkinCatalog.VisorAppearanceOf(OverlaySkinCatalog.ResolveForDrawing(chosen, []).Settings) == look, "owned through the ledger: 夜影");
        });
        // R1 P1: settings rebuilt from controls that only know the visor (the WPF window) keep the chosen look.
        var rebuilt = OverlayDisplaySettings.Default with { Skin = OverlaySkin.Visor, RequestedSkin = OverlaySkin.Visor, Opacity = 0.5 };
        Check(OverlaySkinCatalog.KeepVisorAppearance(chosen, rebuilt).RequestedSkin == OverlaySkin.NightShadow, "an ordinary control keeps 夜影");
        Check(OverlaySkinCatalog.KeepVisorAppearance(rebuilt, rebuilt).RequestedSkin == OverlaySkin.Visor, "the visor stays the visor");
        var other = rebuilt with { Skin = OverlaySkin.Default, RequestedSkin = OverlaySkin.Default };
        Check(OverlaySkinCatalog.KeepVisorAppearance(chosen, other).RequestedSkin == OverlaySkin.Default, "another appearance replaces it");
        // 裁决 stays unreleased in this package: an entitlement or the ledger cannot publish it.
        WithFree(true, new HashSet<string> { "visor.verdict-v2" }, () =>
            Check(OverlaySkinCatalog.CanUse(OverlaySkin.Verdict, [OverlaySkinCatalog.VerdictEntitlement]) == built, "Verdict ownership is available where installed"));
        Console.WriteLine("PASS 0.7.4 W5 visor appearance entry: 夜影 saved as visor + NightShadow, drawn as Alternate on every path, D231: beta grants no appearance, owned = ledger + entitlement");
    }

    private static void CheckNightfallSignal()
    {
        const string item = OverlayAppearanceOwnership.NightfallSignalItemId;
        var owned = OverlayAppearanceOwnership.ParseOwned(
            """{"schemaVersion":1,"items":[{"itemId":"visor.nightfall-signal","source":"redeem"}]}""");
        Check(owned?.SetEquals([item]) == true, "D441: ParseOwned accepts Nightfall Signal");

        var saved = OverlaySkinCatalog.WithSelectedAppearance(OverlayDisplaySettings.Default, OverlaySkin.NightfallSignal);
        var reloaded = OverlayDisplaySettings.Parse(saved.Serialize());
        Check(reloaded.Skin == OverlaySkin.Visor && reloaded.RequestedSkin == OverlaySkin.NightfallSignal,
            "D441: Nightfall Signal round-trips as a visor request");
        WithFree(false, null, () =>
        {
            Check(!OverlaySkinCatalog.CanUse(OverlaySkin.NightfallSignal, []), "D441: unowned Nightfall Signal is locked");
            var kept = OverlaySkinCatalog.Resolve(reloaded, []).Settings;
            Check(kept.RequestedSkin == OverlaySkin.NightfallSignal &&
                OverlaySkinCatalog.VisorAppearanceOf(OverlaySkinCatalog.ResolveForDrawing(kept, []).Settings) == OverlayVisorAppearance.Default,
                "D441: unowned Nightfall Signal draws the default visor and keeps its saved request");
        });
        WithFree(false, owned, () =>
        {
            var built = OverlaySkinCatalog.IsVisorAppearance(OverlaySkin.NightfallSignal);
            var drawn = OverlaySkinCatalog.ResolveForDrawing(reloaded, []);
            Check(drawn.IsAvailable == built && OverlaySkinCatalog.VisorAppearanceOf(drawn.Settings) ==
                (built ? OverlayVisorAppearance.Alternate3 : OverlayVisorAppearance.Default),
                "D441: ledger ownership draws Alternate3 in commercial builds");
        });
        Console.WriteLine("PASS D441 Nightfall Signal ownership and saved visor fallback");
    }

    private static async Task CheckPointsChanges()
    {
        await CheckRallyAccountSwitch();
        await CheckRallyAccountSwitch(accountScoped: true);
        await CheckVerdictRallyOwnershipChanges();
        var owner = new BridgeAccountContext("fixture", "fixture", "fixture");
        long generation = 1;
        var legacy = false;
        var points = new PointsOwnershipState((account, current) =>
            account == owner && current == Interlocked.Read(ref generation));
        var built = OverlaySkinCatalog.IsVisorAppearance(OverlaySkin.NightShadow);
        var settings = OverlayDisplaySettings.Default with
        {
            Skin = OverlaySkin.Visor, RequestedSkin = OverlaySkin.NightShadow,
            EnableStartupTransition = false, AutoFocusGameWindowOnOpen = false,
            AutoOpenOverlayOnGameStart = false, AutoOpenOverlayOnGameForeground = false,
            AutoCloseOverlayOnGameBackground = false,
        };
        using var runtime = new NativeInformationOverlayRuntime(
            entitlementProvider: () => Volatile.Read(ref legacy) ? [OverlaySkinCatalog.NightShadowEntitlement] : [],
            pointsOwnership: points);
        runtime.TestSurfaceBounds = new Rect(-30000, -30000, 800, 600);
        var workspace = new InformationOverlayRuntimeWorkspace(
            1, settings, [], "Alt+O", false, GameLogSessionSnapshot.Empty, "en");
        var initial = await runtime.ExecuteAsync(InformationOverlayRuntimeCommand.Open, workspace);
        if (OverlayTestGraphics.SkipIfUnsupported("points ownership: open overlay", initial)) return;
        Check(initial is { IsVisible: true, UsedFallbackSkin: true }, "D231: the open overlay falls back with a null ledger snapshot");

        async Task ChangedOnControlThread(Action change, bool fallback)
        {
            var changed = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            void OnChanged(InformationOverlayRuntimeSnapshot snapshot)
            {
                if (snapshot.UsedFallbackSkin == fallback)
                    changed.TrySetResult(snapshot.IsVisible &&
                        Thread.CurrentThread.Name == "StarBridge.InformationOverlayRuntime");
            }
            runtime.StateChanged += OnChanged;
            try
            {
                await Task.Run(change);
                Check(await changed.Task.WaitAsync(TimeSpan.FromSeconds(5)), "ownership refresh runs on the overlay control thread");
            }
            finally { runtime.StateChanged -= OnChanged; }
        }

        void Redeem() => points.ApplyRead(owner, Interlocked.Read(ref generation), points.BeginRead(),
            new[] { OverlayAppearanceOwnership.NightShadowItemId }.ToFrozenSet(StringComparer.Ordinal));
        void Invalidate()
        {
            Interlocked.Increment(ref generation);
            points.InvalidateOwner();
        }

        if (built)
        {
            await ChangedOnControlThread(Redeem, fallback: false);
            Check(OverlaySkinCatalog.VisorAppearanceOf(OverlaySkinCatalog.ResolveForDrawing(settings, []).Settings)
                == OverlayVisorAppearance.Alternate, "D231: a fresh redemption unlocks the saved look");
            await ChangedOnControlThread(Invalidate, fallback: true);
            Check(!runtime.GetAppearances().Single(appearance => appearance.Id == "NightShadow").IsAvailable,
                "D231: changing generation drops ledger ownership");
            await ChangedOnControlThread(Redeem, fallback: false);
            Volatile.Write(ref legacy, true);
            await Task.Run(Invalidate);
            var qualified = await runtime.ExecuteAsync(InformationOverlayRuntimeCommand.Sync, workspace);
            Check(!qualified.UsedFallbackSkin, "D231: a null snapshot retains the SCM entitlement");
        }
        Check(settings.RequestedSkin == OverlaySkin.NightShadow, "D231: the saved request survives both generations");

        var plain = workspace with { Settings = settings with { RequestedSkin = OverlaySkin.Visor } };
        Volatile.Write(ref legacy, false);
        var plainState = await runtime.ExecuteAsync(InformationOverlayRuntimeCommand.Sync, plain);
        var bridge = new OverlayBridgeDispatcher(Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString("N")),
            () => Interlocked.Read(ref generation), () => GameLogSessionSnapshot.Empty, runtime);
        var published = new TaskCompletionSource<BridgeEnvelope>(TaskCreationOptions.RunContinuationsAsynchronously);
        bridge.EventReady += envelope =>
        {
            if (envelope.Name == OverlayBridgeDispatcher.AppearancesChangedEvent &&
                points.OwnedItemIds?.Contains(OverlayAppearanceOwnership.NightShadowItemId) == true)
                published.TrySetResult(envelope);
        };
        try
        {
            await Task.Run(Redeem);
            var push = (await published.Task.WaitAsync(TimeSpan.FromSeconds(5))).Payload;
            Check(push.GetProperty("appearanceRevision").GetInt64() > 0 &&
                  push.GetProperty("effectiveSkin").GetString() == plainState.EffectiveSkin &&
                  push.GetProperty("requestedSkin").GetString() == "Visor",
                "ownership refresh publishes while the active appearance remains the visor");
            Check(runtime.GetAppearances().Any(appearance => appearance.Id == "NightShadow" && appearance.IsAvailable) == built,
                "the catalog reflects the fresh redemption independently of the active appearance");
        }
        finally { bridge.Dispose(); }
    }

    private static async Task CheckRallyAccountSwitch(bool accountScoped = false)
    {
        var host = new LocalAccountTestHost();
        using var account = new AccountBridgeRuntime(host);
        await using var binding = new NativeAccountRuntimeBinding(account);
        var reads = new System.Collections.Concurrent.ConcurrentQueue<long>();
        var switchOnRead = false;
        host.OverlayEntitlements = () =>
        {
            var generation = host.Generation;
            if (!switchOnRead) return [];
            reads.Enqueue(generation);
            if (generation != 1) return [];
            IReadOnlyList<string> entitlements = [OverlaySkinCatalog.VerdictEntitlement];
            host.Switch();
            return entitlements;
        };
        using var runtime = new NativeInformationOverlayRuntime(accountBinding: binding,
            entitlementProvider: () => host.CurrentOverlayEntitlements);
        runtime.TestSurfaceBounds = new Rect(-30000, -30000, 800, 600);
        runtime.TestRallyGameForeground = true;
        var settings = OverlayDisplaySettings.Default with
        {
            Skin = OverlaySkin.Visor, RequestedSkin = OverlaySkin.Verdict,
            AutoOpenOverlayOnGameStart = false, AutoOpenOverlayOnGameForeground = false,
        };
        var workspace = new InformationOverlayRuntimeWorkspace(1, settings, [], "Alt+O", false,
            GameLogSessionSnapshot.Empty, "en");
        Check(!(await runtime.ExecuteAsync(InformationOverlayRuntimeCommand.Sync, workspace)).IsVisible,
            "account switch fixture starts with the main overlay closed");

        switchOnRead = true;
        // TryPresentAsync also returns false for stale notices and timeouts. Observe the
        // runtime's published failure without issuing another Sync or entitlement read.
        InformationOverlayRuntimeSnapshot? status = null;
        runtime.StateChanged += state => status = state;
        var notice = new RallyBannerNotice(Guid.NewGuid(), "Rally", DateTimeOffset.UtcNow.AddMinutes(5), "Rally",
            () => !accountScoped || host.Generation == 1);
        var presented = await runtime.TryPresentAsync(notice, CancellationToken.None);
        var readGenerations = reads.ToArray();
        Check(readGenerations.Take(2).SequenceEqual([1L, 2L]),
            $"the invalidated A read forces a fresh capture of B before drawing: {string.Join(", ", readGenerations)}");
        if (!presented && OverlayTestGraphics.SkipIfUnsupported(
            accountScoped ? "account-scoped rally after switch" : "the standalone rally opens after the switch", status)) return;
        const System.Reflection.BindingFlags fields = System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic;
        if (accountScoped)
        {
            Check(!presented && typeof(NativeInformationOverlayRuntime).GetField("_rally", fields)!.GetValue(runtime) is null &&
                typeof(NativeInformationOverlayRuntime).GetField("_rallyBanner", fields)!.GetValue(runtime) is null,
                "A's rally is discarded after retrying the banner read in B's scope");
            var next = notice with { Id = Guid.NewGuid(), Text = "B's rally", IsCurrent = () => host.Generation == 2 };
            var nextPresented = await runtime.TryPresentAsync(next, CancellationToken.None);
            if (!nextPresented && OverlayTestGraphics.SkipIfUnsupported("B's own rally after switch", status)) return;
            Check(nextPresented, "B's own rally uses the normal presentation path");
            Console.WriteLine("PASS standalone rally retry discards A's rally and admits B's rally");
            return;
        }
        Check(presented, "the standalone rally opens after the switch");
        var banner = typeof(NativeInformationOverlayRuntime).GetField("_rallyBanner", fields)!.GetValue(runtime);
        var drawn = (OverlayDisplaySettings)typeof(OverlayCompositionHudWindow).GetField("_settings", fields)!.GetValue(banner)!;
        Check(OverlaySkinCatalog.VisorAppearanceOf(drawn) == OverlayVisorAppearance.Default && host.NetworkCalls == 0,
            "B's standalone rally draws the default visor with no use of A's entitlement");
        Console.WriteLine("PASS standalone rally discards A's entitlement read and opens with B's appearance");
    }

    private static async Task CheckVerdictRallyOwnershipChanges()
    {
        var owner = new BridgeAccountContext("fixture", "fixture", "fixture");
        var points = new PointsOwnershipState((account, generation) => account == owner && generation == 1);
        using var runtime = new NativeInformationOverlayRuntime(entitlementProvider: () => [], pointsOwnership: points);
        runtime.TestSurfaceBounds = new Rect(-30000, -30000, 800, 600);
        var settings = OverlayDisplaySettings.Default with
        {
            Skin = OverlaySkin.Visor, RequestedSkin = OverlaySkin.Verdict,
            EnableStartupTransition = false, AutoFocusGameWindowOnOpen = false,
            AutoOpenOverlayOnGameStart = false, AutoOpenOverlayOnGameForeground = false,
            AutoCloseOverlayOnGameBackground = false,
        };
        var workspace = new InformationOverlayRuntimeWorkspace(
            1, settings, [], "Alt+O", false, GameLogSessionSnapshot.Empty, "en");
        var synced = await runtime.ExecuteAsync(InformationOverlayRuntimeCommand.Sync, workspace);
        Check(!synced.IsVisible, "Verdict rally fixture starts with the main overlay closed");
        runtime.TestRallyGameForeground = true;
        var heldCurrent = true;
        var notice = new RallyBannerNotice(Guid.NewGuid(), "Rally fixture", DateTimeOffset.UtcNow.AddMinutes(5),
            "Rally fixture", () => heldCurrent);
        InformationOverlayRuntimeSnapshot? status = null;
        runtime.StateChanged += state => status = state;
        var shown = await runtime.TryPresentAsync(notice, CancellationToken.None);
        if (!shown && OverlayTestGraphics.SkipIfUnsupported("standalone rally: Verdict ownership", status)) return;
        Check(shown, "the standalone rally banner is shown");

        const System.Reflection.BindingFlags instanceFields =
            System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic;
        var bannerField = typeof(NativeInformationOverlayRuntime).GetField("_rallyBanner", instanceFields)!;
        var settingsField = typeof(OverlayCompositionHudWindow).GetField("_settings", instanceFields)!;
        var originalBanner = (OverlayCompositionHudWindow)bannerField.GetValue(runtime)!;
        OverlayVisorAppearance DrawnLook() =>
            OverlaySkinCatalog.VisorAppearanceOf((OverlayDisplaySettings)settingsField.GetValue(originalBanner)!);
        Check(DrawnLook() == OverlayVisorAppearance.Default, "without points or SCM, the standalone banner draws the visor");

        var dispatcher = (System.Windows.Threading.Dispatcher)
            typeof(NativeInformationOverlayRuntime).GetField("_dispatcher", instanceFields)!.GetValue(runtime)!;

        async Task ChangeOwnership(Action change, OverlayVisorAppearance expected)
        {
            await Task.Run(change);
            // The points source queues its callback at Send priority. Sample the existing window after it runs.
            var (sameWindow, drawn) = await dispatcher.InvokeAsync(
                () => (ReferenceEquals(originalBanner, bannerField.GetValue(runtime)), DrawnLook()),
                System.Windows.Threading.DispatcherPriority.Background).Task.WaitAsync(TimeSpan.FromSeconds(5));
            Check(sameWindow && drawn == expected,
                $"the same standalone rally banner reflects ownership: expected {expected}, drew {drawn}");
        }

        var acquired = OverlaySkinCatalog.IsVisorAppearance(OverlaySkin.Verdict)
            ? OverlayVisorAppearance.Alternate2 : OverlayVisorAppearance.Default;
        void SetOwnedItems(params string[] items) =>
            points.ApplyRead(owner, 1, points.BeginRead(), items.ToFrozenSet(StringComparer.Ordinal));
        await ChangeOwnership(() => SetOwnedItems("visor.verdict-v2"), acquired);

        var renderDispatcher = (System.Windows.Threading.Dispatcher)
            typeof(OverlayCompositionHudWindow).GetField("_renderDispatcher", instanceFields)!.GetValue(originalBanner)!;
        var rendererField = typeof(OverlayCompositionHudWindow).GetField("_visorRenderer", instanceFields)!;
        var timesField = typeof(OverlayVisorRenderer).GetField("_groupTimes", instanceFields)!;
        async Task<(double ShownAt, double ContentAt, string Content)> ReadBand(Func<double, double, bool> ready)
        {
            var deadline = System.Diagnostics.Stopwatch.StartNew();
            while (deadline.Elapsed < TimeSpan.FromSeconds(5))
            {
                var frame = await renderDispatcher.InvokeAsync(() =>
                {
                    var renderer = rendererField.GetValue(originalBanner);
                    var groups = renderer is null ? null
                        : timesField.GetValue(renderer) as Dictionary<string, OverlayVisorRenderer.GroupTimes>;
                    return groups?.GetValueOrDefault("top") is { Visible: true } top
                        ? (top.ShownAt, top.ContentAt, top.Content)
                        : (double.NaN, double.NaN, "");
                }, System.Windows.Threading.DispatcherPriority.Background).Task.WaitAsync(TimeSpan.FromSeconds(5));
                if (ready(frame.Item1, frame.Item2)) return frame;
                await Task.Delay(20);
            }
            throw new InvalidOperationException("FAIL timed out waiting for the rendered rally band");
        }

        var shownAt = acquired == OverlayVisorAppearance.Alternate2
            ? (await ReadBand((shownAt, _) => double.IsFinite(shownAt))).ShownAt
            : double.NaN;
        const string updatedText = "Updated rally fixture";
        Check(await runtime.TryPresentAsync(notice with { Text = updatedText }, CancellationToken.None),
            "the same rally ID is accepted through the presentation entry");
        var (sameWindow, body) = await dispatcher.InvokeAsync(() =>
        {
            var slot = (OverlayRallySlot?)typeof(OverlayCompositionHudWindow).GetField("_rally", instanceFields)!.GetValue(originalBanner);
            return (ReferenceEquals(originalBanner, bannerField.GetValue(runtime)), slot?.Body);
        }).Task.WaitAsync(TimeSpan.FromSeconds(5));
        Check(sameWindow && body?.Contains(updatedText, StringComparison.Ordinal) == true,
            "same-ID presentation updates the existing standalone window and its body");
        if (double.IsFinite(shownAt))
        {
            var updated = await ReadBand((shown, changed) => shown != shownAt || double.IsFinite(changed));
            Check(updated.ShownAt == shownAt && updated.ContentAt >= shownAt && updated.Content.Contains(updatedText, StringComparison.Ordinal),
                "same-ID presentation updates the rendered body without replaying Verdict appear");
        }
        Console.WriteLine("PASS same-ID rally presentation keeps the standalone window and its display lifecycle");

        await ChangeOwnership(() => SetOwnedItems(), OverlayVisorAppearance.Default);
        Check(settings.RequestedSkin == OverlaySkin.Verdict, "ledger changes preserve the saved Verdict request");
        Console.WriteLine("PASS standalone rally follows points-only Verdict ownership without rebuilding the window");
        // R2: the held rally is already due (its clear has not run yet); the same ID arriving again is a new rally, shown
        // from the start in a new band window, never an in-place update of the due one
        heldCurrent = false;
        Check(await runtime.TryPresentAsync(notice with { Text = "Rally fixture again", IsCurrent = () => true }, CancellationToken.None),
            "the same rally ID after the held one is due is accepted");
        var replaced = await dispatcher.InvokeAsync(() => bannerField.GetValue(runtime) is { } now && !ReferenceEquals(now, originalBanner))
            .Task.WaitAsync(TimeSpan.FromSeconds(5));
        Check(replaced, "a due rally is not updated in place: the same ID opens a new band window");
    }

    private static OverlayStartupTransitionStyle OverlayStartupTransition(OverlayDisplaySettings _) =>
        OverlaySkinCatalog.Get(OverlaySkin.Visor).StartupTransition;

    private static void CheckParse()
    {
        static bool Same(IReadOnlySet<string>? got, params string[] want) => got is not null && got.SetEquals(want);
        Check(Same(OverlayAppearanceOwnership.ParseOwned(
            """{"schemaVersion":1,"items":[{"itemId":"visor.verdict-v2","source":"redeem","acquiredAtUtc":"2026-11-24T00:00:00.000Z"}]}"""),
            "visor.verdict-v2"), "a ledger body");
        Check(Same(OverlayAppearanceOwnership.ParseOwned(
            """{"schemaVersion":1,"extra":true,"items":[{"itemId":"slot.favorite-ship","source":"legacy","quantity":3,"new":1},{"itemId":"celebration.g1","source":"code"}]}"""),
            "slot.favorite-ship", "celebration.g1"), "unknown fields ignored, quantity optional");
        Check(Same(OverlayAppearanceOwnership.ParseOwned(
            """{"schemaVersion":1,"items":[{"itemId":"Visor.Bad","source":"redeem"},{"itemId":"visor.x","source":"stolen"},{"source":"redeem"},5,{"itemId":"visor.ok","source":"gift"}]}"""),
            "visor.ok"), "malformed items are skipped");
        foreach (var bad in new[] { null, "", "{", "[]", """{"schemaVersion":2,"items":[]}""", """{"items":[]}""", """{"schemaVersion":1}""",
            """{"schemaVersion":"1","items":[]}""", """{"schemaVersion":1,"items":{}}""" })
            Check(OverlayAppearanceOwnership.ParseOwned(bad) is null, "cannot read: " + (bad ?? "null"));
    }
}

internal static partial class OverlayVisorTests
{
    /// <summary>The visor scene the window builds from these (drawn) settings.</summary>
    internal static OverlayVisorScene SceneFor(OverlayDisplaySettings settings) => AppearanceFixture(settings);

    /// <summary>The settled frame's pixel hash (off screen).</summary>
    internal static string SettledHash(OverlayVisorScene scene)
    {
        using var surface = new AppearanceSurface();
        using var renderer = new OverlayVisorRenderer(surface.Context, surface.WriteFactory) { Clock = new AppearanceClock() };
        surface.DrawSettled(renderer, scene with { ShowEvents = true, ShowChat = true, Events = AppearanceEvents[..3] });
        return Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(
            ReadVisorPixels(surface.Context, surface.Bitmap, AppearanceWidth, AppearanceHeight)));
    }
}
