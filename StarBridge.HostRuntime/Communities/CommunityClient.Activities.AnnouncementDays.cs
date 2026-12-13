using System.Globalization;
using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace StarBridge.HostRuntime.Communities;

internal sealed partial class CommunityClient
{
    internal const string AnnouncementDaysCapability = "officialFleet.announcementDays";
    private const string AnnouncementDaysField = "announcementDays";
    private const string AnnouncementDaysPath = NativeActivitiesPath + "/announcement-days";

    private sealed record RelatedDayDates(string StartsOn, string? EndsOn, string? Label);
    private sealed record AnnouncementDay(string Id, string Revision, RelatedDayDates Dates);
    private sealed record VerifiedAnnouncement(string Id, string Revision, string Title);
    private sealed record AnnouncementVerification(VerifiedAnnouncement? Item, DateTimeOffset Expires, long Epoch);

    private readonly SemaphoreSlim _announcementVerificationGate = new(1);
    private readonly Dictionary<(string Owner, string ScopeId), AnnouncementVerification> _announcementVerifications = new();
    private long _announcementVerificationEpoch;

    private static string? DayText(JsonElement value, int max, bool allowEmpty = false) =>
        value.ValueKind == JsonValueKind.String && value.GetString() is { } text &&
        text.Length <= max && (allowEmpty || text.Length > 0) && !text.Any(char.IsControl) ? text : null;

    private static bool TryRelatedDayDates(JsonElement row, out RelatedDayDates dates)
    {
        dates = null!;
        if (row.ValueKind != JsonValueKind.Object ||
            !row.TryGetProperty("startsOn", out var start) || !row.TryGetProperty("endsOn", out var end) ||
            !row.TryGetProperty("label", out var label)) return false;
        var startsOn = DayText(start, 10);
        var endsOn = DayText(end, 10);
        var caption = DayText(label, 40, allowEmpty: true);
        if (!DateOnly.TryParseExact(startsOn, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var from) ||
            end.ValueKind != JsonValueKind.Null &&
                (!DateOnly.TryParseExact(endsOn, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var to) || to < from) ||
            label.ValueKind != JsonValueKind.Null && caption is null) return false;
        dates = new(startsOn!, endsOn, caption);
        return true;
    }

    private static List<AnnouncementDay>? ParseAnnouncementDays(JsonElement rows)
    {
        if (rows.ValueKind != JsonValueKind.Array || rows.GetArrayLength() > 50) return null;
        var result = new List<AnnouncementDay>(rows.GetArrayLength());
        foreach (var row in rows.EnumerateArray())
        {
            if (!TryRelatedDayDates(row, out var dates) ||
                !row.TryGetProperty("announcementId", out var id) || DayText(id, 128) is not { } announcementId ||
                !row.TryGetProperty("itemRevision", out var revision) || DayText(revision, 64) is not { } itemRevision ||
                row.EnumerateObject().Select(field => field.Name).Distinct(StringComparer.Ordinal).Count() !=
                row.EnumerateObject().Count()) return null;
            result.Add(new(announcementId, itemRevision, dates));
        }
        return result;
    }

    private async Task<JsonElement> ProjectAnnouncementDaysAsync(JsonElement row, string bearer, Action current, CancellationToken token)
    {
        var organizations = row.GetProperty("organizations");
        if (!organizations.EnumerateArray().Any(item => item.TryGetProperty(AnnouncementDaysField, out _))) return row;
        var output = JsonNode.Parse(row.GetRawText())!.AsObject();
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
        deadline.CancelAfter(TimeSpan.FromSeconds(3));
        foreach (var (organization, index) in organizations.EnumerateArray().Select((item, index) => (item, index)))
        {
            if (!organization.TryGetProperty(AnnouncementDaysField, out var input)) continue;
            var projected = output["organizations"]![index]!.AsObject();
            if (ParseAnnouncementDays(input) is not { } days)
            {
                projected.Remove(AnnouncementDaysField);
                continue;
            }
            VerifiedAnnouncement? item = null;
            if (days.Count > 0 && organization.GetProperty("scopeType").ValueEquals("OFFICIAL_FLEET"))
            {
                try
                {
                    item = await VerifyAnnouncementDaysAsync(bearer, organization.GetProperty("scopeId").GetString()!, current, deadline.Token);
                }
                catch (OperationCanceledException) when (!token.IsCancellationRequested) { }
            }
            projected[AnnouncementDaysField] = JsonSerializer.SerializeToNode(days
                .Where(day => item is not null && day.Id == item.Id && day.Revision == item.Revision)
                .Select(day => new { announcementId = day.Id, startsOn = day.Dates.StartsOn,
                    endsOn = day.Dates.EndsOn, label = day.Dates.Label, title = item!.Title }).ToArray());
        }
        return JsonSerializer.SerializeToElement(output);
    }

