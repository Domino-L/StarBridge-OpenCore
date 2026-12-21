using System.Collections.Concurrent;
using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.NativeBridge;
using StarBridge.HostRuntime.Hangar;
using StarBridge.HostRuntime.Privacy;

namespace StarBridge.HostRuntime.Communities;

internal sealed partial class CommunityClient
{
    private const string HangarSharingPath = "/api/fleets/hangar-sharing";
    private sealed record HangarConsent(string Version, bool Explicit, string[] Codes);
    private sealed record HangarEdit(string Scope, string Version, Dictionary<string, string> Codes, string[] SelectedCodes,
        Dictionary<string, DateTimeOffset>? JoinedAt, DateTimeOffset Expires);
    private readonly ConcurrentDictionary<string, HangarEdit> _hangarEdits = new();
    private readonly object _hangarEditGate = new();
    private long _hangarEditEpoch;

    internal void InvalidateHangarEdits() { InvalidateOfficialHangarEdits(); lock (_hangarEditGate) { _hangarEditEpoch++; _hangarEdits.Clear(); } }

    internal Task<object> ReadHangarSharingAsync(string bearer, JsonElement body, string scope, Action current,
        CancellationToken token, string? legacyViewerId = null, bool forDefault = false,
        Func<CancellationToken, Task<Dictionary<string, DateTimeOffset>>>? readMemberships = null) => GuardWorkspace(async () =>
    {
        Validate(body);
        var epoch = Interlocked.Read(ref _hangarEditEpoch);
        current();
        var consent = await ReadHangarConsent(bearer, token);
        if (forDefault && consent.Explicit) return new CommunityHangarDefaultDraft(true, null, []);
        var options = new List<object>();
        var codes = new Dictionary<string, string>(StringComparer.Ordinal);
        var distinctCodes = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var cursors = new HashSet<string>(StringComparer.Ordinal);
        string? after = null;
        // Existing directory authority and pagination; never infer memberships from
        // a profile, the active organization or a cached sidebar selection.
        do
        {
            current();
            var query = new CommunityQuery("mine", "", after, null);
            var page = legacyViewerId is null
                ? await ReadAsync(bearer, query, scope, token)
                : await ReadWpfS2Async(bearer, query, scope, legacyViewerId, token);
            current();
            foreach (var item in page.Items)
            {
                if (item.Relationship is not ("owner" or "member")) continue;
                var code = Resolve(item.TargetRef, scope, allowWpfS2: legacyViewerId is not null).Code.ToUpperInvariant();
                if (!distinctCodes.Add(code)) throw Invalid();
                codes.Add(item.TargetRef, code);
                options.Add(new { targetRef = item.TargetRef, name = item.Name, communityCode = code,
                    selected = consent.Codes.Contains(code, StringComparer.OrdinalIgnoreCase) });
            }
            after = page.Next;
            if (after is not null && (!cursors.Add(after) || cursors.Count >= 200)) throw Invalid();
        } while (after is not null);
        if (forDefault && codes.Count is 0 or > 64) return new CommunityHangarDefaultDraft(false, null, []);
        // Membership changes during paging invalidate the editor rather than losing
        // an undisplayed selection when the user saves the visible options.
        var confirmed = await ReadHangarConsent(bearer, token);
        if (confirmed.Version != consent.Version || confirmed.Explicit != consent.Explicit ||
            !confirmed.Codes.SequenceEqual(consent.Codes) || consent.Codes.Any(code => !distinctCodes.Contains(code)))
            throw new AccountBridgeHostException("communities.refreshRequired");
        // Keep member epochs with the opaque host editor; the Bridge payload stays unchanged.
        var joinedAt = readMemberships is null || codes.Count == 0 ? null : await readMemberships(token);
        if (joinedAt is not null && codes.Values.Any(code => !joinedAt.ContainsKey(code)))
            throw new AccountBridgeHostException("communities.refreshRequired");
        current();
        token.ThrowIfCancellationRequested();
        var editRef = Guid.NewGuid().ToString("N");
        lock (_hangarEditGate)
        {
            if (epoch != _hangarEditEpoch) throw new AccountBridgeHostException("communities.refreshRequired");
            foreach (var old in _hangarEdits.Where(row => row.Value.Scope == scope || row.Value.Expires <= _targetClock.GetUtcNow()))
                _hangarEdits.TryRemove(old.Key, out _);
            if (_hangarEdits.Count >= 128) throw new AccountBridgeHostException("communities.refreshRequired");
            _hangarEdits[editRef] = new(scope, consent.Version, codes, consent.Codes, joinedAt, _targetClock.GetUtcNow().AddMinutes(15));
        }
        if (forDefault) return new CommunityHangarDefaultDraft(false, editRef, codes.Keys.ToArray());
        return new { schemaVersion = 1, editRef, version = consent.Version, usesExplicitTargets = consent.Explicit, maximumTargets = 64, options };
    });

