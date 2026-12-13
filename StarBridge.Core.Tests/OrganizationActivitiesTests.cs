using StarBridge.Core.Organizations;

namespace StarBridge.Core.Tests;

internal static class OrganizationActivitiesTests
{
    private sealed class LimitClock : TimeProvider
    {
        internal DateTimeOffset Now { get; set; } = DateTimeOffset.UnixEpoch;
        public override DateTimeOffset GetUtcNow() => Now;
    }

    internal static void PollCreationLimitAcrossScopes()
    {
        var time = new LimitClock();
        var limit = new ActivityPollCreationLimit(time);
        if (limit.Admit("viewer", "COMMUNITY", "1", "a") is not null ||
            limit.Admit("viewer", "OFFICIAL_FLEET", "1", "a") is not null ||
            limit.Admit("viewer", "COMMUNITY", "2", "b") is not null ||
            limit.Admit("viewer", "COMMUNITY", "2", "new") != 600 ||
            limit.Admit("viewer", "COMMUNITY", "1", "a") is not null ||
            limit.Admit("other", "COMMUNITY", "2", "new") is not null)
            throw new InvalidOperationException("Poll creates are limited per viewer and retries use the same scoped intent.");
        time.Now = time.Now.AddMinutes(10);
        if (limit.Admit("viewer", "COMMUNITY", "2", "new") is not null ||
            limit.Admit("viewer", "COMMUNITY", "1", "a") is not null)
            throw new InvalidOperationException("The window expires before the intent's replay retention.");
        time.Now = time.Now.AddHours(24);
        if (limit.Admit("viewer", "COMMUNITY", "1", "a") is not null ||
            limit.Admit("viewer", "COMMUNITY", "2", "new") is not null ||
            limit.Admit("viewer", "COMMUNITY", "3", "c") is not null ||
            limit.Admit("viewer", "COMMUNITY", "4", "d") != 600)
            throw new InvalidOperationException("Expired replay IDs are new intents.");
    }
    internal static void RunAll()
    {
        CapabilityCatalog();
        RankInheritanceAndLeaderOptOut();
        ExplicitGrantCeilingAndRevocation();
        PollCreationLimitAcrossScopes();
    }

    private static void CapabilityCatalog()
    {
        Check(OrganizationCapabilityCatalog.Legacy.SequenceEqual(["announcements.manage", "audit.view", "organization.roles.manage"]));
        Check(OrganizationCapabilityCatalog.Version2.SequenceEqual(["announcements.manage", "audit.view", "organization.roles.manage", "rally.manage"]));
        Check(OrganizationCapabilityCatalog.Implemented.SequenceEqual(
            ["announcements.manage", "audit.view", "organization.roles.manage", "rally.manage", "polls.create", "events.create"]));
    }

    private static void RankInheritanceAndLeaderOptOut()
    {
        var rows = OrganizationRankPermissions.Defaults;
        var policy = new OrganizationAuthorizationSnapshot(OrganizationPolicyReadState.Available, 0, RankPermissions: rows);
        foreach (var capability in OrganizationCapabilityCatalog.Activities)
        foreach (var row in rows)
            Check(OrganizationRankPermissions.Allows(policy, row.RankValue, capability) == row.Announcements);

        var context = MemberContext(rank: 1);
        var leaderDecision = OrganizationAuthorizationPolicy.EvaluateUse(context, OrganizationCapabilityCatalog.CreatePolls);
        if (leaderDecision.Outcome != OrganizationAuthorizationOutcome.Allowed)
            throw new InvalidOperationException($"Activated leader decision: {leaderDecision.Outcome} {leaderDecision.Reason}");
        Check(Allowed(context, OrganizationCapabilityCatalog.CreatePolls));
        Check(Allowed(context, OrganizationCapabilityCatalog.CreateEvents));
        var changed = context with { Policy = context.Policy with
        {
            RankPermissions = [new(1, false, false, false, Polls: false), .. rows]
        } };
        Check(!Allowed(changed, OrganizationCapabilityCatalog.CreatePolls));
        Check(Allowed(changed, OrganizationCapabilityCatalog.CreateEvents));
        Check(Allowed(changed, OrganizationCapabilityCatalog.ManageAnnouncements));
    }

    private static void ExplicitGrantCeilingAndRevocation()
    {
        var context = MemberContext(rank: 6);
        OrganizationCapabilityPermission[] announcement = [new(OrganizationCapabilityCatalog.ManageAnnouncements, true, false)];
        var role = new OrganizationRoleDefinition("synthetic-role", context.Actor.Scope, 1, 1, true, announcement);
        var activation = context.Policy.Activations!.Single();
        var grant = new OrganizationGrant("synthetic-grant", 1, context.Actor.Scope, context.Actor.Subject,
            context.Actor.MembershipEpoch, role.Key, 1, announcement, RootActivationId: activation.Id, RootActivationVersion: 1);
        var assigned = context with { Policy = context.Policy with { Roles = [role], Grants = [grant] } };
        foreach (var id in OrganizationCapabilityCatalog.Activities)
        {
            Check(Allowed(assigned, id));
            Check(!Allowed(assigned with { Policy = assigned.Policy with { Grants = [grant with { ExplicitActivityCeiling = true }] } }, id));
            Check(!Allowed(assigned with { Policy = assigned.Policy with { Grants = [grant with { Revoked = true }] } }, id));
            Check(!Allowed(assigned with { Policy = assigned.Policy with { Roles = [role with
            {
                Permissions = [.. announcement, new(id, false, false)]
            }] } }, id));
        }
    }

    private static OrganizationAuthorizationContext MemberContext(int rank)
    {
        var now = DateTimeOffset.UnixEpoch.AddDays(1);
        var scope = new OrganizationAuthorizationScope("synthetic", 1, "FIXTURE");
        OrganizationMembershipEvidence Member(string name) => new(OrganizationMembershipState.Current,
            name, scope, name + "-epoch", now, now.AddSeconds(30), "synthetic");
        OrganizationRootEligibilityEvidence Proof(OrganizationMembershipEvidence member, int value) => new(
            value == 1 ? OrganizationRootEligibilityState.Eligible : OrganizationRootEligibilityState.Ineligible,
            OrganizationRankAuthority.Basis, member.Subject, scope, member.MembershipEpoch, OrganizationRankAuthority.Definition,
            now, now.AddSeconds(30), value);
        var issuer = Member("issuer");
        var actor = rank == 1 ? issuer : Member("actor");
        var activation = new OrganizationRootActivation("synthetic-activation", 1, issuer.Subject, issuer.MembershipEpoch,
            OrganizationRankAuthority.Basis, OrganizationRankAuthority.Definition);
        return new(actor, Proof(actor, rank), new(OrganizationPolicyReadState.Available, 0, scope, [activation], [], []),
            now, rank == 1 ? [] : [issuer], rank == 1 ? [] : [Proof(issuer, 1)]);
    }

    private static bool Allowed(OrganizationAuthorizationContext context, string capability) =>
        OrganizationAuthorizationPolicy.EvaluateUse(context, capability).Outcome == OrganizationAuthorizationOutcome.Allowed;

    private static void Check(bool value, [System.Runtime.CompilerServices.CallerLineNumber] int line = 0)
    {
        if (!value) throw new InvalidOperationException($"Organization activities authorization regression (line {line}).");
    }
}
