namespace StarBridge.HostRuntime.Overlay;

using System.Text;
using System.Text.Json;
using StarBridge.Core.Overlay;

// 0.7.4 W5: the visor appearance (夜影) is saved as 0.7.3 already knows it: the current appearance the visor, the
// requested one NightShadow. 0.7.3 draws the visor for it, but its settings page rewrites requestedSkin to the visor
// on the next save, so the choice is also kept in a file 0.7.3 never reads or writes (AppearanceFile, v2 folder only):
// read back when the main settings say visor/visor (exactly what a 0.7.3 save leaves), else the main settings win.
//
// The earlier 夜影 users are switched to the new 夜影 once (user, 11-22 "3要"). v2 started from defaults (0.7.3), so
// the earlier choice only lives in the earlier overlay.settings (read only, never changed, like ReadCarried). Until the
// next write, a read shows the switch and writes nothing; the next write stores the choice and SwitchFile. The notice
// is remembered on its own (NoticeFile), never by the switch marker.
internal sealed partial class OverlayWorkspaceStore
{
    /// <summary>In the v2 folder: the visor appearance each preset chose (a file 0.7.3 does not know).</summary>
    internal const string AppearanceFile = "overlay.visor-appearance.json";
    private const int MaxAppearanceFileBytes = 256 * 1024;

    /// <summary>
    /// In the v2 folder: the one-time switch of the earlier 夜影 choice. It names the preset being switched (fixed by the
    /// first write after the switch was shown, R2 P1) and whether that preset's choice has been stored ("done").
    /// </summary>
    internal const string SwitchFile = "overlay.nightshade-switch.json";

    /// <summary>In the v2 folder: the "夜影已更新为新样式" line was closed (or the appearance center was opened).</summary>
    internal const string NoticeFile = "overlay.nightshade-notice.json";

    // Nightfall settings themselves use the preset appearance.json profile. This file keeps the Nightfall
    // appearance choice across an old-client rewrite, without extending CSV or the compatible visor sidecar.
    /// <summary>The visor variants a preset can keep here.</summary>
    private static readonly IReadOnlySet<OverlaySkin> KeptAppearances = OverlayVisorAppearanceTable.Entries
        .Select(entry => entry.SavedSkin).Where(skin => skin != OverlaySkin.Visor).ToHashSet();

    /// <summary>Set while a user's change is prepared (ApplyCore): only then are kept choices written.</summary>
    private bool _writingForUser;

    /// <summary>The preset the last read showed switched once (not written yet), or null.</summary>
    private string? _switchPresetId;

    /// <summary>Presets whose final choice this write stores (R1 P1: the marker goes only with that preset's choice).</summary>
    private readonly HashSet<string> _keptWritten = new(StringComparer.OrdinalIgnoreCase);

    private static bool IsVisorOnly(OverlayDisplaySettings settings) =>
        settings.Skin == OverlaySkin.Visor && settings.EffectiveRequestedSkin == OverlaySkin.Visor;

    private sealed record KeptAppearanceFile(int SchemaVersion, Dictionary<string, string> Presets, DateTimeOffset WrittenAtUtc,
        Dictionary<string, bool>? ModuleAtmosphere = null);

    private (Dictionary<string, OverlaySkin> Appearances, Dictionary<string, bool> Atmosphere) ReadKeptAppearance(
        IDictionary<string, string> observed, IDictionary<string, string>? pending = null)
    {
        var kept = new Dictionary<string, OverlaySkin>(StringComparer.OrdinalIgnoreCase);
        var atmosphere = new Dictionary<string, bool>(StringComparer.OrdinalIgnoreCase);
        if (!V2Mode) return (kept, atmosphere);
        try
        {
            var payload = pending is not null && pending.TryGetValue(AppearanceFile, out var written)
                ? written : ReadOptional(AppearanceFile, observed, MaxAppearanceFileBytes);
            if (payload is null || Encoding.UTF8.GetByteCount(payload) > MaxAppearanceFileBytes) return (kept, atmosphere);
            var file = JsonSerializer.Deserialize<KeptAppearanceFile>(payload, MarkerJson);
            if (file is not { SchemaVersion: 1 }) return (kept, atmosphere);
            foreach (var (id, value) in file.Presets ?? [])
                if (Enum.TryParse<OverlaySkin>(value, ignoreCase: false, out var skin) && Enum.IsDefined(skin) &&
                    (skin == OverlaySkin.Visor || KeptAppearances.Contains(skin)))
                    kept[id] = skin;
            foreach (var (id, enabled) in file.ModuleAtmosphere ?? [])
                atmosphere[id] = enabled;
        }
        catch (Exception error) when (error is JsonException or NotSupportedException or IOException or UnauthorizedAccessException) { }
        return (kept, atmosphere);
    }

