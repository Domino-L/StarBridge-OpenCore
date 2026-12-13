namespace StarBridge.HostRuntime.Overlay;

using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using StarBridge.Core.Overlay;

internal sealed partial class OverlayWorkspaceStore
{
    internal const string Background074File = "overlay.background-074.json";
    private const int MaxBackground074Bytes = 256 * 1024;
    private const double DefaultPlate = InformationOverlayDefaults.BackgroundOpacity;
    private const double LegacyKnee = InformationOverlayDefaults.LegacyBackgroundScale;

    private sealed record SavedBackground([property: JsonRequired] double Plate, [property: JsonRequired] double Legacy);
    private sealed record BackgroundFile(int SchemaVersion, Dictionary<string, Dictionary<string, SavedBackground>> Presets);
    private Dictionary<string, Dictionary<string, SavedBackground>> _background074 = new(StringComparer.OrdinalIgnoreCase);

    private static string BackgroundModule(string key) => key.ToUpperInvariant() switch
    {
        "NOTICE" => "top",
        "SQUADS" => "squads",
        "MEMBERS" => "team",
        "CHAT" => "chat",
        _ => throw new ArgumentOutOfRangeException(nameof(key)),
    };

    private static double LegacyDefaultBackground(string module) => module is "events" or "chat" ? 0.15 : 0.08;

    private static InformationOverlayLayoutItem WithBackground(InformationOverlayLayoutItem item, double opacity) =>
        new(item.Key, item.X, item.Y, item.Width, item.Height, item.HorizontalAnchor, item.VerticalAnchor,
            item.IsLocked, item.TextOpacity, opacity, item.DecorationOpacity);

    // The old value's meaning is how 0.7.3 drew it, and 0.7.3 drew every visor preset with the default visor (夜影 and 裁决
    // were hidden there). So a 夜影 or 裁决 preset converts on the default visor's curve too, which also keeps a preset whose
    // commercial appearance falls back to the default visor looking the same (review 11-28, P2-1 / P2-5).
    private static double? LegacyReference(OverlayDisplaySettings settings, string module)
    {
        if (settings.Skin != OverlaySkin.Visor || module == "squads") return null;
        return module == "top" ? InformationOverlayDefaults.VisorHaze * 0.85 : 0.13;
    }

    private static double LegacyToPlate(OverlayDisplaySettings settings, string module, double legacy)
    {
        if (LegacyReference(settings, module) is not { } reference) return legacy;
        return legacy <= LegacyKnee
            ? reference * legacy / LegacyKnee
            : reference + (1 - reference) * (legacy - LegacyKnee) / (1 - LegacyKnee);
    }

    private static double PlateToLegacy(OverlayDisplaySettings settings, string module, double plate)
    {
        if (LegacyReference(settings, module) is not { } reference) return plate;
        var legacy = plate <= reference
            ? LegacyKnee * plate / reference
            : LegacyKnee + (1 - LegacyKnee) * (plate - reference) / (1 - reference);
        return RoundBackground(legacy);
    }

    private static double RoundBackground(double opacity) => Math.Round(Math.Clamp(opacity, 0, 1), 2);

    private BackgroundFile? ReadBackground074(IDictionary<string, string> observed)
    {
        try
        {
            var payload = ReadOptional(Background074File, observed, MaxBackground074Bytes);
            if (payload is null || Encoding.UTF8.GetByteCount(payload) > MaxBackground074Bytes) return null;
            var file = JsonSerializer.Deserialize<BackgroundFile>(payload, MarkerJson);
            return file is { SchemaVersion: 1 } ? file : null;
        }
        catch (Exception error) when (error is JsonException or NotSupportedException or IOException or UnauthorizedAccessException)
        {
            return null;
        }
    }

