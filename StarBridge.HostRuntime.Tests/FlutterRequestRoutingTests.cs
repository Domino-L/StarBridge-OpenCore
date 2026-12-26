using System.Text.RegularExpressions;
using StarBridge.HostRuntime;

internal static class FlutterRequestRoutingTests
{
    // These are dispatcher slots, not a second list of route predicates. DispatchAsync
    // consumes MatchesRoute as well; absent optional modules do not change ownership.
    private static readonly string[] Owners = [
        "_firstUse", "_firstUseStartup", "_firstUseOnlineInstallation", "_firstUseMode",
        "_firstUseOnlineReview", "_firstUseOverlayObservation", "_guideState", "_pointsShopTab",
        "_firstUseStatistics", "_firstUseDeviceReview", "_menuScreenshotDirectory", "_menuBrowserResume",
        "_menuHotkeys", "_helpSupport", "_storageMigration", "_clientRestart", "_wallpapers", "_updates", "_playerActivity",
        "_clientLicense", "_overlayRuntimeStatus", "_telemetry", "_runtimeFacts", "_localEventClear", "_localEventExport",
        "_localHistory", "_playReminder", "_execHangar", "_keyBindings", "_support", "_notificationPolicies",
        "_notifications", "_audio", "_notificationDnd", "_hangarSandbox", "_catalog", "_shipSpecifications",
        "_marketplacePublic", "_publicImages", "_account", "_host",
        "_applicationPreferences", "_overlay", "_appearanceLivePreview", "_contractRecords", "_officialStatus", "_homeNews"];

    internal static string? Owner(string name) => Owners.FirstOrDefault(owner => CompositeBridgeDispatcher.MatchesRoute(name, owner));

    internal static Task InventoryIsCurrent()
    {
        var root = RepositoryRoot();
        var rows = File.ReadLines(InventoryPath(root))
            .Where(line => line.Length != 0 && !line.StartsWith('#'))
            .Select(line => line.Split('\t')).ToArray();
        var names = rows.Select(row => row[0]).ToHashSet(StringComparer.Ordinal);
        var failures = rows.Select(row => row[1]).Distinct(StringComparer.Ordinal)
            .Where(file => !File.Exists(Path.Combine(root, file)))
            .Select(file => $"Missing Flutter file: {file}").ToList();

        // Direct call forms from the resolution column, including wrapper calls.
        // Constants/conditionals stay explicitly reviewed in the inventory. This is
        // a call-site guard, not a Dart resolver or a fingerprint of unrelated UI.
        var callNames = new HashSet<string>(StringComparer.Ordinal)
        {
            "request", "beginRequest", "_request", "_call", "_hall",
            "_invitationSendOperation", "_reading", "_receive", "_recoverPassword",
            "_send", "_writeOwnership", "send", "sendRequest"
        };
        var literalCount = 0;
        var interpolatedCount = 0;
        var nonLiteralCount = 0;
        var operationCount = 0;
        foreach (var file in Directory.EnumerateFiles(Path.Combine(root, "StarBridge.Flutter", "lib"), "*.dart", SearchOption.AllDirectories)
                     .OrderBy(file => file, StringComparer.Ordinal))
        {
            var source = File.ReadAllText(file);
            var tokens = DartTokens.Matches(source).Cast<Match>()
                .Where(token => !token.Groups["comment"].Success).ToArray();
            for (var i = 0; i + 2 < tokens.Length; i++)
            {
                if (!callNames.Contains(tokens[i].Value) || tokens[i + 1].Value != "(") continue;
                var argument = tokens[i + 2];
                // Wrapper declarations use a typed first parameter, not an argument.
                if (argument.Value is "String" or "{" or ")") continue;
                if (!argument.Groups["literal"].Success)
                {
                    nonLiteralCount++;
                    continue;
                }
                var literal = argument.Value;
                var raw = literal.StartsWith('r');
                var quoteStart = raw ? 1 : 0;
                var quoteLength = literal.AsSpan(quoteStart).StartsWith(new string(literal[quoteStart], 3)) ? 3 : 1;
                var value = literal.Substring(quoteStart + quoteLength, literal.Length - quoteStart - 2 * quoteLength);
                // Wrapper operations such as _request('read') and window-channel
                // commands are not complete Bridge names. Their composed request
                // is guarded at the interpolated/variable session call instead.
                var sessionCall = i >= 2 && tokens[i - 1].Value == "." &&
                    tokens[i - 2].Value is "session" or "_session" or "bridge" or "scm";
                if (!sessionCall && !value.Contains('.') && !value.Contains('$'))
                {
                    operationCount++;
                    continue;
                }
                var dollar = raw ? -1 : Regex.Match(value, @"(?<!\\)(?:\\\\)*\$") is { Success: true } interpolation
                    ? interpolation.Index + interpolation.Length - 1 : -1;
                bool known;
                if (dollar >= 0)
                {
                    interpolatedCount++;
                    var prefix = value[..dollar];
                    known = names.Any(name => name.StartsWith(prefix, StringComparison.Ordinal));
                }
                else
                {
                    literalCount++;
                    known = names.Contains(value);
                }
                if (!known)
                {
                    var relative = Path.GetRelativePath(root, file).Replace('\\', '/');
                    var line = 1 + source.AsSpan(0, tokens[i].Index).Count('\n');
                    failures.Add($"{relative}:{line} {value}");
                }
            }
        }
        Console.WriteLine($"Flutter request scan: {literalCount} literals, {interpolatedCount} interpolated literals, {nonLiteralCount} non-literal arguments ignored (inventory-reviewed), {operationCount} wrapper/window operation fragments.");
        foreach (var failure in failures) Console.WriteLine(failure);
        if (failures.Count != 0)
            throw new InvalidOperationException($"Flutter request inventory scan failed: {failures.Count} missing request names/prefixes or files.\n" + string.Join("\n", failures));
        return Task.CompletedTask;
    }

