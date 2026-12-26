using System.Net;
using System.Text.Json;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Achievements;

internal sealed partial class AchievementRuntime
{
    private sealed class TrackState
    {
        internal readonly SemaphoreSlim Gate = new(1);
        internal (BridgeAccountContext? Context, long Generation) Owner;
        internal LeaderboardConsent? Consent;
        internal DateTimeOffset ConsentAt, RetryAt;
        internal bool Unsupported;
    }

    private readonly Dictionary<SwiftTrack, TrackState> _tracks =
        Enum.GetValues<SwiftTrack>().ToDictionary(track => track, _ => new TrackState());

    private async Task<BridgeDispatchBatch> DispatchLeaderboardAsync(BridgeEnvelope request,
        (BridgeAccountContext? Context, long Generation) owner, CancellationToken token)
    {
        var write = request.Name == "achievements.leaderboard.consent.write";
        var squad = request.Name == "achievements.leaderboard.squad.read";
        var board = squad || request.Name == "achievements.leaderboard.read";
        var named = request.Payload.TryGetProperty("board", out var id);
        var track = SwiftTrack.Tsg;
        if (named && (id.ValueKind != JsonValueKind.String ||
            !_tracks.Keys.Any(key => key.Id() == id.GetString())))
            return Error(request, "achievements.invalid_request");
        if (named) track = _tracks.Keys.Single(key => key.Id() == id.GetString());
        var state = _tracks[track];
        var claim = request.Payload.TryGetProperty("claimPrompt", out var prompt);
        if (claim && (write || board || prompt.ValueKind != JsonValueKind.True))
            return Error(request, "achievements.invalid_request");
        if (request.MessageType != BridgeMessageTypes.Request ||
            !write && !board && request.Name != "achievements.leaderboard.consent.read" ||
            request.Payload.GetRawText().Length > 128 || request.Payload.EnumerateObject().Count() != (write ? 2 : 1) + (named ? 1 : 0) + (claim ? 1 : 0) ||
            request.Payload.GetProperty("schemaVersion").GetInt32() != 1 ||
            write && (!request.Payload.TryGetProperty("optIn", out var choice) || choice.ValueKind is not (JsonValueKind.True or JsonValueKind.False)))
            return Error(request, "achievements.invalid_request");
        using var work = _retirement.Enter(token);
        if (work is null) return Error(request, "achievements.unavailable");
        using var budget = CancellationTokenSource.CreateLinkedTokenSource(work.Token);
        budget.CancelAfter(TimeSpan.FromSeconds(8));
        token = budget.Token;
        await state.Gate.WaitAsync(token).ConfigureAwait(false);
        try
        {
            bool Current() => !_disposed && !token.IsCancellationRequested && _current() == owner;
            if (!Current()) return Error(request, "achievements.account_changed");
            if (state.Owner != owner)
            {
                state.Owner = owner; state.Consent = null;
                state.ConsentAt = state.RetryAt = default; state.Unsupported = false;
            }
            TsgSwiftLeaderboard? leaderboard = null;
            var now = _time.GetUtcNow();
            if (state.Unsupported && now < state.RetryAt)
                return new(BridgeEnvelope.Response(request, new { schemaVersion = 1, supported = false }), []);
            // Withdrawal must remain possible even during opt-in/read throttling.
            if (now < state.RetryAt && !(write && !request.Payload.GetProperty("optIn").GetBoolean()))
                return Error(request, "achievements.leaderboard.rate_limited");
            state.Unsupported = false;
            if (write)
            {
                var consent = await _remote.WriteLeaderboardConsentAsync(owner.Context!, owner.Generation,
                    request.Payload.GetProperty("optIn").GetBoolean(), token, track).ConfigureAwait(false);
                consent.Validate();
                if (!Current()) return Error(request, "achievements.account_changed");
                state.Consent = consent; state.ConsentAt = now;
                _changed(owner.Generation);
            }
            else if (squad)
            {
                var value = await _remote.ReadSquadLeaderboardAsync(owner.Context!, owner.Generation, token, track).ConfigureAwait(false);
                value.Validate(track);
                if (!Current()) return Error(request, "achievements.account_changed");
                return new(BridgeEnvelope.Response(request, new { schemaVersion = 1, supported = true, squad = value }), []);
            }
            else if (board)
            {
                var value = await _remote.ReadLeaderboardAsync(owner.Context!, owner.Generation, token, track).ConfigureAwait(false);
                value.Validate(track);
                if (!Current()) return Error(request, "achievements.account_changed");
                leaderboard = value;
            }
            else if (!board && (state.Consent is null || now - state.ConsentAt >= TimeSpan.FromSeconds(60)))
            {
                var value = await _remote.ReadLeaderboardConsentAsync(owner.Context!, owner.Generation, token, track).ConfigureAwait(false);
                value.Validate();
                if (!Current()) return Error(request, "achievements.account_changed");
                state.Consent = value; state.ConsentAt = now;
            }
            if (!Current()) return Error(request, "achievements.account_changed");
            var claimed = claim && state.Consent?.State == "undecided" && _store.ClaimPrompt(owner.Context!, track);
            if (!Current()) return Error(request, "achievements.account_changed");
            return new(BridgeEnvelope.Response(request, new { schemaVersion = 1, supported = true, claimed,
                board = board ? leaderboard : null, consent = board ? null : state.Consent }), []);
        }
        catch (HttpRequestException e) when (e.StatusCode == HttpStatusCode.NotFound)
        {
            if (_current() != owner) return Error(request, "achievements.account_changed");
            state.Unsupported = true; state.RetryAt = _time.GetUtcNow().AddHours(1);
            return new(BridgeEnvelope.Response(request, new { schemaVersion = 1, supported = false }), []);
        }
        catch (ScmApiRateLimitException e)
        {
            if (_current() == owner) state.RetryAt = _time.GetUtcNow().Add(e.RetryAfter is { } delay && delay >= TimeSpan.FromSeconds(60) && delay <= TimeSpan.FromHours(1) ? delay : TimeSpan.FromSeconds(60));
            return Error(request, "achievements.leaderboard.rate_limited");
        }
        catch (Exception e) when (e is not OutOfMemoryException)
        { return Error(request, "achievements.leaderboard.unavailable"); }
        finally { state.Gate.Release(); }
    }
}