    internal static (string Reference, string[] Selected) ParseHangarSharingSave(JsonElement body)
    {
        try
        {
            Validate(body, "editRef", "selectedRefs", "inventoryMode", "includeImages", "membershipRef", "joinedAt");
            if (body.TryGetProperty("includeImages", out var images) && images.ValueKind is not (JsonValueKind.True or JsonValueKind.False)) throw Invalid();
            if (body.TryGetProperty("inventoryMode", out var inventoryMode) &&
                inventoryMode.GetString() is not ("saved" or "local" or "auto")) throw Invalid();
            var reference = Text(body, "editRef", 32);
            var selected = Rows(body, "selectedRefs", 64).Select(row => row.GetString() ?? "").ToArray();
            bool Valid(string value) => value.Length == 32 && value.All(char.IsAsciiHexDigit);
            if (!Valid(reference) || selected.Any(value => !Valid(value)) || selected.Distinct().Count() != selected.Length) throw Invalid();
            if (body.TryGetProperty("membershipRef", out var membership) != body.TryGetProperty("joinedAt", out var joined) ||
                membership.ValueKind != JsonValueKind.Undefined &&
                (!Valid(membership.GetString() ?? "") || !joined.TryGetDateTimeOffset(out _) ||
                 images.ValueKind == JsonValueKind.True)) throw Invalid();
            return (reference, selected);
        }
        catch (Exception e) when (e is InvalidOperationException or KeyNotFoundException or FormatException) { throw Invalid(); }
    }

