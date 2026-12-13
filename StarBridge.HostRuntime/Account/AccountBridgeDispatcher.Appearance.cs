using System.Text.Json;
using StarBridge.NativeBridge;
using static StarBridge.HostRuntime.AccountBridgeRuntime;

namespace StarBridge.HostRuntime.Account;

internal sealed record AppearanceEquipment(string? ItemId, string RequestId);

internal sealed record AppearanceRequest(AppearanceEquipment? Equipment = null)
{
    internal const string ChatBubble = "chat_bubble";
    internal bool IsWrite => Equipment is not null;
    internal string Scope => IsWrite ? "profile.write" : "profile.read";
    internal string RelativePath => "app-api/starbridge/v1/appearance/equipped" + (IsWrite ? "/" + ChatBubble : "");
}

internal sealed partial class AccountBridgeDispatcher
{
    private async Task<BridgeEnvelope> DispatchAppearanceAsync(BridgeEnvelope request, CancellationToken token)
    {
        if (_host is not ScmAccountBridgeHost scm)
            throw new AccountBridgeHostException(BridgeErrorCodes.CapabilityUnavailable);
        var context = RequireCurrentContext(request);
        if (request.Name == AppearanceReadChatBubbles)
            return BridgeEnvelope.Response(request, await scm.ReadOthersChatBubblesAsync(context,
                request.SessionGeneration, ParseChatBubbleRefs(request.Payload), token).ConfigureAwait(false));
        var call = ParseAppearanceRequest(request.Name, request.Payload);
        var result = await scm.SendAppearanceAsync(context, request.SessionGeneration, call, token).ConfigureAwait(false);
        if (call.IsWrite && result.TryGetProperty("slot", out _))
            PublishDomainEvent(AppearanceChangedEvent, request.SessionGeneration, result);
        return BridgeEnvelope.Response(request, result);
    }

    // {schemaVersion:1, refs:[1..50 distinct opaque refs, each <= 64 chars]}.
    private static IReadOnlyList<string> ParseChatBubbleRefs(JsonElement payload)
    {
        var fields = payload.EnumerateObject().Select(field => field.Name).ToArray();
        if (fields.Distinct(StringComparer.Ordinal).Count() != fields.Length ||
            fields.Any(field => field is not ("schemaVersion" or "refs")) ||
            !payload.TryGetProperty("refs", out var refs) || refs.ValueKind != JsonValueKind.Array ||
            refs.GetArrayLength() is < 1 or > OthersChatBubbles.MaxRefs)
            throw new AccountBridgeHostException("appearance.invalid");
        var values = refs.EnumerateArray().Select(item => item.ValueKind == JsonValueKind.String ? item.GetString() : null)
            .ToArray();
        if (values.Any(value => value is not { Length: > 0 and <= OthersChatBubbles.MaxRefLength }) ||
            values.Distinct(StringComparer.Ordinal).Count() != values.Length)
            throw new AccountBridgeHostException("appearance.invalid");
        return values!;
    }

    private static AppearanceRequest ParseAppearanceRequest(string name, JsonElement payload)
    {
        var isWrite = name == AppearanceEquip;
        var fields = payload.EnumerateObject().Select(field => field.Name).ToArray();
        if (fields.Distinct(StringComparer.Ordinal).Count() != fields.Length ||
            fields.Any(field => field != "schemaVersion" && !(isWrite && field is "slot" or "itemId" or "requestId")))
            throw new AccountBridgeHostException("appearance.invalid");

        if (!isWrite) return new();

        if (!payload.TryGetProperty("slot", out var slot) || slot.ValueKind != JsonValueKind.String ||
            slot.GetString() != AppearanceRequest.ChatBubble ||
            !payload.TryGetProperty("itemId", out var item) || item.ValueKind is not (JsonValueKind.String or JsonValueKind.Null) ||
            !payload.TryGetProperty("requestId", out var requestId) || requestId.ValueKind != JsonValueKind.String ||
            requestId.GetString() is not { Length: > 0 and <= 36 } id || string.IsNullOrWhiteSpace(id))
            throw new AccountBridgeHostException("appearance.invalid");

        var itemId = item.GetString();
        if (itemId is not null &&
            (itemId.Length is <= 7 or > 100 || !itemId.StartsWith("bubble.", StringComparison.Ordinal)))
            throw new AccountBridgeHostException("appearance.invalid");
        return new(new AppearanceEquipment(itemId, id));
    }
}
