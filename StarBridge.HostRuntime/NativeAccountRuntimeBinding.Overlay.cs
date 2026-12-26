using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime;

public sealed partial class NativeAccountRuntimeBinding
{
    private readonly object _ownershipLogGate = new();
    private (bool Bound, int? Count, bool Nightshade)? _lastOwnershipLog;

    private void LogOverlayOwnership(bool bound, IReadOnlySet<string>? items)
    {
        var count = items?.Count;
        var nightshade = items?.Contains(PointsOwnershipLog.Nightshade) == true;
        lock (_ownershipLogGate)
        {
            if (_lastOwnershipLog == (bound, count, nightshade)) return;
            _lastOwnershipLog = (bound, count, nightshade);
        }
        PointsOwnershipLog.Write(ledger: false, count, nightshade, bound);
    }

    internal sealed record OverlayAuthority(Slot Slot, bool SlotOpen, (bool Active, long Generation) Mode,
        long ControlGeneration, long AccountGeneration, bool Committed, BridgeAccountContext? Account,
        (bool Hidden, string? Revision) Visibility, bool SelfInvisible);

    public sealed class OverlayScope
    {
        private readonly NativeAccountRuntimeBinding _binding;
        private readonly OverlayAuthority _authority;

        internal OverlayScope(NativeAccountRuntimeBinding binding, OverlayAuthority authority)
        {
            _binding = binding;
            _authority = authority;
        }

        internal Slot Slot => _authority.Slot;
        internal bool Committed => _authority is { SlotOpen: true, Committed: true, Mode: (false, >= 0) };
        internal bool Owns(BridgeAccountContext account, long generation) =>
            _authority.Account == account && _authority.AccountGeneration == generation;
        public bool AllowsOnline => _authority is
            { SlotOpen: true, Mode: (false, >= 0), ControlGeneration: >= 0, Account: not null, Visibility: (false, _) };
        /// <summary>The user confirmed being invisible. Labels the own row only; nothing is sent or counted from it.</summary>
        public bool SelfInvisible => AllowsOnline && _authority.SelfInvisible;
        public bool IsCurrent => _authority == _binding.ReadOverlayAuthority();
        public IReadOnlySet<string>? ReadPointsOwnership()
        {
            var bound = AllowsOnline;
            var items = bound ? Read(owner => owner.PointsOwnership.OwnedItemIds, (IReadOnlySet<string>?)null) : null;
            _binding.LogOverlayOwnership(bound, items);
            return items;
        }

        public T Read<T>(Func<AccountBridgeRuntime, T> read, T unavailable)
        {
            if (!AllowsOnline || !IsCurrent) return unavailable;
            using var work = Slot.Work.Enter(default);
            if (work is null || !IsCurrent) return unavailable;
            var value = read(Slot.Owner);
            return work.IsCurrent && IsCurrent ? value : unavailable;
        }
    }

    public OverlayScope CaptureOverlayScope() => new(this, ReadOverlayAuthority());

    private OverlayAuthority ReadOverlayAuthority()
    {
        Slot slot;
        bool open;
        lock (_gate)
        {
            slot = _current;
            open = !_disposed && !slot.Work.IsClosed;
        }

        var runtime = _root.FirstUseMode;
        var mode = runtime?.LocalMode() ?? (false, 0L);
        var generation = slot.Owner.Generation;
        var control = runtime?.ControlGeneration ?? generation;
        var committed = runtime?.AllowsCommittedOverlayOwner(slot.Owner) ?? true;
        var account = open && mode is (false, >= 0) && committed ? slot.Owner.OverlayAccount : null;
        var visibility = account is null ? default : slot.Owner.ReadOverlayVisibility(account, generation);
        var selfInvisible = account is not null && slot.Owner.IsOverlaySelfInvisible(account, generation);
        lock (_gate)
            open = open && !_disposed && ReferenceEquals(_current, slot) && !slot.Work.IsClosed;
        return new(slot, open, mode, control, generation, committed, account, visibility, selfInvisible);
    }
}

public sealed partial class AccountBridgeRuntime
{
    internal BridgeAccountContext? OverlayAccount => _disposed ? null : _host.CurrentContext;

    internal (bool Hidden, string? Revision) ReadOverlayVisibility(BridgeAccountContext account, long generation) =>
        _presenceVisibility?.ReadOverlayVisibility(account, generation) ?? default;

    internal bool IsOverlaySelfInvisible(BridgeAccountContext account, long generation) =>
        _presenceVisibility?.IsSelfInvisible(account, generation) == true;
}
