using StarBridge.HostRuntime.Records;
using System.Text.RegularExpressions;
using StarBridge.Core.Events;
using StarBridge.Core.Parsing;
using StarBridge.Core.Ships;
using StarBridge.Core.State;

namespace StarBridge.HostRuntime.Presence;

public sealed record GameLogServerSnapshot(
    string State,
    string? Region = null,
    string? Shard = null);

public sealed record GameLogShipSnapshot(
    string State,
    string? Key = null,
    string? EnglishName = null,
    string? ChineseName = null,
    string? TraditionalChineseName = null);

public sealed record GameLogLocationSnapshot(
    string State,
    string? EnglishName = null,
    string? ChineseName = null,
    [property: System.Text.Json.Serialization.JsonIgnore] bool CanSynchronize = true)
{
    [System.Text.Json.Serialization.JsonIgnore]
    public bool ArrivalPendingConfirmation { get; init; }
    [System.Text.Json.Serialization.JsonIgnore]
    public string? ArrivalTargetCode { get; init; }
}

public sealed record GameLogSessionSnapshot(
    GameLogServerSnapshot Server,
    GameLogLocationSnapshot Location,
    GameLogShipSnapshot Ship)
{
    public static GameLogSessionSnapshot Empty { get; } =
        new(new("unknown"), new("unknown"), new("unknown"));
}

/// <summary>
/// Converts bounded, current-session Game.log lines into a small local snapshot.
/// Raw lines, unvalidated shard text, player IDs and vehicle instance IDs never
/// leave this module. A bounded canonical pub_* shard may be projected for display.
/// </summary>
internal sealed class GameLogSessionTracker(Support.GameLogJournalBatch? journal = null)
{
    private static readonly RegexOptions Options =
        RegexOptions.Compiled | RegexOptions.IgnoreCase | RegexOptions.CultureInvariant;
    private static readonly Regex JoinPuShard = new(
        @"<Join PU>.*?\bshard\[(?<shard>[^\]]+)\]",
        Options,
        TimeSpan.FromMilliseconds(100));
    private static readonly Regex UpdateShardId = new(
        @"<Update Shard Id>\s+New Shard Id:\s*(?<shard>[A-Z0-9_-]+)",
        Options,
        TimeSpan.FromMilliseconds(100));
    private static readonly Regex PublicShard = new(
        @"^pub_[a-z0-9]+(?:[_-][a-z0-9]+){2,15}$",
        Options,
        TimeSpan.FromMilliseconds(100));
    private static readonly Regex Disconnect = new(
        @"<Channel(?: Process)? (?:Disconnection|Disconnected)>(?=[^\r\n]*gamerules=""SC_Default"")(?=[^\r\n]*(?:reason=""[^""]*(?:Player requested disconnect|Remote Disconnect)[^""]*""|cause=30016))",
        Options,
        TimeSpan.FromMilliseconds(100));
    private static readonly Regex ReturnedToFrontend = new(
        @"<Change Server End>.*?IsPersistedInGameMode\[0\]",
        Options,
        TimeSpan.FromMilliseconds(100));
    private static readonly Lazy<GameLogLocationNameIndex> LocationNames = new(GameLogLocationNameIndex.Load);

    private RegexLogEventParser _parser = new();
    internal GameplayLogObservation? DetailedRecords { get; set; }

    internal void DetailedSourceLine(ReadOnlySpan<byte> line)
    {
        try { DetailedRecords?.SourceLine(line); }
        catch (Exception) { }
    }

    private void RecordDetails(string line, long offset, DateTimeOffset? stamp, bool capture,
        FleetEvent? e = null, string? region = null, bool disconnected = false)
    {
        if (DetailedRecords is null || stamp is not { } at) return;
        try { DetailedRecords.Observe(line, offset, at, capture, _localHandle, e, region, disconnected); }
        catch (Exception) { DetailedRecords.Reset(); }
    }

