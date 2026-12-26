using System.Net.Http;
using System.Text.Json;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    // Five-minute bubble answers; emptied with the owner (see the generation exchange).
    private OthersChatBubbleCache? _othersChatBubbleCache;
    private OthersChatBubbleCache _othersChatBubbles =>
        LazyInitializer.EnsureInitialized(ref _othersChatBubbleCache, () => new OthersChatBubbleCache(OthersChatBubbleTime));

    /// Tests advance this clock to expire bubble answers.
    internal TimeProvider? OthersChatBubbleTime { get; init; }

    /// Tests register a direct-message peer for the current account scope.
    internal string RememberDirectPeerForTests(long coreUserId) =>
        _oauth.RememberDirectPeerForTests(coreUserId, FriendScope(CurrentContext!, Generation));

    private CoreSpaceBubbleTarget? ResolveCoreSpaceBubbleAuthor(BridgeAccountContext context, long generation, string reference)
    {
        lock (_realtimeGate)
        {
            if (_disposed || CurrentContext != context || Generation != generation ||
                _coreSpaceTargetOwner != (context, generation))
                return null;

            foreach (var targets in _coreSpaceTargets.Values)
            {
                if (targets.Bubbles.TryGetValue(reference, out var target))
                    return target.Expires > MarketTraderClock() &&
                        CoreSpaceDisclosureLocallyCurrent(target.Disclosure, context, generation) ? target : null;
            }
            return null;
        }
    }

    /// D393/D400: the equipped chat bubble of other authors, keyed only by the
    /// references Flutter sent. Unresolvable references are skipped.
    internal async Task<JsonElement> ReadOthersChatBubblesAsync(BridgeAccountContext context, long generation,
        IReadOnlyList<string> refs, CancellationToken cancellationToken)
    {
        using var budget = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        budget.CancelAfter(TimeSpan.FromSeconds(10));
        var token = budget.Token;

        void RequireOwner(CancellationToken cancellation)
        {
            cancellation.ThrowIfCancellationRequested();
            if (PointsOwner("profile.read") != (context, generation))
                throw new AccountBridgeHostException(BridgeErrorCodes.CapabilityUnavailable);
        }

        try
        {
            RequireOwner(token);
            var scope = FriendScope(context, generation);
            var tradeOwner = OAuthPkceClient.ChatOwner(RequireSession(context));
            var authors = new Dictionary<string, long>(StringComparer.Ordinal);
            var spaceAuthors = new Dictionary<string, CoreSpaceBubbleTarget>(StringComparer.Ordinal);
            foreach (var reference in refs.Distinct(StringComparer.Ordinal))
            {
                if (!OthersChatBubbles.IsAuthorReference(reference)) continue;
                if (ResolveCoreSpaceBubbleAuthor(context, generation, reference) is { } target)
                    spaceAuthors.Add(reference, target);
                else if ((_oauth.TryCorePeerId(scope, reference) ??
                    _oauth.TryTradeBubblePeerId(tradeOwner, reference)) is { } author)
                    authors.Add(reference, author);
            }
            await CheckSpaceAuthorsAsync().ConfigureAwait(false);

            var found = new Dictionary<long, (string ItemId, long Version)?>();
            var (epoch, missing) = _othersChatBubbles.Read(scope, authors.Values.Distinct(), found);
            if (missing.Count > 0)
            {
                await using var admission = await _mutationGate.EnterSharedAsync(token).ConfigureAwait(false);
                RequireOwner(token);
                var session = RequireSession(context);
                foreach (var chunk in missing.Chunk(OthersChatBubbles.MaxIdsPerCall))
                {
                    var result = await _oauth.ReadChatBubblesAsync(session, chunk, token, active =>
                    {
                        token.ThrowIfCancellationRequested();
                        if (Generation != generation || CurrentContext != context || ToContext(active) != context ||
                            _firstUseGameIdentityReady is not null && !_oauth.IsInstalledFirstUseSessionOrRefreshOf(session, active))
                            throw new AccountBridgeHostException(BridgeErrorCodes.CapabilityUnavailable);
                        CommitSharingSession(new(session), new(active));
                    }).ConfigureAwait(false);
                    RequireOwner(token);
                    session = result.ActiveSession;
                    _othersChatBubbles.Store(scope, epoch, chunk, result.Result);
                    foreach (var id in chunk)
                        found[id] = result.Result.TryGetValue(id, out var bubble) ? bubble : null;
                }
            }
            // A warm answer still needs the initial authority check. A transport
            // wait on a cold answer also needs a fresh check before publication.
            if (missing.Count > 0) await CheckSpaceAuthorsAsync().ConfigureAwait(false);

            lock (_realtimeGate)
            {
                RequireOwner(token);
                var items = refs
                    .Where(reference => authors.ContainsKey(reference) &&
                        (!spaceAuthors.TryGetValue(reference, out var target) ||
                            ResolveCoreSpaceBubbleAuthor(context, generation, reference) == target))
                    .Select(reference => (reference, bubble: found.GetValueOrDefault(authors[reference])))
                    .Where(entry => entry.bubble is not null)
                    .Select(entry => new { @ref = entry.reference, itemId = entry.bubble!.Value.ItemId,
                        version = entry.bubble.Value.Version })
                    .ToArray();
                return JsonSerializer.SerializeToElement(new { schemaVersion = 1, items });
            }

            async Task CheckSpaceAuthorsAsync()
            {
                var approved = new System.Collections.Concurrent.ConcurrentBag<string>();
                await Parallel.ForEachAsync(spaceAuthors, new ParallelOptions
                {
                    MaxDegreeOfParallelism = 4, CancellationToken = token
                }, async (entry, ct) =>
                {
                    if (ResolveCoreSpaceBubbleAuthor(context, generation, entry.Key) == entry.Value &&
                        await IsCoreSpaceDisclosureCurrentAsync(entry.Value.Disclosure, context, generation, ct).ConfigureAwait(false))
                        approved.Add(entry.Key);
                }).ConfigureAwait(false);
                foreach (var reference in spaceAuthors.Keys) authors.Remove(reference);
                foreach (var reference in approved) authors[reference] = spaceAuthors[reference].Disclosure.Peer;
            }
        }
        catch (ScmApiAuthenticationException)
        {
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        }
        catch (AccountBridgeHostException)
        {
            RequireOwner(cancellationToken);
            throw;
        }
        catch (ScmApiForbiddenException)
        {
            RequireOwner(cancellationToken);
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ProfileReadForbidden);
        }
        catch (Exception error) when (error is JsonException or ScmApiProtocolException or
            HttpRequestException or IOException or TimeoutException ||
            error is OperationCanceledException && !cancellationToken.IsCancellationRequested)
        {
            RequireOwner(cancellationToken);
            throw new AccountBridgeHostException("appearance.unavailable", retryable: true);
        }
    }
}