    /// <summary>The earlier overlay.settings chose the earlier 夜影 (read only; a missing or damaged file: no).</summary>
    private bool EarlierChoseAppearance(OverlaySkin skin)
    {
        if (!V2Mode) return false;
        var earlier = Path.Combine(_sharedRoot, SettingsFile);
        try
        {
            if (!File.Exists(earlier) || new FileInfo(earlier).Length > 64 * 1024) return false;
            var text = File.ReadAllText(earlier, System.Text.Encoding.UTF8);
            // R1 P3: only a real earlier row (72 columns or more, every client since the requested skin was added writes
            // that many, and its leading switch columns read 0 or 1), never a damaged one that parses to defaults.
            var parts = text.Split(',', StringSplitOptions.TrimEntries);
            if (parts.Length < 72 || new[] { 0, 2, 3, 4 }.Any(i => parts[i] is not ("0" or "1"))) return false;
            return OverlayDisplaySettings.Parse(text).Skin == skin;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or FormatException or ArgumentException)
        {
            return false;
        }
    }

    /// <summary>
    /// A marker in the v2 folder (R1 P2): read as the 0.7.3 notice marker is, outside the settings revision, so closing
    /// the line never makes a pending save conflict; an empty file counts as present for reading and for writing alike.
    /// </summary>
    private bool MarkerExists(string name) => File.Exists(Path.Combine(_dataRoot, name));

    private sealed record SwitchState(string? PresetId, bool Done);

    /// <summary>
    /// The switch marker: absent (null), pending for one preset, or done. A damaged marker, or one without "done" (written
    /// by earlier test builds), counts as done: never switch twice.
    /// </summary>
    private SwitchState? ReadSwitch(string markerFile = SwitchFile)
    {
        var path = Path.Combine(_dataRoot, markerFile);
        if (!File.Exists(path)) return null;
        try
        {
            if (new FileInfo(path).Length > 4 * 1024) return new(null, true);
            using var document = JsonDocument.Parse(File.ReadAllText(path, System.Text.Encoding.UTF8));
            var root = document.RootElement;
            if (root.ValueKind != JsonValueKind.Object) return new(null, true);
            var done = !root.TryGetProperty("done", out var value) || value.ValueKind != JsonValueKind.False;
            var id = root.TryGetProperty("presetId", out var preset) && preset.ValueKind == JsonValueKind.String ? preset.GetString() : null;
            return new(id, done || id is null);
        }
        catch (Exception error) when (error is JsonException or IOException or UnauthorizedAccessException)
        {
            return new(null, true);
        }
    }

    /// <summary>
    /// After a read: kept choices restored, and the one-time switch shown on the active preset. Returns whether the
    /// 夜影 line is due. Writes nothing.
    /// </summary>
    private bool ApplyVisorAppearances(List<OverlayWorkspacePresetSnapshot> presets, IDictionary<string, string> observed)
    {
        _switchPresetId = null;
        if (!V2Mode) return false;
        var (kept, atmosphereByPreset) = ReadKeptAppearance(observed);
        for (var i = 0; i < presets.Count; i++)
        {
            var preset = presets[i];
            if (preset.StorageState == "corrupt") continue;
            if (atmosphereByPreset.TryGetValue(preset.Id, out var atmosphere))
                preset = presets[i] = preset with { Settings = preset.Settings with { VisorModuleAtmosphere = atmosphere } };
            if (!IsVisorOnly(preset.Settings)) continue;
            if (kept.TryGetValue(preset.Id, out var skin) && KeptAppearances.Contains(skin))
                presets[i] = preset with { Settings = preset.Settings with { RequestedSkin = skin } };
        }
        if (!_hasLegacyAppearance(OverlaySkin.NightShadow)) return false;
        var marker = ReadSwitch();
        var switched = marker is { Done: true };
        if (!switched && EarlierChoseAppearance(OverlaySkin.NightShadow))
        {
            // R1 P2: the earlier file decides what this read shows, so it is part of the revision.
            observed["earlier/nightshade-choice"] = "1";
            // R2 P1: once a write has fixed the switched preset, only that preset is switched, active or not; before
            // that, the active one.
            var index = marker?.PresetId is { } fixedId
                ? presets.FindIndex(preset => preset.Id.Equals(fixedId, StringComparison.OrdinalIgnoreCase))
                : presets.FindIndex(preset => preset.IsActive);
            // A choice made in this version (kept here) is the user's; it is never switched. The fixed preset may already
            // hold 夜影 in its own settings (another write, such as activating it, stored what was shown) and stays the
            // switched one until its choice is kept.
            var target = index >= 0 ? presets[index] : null;
            var alreadyShown = target is not null && marker?.PresetId is not null &&
                target.Settings.Skin == OverlaySkin.Visor && target.Settings.EffectiveRequestedSkin == OverlaySkin.NightShadow;
            if (target is not null && target.StorageState != "corrupt" && (IsVisorOnly(target.Settings) || alreadyShown) &&
                !kept.ContainsKey(target.Id))
            {
                presets[index] = target with { Settings = target.Settings with { RequestedSkin = OverlaySkin.NightShadow } };
                _switchPresetId = target.Id;
                switched = true;
            }
        }
        return switched && !MarkerExists(NoticeFile);
    }

