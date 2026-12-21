using System.Reflection;
using System.Runtime.CompilerServices;
using System.Runtime.Loader;

namespace StarBridge.HostRuntime.Updates;

/// <summary>Loader/JIT readiness only. Never construct product composition, stores,
/// network clients, window runtimes or account services in this process.</summary>
public static class UpdateRuntimeProbe
{
    public static int Run()
    {
        try
        {
            var pending = new Queue<Assembly>();
            pending.Enqueue(Assembly.GetEntryAssembly() ?? throw new InvalidDataException());
            var seen = new HashSet<string>(StringComparer.Ordinal);
            while (pending.TryDequeue(out var assembly))
            {
                if (!seen.Add(assembly.FullName!)) continue;
                _ = assembly.GetTypes(); // Resolve the installed runtime closure without invoking constructors.
                foreach (var reference in assembly.GetReferencedAssemblies())
                    if (reference.Name?.StartsWith("StarBridge.", StringComparison.Ordinal) == true)
                        pending.Enqueue(AssemblyLoadContext.Default.LoadFromAssemblyName(reference));
            }
            RuntimeHelpers.PrepareMethod(typeof(UpdateRuntimeProbe).GetMethod(nameof(HostReady), BindingFlags.NonPublic | BindingFlags.Static)!.MethodHandle);
            return HostReady();
        }
        catch { return 8; }
    }

    private static int HostReady() => 0;
}
