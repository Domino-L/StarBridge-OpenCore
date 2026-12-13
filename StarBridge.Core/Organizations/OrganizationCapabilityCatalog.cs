using StarBridge.Core.Fleets;

namespace StarBridge.Core.Organizations;

public static class OrganizationCapabilityCatalog
{
    public const string ManageAnnouncements = FleetPermissionPolicy.ManageAnnouncements;
    public const string ViewAudit = "audit.view";
    public const string ManageRoles = "organization.roles.manage";
    public const string ManageRally = "rally.manage";
    public static IReadOnlyList<string> Legacy { get; } = Array.AsReadOnly(new[] { ManageAnnouncements, ViewAudit, ManageRoles });
    public const string CreatePolls = "polls.create";
    public const string CreateEvents = "events.create";
    public static IReadOnlyList<string> Activities { get; } = Array.AsReadOnly(new[] { CreatePolls, CreateEvents });
    public static IReadOnlyList<string> Version2 { get; } = Array.AsReadOnly(new[] { ManageAnnouncements, ViewAudit, ManageRoles, ManageRally });
    public static IReadOnlyList<string> Implemented { get; } = Array.AsReadOnly(Version2.Concat(Activities).ToArray());
    public static bool IsSupported(string capability) => Implemented.Contains(capability, StringComparer.Ordinal);
}