    private void ApplyBackground074(List<OverlayWorkspacePresetSnapshot> presets, IDictionary<string, string> observed)
    {
        var file = ReadBackground074(observed);
        _background074 = new(StringComparer.OrdinalIgnoreCase);
        for (var i = 0; i < presets.Count; i++)
        {
            var preset = presets[i];
            if (preset.StorageState == "corrupt") continue;
            var previous = file?.Presets?.GetValueOrDefault(preset.Id);
            var pairs = new Dictionary<string, SavedBackground>(StringComparer.Ordinal);
            double Plate(string module, double legacy)
            {
                legacy = RoundBackground(legacy);
                var saved = previous?.GetValueOrDefault(module);
                var plate = saved is { Plate: >= 0 and <= 1 } && saved.Legacy == legacy
                    ? saved.Plate
                    : legacy == LegacyDefaultBackground(module)
                        ? DefaultPlate
                        : RoundBackground(LegacyToPlate(preset.Settings, module, legacy));
                pairs[module] = new(plate, legacy);
                return plate;
            }
            presets[i] = preset with
            {
                Settings = preset.Settings with { EventNotificationBackgroundOpacity = Plate("events", preset.Settings.EventNotificationBackgroundOpacity) },
                Layout = preset.Layout.Select(item => WithBackground(item, Plate(BackgroundModule(item.Key), item.BackgroundOpacity))).ToArray(),
            };
            _background074[preset.Id] = pairs;
        }
    }

    private (OverlayDisplaySettings Settings, IReadOnlyList<InformationOverlayLayoutItem> Layout) BackgroundForStorage(
        string presetId, OverlayDisplaySettings settings, IReadOnlyList<InformationOverlayLayoutItem> layout)
    {
        var pairs = new Dictionary<string, SavedBackground>(StringComparer.Ordinal);
        double Legacy(string module, double plate)
        {
            plate = RoundBackground(plate);
            var legacy = PlateToLegacy(settings, module, plate);
            pairs[module] = new(plate, legacy);
            return legacy;
        }
        var outputSettings = settings with { EventNotificationBackgroundOpacity = Legacy("events", settings.EventNotificationBackgroundOpacity) };
        var outputLayout = layout.Select(item => WithBackground(item, Legacy(BackgroundModule(item.Key), item.BackgroundOpacity))).ToArray();
        _background074[presetId] = pairs;
        return (outputSettings, outputLayout);
    }

    private void PrepareBackground074Csv(OverlayWorkspaceReadResult current, IReadOnlyList<InformationOverlayPresetEntry> entries,
        IDictionary<string, string> writes)
    {
        var active = writes.TryGetValue(ActivePresetFile, out var stagedActive) ? stagedActive : current.ActivePresetId;
        var global = writes.ContainsKey(SettingsFile) && writes.ContainsKey(LayoutFile);
        var globalStaged = false;
        foreach (var entry in entries)
        {
            var settingsKey = PresetFile(entry.Id, "settings");
            var layoutKey = PresetFile(entry.Id, "layout");
            if (!writes.TryGetValue(settingsKey, out var settings) || !writes.TryGetValue(layoutKey, out var layout)) continue;
            var pair = BackgroundForStorage(entry.Id, OverlayDisplaySettings.Parse(settings),
                InformationOverlayLayoutItem.ParseMany(layout).ToArray());
            writes[settingsKey] = pair.Settings.Serialize();
            writes[layoutKey] = InformationOverlayLayoutItem.SerializeMany(pair.Layout);
            if (!global || entry.Id != active) continue;
            writes[SettingsFile] = writes[settingsKey];
            writes[LayoutFile] = writes[layoutKey];
            globalStaged = true;
        }
        if (!global || globalStaged) return;
        var retained = _background074[active];
        var globalSettings = OverlayDisplaySettings.Parse(writes[SettingsFile]);
        var globalLayout = InformationOverlayLayoutItem.ParseMany(writes[LayoutFile]);
        writes[SettingsFile] = (globalSettings with { EventNotificationBackgroundOpacity = retained["events"].Legacy }).Serialize();
        writes[LayoutFile] = InformationOverlayLayoutItem.SerializeMany(globalLayout.Select(item =>
            WithBackground(item, retained[BackgroundModule(item.Key)].Legacy)));
    }

    private void StageBackground074(IReadOnlyList<InformationOverlayPresetEntry> entries, IDictionary<string, string> writes)
    {
        var live = entries.Select(entry => entry.Id).ToHashSet(StringComparer.OrdinalIgnoreCase);
        foreach (var id in _background074.Keys.Where(id => !live.Contains(id)).ToArray())
            _background074.Remove(id);
        var payload = JsonSerializer.Serialize(new BackgroundFile(1, _background074), MarkerJson);
        if (Encoding.UTF8.GetByteCount(payload) > MaxBackground074Bytes)
            throw new OverlaySettingsException("overlay.workspace_write_failed");
        writes[Background074File] = payload;
    }
}
