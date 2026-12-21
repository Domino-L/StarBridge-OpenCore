using System.Text.Json;
using StarBridge.HostRuntime.Lifecycle;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Catalog;

public sealed class CatalogBridgeDispatcher(
    Uri apiBase, DeviceNetworkAdmission network, Func<long> generation,
    HttpMessageHandler? handler = null, TimeProvider? time = null,
    Action<Uri>? openWebsite = null, Func<bool>? offline = null, Func<Uri?>? domesticBase = null) : IBridgeRequestDispatcher
{
    private readonly ScmCatalogReader _reader = new(apiBase, handler, time, domesticBase: domesticBase);
    public static IReadOnlyList<string> Capabilities { get; } = ["catalog.read", "catalog.openScm"];
    public event Action<BridgeEnvelope>? EventReady { add { } remove { } }
    internal static bool Handles(string name) => ScmCatalogReader.Operations.Contains(name) || name == "catalog.openScm";

    public async ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken cancellationToken = default)
    {
        BridgeDispatchBatch Error(string code) => new(BridgeEnvelope.ErrorResponse(request,
            new(code, "Catalogue read unavailable.", true)), []);
        try
        {
            BridgeEnvelopeValidator.ValidateWireShape(request);
            BridgeEnvelopeValidator.RequireCurrentVersion(request);
            var current = generation();
            if (!Handles(request.Name) || request.MessageType != BridgeMessageTypes.Request || request.AccountContext is not null)
                return Error("catalog.invalid_request");
            if (current < 0 || request.SessionGeneration != current)
                return Error("catalog.context_changed");
            var input = request.Payload;
            if (input.ValueKind != JsonValueKind.Object ||
                CatalogProjection.At(input, "schemaVersion") is not { ValueKind: JsonValueKind.Number } version ||
                !version.TryGetInt32(out var schema) || schema != 1)
                return Error("catalog.invalid_request");
            using var work = network.Enter(cancellationToken);
            if (work is null) return Error(offline?.Invoke() == true ? "catalog.offline" : "catalog.unavailable");
            work.RequireCurrent();
            object result;
            if (request.Name == "catalog.openScm")
            {
                (openWebsite ?? Support.HelpSupportBridgeDispatcher.OpenBrowser)(CatalogWebsite(input));
                result = new { schemaVersion = 1, opened = true };
            }
            else
                result = await _reader.ReadAsync(request.Name, input, work.Token).ConfigureAwait(false);
            work.RequireCurrent();
            return current == generation()
                ? new(BridgeEnvelope.Response(request, result), []) : Error("catalog.context_changed");
        }
        catch (CatalogReadException error) { return Error(error.Code); }
        catch (OperationCanceledException) { return new(BridgeEnvelope.CancelledResponse(request), []); }
        catch (Exception error) when (error is ArgumentException or JsonException or InvalidOperationException or
            FormatException or OverflowException or BridgeProtocolException or System.ComponentModel.Win32Exception)
        { return Error("catalog.unavailable"); }
    }

    public void Dispose() => _reader.Dispose();

    internal static Uri CatalogWebsite(JsonElement input)
    {
        if (input.GetRawText().Length > 4096 || input.EnumerateObject().Any(p => p.Name is not ("schemaVersion" or "kind" or "id" or "title")) ||
            input.EnumerateObject().Select(p => p.Name).Distinct().Count() != input.EnumerateObject().Count()) throw new ArgumentException();
        var kind = CatalogProjection.At(input, "kind").GetString();
        string path;
        if (kind == "blueprints")
        {
            var id = CatalogProjection.At(input, "id").GetInt64();
            if (id <= 0) throw new ArgumentException();
            path = "search/blueprint?blueprintId=" + id.ToString(System.Globalization.CultureInfo.InvariantCulture);
        }
        else if (kind == "missions")
        {
            var title = CatalogProjection.At(input, "title").GetString();
            if (string.IsNullOrWhiteSpace(title) || title.Length > 1000 || title.Any(char.IsControl)) throw new ArgumentException();
            path = "search/missions?keyword=" + Uri.EscapeDataString(title);
        }
        else throw new ArgumentException();
        return new(Support.HelpSupportBridgeDispatcher.ScmWebsiteRoot, path);
    }
}
