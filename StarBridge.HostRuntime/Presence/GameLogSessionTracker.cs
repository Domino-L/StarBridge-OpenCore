using StarBridge.HostRuntime.Records;
using StarBridge.HostRuntime.Support;
using System.Text.RegularExpressions;
using StarBridge.Core.Events;
using StarBridge.Core.Locations;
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
internal sealed partial class GameLogSessionTracker(Support.GameLogJournalBatch? journal = null)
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
        @"<Channel(?: Process)? (?:Disconnection|Disconnected)>(?=[^\r\n]*gamerules=""SC_Default"")(?=[^\r\n]*(?:reason=""[^""]*(?:Player requested disconnect|Remote Disconnect)[^""]*""|cause=30016\b|cause=30028\b(?=[^\r\n]*reason=""[^""]*player inactive[^""]*"")|cause=30076\s+reason=""DisconnectLight""|cause=30010\s+reason=""Nub destroyed""))",
        Options,
        TimeSpan.FromMilliseconds(100));
    private static readonly Regex ReturnedToFrontend = new(
        @"<Change Server End>.*?IsPersistedInGameMode\[0\]|^\s*(?:<\d{4}-\d\d-\d\dT[^>]+>\s*)?(?:\[\w+\]\s*)?<Error Popup Opened>\s+errorCode=30028(?=\s|$)",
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
        try { DetailedRecords.Observe(line, offset, at, capture, _localHandle, e, region, disconnected, _collaborationSelf); }
        catch (Exception) { DetailedRecords.Reset(); }
    }

    internal Func<string, FleetEvent?>? EventParser { get; set; }
    private FleetState _fleet = new();
    private readonly QuantumTravelContextTracker _quantumTravelContext = new();
    private readonly GameLogQuantumPoints _quantumPoints = new();
    private static readonly TimeSpan QuantumShipEvidenceWindow = TimeSpan.FromMinutes(30);
    private (string? ShipInstanceId, DateTimeOffset SeenAt, string? Vehicle)? _lastLocalNavigation;
    private readonly Dictionary<string, (DateTimeOffset SeenAt, string? Vehicle)> _localShipEvidence = new(StringComparer.OrdinalIgnoreCase);
    // FleetState may retain a ship for display after inventory or an owner-filtered
    // channel exit. That retained state is not permission for another arrival.
    // Ordered unique collection, oldest revocation first; bounded to 256 IDs per session.
    private readonly List<string> _revokedShipInstances = [];
    private string? _localHandle;
    private string? _serverShard;
    private string? _channelEndpoint;
    private string? _previousEndpoint;
    private DateTimeOffset? _switchedAt;
    private DateTimeOffset? _lastDisconnectAt;
    private static readonly TimeSpan SwitchWindow = TimeSpan.FromSeconds(30);
    private (DateTimeOffset At, long Offset, bool Record, int? Code)? _pendingDisconnect;
    private string? _endedShard, _endedEndpoint, _endedPreviousEndpoint;
    private static readonly Regex CauseCode = new(@"\bcause=(?<code>[0-9]{1,9})\b", Options, TimeSpan.FromMilliseconds(100));
    private static readonly Regex ReasonText = new(@"\breason=""(?<text>[^""]*)""", Options, TimeSpan.FromMilliseconds(100));

    private static int? CodeOf(string line) =>
        int.TryParse(CauseCode.Match(line).Groups["code"].Value, out var code) && code > 0 ? code : null;

    private static string? KindOf(int? code, string line)
    {
        var reason = ReasonText.Match(line).Groups["text"].Value;
        return code switch
        {
            null => null,
            30028 when reason.Contains("player inactive", StringComparison.OrdinalIgnoreCase) => "inactive",
            30016 when reason.Contains("ExitToMenu", StringComparison.OrdinalIgnoreCase) => "menu",
            30016 when reason.Contains("Player requested disconnect", StringComparison.OrdinalIgnoreCase) => "requested",
            _ => "unknown"
        };
    }
    private string _serverState = "unknown";
    private string? _serverRegion;
    private string? _publishedServerShard;
    internal event Action<string, BlueprintReceipt>? BlueprintReceived;
    private BlueprintReceipt.Pending? _blueprintHeader;
    internal bool AwaitingBlueprint => _blueprintHeader is not null;
    internal void FinishBlueprint(string line, DateTimeOffset? liveStamp)
    {
        if (BlueprintReceipt.Finish(ref _blueprintHeader, line, liveStamp) is { } receipt &&
            _serverState == "connected" && _localHandle is not null)
            BlueprintReceived?.Invoke(_localHandle, receipt);
    }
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
        else if (live && (e.Type is FleetEventType.ContractAccepted or FleetEventType.ContractEnded
            or FleetEventType.ContractObjective or FleetEventType.ContractShared or FleetEventType.ContractPlayerJoined))
            Support.IdentityGateJournal.Changed("gamelog-contract-skip",
                $"server={_serverState} handle={(_localHandle is null ? "missing" : "known")} event={e.Type}");
    }

    internal static bool MightContainEvidence(string line) =>
        GameLogQuantumPoints.MightName(line) ||
        line.Contains("<MED BED HEAL>", StringComparison.Ordinal) ||
        line.Contains("PLAYER_OFFLINE", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<UpdateNotificationItem>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<Inventory Terminate Location Container>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("CSCActorCorpseUtils::PopulateItemPortForItemRecoveryEntitlement", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("[CSessionManager::OnClientSpawned]", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<Initializing Haptic>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<AttachmentReceived>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("harvestable_", StringComparison.OrdinalIgnoreCase) &&
            (line.Contains("<InventoryManagement>", StringComparison.Ordinal) ||
             line.Contains("<Add Inventory Management Move>", StringComparison.Ordinal)) ||
        line.Contains("<Update Inventory Location>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<RequestOrCreatePersonalInventoryData>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<Recv Unbind Batch", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<Recv Bind Batch", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<FatalCollision>", StringComparison.Ordinal) ||
        line.Contains("<Join PU>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<Update Shard Id>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<Channel Disconnection>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<Channel Process Disconnection>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<Channel Disconnected>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<Change Server End>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<Error Popup Opened>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<CMapDisplayStarMap::CancelQuantumRoute>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<QT Abort ", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<QT Replica Abort In Flight>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<RequestLocationInventory>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<Player Selected Quantum Target - Local>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<Calculate Route>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<Failed to get starmap route data!>", StringComparison.OrdinalIgnoreCase) ||
        line.Contains("<Player Requested Fuel to Quantum Target", StringComparison.OrdinalIgnoreCase) ||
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
        _endedShard = _endedEndpoint = _endedPreviousEndpoint = null;
        _lastDisconnectAt = null;
        _blueprintHeader = null;
        if (keepDetailedSource) DetailedRecords?.DropOccupancy();
        else DetailedRecords?.Reset();
        _parser = new();
        _quantumPoints.Clear();
        ContractCollaboration?.Reset();
        _collaborationSelf = null;
        _fleet = new();
        ResetShipEvidence();
        ResetInjuries();
        _localHandle = null;
        _channelEndpoint = _previousEndpoint = null;
        _switchedAt = null;
        _pendingDisconnect = null;
        _serverShard = null;
        _serverState = "unknown";
        _serverRegion = null;
        _publishedServerShard = null;
    }

    internal Func<string, bool> IsKnownNonShip { get; init; } = Hangar.HangarShipNames.IsKnownNonShip;
    internal event Action<string>? FatalCollision;
    internal event Action<string, string, string>? CityArrived;

    internal event Action<string>? FirstDeath;

    internal void Observe(string line, bool live = false, long offset = -1, DateTimeOffset? stamp = null, bool record = false)
    {
        // During replay use the log clock, never wall time between adjacent rows.
        var rowTime = _pendingDisconnect.HasValue ? stamp ?? RegexLogEventParser.ParseTimestamp(line) : null;
        if (rowTime is { } atRow) ExpirePendingDisconnect(atRow);
        _quantumPoints.Observe(line);
        if (!live) _blueprintHeader = null;
        else if (AwaitingBlueprint) FinishBlueprint(line, stamp);
        if (line.Contains("<SystemQuit>", StringComparison.OrdinalIgnoreCase) &&
            line.Contains("CSystem::Quit", StringComparison.OrdinalIgnoreCase))
        {
            journal?.EndEvidenceRow(new(EndSignal.Quit, ChannelTime(line, stamp)));
            RecordDetails(line, offset, stamp, record, disconnected: true);
        }
        var disconnect = Disconnect.IsMatch(line);
        if (disconnect && !AcceptDisconnect(line, stamp, offset, record)) return;
        if (disconnect || ReturnedToFrontend.IsMatch(line))
        {
            var connected = _serverState == "connected";
            var popup = !disconnect && line.Contains("<Error Popup Opened>", StringComparison.OrdinalIgnoreCase);
            var at = ChannelTime(line, stamp);
            // An accepted disconnect clears the connection. If connected again,
            // the join boundary has already finalized the old session's evidence.
            if (popup && !AcceptPopup(line, connected, at)) return;
            if (disconnect && (connected || _lastDisconnectAt is null)) _lastDisconnectAt = at;
            if (journal is not null)
            {
                var code = disconnect ? CodeOf(line) : popup ? 30028 : (int?)null;
                journal.EndEvidenceRow(new(disconnect ? EndSignal.Disconnect : popup ? EndSignal.Popup : EndSignal.Menu,
                    at, connected, code, KindOf(code, line)));
            }
            if (!connected && !disconnect) return;
            RecordDetails(line, offset, stamp, record, disconnected: true);
            LeaveServer();
            return;
        }

        // A completed transfer that persisted in game mode confirms the PU survived.
        if (_pendingDisconnect is not null && PersistedInGame.IsMatch(line))
            ConfirmActivity(rowTime);
        string? detailedRegion = null;
        var shard = ExtractShard(line);
        if (shard is not null)
        {
            ConfirmActivity(rowTime);
            var changed = !string.Equals(_serverShard, shard, StringComparison.OrdinalIgnoreCase);
            if (changed) journal?.EndEvidenceRow(new(EndSignal.Boundary, ChannelTime(line, stamp)));
            _endedShard = _endedEndpoint = _endedPreviousEndpoint = null;
            ObserveChannel(line, stamp, changed && _serverShard is not null);
            if (_serverShard is not null &&
                !_serverShard.Equals(shard, StringComparison.OrdinalIgnoreCase))
            {
                RecordDetails(line, offset, stamp, record, disconnected: true);
                journal?.EndTrip();
                _fleet.Clear();
                ResetShipEvidence();
                ResetInjuries();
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

        if (live && _serverState == "connected" && _localHandle is not null &&
            BlueprintReceived is not null && stamp is { } receivedAt &&
            BlueprintReceipt.Observe(ref _blueprintHeader, line, receivedAt) is { } receipt)
            BlueprintReceived(_localHandle, receipt);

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
        if (live && gameEvent is { Type: not FleetEventType.ItemCollected, Harvested: not null } && _localHandle is not null)
            ObservePickup(gameEvent with { Player = _localHandle });
        if (gameEvent?.Type is FleetEventType.PearlPickup or FleetEventType.GunPickup or FleetEventType.DrinkPickup or
            FleetEventType.ItemCollected)
        {
            if (live) ObservePickup(gameEvent);
            return;
        }
        if (gameEvent?.Type is FleetEventType.TierOneInjury or FleetEventType.MedBedSurgery)
        {
            if (live) ObserveTreatment(gameEvent);
            return;
        }
        if (live && _serverState == "connected" && _localHandle is not null &&
            gameEvent?.Type is FleetEventType.FatalCollision or FleetEventType.PlayerStoppedDrivingShip)
            ObserveCrashEvidence(gameEvent, line, _localHandle);
        if (live && journal is not null && _serverState == "connected" && _localHandle is not null &&
            stamp is { } loggedAt)
        {
            if (gameEvent?.Type == FleetEventType.FatalCollision && MatchesCrashVehicle(gameEvent))
                journal.Collision(gameEvent, loggedAt, ShipLabel(gameEvent.Ship));
            else if (line.Contains("<Vehicle Destroyed>", StringComparison.OrdinalIgnoreCase))
                journal.Destroyed(line, loggedAt, _collaborationSelf);
        }
        if (gameEvent?.Type == FleetEventType.FatalCollision) return;
        if (gameEvent is null)
        {
            if (live && EventParser is null && line.Contains("<FatalCollision>", StringComparison.Ordinal) &&
                _parser.LastCollisionRejection is { } reason)
                Support.IdentityGateJournal.Changed("fatal-collision", $"code={reason}");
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

        if (gameEvent.Type == FleetEventType.PlayerNavigationCancelled)
        {
            var instance = _lastLocalNavigation?.ShipInstanceId ??
                _fleet.Players.FirstOrDefault(p => p.Name == "LocalPlayer")?.ShipInstanceId;
            if (_localHandle is not null && gameEvent.Player == "LocalPlayer" &&
                (gameEvent.ShipInstanceId is null || gameEvent.ShipInstanceId == instance))
            {
                _lastLocalNavigation = null;
                _fleet.Apply(_quantumTravelContext.Resolve(gameEvent with { ShipInstanceId = instance }));
            }
            return;
        }

        if (gameEvent.Type == FleetEventType.PlayerOnline)
        {
            if (_localHandle is not null && (_collaborationSelf != gameEvent.PlayerId ||
                !_localHandle.Equals(gameEvent.Player, StringComparison.OrdinalIgnoreCase))) journal?.EndTrip();
            if (_localHandle is not null &&
                !_localHandle.Equals(gameEvent.Player, StringComparison.OrdinalIgnoreCase))
            {
                _fleet.Clear();
                ResetShipEvidence();
            }
            ResetInjuries();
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

        // Stop before even the detailed-record fallback can count a cancelled trip.
        if (_quantumTravelContext.IsCancelledArrival(gameEvent)) return;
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
        // The parser confirms death, rebind to a different parent and loadout before spawn completion.
        // Respawn confirms activity but stays outside the fleet update filter below.
        if (isLocalActor && gameEvent.Type == FleetEventType.PlayerRespawned)
            ConfirmActivity(rowTime);
        if (live && _serverState == "connected" && isLocalActor && gameEvent.Type == FleetEventType.PlayerDied)
            FirstDeath?.Invoke(_localHandle!);
        if (isLocalActor && gameEvent.Type is FleetEventType.PlayerDied or FleetEventType.PlayerRespawned or FleetEventType.PlayerOffline)
            ResetInjuries();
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
                _lastLocalNavigation = (gameEvent.ShipInstanceId, gameEvent.Timestamp ?? DateTimeOffset.Now, gameEvent.Vehicle);
            if ((gameEvent.Type is FleetEventType.PlayerNavigationTargetChanged or FleetEventType.PlayerControllingShip) &&
                !string.IsNullOrWhiteSpace(gameEvent.ShipInstanceId))
                _revokedShipInstances.RemoveAll(id => id.Equals(gameEvent.ShipInstanceId, StringComparison.OrdinalIgnoreCase));
            var name = GameShipNames.FindRuntimeIdentity(gameEvent.Ship);
            gameEvent = _quantumTravelContext.Resolve(gameEvent with
                { Ship = name?.RuntimeId ?? name?.EnglishName ?? gameEvent.Ship });
        }

        // FleetState keeps the number so the same target stays one journey; records and
        // history get the name as far as the log has given one.
        var named = NameQuantumTarget(gameEvent);
        if (isLocalActor) RecordDetails(line, offset, stamp, record, named);

        // Local history uses the same parsed event, including one-shot life evidence.
        // It does not widen the existing public snapshot/ship-owner policy.
        if (_localHandle is not null &&
            (gameEvent.Player.Equals("LocalPlayer", StringComparison.OrdinalIgnoreCase) ||
             gameEvent.Player.Equals(_localHandle, StringComparison.OrdinalIgnoreCase)))
            Record(named);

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

        // Only accepted local activity counts. Control release, channel teardown,
        // generic HUD messages and unowned arrivals are not proof of a live PU.
        if (gameEvent.Type is FleetEventType.PlayerControllingShip or FleetEventType.PlayerNavigationTargetChanged ||
            (gameEvent.Type == FleetEventType.PlayerLocationChanged &&
             gameEvent.LocationEvidence is "Location inventory context" or "Explicit player location" or "Quantum arrival"))
            ConfirmActivity(rowTime);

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
        ReleaseStaleLocalInstance(gameEvent);
        _fleet.Apply(gameEvent with { Player = "LocalPlayer",
            Ship = shipName?.RuntimeId ?? shipName?.EnglishName ?? gameEvent.Ship });

        // Keep the original instance-evidence time for FleetPlayer's LastKnown
        // fallback. Snapshot refreshes and unrelated events cannot renew it.
        var player = _fleet.Players.FirstOrDefault(p => p.Name == "LocalPlayer");
        if (player?.ShipInstanceId is { } shipId && player.LastShipInstanceSeenAt is { } seenAt)
        {
            var vehicle = _localShipEvidence.GetValueOrDefault(shipId).Vehicle;
            // Only a control signal that FleetState actually accepted may rewrite the full vehicle name.
            if (gameEvent.ShipInstanceId == shipId && gameEvent.Type is FleetEventType.PlayerShipControlSignal
                or FleetEventType.PlayerControllingShip or FleetEventType.PlayerNavigationTargetChanged &&
                SameShipModel(player.Ship, VehicleModel(gameEvent.Vehicle)))
                vehicle = gameEvent.Vehicle;
            _localShipEvidence[shipId] = (seenAt, vehicle);
        }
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

    // A channel join names only a model. FleetState then switches the model but keeps the old instance, and
    // refuses the explicit driver event of the new ship. When the current instance's own vehicle name belongs to
    // another model than the confirmed ship, that instance is stale: drop it so the explicit event can replace it.
    private void ReleaseStaleLocalInstance(FleetEvent e)
    {
        if (e.Type != FleetEventType.PlayerControllingShip || e.Vehicle is null || e.ShipInstanceId is not { } incoming) return;
        var player = _fleet.Players.FirstOrDefault(p => p.Name == "LocalPlayer");
        if (player?.ShipInstanceId is not { } old || old.Equals(incoming, StringComparison.OrdinalIgnoreCase)) return;
        if (!_localShipEvidence.TryGetValue(old, out var proof) || proof.Vehicle is null) return;
        if (SameShipModel(player.Ship, VehicleModel(proof.Vehicle)) ||
            !SameShipModel(player.Ship, VehicleModel(e.Vehicle))) return;
        player.ShipInstanceId = null;
        if (old.Equals(player.LastKnownShipInstanceId, StringComparison.OrdinalIgnoreCase)) player.LastKnownShipInstanceId = null;
        _localShipEvidence.Remove(old);
    }

    private static string? VehicleModel(string? vehicle)
    {
        if (string.IsNullOrWhiteSpace(vehicle)) return null;
        var cut = vehicle.LastIndexOf('_');
        return cut > 0 && vehicle[(cut + 1)..].All(char.IsDigit) ? vehicle[..cut] : vehicle;
    }

    // Unknown or unrecognised names are not a mismatch (accepted trade-off, same as an unknown own ship).
    private static bool SameShipModel(string? current, string? other)
    {
        if (string.IsNullOrWhiteSpace(current) || string.IsNullOrWhiteSpace(other) ||
            current.Equals("Unknown", StringComparison.OrdinalIgnoreCase)) return true;
        var a = GameShipNames.FindRuntimeIdentity(current)?.RuntimeId ?? current;
        var b = GameShipNames.FindRuntimeIdentity(other)?.RuntimeId ?? other;
        return a.Equals(b, StringComparison.OrdinalIgnoreCase);
    }

    private bool MatchesCrashVehicle(FleetEvent collision)
    {
        if (collision.Ship is { } model && IsKnownNonShip(model))
        {
            Support.IdentityGateJournal.Changed("fatal-collision", "code=non-ship-vehicle");
            return false;
        }
        if (collision.Vehicle is null || collision.ShipInstanceId is not { } id ||
            _revokedShipInstances.Contains(id, StringComparer.OrdinalIgnoreCase)) return false;
        var player = _fleet.Players.FirstOrDefault(p => p.Name == "LocalPlayer");
        if (player?.ShipInstanceId is { } current && !_revokedShipInstances.Contains(current, StringComparer.OrdinalIgnoreCase))
            return current == id && _localShipEvidence.GetValueOrDefault(current).Vehicle == collision.Vehicle &&
                   SameShipModel(player.Ship, VehicleModel(collision.Vehicle));

        // Channel names alone cannot identify an instance. Bound fallbacks as for quantum arrivals.
        if (collision.Timestamp is { } at)
        {
            if (_lastLocalNavigation is { Vehicle: { } vehicle } nav && IsRecentShipEvidence(nav.SeenAt, at))
                return vehicle == collision.Vehicle;
            if (player?.LastKnownShipInstanceId is { } last && !_revokedShipInstances.Contains(last, StringComparer.OrdinalIgnoreCase) &&
                _localShipEvidence.TryGetValue(last, out var proof) && IsRecentShipEvidence(proof.SeenAt, at))
                return last == id && proof.Vehicle == collision.Vehicle;
        }
        return true;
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
               _localShipEvidence.TryGetValue(shipId, out var proof) &&
               IsRecentShipEvidence(proof.SeenAt, timestamp)) return true;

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
        _quantumTravelContext.ClearActiveRoute();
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

    private void ResetShipEvidence()
    {
        _crashEvidence.Clear();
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
            player?.NavigationTarget is { } target && target != "None" ? NamedQuantumTarget(target) ?? target : null);
        var shipDisplay = local.Type is FleetEventType.PlayerEnteredShip or FleetEventType.PlayerExitedShip or
            FleetEventType.PlayerControllingShip or FleetEventType.PlayerStoppedDrivingShip ? ShipLabel(local.Ship) : null;
        if (title.Length != 0) journal.Record(local, new(Support.LocalGameEventJournal.Classify(local.Type),
            local.Type.ToString(), title, Support.LocalGameEventPresentation.Detail(local), local.LifeContext, shipDisplay,
            DisplayPlayer: _localHandle), LocationLabel);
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
        if (QuantumPointNumber.Is(raw)) return QuantumPointNumber.UnknownChinese;
        var name = LocationNames.Value.Find(raw);
        return name?.ChineseName ?? name?.EnglishName ?? raw;
    }

    private string? NamedQuantumTarget(string? target) => QuantumPointNumber.Is(target)
        ? _quantumPoints.Find(target, LocationNames.Value.Find) : target;

    private FleetEvent NameQuantumTarget(FleetEvent e) =>
        NamedQuantumTarget(e.NavigationTarget) is { } name && name != e.NavigationTarget
            ? e with { NavigationTarget = name } : e;

    internal GameLogSessionSnapshot Snapshot(DateTimeOffset now)
    {
        ExpirePendingDisconnect(now);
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
                ArrivalTargetCode = NamedQuantumTarget(player?.ArrivalTargetCode) },
            ship);
    }

    // Join PU carries address/port, not the disconnect's connection/session.
    // Keep endpoints local and discard the old binding on an Update-only switch.
    private static readonly Regex JoinEndpoint = new(
        @"\baddress\[(?<host>[^\]]+)\].*?\bport\[(?<port>\d+)\]", Options, TimeSpan.FromMilliseconds(100));
    private static readonly Regex RemoteEndpoint = new(
        @"\bremoteAddr=""?(?<endpoint>[^\s""]+)", Options, TimeSpan.FromMilliseconds(100));
    private static readonly Regex DisconnectShard = new(
        @"\bshard(?:\[|=""?)(?<id>[a-z0-9_-]+)", Options, TimeSpan.FromMilliseconds(100));
    private static readonly Regex PersistedInGame = new(
        @"^\s*(?:<\d{4}-\d\d-\d\dT[^>]+>\s*)?(?:\[\w+\]\s*)?<Change Server End>.*?IsPersistedInGameMode\[1\]",
        Options, TimeSpan.FromMilliseconds(100));

    private static DateTimeOffset ChannelTime(string line, DateTimeOffset? stamp) =>
        stamp ?? RegexLogEventParser.ParseTimestamp(line) ?? DateTimeOffset.UtcNow;

    private void ObserveChannel(string line, DateTimeOffset? stamp, bool switched)
    {
        var endpoint = JoinEndpoint.Match(line);
        var next = endpoint.Success ? endpoint.Groups["host"].Value + ":" + endpoint.Groups["port"].Value : null;
        if (switched || (next is not null && _channelEndpoint is not null && next != _channelEndpoint))
        {
            if (!switched) journal?.EndEvidenceRow(new(EndSignal.Boundary, ChannelTime(line, stamp)));
            _previousEndpoint = _channelEndpoint;
            _channelEndpoint = null;
            _switchedAt = ChannelTime(line, stamp);
            _pendingDisconnect = null;
        }
        if (next is not null) _channelEndpoint = next;
    }

    private bool AcceptPopup(string line, bool connected, DateTimeOffset at)
    {
        var remote = RemoteEndpoint.Match(line);
        var shard = DisconnectShard.Match(line);
        if (shard.Success && !shard.Groups["id"].Value.Equals(_serverShard ?? _endedShard,
            StringComparison.OrdinalIgnoreCase)) return false;
        if (remote.Success) return remote.Groups["endpoint"].Value == (_channelEndpoint ?? _endedEndpoint);
        return !connected || _lastDisconnectAt is not { } previous || at - previous > SwitchWindow;
    }

    private bool AcceptDisconnect(string line, DateTimeOffset? stamp, long offset, bool record)
    {
        var shard = DisconnectShard.Match(line);
        if (shard.Success && !shard.Groups["id"].Value.Equals(_serverShard ?? _endedShard, StringComparison.OrdinalIgnoreCase))
            return false;
        var remote = RemoteEndpoint.Match(line);
        var endpoint = remote.Groups["endpoint"].Value;
        if (_serverState == "notConnected" && remote.Success &&
            (_endedEndpoint is not null ? endpoint != _endedEndpoint : endpoint == _endedPreviousEndpoint)) return false;
        if (remote.Success && _channelEndpoint is not null && endpoint != _channelEndpoint) return false;
        if (_switchedAt is not { } switched) return true;
        if (remote.Success && endpoint == _previousEndpoint && endpoint != _channelEndpoint) return false;
        if (!line.Contains("cause=30076", StringComparison.OrdinalIgnoreCase) &&
            !line.Contains("cause=30010", StringComparison.OrdinalIgnoreCase)) return true;

        var at = ChannelTime(line, stamp);
        var elapsed = at - switched;
        if (elapsed < TimeSpan.Zero) return false;
        // Both teardown rows can follow a switch. A distinct confirmed endpoint
        // or explicit shard is decisive; bound the ambiguous case to 30 seconds.
        if (shard.Success || (remote.Success && endpoint == _channelEndpoint && endpoint != _previousEndpoint) ||
            elapsed >= SwitchWindow) return true;

        if (_pendingDisconnect is not { } pending || at > pending.At)
            _pendingDisconnect = (at, offset, record, CodeOf(line));
        return false;
    }

    private void ConfirmActivity(DateTimeOffset? at)
    {
        if (_pendingDisconnect is { } pending && at >= pending.At)
            _pendingDisconnect = null;
    }

    internal void ExpirePendingDisconnect(DateTimeOffset now)
    {
        if (_pendingDisconnect is not { } pending || _switchedAt is not { } switched ||
            now - switched < SwitchWindow) return;
        journal?.EndEvidenceRow(new(EndSignal.Disconnect, pending.At, _serverState == "connected",
            pending.Code, pending.Code is null ? null : "unknown"));
        RecordDetails(string.Empty, pending.Offset, pending.At, pending.Record, disconnected: true);
        _lastDisconnectAt = pending.At;
        LeaveServer();
    }

    private void LeaveServer()
    {
        if (_serverState == "connected" && journal is not null)
        {
            _endedShard = _serverShard;
            _endedEndpoint = _channelEndpoint;
            _endedPreviousEndpoint = _previousEndpoint;
        }
        journal?.EndTrip();
        ContractCollaboration?.InvalidateTiming();
        _channelEndpoint = _previousEndpoint = null;
        _switchedAt = null;
        _pendingDisconnect = null;
        _serverShard = null;
        _serverState = "notConnected";
        _serverRegion = null;
        _publishedServerShard = null;
        _fleet.Clear();
        ResetShipEvidence();
        ResetInjuries();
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
