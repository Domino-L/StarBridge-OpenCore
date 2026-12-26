using System.Security.Cryptography;
using System.Text.Json;
using StarBridge.HostRuntime.Account;

namespace StarBridge.HostRuntime.Communities;

internal sealed partial class CommunityClient
{
    private const int MemberAvatarBatchSize = 20, MemberAvatarConcurrency = 4;
    // Base64 of one batch stays at 768 KiB, below the 1 MiB Bridge message.
    // One portrait is at most 512 KiB, so every batch can carry at least one.
    private const int MemberAvatarBatchBytes = 576 * 1024;
    private static readonly TimeSpan MemberAvatarBudget = TimeSpan.FromSeconds(3);
    // Without any answer yet, a slow relay still gets time for its first one.
    // Below the client's 15-second request timeout.
    private static readonly TimeSpan MemberAvatarFirstResult = TimeSpan.FromSeconds(7);
    private readonly SemaphoreSlim _memberAvatarReads = new(MemberAvatarConcurrency);

    private sealed record MemberAvatar(string Status, string? Version = null, string? MimeType = null, byte[]? Bytes = null)
    {
        internal static readonly MemberAvatar None = new("none"), Failed = new("failed"), Later = new("later");
    }

    /// <summary>One page of portraits in one Bridge answer. Visibility stays the relay's
    /// decision; neither the pictures nor the roster are kept after the answer.</summary>
    internal Task<object> ReadMemberAvatarsAsync(string bearer, JsonElement body, string scope, CancellationToken token) =>
        GuardWorkspace(() => ReadMemberAvatarsCore(bearer, body, scope, token));

    private async Task<object> ReadMemberAvatarsCore(string bearer, JsonElement body, string scope, CancellationToken token)
    {
        Validate(body, "targetRef", "memberRefs");
        var reference = Text(body, "targetRef", 32);
        var memberRefs = Rows(body, "memberRefs", MemberAvatarBatchSize).Select(row => row.GetString() ?? "").ToArray();
        if (!LowerHex(reference, 32) || memberRefs.Length == 0 || memberRefs.Any(row => !LowerHex(row, 32)) ||
            memberRefs.Distinct(StringComparer.Ordinal).Count() != memberRefs.Length) throw Invalid();
        var target = Resolve(reference, scope, allowWpfS2: true);
        var members = memberRefs.Select(row => RequireMemberTarget(row, target, scope)).ToArray();
        var avatars = target.WpfS2ViewerId is not null
            ? await ReadWpfS2MemberAvatars(bearer, target, members, token)
            : await ReadModernMemberAvatars(bearer, target, members, token);
        token.ThrowIfCancellationRequested();
        // Leaving or disposal during the read withdraws every picture of the batch.
        for (var i = 0; i < members.Length; i++)
            if (!_memberTargets.TryGetValue(memberRefs[i], out var current) || current.MemberId != members[i].MemberId ||
                current.Code != target.Code || current.Scope != scope)
                throw new AccountBridgeHostException("communities.refreshRequired");
        return new
        {
            schemaVersion = 1, targetRef = reference,
            items = avatars.Select((avatar, i) => avatar.Bytes is { } bytes
                ? (object)new
                {
                    memberRef = memberRefs[i], status = avatar.Status, version = avatar.Version, mimeType = avatar.MimeType,
                    totalBytes = bytes.Length, data = Convert.ToBase64String(bytes)
                }
                : new { memberRef = memberRefs[i], status = avatar.Status }).ToArray()
        };
    }

    // The legacy membership rows already carry every visible portrait: one read serves the batch.
    private async Task<MemberAvatar[]> ReadWpfS2MemberAvatars(string bearer, Target target, MemberTarget[] members, CancellationToken token)
    {
        var fleet = (await ReadWpfS2MembershipShared(bearer, target.Scope, token)).SingleOrDefault(row =>
            string.Equals(Text(row, "code", 256), target.Code, StringComparison.OrdinalIgnoreCase));
        if (fleet.ValueKind == JsonValueKind.Undefined) throw new AccountBridgeHostException("communities.notAllowed");
        var wanted = members.Select(member => member.MemberId).ToHashSet(StringComparer.Ordinal);
        var rows = new Dictionary<string, JsonElement>(StringComparer.Ordinal);
        foreach (var row in Rows(fleet, "members", 10000))
            if (WpfS2MemberId(row) is { } id && wanted.Contains(id) && !rows.TryAdd(id, row))
                throw new AccountBridgeHostException("communities.refreshRequired");
        var used = 0;
        return members.Select(member =>
        {
            if (!rows.TryGetValue(member.MemberId, out var row)) return MemberAvatar.None;
            try
            {
                var raw = Optional(row, "avatarImageData", 3 * 1024 * 1024)?.Trim();
                if (string.IsNullOrEmpty(raw)) return MemberAvatar.None;
                var (bytes, mimeType, version) = WpfS2Image(raw, "avatar");
                if (used + bytes.Length > MemberAvatarBatchBytes) return MemberAvatar.Later;
                used += bytes.Length;
                return new("ok", version, mimeType, bytes);
            }
            catch (Exception e) when (e is AccountBridgeHostException or InvalidOperationException or FormatException)
            { return MemberAvatar.Failed; }
        }).ToArray();
    }