    internal Func<string, FleetEvent?>? EventParser { get; set; }
    private FleetState _fleet = new();
    private readonly QuantumTravelContextTracker _quantumTravelContext = new();
    private static readonly TimeSpan QuantumShipEvidenceWindow = TimeSpan.FromMinutes(30);
    private (string? ShipInstanceId, DateTimeOffset SeenAt)? _lastLocalNavigation;
    private readonly Dictionary<string, DateTimeOffset> _localShipEvidence = new(StringComparer.OrdinalIgnoreCase);
    // FleetState may retain a ship for display after inventory or an owner-filtered
    // channel exit. That retained state is not permission for another arrival.
    // Ordered unique collection, oldest revocation first; bounded to 256 IDs per session.
    private readonly List<string> _revokedShipInstances = [];
    private string? _localHandle;
    private string? _serverShard;
    private string _serverState = "unknown";
    private string? _serverRegion;
    private string? _publishedServerShard;
    internal event Action<FleetEvent, bool>? ContractEvidence;
    internal event Action<FleetEvent, bool>? OrisonEvidence;
    internal event Action<Exception, string>? ContractFault;
    // What the reader saw for the local player, for the local event log only. No connection
    // or handle gate: the log must never show less than what was actually read.
    internal event Action<FleetEvent, bool>? ContractLogEvidenceRead;
    internal Func<bool>? ContractReadingBlocked { get; set; }
    internal Action<string>? ContractLineSkipped { get; set; }
    internal bool SkipBlockedContractLine(string line)
    {
        // Skip only lines that name a mission (MissionId:, missionId [..], CreateMarker,
        // MissionShared). Other HUD notifications, such as joining or leaving a ship
        // channel, still drive the current ship and must keep being parsed.
        if (ContractReadingBlocked?.Invoke() != true ||
            (!line.Contains("missionId", StringComparison.OrdinalIgnoreCase) &&
             !line.Contains("mission_id", StringComparison.OrdinalIgnoreCase))) return false;
        ContractLineSkipped?.Invoke(line);
        return true;
    }
    internal void ReportContractFault(Exception error, string line) => ContractFault?.Invoke(error, line);
    internal ContractJoinNotifier? ContractCollaboration { get; set; }
    private string? _collaborationSelf;
    internal bool TracksContracts => ContractEvidence is not null;

    private void EmitContractEvidence(FleetEvent e, bool live)
    {
        // Shard evidence can lag the local HUD. Keep contract and life evidence
        // together so a missing connection signal cannot hide a death.
        if (_localHandle is not null &&
            (e.Player.Equals("LocalPlayer", StringComparison.OrdinalIgnoreCase) ||
             e.Player.Equals(_localHandle, StringComparison.OrdinalIgnoreCase)) &&
            (e.Contract is not null || e.Type is FleetEventType.PlayerDied or FleetEventType.PlayerRespawned))
            ContractEvidence?.Invoke(e with { SourceLine = null }, live);
        else if (live && e.Type is FleetEventType.ContractAccepted or FleetEventType.ContractEnded)
            // No names: only why an accepted or ended contract was left out of the records.
            Support.IdentityGateJournal.Changed("gamelog-contract-skip",
                $"server={_serverState} handle={(_localHandle is null ? "missing" : "known")} event={e.Type}");
    }

