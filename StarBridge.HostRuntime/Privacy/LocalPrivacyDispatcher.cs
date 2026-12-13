using System.Text.Json;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Privacy;

public sealed class LocalPrivacyDispatcher
{
    private readonly LocalPrivacyStore _store;
    private readonly Func<(BridgeAccountContext? Context, long Generation)> _current;
    private readonly Func<BridgeAccountContext, long, PrivacyPublicationStatus?>? _readPublication;
    private readonly object _sync = new();

    public LocalPrivacyDispatcher(LocalPrivacyStore store, Func<(BridgeAccountContext? Context, long Generation)> current)
        : this(store, current, null) { }

    internal LocalPrivacyDispatcher(LocalPrivacyStore store, Func<(BridgeAccountContext? Context, long Generation)> current,
        Func<BridgeAccountContext, long, PrivacyPublicationStatus?>? readPublication)
    {
        _store = store;
        _current = current;
        _readPublication = readPublication;
    }

    public BridgeDispatchBatch Dispatch(BridgeEnvelope request, CancellationToken cancellation = default)
    {
        lock (_sync)
        {
            try
            {
                BridgeEnvelopeValidator.ValidateWireShape(request);
                BridgeEnvelopeValidator.RequireCurrentVersion(request);
                var owner = _current();
                if (request.MessageType != BridgeMessageTypes.Request || owner.Context is null ||
                    request.AccountContext != owner.Context || request.SessionGeneration != owner.Generation)
                    return Error(request, "privacy_local.account_changed");
                bool CanCommit() => !cancellation.IsCancellationRequested && _current() == owner;
                if (!CanCommit()) return Error(request, "privacy_local.account_changed");
                if (request.Name is not ("privacy.localRead" or "privacy.localSave"))
                    return Error(request, BridgeErrorCodes.CapabilityUnavailable);
                var body = request.Payload;
                if (body.GetRawText().Length > 192 * 1024 || body.GetProperty("schemaVersion").GetInt32() != 1)
                    return Error(request, "privacy_local.invalid_request");
                LocalPrivacyStore.RejectDuplicates(body);
                LocalPrivacySnapshot snapshot;
                if (request.Name == "privacy.localSave")
                {
                    if (body.EnumerateObject().Any(p => p.Name is not ("schemaVersion" or "expectedRevision" or "operationId" or "settings" or "expectedPublication")))
                        return Error(request, "privacy_local.invalid_request");
                    (long Revision, long Receipt)? publicationGuard = null;
                    if (body.TryGetProperty("expectedPublication", out var expectedPublication))
                    {
                        if (expectedPublication.ValueKind != JsonValueKind.Object ||
                            expectedPublication.EnumerateObject().Any(p => p.Name is not ("applied" or "revision" or "receipt")) ||
                            expectedPublication.GetProperty("applied").ValueKind != JsonValueKind.True)
                            return Error(request, "privacy_local.invalid_request");
                        publicationGuard = (expectedPublication.GetProperty("revision").GetInt64(),
                            expectedPublication.GetProperty("receipt").GetInt64());
                    }
                    var settings = body.GetProperty("settings").Deserialize<LocalPrivacySettings>(LocalPrivacyStore.Json);
                    if (settings is null) return Error(request, "privacy_local.invalid_request");
                    // Event publication has its own contract; the realtime writer
                    // must not acknowledge event settings it cannot publish.
                    if (settings.Events is not null || settings.OfficialFleet is not null) return Error(request, BridgeErrorCodes.CapabilityUnavailable);
                    // This generic editor may retain, never create/rebind, the separate official choice.
                    bool CanSave()
                    {
                        if (!CanCommit()) return false;
                        if (publicationGuard is { } guard &&
                            (_readPublication?.Invoke(owner.Context, owner.Generation) is not { State: "applied" } status ||
                             status.AppliedRevision != guard.Revision || status.GuardReceipt != guard.Receipt))
                            throw new LocalPrivacyException("privacy_local.publication_changed");
                        return true;
                    }
                    snapshot = _store.SaveMerged(owner.Context, body.GetProperty("expectedRevision").GetInt64(),
                        body.GetProperty("operationId").GetString()!,
                        saved => settings with { OfficialFleet = saved.Settings?.OfficialFleet }, CanSave, cancellation,
                        guardPublication: publicationGuard is not null);
                }
                else
                {
                    if (body.EnumerateObject().Any(p => p.Name != "schemaVersion"))
                        return Error(request, "privacy_local.invalid_request");
                    snapshot = _store.Read(owner.Context);
                }
                if (!CanCommit()) return Error(request, "privacy_local.account_changed");
                return new(BridgeEnvelope.Response(request, new { schemaVersion = 1, snapshot.Revision,
                    snapshot.SavedAt, snapshot.OperationId, Settings = snapshot.Settings is null ? null : snapshot.Settings with { OfficialFleet = null }, publicationAvailable = false }), []);
            }
            catch (LocalPrivacyOwnerUnavailableException) { return Error(request, "privacy_local.owner_unavailable"); }
            catch (LocalPrivacyException error) { return Error(request, error.Code); }
            catch (TimeoutException) { return Error(request, "privacy_publication.timeout"); }
            catch (OperationCanceledException) { return new(BridgeEnvelope.CancelledResponse(request), []); }
            catch (Exception error) when (error is JsonException or InvalidOperationException or KeyNotFoundException or
                FormatException or OverflowException or BridgeProtocolException or ArgumentException)
            { return Error(request, "privacy_local.invalid_request"); }
        }
    }
    private static BridgeDispatchBatch Error(BridgeEnvelope request, string code) =>
        new(BridgeEnvelope.ErrorResponse(request, new(code, "Local privacy operation failed.", true)), []);
}