    /// <summary>A preset written now keeps its visor appearance and module atmosphere beside it.</summary>
    private void AddKeptAppearanceWrite(IDictionary<string, string> writes, string id, OverlayDisplaySettings settings)
    {
        if (!V2Mode) return;
        var (kept, atmosphere) = ReadKeptAppearance(new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase), writes);
        var chosen = settings.Skin == OverlaySkin.Visor && KeptAppearances.Contains(settings.EffectiveRequestedSkin)
            ? settings.EffectiveRequestedSkin
            : OverlaySkin.Visor;
        kept[id] = chosen;
        atmosphere[id] = settings.VisorModuleAtmosphere;
        if (!TryStageKeptAppearance(writes, kept, atmosphere))
        {
            var manifest = writes.TryGetValue(PresetManifestFile, out var stagedManifest)
                ? stagedManifest : ReadOptional(PresetManifestFile, new Dictionary<string, string>());
            var live = InformationOverlayPresetCodec.ParseManifest(manifest, out _)
                .Select(entry => entry.Id).ToHashSet(StringComparer.OrdinalIgnoreCase);
            live.Add(id);
            foreach (var preset in kept.Keys.Where(key => !live.Contains(key)).ToArray())
                kept.Remove(preset);
            foreach (var preset in atmosphere.Where(pair => !live.Contains(pair.Key) || pair.Value)
                         .Select(pair => pair.Key).ToArray())
                atmosphere.Remove(preset);

            if (!TryStageKeptAppearance(writes, kept, atmosphere))
            {
                System.Diagnostics.Trace.TraceWarning("overlay-appearance-retention-limit | after compaction");
                // Let the settings save proceed while preserving existing kept choices.
                return;
            }
        }
        _keptWritten.Add(id);
    }

    /// <summary>A deleted preset's kept choice goes in the same write (R1 P3: the file never grows with deleted presets).</summary>
    private void RemoveKeptAppearance(IDictionary<string, string> writes, string id)
    {
        if (!V2Mode) return;
        var (kept, atmosphere) = ReadKeptAppearance(new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase), writes);
        var removed = kept.Remove(id);
        removed |= atmosphere.Remove(id);
        if (removed) TryStageKeptAppearance(writes, kept, atmosphere);
    }

    private static bool TryStageKeptAppearance(IDictionary<string, string> writes,
        Dictionary<string, OverlaySkin> kept, Dictionary<string, bool> atmosphere)
    {
        var payload = JsonSerializer.Serialize(new KeptAppearanceFile(1,
            kept.ToDictionary(pair => pair.Key, pair => pair.Value.ToString(), StringComparer.OrdinalIgnoreCase),
            DateTimeOffset.UtcNow, atmosphere), MarkerJson);
        if (Encoding.UTF8.GetByteCount(payload) > MaxAppearanceFileBytes) return false;
        writes[AppearanceFile] = payload;
        return true;
    }

    /// <summary>
    /// The first write after the switch was shown fixes which preset is switched (R2 P1: activating another preset no
    /// longer moves it); the write that stores that preset's final choice (夜影, or the visor the user chose instead) marks
    /// it done (R1 P1). Renaming, duplicating or activating leaves it pending.
    /// </summary>
    private void AddSwitchWrite(IDictionary<string, string> writes)
    {
        if (_switchPresetId is not { } id || ReadSwitch() is { Done: true }) return;
        var done = _keptWritten.Contains(id);
        if (!done && ReadSwitch() is not null) return;
        writes[SwitchFile] = SerializeSwitch(id, done);
    }

    private static string SerializeSwitch(string id, bool done) =>
        JsonSerializer.Serialize(new { schemaVersion = 1, presetId = id, done, writtenAtUtc = DateTimeOffset.UtcNow }, MarkerJson);

    /// <summary>The 夜影 line was closed or the appearance center opened: it does not come back.</summary>
    internal void DismissNightShadowNotice()
    {
        lock (StorageGate)
        {
            try
            {
                if (!V2Mode || !_hasLegacyAppearance(OverlaySkin.NightShadow) || MarkerExists(NoticeFile)) return;
                var writes = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
                {
                    [NoticeFile] = JsonSerializer.Serialize(new { schemaVersion = 1, shownAtUtc = DateTimeOffset.UtcNow }, MarkerJson)
                };
                if (_switchPresetId is { } id && !MarkerExists(SwitchFile))
                    writes[SwitchFile] = SerializeSwitch(id, done: false);
                AddCarriedWrite(writes);
                ApplyFileTransaction(writes, new HashSet<string>());
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException)
            {
                throw new OverlaySettingsException("overlay.workspace_write_failed", true, error);
            }
        }
    }

    internal const string VerdictSwitchFile = "overlay.verdict-switch.json";
    internal const string VerdictNoticeFile = "overlay.verdict-notice.json";
    private string? _earlierVerdictPresetId;
    private bool _verdictNoticeDue;
    private readonly HashSet<string> _verdictPresets = new(StringComparer.OrdinalIgnoreCase);

    private bool ApplyVerdictAppearance(List<OverlayWorkspacePresetSnapshot> presets, IDictionary<string, string> observed)
    {
        _verdictPresets.Clear();
        _earlierVerdictPresetId = null;
        _verdictNoticeDue = false;
        if (!V2Mode || !_hasLegacyAppearance(OverlaySkin.Verdict)) return false;

        var marker = ReadSwitch(VerdictSwitchFile);
        var (kept, _) = ReadKeptAppearance(observed);
        for (var index = 0; index < presets.Count; index++)
        {
            var preset = presets[index];
            if (preset.StorageState == "corrupt" || preset.Settings.Skin != OverlaySkin.Verdict ||
                preset.Settings.EffectiveRequestedSkin != OverlaySkin.Verdict)
                continue;
            presets[index] = AsNewVerdict(preset);
            _verdictPresets.Add(preset.Id);
        }

        // The shared choice has its own target. Converting a different preset's legacy choice does not consume it.
        if (marker is not { Done: true } && EarlierChoseAppearance(OverlaySkin.Verdict))
        {
            observed["earlier/verdict-choice"] = "1";
            var index = marker?.PresetId is { } id
                ? presets.FindIndex(preset => preset.Id.Equals(id, StringComparison.OrdinalIgnoreCase))
                : presets.FindIndex(preset => preset.IsActive);
            if (index >= 0)
            {
                var preset = presets[index];
                var storedSwitch = marker is not null && preset.Settings.Skin == OverlaySkin.Visor &&
                    preset.Settings.EffectiveRequestedSkin == OverlaySkin.Verdict;
                if (preset.StorageState != "corrupt" && !kept.ContainsKey(preset.Id) &&
                    (IsVisorOnly(preset.Settings) || storedSwitch))
                {
                    presets[index] = AsNewVerdict(preset);
                    _earlierVerdictPresetId = preset.Id;
                }
            }
        }
        return _verdictNoticeDue = (_verdictPresets.Count > 0 || _earlierVerdictPresetId is not null ||
            marker is { Done: true }) && !MarkerExists(VerdictNoticeFile);
    }

    private static OverlayWorkspacePresetSnapshot AsNewVerdict(OverlayWorkspacePresetSnapshot preset) =>
        preset with { Settings = preset.Settings with { Skin = OverlaySkin.Visor, RequestedSkin = OverlaySkin.Verdict } };

    private void AddVerdictSwitchWrite(IDictionary<string, string> writes)
    {
        var id = _earlierVerdictPresetId ?? _verdictPresets.FirstOrDefault(_keptWritten.Contains);
        if (id is null || ReadSwitch(VerdictSwitchFile) is { Done: true }) return;
        var done = _keptWritten.Contains(id);
        if (done || !MarkerExists(VerdictSwitchFile))
            writes[VerdictSwitchFile] = SerializeSwitch(id, done);
    }

    internal void DismissVerdictNotice()
    {
        lock (StorageGate)
        {
            try
            {
                if (!V2Mode || !_hasLegacyAppearance(OverlaySkin.Verdict) || !_verdictNoticeDue || MarkerExists(VerdictNoticeFile)) return;
                var writes = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
                {
                    [VerdictNoticeFile] = JsonSerializer.Serialize(new { schemaVersion = 1, shownAtUtc = DateTimeOffset.UtcNow }, MarkerJson)
                };
                if (_earlierVerdictPresetId is { } id && !MarkerExists(VerdictSwitchFile))
                    writes[VerdictSwitchFile] = SerializeSwitch(id, done: false);
                AddCarriedWrite(writes);
                ApplyFileTransaction(writes, new HashSet<string>());
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException)
            {
                throw new OverlaySettingsException("overlay.workspace_write_failed", true, error);
            }
        }
    }
}
