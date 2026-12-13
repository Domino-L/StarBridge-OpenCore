using StarBridge.HostRuntime;
using StarBridge.NativeBridge;

internal static partial class FirstUseBusinessOwnerTests
{
    internal static async Task FirstUseAppearanceCapabilitiesFollowInstallation()
    {
        using var f = new Fixture();
        f.Original.Clock.AllowTimers = true;
        f.Original.Transport.Capabilities = ["profile.read", "profile.write"];
        await f.Start();
        var candidate = f.Original.Candidate!;
        using var handshake = new HostBridgeDispatcher("appearance-first-use", () => candidate.Generation,
            additionalCapabilities: () => candidate.AdditionalHostCapabilities);

        async Task CheckHandshake(bool expected)
        {
            var reply = (await handshake.DispatchAsync(BridgeEnvelope.Request("host.hello", Id(),
                candidate.Generation, new { protocols = new { minimum = 1, maximum = 1 }, capabilities = Array.Empty<string>() }))).Response;
            Check(reply.Status == BridgeResponseStatuses.Ok, "Appearance handshake must succeed.");
            var capabilities = reply.Payload.GetProperty("hostCapabilities").EnumerateArray()
                .Select(value => value.GetString()).ToArray();
            Check(capabilities.Contains(AccountBridgeRuntime.AppearanceReadEquipped) == expected,
                "Appearance read must follow installation admission.");
            Check(capabilities.Contains(AccountBridgeRuntime.AppearanceEquip) == expected,
                "Appearance equip must follow installation admission.");
        }

        await CheckHandshake(false);
        using var native = new NativeAccountRuntimeBinding(f.Original.Local.Runtime);
        var (prepared, callbacks, sources) = await AdmissionPreparation(f, native);
        var install = prepared.StageInstallation(callbacks, sources)!;
        Check(install.Configure(_ => { }), "Configure the original installation.");
        await CheckHandshake(false);
        Check(install.TryActivate(), "Activate the original installation.");
        await CheckHandshake(true);

        await Finish(install.SealAndDrainAsync());
        await CheckHandshake(false);
        Check(await Finish(install.RetireAsync()), "Retire the original installation.");
        await CheckHandshake(false);
    }
}
