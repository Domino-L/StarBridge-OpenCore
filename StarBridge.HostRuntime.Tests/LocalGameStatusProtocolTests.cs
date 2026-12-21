using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Onboarding;
using StarBridge.NativeBridge;

internal static class LocalGameStatusProtocolTests
{
    internal static async Task IdentityConfirmation()
    {
        // All account transport stays inside the existing synthetic fixture.
        using var f = new FirstUseOnlineReturnTests.Fixture();
        await f.Prepare();
        var store = new LocalFirstUseStore(f.Local.Root);
        var before = store.Read();
        var source = before.Sources.Single();
        store.InvalidateSourceIdentity(before.Revision, Id(), source.SourceKey, () => true);
        await using var native = new NativeAccountRuntimeBinding(f.Local.Runtime);

        async Task Check(bool confirmed, bool enabled, string? expectedBlocked = null)
        {
            var reply = (await native.DispatchAsync(BridgeEnvelope.Request(
                "gameLog.read", Id(), f.Mode.ControlGeneration, new { schemaVersion = 1 }))).Response;
            Require(reply.Status == "ok" && reply.AccountContext is null,
                "Local gameLog.read remains available without account context.");
            Require(reply.Payload.GetProperty("localIdentityConfirmed").GetBoolean() == confirmed &&
                reply.Payload.GetProperty("enabled").GetBoolean() == enabled,
                "The local response distinguishes source selection from identity confirmation.");
            Require(!reply.Payload.TryGetProperty("path", out _) &&
                reply.Payload.GetProperty("verifiedChannels").GetArrayLength() == 0,
                "Local status does not invent an account path or verified channel.");
            // Null members are omitted on the wire; absence means no blocked reason.
            var present = reply.Payload.TryGetProperty("localIdentityBlocked", out var blocked);
            if (!present) { Require(expectedBlocked is null, "A blocked reason is present on the wire."); return; }
            Require(blocked.ValueKind == System.Text.Json.JsonValueKind.Null ? expectedBlocked is null :
                blocked.GetString() == expectedBlocked, "The local protocol preserves the sampler's safe blocked reason.");
            Require(blocked.ValueKind == System.Text.Json.JsonValueKind.Null ||
                blocked.ValueKind == System.Text.Json.JsonValueKind.String && blocked.GetString() is ("handleChanged" or "confirmRequired"),
                "The blocked identity protocol contains only a known reason code, never identity or source details.");
        }

        await Check(false, true);
        // Seed only the sampler's reason state; no fabricated file evidence or identity.
        var game = f.Local.Runtime.FirstUseGame!;
        const System.Reflection.BindingFlags hidden = System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic;
        typeof(LocalGameLogRuntime).GetField("_autoSourceKey", hidden)!.SetValue(game, source.SourceKey);
        typeof(LocalGameLogRuntime).GetField("_identityBlocked", hidden)!.SetValue(game, "handleChanged");
        await Check(false, true, "handleChanged");
        typeof(LocalGameLogRuntime).GetField("_identityBlocked", hidden)!.SetValue(game, "confirmRequired");
        await Check(false, true, "confirmRequired");
        before = store.Read();
        store.ConfirmIdentity(before.Revision, Id(), new(source.SourceKey, Id(),
            "Pilot-Example", DateTimeOffset.UtcNow, "history", true, false), () => true);
        await Check(true, true);
        before = store.Read();
        store.DeferLog(before.Revision, Id(), () => true);
        await Check(false, false);
    }

    private static string Id() => Guid.NewGuid().ToString("N");
    private static void Require(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }
}
