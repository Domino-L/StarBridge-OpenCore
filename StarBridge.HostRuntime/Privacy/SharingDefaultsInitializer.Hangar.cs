using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Communities;
using StarBridge.HostRuntime.Hangar;
using StarBridge.NativeBridge;
using Result = StarBridge.HostRuntime.Communities.CommunityClient.HangarDefaultResult;
using Baseline = StarBridge.HostRuntime.Communities.CommunityClient.PublishedHangarBaseline;

namespace StarBridge.HostRuntime.Privacy;

internal sealed partial class SharingDefaultsInitializer
{
    internal async Task<bool> InitializeHangarAsync(BridgeAccountContext owner, long generation,
        Func<bool> eligible, Func<Action, Func<Baseline, Result?>, CancellationToken, Task<Result>>? community,
        Func<Action, Func<string, bool>, Func<Baseline, Result?>, CancellationToken, Task<(string? Organization, Result Result)>> official,
        Action noticeChanged, CancellationToken token)
    {
        var communityApplied = false;
        await _gate.WaitAsync(token);
        try
        {
            if (!Current() || !eligible()) return false;
            using var receiptLock = store.Lock(owner);
            var receipt = store.Read(owner);
            var hadNotice = receipt.NoticeHangar;
            try
            {
                if (community is not null && !receipt.CommunityHangarComplete)
                {
                    Result result;
                    try { result = await community(RequireEligible, MayReplace, token); }
                    catch (Exception error) when (RecoverableHangarDefault(error)) { result = Result.Retry; }
                    communityApplied = result == Result.Applied;
                    if (result != Result.Retry)
                        Commit(receipt with
                        {
                            CommunityHangarComplete = true, HangarApplied = receipt.HangarApplied || communityApplied,
                            HangarCommunityApplied = receipt.HangarCommunityApplied || communityApplied
                        });
                }
                (string? Organization, Result Result) next;
                try { next = await official(RequireEligible, IsComplete, MayReplace, token); }
                catch (Exception error) when (RecoverableHangarDefault(error)) { next = (null, Result.Retry); }
                if (next.Organization is { } organization && next.Result != Result.Retry && !IsComplete(organization))
                    Commit(receipt with
                    {
                        OfficialHangarComplete = [.. (receipt.OfficialHangarComplete ?? []), HashOrganization(organization)],
                        HangarApplied = receipt.HangarApplied || next.Result == Result.Applied,
                        HangarOfficialApplied = receipt.HangarOfficialApplied || next.Result == Result.Applied
                    });
            }
            finally
            {
                // R1 P2: a persisted notice is announced even when the shared budget ran out later
                // (e.g. community applied, official timed out); only the owner and generation must still match.
                if (!hadNotice && receipt.NoticeHangar && current() == (owner, generation)) noticeChanged();
            }

            // D98 R1 P1: the relay keeps one published list per account for both routes, and a default write
            // (catalog images only) replaces it. Write only over an empty list, or a plain list made only of the
            // ships this computer is publishing (11-24 调度: widened per the hangar line). Any custom image or any
            // other device's ship is an existing choice. R2 P1: no receipt-based exception; a list that changed
            // on another device after this computer's own default is judged by what the relay holds now.
            Result? MayReplace(Baseline baseline) => baseline switch
            {
                Baseline.Empty or Baseline.OwnPlain => null,
                Baseline.Unknown => Result.Retry,
                _ => Result.Existing
            };
            bool IsComplete(string organization) =>
                receipt.OfficialHangarComplete?.Contains(HashOrganization(organization), StringComparer.Ordinal) == true;
            void Commit(SharingDefaultsStore.Receipt next)
            {
                store.Write(owner, next, Current);
                receipt = next;
            }
        }
        catch (Exception error) when (RecoverableHangarDefault(error)) { }
        finally { _gate.Release(); }
        return communityApplied;

        bool Current() => !token.IsCancellationRequested && current() == (owner, generation);
        void RequireEligible()
        {
            if (!Current() || !eligible()) throw new OperationCanceledException();
        }
    }

    private static string HashOrganization(string organization) =>
        Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(organization)));

    private static bool RecoverableHangarDefault(Exception error) =>
        error is AccountBridgeHostException or BridgeStaleGenerationException or LocalHangarStoreException or
            HttpRequestException or IOException or UnauthorizedAccessException or OperationCanceledException or
            JsonException or ArgumentException or InvalidOperationException or KeyNotFoundException or TimeoutException or FormatException;
}
