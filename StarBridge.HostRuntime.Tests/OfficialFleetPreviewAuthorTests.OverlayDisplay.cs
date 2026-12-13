using System.Net;
using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Communities;
using StarBridge.HostRuntime.Overlay;

internal static partial class OfficialFleetPreviewAuthorTests
{
    private static JsonElement OverlayChatQuery(Fixture fixture, JsonElement opened) =>
        opened.GetProperty("authorIdentitySchemaVersion").GetInt32() == 1
            ? JsonSerializer.SerializeToElement(new { schemaVersion = 1, sourceRef = Source, action = "chat", targetRef = fixture.Target,
                after = 0, before = 0, authorIdentitySchemaVersion = 1, observeMessageRefs = Array.Empty<string>() })
            : JsonSerializer.SerializeToElement(new { schemaVersion = 1, sourceRef = Source, action = "chat", targetRef = fixture.Target, after = 0, before = 0 });

    private static InformationOverlayCommunityContent ProjectOverlayChat(OfficialFleetOverlayChat chat) =>
        ScmAccountBridgeHost.ProjectOverlayFleetCommunication(new("fleet", "Main fleet", []),
            JsonSerializer.SerializeToElement(new { current = (object?)null }), chat);

    private static void ExpectOverlayAuthor(InformationOverlayCommunityContent content, string callsign, string state)
    {
        var message = content.Messages.Single();
        Check(message.SenderCallsign == callsign && message.AuthorDisplay == state && message.AuthorValidUntil is null,
            "Fleet author projection: " + state);
        Check(!JsonSerializer.SerializeToElement(message).TryGetProperty("AuthorDisplay", out _), "Display marker stays native.");
    }

    internal static async Task OverlayChatAuthorDisplay()
    {
        using var fixture = new Fixture();
        var opened = await fixture.Open();
        JsonElement Query() => OverlayChatQuery(fixture, opened);

        async Task Expect(string callsign, string state)
        {
            var chat = await fixture.Host.ReadOverlayOfficialFleetChatAsync(fixture.Owner, Query(), default);
            ExpectOverlayAuthor(ProjectOverlayChat(chat), callsign, state);
        }

        fixture.Handler.Hold = true;
        var firstDisplay = Expect("Preview fixture", "current");
        try
        {
            await fixture.Handler.Started.Task.WaitAsync(TimeSpan.FromSeconds(3));
            Check(!firstDisplay.IsCompleted, "No overlay chat page is produced before the batch author read returns.");
        }
        finally
        {
            fixture.Handler.Hold = false;
            fixture.Handler.Release.TrySetResult();
        }
        await firstDisplay;
        var proof = (await fixture.Success(Query())).GetProperty("messages")[0];
        Check(proof.GetProperty("authorIdentityState").GetString() == "visible" &&
            proof.GetProperty("authorIdentityVersion").GetString() == Version &&
            proof.GetProperty("identityObservedAtUtc").GetDateTimeOffset() == fixture.Handler.Clock.Now &&
            proof.GetProperty("identityValidUntilUtc").GetDateTimeOffset() == fixture.Handler.Clock.Now.AddSeconds(5),
            "Flutter retains the original proof and deadline.");

        fixture.Handler.Clock.Now = fixture.Handler.Clock.Now.AddSeconds(6);
        // An outage is not an author change: the remembered display name stays.
        fixture.Handler.Status = HttpStatusCode.ServiceUnavailable;
        await Expect("Preview fixture", "remembered");
        fixture.Handler.Status = HttpStatusCode.OK;
        // 调度 11-30: unavailable (withdrawn, banned, deleted) is a privacy promise and
        // clears the remembered name like hidden; it replaces D289 known limitation 1.
        fixture.Handler.AuthorState = "unavailable";
        await Expect("", "none");
        proof = (await fixture.Success(Query())).GetProperty("messages")[0];
        Check(proof.GetProperty("authorIdentityState").GetString() == "unavailable" &&
            proof.GetProperty("identityValidUntilUtc").ValueKind == JsonValueKind.Null &&
            proof.GetProperty("senderCallsign").GetString() == "", "Remembered names never become Flutter proof.");

        fixture.Handler.AuthorState = "hidden";
        await Expect("", "none");
        fixture.Handler.AuthorState = "unavailable";
        await Expect("", "none");

        fixture.Handler.AuthorState = "visible";
        await Expect("Preview fixture", "current");
        fixture.Handler.HideChatAuthors = true;
        opened = await fixture.Open();
        Check(opened.GetProperty("authorIdentitySchemaVersion").GetInt32() == 0, "Open confirms the author capability was withdrawn.");
        await Expect("", "none");
        fixture.Handler.HideChatAuthors = false;
        opened = await fixture.Open();
        fixture.Handler.AuthorState = "unavailable";
        await Expect("", "none");

        fixture.Handler.AuthorState = "visible";
        var lastChat = await fixture.Host.ReadOverlayOfficialFleetChatAsync(fixture.Owner, Query(), default);
        var pending = ProjectOverlayChat(lastChat);
        ExpectOverlayAuthor(pending, "Preview fixture", "current");
        var generation = fixture.Host.Generation;
        await fixture.Host.LogoutAsync(fixture.Owner, default);
        Check(fixture.Host.Generation > generation && fixture.Host.CurrentContext is null,
            "Host logout advances the live session generation.");
        ExpectOverlayAuthor(pending, "", "none");

        var organizationMessage = ScmAccountBridgeHost.ProjectOverlayCommunityChatMessage(JsonSerializer.SerializeToElement(new
        {
            sequence = 2L, senderCallsign = "Organization pilot", senderGameId = "fixture", text = "Organization chat",
            createdAt = fixture.Handler.Clock.Now, isSystem = false, isSelf = false, hasAttachment = true
        }));
        Check(organizationMessage is { SenderCallsign: "Organization pilot", SenderGameId: "fixture",
            AuthorDisplay: null, AuthorValidUntil: null, AttachmentKind: "attachment", IsSelf: false },
            "Organization chat keeps its existing name and attachment projection.");
    }