    private async Task<MemberAvatar[]> ReadModernMemberAvatars(string bearer, Target target, MemberTarget[] members, CancellationToken token)
    {
        var results = new MemberAvatar?[members.Length];
        var sync = new object();
        int next = 0, reserved = 0;
        var full = false;
        Exception? denied = null;
        using var cancellation = CancellationTokenSource.CreateLinkedTokenSource(token);
        var answered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);

        async Task Work()
        {
            while (true)
            {
                try { await _memberAvatarReads.WaitAsync(cancellation.Token); }
                catch (OperationCanceledException) { return; }
                try
                {
                    int index;
                    lock (sync)
                    {
                        if (full || denied is not null || next == members.Length) return;
                        index = next++;
                    }
                    var held = 0;
                    var result = await ReadModernMemberAvatar(bearer, target.Code, members[index].MemberId, bytes =>
                    {
                        lock (sync)
                        {
                            if (reserved + bytes > MemberAvatarBatchBytes) { full = true; return false; }
                            reserved += held = bytes;
                            return true;
                        }
                    }, cancellation.Token);
                    lock (sync)
                    {
                        results[index] = result;
                        if (result.Bytes is null && held > 0) { reserved -= held; full = false; }
                    }
                    if (result.Status is "ok" or "none") answered.TrySetResult();
                }
                catch (OperationCanceledException) when (cancellation.IsCancellationRequested) { return; }
                catch (Exception error)
                {
                    // 401/403 belong to the whole batch, never to one person.
                    lock (sync) denied ??= error;
                    cancellation.Cancel();
                    return;
                }
                finally { _memberAvatarReads.Release(); }
            }
        }

        var work = Task.WhenAll(Enumerable.Range(0, Math.Min(MemberAvatarConcurrency, members.Length)).Select(_ => Work()).ToArray());
        try
        {
            if (!await SettledWithin(work, MemberAvatarBudget))
                await SettledWithin(Task.WhenAny(work, answered.Task), MemberAvatarFirstResult);
        }
        finally
        {
            cancellation.Cancel();
            await work; // No read outlives its batch.
        }
        token.ThrowIfCancellationRequested();
        if (denied is not null) System.Runtime.ExceptionServices.ExceptionDispatchInfo.Throw(denied);
        return results.Select(result => result ?? MemberAvatar.Later).ToArray();
    }

    private async Task<bool> SettledWithin(Task task, TimeSpan limit)
    {
        try { await task.WaitAsync(limit, _targetClock); return true; }
        catch (TimeoutException) { return false; }
    }

    private async Task<MemberAvatar> ReadModernMemberAvatar(string bearer, string code, string memberId, Func<int, bool> reserve,
        CancellationToken token)
    {
        try
        {
            byte[]? bytes = null;
            string? version = null, mimeType = null;
            int? next = 0;
            while (next is { } offset)
            {
                var chunk = ReadMediaChunk(await WorkspaceJson(bearer, MediaPath(code, "avatar", memberId, offset, version), token),
                    "avatar", memberId, offset, version);
                if (bytes is null)
                {
                    if (!reserve(chunk.TotalBytes)) return MemberAvatar.Later;
                    bytes = new byte[chunk.TotalBytes];
                    (version, mimeType) = (chunk.Version, chunk.MimeType);
                }
                else if (chunk.TotalBytes != bytes.Length || chunk.MimeType != mimeType) return MemberAvatar.Failed;
                chunk.Bytes.CopyTo(bytes, offset);
                next = chunk.Next;
            }
            return Convert.ToHexString(SHA256.HashData(bytes!)).Equals(version, StringComparison.OrdinalIgnoreCase)
                ? new("ok", version, mimeType, bytes) : MemberAvatar.Failed;
        }
        catch (AccountBridgeHostException error) when (error.Code == "communities.notFound") { return MemberAvatar.None; }
        catch (Exception error) when (error is AccountBridgeHostException { Code: "communities.mediaChanged" or "communities.unavailable" or "communities.dataInvalid" }
            or InvalidOperationException or KeyNotFoundException or FormatException or OverflowException)
        {
            // A read cut short by the batch limit is unfinished, not broken.
            token.ThrowIfCancellationRequested();
            return MemberAvatar.Failed;
        }
    }
}
