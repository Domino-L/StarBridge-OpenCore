namespace StarBridge.Core.Organizations;

public static class OrganizationRankPermissions
{
    public static IReadOnlyList<OrganizationRankPermission> Defaults { get; } = Array.AsReadOnly(new[]
    {
        new OrganizationRankPermission(2, true, false, true), new(3, true, false, true),
        new(4, false, false, false), new(5, false, false, false)
    });

    public static bool Valid(IReadOnlyList<OrganizationRankPermission>? rows) => rows is null ||
        rows.Count is 4 or 5 && rows.All(r => r is not null && r.RankValue is >= 1 and <= 5 &&
            (r.RankValue != 1 || r is { Announcements: false, Rally: false, Audit: false })) &&
        rows.Select(r => r.RankValue).Distinct().Count() == rows.Count &&
        rows.Count(r => r.RankValue >= 2) == 4;

    public static bool AllowsActivatedLeader(OrganizationAuthorizationSnapshot policy, string capability)
    {
        var row = policy.RankPermissions?.SingleOrDefault(r => r.RankValue == 1);
        return capability switch
        {
            OrganizationCapabilityCatalog.CreatePolls => row?.Polls ?? true,
            OrganizationCapabilityCatalog.CreateEvents => row?.Events ?? true,
            _ => true
        };
    }

    public static bool Allows(OrganizationAuthorizationSnapshot policy, int rank, string capability)
    {
        var row = (policy.RankPermissions ?? Defaults).SingleOrDefault(r => r.RankValue == rank);
        return row is not null && capability switch
        {
            OrganizationCapabilityCatalog.ManageAnnouncements => row.Announcements,
            OrganizationCapabilityCatalog.CreatePolls => row.Polls ?? row.Announcements,
            OrganizationCapabilityCatalog.CreateEvents => row.Events ?? row.Announcements,
            OrganizationCapabilityCatalog.ManageRally => row.Rally,
            OrganizationCapabilityCatalog.ViewAudit => row.Audit,
            _ => false
        };
    }
}
