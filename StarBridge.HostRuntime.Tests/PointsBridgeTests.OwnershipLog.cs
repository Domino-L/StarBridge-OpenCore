using System.Diagnostics;
using System.Net;
using StarBridge.HostRuntime;
using StarBridge.NativeBridge;
using static StarBridge.HostRuntime.AccountBridgeRuntime;

internal static partial class AccountSessionRestoreTests
{
    internal static partial class PointsBridgeTests
    {
        private const string LogNightshade = "visor.nightshade-v2";
        private const string TwoOwned = """
            {"schemaVersion":1,"items":[
              {"quantity":1,"itemId":"visor.verdict-v2","source":"redeem","acquiredAtUtc":"2026-01-01T00:00:00Z"},
              {"quantity":1,"itemId":"visor.nightshade-v2","source":"redeem","acquiredAtUtc":"2026-01-01T00:00:00Z"}]}
            """;
        private const string LedgerLog = "Points ownership read: source=ledger cache=miss result=";
        private const string OverlayLog = "Points ownership read: source=overlay cache=hit result=";

        internal static (string Name, Func<Task> Run)[] OwnershipLogCases =>
            [
                ("ledger and privacy", LedgerOwnershipLog),
                ("overlay transitions", OverlayOwnershipLog),
                ("unbound", UnboundOwnershipLog),
                ("throwing listener", ThrowingOwnershipLog)
            ];

        internal static async Task<int> RunOwnershipLogTests()
        {
            var cases = OwnershipLogCases;
            var failures = 0;
            foreach (var test in cases)
            {
                try { await test.Run(); Console.WriteLine("PASS points ownership log " + test.Name); }
                catch (Exception error)
                {
                    failures++;
                    Console.WriteLine($"FAIL points ownership log {test.Name} ({error.GetType().Name})");
                }
            }
            Console.WriteLine($"Points ownership log Host groups: {cases.Length - failures} passed, {failures} failed");
            return failures == 0 ? 0 : 1;
        }

        private sealed class OwnershipCapture : IDisposable
        {
            private readonly StringWriter _output = new();
            private readonly TextWriterTraceListener _listener;

            internal OwnershipCapture()
            {
                _listener = new TextWriterTraceListener(_output);
                Trace.Listeners.Add(_listener);
            }

            internal void Expect(params string[] expected)
            {
                _listener.Flush();
                var log = _output.ToString();
                foreach (var value in new[] { "subject-1", "fixture-access", "Fixture", Item, LogNightshade })
                    AssertEqual(false, log.Contains(value, StringComparison.Ordinal), "private value in trace");
                const string prefix = "Points ownership read:";
                var messages = log.Split('\n').Where(line => line.Contains(prefix))
                    .Select(line => line[line.IndexOf(prefix, StringComparison.Ordinal)..].TrimEnd());
                AssertEqual(true, messages.SequenceEqual(expected), "ownership log lines and order");
                _output.GetStringBuilder().Clear();
            }

            public void Dispose()
            {
                Trace.Listeners.Remove(_listener);
                _listener.Dispose();
                _output.Dispose();
            }
        }

        private static async Task LedgerOwnershipLog()
        {
            var body = TwoOwned;
            using var handler = new ScriptedHandler(_ => JsonResponse(HttpStatusCode.OK, body));
            using var host = CreateHost(handler, ["profile.read"]);
            using var runtime = new AccountBridgeRuntime(host);
            using var capture = new OwnershipCapture();
            Demand(runtime); // CreateHost answers the first owned request with 404.
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);
            capture.Expect(LedgerLog + "notLive nightshade=no bound=yes");
            await Send(runtime, host, PointsReadOwned);
            capture.Expect(LedgerLog + "2 items nightshade=yes bound=yes");
            body = """{"schemaVersion":1,"items":[]}""";
            await Send(runtime, host, PointsReadOwned);
            await Send(runtime, host, PointsReadOwned);
            capture.Expect(LedgerLog + "empty nightshade=no bound=yes", LedgerLog + "empty nightshade=no bound=yes");
        }

