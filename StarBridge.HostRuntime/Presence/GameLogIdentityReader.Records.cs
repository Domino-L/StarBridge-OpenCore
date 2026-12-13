using System.Runtime.InteropServices;
using StarBridge.Core.Identity;
using StarBridge.Core.Parsing;
using StarBridge.HostRuntime.Records;

namespace StarBridge.HostRuntime.Presence;

public sealed partial class GameLogIdentityReader
{
    private readonly GameLogSessionTracker _detailedSession = new();
    private readonly List<byte> _detailedLine = [];
    private long _detailedStart;
    private bool _detailedLongLine;
    private bool _detailedAfterCr;
    private (string Handle, string Id)? _detailedIdentity;
    private bool _detailedIdentityInvalid;

    internal GameplayLogObservation? DetailedRecords
    {
        get => _detailedSession.DetailedRecords;
        set => _detailedSession.DetailedRecords = value;
    }

    internal bool DetailedOwnerMatches(string? handle) => !_detailedIdentityInvalid &&
        _detailedIdentity is { } identity && identity.Handle.Equals(handle, StringComparison.OrdinalIgnoreCase);

    private void ResetDetailedSource()
    {
        _detailedSession.Reset();
        _detailedLine.Clear();
        _detailedStart = 0;
        _detailedLongLine = _detailedAfterCr = false;
        _detailedIdentity = null;
        _detailedIdentityInvalid = false;
    }

    // W2 shares archive framing, while presence consumes complete LF lines.
    private void ReadDetailedByte(byte value, long offset, GameProcessSession process, DateTimeOffset now)
    {
        if (GameplayLogLine.SkipLfAfterCr(value, ref _detailedAfterCr))
        {
            _detailedStart = offset + 1;
            return;
        }
        if (GameplayLogLine.IsEnd(value))
        {
            if (!_detailedLongLine)
            {
                var bytes = GameplayLogLine.Content(CollectionsMarshal.AsSpan(_detailedLine), _detailedStart);
                _detailedSession.DetailedSourceLine(bytes);
                if (GameplayLogLine.TryDecode(bytes, out var line))
                {
                    try { ObserveDetailed(line, process, now); }
                    catch (Exception) { _detailedSession.Reset(); }
                }
                else if (bytes.IndexOf("nickname="u8) >= 0 || bytes.IndexOf("SystemQuit"u8) >= 0)
                    _detailedIdentityInvalid = true;
            }
            _detailedLine.Clear();
            _detailedLongLine = false;
            _detailedStart = offset + 1;
        }
        else if (_detailedLine.Count < GameplayLogLine.MaximumDetailedBytes)
            _detailedLine.Add(value);
        else
            _detailedLongLine = true;
    }

    private void ObserveDetailed(string line, GameProcessSession process, DateTimeOffset now)
    {
        DateTimeOffset at;
        if (_strictLocalEvidence)
        {
            var state = LocalGameIdentityLine.Parse(line, now, out var identity);
            var started = process.StartedAt!.Value;
            if (!LocalGameIdentityLine.TryTimestamp(line, now, out at, out var resolution) ||
                !LocalGameIdentityLine.MeetsSessionTime(new("", "", at) { ResolutionTicks = resolution }, started, started, now) ||
                state == LocalGameIdentityLineState.Invalid ||
                state == LocalGameIdentityLineState.Unrelated && line.Contains("nickname", StringComparison.OrdinalIgnoreCase))
                return;
            if (identity is not null) ObserveDetailedIdentity(identity.Handle, identity.PlayerId);
        }
        else
        {
            if (!TryObservationTimestamp(line, process, now, out at)) return;
            var match = Identity.Match(line);
            if (match.Success && IdentityBindingPolicy.IsValidGameName(match.Groups["handle"].Value) &&
                match.Groups["id"].Value.Any(c => c != '0'))
                ObserveDetailedIdentity(match.Groups["handle"].Value, match.Groups["id"].Value);
        }

        var capture = _following && _detailedStart >= _liveFrom;
        _detailedSession.Observe(line, offset: _detailedStart, stamp: at, record: capture);
        if (line.Contains("<SystemQuit>", StringComparison.OrdinalIgnoreCase) &&
            line.Contains("CSystem::Quit", StringComparison.OrdinalIgnoreCase))
            _detailedSession.Reset(keepDetailedSource: true);
    }

    private void ObserveDetailedIdentity(string handle, string id)
    {
        // The LF stream may hide another CR-delimited identity from runtime gating.
        if (_detailedIdentity is { } first &&
            (!first.Handle.Equals(handle, StringComparison.OrdinalIgnoreCase) || first.Id != id))
            _detailedIdentityInvalid = true;
        _detailedIdentity ??= (handle, id);
    }
}
