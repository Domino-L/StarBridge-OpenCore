using System.Globalization;
using System.Text.Json;

namespace StarBridge.Core.Overlay;

public enum NightfallHologram { Above, AtEdge, Below }
public enum NightfallLightbox { Stereo = 0, Scope = 2, Waterfall = 3, Mixer = 4, Lettering = 7, Trim = 8 }
public enum NightfallBeatSource { FullRange, Kick, Snare, Cymbal }
public enum NightfallBeatSensitivity { Low, Medium, High }
public enum NightfallTitleBeat { Still, Step, Shake }
public enum NightfallAudioSource { Media, AllAudio, Game }

public sealed record NightfallVisorOptions(
    NightfallHologram Hologram = NightfallHologram.AtEdge,
    NightfallLightbox Lightbox = NightfallLightbox.Stereo,
    string Lettering = "夜幕之声",
    NightfallBeatSource BeatSource = NightfallBeatSource.FullRange,
    NightfallBeatSensitivity Sensitivity = NightfallBeatSensitivity.Medium,
    NightfallTitleBeat TitleBeat = NightfallTitleBeat.Step,
    NightfallAudioSource AudioSource = NightfallAudioSource.Media,
    float Bloom = 0.58f)
{
    public const string ProfileId = "visor-nightfall-signal";
    public const string DefaultLettering = "夜幕之声";
    public static NightfallVisorOptions Default { get; } = new();

    internal static NightfallVisorOptions Read(JsonElement? profile)
    {
        if (profile is not { } entry || entry.GetProperty("version").GetInt32() != 1)
            return Default;
        var values = entry.GetProperty("values");
        return new(
            Choice(values, "hologram", Default.Hologram),
            Choice(values, "lightbox", Default.Lightbox),
            NormalizeLettering(values.TryGetProperty("lettering", out var text) && text.ValueKind == JsonValueKind.String
                ? text.GetString() : null),
            Choice(values, "beatSource", Default.BeatSource),
            Choice(values, "sensitivity", Default.Sensitivity),
            Choice(values, "titleBeat", Default.TitleBeat),
            Choice(values, "audioSource", Default.AudioSource));
    }

    private static T Choice<T>(JsonElement values, string key, T fallback) where T : struct, Enum =>
        values.TryGetProperty(key, out var value) && value.ValueKind == JsonValueKind.String &&
        Enum.TryParse<T>(value.GetString(), out var parsed) && Enum.GetName(parsed) == value.GetString()
            ? parsed : fallback;

    public static string NormalizeLettering(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return DefaultLettering;
        text = text.Trim();
        var elements = StringInfo.GetTextElementEnumerator(text);
        var remaining = 12;
        var end = 0;
        while (elements.MoveNext())
        {
            var element = elements.GetTextElement();
            remaining -= element.Length == 1 && char.IsAscii(element[0]) ? 1 : 2;
            if (remaining < 0) break;
            end = elements.ElementIndex + element.Length;
        }
        return text[..end];
    }

    public NightfallMusicOptions Music => new(AudioSource, BeatSource, Sensitivity);
}

public readonly record struct NightfallMusicOptions(
    NightfallAudioSource AudioSource, NightfallBeatSource BeatSource, NightfallBeatSensitivity Sensitivity);
