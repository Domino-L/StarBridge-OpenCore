using System.IO;
using System.Net.Http;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace StarBridge.HostRuntime.Auth;

internal sealed record ScmEnvironmentSettings(
    string EnvironmentName,
    bool AccountAccessEnabled,
    bool RegionDiscoveryEnabled,
    Uri? RegionApiUri,
    Uri WebBaseUri,
    Uri ApiBaseUri,
    Uri ResourceBaseUri,
    Uri RelayBaseUri,
    IReadOnlySet<string> TrustedRegionHosts,
    TimeSpan RegionRequestTimeout,
    Uri? WebSocketBaseUri = null,
    bool HasExplicitRouteOverride = false, bool HasExplicitWebBaseOverride = false)
{
    internal Uri EffectiveWebSocketBaseUri => NormalizeWebSocketBase(WebSocketBaseUri ?? ResourceBaseUri);
    internal string AuthorityId => $"scm-{EnvironmentName}";

    internal string TokenVaultFileName => EnvironmentName.Equals(
        "production",
        StringComparison.Ordinal)
        ? "scm-token-vault.json"
        : $"scm-token-vault.{EnvironmentName}.json";

    internal string LegacyMigrationCredentialFileName => EnvironmentName.Equals(
        "production",
        StringComparison.Ordinal)
        ? "legacy-migration-credential.dat"
        : $"legacy-migration-credential.{EnvironmentName}.dat";

    internal bool IsDevelopment =>
        EnvironmentName.Equals("development", StringComparison.OrdinalIgnoreCase) ||
        EnvironmentName.Equals("local", StringComparison.OrdinalIgnoreCase);

    internal static ScmEnvironmentSettings Load()
    {
        var environmentName = NormalizeEnvironmentName(
            Read("STARBRIDGE_ENVIRONMENT", "production"));
        var isDevelopment =
            environmentName.Equals("development", StringComparison.OrdinalIgnoreCase) ||
            environmentName.Equals("local", StringComparison.OrdinalIgnoreCase);
        var accountAccessEnabled = isDevelopment || ReadBoolean(
            "STARBRIDGE_SCM_PRODUCTION_ACCESS_ENABLED",
            true);
        var discoveryEnabled = ReadBoolean(
            "STARBRIDGE_SCM_REGION_DISCOVERY_ENABLED",
            // 0.7.2 enables automatic domestic routing with startup and login fallback.
            !isDevelopment);
        var regionApi = ReadOptionalSecureUri("STARBRIDGE_SCM_REGION_API_URL", isDevelopment) ??
            (isDevelopment ? null : new Uri("https://scms.flowcld.com/app-api/region"));
        var webBase = ReadRuntimeUri(
            "STARBRIDGE_SCM_WEB_BASE_URL",
            isDevelopment ? "http://127.0.0.1:3000/" : "https://scm.flowcld.com/",
            isDevelopment);
        var apiBase = ReadRuntimeUri(
            "STARBRIDGE_SCM_API_BASE_URL",
            isDevelopment ? "http://127.0.0.1:18080/" : "https://scm.flowcld.com/",
            isDevelopment);
        var resourceBase = ReadRuntimeUri(
            "STARBRIDGE_SCM_RESOURCE_BASE_URL",
            isDevelopment ? "http://127.0.0.1:18081/" : "https://scm.flowcld.com/",
            isDevelopment);
        var relayBase = ReadRuntimeUri(
            "STARBRIDGE_RELAY_BASE_URL",
            isDevelopment ? "http://127.0.0.1:5058/" : "https://api.scstarbridge.com/",
            isDevelopment);
        var webSocketBase = ValidateRuntimeUri(
            "STARBRIDGE_SCM_WS_BASE_URL",
            ParseWebSocketUri("STARBRIDGE_SCM_WS_BASE_URL", Read(
                "STARBRIDGE_SCM_WS_BASE_URL",
                resourceBase.AbsoluteUri)),
            isDevelopment);
        webSocketBase = NormalizeWebSocketBase(webSocketBase);
        var trustedHosts = Read(
                "STARBRIDGE_SCM_TRUSTED_REGION_HOSTS",
                isDevelopment
                    ? string.Empty
                    : "scm.flowcld.com,scmk.flowcld.com,scms.flowcld.com,origin.flowcld.top,flowcld.xyz")
            .Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
            .Select(host => host.ToLowerInvariant())
            .ToHashSet(StringComparer.OrdinalIgnoreCase);
        trustedHosts.Add(apiBase.Host);
        trustedHosts.Add(resourceBase.Host);
        trustedHosts.Add(webSocketBase.Host);

        return new ScmEnvironmentSettings(
            environmentName,
            accountAccessEnabled,
            discoveryEnabled,
            regionApi,
            webBase,
            apiBase,
            resourceBase,
            relayBase,
            trustedHosts,
            TimeSpan.FromMilliseconds(ReadPositiveInt("STARBRIDGE_SCM_REGION_TIMEOUT_MS", 5000)),
            webSocketBase,
            new[] { "STARBRIDGE_SCM_API_BASE_URL", "STARBRIDGE_SCM_RESOURCE_BASE_URL", "STARBRIDGE_SCM_WS_BASE_URL" }
                .Any(name => !string.IsNullOrWhiteSpace(Environment.GetEnvironmentVariable(name))),
            !string.IsNullOrWhiteSpace(Environment.GetEnvironmentVariable("STARBRIDGE_SCM_WEB_BASE_URL")));
    }

    internal static Uri NormalizeWebSocketBase(Uri uri)
    {
        var host = uri.Host.TrimEnd('.');
        return host.Equals("flowcld.xyz", StringComparison.OrdinalIgnoreCase) ||
            host.Equals("ws.flowcld.xyz", StringComparison.OrdinalIgnoreCase)
            ? ScmWebsiteRouting.DomesticRoot : uri;
    }

    private static string NormalizeEnvironmentName(string value) =>
        value.Trim().ToLowerInvariant() switch
        {
            "production" => "production",
            "development" => "development",
            "local" => "local",
            _ => throw new InvalidOperationException(
                "STARBRIDGE_ENVIRONMENT 仅支持 production、development 或 local。")
        };

    private static string Read(string name, string fallback) =>
        string.IsNullOrWhiteSpace(Environment.GetEnvironmentVariable(name))
            ? fallback
            : Environment.GetEnvironmentVariable(name)!.Trim();

    private static bool ReadBoolean(string name, bool fallback) =>
        bool.TryParse(Environment.GetEnvironmentVariable(name), out var value) ? value : fallback;

    private static int ReadPositiveInt(string name, int fallback) =>
        int.TryParse(Environment.GetEnvironmentVariable(name), out var value) && value > 0
            ? value
            : fallback;

    private static Uri? ReadOptionalSecureUri(string name, bool isDevelopment)
    {
        var value = Environment.GetEnvironmentVariable(name);
        return string.IsNullOrWhiteSpace(value) ? null : ValidateRuntimeUri(name, ParseSecureUri(name, value), isDevelopment);
    }

    private static Uri ReadRuntimeUri(string name, string fallback, bool isDevelopment) =>
        ValidateRuntimeUri(name, ParseSecureUri(name, Read(name, fallback)), isDevelopment);

    private static Uri ValidateRuntimeUri(string name, Uri uri, bool isDevelopment)
    {
        if (!isDevelopment && uri.IsLoopback)
        {
            throw new InvalidOperationException(
                $"{name} 在 production 中不能指向 loopback；请移除旧联调覆盖并使用正式 HTTPS 地址。");
        }

        return uri;
    }

    private static Uri ParseSecureUri(string name, string value)
    {
        if (!Uri.TryCreate(value.Trim().TrimEnd('/') + "/", UriKind.Absolute, out var uri))
        {
            throw new InvalidOperationException($"{name} 必须是有效的绝对地址。");
        }

        var isHttps = uri.Scheme.Equals(Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase);
        var isLoopbackHttp = uri.Scheme.Equals(Uri.UriSchemeHttp, StringComparison.OrdinalIgnoreCase) && uri.IsLoopback;
        if (!isHttps && !isLoopbackHttp)
        {
            throw new InvalidOperationException($"{name} 必须使用 HTTPS；本地测试仅允许 loopback HTTP。");
        }

        return uri;
    }

    private static Uri ParseWebSocketUri(string name, string value)
    {
        var normalized = value.Trim();
        if (normalized.StartsWith("wss://", StringComparison.OrdinalIgnoreCase))
        {
            normalized = "https://" + normalized[6..];
        }
        else if (normalized.StartsWith("ws://", StringComparison.OrdinalIgnoreCase))
        {
            normalized = "http://" + normalized[5..];
        }
        return ParseSecureUri(name, normalized);
    }
}

