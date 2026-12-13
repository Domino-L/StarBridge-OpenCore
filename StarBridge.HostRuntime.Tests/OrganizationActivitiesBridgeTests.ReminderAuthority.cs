using System.Net;

internal static partial class OrganizationActivitiesBridgeTests
{
    private enum AuthorityLoss { Closed, AccountDeleted, OrganizationExited }

    private static Task ReminderAuthorityRevokesOnActivityClosureAsync() => ReminderAuthorityRevokedAsync(AuthorityLoss.Closed);
    private static Task ReminderAuthorityRevokesOnAccountDeletionAsync() => ReminderAuthorityRevokedAsync(AuthorityLoss.AccountDeleted);
    private static Task ReminderAuthorityRevokesOnOrganizationExitAsync() => ReminderAuthorityRevokedAsync(AuthorityLoss.OrganizationExited);

    private static async Task ReminderAuthorityRevokedAsync(AuthorityLoss loss)
    {
        foreach (var existingJournal in new[] { false, true })
        foreach (var learnFromPreference in new[] { false, true })
        {
            using var fixture = new Fixture();
            var clock = fixture.ActivityClock;
            var reads = 0;
            var presented = 0;
            var revoked = false;
            fixture.Host.ConfigureActivityReminders(fixture.DataRoot, () => true, (_, _) =>
            {
                presented++;
                return Task.CompletedTask;
            });
            var scopeRef = await fixture.OpenAsync();
            var page = new { schemaVersion = 1, scopeRef };
            var setting = new { schemaVersion = 1, scopeRef, pollId = PollId, enabled = false };
            fixture.Wire.Reply = request =>
            {
                Check(request.Method == HttpMethod.Get && request.RequestUri!.AbsolutePath == ActivityPath,
                    "reminder authority uses the activity GET");
                reads++;
                if (!revoked) return Response(PollActivityRead(false, serverTime: clock.GetUtcNow(),
                    closesAt: PollTime.AddHours(2)));
                return loss switch
                {
                    AuthorityLoss.Closed => Response(new { code = "ACTIVITIES_UNAVAILABLE" }, HttpStatusCode.ServiceUnavailable),
                    AuthorityLoss.AccountDeleted => Response(null, HttpStatusCode.Unauthorized),
                    _ => Response(PollActivityRead(false, member: false))
                };
            };
            Ok(await fixture.DispatchAsync(Read, page));
            Check(clock.TimerArmed && !File.Exists(ReminderFile(fixture)), "an authorized poll schedules a reminder without a journal");
            if (existingJournal)
            {
                Ok(await fixture.DispatchAsync(SetReminder, new { schemaVersion = 1, scopeRef, pollId = PollId, enabled = true }));
                clock.Advance(TimeSpan.FromMinutes(1));
            }
            var prior = existingJournal ? File.ReadAllBytes(ReminderFile(fixture)) : null;
            var originalReads = reads;
            var timers = clock.TimerCreations;
            revoked = true;

            if (learnFromPreference)
                Error(await fixture.DispatchAsync(SetReminder, setting), "activities.reminderUnavailable");
            else if (loss == AuthorityLoss.OrganizationExited)
                Check(Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef,
                    pollHistory = new { createdAt = PollTime, pollId = PollId } })).GetProperty("organizations").GetArrayLength() == 0,
                    "the explicit empty continuation revokes the previously visible organization");
            else
                Error(await fixture.DispatchAsync(Read, page), loss == AuthorityLoss.Closed ? "activities.unavailable" : "activities.unauthenticated");

            Check(reads == originalReads + 1, "the request that learns of revocation sends exactly one GET");
            Error(await fixture.DispatchAsync(SetReminder, setting), "activities.reminderUnavailable");
            clock.Advance(TimeSpan.FromHours(1));
            Check(reads == originalReads + 1 && !clock.TimerArmed && clock.TimerCreations == timers && presented == 0,
                "after revocation there are no more reads, armed timers or deliveries");
            Check(prior is null ? !File.Exists(ReminderFile(fixture)) : File.ReadAllBytes(ReminderFile(fixture)).SequenceEqual(prior),
                "revocation cannot create or alter the reminder journal");
        }
    }
}
