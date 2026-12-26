using System.Net.Http.Json;
using System.Text.Json;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Support;

/// <summary>Stats stay anonymous on the relay. Only Java feedback may carry the current SCM bearer.
/// Feedback is never retried.</summary>
public sealed class HelpSupportBridgeDispatcher : IBridgeRequestDispatcher
{
    public static IReadOnlyList<string> Capabilities { get; } =
        ["helpSupport.history", "helpSupport.stats", "helpSupport.feedback", "helpSupport.openScm", "helpSupport.openRsiOrganization",
         "helpSupport.openRsiProfileSettings", "helpSupport.openRsiCitizen", "helpSupport.openGitHub", "helpSupport.openWebsite",
         "helpSupport.openRsiStatus"];
    // Our own public pages (user 11-16). Fixed addresses; nothing caller-supplied.
    internal const string GitHubUrl = "https://github.com/Domino-L/StarBridge-OpenCore";
    internal const string WebsiteUrl = "https://scstarbridge.com/";
    internal static Uri ScmWebsiteRoot => Auth.ScmWebsiteRouting.CurrentRoot;
    internal static void OpenBrowser(Uri uri) =>
        System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo
        { FileName = uri.AbsoluteUri, UseShellExecute = true });
    private readonly Action _openScm;
    private readonly Action<Uri> _openRsiOrganization;
    private readonly Action<Uri> _openPublicPage;
    private readonly Action<Uri> _openRsiCitizen;
    private readonly Func<Uri?> _readOrigin;
    private readonly Func<(Uri? Origin, string? Bearer)>? _readFeedback;
    private readonly Func<long> _generation;
    private readonly HttpClient _client;
    internal Func<long> TickCount { get; init; } = () => Environment.TickCount64;
    private long _feedbackRetryAt;
    private readonly SemaphoreSlim _sending = new(1, 1);
    private bool _disposed;
    private readonly AppStatsHeartbeatRuntime.RelayCapability? _appStatsCapability;
    private readonly Lifecycle.DeviceNetworkAdmission? _network;

    public HelpSupportBridgeDispatcher(Uri? origin, Func<long> generation, HttpMessageHandler? handler = null,
        Action? openScm = null, Lifecycle.DeviceNetworkAdmission? network = null, Action<Uri>? openRsiOrganization = null,
        AppStatsHeartbeatRuntime.RelayCapability? appStatsCapability = null, Action<Uri>? openPublicPage = null,
        Action<Uri>? openRsiCitizen = null, Func<Uri?>? readOrigin = null,
        Func<(Uri? Origin, string? Bearer)>? readFeedback = null)
    {
        _readFeedback = readFeedback;
        _readOrigin = readOrigin ?? (() => origin);
        _appStatsCapability = appStatsCapability;
        _network = network;
        _generation = generation;
        _openScm = openScm ?? (() => OpenBrowser(ScmWebsiteRoot));
        _openRsiOrganization = openRsiOrganization ?? (uri => System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo
        { FileName = uri.AbsoluteUri, UseShellExecute = true }));
        _openPublicPage = openPublicPage ?? OpenBrowser;
        _openRsiCitizen = openRsiCitizen ?? OpenBrowser;
        _client = new(handler ?? new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false });
        _client.Timeout = TimeSpan.FromSeconds(15);
        RelayClientVersion.Apply(_client);
    }
    public event Action<BridgeEnvelope>? EventReady { add { } remove { } }

    public async ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken cancellationToken = default)
    {
        bool sending = false;
        try
        {
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            deadline.CancelAfter(TimeSpan.FromSeconds(15));
            cancellationToken = deadline.Token;
            cancellationToken.ThrowIfCancellationRequested();
            BridgeEnvelopeValidator.ValidateWireShape(request);
            BridgeEnvelopeValidator.RequireCurrentVersion(request);
            if (_disposed || request.SessionGeneration != _generation()) return Error(request, "unavailable");
            var feedback = request.Name == "helpSupport.feedback";
            var rsi = request.Name == "helpSupport.openRsiOrganization";
            var citizen = request.Name == "helpSupport.openRsiCitizen";
            var p = request.Payload;
            if (!Capabilities.Contains(request.Name) || request.MessageType != BridgeMessageTypes.Request ||
                request.AccountContext is not null || p.ValueKind != JsonValueKind.Object ||
                p.EnumerateObject().Count() != (feedback ? 3 : rsi || citizen ? 2 : 1) ||
                !p.TryGetProperty("schemaVersion", out var schema) || schema.ValueKind != JsonValueKind.Number ||
                !schema.TryGetInt32(out var version) || version != 1)
                return Error(request, "invalid");
            if (rsi)
            {
                // RSI publishes SIDs as 1-10 uppercase ASCII alphanumeric characters.
                // Accept only that identifier, never a caller-provided URL or path.
                if (!p.TryGetProperty("sid", out var value) || value.ValueKind != JsonValueKind.String ||
                    value.GetString() is not { Length: >= 1 and <= 10 } sid ||
                    sid.Any(c => c is not (>= 'A' and <= 'Z') and not (>= '0' and <= '9')))
                    return Error(request, "invalid");
                using var linkWork = _network?.Enter(cancellationToken);
                if (_network is not null && linkWork is null) return Error(request, "offline");
                cancellationToken.ThrowIfCancellationRequested();
                linkWork?.RequireCurrent();
                if (_disposed || request.SessionGeneration != _generation()) return Error(request, "unavailable");
                _openRsiOrganization(new Uri("https://robertsspaceindustries.com/orgs/" + sid));
                return Reply(request, new { schemaVersion = 1, opened = true });
            }
            if (citizen)
            {
                if (!p.TryGetProperty("handle", out var value) || value.ValueKind != JsonValueKind.String ||
                    value.GetString() is not { Length: >= 1 and <= 60 } handle ||
                    handle.Any(c => c is not (>= 'A' and <= 'Z' or >= 'a' and <= 'z' or >= '0' and <= '9' or '_' or '-')))
                    return Error(request, "invalid");
                using var linkWork = _network?.Enter(cancellationToken);
                if (_network is not null && linkWork is null) return Error(request, "offline");
                cancellationToken.ThrowIfCancellationRequested();
                linkWork?.RequireCurrent();
                if (_disposed || request.SessionGeneration != _generation()) return Error(request, "unavailable");
                _openRsiCitizen(new Uri("https://robertsspaceindustries.com/citizens/" + handle));
                return Reply(request, new { schemaVersion = 1, opened = true });
            }
            if (request.Name == "helpSupport.openRsiProfileSettings")
            {
                // SCM users change their avatar on RSI; fixed URL, nothing caller-supplied.
                using var linkWork = _network?.Enter(cancellationToken);
                if (_network is not null && linkWork is null) return Error(request, "offline");
                cancellationToken.ThrowIfCancellationRequested();
                linkWork?.RequireCurrent();
                if (_disposed || request.SessionGeneration != _generation()) return Error(request, "unavailable");
                _openRsiOrganization(new Uri(Account.RsiAvatarImage.ProfileSettingsUrl));
                return Reply(request, new { schemaVersion = 1, opened = true });
            }
            if (request.Name is "helpSupport.openGitHub" or "helpSupport.openWebsite" or "helpSupport.openRsiStatus")
            {
                using var linkWork = _network?.Enter(cancellationToken);
                if (_network is not null && linkWork is null) return Error(request, "offline");
                cancellationToken.ThrowIfCancellationRequested();
                linkWork?.RequireCurrent();
                if (_disposed || request.SessionGeneration != _generation()) return Error(request, "unavailable");
                _openPublicPage(new Uri(request.Name switch
                {
                    "helpSupport.openGitHub" => GitHubUrl,
                    "helpSupport.openRsiStatus" => "https://status.robertsspaceindustries.com/",
                    _ => WebsiteUrl
                }));
                return Reply(request, new { schemaVersion = 1, opened = true });
            }
            if (request.Name == "helpSupport.openScm")
            {
                using var linkWork = _network?.Enter(cancellationToken);
                if (_network is not null && linkWork is null) return Error(request, "offline");
                cancellationToken.ThrowIfCancellationRequested();
                linkWork?.RequireCurrent();
                _openScm();
                return Reply(request, new { schemaVersion = 1, opened = true });
            }
            if (request.Name == "helpSupport.history")
            {
                using var stream = typeof(HelpSupportBridgeDispatcher).Assembly.GetManifestResourceStream("StarBridge.ReleaseNotes.catalog.json")!;
                using var history = await JsonDocument.ParseAsync(stream, cancellationToken: cancellationToken);
                if (_disposed || request.SessionGeneration != _generation()) return Error(request, "unavailable");
                return Reply(request, new { schemaVersion = 1, edition = "starbridge", entries = history.RootElement.GetProperty("entries").Clone() });
            }
            using var networkWork = _network?.Enter(cancellationToken);
            if (_network is not null && networkWork is null) return Error(request, "offline");
            using var networkDeadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken, networkWork?.Token ?? CancellationToken.None);
            cancellationToken = networkDeadline.Token;
            networkWork?.RequireCurrent();
            var (origin, bearer) = feedback ? _readFeedback?.Invoke() ?? (null, null) : (_readOrigin(), null);
            if (origin is null || request.SessionGeneration != _generation()) return Error(request, "unavailable");
            using var message = new HttpRequestMessage(feedback ? HttpMethod.Post : HttpMethod.Get,
                new Uri(origin, feedback ? "app-api/starbridge/v1/feedback" : "api/app-stats"));
            if (feedback)
            {
                if (!p.TryGetProperty("contact", out var contact) || contact.ValueKind != JsonValueKind.String ||
                    !p.TryGetProperty("message", out var body) || body.ValueKind != JsonValueKind.String ||
                    contact.GetString()!.Length > 120 || string.IsNullOrWhiteSpace(body.GetString()) || body.GetString()!.Length > 2000)
                    return Error(request, "invalid");
                sending = await _sending.WaitAsync(0, cancellationToken);
                if (!sending) return Error(request, "busy");
                // A burst never reaches the server; the server keeps its own limit.
                var now = TickCount();
                if (now < _feedbackRetryAt) return Error(request, "rateLimited");
                _feedbackRetryAt = now + 15000;
                if (!string.IsNullOrWhiteSpace(bearer))
                    message.Headers.Authorization = new("Bearer", bearer);
                networkDeadline.CancelAfter(_client.Timeout);
                message.Content = JsonContent.Create(new { contact = contact.GetString()!.Trim(), message = body.GetString()!.Trim() });
            }
            if (!feedback && RelayServicePolicy.Current.AllBlocked) return Error(request, "unavailable");
            using var response = await _client.SendAsync(message, HttpCompletionOption.ResponseHeadersRead, cancellationToken);
            networkWork?.RequireCurrent();
            if (!response.IsSuccessStatusCode)
                return Error(request, response.StatusCode == System.Net.HttpStatusCode.TooManyRequests ? "rateLimited" : "rejected");
            cancellationToken.ThrowIfCancellationRequested();
            if (_disposed || request.SessionGeneration != _generation()) return Error(request, "unconfirmed");
            if (feedback && response.StatusCode == System.Net.HttpStatusCode.NoContent)
                return Error(request, "unconfirmed");
            // Do not abandon an uncancellable content read via WaitAsync. The
            // device lease must own its actual read through physical exit.
            using var content = await response.Content.ReadAsStreamAsync(cancellationToken);
            using var bytes = new MemoryStream();
            var buffer = new byte[1024];
            int length;
            while ((length = await content.ReadAsync(buffer, cancellationToken)) != 0)
            {
                if (bytes.Length + length > 16384) return Error(request, feedback ? "unconfirmed" : "unavailable");
                bytes.Write(buffer, 0, length);
            }
            networkWork?.RequireCurrent();
            cancellationToken.ThrowIfCancellationRequested();
            using var json = JsonDocument.Parse(bytes.ToArray());
            var data = json.RootElement;
            if (feedback)
            {
                if (_disposed || request.SessionGeneration != _generation() ||
                    data.ValueKind != JsonValueKind.Object || data.TryGetProperty("code", out _) ||
                    !data.TryGetProperty("sent", out var sent) || sent.ValueKind != JsonValueKind.True)
                    return Error(request, "unconfirmed");
                return Reply(request, new { schemaVersion = 1, sent = true });
            }
            long Count(string key) => data.GetProperty(key).GetInt64() is var n && n >= 0 ? n : throw new JsonException();
            var updatedAt = data.GetProperty("updatedAt").GetDateTimeOffset();
            // Optional during Relay rollout. Missing or invalid is unknown, never zero.
            long? OptionalCount(string key) => data.TryGetProperty(key, out var value)
                && value.ValueKind == JsonValueKind.Number && value.TryGetInt64(out var count) && count >= 0
                ? count : null;
            long? registeredAccountCount = OptionalCount("registeredAccountCount");
            // SCM sign-in users, once the Relay serves them (11-07 user: "用户数"). Same rule: unknown, never zero.
            long? scmUserCount = OptionalCount("scmUserCount");
            if (_disposed || request.SessionGeneration != _generation()) return Error(request, "unavailable");
            networkWork?.RequireCurrent();
            _appStatsCapability?.Observe(data);
            return Reply(request, new { schemaVersion = 1, downloadCount = Count("downloadCount"),
                onlineUserCount = Count("onlineUserCount"), fleetCount = Count("fleetCount"),
                overlayUsageSeconds = Count("overlayUsageSeconds"), registeredAccountCount, scmUserCount, updatedAt });
        }
        catch { return Error(request, request.Name == "helpSupport.feedback" ? "unconfirmed" : "unavailable"); }
        finally { if (sending) _sending.Release(); }
    }
    private static BridgeDispatchBatch Reply(BridgeEnvelope request, object value) =>
        new(BridgeEnvelope.Response(request, value, preserveRequestAccountContext: false), []);
    private static BridgeDispatchBatch Error(BridgeEnvelope request, string code) =>
        new(BridgeEnvelope.ErrorResponse(request, new BridgeError("helpSupport." + code, "Support operation could not be confirmed.")), []);
    public void Dispose() { _disposed = true; _client.Dispose(); }
}
