using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Presence;
using StarBridge.NativeBridge;

internal static class InGameEvidenceTests
{
    internal static readonly (string Name, Func<Task> Test)[] Cases =
    [
        ("In-game evidence: yesterday's readable log", () => WithLog(async f =>
        {
            f.Write("previous session", -86400);
            await f.Expect("notRunning");
            if (f.Reader.Read().State != "running" || f.Reader.ReadCurrentState() != "running")
                throw new InvalidOperationException("Non-display process consumers changed.");
        })),
        ("In-game evidence: first sample with current bytes", () => WithLog(async f =>
        {
            f.Write("loading", 1);
            await f.Expect("running");
        })),
        ("In-game evidence: empty until the next poll", () => WithLog(async f =>
        {
            f.Write("", 1);
            await f.Expect("notRunning");
            f.Write("loading", 4);
            await f.Expect("running");
        })),
        ("In-game evidence: confirmed exit", () => WithLog(async f =>
        {
            f.Write("loading", 1);
            await f.Expect("running");
            f.Process = new("notRunning");
            await f.Expect("notRunning");
        })),
        ("In-game evidence: launcher leaves a minutes-old log untouched", () => WithLog(async f =>
        {
            f.Write("old", -300);
            for (var i = 0; i < 96; i++) await f.Expect("notRunning");
        })),
        ("In-game evidence: delayed timestamp and rapid restart", () => WithLog(async f =>
        {
            f.Write("old", -1);
            await f.Expect("notRunning");
            f.Write("old plus current bytes", -1);
            await f.Expect("running");
            await f.Expect("running");
            f.Process = f.Process with { SessionId = "second", StartedAt = Start.AddSeconds(15) };
            f.Write("longer previous session contents", 14);
            await f.Expect("notRunning");
        }))
    ];

    private static readonly DateTimeOffset Start = new(2026, 10, 18, 3, 0, 0, TimeSpan.Zero);

    private static async Task WithLog(Func<Fixture, Task> run)
    {
        var root = Directory.CreateTempSubdirectory("cx0819-");
        try
        {
            using var fixture = new Fixture(root.CreateSubdirectory("LIVE").FullName);
            await run(fixture);
        }
        finally { root.Delete(recursive: true); }
    }

    private sealed class Fixture : TimeProvider, IDisposable
    {
        private readonly string _path;
        private readonly HostBridgeDispatcher _host;
        private int _sample;
        internal GameProcessSession Process;
        internal readonly LocalGamePresenceReader Reader;

        internal Fixture(string directory)
        {
            _path = Path.Combine(directory, "Game.log");
            Process = new("running", _path, Start, "first");
            Reader = new LocalGamePresenceReader(() => Process, this);
            _host = new HostBridgeDispatcher("local-test", () => 4,
                ["host.lifecycle", "host.gamePresence"], Reader);
        }

        public override DateTimeOffset GetUtcNow() => Start.AddSeconds(1 + 5 * _sample);

        internal void Write(string text, int seconds)
        {
            File.WriteAllText(_path, text);
            File.SetLastWriteTimeUtc(_path, Start.AddSeconds(seconds).UtcDateTime);
        }

        internal async Task Expect(string expected)
        {
            var result = await _host.DispatchAsync(BridgeEnvelope.Request(
                "host.getGamePresence", $"sample-{_sample}", 4));
            var payload = result.Response.Payload;
            var state = payload.GetProperty("state").GetString();
            if (state != expected || result.Events.Count != 0 ||
                (state != "running" && payload.TryGetProperty("version", out var version) &&
                 version.ValueKind != global::System.Text.Json.JsonValueKind.Null))
                throw new InvalidOperationException($"Sample {_sample}: expected {expected}, got {state}.");
            _sample++;
        }

        public void Dispose() => _host.Dispose();
    }
}