    private async Task<VerifiedAnnouncement?> VerifyAnnouncementDaysAsync(string bearer, string scopeId, Action current,
        CancellationToken token)
    {
        if (!OfficialAnnouncementSource("officialFleet:" + scopeId)) return null;
        var owner = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(bearer)));
        var key = (owner, scopeId);
        await _announcementVerificationGate.WaitAsync(token);
        try
        {
            current();
            var epoch = Interlocked.Read(ref _announcementVerificationEpoch);
            var now = _targetClock.GetUtcNow();
            if (_announcementVerifications.TryGetValue(key, out var cached) && cached.Expires > now && cached.Epoch == epoch)
                return cached.Item;
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
            deadline.CancelAfter(TimeSpan.FromSeconds(2));
            VerifiedAnnouncement? verified = null;
            try
            {
                var code = "OFFICIALFLEET:" + scopeId;
                var root = await ReadOfficialAnnouncementPageEnvelopeAsync(bearer, code, 0, null, [], deadline.Token);
                var page = DecodeAnnouncementPage(root.GetProperty("page"), code, membershipVersion: 2, offset: 0, expected: null);
                if (page.Current is { ArchivedAt: null, WithdrawnAt: null } item)
                    verified = new(item.Id, item.Revision.ToString(CultureInfo.InvariantCulture), item.Title);
            }
            catch (Exception error) when (OfficialAnnouncementFailure(error) && !token.IsCancellationRequested) { }
            current();
            token.ThrowIfCancellationRequested();
            if (epoch != Interlocked.Read(ref _announcementVerificationEpoch)) return null;
            if (_announcementVerifications.Count >= 128) _announcementVerifications.Clear();
            _announcementVerifications[key] = new(verified, _targetClock.GetUtcNow().AddSeconds(60), epoch);
            return verified;
        }
        finally { _announcementVerificationGate.Release(); }
    }

    private async Task<string> UpdateOfficialAnnouncementDaysAsync(string bearer, OfficialAnnouncementIntent intent,
        OfficialAnnouncementEdit edit, OfficialWriteOutcome outcome, Action current, CancellationToken token)
    {
        var scopeId = intent.SourceRef["officialFleet:".Length..];
        var id = outcome.AnnouncementId;
        var revision = outcome.ItemRevision;
        if (intent.Action != "publish")
        {
            if (id is not null && id != edit.Item?.Id) return "failed";
            id ??= edit.Item?.Id;
        }
        if (intent.Days is not null && (id is null || revision is null))
        {
            // The original management receipt only correlates policy and timeline revisions.
            // Confirm the exact committed announcement through the same authenticated editor read.
            try
            {
                using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
                deadline.CancelAfter(TimeSpan.FromSeconds(3));
                var committed = await FetchOfficialAnnouncementEditorAsync(bearer, intent.SourceRef, edit.AccountScope, current, deadline.Token);
                if (committed.Item is not { } item || committed.TimelineRevision != outcome.Revision ||
                    committed.PolicyRevision != edit.PolicyRevision + 1 || committed.ScopeKey != edit.ScopeKey ||
                    committed.AuthorityBinding != edit.AuthorityBinding || item.Title != intent.Title ||
                    item.Content != intent.Content || id is not null && id != item.Id ||
                    intent.Action == "publish" && item.Id == edit.Item?.Id) return "failed";
                id = item.Id;
                var confirmedRevision = item.Revision.ToString(CultureInfo.InvariantCulture);
                if (revision is not null && revision != confirmedRevision) return "failed";
                revision = confirmedRevision;
            }
            catch (Exception error) when (OfficialAnnouncementFailure(error)) { return "failed"; }
        }
        return id is null ? "failed" : await WriteAnnouncementDaysAsync(bearer, scopeId, id, revision, intent.Days, current, token);
    }

    private async Task<string> WriteAnnouncementDaysAsync(string bearer, string scopeId, string announcementId,
        string? itemRevision, RelatedDayDates? days, Action current, CancellationToken token)
    {
        try
        {
            current();
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
            deadline.CancelAfter(TimeSpan.FromSeconds(3));
            deadline.Token.ThrowIfCancellationRequested();
            const string scopeType = "OFFICIAL_FLEET";
            var action = days is null ? "clear" : "save";
            object body = days is null ? new { scopeType, scopeId, announcementId } :
                new { scopeType, scopeId, announcementId, itemRevision, startsOn = days.StartsOn,
                    endsOn = days.EndsOn, label = days.Label };
            using var request = new HttpRequestMessage(HttpMethod.Post, new Uri(ActivityResourceBaseUri!, AnnouncementDaysPath + "/" + action))
            {
                Content = JsonContent.Create(body)
            };
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", bearer);
            request.Headers.CacheControl = new CacheControlHeaderValue { NoCache = true, NoStore = true };
            using var response = await _http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, deadline.Token);
            if (response.StatusCode != HttpStatusCode.OK) return "failed";
            var receipt = await ReadOfficialHangarJson(response, deadline.Token, 4096);
            return receipt.ValueKind != JsonValueKind.Object ? "failed" : days is null ? "cleared" : "saved";
        }
        catch (Exception error) when (OfficialAnnouncementFailure(error)) { return "failed"; }
    }
}
