using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;

namespace StarBridge.OverlayRuntime.Windows.Music;

public readonly record struct OverlayAudioRequest(OverlayMusicAudioSource Source, string? SourceAppUserModelId = null);
public delegate void OverlayAudioSamples(ReadOnlySpan<float> mono, ReadOnlySpan<float> interleavedStereo);

public interface IOverlayAudioSource
{
    bool IsRunning { get; }
    bool FailedDuringStartup { get; }
    int? ResolveProcessId(OverlayAudioRequest request);
    bool TryStart(OverlayAudioRequest request, OverlayAudioSamples receive, int? processId = null,
        bool waitForFirstPacket = false);
    Task<bool> TryStartCandidateAsync(OverlayAudioRequest request, OverlayAudioSamples receive, int processId);
    void Stop();
}

public sealed class OverlayAudioLoopback : IOverlayAudioSource
{
    private static readonly TimeSpan StartupWindow = TimeSpan.FromSeconds(2);
    private const int CaptureRate = 48_000;
    private const uint Loopback = 0x00020000;
    private const uint EventCallback = 0x00040000;
    private const uint AutoConvertPcm = 0x80000000;
    private const uint Silent = 0x00000002;
    private const int IncludeTargetProcessTree = 0; // PROCESS_LOOPBACK_MODE_INCLUDE_TARGET_PROCESS_TREE
    private const string ProcessLoopbackDevice = @"VAD\Process_Loopback";
    private const string GameExecutable = "StarCitizen.exe";
    private readonly object lifecycleGate = new();
    private readonly Func<IAudioClient> activateDefaultEndpoint;
    private readonly Action? beforeClientStart;
    private CaptureAttempt? current;

    public OverlayAudioLoopback() : this(ActivateDefaultEndpoint) { }

    internal OverlayAudioLoopback(Func<IAudioClient> activateDefaultEndpoint, Action? beforeClientStart = null)
    {
        this.activateDefaultEndpoint = activateDefaultEndpoint;
        this.beforeClientStart = beforeClientStart;
    }

    public bool IsRunning => Volatile.Read(ref current)?.Thread.IsAlive == true;
    public bool FailedDuringStartup => Volatile.Read(ref current)?.EarlyFailure == true;

    public int? ResolveProcessId(OverlayAudioRequest request) =>
        StarBridge.HostRuntime.Overlay.OverlayAppAudioSupport.IsSupported ? FindProcess(request) : null;

    public bool TryStart(OverlayAudioRequest request, OverlayAudioSamples receive, int? processId = null,
        bool waitForFirstPacket = false) => TryStart(request, receive, processId, waitForFirstPacket, null);

    internal bool TryStart(OverlayAudioRequest request, OverlayAudioSamples receive, int? processId,
        bool waitForFirstPacket, Func<Action, bool>? startCapture, CancellationToken sessionToken = default)
    {
        if (request.Source != OverlayMusicAudioSource.AllSound)
        {
            processId ??= ResolveProcessId(request);
            if (processId is null)
                return false;
        }

        return TryStartCapture((started, packet, token) =>
            CaptureCore(request, receive, processId, started, packet, token, sessionToken), waitForFirstPacket, startCapture);
    }

    internal bool TryStartCapture(Action<Action, Action, CancellationToken> capture, bool waitForFirstPacket = false,
        Func<Action, bool>? startCapture = null)
    {
        if (waitForFirstPacket)
            return TryStartCaptureAsync(capture, startCapture).GetAwaiter().GetResult();

        var attempt = StartCapture(capture, startCapture);
        return attempt is not null && CompleteStartup(attempt, attempt.Started.Task.GetAwaiter().GetResult());
    }

    public Task<bool> TryStartCandidateAsync(OverlayAudioRequest request, OverlayAudioSamples receive, int processId) =>
        TryStartCandidateAsync(request, receive, processId, null);

    internal Task<bool> TryStartCandidateAsync(OverlayAudioRequest request, OverlayAudioSamples receive, int processId,
        Func<Action, bool>? startCapture, CancellationToken sessionToken = default) =>
        TryStartCaptureAsync((started, packet, token) =>
            CaptureCore(request, receive, processId, started, packet, token, sessionToken), startCapture);