internal sealed record ScmRegionRoute(
    Uri ApiBaseUri,
    Uri ResourceBaseUri,
    string Source,
    DateTimeOffset ResolvedAt,
    Uri? WebSocketBaseUri = null,
    bool? IsCN = null)
{
    internal NetworkPath NetworkPath { get; init; }
    internal Uri EffectiveWebSocketBaseUri => ScmEnvironmentSettings.NormalizeWebSocketBase(WebSocketBaseUri ?? ResourceBaseUri);
}

internal sealed class ScmRegionRouter(HttpClient httpClient, Action<string>? diagnostic = null,
    Func<DateTimeOffset>? utcNow = null, Func<string>? timeZoneId = null, NetworkPathProbe? pathProbe = null,
    Func<string?>? homeLocation = null)
{
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int GetUserDefaultGeoName(StringBuilder geoName, int geoNameCount);

    internal static string? ReadHomeLocation()
    {
        if (!OperatingSystem.IsWindowsVersionAtLeast(10, 0, 16299)) return null;
        var name = new StringBuilder(16);
        try
        {
            return GetUserDefaultGeoName(name, name.Capacity) > 0 ? name.ToString() : null;
        }
        catch (EntryPointNotFoundException) { return null; }
    }

    private DateTimeOffset UtcNow => utcNow?.Invoke() ?? DateTimeOffset.UtcNow;

    internal Task<ScmRegionRoute> ResolveAsync(ScmEnvironmentSettings settings, CancellationToken cancellationToken) =>
        ResolveAsync(settings, cancellationToken, automatic: true);

    internal async Task<ScmRegionRoute> ResolveAsync(
        ScmEnvironmentSettings settings,
        CancellationToken cancellationToken, bool automatic)
    {
        cancellationToken.ThrowIfCancellationRequested();
        ScmRegionRoute route;
        string? failure = null;
        string? rule = null;
        if (!settings.AccountAccessEnabled || !settings.RegionDiscoveryEnabled || settings.IsDevelopment ||
            settings.HasExplicitRouteOverride || settings.RegionApiUri is null)
        {
            route = EnvironmentRoute(settings);
        }
        else
        {
            try
            {
                using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
                timeout.CancelAfter(settings.RegionRequestTimeout);
                using var response = await httpClient.GetAsync(settings.RegionApiUri, timeout.Token);
                if (!response.IsSuccessStatusCode)
                {
                    failure = "http";
                    route = Domestic("fallback-domestic", UtcNow);
                }
                else
                {
                    using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync(timeout.Token));
                    var payload = ReadResponse(document.RootElement);
                    route = CreateDiscoveredRoute(payload, settings);
                }
            }
            catch (Exception exception) when (!cancellationToken.IsCancellationRequested &&
                exception is HttpRequestException or IOException or OperationCanceledException or TimeoutException
                    or JsonException or InvalidOperationException)
            {
                failure = exception switch
                {
                    OperationCanceledException or TimeoutException => "timeout",
                    JsonException => "invalid-json",
                    InvalidOperationException => "untrusted-host",
                    _ => "transport"
                };
                route = Domestic("fallback-domestic", UtcNow);
            }

            if (!automatic)
                rule = "manual-report";
            else if (failure is not null || route.IsCN == false)
            {
                cancellationToken.ThrowIfCancellationRequested();
                if (timeZoneId?.Invoke() != "China Standard Time" && homeLocation?.Invoke() != "CN")
                    rule = "not-mainland";
                else if (!IsTrustedUri(ScmWebsiteRouting.DomesticRoot, settings))
                    rule = "untrusted-domestic";
                else
                {
                    var domestic = ProbeAsync(ScmWebsiteRouting.DomesticRoot, cancellationToken);
                    var overseas = ProbeAsync(settings.ApiBaseUri, cancellationToken);
                    await Task.WhenAll(domestic, overseas).ConfigureAwait(false);
                    (route, rule) = PreferDomestic(await domestic, await overseas) switch
                    {
                        true => (Domestic("probe-domestic", UtcNow), "cn-domestic-reachable"),
                        false => (EnvironmentRoute(settings) with { Source = "probe-overseas", IsCN = false },
                            "cn-domestic-unreachable"),
                        // Mainland with neither root answering: stay domestic (overseas only when it answers).
                        null => (Domestic("probe-domestic", UtcNow), "cn-both-unreachable")
                    };
                }
            }
        }
        cancellationToken.ThrowIfCancellationRequested();
        return await ScmRegionDiagnostics.CompleteAsync(route, pathProbe, cancellationToken, diagnostic, failure, rule)
            .ConfigureAwait(false);
    }

    internal static bool? PreferDomestic(TimeSpan? domestic, TimeSpan? overseas) =>
        domestic.HasValue ? true : overseas.HasValue ? false : null;

    // 国内入口的 /app-api/region 会返回“账号未登录”。匿名请求取票接口，
    // 用预期的 401 JSON 验证实时连接所需的路径。启动延迟比较仍只探测根地址。
    internal async Task<bool> StrictProbeAsync(Uri root, CancellationToken token)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(token);
        timeout.CancelAfter(TimeSpan.FromSeconds(4));
        var endpoint = new Uri(root, "/app-api/starbridge/v1/ws-ticket");
        if (endpoint.Scheme != Uri.UriSchemeHttps) return false;
        try
        {
            using var request = new HttpRequestMessage(HttpMethod.Post, endpoint);
            using var response = await httpClient.SendAsync(request, HttpCompletionOption.ResponseHeadersRead,
                timeout.Token).ConfigureAwait(false);
            const int limit = 16384;
            var media = response.Content.Headers.ContentType?.MediaType;
            if (response.StatusCode != System.Net.HttpStatusCode.Unauthorized ||
                response.RequestMessage?.RequestUri != endpoint ||
                response.Content.Headers.ContentLength > limit ||
                (!string.Equals(media, "application/json", StringComparison.OrdinalIgnoreCase) &&
                 !string.Equals(media, "application/problem+json", StringComparison.OrdinalIgnoreCase))) return false;
            await using var stream = await response.Content.ReadAsStreamAsync(timeout.Token).ConfigureAwait(false);
            var bytes = new byte[limit + 1];
            var size = await stream.ReadAtLeastAsync(bytes, bytes.Length, false, timeout.Token).ConfigureAwait(false);
            if (size > limit) return false;
            using var json = JsonDocument.Parse(bytes.AsMemory(0, size));
            var body = json.RootElement;
            return body.ValueKind == JsonValueKind.Object &&
                (!body.TryGetProperty("status", out var status) ||
                 (status.ValueKind == JsonValueKind.Number && status.TryGetInt32(out var code) && code == 401)) &&
                !timeout.IsCancellationRequested;
        }
        catch (Exception ex) when (!token.IsCancellationRequested &&
            ex is HttpRequestException or IOException or OperationCanceledException or TimeoutException
                or System.Security.Authentication.AuthenticationException or JsonException or InvalidOperationException)
        {
            return false;
        }
    }

    internal async Task<TimeSpan?> ProbeAsync(Uri root, CancellationToken token)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(token);
        timeout.CancelAfter(TimeSpan.FromSeconds(4));
        var elapsed = System.Diagnostics.Stopwatch.StartNew();
        try
        {
            using var response = await httpClient.GetAsync(root, HttpCompletionOption.ResponseHeadersRead,
                timeout.Token).ConfigureAwait(false);
            return timeout.IsCancellationRequested ? null : elapsed.Elapsed;
        }
        catch (Exception ex) when (!token.IsCancellationRequested &&
            ex is HttpRequestException or IOException or OperationCanceledException or TimeoutException)
        {
            return null;
        }
    }

    internal static ScmRegionRoute ForcedDomestic() => Domestic("user-domestic", DateTimeOffset.UtcNow);

    private static ScmRegionRoute Domestic(string source, DateTimeOffset now)
    {
        var root = ScmWebsiteRouting.DomesticRoot;
        return new(root, root, source, now, root, true);
    }

    private static ScmRegionResponse ReadResponse(JsonElement root)
    {
        if (root.ValueKind != JsonValueKind.Object)
        {
            throw new JsonException("地域识别 API 返回了无效响应。");
        }
        if (root.TryGetProperty("code", out var code))
        {
            if (code.ValueKind != JsonValueKind.Number || !code.TryGetInt32(out var status) || status != 0 ||
                !root.TryGetProperty("data", out root) || root.ValueKind != JsonValueKind.Object)
            {
                throw new JsonException("地域识别 API 未返回成功的地域数据。");
            }
        }
        return root.Deserialize<ScmRegionResponse>()
            ?? throw new JsonException("地域识别 API 返回了空响应。");
    }

    internal static bool IsTrustedUri(Uri uri, ScmEnvironmentSettings settings) =>
        uri.IsAbsoluteUri && uri.IsDefaultPort && string.IsNullOrEmpty(uri.UserInfo) &&
        uri.AbsolutePath == "/" && string.IsNullOrEmpty(uri.Query) && string.IsNullOrEmpty(uri.Fragment) &&
        uri.Scheme.Equals(Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase) &&
        settings.TrustedRegionHosts.Contains(uri.Host);

    private ScmRegionRoute CreateDiscoveredRoute(
        ScmRegionResponse payload,
        ScmEnvironmentSettings settings)
    {
        if (payload.IsCN == true)
        {
            if (!IsTrustedUri(ScmWebsiteRouting.DomesticRoot, settings))
                throw new InvalidOperationException("Domestic route hosts are not trusted.");
            return Domestic("region-api", UtcNow);
        }
        return EnvironmentRoute(settings) with { IsCN = payload.IsCN };
    }

    private ScmRegionRoute EnvironmentRoute(ScmEnvironmentSettings settings) =>
        new(settings.ApiBaseUri, settings.ResourceBaseUri, "environment", UtcNow,
            settings.EffectiveWebSocketBaseUri);

    private sealed record ScmRegionResponse(
        [property: JsonPropertyName("isCN")] bool? IsCN);
}