        private static async Task OverlayOwnershipLog()
        {
            var body = Owned;
            using var handler = new ScriptedHandler(_ => JsonResponse(HttpStatusCode.OK, body));
            using var host = CreateHost(handler, ["profile.read"]);
            using var runtime = new AccountBridgeRuntime(host);
            await using var binding = new NativeAccountRuntimeBinding(runtime);
            Demand(runtime);
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);
            using var capture = new OwnershipCapture();
            IReadOnlySet<string>? Read() => binding.CaptureOverlayScope().ReadPointsOwnership();
            AssertEqual(true, Read() is null, "unknown ownership");
            capture.Expect(OverlayLog + "notRead nightshade=no bound=yes");
            await Send(runtime, host, PointsReadOwned);
            for (var i = 0; i < 100; i++)
                AssertEqual(true, Read()?.SetEquals([Item]) == true, "stable ownership");
            capture.Expect(LedgerLog + "1 items nightshade=no bound=yes", OverlayLog + "1 items nightshade=no bound=yes");
            body = Owned.Replace(Item, LogNightshade);
            await Send(runtime, host, PointsReadOwned);
            for (var i = 0; i < 100; i++)
                AssertEqual(true, Read()?.SetEquals([LogNightshade]) == true, "same count, different nightshade");
            capture.Expect(LedgerLog + "1 items nightshade=yes bound=yes", OverlayLog + "1 items nightshade=yes bound=yes");
            body = """{"schemaVersion":1,"items":[]}""";
            await Send(runtime, host, PointsReadOwned);
            AssertEqual(0, Read()?.Count, "empty ownership");
            capture.Expect(LedgerLog + "empty nightshade=no bound=yes", OverlayLog + "empty nightshade=no bound=yes");
        }

        private static async Task UnboundOwnershipLog()
        {
            using var handler = new ScriptedHandler(_ => throw new InvalidOperationException());
            using var host = CreateHost(handler, null);
            using var runtime = new AccountBridgeRuntime(host);
            using var capture = new OwnershipCapture();
            for (var i = 0; i < 2; i++)
            {
                await using var binding = new NativeAccountRuntimeBinding(runtime);
                for (var j = 0; j < 100; j++)
                    AssertEqual(true, binding.CaptureOverlayScope().ReadPointsOwnership() is null, "unbound ownership");
                capture.Expect(OverlayLog + "unbound nightshade=no bound=no");
            }
        }

        private sealed class BrokenOwnershipListener : TraceListener
        {
            internal int Calls;
            public override void Write(string? message) { Calls++; throw new IOException(); }
            public override void WriteLine(string? message) => Write(message);
        }

        private static async Task ThrowingOwnershipLog()
        {
            using var handler = new ScriptedHandler(_ => JsonResponse(HttpStatusCode.OK, TwoOwned));
            using var host = CreateHost(handler, ["profile.read"]);
            using var runtime = new AccountBridgeRuntime(host);
            await using var binding = new NativeAccountRuntimeBinding(runtime);
            Demand(runtime);
            await runtime.PointsOwnershipRefresh.WaitAsync(OwnedTimeout);
            using var listener = new BrokenOwnershipListener();
            Trace.Listeners.Add(listener);
            try
            {
                AssertEqual(BridgeResponseStatuses.Ok, (await Send(runtime, host, PointsReadOwned)).Response.Status,
                    "ledger response despite listener failure");
                AssertEqual(1, listener.Calls, "ledger listener invoked");
                var items = binding.CaptureOverlayScope().ReadPointsOwnership();
                AssertEqual(true, items?.SetEquals([Item, LogNightshade]) == true, "overlay despite listener failure");
                AssertEqual(2, listener.Calls, "overlay listener invoked");
            }
            finally { Trace.Listeners.Remove(listener); }
        }
    }
}
