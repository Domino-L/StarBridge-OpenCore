using System.Text.Json;
using System.Security.Cryptography;
using System.Text;
using StarBridge.Core.Hangar;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Hangar;

/// <summary>Verified reader and confirmed local inventory. No upload or credential operations.</summary>
public sealed class HangarReaderDispatcher(
    Func<HangarAccountIdentity?> currentIdentity, LocalHangarStore? store = null) : IDisposable
{
    internal Func<BridgeAccountContext, LocalHangarSnapshot, string, string?>? CachedImageScopeKey { get; set; }
    private readonly object _sync = new();
    private HangarAccountIdentity? _owner;
    private HangarIdentityGuard? _guard;
    private HangarScanSession? _scan;
    private string? _operation;
    private ulong _document;
    private string? _source;
    private string? _stopped;
    private string? _verifiedScan;
    private int _observations;
    private DateTimeOffset _candidateExpires;

    internal async Task<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, HangarImageScopeSync? sync,
        CancellationToken cancellationToken)
    {
        var owner = currentIdentity();
        var batch = Dispatch(request, cancellationToken);
        if (sync is null || owner is null || batch.Response.Status != BridgeResponseStatuses.Ok) return batch;
        // The first page of a hangar read: read the account's list once per session (another computer, a
        // restored backup). Background; the read answers at once and a change publishes hangarReader.changed.
        if (request.Name == "hangarReader.inventory" && !request.Payload.TryGetProperty("offset", out _))
        {
            _ = sync.TrySyncAsync(owner, CancellationToken.None);
            return ImageScopeSupported?.Invoke(owner.Account) == true ? WithImageScopeSupported(request, batch) : batch;
        }
        if (request.Name is not ("hangarReader.favorite" or "hangarReader.personalData" or "hangarReader.imageScope" or "hangarReader.save"))
            return batch;

        if (request.Name != "hangarReader.imageScope")
        {
            // Other writes answer at once; pending image scope work retries in the background.
            _ = sync.TrySyncAsync(owner, CancellationToken.None);
            return batch;
        }
        if (request.Payload.TryGetProperty("scope", out var chosen) && chosen.GetString() == LocalHangarShip.CatalogImageScope &&
            request.Payload.TryGetProperty("shipId", out var chosenShip) && chosenShip.GetString() is { } catalogShip)
            CatalogImageChosen?.Invoke(owner.Account, catalogShip);
        var synced = await sync.TrySyncAsync(owner, cancellationToken).ConfigureAwait(false);
        if (currentIdentity() != owner) return Error(request, "hangar.account_changed");
        var payload = batch.Response.Payload;
        // A merge that took another computer's choices is a newer local revision; answer with it.
        var revision = payload.GetProperty("revision").GetInt64();
        try { revision = Math.Max(revision, store?.Read(owner.Account).Revision ?? revision); }
        catch (LocalHangarStoreException) { }
        if (currentIdentity() != owner) return Error(request, "hangar.account_changed");
        return ImageScopeResponse(request, payload.GetProperty("imageScope").GetString(), synced, revision);
    }

    public BridgeDispatchBatch Dispatch(BridgeEnvelope request, CancellationToken cancellationToken = default)
    {
        lock (_sync)
        {
            HangarAccountIdentity? observedOwner = null;
            try
            {
                BridgeEnvelopeValidator.ValidateWireShape(request);
                BridgeEnvelopeValidator.RequireCurrentVersion(request);
                var account = currentIdentity();
                observedOwner = account;
                if (request.MessageType != BridgeMessageTypes.Request || account is null ||
                    request.AccountContext != account.Account || request.SessionGeneration != account.Generation)
                { Stop("accountChanged"); return Error(request, "hangar.account_changed"); }
                var body = request.Payload;
                if (body.GetRawText().Length > (request.Name == "hangarReader.save" ? 1024 : 600) * 1024 || body.GetProperty("schemaVersion").GetInt32() != 1)
                    return Error(request, "hangar.invalid_observation");
                if (request.Name == "hangarReader.inventory")
                {
                    if (store is null) return Error(request, BridgeErrorCodes.CapabilityUnavailable);
                    var saved = store.Read(account.Account);
                    if (body.TryGetProperty("revision", out var expected) && expected.GetInt64() != saved.Revision)
                        return Error(request, "hangar.revision_conflict");
                    if (currentIdentity() != account) return Error(request, "hangar.account_changed");
                    var offset = body.TryGetProperty("offset", out var start) ? start.GetInt32() : 0;
                    var former = body.TryGetProperty("former", out var history) && history.GetBoolean();
                    var formerCount = saved.FormerShips?.Count ?? 0;
                    if (offset < 0 || offset > (former ? formerCount : saved.Ships.Count))
                        return Error(request, "hangar.invalid_observation");
                    if (currentIdentity() != account) return Error(request, "hangar.account_changed");
                    return InventoryView(request, saved, offset, former);
                }
                if (request.Name == "hangarReader.favorite")
                {
                    if (store is null) return Error(request, BridgeErrorCodes.CapabilityUnavailable);
                    var fields = body.EnumerateObject().Select(p => p.Name).ToArray();
                    if (fields.Distinct().Count() != fields.Length || fields.Any(f => f is not
                        ("schemaVersion" or "operationId" or "expectedRevision" or "shipId" or "favorite")))
                        return Error(request, "hangar.invalid_observation");
                    var saved = store.SetFavorite(account.Account, body.GetProperty("expectedRevision").GetInt64(),
                        body.GetProperty("operationId").GetString()!, body.GetProperty("shipId").GetString()!,
                        body.GetProperty("favorite").GetBoolean(),
                        () => !cancellationToken.IsCancellationRequested && currentIdentity() == account);
                    if (currentIdentity() != account) return Error(request, "hangar.account_changed");
                    return InventoryView(request, saved, 0);
                }
                if (request.Name == "hangarReader.personalData")
                {
                    if (store is null) return Error(request, BridgeErrorCodes.CapabilityUnavailable);
                    var fields = body.EnumerateObject().Select(p => p.Name).ToArray();
                    if (body.GetRawText().Length > 64 * 1024 || fields.Distinct().Count() != fields.Length ||
                        fields.Any(f => f is not ("schemaVersion" or "operationId" or "expectedRevision" or "shipId" or "nickname" or "notes")))
                        return Error(request, "hangar.invalid_observation");
                    var saved = store.SavePersonalData(account.Account, body.GetProperty("expectedRevision").GetInt64(),
                        body.GetProperty("operationId").GetString()!, body.GetProperty("shipId").GetString()!,
                        body.GetProperty("nickname").GetString(), body.GetProperty("notes").GetString(),
                        () => !cancellationToken.IsCancellationRequested && currentIdentity() == account);
                    if (currentIdentity() != account) return Error(request, "hangar.account_changed");
                    return InventoryView(request, saved, 0);
                }
                if (request.Name == "hangarReader.imageScope")
                {
                    if (store is null) return Error(request, BridgeErrorCodes.CapabilityUnavailable);
                    var fields = body.EnumerateObject().Select(p => p.Name).ToArray();
                    if (body.GetRawText().Length > 4096 || fields.Distinct().Count() != fields.Length ||
                        fields.Any(f => f is not ("schemaVersion" or "operationId" or "expectedRevision" or "shipId" or "scope")))
                        return Error(request, "hangar.invalid_observation");
                    var scope = body.GetProperty("scope").GetString();
                    if (scope is not ("own" or LocalHangarShip.CatalogImageScope))
                        return Error(request, "hangar.invalid_observation");
                    var shipId = body.GetProperty("shipId").GetString()!;
                    var scoped = store.SetImageScope(account.Account, body.GetProperty("expectedRevision").GetInt64(),
                        body.GetProperty("operationId").GetString()!, shipId, scope,
                        () => !cancellationToken.IsCancellationRequested && currentIdentity() == account,
                        snapshot => CachedImageScopeKey?.Invoke(account.Account, snapshot, shipId));
                    if (currentIdentity() != account) return Error(request, "hangar.account_changed");
                    return ImageScopeResponse(request, scope == "own" ? null : scope, synced: false, scoped.Revision);
                }
                if (request.Name == "hangarReader.browserProfile")
                {
                    // Stable across restores, isolated by environment/issuer/subject. No PII in folder names.
                    var scope = JsonSerializer.Serialize(new[] { "rsi-reader-profile-v1", account.Account.Environment,
                        account.Account.Authority, account.Account.Subject });
                    var profileKey = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(scope)));
                    return new(BridgeEnvelope.Response(request, new { schemaVersion = 1, profileKey }), []);
                }
                if (request.Name == "hangarReader.begin")
                {
                    Stop("cancelled");
                    if (!RsiHangarIdentityPolicy.Evaluate(account.Identity, [account.Identity.CanonicalHandle]).CanContinue)
                        return Error(request, "hangar.identity_unavailable");
                    _owner = account;
                    _guard = new(account, currentIdentity);
                    _scan = new();
                    _operation = Guid.NewGuid().ToString("N");
                    _document = 0; _source = null; _stopped = null; _observations = 0; _verifiedScan = null;
                    _candidateExpires = DateTimeOffset.UtcNow.AddMinutes(20);
                    return View(request, "ready");
                }
                if (request.Name is not ("hangarReader.cancel" or "hangarReader.removals" or
                    "hangarReader.save" or "hangarReader.verify" or "hangarReader.observe"))
                    return Error(request, BridgeErrorCodes.CapabilityUnavailable);
                if (_scan is null || body.GetProperty("operationId").GetString() != _operation)
                    return Error(request, "hangar.operation_expired");
                if (account != _owner)
                { Stop("accountChanged"); return View(request, "accountChanged"); }
                if (request.Name == "hangarReader.cancel")
                { Stop("cancelled"); return View(request, "cancelled"); }
                if (request.Name == "hangarReader.removals")
                {
                    if (store is null) return Error(request, BridgeErrorCodes.CapabilityUnavailable);
                    if (!CanSave()) return Error(request, "hangar.operation_expired");
                    var fields = body.EnumerateObject().Select(p => p.Name).ToArray();
                    if (fields.Distinct().Count() != fields.Length || fields.Any(f => f is not
                        ("schemaVersion" or "operationId" or "expectedRevision" or "offset")))
                        return Error(request, "hangar.invalid_observation");
                    var snapshot = _scan.Snapshot;
                    var groups = store.PreviewRemovals(account.Account, body.GetProperty("expectedRevision").GetInt64(),
                        snapshot.Ships, snapshot.State == HangarScanState.NeedsReview, out var movesToFormer);
                    if (currentIdentity() != account) return Error(request, "hangar.account_changed");
                    // Page candidate IDs, not groups: a single pledge may itself
                    // contain thousands of identical ships. Bound every response.
                    var rows = groups.SelectMany(g => g.ShipIds.Select(id => new { groupId = g.GroupId,
                        requiredCount = g.RequiredCount, groupSize = g.ShipIds.Count, shipId = id })).ToArray();
                    var offset = body.TryGetProperty("offset", out var start) ? start.GetInt32() : 0;
                    if (offset < 0 || offset > rows.Length) return Error(request, "hangar.invalid_observation");
                    return new(BridgeEnvelope.Response(request, new { schemaVersion = 1,
                        operationId = _operation, revision = body.GetProperty("expectedRevision").GetInt64(), total = rows.Length,
                        nextOffset = offset + 200 < rows.Length ? (int?)(offset + 200) : null,
                        movesToFormer, rows = rows.Skip(offset).Take(200).ToArray() }), []);
                }
                if (request.Name == "hangarReader.save")
                {
                    if (store is null) return Error(request, BridgeErrorCodes.CapabilityUnavailable);
                    if (!CanSave()) return Error(request, "hangar.operation_expired");
                    // Only the frozen Host result is saved. Client-supplied ships/owners are rejected.
                    var fields = body.EnumerateObject().Select(p => p.Name).ToArray();
                    if (fields.Distinct().Count() != fields.Length ||
                        fields.Any(f => f is not ("schemaVersion" or "operationId" or "expectedRevision" or "confirmEmpty" or "removedShipIds")))
                        return Error(request, "hangar.invalid_observation");
                    var snapshot = _scan.Snapshot;
                    var removed = body.TryGetProperty("removedShipIds", out var selection)
                        ? selection.EnumerateArray().Select(id => id.GetString()!).ToArray() : [];
                    var saved = store.Save(account.Account, body.GetProperty("expectedRevision").GetInt64(),
                        _operation!, snapshot.Ships, snapshot.State == HangarScanState.NeedsReview,
                        body.TryGetProperty("confirmEmpty", out var clear) && clear.GetBoolean(),
                        () => !cancellationToken.IsCancellationRequested && currentIdentity() == account && CanSave(), removed);
                    if (currentIdentity() != account) return Error(request, "hangar.account_changed");
                    return InventoryView(request, saved, 0);
                }
                if (_stopped is not null) return View(request, _stopped);
                if (_scan.Snapshot.State is not (HangarScanState.Collecting or HangarScanState.VerifyingFirstPage))
                    return View(request, Phase());
                if (++_observations > HangarScanSession.MaximumCaptures)
                { Stop("failed"); return View(request, "failed"); }
                var source = body.GetProperty("source").GetString();
                var navigation = body.GetProperty("documentGeneration").GetUInt64();
                var scanId = body.GetProperty("scanId").GetString();
                if (!body.GetProperty("locked").GetBoolean() || scanId is null || !Guid.TryParseExact(scanId, "N", out _))
                { Stop("pageChanged"); return View(request, "pageChanged"); }
                if (navigation == 0 || navigation < _document || !Uri.TryCreate(source, UriKind.Absolute, out var uri) ||
                    !RsiHangarNavigationPolicy.TryGetPage(uri, out var pageNumber))
                { Stop("pageChanged"); return View(request, "pageChanged"); }
                var observation = body.GetProperty("observation");
                if (request.Name == "hangarReader.verify")
                {
                    if (_verifiedScan is not null) { Stop("pageChanged"); return View(request, "pageChanged"); }
                    _guard!.NavigationStarted(navigation);
                    _guard.NavigationCompleted(navigation, uri, true);
                    var identity = observation.GetProperty("identity");
                    var check = _guard.Assess(navigation, uri, identity.GetRawText());
                    if (!check.CanContinue)
                    {
                        var phase = check.State switch {
                            HangarIdentityGuardState.IdentityRejected => check.Identity?.State switch {
                                RsiHangarIdentityState.ReaderIdentityUnavailable => "awaitingIdentity",
                                RsiHangarIdentityState.ReaderIdentityAmbiguous => "identityAmbiguous",
                                RsiHangarIdentityState.Mismatch => "identityMismatch",
                                RsiHangarIdentityState.ApplicationIdentityUnavailable => "identityUnavailable",
                                _ => "identityReadFailed"
                            },
                            HangarIdentityGuardState.DocumentUnavailable => "pageChanged",
                            HangarIdentityGuardState.AccountChanged => "accountChanged",
                            _ => "identityReadFailed"
                        };
                        Stop(phase); return View(request, phase);
                    }
                    // One identity observation for this locked native scan only. No reusable write permission.
                    _verifiedScan = scanId; _document = navigation; _source = source;
                    return View(request, "reading");
                }
                if (_verifiedScan is null) { Stop("identityReadFailed"); return View(request, "identityReadFailed"); }
                if (_verifiedScan != scanId || observation.TryGetProperty("identity", out _) || pageNumber != _scan.Snapshot.ExpectedPage)
                { Stop("pageChanged"); return View(request, "pageChanged"); }
                if (navigation > _document)
                {
                    _document = navigation; _source = source;
                }
                if (source != _source) { Stop("pageChanged"); return View(request, "pageChanged"); }
                var page = observation.GetProperty("page");
                if (page.GetProperty("schemaVersion").GetInt32() != 1 || page.GetProperty("documentUrl").GetString() != source)
                { Stop("pageChanged"); return View(request, "pageChanged"); }
                var status = page.GetProperty("status").GetString();
                if (status == "unconfirmedEmpty") return View(request, "emptyUnconfirmed");
                if (status != "ready")
                { Stop(status == "filtered" ? "filtered" : "unsupported"); return View(request, _stopped!); }
                var parsed = page.Deserialize<HangarPageObservation>(new JsonSerializerOptions { PropertyNameCaseInsensitive = true });
                if (parsed is null || parsed.Page != pageNumber)
                { Stop("pageChanged"); return View(request, "pageChanged"); }
                _scan.Observe((ulong)_observations, parsed);
                return View(request, Phase());
            }
            catch (LocalHangarStoreException error)
            {
                if (observedOwner is null || currentIdentity() != observedOwner)
                { Stop("accountChanged"); return Error(request, "hangar.account_changed"); }
                // Never promote a failed write into a replay instruction.
                return Error(request, error.Code, request.Name == "hangarReader.inventory" && error.Code == "hangar.storage_busy");
            }
            catch (Exception error) when (error is JsonException or InvalidOperationException or KeyNotFoundException or
                FormatException or OverflowException or BridgeProtocolException)
            { Stop("failed"); return Error(request, "hangar.invalid_observation"); }
        }
    }

    private string Phase() => _scan!.Snapshot.State switch {
        HangarScanState.Complete => "complete", HangarScanState.NeedsReview => "needsReview",
        HangarScanState.VerifyingFirstPage => "verifying", HangarScanState.Collecting => "reading",
        HangarScanState.Cancelled => "cancelled", HangarScanState.TimedOut => "timedOut", _ => "failed"
    };
    private bool CanSave() => store is not null && _stopped is null && _verifiedScan is not null &&
        DateTimeOffset.UtcNow < _candidateExpires &&
        _scan?.Snapshot is { } snapshot &&
        (snapshot.State == HangarScanState.Complete ||
         snapshot.State == HangarScanState.NeedsReview && snapshot.Ships.Count > 0);

    internal static BridgeDispatchBatch InventoryView(BridgeEnvelope request, LocalHangarSnapshot snapshot, int offset,
        bool former = false)
    {
        var ships = former ? snapshot.FormerShips ?? [] : snapshot.Ships;
        var total = ships.Count;
        var page = new List<object>(200);
        var budget = BridgeProtocol.MaximumFrameBytes - 64 * 1024;
        foreach (var ship in ships.Skip(offset).Take(200))
        {
            var row = WithSavedFields(HangarShipNames.PresentSaved(ship), ship);
            var size = JsonSerializer.SerializeToUtf8Bytes(row, BridgeProtocol.JsonOptions).Length + 1;
            if (size > budget && page.Count != 0) break;
            budget -= size;
            page.Add(row);
        }
        var payload = new {
            schemaVersion = 1, revision = snapshot.Revision, savedAt = snapshot.SavedAt,
            inventorySavedAt = snapshot.InventorySavedAt ?? snapshot.SavedAt,
            operationId = snapshot.OperationId, partial = snapshot.Partial, total,
            former, formerTotal = snapshot.FormerShips?.Count ?? 0,
            nextOffset = offset + page.Count < total ? (int?)(offset + page.Count) : null,
            ships = page.ToArray()
        };
        return new(BridgeEnvelope.Response(request, payload), []);
    }
    private static object WithSavedFields(object row, LocalHangarShip ship) => WithOfficialName(row, ship.OfficialName, ship.ImageScope);

    private static object WithOfficialName(object row, string? officialName, string? imageScope = null)
    {
        if (officialName is null && imageScope is null) return row;
        var fields = JsonSerializer.SerializeToElement(row, BridgeProtocol.JsonOptions).EnumerateObject()
            .ToDictionary(field => field.Name, field => (object?)field.Value, StringComparer.Ordinal);
        if (officialName is not null) fields["officialName"] = officialName;
        if (imageScope is not null) fields["imageScope"] = imageScope;
        return fields;
    }

    private BridgeDispatchBatch View(BridgeEnvelope request, string phase)
    {
        var snapshot = _scan!.Snapshot;
        if (snapshot.State == HangarScanState.TimedOut) phase = "timedOut";
        return new(BridgeEnvelope.Response(request, new {
            schemaVersion = 1, operationId = _operation, phase,
            handle = _owner is null ? null : RsiHangarIdentityPolicy.DisplayHandle(_owner.Identity),
            expectedPage = snapshot.ExpectedPage, totalPages = snapshot.TotalPages, pagesRead = snapshot.Pages.Count,
            shipCount = snapshot.Ships.Count, unclassifiedCount = snapshot.UnclassifiedCount,
            // Bounded, display-only preview. Internal pledge keys do not leave the Host.
            ships = phase is "reading" or "verifying" or "complete" or "needsReview"
                ? snapshot.Ships.Take(200).Select((s, i) => WithOfficialName(HangarShipNames.Present(s.Title, s.Liner, i), s.OfficialName)).ToArray() : [],
            canSave = CanSave()
        }), []);
    }
    // revision: the local hangar revision after this write, so Flutter can send the next write without a refresh.
    private static BridgeDispatchBatch ImageScopeResponse(BridgeEnvelope request, string? imageScope, bool synced, long revision) =>
        new(BridgeEnvelope.Response(request, JsonSerializer.SerializeToElement(
            new { schemaVersion = 1, imageScope, sync = synced ? "done" : "pending", revision })), []);

    /// <summary>
    /// True once the relay issued this account's ship key to this computer: per-ship image scope works. Until then the
    /// inventory carries no flag and Flutter hides the setting.
    /// </summary>
    internal Func<BridgeAccountContext, bool>? ImageScopeSupported { get; set; }

    /// <summary>A ship was set to "只用图鉴图" (saved locally): it forgets the image it shared with organizations.</summary>
    internal Action<BridgeAccountContext, string>? CatalogImageChosen { get; set; }

    private static BridgeDispatchBatch WithImageScopeSupported(BridgeEnvelope request, BridgeDispatchBatch batch)
    {
        if (System.Text.Json.Nodes.JsonNode.Parse(batch.Response.Payload.GetRawText()) is not System.Text.Json.Nodes.JsonObject payload)
            return batch;
        payload["imageScopeSupported"] = true;
        return new(BridgeEnvelope.Response(request, payload, batch.Response.AccountContext), batch.Events);
    }

    private static BridgeDispatchBatch Error(BridgeEnvelope request, string code, bool retryable = false) =>
        new(BridgeEnvelope.ErrorResponse(request, new(code, "Hangar reading is unavailable.", retryable)), []);
    private void Stop(string reason)
    {
        _stopped = reason; _verifiedScan = null;
        _guard?.Cancel(); _scan?.Cancel();
    }
    public void Dispose() { lock (_sync) { Stop("cancelled"); _scan = null; _owner = null; } }
}