internal static class StarBridgeDotEnv
{
    internal static string? Load()
    {
        var configured = Environment.GetEnvironmentVariable("STARBRIDGE_ENV_FILE");
        var candidates = new List<string?>
        {
            configured,
            Path.Combine(AppContext.BaseDirectory, ".env"),
            Path.Combine(Environment.CurrentDirectory, ".env")
        };
        var directory = new DirectoryInfo(AppContext.BaseDirectory);
        while (directory is not null)
        {
            candidates.Add(Path.Combine(directory.FullName, ".env"));
            directory = directory.Parent;
        }

        var path = candidates.FirstOrDefault(candidate =>
            !string.IsNullOrWhiteSpace(candidate) && File.Exists(candidate));
        if (path is null)
        {
            return null;
        }

        foreach (var rawLine in File.ReadLines(path))
        {
            var line = rawLine.Trim();
            if (line.Length == 0 || line.StartsWith('#'))
            {
                continue;
            }

            var separator = line.IndexOf('=');
            if (separator <= 0)
            {
                continue;
            }

            var name = line[..separator].Trim();
            if (!name.StartsWith("STARBRIDGE_", StringComparison.Ordinal) ||
                !string.IsNullOrWhiteSpace(Environment.GetEnvironmentVariable(name)))
            {
                continue;
            }

            var value = line[(separator + 1)..].Trim();
            if (value.Length >= 2 &&
                ((value[0] == '\'' && value[^1] == '\'') || (value[0] == '"' && value[^1] == '"')))
            {
                value = value[1..^1];
            }

            Environment.SetEnvironmentVariable(name, value);
        }

        return path!;
    }
}
