internal sealed record RollbackRequest(
    string Name, string Method, string Path, string? ActivityVersion, string? ContentType, string? Body)
{
    internal const string SourceRef = "officialFleet:7";
    internal const string RoleKey = "fixture-role";
    internal const string Activation = "fixture-activation";
    internal const string Epoch = "fixture-membership-epoch";
    internal const long Revision = 2;
    internal static readonly string Target = "scm-v1:" + new string('b', 64);
    internal const string OrdinaryId = "report:fixture-ordinary:submitted";
    internal const string ActivityId = "activity:fixture-visible";
}
