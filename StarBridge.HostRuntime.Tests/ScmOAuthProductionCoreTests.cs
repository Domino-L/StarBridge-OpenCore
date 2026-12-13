using System.Reflection;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Auth;

/// 0.7.4 (D371 B): the production options always use SCM Core for direct
/// messages, groups and rooms. The two retired TEST variables change nothing,
/// and no static switch is left on the options type.
internal static class ScmOAuthProductionCoreTests
{
    private static readonly string[] Retired =
        ["STARBRIDGE_SCM_UNIFIED_DIRECT_TEST", "STARBRIDGE_SCM_CORE_SPACES_TEST"];
    // Setting either property (object initializer or `with`); reading is fine.
    private static readonly System.Text.RegularExpressions.Regex Assignment =
        new(@"(CoreDirectChat|CoreSpacesChat)\s*=(?!=)");
    private static void Check(bool ok, string message) { if (!ok) throw new Exception(message); }

    internal static void Verify()
    {
        var saved = Retired.ToDictionary(name => name, Environment.GetEnvironmentVariable);
        try
        {
            foreach (var value in new string?[] { null, "false", "true", "0" })
            {
                foreach (var name in Retired) Environment.SetEnvironmentVariable(name, value);
                var options = ScmOAuthOptions.CreateDefault();
                var routed = ScmOAuthOptions.Create(ScmEnvironmentSettings.Load(), route: null);
                Check(routed.CoreDirectChat && routed.CoreSpacesChat, "Create(settings, route) uses Core too");
                Check(options.CoreDirectChat && options.CoreSpacesChat &&
                    options.UnifiedDirectEnabled && options.CoreSpacesEnabled,
                    $"Production options use Core whatever the retired variables say ({value ?? "unset"})");
                Check(options.SignInScope.EndsWith(
                    " social.chat.read social.chat.write social.space.read social.space.write", StringComparison.Ordinal),
                    "Production sign-in always asks for the chat, group and room scopes");
            }
        }
        finally
        {
            foreach (var (name, value) in saved) Environment.SetEnvironmentVariable(name, value);
        }
        var statics = typeof(ScmOAuthOptions)
            .GetMembers(BindingFlags.Static | BindingFlags.Public | BindingFlags.NonPublic)
            .Select(member => member.Name)
            .Where(name => name.Contains("Requested", StringComparison.Ordinal) ||
                name.Contains("LocalTest", StringComparison.Ordinal) ||
                name.Contains("LocalHttpOrigin", StringComparison.Ordinal))
            .ToArray();
        Check(statics.Length == 0, "No switch or loopback gate is left on ScmOAuthOptions: " + string.Join(", ", statics));
        foreach (var name in new[] { nameof(ScmOAuthOptions.CoreDirectChat), nameof(ScmOAuthOptions.CoreSpacesChat) })
        {
            var property = typeof(ScmOAuthOptions).GetProperty(name, BindingFlags.Instance | BindingFlags.NonPublic);
            Check(property is { GetMethod.IsAssembly: true, SetMethod.IsAssembly: true },
                $"{name} stays internal (not public)");
        }
        // Production projects never set the backend: only ScmOAuthOptions.cs
        // and tests may name the two properties (WPF, NativeHost, overlay and
        // update helper can see HostRuntime internals, so a source gate).
        var root = RepositoryRoot();
        var offenders = Directory.EnumerateFiles(root, "*.cs", SearchOption.AllDirectories)
            .Where(path => !path.Contains($"{Path.DirectorySeparatorChar}obj{Path.DirectorySeparatorChar}") &&
                !path.Contains($"{Path.DirectorySeparatorChar}bin{Path.DirectorySeparatorChar}"))
            .Where(path => !Path.GetRelativePath(root, path).Split(Path.DirectorySeparatorChar)[0]
                .EndsWith(".Tests", StringComparison.Ordinal))
            .Where(path => !path.EndsWith($"Auth{Path.DirectorySeparatorChar}ScmOAuthOptions.cs", StringComparison.Ordinal))
            .Where(path => Assignment.IsMatch(File.ReadAllText(path)))
            .Select(path => Path.GetRelativePath(root, path))
            .ToArray();
        Check(offenders.Length == 0, "Production code must not set the chat backend (assignment found): " + string.Join(", ", offenders));
        var capabilities = AccountBridgeRuntime.AdvertisedCapabilities;
        Check(capabilities.Contains("socialSpaces.core") && capabilities.Contains("directMessages.core") &&
            !capabilities.Any(name => name.StartsWith("partyRooms.", StringComparison.Ordinal)),
            "The Host advertises Core messages and spaces, never the retired Relay rooms");
    }

    private static string RepositoryRoot()
    {
        for (var directory = new DirectoryInfo(AppContext.BaseDirectory); directory is not null; directory = directory.Parent)
            if (Directory.Exists(Path.Combine(directory.FullName, "StarBridge.HostRuntime")) &&
                Directory.Exists(Path.Combine(directory.FullName, "StarBridge.HostRuntime.Tests")))
                return directory.FullName;
        throw new Exception("Repository root with StarBridge.HostRuntime not found");
    }
}