    internal static bool MightContainEvidence(string line) =>
        line.Contains("<Join PU>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<Update Shard Id>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<Channel Disconnection>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<Channel Process Disconnection>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<Channel Disconnected>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<Change Server End>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<RequestLocationInventory>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<Player Selected Quantum Target - Local>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<Calculate Route>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<Quantum Drive Arrived - Arrived at Final Destination>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("PLAYER_LOCATION", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<SHUDEvent_OnNotification>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("SetDriver:", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("ClearDriver:", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("control token", StringComparison.OrdinalIgnoreCase);

    // A game quit inside one physical file keeps that file's fingerprint, as the
    // archive scanner does; only a new source clears it.
    internal void Reset(bool keepDetailedSource = false)
    {
        if (keepDetailedSource) DetailedRecords?.DropOccupancy();
        else DetailedRecords?.Reset();
        _parser = new();
        ContractCollaboration?.Reset();
        _collaborationSelf = null;
        _fleet = new();
        ResetQuantumEvidence();
        _localHandle = null;
        _serverShard = null;
        _serverState = "unknown";
        _serverRegion = null;
        _publishedServerShard = null;
    }

    internal event Action<string, string, string>? CityArrived;

    internal void Observe(string line, bool live = false, long offset = -1, DateTimeOffset? stamp = null, bool record = false)
    {
        if (line.Contains("<SystemQuit>", StringComparison.OrdinalIgnoreCase) &&
            line.Contains("CSystem::Quit", StringComparison.OrdinalIgnoreCase))
            RecordDetails(line, offset, stamp, record, disconnected: true);
        if (Disconnect.IsMatch(line) ||
            (_serverState == "connected" && ReturnedToFrontend.IsMatch(line)))
        {
            RecordDetails(line, offset, stamp, record, disconnected: true);
            var wasConnected = _serverState == "connected";
            ContractCollaboration?.InvalidateTiming();
            _serverShard = null;
            _serverState = "notConnected";
            _serverRegion = null;
            _publishedServerShard = null;
            _fleet.Clear();
            ResetQuantumEvidence();
            if (wasConnected) journal?.Add(new(Support.LocalGameEventCategories.Server,
                "ServerLeft", "已离开游戏服务器", "服务器标识已清空"));
            return;
        }

        string? detailedRegion = null;
        var shard = ExtractShard(line);
        if (shard is not null)
        {
            var changed = !string.Equals(_serverShard, shard, StringComparison.OrdinalIgnoreCase);
            if (_serverShard is not null &&
                !_serverShard.Equals(shard, StringComparison.OrdinalIgnoreCase))
            {
                RecordDetails(line, offset, stamp, record, disconnected: true);
                _fleet.Clear();
                ResetQuantumEvidence();
            }
            if (changed || line.Contains("<Join PU>", StringComparison.OrdinalIgnoreCase))
                ContractCollaboration?.EnterFromLog(line);
            _serverShard = shard;
            _serverState = "connected";
            _serverRegion = ResolveRegion(shard);
            if (changed) detailedRegion = _serverRegion;
            _publishedServerShard = ResolvePublishedShard(shard);
            if (changed) journal?.Add(new(Support.LocalGameEventCategories.Server,
                "ServerJoined", "已连接游戏服务器",
                _publishedServerShard is null ? "服务器已连接" : $"{_serverRegion} / {_publishedServerShard}", DisplayValue: _serverRegion));
        }

        if (SkipBlockedContractLine(line)) return;
        FleetEvent? gameEvent;
        try { gameEvent = EventParser is { } parse ? parse(line) : _parser.TryParse(line); }
        catch (Exception error) when (TracksContracts)
        {
            // This line is consumed by the reader. Losing contract/death evidence
            // breaks completeness, while identity and session observation continue.
            ReportContractFault(error, line);
            return;
        }
        if (gameEvent is null)
        {
            if (OrisonEvidence is not null && _localHandle is not null && stamp is { } at)
            {
                try
                {
                    if (RegexLogEventParser.OrisonEvidence(line, _localHandle, at) is { } evidence)
                        OrisonEvidence.Invoke(evidence, live);
                    else if (line.Contains("<ObjectiveUpserted> Received ObjectiveUpserted push message for:", StringComparison.Ordinal) ||
                        line.Contains("<EndMission> Ending mission for player.", StringComparison.Ordinal) ||
                        ContractNotificationLines.IsContractNotification(line) && !ContractNotificationLines.CompleteContractNotification(line))
                        OrisonEvidence.Invoke(new(FleetEventType.OrisonEvidenceLost, "LocalPlayer", Timestamp: at), live);
                }
                catch (RegexMatchTimeoutException)
                {
                    OrisonEvidence.Invoke(new(FleetEventType.OrisonEvidenceLost, "LocalPlayer", Timestamp: at), live);
                }
            }
            RecordDetails(line, offset, stamp, record, region: detailedRegion);
            return;
        }

        if (gameEvent.Type == FleetEventType.PlayerOnline)
        {
            if (_localHandle is not null &&
                !_localHandle.Equals(gameEvent.Player, StringComparison.OrdinalIgnoreCase))
            {
                _fleet.Clear();
                ResetQuantumEvidence();
            }
            if (_collaborationSelf is not null && _collaborationSelf != gameEvent.PlayerId)
                ContractCollaboration?.ResetAccount();
            _collaborationSelf = gameEvent.PlayerId;
            _localHandle = gameEvent.Player;
            RecordDetails(line, offset, stamp, record);
            Record(gameEvent);
            return;
        }

        if ((gameEvent.Contract is not null || gameEvent.Type == FleetEventType.ContractLimitReached) &&
            (_serverState == "connected" || gameEvent.Type is FleetEventType.ContractAccepted or FleetEventType.ContractShared
                or FleetEventType.ContractEnded or FleetEventType.ContractLimitReached) &&
            (gameEvent.Player == "LocalPlayer" ||
             gameEvent.Player.Equals(_localHandle, StringComparison.OrdinalIgnoreCase)))
            ContractCollaboration?.Observe(gameEvent, live, _collaborationSelf, _serverState == "connected");
        if (gameEvent.Contract is not null && (gameEvent.Player == "LocalPlayer" ||
            gameEvent.Player.Equals(_localHandle, StringComparison.OrdinalIgnoreCase)))
            ContractLogEvidenceRead?.Invoke(gameEvent with { SourceLine = null }, live);

        // Local notification evidence stops before fleet state, journals and other consumers.
        if (gameEvent.Type is FleetEventType.ContractPlayerLeft or FleetEventType.ContractLimitReached) return;

        // Arrival rows have no player identity: the parser's LocalPlayer alias
        // alone proves nothing. AUTH/NOT AUTH is not an ownership discriminator.
        // Reject before context resolution (which consumes a route), journaling,
        // FleetState.Apply or any downstream observer can see the arrival.
        if (gameEvent.Type == FleetEventType.PlayerLocationChanged &&
            gameEvent.LocationEvidence == "Quantum arrival" && !IsLocalQuantumArrival(gameEvent))
        {
            // Presence stays strict (a channel drop can revoke the ship in
            // flight), but the local record still counts a jump on a route
            // this player selected. Nothing else sees the arrival.
            if (gameEvent.ShipInstanceId is { } routed &&
                DetailedRecords?.SelectedRoute(routed, gameEvent.Timestamp ?? stamp) == true)
                RecordDetails(line, offset, stamp, record, gameEvent);
            return;
        }

        var isLocalActor = _localHandle is not null &&
            (gameEvent.Player.Equals("LocalPlayer", StringComparison.OrdinalIgnoreCase) ||
             gameEvent.Player.Equals(_localHandle, StringComparison.OrdinalIgnoreCase));
        // Channel notifications always describe the local occupant; ShipOwner is
        // the owner of the channel, not the player entering or leaving it.
        // Maintain occupancy before the separate FleetState owner filter below.
        var revokeCurrentShipOnExit = isLocalActor && gameEvent.Type == FleetEventType.PlayerExitedShip &&
            ExitRevokesCurrentShip(gameEvent.Ship);
        if (revokeCurrentShipOnExit)
            RevokeQuantumOccupancy();
        // Channel joins still reach FleetState below, but prove no instance.

        try
        {
            if (isLocalActor && gameEvent.Type is FleetEventType.PlayerDowned or FleetEventType.PlayerRevived)
                OrisonEvidence?.Invoke(gameEvent with { SourceLine = null }, live);
            EmitContractEvidence(gameEvent, live);
        }
        catch (Exception error) { ReportContractFault(error, line); }

        // MainWindow resolves this same bounded navigation context before both
        // journaling and FleetState.Apply. Keep it local to the accepted owner;
        // unrelated players/ship owners cannot replace the pending route.
        if (_localHandle is not null &&
            (gameEvent.Player.Equals("LocalPlayer", StringComparison.OrdinalIgnoreCase) ||
             gameEvent.Player.Equals(_localHandle, StringComparison.OrdinalIgnoreCase)) &&
            (gameEvent.ShipOwner is null || gameEvent.ShipOwner.Equals(_localHandle, StringComparison.OrdinalIgnoreCase)))
        {
            if (gameEvent.Type == FleetEventType.PlayerNavigationTargetChanged)
                _lastLocalNavigation = (gameEvent.ShipInstanceId, gameEvent.Timestamp ?? DateTimeOffset.Now);
            if ((gameEvent.Type is FleetEventType.PlayerNavigationTargetChanged or FleetEventType.PlayerControllingShip) &&
                !string.IsNullOrWhiteSpace(gameEvent.ShipInstanceId))
                _revokedShipInstances.RemoveAll(id => id.Equals(gameEvent.ShipInstanceId, StringComparison.OrdinalIgnoreCase));
            var name = GameShipNames.FindRuntimeIdentity(gameEvent.Ship);
            gameEvent = _quantumTravelContext.Resolve(gameEvent with
                { Ship = name?.RuntimeId ?? name?.EnglishName ?? gameEvent.Ship });
        }

        if (isLocalActor) RecordDetails(line, offset, stamp, record, gameEvent);

        // Local history uses the same parsed event, including one-shot life evidence.
        // It does not widen the existing public snapshot/ship-owner policy.
        if (_localHandle is not null &&
            (gameEvent.Player.Equals("LocalPlayer", StringComparison.OrdinalIgnoreCase) ||
             gameEvent.Player.Equals(_localHandle, StringComparison.OrdinalIgnoreCase)))
            Record(gameEvent);

        if (_localHandle is null ||
            gameEvent.Type is not (
                FleetEventType.PlayerEnteredShip or
                FleetEventType.PlayerExitedShip or
                FleetEventType.PlayerControllingShip or
                FleetEventType.PlayerShipControlSignal or
                FleetEventType.PlayerStoppedDrivingShip or
                FleetEventType.PlayerLocationChanged or
                FleetEventType.PlayerNavigationTargetChanged))
        {
            return;
        }

        if (gameEvent.ShipOwner is not null &&
            !gameEvent.ShipOwner.Equals(_localHandle, StringComparison.OrdinalIgnoreCase))
        {
            return;
        }

        if (!gameEvent.Player.Equals("LocalPlayer", StringComparison.OrdinalIgnoreCase) &&
            !gameEvent.Player.Equals(_localHandle, StringComparison.OrdinalIgnoreCase))
        {
            return;
        }

        // Event-time evidence only; never restore an achievement from FleetState/LastKnownLocation.
        if (live && _serverState == "connected" && gameEvent.Type == FleetEventType.PlayerLocationChanged &&
            gameEvent.LocationEvidenceScore >= 90 && gameEvent.Location is { } location &&
            gameEvent.LocationEvidence is "Location inventory context" or "Explicit player location" &&
            LocationNames.Value.FindCity(location) is { } city)
            CityArrived?.Invoke(_localHandle, city, gameEvent.LocationEvidenceScore == 95 ? "RequestLocationInventory" : "PLAYER_LOCATION");

        var shipName = GameShipNames.FindRuntimeIdentity(gameEvent.Ship);
        var previousPlayer = _fleet.Players.FirstOrDefault(p => p.Name == "LocalPlayer");
        var previousShipId = previousPlayer?.ShipInstanceId;
        var previousLastKnownShipId = previousPlayer?.LastKnownShipInstanceId;
        _fleet.Apply(gameEvent with { Player = "LocalPlayer",
            Ship = shipName?.RuntimeId ?? shipName?.EnglishName ?? gameEvent.Ship });

        // Keep the original instance-evidence time for FleetPlayer's LastKnown
        // fallback. Snapshot refreshes and unrelated events cannot renew it.
        var player = _fleet.Players.FirstOrDefault(p => p.Name == "LocalPlayer");
        if (player?.ShipInstanceId is { } shipId && player.LastShipInstanceSeenAt is { } seenAt)
            _localShipEvidence[shipId] = seenAt;
        // Only current and LastKnown instances can qualify; retain at most those
        // two times, including LastKnown when a different ship becomes current.
        foreach (var id in _localShipEvidence.Keys.Where(id =>
                     !id.Equals(player?.ShipInstanceId, StringComparison.OrdinalIgnoreCase) &&
                     !id.Equals(player?.LastKnownShipInstanceId, StringComparison.OrdinalIgnoreCase)).ToArray())
            _localShipEvidence.Remove(id);

        // Core decides whether ClearDriver is disembarkation or just leaving a seat.
        // Clear after Apply and evidence refresh: inventory within 15 seconds of an
        // arrival may retain the current ship, but must not restore these proofs.
        // Leave the accepted arrival and its location confirmation to FleetState.
        if (revokeCurrentShipOnExit ||
            (gameEvent.Type == FleetEventType.PlayerStoppedDrivingShip &&
             previousShipId is not null && player?.ShipInstanceId is null) ||
            (gameEvent.Type == FleetEventType.PlayerLocationChanged &&
             gameEvent.LocationEvidence == "Location inventory context"))
        {
            RevokeQuantumOccupancy(previousShipId, previousLastKnownShipId);
        }
    }

    private bool IsLocalQuantumArrival(FleetEvent arrival)
    {
        if (_localHandle is null || string.IsNullOrWhiteSpace(arrival.ShipInstanceId)) return false;
        var shipId = arrival.ShipInstanceId;
        var timestamp = arrival.Timestamp ?? DateTimeOffset.Now;
        if (_lastLocalNavigation is { } navigation &&
            shipId.Equals(navigation.ShipInstanceId, StringComparison.OrdinalIgnoreCase) &&
            IsRecentShipEvidence(navigation.SeenAt, timestamp)) return true;

        if (_revokedShipInstances.Contains(shipId, StringComparer.OrdinalIgnoreCase)) return false;
        var player = _fleet.Players.FirstOrDefault(p => p.Name == "LocalPlayer");
        if (shipId.Equals(player?.ShipInstanceId, StringComparison.OrdinalIgnoreCase)) return true;
        if (shipId.Equals(player?.LastKnownShipInstanceId, StringComparison.OrdinalIgnoreCase) &&
               _localShipEvidence.TryGetValue(shipId, out var seenAt) &&
               IsRecentShipEvidence(seenAt, timestamp)) return true;

        // A channel/model match alone cannot identify the occupied instance.
        return false;
    }

    private bool ExitRevokesCurrentShip(string? exitedShip)
    {
        var occupant = _fleet.Players.FirstOrDefault(p => p.Name == "LocalPlayer");
        if (!IsDifferentShipChannel(exitedShip, occupant?.Ship)) return true;

        if (GameShipNames.FindRuntimeIdentity(occupant?.LastKnownShip) is not null &&
            !IsDifferentShipChannel(exitedShip, occupant?.LastKnownShip))
            RememberRevokedInstance(occupant?.LastKnownShipInstanceId);
        return false;
    }

    internal static bool IsDifferentShipChannel(string? exitedShip, string? currentShip)
    {
        var exited = GameShipNames.FindRuntimeIdentity(exitedShip);
        var current = GameShipNames.FindRuntimeIdentity(currentShip);
        // Unknown models remain conservative.
        return exited is not null && current is not null &&
            !string.Equals(exited.RuntimeId ?? exited.EnglishName, current.RuntimeId ?? current.EnglishName,
                StringComparison.OrdinalIgnoreCase);
    }

    private void RememberRevokedInstance(string? shipId)
    {
        if (string.IsNullOrWhiteSpace(shipId)) return;
        _revokedShipInstances.RemoveAll(id => id.Equals(shipId, StringComparison.OrdinalIgnoreCase));
        _revokedShipInstances.Add(shipId);
        if (_revokedShipInstances.Count > 256) _revokedShipInstances.RemoveAt(0);
    }

    private void RevokeQuantumOccupancy(string? previousShipId = null, string? previousLastKnownShipId = null)
    {
        // Core may already have cleared both IDs on an immediate vehicle exit.
        RememberRevokedInstance(previousShipId);
        RememberRevokedInstance(previousLastKnownShipId);
        var occupant = _fleet.Players.FirstOrDefault(p => p.Name == "LocalPlayer");
        RememberRevokedInstance(occupant?.ShipInstanceId);
        RememberRevokedInstance(occupant?.LastKnownShipInstanceId);
        _quantumTravelContext.Reset();
        _lastLocalNavigation = null;
        _localShipEvidence.Clear();
        // ResolveArrivalTarget and journal presentation also read FleetPlayer's
        // pending journey. Clear that fallback without touching arrival confirmation.
        if (_fleet.Players.FirstOrDefault(p => p.Name == "LocalPlayer") is { } player)
        {
            player.NavigationTarget = "None";
            player.NavigationTargetSelectedAt = null;
            player.NavigationOriginLocation = null;
        }
    }

    private static bool IsRecentShipEvidence(DateTimeOffset seenAt, DateTimeOffset arrivalAt) =>
        arrivalAt >= seenAt && arrivalAt - seenAt <= QuantumShipEvidenceWindow;

    private void ResetQuantumEvidence()
    {
        _quantumTravelContext.Reset();
        _lastLocalNavigation = null;
        _localShipEvidence.Clear();
        _revokedShipInstances.Clear();
    }


    private void Record(FleetEvent e)
    {
        if (journal is null) return;
        var local = e with { Player = _localHandle ?? e.Player };
        var player = _fleet.Players.FirstOrDefault(p => p.Name == "LocalPlayer");
        // Snapshot application follows this callback. The pending navigation target
        // is the arrival target here; do not reuse a stale prior arrival target.
        var title = Support.LocalGameEventPresentation.Title(local, ShipLabel, LocationLabel,
            player?.NavigationTarget is { } target && target != "None" ? target : null);
        var shipDisplay = local.Type is FleetEventType.PlayerEnteredShip or FleetEventType.PlayerExitedShip or
            FleetEventType.PlayerControllingShip or FleetEventType.PlayerStoppedDrivingShip ? ShipLabel(local.Ship) : null;
        if (title.Length != 0) journal.Add(new(Support.LocalGameEventJournal.Classify(local.Type),
            local.Type.ToString(), title, Support.LocalGameEventPresentation.Detail(local), local.LifeContext, shipDisplay,
            DisplayPlayer: _localHandle));
    }

    private static string ShipLabel(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw) || raw is "Unknown" or "None") return "未知飞船";
        var name = GameShipNames.Find(raw);
        return name?.ChineseName ?? name?.EnglishName ?? raw;
    }
    private static string LocationLabel(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw) || raw is "Unknown" or "None") return "未知";
        var name = LocationNames.Value.Find(raw);
        return name?.ChineseName ?? name?.EnglishName ?? raw;
    }

    internal GameLogSessionSnapshot Snapshot(DateTimeOffset now)
    {
        _fleet.RefreshShipInferences(now);
        var player = _fleet.Players.FirstOrDefault(candidate =>
            candidate.Name.Equals("LocalPlayer", StringComparison.OrdinalIgnoreCase));
        var ship = player is null ||
                   player.Ship.Equals("Unknown", StringComparison.OrdinalIgnoreCase) ||
                   player.ShipConfidence.Equals("None", StringComparison.OrdinalIgnoreCase)
            ? new GameLogShipSnapshot("unknown")
            : PresentShip(player.Ship, player.ShipConfidence);
        var location = player is null ||
                       player.Location.Equals("Unknown", StringComparison.OrdinalIgnoreCase) ||
                       player.LocationConfidence.Equals("None", StringComparison.OrdinalIgnoreCase)
            ? new GameLogLocationSnapshot("unknown")
            : PresentLocation(player.Location, player.LocationConfidence);
        return new(
            new(_serverState, _serverRegion, _publishedServerShard),
            location with { ArrivalPendingConfirmation = player?.ArrivalPendingConfirmation == true,
                ArrivalTargetCode = player?.ArrivalTargetCode },
            ship);
    }

    private static string? ExtractShard(string line)
    {
        var match = JoinPuShard.Match(line);
        if (!match.Success)
        {
            match = UpdateShardId.Match(line);
        }
        if (!match.Success)
        {
            return null;
        }
        var value = match.Groups["shard"].Value.Trim();
        return value.Length is > 0 and <= 256 && !value.Any(char.IsControl)
            ? value
            : null;
    }

    private static string? ResolveRegion(string shard)
    {
        var value = shard.ToLowerInvariant();
        if (ContainsCloudRegion(value, "ap-southeast-2") ||
            ContainsCloudRegion(value, "ap-southeast-4") ||
            ContainsCloudRegion(value, "ap-southeast-6") ||
            ContainsTokenStartingWith(value, "apse2") ||
            ContainsTokenStartingWith(value, "apse4") ||
            ContainsTokenStartingWith(value, "apse6") ||
            value.Contains("australia", StringComparison.Ordinal) ||
            value.Contains("sydney", StringComparison.Ordinal) ||
            value.Contains("_aus", StringComparison.Ordinal) ||
            value.Contains("_oce", StringComparison.Ordinal))
        {
            return "AU";
        }
        if (value.Contains("europe", StringComparison.Ordinal) ||
            value.Contains("_eu", StringComparison.Ordinal) ||
            value.StartsWith("eu-", StringComparison.Ordinal))
        {
            return "EU";
        }
        if (value.Contains("asia", StringComparison.Ordinal) ||
            value.Contains("singapore", StringComparison.Ordinal) ||
            value.Contains("hong kong", StringComparison.Ordinal) ||
            value.Contains("japan", StringComparison.Ordinal) ||
            ContainsCloudRegion(value, "ap-southeast-1") ||
            ContainsCloudRegion(value, "ap-northeast-1") ||
            ContainsCloudRegion(value, "ap-northeast-2") ||
            ContainsCloudRegion(value, "ap-northeast-3") ||
            ContainsCloudRegion(value, "ap-east-1") ||
            ContainsTokenStartingWith(value, "ape1") ||
            ContainsTokenStartingWith(value, "apse1") ||
            ContainsTokenStartingWith(value, "apse3") ||
            ContainsTokenStartingWith(value, "apse5") ||
            ContainsTokenStartingWith(value, "apse7") ||
            ContainsTokenStartingWith(value, "apse8") ||
            ContainsTokenStartingWith(value, "apne") ||
            value.Contains("_apse", StringComparison.Ordinal))
        {
            return "ASIA";
        }
        if (value.Contains("north america", StringComparison.Ordinal) ||
            value.Contains("pub_us", StringComparison.Ordinal) ||
            value.Contains("_use", StringComparison.Ordinal) ||
            value.Contains("_usw", StringComparison.Ordinal) ||
            value.StartsWith("us-", StringComparison.Ordinal) ||
            value.EndsWith("_us", StringComparison.Ordinal))
        {
            return "US";
        }
        return null;
    }

    private static string? ResolvePublishedShard(string shard)
    {
        var value = shard.Trim();
        return value.Length <= 96 && PublicShard.IsMatch(value)
            ? value.ToLowerInvariant()
            : null;
    }

    private static bool ContainsCloudRegion(string value, string region) =>
        value.Contains(region, StringComparison.Ordinal) ||
        value.Contains(region.Replace('-', '_'), StringComparison.Ordinal);

    private static bool ContainsTokenStartingWith(string value, string prefix) =>
        value.Split(['_', '-', '.', ' ', '/', '\\', ':'],
                StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
            .Any(part => part.StartsWith(prefix, StringComparison.OrdinalIgnoreCase));

    private static GameLogShipSnapshot PresentShip(string raw, string confidence)
    {
        var name = GameShipNames.Find(raw);
        var state = confidence switch
        {
            "High" => "confirmed",
            "Medium" => "likely",
            "Low" => "possible",
            _ => "unknown"
        };
        return state == "unknown"
            ? new(state)
            : new(
                state,
                name?.RuntimeId ?? raw,
                name?.EnglishName ?? raw,
                name?.ChineseName,
                name?.TraditionalChineseName);
    }

    private static GameLogLocationSnapshot PresentLocation(string raw, string confidence)
    {
        var state = confidence switch
        {
            "High" => "confirmed",
            "Medium" => "likely",
            "Low" => "possible",
            _ => "unknown"
        };
        if (state == "unknown")
        {
            return new(state);
        }
        var name = LocationNames.Value.Find(raw);
        if (name is null)
        {
            return new("unknown");
        }
        return new(state, name.EnglishName, name.ChineseName, name.CanSynchronize);
    }

    internal static ShipDisplayName? FindSharedShipName(string raw) => GameShipNames.Find(raw);
    internal static GameLogLocationName? FindSharedLocationName(string raw) => LocationNames.Value.FindDisplay(raw);
    internal static string? FindSharedLocationCity(string raw) => LocationNames.Value.FindCity(raw);

}
