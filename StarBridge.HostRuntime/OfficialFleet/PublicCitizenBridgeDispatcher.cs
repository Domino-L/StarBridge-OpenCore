using System.Net;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using StarBridge.HostRuntime.Images;
using StarBridge.HostRuntime.Lifecycle;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.OfficialFleet;

public sealed class PublicCitizenBridgeDispatcher(DeviceNetworkAdmission network, Func<long> generation,
    HttpMessageHandler? handler = null) : IBridgeRequestDispatcher
{
    public const string Capability = "users.publicRsiProfile";
    private static readonly Uri Origin = new("https://robertsspaceindustries.com/");
    private static readonly TimeSpan RegexBudget = TimeSpan.FromMilliseconds(200);
    private readonly HttpClient _client = new(handler ?? new HttpClientHandler
    {
        UseCookies = false, UseDefaultCredentials = false, AllowAutoRedirect = false
    });

    public event Action<BridgeEnvelope>? EventReady { add { } remove { } }

    public async ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken token = default)
    {
        BridgeDispatchBatch Error(string code) => new(BridgeEnvelope.ErrorResponse(request with { AccountContext = null },
            new(code, "Public RSI profile unavailable.", true)), []);
        try
        {
            BridgeEnvelopeValidator.ValidateWireShape(request);
            BridgeEnvelopeValidator.RequireCurrentVersion(request);
            var current = generation();
            var body = request.Payload;
            if (request.Name != Capability || request.MessageType != BridgeMessageTypes.Request ||
                request.AccountContext is not null || body.ValueKind != JsonValueKind.Object ||
                body.EnumerateObject().Count() != 2 || body.GetProperty("schemaVersion").GetInt32() != 1 ||
                body.GetProperty("handle").GetString() is not { Length: >= 1 and <= 60 } handle ||
                !handle.All(c => char.IsAsciiLetterOrDigit(c) || c is '_' or '-'))
                return Error("users.invalid_public_request");
            if (current != request.SessionGeneration) return Error("users.context_changed");
            using var work = network.Enter(token);
            if (work is null) return Error("users.public_unavailable");
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(work.Token);
            deadline.CancelAfter(TimeSpan.FromSeconds(12));
            work.RequireCurrent();
            using var response = await _client.GetAsync(new Uri(Origin, "citizens/" + handle),
                HttpCompletionOption.ResponseHeadersRead, deadline.Token).ConfigureAwait(false);
            if (!response.IsSuccessStatusCode || response.Content.Headers.ContentType?.MediaType != "text/html" ||
                response.Content.Headers.ContentLength > 1024 * 1024) return Error("users.public_unavailable");
            await using var stream = await response.Content.ReadAsStreamAsync(deadline.Token).ConfigureAwait(false);
            using var output = new MemoryStream();
            var buffer = new byte[16 * 1024];
            int read;
            while ((read = await stream.ReadAsync(buffer, deadline.Token).ConfigureAwait(false)) > 0)
            {
                if (output.Length + read > 1024 * 1024) return Error("users.public_unavailable");
                output.Write(buffer, 0, read);
            }
            var html = Regex.Replace(Encoding.UTF8.GetString(output.ToArray()),
                @"<!--.*?-->|<(script|style)\b[^>]*>.*?</\1\s*>", "", RegexOptions.IgnoreCase | RegexOptions.Singleline, RegexBudget);
            var pageHandle = Label(html, "Handle name", 60);
            if (!string.Equals(pageHandle, handle, StringComparison.OrdinalIgnoreCase))
                return Error("users.public_unavailable");
            var organization = Match(html, """<div\b[^>]*class\s*=\s*["'][^"']*\bmain-org\b[^"']*["'][^>]*>(.{0,12000}?)(?=<div\b[^>]*class\s*=\s*["'][^"']*\b(?:affiliate-orgs|left-col|profile-content)\b|\z)""");
            var sid = Match(organization, """href\s*=\s*["']/orgs/([a-z0-9]{1,10})/?["']""").ToUpperInvariant();
            var portrait = Match(html, """<div\b[^>]*class\s*=\s*["'][^"']*\bleft-col\b[^"']*["'][^>]*>(.{0,12000}?)(?=<div\b[^>]*class\s*=\s*["'][^"']*\b(?:right-col|main-org)\b|\z)""");
            var avatar = Image(portrait, """<div\b[^>]*class\s*=\s*["'][^"']*\bthumb\b[^"']*["'][^>]*>\s*<img\b[^>]*\bsrc\s*=\s*["']([^"']+)""");
            var profile = new
            {
                schemaVersion = 1,
                handle = pageHandle,
                displayName = Label(html, "Display name", 128) ?? pageHandle,
                enlisted = Label(html, "Enlisted", 80),
                about = Label(portrait, "Bio", 1024),
                avatarUrl = avatar,
                organizationSid = sid.Length == 0 ? null : sid,
                organizationName = Label(organization, "Main organization", 128) ?? Label(organization, "Name", 128)
            };
            work.RequireCurrent();
            return generation() == current ? new(BridgeEnvelope.Response(request, profile), []) : Error("users.context_changed");
        }
        catch (OperationCanceledException) { return new(BridgeEnvelope.CancelledResponse(request), []); }
        catch (Exception error) when (error is BridgeProtocolException or HttpRequestException or IOException or
            JsonException or InvalidOperationException or KeyNotFoundException or FormatException or RegexMatchTimeoutException)
        { return Error("users.public_unavailable"); }
    }

    private static string Match(string html, string pattern) =>
        Regex.Match(html, pattern, RegexOptions.IgnoreCase | RegexOptions.Singleline, RegexBudget).Groups[1].Value;

    private static string? Label(string html, string label, int max)
    {
        var raw = Match(html, $$"""<span\b[^>]*>\s*{{Regex.Escape(label)}}\s*</span>\s*<(?:strong|span)\b[^>]*>(.{1,2048}?)</(?:strong|span)>""");
        var text = WebUtility.HtmlDecode(Regex.Replace(raw, "<[^>]*>", "", RegexOptions.None, RegexBudget)).Trim();
        return text.Length is > 0 && text.Length <= max && !text.Any(char.IsControl) ? text : null;
    }

    private static string? Image(string html, string pattern) =>
        Uri.TryCreate(Origin, WebUtility.HtmlDecode(Match(html, pattern)), out var uri)
            ? PublicImageBridgeDispatcher.PublicUri(uri.AbsoluteUri)?.AbsoluteUri : null;

    public void Dispose() => _client.Dispose();
}
