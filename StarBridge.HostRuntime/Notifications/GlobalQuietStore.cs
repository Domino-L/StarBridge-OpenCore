using System.Text.Json;

namespace StarBridge.HostRuntime.Notifications;

public sealed class GlobalQuietStore(string dataRoot)
{
    private static readonly object Gate = new();
    internal static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web)
    {
        PropertyNameCaseInsensitive = false,
        NumberHandling = System.Text.Json.Serialization.JsonNumberHandling.Strict
    };

    // This is the sole device-scoped location. Account scoping belongs here if it is introduced.
    private readonly string _path = Path.GetFullPath(Path.Combine(dataRoot, "notification-dnd.v1.json"));

    public GlobalQuietState Read()
    {
        lock (Gate)
            return ReadCore();
    }

    public GlobalQuietState? Save(GlobalQuietState state, long expectedRevision) =>
        Update(expectedRevision, _ => state);

    internal GlobalQuietState? Update(long? expectedRevision, Func<GlobalQuietState, GlobalQuietState> update,
        DateTimeOffset? nowUtc = null)
    {
        lock (Gate)
        {
            var previous = ReadCore();
            if (expectedRevision is { } expected && expected != previous.Revision)
                return null;

            var state = update(previous) with { Revision = checked(previous.Revision + 1) };
            if (!state.IsValid)
                throw new ArgumentException("Invalid global quiet state.");
            var saveTime = nowUtc ?? DateTimeOffset.UtcNow;
            state = (state with
            {
                SkippedOccurrences = state.SkippedOccurrences.Where(occurrence => occurrence.EndUtc >= saveTime).ToArray()
            }).Freeze();

            Directory.CreateDirectory(Path.GetDirectoryName(_path)!);
            var temp = _path + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try
            {
                using (var stream = new FileStream(temp, FileMode.CreateNew, FileAccess.Write))
                {
                    JsonSerializer.Serialize(stream, state, Json);
                    stream.Flush(flushToDisk: true);
                }
                File.Move(temp, _path, overwrite: true);
            }
            finally
            {
                if (File.Exists(temp))
                    File.Delete(temp);
            }
            return state;
        }
    }

    private GlobalQuietState ReadCore()
    {
        try
        {
            using var stream = File.OpenRead(_path);
            var state = JsonSerializer.Deserialize<GlobalQuietState>(stream, Json);
            return state?.IsValid == true ? state.Freeze() : GlobalQuietState.Default;
        }
        catch (Exception error) when (error is FileNotFoundException or DirectoryNotFoundException or JsonException)
        {
            return GlobalQuietState.Default;
        }
    }
}