    internal async Task<bool> TryStartCaptureAsync(Action<Action, Action, CancellationToken> capture,
        Func<Action, bool>? startCapture = null)
    {
        var attempt = StartCapture(capture, startCapture);
        if (attempt is null)
            return false;

        bool ready = await attempt.Started.Task.ConfigureAwait(false);
        if (ready)
        {
            try { ready = await attempt.FirstPacket.Task.WaitAsync(StartupWindow).ConfigureAwait(false); }
            catch (TimeoutException) { ready = false; }
        }
        return CompleteStartup(attempt, ready);
    }

    private CaptureAttempt? StartCapture(Action<Action, Action, CancellationToken> capture, Func<Action, bool>? startCapture)
    {
        while (true)
        {
            CaptureAttempt? previous;
            lock (lifecycleGate)
            {
                previous = current;
                if (previous?.Thread == Thread.CurrentThread)
                    return null;
                if (previous?.Thread.IsAlive != true)
                {
                    var attempt = new CaptureAttempt(capture, lifecycleGate);
                    try
                    {
                        attempt.Thread.SetApartmentState(ApartmentState.MTA);
                        if (startCapture is null) attempt.Thread.Start();
                        else if (!startCapture(attempt.Thread.Start))
                        {
                            attempt.Cancellation.Dispose();
                            return null;
                        }
                    }
                    catch (Exception)
                    {
                        attempt.Cancellation.Dispose();
                        return null;
                    }
                    Volatile.Write(ref current, attempt);
                    return attempt;
                }
                previous.SignalStop();
            }
            previous.Thread.Join();
        }
    }

    private bool CompleteStartup(CaptureAttempt attempt, bool ready)
    {
        if (!ready)
        {
            lock (lifecycleGate)
                attempt.SignalStop();
            attempt.Thread.Join();
        }
        return ready && !attempt.EarlyFailure && !attempt.StopRequested;
    }

    public void Stop()
    {
        CaptureAttempt? attempt;
        lock (lifecycleGate)
        {
            attempt = current;
            attempt?.SignalStop();
        }
        if (attempt is null || attempt.Thread == Thread.CurrentThread)
            return;

        attempt.Thread.Join();
        lock (lifecycleGate)
        {
            if (current == attempt)
                Volatile.Write(ref current, null);
        }
    }