    /// <param name="carriedImagesRejected">
    /// Set when the inventory carries remembered images (no upload in this save). If the relay refuses the publication
    /// (403, for example an image was removed meanwhile), it is sent once more without images and this is called.
    /// </param>
    internal async Task<CommunityCommand> SaveHangarSharingAsync(string bearer, JsonElement body, string scope,
        Action current, CancellationToken token, Func<CommunityPublishedShip[]>? inventorySource = null,
        Func<CommunityPublishedShip[], Func<CancellationToken, Task>, CancellationToken, Task<CommunityPublishedShip[]>>? prepareImages = null,
        Action? carriedImagesRejected = null,
        Func<string, DateTimeOffset, CancellationToken, Task<bool>>? membershipCurrent = null,
        Func<CancellationToken, Task<Dictionary<string, DateTimeOffset>>>? readMemberships = null,
        Func<Func<CancellationToken, Task>, PositivePublicationSend>? sharingGuard = null)
    {
        var (reference, selected) = ParseHangarSharingSave(body);
        if (!await _write.WaitAsync(0, token)) return new("rejected", "busy");
        var sent = false;
        try
        {
            current();
            if (!_hangarEdits.TryGetValue(reference, out var edit) || edit.Scope != scope ||
                edit.Expires <= _targetClock.GetUtcNow() || selected.Any(row => !edit.Codes.ContainsKey(row)))
                return new("rejected", "refreshRequired");
            string? membershipCode = null;
            DateTimeOffset joinedAt = default;
            if (body.TryGetProperty("membershipRef", out var membership))
            {
                if (!edit.Codes.TryGetValue(membership.GetString()!, out membershipCode))
                    return new("rejected", "membershipChanged");
                joinedAt = body.GetProperty("joinedAt").GetDateTimeOffset();
            }
            var codes = selected.Select(row => edit.Codes[row]).Order(StringComparer.Ordinal).ToArray();
            var reducedCodes = codes.Intersect(edit.SelectedCodes, StringComparer.OrdinalIgnoreCase).ToArray();
            var addedCodes = codes.Except(edit.SelectedCodes, StringComparer.OrdinalIgnoreCase).ToArray();
            var expanding = codes.Length > reducedCodes.Length;
            var narrowing = edit.SelectedCodes.Length > reducedCodes.Length;
            async Task<string[]> VerifyMembership(string[] targets, CancellationToken ct, bool reduce = false)
            {
                if (readMemberships is not null && (targets.Length > 0 || membershipCode is not null))
                {
                    var prior = edit.JoinedAt ?? throw new AccountBridgeHostException("communities.refreshRequired");
                    var latest = await readMemberships(ct);
                    if (membershipCode is not null && (!latest.TryGetValue(membershipCode, out var joined) || joined != joinedAt))
                        throw new AccountBridgeHostException("communities.membershipChanged");
                    bool IsCurrent(string code) => prior.TryGetValue(code, out var expected) &&
                        latest.TryGetValue(code, out var actual) && expected == actual;
                    // CONSENT-STATE #26/#28: expired retained rows are reductions,
                    // never a reason to block another organization's withdrawal.
                    if (reduce) targets = targets.Where(IsCurrent).ToArray();
                    else if (targets.Any(code => !IsCurrent(code)))
                        throw new AccountBridgeHostException(membershipCode is null ? "communities.membershipChanged" : "communities.refreshRequired");
                }
                else if (membershipCode is not null)
                {
                    if (membershipCurrent is null) throw new AccountBridgeHostException("communities.refreshRequired");
                    if (!await membershipCurrent(membershipCode, joinedAt, ct))
                        throw new AccountBridgeHostException("communities.membershipChanged");
                }
                current();
                ct.ThrowIfCancellationRequested();
                return targets;
            }
            var useSavedInventory = body.TryGetProperty("inventoryMode", out var mode) && mode.GetString() == "saved";
            var imagesRequested = body.TryGetProperty("includeImages", out var imageChoice) && imageChoice.GetBoolean();
            var split = narrowing && (expanding || imagesRequested);
            var version = edit.Version;
            // Carry both the confirmed retained audience and its version forward.
            // An unchanged draft choice cannot restore a concurrent withdrawal.
            if (split)
            {
                if (!_hangarEdits.TryRemove(reference, out _)) return new("rejected", "refreshRequired");
                var (reduced, confirmed) = await Put(reducedCodes, null, positive: false);
                if (confirmed is null) return reduced;
                version = confirmed.Version;
                codes = confirmed.Codes.Union(addedCodes, StringComparer.OrdinalIgnoreCase).Order(StringComparer.Ordinal).ToArray();
                if (imagesRequested && sharingGuard is not null)
                {
                    // Check even if the remaining selection has no audience for
                    // images. Each actual upload and the final PUT recheck again.
                    using var admission = await sharingGuard(ct => VerifyMembership(codes, ct))(
                        () => Task.FromResult(new HttpResponseMessage(HttpStatusCode.NoContent)), token);
                }
            }

            CommunityPublishedShip[]? inventory = null;
            if (!useSavedInventory && codes.Length > 0 && (!narrowing || expanding || imagesRequested) && inventorySource is not null)
            {
                try { inventory = inventorySource(); }
                catch (LocalHangarStoreException error) when (mode.ValueKind == JsonValueKind.String && mode.GetString() == "auto" &&
                    !ShipKeyGate.IsUnavailable(error))
                { /* Missing/partial/unreadable local inventory is never an empty publication. */ }
            }
            // Version is captured by an authorized read, not accepted from Flutter.
            // A consumed editor cannot silently replay an uncertain write.
            current();
            token.ThrowIfCancellationRequested();
            if (!split && !_hangarEdits.TryRemove(reference, out _)) return new("rejected", "refreshRequired");
            if (inventory is not null && imagesRequested)
            {
                // Consume before the first upload. A repeated editor must never
                // replay uploads whose response may have been lost.
                if (prepareImages is null) return new("rejected", "upgradeRequired");
                sent = true;
                var prepared = await prepareImages(inventory, ct => VerifyMembership(codes, ct), token);
                if (prepared.Length != inventory.Length || prepared.Where((row, index) =>
                    row with { ImageMediaId = null } != inventory[index] with { ImageMediaId = null }).Any())
                    throw Invalid();
                inventory = prepared;
                current();
                token.ThrowIfCancellationRequested();
            }
            if (split && !expanding && inventory is null) return new("accepted");
            var (result, _) = await Put(codes, inventory, expanding || inventory is not null);
            return result;

            async Task<(CommunityCommand Result, HangarConsent? Confirmed)> Put(string[] targets, CommunityPublishedShip[]? ships, bool positive)
            {
                using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
                deadline.CancelAfter(TimeSpan.FromSeconds(12));
                async Task<bool> RebaseReduction()
                {
                    var latest = await ReadHangarConsent(bearer, deadline.Token);
                    current();
                    deadline.Token.ThrowIfCancellationRequested();
                    version = latest.Version;
                    var withdrawn = edit.SelectedCodes.Except(reducedCodes, StringComparer.OrdinalIgnoreCase).ToArray();
                    // Retry only the intersection of the original grant, the
                    // user's retained choices and the current effective grant.
                    // A concurrent new grant can never become retry authority.
                    targets = await VerifyMembership(targets.Intersect(edit.SelectedCodes, StringComparer.OrdinalIgnoreCase)
                        .Intersect(latest.Codes, StringComparer.OrdinalIgnoreCase).ToArray(), deadline.Token, reduce: true);
                    if (latest.Explicit && withdrawn.Length > 0 &&
                        !latest.Codes.Intersect(withdrawn, StringComparer.OrdinalIgnoreCase).Any()) return true;
                    return latest.Explicit && latest.Codes.SequenceEqual(targets);
                }
                if (!positive)
                {
                    var retained = await VerifyMembership(targets, deadline.Token, reduce: true);
                    var pruned = retained.Length != targets.Length;
                    targets = retained;
                    if (pruned && await RebaseReduction()) return (new("accepted"), new(version, true, targets));
                }
                async Task<HttpResponseMessage> SendPut(CommunityPublishedShip[]? rows)
                {
                    async Task Verify(CancellationToken ct) => targets = await VerifyMembership(targets, ct, reduce: !positive);
                    var guard = positive ? sharingGuard?.Invoke(Verify) : null;
                    if (guard is null) await Verify(deadline.Token);
                    using var request = new HttpRequestMessage(HttpMethod.Put, new Uri(_origin, HangarSharingPath + (rows is null ? "" : "/publish")))
                    {
                        Content = rows is null ? JsonContent.Create(new { schemaVersion = 1, version, selectedCodes = targets }) :
                            JsonContent.Create(new { schemaVersion = 1, version, selectedCodes = targets, ships = rows })
                    };
                    request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", bearer);
                    Task<HttpResponseMessage> Send()
                    {
                        sent = true;
                        return _http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, deadline.Token);
                    }
                    return await (guard is null ? Send() : guard(Send, deadline.Token));
                }

                var first = await SendPut(ships);
                if (!positive && first.StatusCode == HttpStatusCode.Conflict)
                {
                    // One bounded reduction retry; expansion keeps its existing
                    // version-conflict behavior and never enters this path.
                    first.Dispose();
                    if (await RebaseReduction()) return (new("accepted"), new(version, true, targets));
                    first = await SendPut(ships);
                }
                if (first.StatusCode == HttpStatusCode.Forbidden && carriedImagesRejected is not null &&
                    ships?.Any(ship => ship.ImageMediaId is not null) == true)
                {
                    // A refusal is certain. Retry the same version without the remembered images.
                    first.Dispose();
                    ships = HangarSharedImageCarry.WithoutImages(ships);
                    carriedImagesRejected();
                    first = await SendPut(ships);
                }
                using var response = first;
                if (response.StatusCode != HttpStatusCode.OK)
                    return (response.StatusCode switch
                    {
                        HttpStatusCode.NotFound or HttpStatusCode.MethodNotAllowed or HttpStatusCode.Gone => new("rejected", "hangarSharingUnavailable"),
                        HttpStatusCode.Conflict => new("rejected", "refreshRequired"),
                        HttpStatusCode.BadRequest or HttpStatusCode.RequestEntityTooLarge => new("rejected", "invalidDraft"),
                        HttpStatusCode.Unauthorized => new("rejected", "identityUnavailable"),
                        HttpStatusCode.Forbidden => new("rejected", "notAllowed"),
                        _ => new("unknown", "outcomeUnknown")
                    }, null);
                var saved = await ParseHangarResponse(response, deadline.Token, ships?.Length);
                current();
                token.ThrowIfCancellationRequested();
                return saved.Explicit && saved.Version != version && saved.Codes.SequenceEqual(targets)
                    ? (new("accepted"), saved) : (new("unknown", "outcomeUnknown"), null);
            }
        }
        catch (AccountBridgeHostException error) when (error.Code is "communities.membershipChanged" or "communities.refreshRequired")
        { return new("rejected", error.Code["communities.".Length..]); }
        catch (AccountBridgeHostException error) when (SharingConsentErrors.IsBlock(error.Code))
        { return new("rejected", error.Code); }
        // No ship key yet: nothing was sent; the editor stays usable and the save can be retried.
        catch (LocalHangarStoreException error) when (!sent && ShipKeyGate.IsUnavailable(error)) { return ShipKeyGate.Waiting; }
        catch (LocalHangarStoreException) { return new(sent ? "unknown" : "rejected", sent ? "outcomeUnknown" : "localHangarRequired"); }
        catch (Exception e) when (e is HttpRequestException or IOException or OperationCanceledException or
            AccountBridgeHostException or BridgeStaleGenerationException or JsonException or InvalidOperationException or KeyNotFoundException or FormatException)
        { return new(sent ? "unknown" : "rejected", sent ? "outcomeUnknown" : "refreshRequired"); }
        finally { _write.Release(); }
    }

    private async Task<HangarConsent> ReadHangarConsent(string bearer, CancellationToken token)
    {
        try { return await ReadHangarConsentCore(bearer, token); }
        catch (OperationCanceledException) when (!token.IsCancellationRequested)
        { throw new AccountBridgeHostException("communities.unavailable", true); }
        catch (Exception e) when (e is HttpRequestException or IOException)
        { throw new AccountBridgeHostException("communities.unavailable", true); }
    }

    private async Task<HangarConsent> ReadHangarConsentCore(string bearer, CancellationToken token)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, new Uri(_origin, HangarSharingPath));
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", bearer);
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
        deadline.CancelAfter(TimeSpan.FromSeconds(12));
        using var response = await _http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, deadline.Token);
        if (response.StatusCode is HttpStatusCode.NotFound or HttpStatusCode.MethodNotAllowed or HttpStatusCode.Gone)
            throw new AccountBridgeHostException("communities.hangarSharingUnavailable");
        if (response.StatusCode == HttpStatusCode.Unauthorized) throw new AccountBridgeHostException("communities.identityUnavailable");
        if (response.StatusCode == HttpStatusCode.Forbidden) throw new AccountBridgeHostException("communities.notAllowed");
        if (response.StatusCode != HttpStatusCode.OK) throw new AccountBridgeHostException("communities.unavailable", true);
        return await ParseHangarResponse(response, deadline.Token);
    }

    private static async Task<HangarConsent> ParseHangarResponse(HttpResponseMessage response, CancellationToken token, int? publishedCount = null)
    {
        using var stream = await response.Content.ReadAsStreamAsync(token);
        var buffer = new byte[16 * 1024 + 1];
        var length = 0;
        while (length < buffer.Length)
        {
            var read = await stream.ReadAsync(buffer.AsMemory(length), token);
            if (read == 0) break;
            length += read;
        }
        if (length == buffer.Length) throw Invalid();
        using var document = JsonDocument.Parse(buffer.AsMemory(0, length));
        var root = document.RootElement;
        if (publishedCount is not null)
        {
            Validate(root, "sharing", "publishedShips");
            if (root.GetProperty("publishedShips").GetInt32() != publishedCount) throw Invalid();
            root = root.GetProperty("sharing");
        }
        Validate(root, "version", "usesExplicitTargets", "selectedCodes");
        var version = Text(root, "version", 64);
        var explicitTargets = root.GetProperty("usesExplicitTargets").GetBoolean();
        var codes = Rows(root, "selectedCodes", 64).Select(value => value.GetString() ?? "").ToArray();
        if (version.Length != 64 || version.Any(c => !char.IsAsciiHexDigit(c)) ||
            codes.Any(code => code.Length is 0 or > 128 || code != code.Trim() || code.Any(char.IsControl)) ||
            codes.Distinct(StringComparer.OrdinalIgnoreCase).Count() != codes.Length || !explicitTargets && codes.Length > 0)
            throw Invalid();
        return new(version, explicitTargets, codes.Select(code => code.ToUpperInvariant()).Order(StringComparer.Ordinal).ToArray());
    }
}
