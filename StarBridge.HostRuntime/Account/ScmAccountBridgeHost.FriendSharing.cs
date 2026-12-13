using StarBridge.Core.Friends;
using StarBridge.HostRuntime.Privacy;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal interface IFriendSharingRemote
{
    Task<FriendSharingRemoteSnapshot> ReadFriendSharingAsync(BridgeAccountContext owner, long generation, CancellationToken token);
    Task<FriendSharingRemoteSnapshot> SaveFriendSharingAsync(BridgeAccountContext owner, long generation, long revision, string operation,
        FriendSharedFields fields, CancellationToken token);
    Task<string> WriteFriendLiveAsync(PrivacyPublicationInput input, string action, long revision, string? session,
        long sequence, FriendSharingSource? source, CancellationToken token);
}

internal sealed partial class ScmAccountBridgeHost : IFriendSharingRemote
{
    public Task<FriendSharingRemoteSnapshot> ReadFriendSharingAsync(BridgeAccountContext owner, long generation, CancellationToken token) =>
        WithEventSessionAsync(owner, generation, false, (writer, bearer, _, ct) => writer.ReadFriendsAsync(bearer, ct), token, yieldableRead: true, friendLane: true);
    public Task<FriendSharingRemoteSnapshot> SaveFriendSharingAsync(BridgeAccountContext owner, long generation, long revision,
        string operation, FriendSharedFields fields, CancellationToken token) =>
        WithEventSessionAsync(owner, generation, false,
            (writer, bearer, current, ct) => writer.SaveFriendsAsync(bearer, revision, operation, fields, current, ct,
                (send, sendToken) => SendWithSharingConsentAsync(owner, generation, current, send, sendToken)),
            token, friendLane: true);
    public Task<string> WriteFriendLiveAsync(PrivacyPublicationInput input, string action, long revision, string? session,
        long sequence, FriendSharingSource? source, CancellationToken token) =>
        WithEventSessionAsync(input.Owner, input.Generation, action is not ("stop" or "offline"),
            (writer, bearer, current, ct) => writer.WriteFriendsLiveAsync(bearer, action, revision, session, sequence, source,
                current, ct,
                sendPositive: action is "stop" or "offline" ? null : (send, sendToken) =>
                    SendWithSharingConsentAsync(input.Owner, input.Generation, current, send, sendToken,
                        verifyBeforeSend: action == "publish" ? _ =>
                        {
                            input.RequireCurrentGame?.Invoke();
                            return Task.CompletedTask;
                        } : null)),
            token, friendLane: true);
}