    internal static async Task OverlayChatAuthorRevokedBeforePublication()
    {
        using var fixture = new Fixture();
        var opened = await fixture.Open();
        var chat = await fixture.Host.ReadOverlayOfficialFleetChatAsync(fixture.Owner, OverlayChatQuery(fixture, opened), default);
        var pending = ProjectOverlayChat(chat);
        ExpectOverlayAuthor(pending, "Preview fixture", "current");

        fixture.Handler.HideChatAuthors = true;
        var withdrawn = await fixture.Open();
        Check(withdrawn.GetProperty("authorIdentitySchemaVersion").GetInt32() == 0, "Open withdraws author projection in the same session.");
        ExpectOverlayAuthor(pending, "", "none");
        ExpectOverlayAuthor(ProjectOverlayChat(chat), "", "none");

        fixture.Handler.HideChatAuthors = false;
        opened = await fixture.Open();
        ExpectOverlayAuthor(pending, "", "none");
        fixture.Handler.AuthorState = "unavailable";
        var next = await fixture.Host.ReadOverlayOfficialFleetChatAsync(fixture.Owner, OverlayChatQuery(fixture, opened), default);
        ExpectOverlayAuthor(ProjectOverlayChat(next), "", "none");
    }

    internal static async Task OverlayChatAuthorHiddenInDetail()
    {
        using var fixture = new Fixture();
        var query = OverlayChatQuery(fixture, await fixture.Open());
        var initial = await fixture.Host.ReadOverlayOfficialFleetChatAsync(fixture.Owner, query, default);
        ExpectOverlayAuthor(ProjectOverlayChat(initial), "Preview fixture", "current");
        var messageRef = initial.Page.GetProperty("messages")[0].GetProperty("messageRef").GetString();
        fixture.Handler.Hold = true;
        var earlierVisible = fixture.Host.ReadOverlayOfficialFleetChatAsync(fixture.Owner, query, default);
        try
        {
            await fixture.Handler.Started.Task.WaitAsync(TimeSpan.FromSeconds(3));
            fixture.Handler.Hold = false;
            fixture.Handler.AuthorState = "hidden";
            var detail = await fixture.Success(new
            {
                schemaVersion = 1, sourceRef = Source, action = "chatDetail", targetRef = fixture.Target, messageRef, offset = 0,
                authorIdentitySchemaVersion = 1, expectedAuthorIdentityVersion = Version
            });
            Check(detail.GetProperty("author").GetProperty("identityState").GetString() == "hidden", "Details return an explicit hidden observation.");
            // An outage neither clears nor refreshes the name, so only the detail's
            // hidden observation can explain an empty name here.
            fixture.Handler.Status = HttpStatusCode.ServiceUnavailable;
            var next = await fixture.Host.ReadOverlayOfficialFleetChatAsync(fixture.Owner, query, default);
            fixture.Handler.Status = HttpStatusCode.OK;
            ExpectOverlayAuthor(ProjectOverlayChat(next), "", "none");
        }
        finally
        {
            fixture.Handler.Release.TrySetResult();
        }
        ExpectOverlayAuthor(ProjectOverlayChat(await earlierVisible), "", "none");
        var subsequent = await fixture.Host.ReadOverlayOfficialFleetChatAsync(fixture.Owner, query, default);
        ExpectOverlayAuthor(ProjectOverlayChat(subsequent), "", "none");
    }
}
