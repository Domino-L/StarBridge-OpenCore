namespace StarBridge.HostRuntime.Overlay;

internal enum RallyKeysState { Saved, Backup, Unavailable }

/// <summary>The rally keys a rally actually uses: the saved pair, the backup pair when the saved one collides with the
/// information or menu key, or none when both collide (empty bindings).</summary>
internal readonly record struct RallyKeysInUse(string Accept, string Decline, RallyKeysState State, string? Conflict);

internal static class RallyHotkeyBindings
{
    // R1 P1 (11-23): the backup pair when the saved pair collides with the information or menu key. Checked against the
    // game key table (4.10.2 defaults): 8, 0 and every Ctrl+Alt combination are unbound; left Ctrl alone is bound
    // (prone on foot, strafe down in flight), so the game also reacts to Ctrl as it is pressed.
    internal const string BackupAccept = "Ctrl+Alt+8", BackupDecline = "Ctrl+Alt+0";

    /// <summary>The pair a rally uses now, given the live information and menu keys; the banner and the routes take the same pair.</summary>
    internal static RallyKeysInUse Resolve(string accept, string decline, string? information, string? menu)
    {
        var conflict = ValidationError(accept, decline, information, menu);
        if (conflict is null) return new(Normalize(accept)!, Normalize(decline)!, RallyKeysState.Saved, null);
        if (ValidationError(BackupAccept, BackupDecline, information, menu) is null &&
            !(Normalize(accept) == BackupAccept && Normalize(decline) == BackupDecline))
            return new(BackupAccept, BackupDecline, RallyKeysState.Backup, conflict);
        return new("", "", RallyKeysState.Unavailable, conflict);
    }

    internal static string? ValidationError(string accept, string decline, string? information, string? menu = null)
    {
        if (IsReserved(accept) || IsReserved(decline)) return "rally_hotkey_reserved";
        var acceptChord = Normalize(accept);
        var declineChord = Normalize(decline);
        if (acceptChord is null || declineChord is null) return "rally_hotkey_invalid";
        if (acceptChord == declineChord) return "rally_hotkey_duplicate";
        var menuChord = Normalize(menu);
        if (acceptChord is "Alt+M" || declineChord is "Alt+M" || acceptChord == menuChord || declineChord == menuChord)
            return "rally_hotkey_menu";
        var informationChord = Normalize(information);
        if (acceptChord == informationChord || declineChord == informationChord) return "rally_hotkey_information";
        return null;
    }

    private static bool IsReserved(string? binding)
    {
        if (string.IsNullOrWhiteSpace(binding)) return false;
        var parts = binding.ToUpperInvariant().Split('+', StringSplitOptions.TrimEntries);
        var key = parts[^1];
        return key is "ESC" or "ESCAPE" ||
            parts.Contains("ALT") && (key is "TAB" or "F4" ||
                key is "DEL" or "DELETE" && (parts.Contains("CTRL") || parts.Contains("CONTROL")));
    }

    internal static string? Normalize(string? binding)
    {
        if (string.IsNullOrWhiteSpace(binding)) return null;
        var parts = binding.ToUpperInvariant().Split('+', StringSplitOptions.TrimEntries);
        var key = parts[^1];
        if (key is ['D', >= '0' and <= '9']) key = key[1..];
        var function = key is ['F', >= '1' and <= '9'] or ['F', '1', '0' or '1' or '2'];
        if (!function && !(parts.Length > 1 && key is [>= 'A' and <= 'Z' or >= '0' and <= '9'])) return null;
        var modifiers = new HashSet<string>(StringComparer.Ordinal);
        foreach (var part in parts.AsSpan(0, parts.Length - 1))
        {
            var modifier = part switch
            {
                "CTRL" or "CONTROL" => "Ctrl",
                "ALT" => "Alt",
                "SHIFT" => "Shift",
                "WIN" or "WINDOWS" => "Win",
                _ => null
            };
            if (modifier is null || !modifiers.Add(modifier)) return null;
        }
        // Esc, Tab and Delete are outside the supported primary keys.
        if (key == "F4" && modifiers.Contains("Alt")) return null;
        return string.Join("+", new[] { "Ctrl", "Alt", "Shift", "Win" }.Where(modifiers.Contains).Append(key));
    }
}
