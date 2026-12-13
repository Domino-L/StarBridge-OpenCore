namespace StarBridge.Core.Organizations;

public static class OrganizationActivityPermissions
{
    public static OrganizationCapabilityPermission? Find(
        IReadOnlyList<OrganizationCapabilityPermission> permissions, string capability)
    {
        var explicitPermission = permissions.SingleOrDefault(row => row.Capability == capability);
        if (explicitPermission is not null || !OrganizationCapabilityCatalog.Activities.Contains(capability))
            return explicitPermission;
        var inherited = permissions.SingleOrDefault(row => row.Capability == OrganizationCapabilityCatalog.ManageAnnouncements);
        return inherited is null ? null : inherited with { Capability = capability };
    }

    public static OrganizationCapabilityPermission? FindCeiling(OrganizationGrant grant, string capability) =>
        grant.ExplicitActivityCeiling == true
            ? grant.Ceiling.SingleOrDefault(row => row.Capability == capability)
            : Find(grant.Ceiling, capability);

    public static IReadOnlyList<OrganizationCapabilityPermission> Project(
        IReadOnlyList<OrganizationCapabilityPermission> permissions, bool activities) =>
        activities
            ? permissions.Where(row => !OrganizationCapabilityCatalog.Activities.Contains(row.Capability))
                .Concat(OrganizationCapabilityCatalog.Activities.Select(id => Find(permissions, id) ?? new(id, false, false)))
                .OrderBy(row => row.Capability, StringComparer.Ordinal).ToArray()
            : permissions.Where(row => !OrganizationCapabilityCatalog.Activities.Contains(row.Capability)).ToArray();
}
