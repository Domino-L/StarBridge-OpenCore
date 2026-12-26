using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Serialization;
using StarBridge.NativeBridge;
using StarBridge.Core.Achievements;

namespace StarBridge.HostRuntime.Achievements;

// One atomic account record owns active runs, terminal deduplication and the outbox.
// Completion and enqueue cannot be separated by a Host crash. No raw lines or names are saved.
internal sealed class ContractAchievementStore(string root)
{
    private readonly Support.UnchangedFileCache<State> _cache = new();
    private readonly string _directory = Path.Combine(Path.GetFullPath(root), "achievements-contract-v1");
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web) {
        UnmappedMemberHandling = JsonUnmappedMemberHandling.Disallow, PropertyNameCaseInsensitive = false, MaxDepth = 16 };
    internal sealed record Objective(string Id, DateTimeOffset At, bool Created, bool Travel, DateTimeOffset? CompletedAt, string? Text = null);
    internal sealed record Run(string MissionId, string HandleHash, Guid ReadingPeriod, bool Shared = false,
        bool Historical = false, DateTimeOffset? AcceptedAt = null, bool Owner = false, bool Gap = false,
        string? Contract = null, string? DefinitionId = null, int Deaths = 0, DateTimeOffset? LastDeathAt = null,
        bool Dead = false, Objective[]? Objectives = null, DateTimeOffset? ArrivedAt = null, bool TravelClosed = false,
        string? Outcome = null, DateTimeOffset? EndedAt = null, ContractObservation? Pending = null, bool Confirmed = false,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] DateTimeOffset? HyperionArrival = null,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] bool OrisonCandidate = false,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] SiegeEvidence? Siege = null,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? WaitingFor = null,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] bool BusinessRejected = false);

    // Unclassified accepts can become sieges. Keep replay facts separate from the
    // ordinary live-only acceptance, ownership, death and objective gates.
    internal sealed record SiegeEvidence(Guid Period, DateTimeOffset FirstAt, DateTimeOffset LastAt,
        DateTimeOffset? Start = null, DateTimeOffset? DeathAt = null, int Deaths = 0, bool Dead = false,
        bool Downed = false, DateTimeOffset? DisconnectedAt = null, bool LostDeathless = false,
        bool Incomplete = false, DateTimeOffset? AbandonedAt = null, bool Away = false,
        bool PhaseComplete = false, DateTimeOffset? LocalEnd = null, bool ReplayPhase = false,
        DateTimeOffset? OrdinaryAccept = null, bool OrdinaryOwner = false);
    internal sealed record State(Run[] Runs)
    {
        internal static State Empty => new([]);
        // Reconcile old v1 records and evidence removed by conflict resolution.
        // Omitted defaults keep the original integrity digest valid on read.
        internal State WithDependencies()
        {
            var stages = Runs.Where(r => r.Pending != null && !r.BusinessRejected)
                .Select(r => ContractAchievementPolicy.GauntletAward(r.Pending!.Contract))
                .OfType<string>().ToHashSet(StringComparer.Ordinal);
            Run[]? updated = null;
            for (var i = 0; i < Runs.Length; i++)
            {
                var run = Runs[i];
                var stage = ContractAchievementPolicy.GauntletAward(run.Pending?.Contract);
                var required = stage != null && AchievementPrerequisitePolicy.Rules.TryGetValue(stage, out var rule)
                    ? rule.Prerequisites.FirstOrDefault(stages.Contains) : null;
                var rejected = stage != null && run.BusinessRejected;
                if (required != run.WaitingFor || rejected != run.BusinessRejected)
                    (updated ??= Runs.ToArray())[i] = run with { WaitingFor = required, BusinessRejected = rejected };
            }
            return updated == null ? this : new(updated);
        }
        internal void Validate()
        {
            if (Runs is null || Runs.Length > 8192 || Runs.Any(r => r is null) || Runs.Select(r => r.MissionId).Distinct().Count() != Runs.Length ||
                Runs.Any(r => !Guid.TryParseExact(r.MissionId, "D", out var id) || id == Guid.Empty ||
                    r.HandleHash is not { Length: 64 } || r.Deaths is < 0 or > 10000 || r.Siege?.Deaths is < 0 or > 10000 ||
                    r.Objectives?.Length > 256 ||
                    r.Objectives is { } goals && (goals.Any(o => o is null || o.Id is null || o.Id.Length > 64 || o.Text?.Length > 160) ||
                        goals.Select(o => o.Id).Distinct().Count() != goals.Length) ||
                    r.Pending is { } p && (!p.IsValid || p.MissionId != r.MissionId || p.HandleHash != r.HandleHash || r.Confirmed)))
                throw new InvalidDataException("Invalid contract journal.");
        }
    }
    private sealed record Saved(int SchemaVersion, string Owner, State State, string Integrity);
    internal Lease Open(BridgeAccountContext owner)
    {
        if (!owner.IsComplete || new[] { owner.Environment, owner.Authority, owner.Subject }.Any(s => s.Length > 2048 || s.Any(char.IsControl)))
            throw new InvalidDataException();
        CheckTree(_directory); Directory.CreateDirectory(_directory);
        var hash = OwnerHash(owner);
        var path = Path.Combine(_directory, hash + ".json");
        CheckTree(path + ".lock");
        return new(path, hash, new FileStream(path + ".lock", FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None), _cache);
    }
    internal sealed class Lease(string path, string owner, FileStream gate, Support.UnchangedFileCache<State> cache) : IDisposable
    {
        internal State Read()
        {
            CheckTree(path);
            if (!File.Exists(path)) return State.Empty;
            return cache.Read(path, ReadContent, value => new(value.Runs.Select(r =>
                r with { Objectives = r.Objectives?.ToArray() }).ToArray()));
        }
        private State ReadContent()
        {
            using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete);
            if (stream.Length is <= 0 or > 16777216) throw new InvalidDataException();
            var bytes = new byte[(int)stream.Length]; stream.ReadExactly(bytes);
            using var doc = JsonDocument.Parse(bytes); Profiles.LocalPersonalProfileStore.RejectDuplicates(doc.RootElement);
            var saved = JsonSerializer.Deserialize<Saved>(bytes, Json);
            if (saved is null || saved.SchemaVersion != 1 || saved.Owner != owner || saved.State is null ||
                saved.Integrity != Integrity(owner, saved.State)) throw new InvalidDataException("Invalid contract journal integrity.");
            saved.State.Validate(); return saved.State;
        }
        internal void Save(State state, Func<bool> current)
        {
            state.Validate(); state = state.WithDependencies(); _ = Read();
            if (!current()) throw new OperationCanceledException();
            var temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try
            {
                var bytes = JsonSerializer.SerializeToUtf8Bytes(new Saved(1, owner, state, Integrity(owner, state)), Json);
                if (bytes.Length > 16777216) throw new InvalidDataException("Contract journal limit.");
                using (var stream = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None, 4096, FileOptions.WriteThrough))
                { stream.Write(bytes); stream.Flush(true); }
                CheckTree(path);
                if (!current() || !StoreFileCommit.Replace(temp, path, current, "Contract commit timed out.")) throw new OperationCanceledException();
            }
            finally { if (File.Exists(temp)) File.Delete(temp); }
        }
        public void Dispose() => gate.Dispose();
    }
    private static string Hash(byte[] value) => Convert.ToHexString(SHA256.HashData(value));
    private static string Integrity(string owner, State state) => Hash(JsonSerializer.SerializeToUtf8Bytes(new { schemaVersion = 1, owner, state }, Json));
    internal string HeldDirectory => Path.Combine(Path.GetDirectoryName(_directory)!, "achievements-contract-held-v1");
    internal static string OwnerHash(BridgeAccountContext owner) =>
        Hash(JsonSerializer.SerializeToUtf8Bytes(new[] { owner.Environment, owner.Authority, owner.Subject }));
    internal static void CheckTree(string path)
    {
        for (var part = path; part is not null; part = Path.GetDirectoryName(part))
        {
            try { if (File.GetAttributes(part).HasFlag(FileAttributes.ReparsePoint)) throw new IOException("Linked contract journal path."); }
            catch (FileNotFoundException) { } catch (DirectoryNotFoundException) { }
        }
    }
}
