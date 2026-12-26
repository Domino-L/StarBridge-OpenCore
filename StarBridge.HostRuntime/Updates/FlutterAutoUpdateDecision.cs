using System.Buffers.Binary;
using System.Security.Cryptography;
using System.Text;

namespace StarBridge.HostRuntime.Updates;

internal enum FlutterUpdateChannel { Stable, Test }

internal enum FlutterAutoUpdateStatus
{
    Replayed, FromFuture, NoChannel, UpToDate, Blocked, Paused, BelowAutoFrom, OutOfRollout, AutoEligible
}

internal sealed record FlutterAutoUpdateDecision(FlutterAutoUpdateStatus Status, FlutterUpdateChannel? Channel,
    FlutterUpdateChannelRelease? Release, bool CurrentIsBlocked, FlutterAutoUpdateStatus? ChannelStatus = null)
{
    internal static FlutterUpdateChannel SelectChannel(FlutterInstallerManifestV3 manifest, bool preferTest) =>
        preferTest && manifest.Channels.Test is not null ? FlutterUpdateChannel.Test : FlutterUpdateChannel.Stable;
    internal static FlutterUpdateChannelRelease SelectRelease(FlutterInstallerManifestV3 manifest, bool preferTest) =>
        SelectChannel(manifest, preferTest) == FlutterUpdateChannel.Test ? manifest.Channels.Test! : manifest.Channels.Stable;

    /// <summary>A paused or blocked release cannot be installed at all, by hand either. Rollout and the
    /// oldest automatic version only hold back the automatic install.</summary>
    internal static bool InstallableByHand(FlutterInstallerManifestV3 manifest, FlutterUpdateChannelRelease release)
    {
        var version = ApplicationUpdateVersion.Parse(release.Version);
        return !release.Paused && !manifest.BlockedVersions.Any(value => FlutterInstallerManifestV3.ParseVersion(value) == version);
    }

    internal static int InstallBucket(string installId, string version)
    {
        var hash = SHA256.HashData(Encoding.UTF8.GetBytes(installId + "|" + version));
        return (int)(BinaryPrimitives.ReadUInt32BigEndian(hash) % 100);
    }

    internal static FlutterAutoUpdateDecision Decide(FlutterInstallerManifestV3 manifest, string currentVersion,
        FlutterUpdateChannel channel, int installBucket, IReadOnlySet<string> locallyBlocked,
        DateTimeOffset? lastSeenIssuedAt, string? lastSeenPayloadSha256, DateTimeOffset now)
    {
        var issued = manifest.ReadIssuedAt();
        if (issued < lastSeenIssuedAt || (issued == lastSeenIssuedAt &&
            !string.Equals(manifest.PayloadSha256(), lastSeenPayloadSha256, StringComparison.Ordinal)))
            return new(FlutterAutoUpdateStatus.Replayed, null, null, false);
        if (issued - now > TimeSpan.FromHours(24))
            return new(FlutterAutoUpdateStatus.FromFuture, null, null, false);

        var current = ApplicationUpdateVersion.ParseInstalled(currentVersion);
        var blocked = manifest.BlockedVersions.Select(FlutterInstallerManifestV3.ParseVersion).ToHashSet();
        var currentIsBlocked = blocked.Contains(current);

        var missingTest = channel == FlutterUpdateChannel.Test && manifest.Channels.Test is null;
        var selected = SelectChannel(manifest, channel == FlutterUpdateChannel.Test);
        var release = SelectRelease(manifest, channel == FlutterUpdateChannel.Test);
        var version = ApplicationUpdateVersion.Parse(release.Version);
        var status = DecideRelease();
        return new(status, selected, release, currentIsBlocked, missingTest ? FlutterAutoUpdateStatus.NoChannel : null);

        FlutterAutoUpdateStatus DecideRelease()
        {
            if (version <= current) return FlutterAutoUpdateStatus.UpToDate;
            if (blocked.Contains(version) || locallyBlocked.Any(value => IsSameVersion(value, version)))
                return FlutterAutoUpdateStatus.Blocked;
            if (release.Paused) return FlutterAutoUpdateStatus.Paused;
            if (current < ApplicationUpdateVersion.Parse(release.AutoInstallFrom)) return FlutterAutoUpdateStatus.BelowAutoFrom;
            if (installBucket >= release.RolloutPercent) return FlutterAutoUpdateStatus.OutOfRollout;
            return FlutterAutoUpdateStatus.AutoEligible;
        }
    }
    private static bool IsSameVersion(string value, Version version)
    {
        try { return ApplicationUpdateVersion.Parse(value) == version; }
        catch (InvalidDataException) { return false; }
    }
}