    private sealed class CaptureAttempt
    {
        public Thread Thread { get; }
        public CancellationTokenSource Cancellation { get; } = new();
        public TaskCompletionSource<bool> Started { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public TaskCompletionSource<bool> FirstPacket { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public volatile bool EarlyFailure;
        public volatile bool StopRequested;
        private bool finished;

        public CaptureAttempt(Action<Action, Action, CancellationToken> capture, object lifecycleGate)
        {
            Thread = new Thread(() => Run(capture, lifecycleGate))
            {
                IsBackground = true,
                Name = "StarBridge music audio capture",
            };
        }

        // Called under lifecycleGate, which also protects cancellation disposal.
        public void SignalStop()
        {
            if (finished)
                return;
            StopRequested = true;
            Cancellation.Cancel();
        }

        private void Run(Action<Action, Action, CancellationToken> capture, object lifecycleGate)
        {
            long startedAt = 0;
            try
            {
                capture(() =>
                {
                    startedAt = Stopwatch.GetTimestamp();
                    Started.TrySetResult(true);
                }, () => FirstPacket.TrySetResult(true), Cancellation.Token);
            }
            catch (Exception)
            {
                EarlyFailure = !Cancellation.IsCancellationRequested && startedAt != 0 &&
                    Stopwatch.GetElapsedTime(startedAt) <= StartupWindow;
            }
            finally
            {
                lock (lifecycleGate)
                {
                    finished = true;
                    Cancellation.Dispose();
                }
                Started.TrySetResult(false);
                FirstPacket.TrySetResult(false);
            }
        }
    }

    private void CaptureCore(OverlayAudioRequest request, OverlayAudioSamples receive,
        int? target, Action started, Action packet, CancellationToken token, CancellationToken sessionToken)
    {
        IAudioClient? client = null;
        IAudioCaptureClient? capture = null;
        AutoResetEvent? ready = null;
        var startGate = new object();
        CancellationTokenRegistration sessionRegistration = default;
        bool invalidated = false;
        bool running = false;
        try
        {
            if (request.Source == OverlayMusicAudioSource.AllSound)
            {
                client = activateDefaultEndpoint();
            }
            else if (target is int processId)
            {
                client = ActivateProcess(processId, token);
            }
            if (client is null)
                return;

            var format = new WaveFormat
            {
                Tag = 1, Channels = 2, SamplesPerSecond = CaptureRate,
                BytesPerSecond = CaptureRate * 4, BlockAlign = 4, BitsPerSample = 16,
            };
            ready = new AutoResetEvent(false);
            Check(client.Initialize(0, Loopback | EventCallback | AutoConvertPcm, 0, 0, ref format, IntPtr.Zero));
            Check(client.SetEventHandle(ready.SafeWaitHandle.DangerousGetHandle()));
            var captureId = typeof(IAudioCaptureClient).GUID;
            Check(client.GetService(ref captureId, out object service));
            capture = (IAudioCaptureClient)service;
            IAudioClient initializedClient = client;
            sessionRegistration = sessionToken.Register(() =>
            {
                lock (startGate)
                {
                    invalidated = true;
                    if (running)
                    {
                        Check(initializedClient.Stop());
                        running = false;
                    }
                }
            });
            if (sessionToken.IsCancellationRequested || token.IsCancellationRequested)
                return;
            // The test seam pauses outside the lock so cancellation can finish before startup resumes.
            beforeClientStart?.Invoke();
            lock (startGate)
            {
                if (invalidated || sessionToken.IsCancellationRequested || token.IsCancellationRequested)
                    return;
                Check(client.Start());
                running = true;
            }
            started();
            ReadPackets(capture, receive, ready, token, request, target, packet);
        }
        finally
        {
            // Attempt every cleanup step even if an endpoint or COM release fails.
            try
            {
                lock (startGate)
                {
                    if (running && client!.Stop() >= 0)
                        running = false;
                }
            }
            finally
            {
                // Dispose outside the gate, before releasing the client used by the callback.
                sessionRegistration.Dispose();
                try { Release(capture); }
                finally
                {
                    try { Release(client); }
                    finally { ready?.Dispose(); }
                }
            }
        }
    }

    private static void ReadPackets(IAudioCaptureClient capture, OverlayAudioSamples receive,
        AutoResetEvent ready, CancellationToken token, OverlayAudioRequest request, int? target, Action? firstPacket)
    {
        var downsampler = new Downsampler(receive);
        short[] samples = Array.Empty<short>();
        long lastPacket = Stopwatch.GetTimestamp();
        long lastGameCheck = lastPacket;
        WaitHandle[] handles = [token.WaitHandle, ready];
        while (!token.IsCancellationRequested)
        {
            if (request.Source == OverlayMusicAudioSource.Game &&
                Stopwatch.GetElapsedTime(lastGameCheck) >= TimeSpan.FromSeconds(1))
            {
                if (FindProcess(request, target) != target)
                    return;
                lastGameCheck = Stopwatch.GetTimestamp();
            }
            Check(capture.GetNextPacketSize(out uint frames));
            while (frames != 0 && !token.IsCancellationRequested)
            {
                Check(capture.GetBuffer(out IntPtr data, out frames, out uint flags, out _, out _));
                try
                {
                    int sampleLength = checked((int)frames * 2);
                    if ((flags & Silent) == 0)
                    {
                        if (samples.Length < sampleLength)
                            samples = new short[sampleLength];
                        Marshal.Copy(data, samples, 0, sampleLength);
                        for (int i = 0; i < sampleLength; i += 2)
                            downsampler.Add(samples[i] / 32768f, samples[i + 1] / 32768f);
                    }
                    else
                    {
                        downsampler.AddSilence((int)frames);
                    }
                }
                finally
                {
                    Check(capture.ReleaseBuffer(frames));
                }
                if (frames != 0 && firstPacket is not null)
                {
                    firstPacket();
                    firstPacket = null;
                }
                lastPacket = Stopwatch.GetTimestamp();
                Check(capture.GetNextPacketSize(out frames));
            }
            // Some endpoints stop returning packets while idle. Advance meter decay and beat ages.
            if (Stopwatch.GetElapsedTime(lastPacket).TotalMilliseconds >= 40)
            {
                downsampler.AddSilence(CaptureRate / 25);
                lastPacket = Stopwatch.GetTimestamp();
            }
            WaitHandle.WaitAny(handles, 40);
        }
    }

    private static IAudioClient ActivateDefaultEndpoint()
    {
        var enumerator = (IDeviceEnumerator)new DeviceEnumerator();
        try
        {
            Check(enumerator.GetDefaultAudioEndpoint(0, 1, out var endpoint));
            try
            {
                var clientId = typeof(IAudioClient).GUID;
                Check(endpoint.Activate(ref clientId, 23, IntPtr.Zero, out var client));
                return (IAudioClient)client;
            }
            finally { Release(endpoint); }
        }
        finally { Release(enumerator); }
    }

    private static IAudioClient ActivateProcess(int processId, CancellationToken token)
    {
        var callback = new ActivationHandler();
        IntPtr storage = Marshal.AllocCoTaskMem(Marshal.SizeOf<ActivationParameters>());
        try
        {
            // AUDIOCLIENT_ACTIVATION_TYPE_PROCESS_LOOPBACK.
            var parameters = new ActivationParameters(1, processId, IncludeTargetProcessTree);
            Marshal.StructureToPtr(parameters, storage, false);
            var variant = new NativeVariant
            {
                Type = 65, Blob = new Blob { Size = Marshal.SizeOf<ActivationParameters>(), Data = storage },
            };
            var clientId = typeof(IAudioClient).GUID;
            Check(ActivateAudioInterfaceAsync(ProcessLoopbackDevice, ref clientId, ref variant,
                callback, out var operation));
            try
            {
                var result = callback.Result.Task.WaitAsync(TimeSpan.FromSeconds(2), token).GetAwaiter().GetResult();
                Check(result.HResult);
                if (result.Interface == IntPtr.Zero)
                    throw new COMException("WASAPI did not return an audio client.");
                try { return (IAudioClient)Marshal.GetObjectForIUnknown(result.Interface); }
                finally { Marshal.Release(result.Interface); }
            }
            catch (Exception ex) when (ex is TimeoutException or OperationCanceledException)
            {
                // Release a successful activation even if completion arrives after our timeout.
                if (!callback.Result.TrySetCanceled() && callback.Result.Task.IsCompletedSuccessfully &&
                    callback.Result.Task.Result.Interface != IntPtr.Zero)
                    Marshal.Release(callback.Result.Task.Result.Interface);
                throw;
            }
            finally { Release(operation); }
        }
        finally { Marshal.FreeCoTaskMem(storage); }
    }

    private static int? FindProcess(OverlayAudioRequest request, int? requiredPid = null)
    {
        string? executable = GameExecutable;
        if (request.Source == OverlayMusicAudioSource.MusicApps)
        {
            string? appId = request.SourceAppUserModelId;
            if (string.IsNullOrWhiteSpace(appId) || appId.Contains('!'))
                return null;
            executable = Path.GetFileName(appId);
            if (string.IsNullOrEmpty(executable))
                return null;
        }

        const uint snapshotProcesses = 2;
        IntPtr snapshot = CreateToolhelp32Snapshot(snapshotProcesses, 0);
        if (snapshot == new IntPtr(-1))
            return null;
        try
        {
            var matching = new List<(int Pid, int ParentPid)>();
            var entry = new ProcessEntry { Size = (uint)Marshal.SizeOf<ProcessEntry>(), Executable = string.Empty };
            for (bool found = Process32First(snapshot, ref entry); found; found = Process32Next(snapshot, ref entry))
            {
                if (requiredPid is int pid && entry.ProcessId != pid)
                    continue;
                if (request.Source == OverlayMusicAudioSource.MusicApps &&
                    string.Equals(entry.Executable, GameExecutable, StringComparison.OrdinalIgnoreCase))
                    continue;
                if (string.Equals(entry.Executable, executable, StringComparison.OrdinalIgnoreCase) ||
                    string.Equals(entry.Executable, executable + ".exe", StringComparison.OrdinalIgnoreCase))
                {
                    if (request.Source != OverlayMusicAudioSource.MusicApps)
                        return entry.ProcessId;
                    matching.Add((entry.ProcessId, entry.ParentProcessId));
                }
            }
            return SelectProcessTreeRoot(matching);
        }
        finally { CloseHandle(snapshot); }
    }

    internal static int? SelectProcessTreeRoot(IReadOnlyList<(int Pid, int ParentPid)> matching)
    {
        var matchingPids = new HashSet<int>();
        foreach (var entry in matching)
            matchingPids.Add(entry.Pid);
        foreach (var entry in matching)
            if (!matchingPids.Contains(entry.ParentPid))
                return entry.Pid;
        return null;
    }

    private static void Check(int result) => Marshal.ThrowExceptionForHR(result);

    private static void Release(object? instance)
    {
        if (instance is not null && Marshal.IsComObject(instance))
            Marshal.ReleaseComObject(instance);
    }

    private sealed class Downsampler(OverlayAudioSamples receive)
    {
        private const int TapCount = 63;
    private static readonly float[] Filter = CreateFilter();
        private readonly float[] left = new float[TapCount];
        private readonly float[] right = new float[TapCount];
        private readonly float[] mono = new float[480];
        private readonly float[] stereo = new float[960];
        private int cursor, count;
        private bool phase;

        public void Add(float l, float r)
        {
            left[cursor] = l;
            right[cursor] = r;
            int newest = cursor;
            cursor = (cursor + 1) % TapCount;
            phase = !phase;
            if (phase)
                return;
            l = r = 0;
            for (int tap = 0, index = newest; tap < TapCount; tap++, index--)
            {
                if (index < 0)
                    index = TapCount - 1;
                l += left[index] * Filter[tap];
                r += right[index] * Filter[tap];
            }
            l = Math.Clamp(l, -1f, 1f);
            r = Math.Clamp(r, -1f, 1f);
            stereo[count * 2] = l;
            stereo[count * 2 + 1] = r;
            mono[count++] = (l + r) / 2;
            if (count == mono.Length)
            {
                receive(mono, stereo);
                count = 0;
            }
        }

        public void AddSilence(int frames)
        {
            for (int i = 0; i < frames; i++)
                Add(0, 0);
        }

    private static float[] CreateFilter()
        {
            const double cutoff = 11_500.0 / CaptureRate;
            var filter = new float[TapCount];
            double sum = 0;
            for (int tap = 0; tap < TapCount; tap++)
            {
                int x = tap - TapCount / 2;
                double sinc = x == 0 ? 2 * cutoff : Math.Sin(2 * Math.PI * cutoff * x) / (Math.PI * x);
                filter[tap] = (float)(sinc * (0.54 - 0.46 * Math.Cos(2 * Math.PI * tap / (TapCount - 1))));
                sum += filter[tap];
            }
            for (int tap = 0; tap < TapCount; tap++)
                filter[tap] /= (float)sum;
            return filter;
        }
    }

    [StructLayout(LayoutKind.Sequential, Pack = 2)]
    internal struct WaveFormat
    {
        public ushort Tag, Channels;
        public uint SamplesPerSecond, BytesPerSecond;
        public ushort BlockAlign, BitsPerSample, ExtraSize;
    }

    [StructLayout(LayoutKind.Sequential)]
    private readonly record struct ActivationParameters(int Type, int ProcessId, int Mode);

    [StructLayout(LayoutKind.Sequential)]
    private struct Blob
    {
        public int Size;
        public IntPtr Data;
    }

    [StructLayout(LayoutKind.Explicit)]
    private struct NativeVariant
    {
        [FieldOffset(0)] public ushort Type;
        [FieldOffset(8)] public Blob Blob;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct ProcessEntry
    {
        public uint Size, Usage;
        public int ProcessId;
        public UIntPtr DefaultHeapId;
        public uint ModuleId, ThreadCount;
        public int ParentProcessId, Priority;
        public uint Flags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string Executable;
    }

    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
    private class DeviceEnumerator { }

    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IDeviceEnumerator
    {
        [PreserveSig] int EnumAudioEndpoints(int flow, uint stateMask, out IntPtr endpoints);
        [PreserveSig] int GetDefaultAudioEndpoint(int flow, int role, out IDevice endpoint);
    }

    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IDevice
    {
        [PreserveSig] int Activate(ref Guid id, uint context, IntPtr parameters,
            [MarshalAs(UnmanagedType.IUnknown)] out object instance);
    }

    [ComImport, Guid("1CB9AD4C-DBFA-4c32-B178-C2F568A703B2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IAudioClient
    {
        [PreserveSig] int Initialize(int shareMode, uint flags, long bufferDuration, long periodicity,
            ref WaveFormat format, IntPtr sessionId);
        [PreserveSig] int GetBufferSize(out uint frames);
        [PreserveSig] int GetStreamLatency(out long latency);
        [PreserveSig] int GetCurrentPadding(out uint frames);
        [PreserveSig] int IsFormatSupported(int shareMode, IntPtr format, out IntPtr closestMatch);
        [PreserveSig] int GetMixFormat(out IntPtr format);
        [PreserveSig] int GetDevicePeriod(out long defaultPeriod, out long minimumPeriod);
        [PreserveSig] int Start();
        [PreserveSig] int Stop();
        [PreserveSig] int Reset();
        [PreserveSig] int SetEventHandle(IntPtr eventHandle);
        [PreserveSig] int GetService(ref Guid id, [MarshalAs(UnmanagedType.IUnknown)] out object service);
    }

    [ComImport, Guid("C8ADBD64-E71E-48a0-A4DE-185C395CD317"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IAudioCaptureClient
    {
        [PreserveSig] int GetBuffer(out IntPtr data, out uint frames, out uint flags,
            out ulong devicePosition, out ulong timestamp);
        [PreserveSig] int ReleaseBuffer(uint frames);
        [PreserveSig] int GetNextPacketSize(out uint frames);
    }

    [ComImport, Guid("72A22D78-CDE4-431D-B8CC-843A71199B6D"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IActivationOperation
    {
        [PreserveSig] int GetActivateResult(out int result, out IntPtr instance);
    }

    [ComVisible(true), Guid("41D949AB-9862-444A-80F6-C261334DA5EB"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IActivationHandler
    {
        [PreserveSig] int ActivateCompleted(IntPtr operation);
    }

    [ComVisible(true), Guid("94EA2B94-E9CC-49E0-C0FF-EE64CA8F5B90"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IAgileObject { }

    [ComVisible(true), ClassInterface(ClassInterfaceType.None)]
    private sealed class ActivationHandler : IActivationHandler, IAgileObject
    {
        public TaskCompletionSource<(int HResult, IntPtr Interface)> Result { get; } =
            new(TaskCreationOptions.RunContinuationsAsynchronously);

        public int ActivateCompleted(IntPtr operation)
        {
            var activation = (IActivationOperation)Marshal.GetObjectForIUnknown(operation);
            try
            {
                int call = activation.GetActivateResult(out int result, out IntPtr instance);
                int status = call < 0 ? call : result;
                if (status < 0 && instance != IntPtr.Zero)
                {
                    Marshal.Release(instance);
                    instance = IntPtr.Zero;
                }
                if (!Result.TrySetResult((status, instance)) && instance != IntPtr.Zero)
                    Marshal.Release(instance);
                return 0;
            }
            finally { Release(activation); }
        }
    }

    [DllImport("Mmdevapi.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int ActivateAudioInterfaceAsync(string device, ref Guid id,
        ref NativeVariant parameters, IActivationHandler callback, out IActivationOperation operation);

    [DllImport("kernel32.dll")] private static extern IntPtr CreateToolhelp32Snapshot(uint flags, uint processId);
    [DllImport("kernel32.dll", EntryPoint = "Process32FirstW", ExactSpelling = true)]
    [return: MarshalAs(UnmanagedType.Bool)] private static extern bool Process32First(IntPtr snapshot, ref ProcessEntry entry);
    [DllImport("kernel32.dll", EntryPoint = "Process32NextW", ExactSpelling = true)]
    [return: MarshalAs(UnmanagedType.Bool)] private static extern bool Process32Next(IntPtr snapshot, ref ProcessEntry entry);
    [DllImport("kernel32.dll")] [return: MarshalAs(UnmanagedType.Bool)] private static extern bool CloseHandle(IntPtr handle);
}