    internal static async Task EveryRequestHasAnOwner()
    {
        var rows = File.ReadLines(InventoryPath(RepositoryRoot())).Where(line => !line.StartsWith('#') && line.Length != 0)
            .Select(line => line.Split('\t')).ToArray();
        // The local-records parity entry point must remain part of this routing
        // contract even though its caller passes the capability through a constant.
        if (!rows.Any(row => row[0] == "localRecords.settings"))
            throw new InvalidOperationException("Flutter request inventory is missing localRecords.settings.");
        // The only legacy call is unreachable with the current Host: it always
        // advertises canEnterOffline=false. Never restore that retired route.
        var retired = rows.Where(row => row[3] == "retired: canEnterOffline=false").ToArray();
        if (retired.Length != 1 || retired[0][0] != "onboarding.mode.offline" || Owner(retired[0][0]) is not null)
            throw new InvalidOperationException("The retired offline transition must stay explicitly closed.");
        var active = rows.Except(retired).ToArray();
        var missing = active.Where(row => Owner(row[0]) is null).ToArray();
        foreach (var row in missing) Console.WriteLine($"UNROUTED {row[0]} {row[1]}:{row[2]}");
        if (missing.Length != 0) throw new InvalidOperationException($"{missing.Length}/{rows.Length} Flutter requests have no composite owner.");
        // Exercise the actual composite as well for the account-owned inventory,
        // with inert owners so this cannot invoke network or account business.
        await CompositeBridgeDispatcherTests.RoutesAccountRequests(active.Where(row => Owner(row[0]) == "_account").Select(row => row[0]));
        foreach (var row in active) Console.WriteLine($"REQUEST\t{row[0]}\t{Owner(row[0])}");
        foreach (var capability in AccountBridgeRuntime.AdvertisedCapabilities)
            Console.WriteLine($"CAPABILITY\t{capability}\t{Owner(capability) ?? "flag-only"}");
        if (Owner("unregistered.get") is not null) throw new InvalidOperationException("Unknown routes must stay closed.");
        Console.WriteLine($"Flutter requests: {active.Length} routed, 0 unrouted; 1 retired unreachable caller stays closed.");
    }

    // Tokenize before matching calls so comments and string contents cannot become
    // call sites. Whitespace is omitted, allowing the first argument on later lines.
    private static readonly Regex DartTokens = new(
        "(?<comment>//[^\\r\\n]*|/\\*[\\s\\S]*?\\*/)|" +
        "(?<literal>r?(?:'''[\\s\\S]*?'''|\"\"\"[\\s\\S]*?\"\"\"|'(?:\\\\[\\s\\S]|[^'\\\\])*'|\"(?:\\\\[\\s\\S]|[^\"\\\\])*\"))|" +
        "[A-Za-z_$][A-Za-z0-9_$]*|[^\\s]",
        RegexOptions.CultureInvariant);

    private static string InventoryPath(string root) => Path.Combine(root, "StarBridge.HostRuntime.Tests", "FlutterRequestInventory.tsv");

    internal static string RepositoryRoot()
    {
        foreach (var start in new[] { Environment.CurrentDirectory, AppContext.BaseDirectory })
            for (var directory = new DirectoryInfo(start); directory is not null; directory = directory.Parent)
                if (Directory.Exists(Path.Combine(directory.FullName, "StarBridge.Flutter", "lib"))) return directory.FullName;
        throw new InvalidOperationException("Flutter lib source is required for the routing inventory guard.");
    }
}
