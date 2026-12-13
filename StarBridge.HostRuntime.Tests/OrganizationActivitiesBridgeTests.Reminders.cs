using System.Net;
using System.Reflection;
using System.Text.Json;
using StarBridge.HostRuntime.Account;

internal static partial class OrganizationActivitiesBridgeTests
{
    private const string SetReminder = "organizationActivities.setReminder";
    private const string ReadReminder = "organizationActivities.readReminder";
    private static string ReminderFile(Fixture fixture) => Path.Combine(fixture.DataRoot, "activity-poll-reminders.v1.json");

    private static async Task ReminderSessionBatchesConfirmsAndPersistsAsync()
    {
        using var fixture = new Fixture();
        var clock = fixture.ActivityClock;
        var delivered = new List<ActivityReminderDelivery>();
        fixture.Host.ConfigureActivityReminders(fixture.DataRoot, () => true, (delivery, _) =>
        {
            Check(delivery.IsCurrent(), "native delivery retains its owner and monotonic deadline");
            delivered.Add(delivery);
            return Task.CompletedTask;
        });
        var scopeRef = await fixture.OpenAsync();
        var calls = 0;
        fixture.Wire.Reply = request =>
        {
            ExpectRequest(request, HttpMethod.Get, ActivityPath);
            return Response(ReminderRows(clock.GetUtcNow(), clock.GetUtcNow().AddMinutes(45),
                organizationCount: 2, pollCount: 1, votedExceptFirst: ++calls >= 2));
        };
        Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }));
        await using var desktop = await ActivityPipe.StartAsync(fixture);
        var preference = Ok(await desktop.RoundTripAsync(ReadReminder,
            new { schemaVersion = 1, scopeRef, pollId = StressPollId(0, 0, 0) }));
        Check(preference.GetProperty("available").GetBoolean() && preference.GetProperty("enabled").GetBoolean() &&
            preference.GetProperty("delivery").ValueEquals("clientRunningOnly"), "desktop sees the default");
        clock.Advance(TimeSpan.Zero);
        Check(calls == 2 && delivered.Count == 1 && File.Exists(ReminderFile(fixture)),
            "one confirmation covers both organizations and persists one attempt");

        await using (var overlay = await desktop.ReconnectAsync())
        {
            clock.Advance(TimeSpan.FromMinutes(1));
            var overlayScope = Ok(await overlay.RoundTripAsync(Scope,
                new { schemaVersion = 1, scopeType = "COMMUNITY", scopeId = CommunityCode })).GetProperty("scopeRef").GetString();
            var samePoll = Ok(await overlay.RoundTripAsync(SetReminder,
                new { schemaVersion = 1, scopeRef = overlayScope, pollId = StressPollId(0, 0, 0), enabled = true }));
            Check(samePoll.GetProperty("available").GetBoolean(), "overlay uses the same Host reminder preference");
            Check(!delivered[0].IsCurrent(), "the queued delivery expires on the monotonic clock");
            Ok(await overlay.RoundTripAsync(Read, new { schemaVersion = 1, scopeRef = overlayScope }));
            clock.Advance(TimeSpan.Zero);
            Check(calls <= 4 && delivered.Count == 1, "reopening the pipe and scope cannot redeliver the same poll");
        }
    }

    private static async Task ReminderDefaultsToEnabledAndRetiresOnAccountChangeAsync()
    {
        foreach (var status in new[] { 503, 404, 401, 403, 200 })
        {
            using var fixture = new Fixture();
            var clock = fixture.ActivityClock;
            var reads = 0;
            fixture.Wire.Reply = _ =>
            {
                reads++;
                return Response(status == 200 ? PollActivityRead(false, member: false) : null, (HttpStatusCode)status);
            };
            fixture.Host.ConfigureActivityReminders(fixture.DataRoot, () => true,
                (_, _) => throw new InvalidOperationException("A closed reminder must not present."));
            fixture.Host.ObserveActivitiesRealtimeConnection(fixture.Host.CurrentContext!, fixture.Host.Generation);
            var scopeRef = await fixture.OpenAsync();
            var setting = new { schemaVersion = 1, scopeRef, pollId = PollId, enabled = false };
            Error(await fixture.DispatchAsync(SetReminder, setting), "activities.reminderUnavailable");
            clock.Advance(TimeSpan.FromMinutes(1));
            Check(reads == 0 && clock.TimerCreations == 0 && !File.Exists(ReminderFile(fixture)),
                "login, reconnect and preference editing perform zero activity reads without authority");

            // Only this user-initiated read observes the negative response.
            _ = await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef });
            Error(await fixture.DispatchAsync(SetReminder, setting), "activities.reminderUnavailable");
            clock.Advance(TimeSpan.FromMinutes(1));
            Check(reads == 1 && clock.TimerCreations == 0 && !File.Exists(ReminderFile(fixture)),
                "the negative response does not authorize a scheduled read or a journal entry");
        }

        using (var fixture = new Fixture())
        {
            fixture.Host.ConfigureActivityReminders(fixture.DataRoot, () => true, (_, _) => Task.CompletedTask);
            var scopeRef = await fixture.OpenAsync();
            fixture.Wire.Reply = _ => Response(PollActivityRead(false));
            Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }));
            var setting = new { schemaVersion = 1, scopeRef, pollId = PollId, enabled = false };
            Ok(await fixture.DispatchAsync(SetReminder, setting));
            var bytes = File.ReadAllBytes(ReminderFile(fixture));
            fixture.ActivityClock.Advance(TimeSpan.FromMinutes(1));
            fixture.Wire.Reply = _ => Response(null, HttpStatusCode.Unauthorized);
            Error(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }), "activities.unauthenticated");
            Error(await fixture.DispatchAsync(SetReminder, new { schemaVersion = 1, scopeRef, pollId = PollId, enabled = true }),
                "activities.reminderUnavailable");
            Check(File.ReadAllBytes(ReminderFile(fixture)).SequenceEqual(bytes), "401 revokes writes to an existing journal");
        }

        foreach (var reconnect in new[] { false, true })
        {
            using var fixture = new Fixture();
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(5));
            var clock = fixture.ActivityClock;
            var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var released = new TaskCompletionSource<HttpResponseMessage>(TaskCreationOptions.RunContinuationsAsynchronously);
            var presentations = 0;
            var reads = 0;
            fixture.Wire.Send = (_, _) =>
            {
                if (++reads == 1) return Task.FromResult(Response(PollActivityRead(false)));
                entered.TrySetResult();
                return released.Task;
            };
            fixture.Host.ConfigureActivityReminders(fixture.DataRoot, () => true, (_, _) =>
            {
                presentations++;
                return Task.CompletedTask;
            });
            var scopeRef = await fixture.OpenAsync();
            Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }));
            var preference = Ok(await fixture.DispatchAsync(ReadReminder, new { schemaVersion = 1, scopeRef, pollId = PollId }));
            Check(preference.GetProperty("available").GetBoolean() && preference.GetProperty("enabled").GetBoolean() &&
                clock.TimerArmed, "the attached poll defaults to an enabled reminder and arms the timer");
            // Await the exact timer callback body. Retirement disposes the timer,
            // so its Change notification cannot serve as a completion signal.
            const BindingFlags flags = BindingFlags.Instance | BindingFlags.NonPublic;
            var endpoint = typeof(ScmAccountBridgeHost).GetField("_activitiesEndpoint", flags)!.GetValue(fixture.Host)!;
            var module = endpoint.GetType().GetProperty("Attached", flags)!.GetValue(endpoint)!;
            var scheduler = module.GetType().GetField("_activityReminders", flags)!.GetValue(module)!;
            var confirmation = (Task)scheduler.GetType().GetMethod("ProcessDueAsync", flags)!.Invoke(scheduler, null)!;
            await entered.Task.WaitAsync(timeout.Token);
            if (reconnect) fixture.Host.ObserveActivitiesRealtimeConnection(fixture.Host.CurrentContext!, fixture.Host.Generation);
            else fixture.ChangeAccount();
            released.SetResult(Response(PollActivityRead(false)));
            await confirmation.WaitAsync(timeout.Token);
            Check(presentations == 0 && reads == 2 && !File.Exists(ReminderFile(fixture)),
                "the production timer drops a blocked confirmation and journal write after owner or relay retirement");
        }
    }

    private static async Task ReminderReadBudgetSurvivesReconnectAsync()
    {
        using var fixture = new Fixture();
        var clock = fixture.ActivityClock;
        var reads = new List<long>();
        var writes = 0;
        var delivered = 0;
        var wave = 0;
        var closes = PollTime.AddHours(1).AddSeconds(1);
        fixture.Host.ConfigureActivityReminders(fixture.DataRoot, () => true, (_, _) =>
        {
            delivered++;
            return Task.CompletedTask;
        });
        fixture.Wire.Send = async (request, token) =>
        {
            if (request.Method == HttpMethod.Post)
            {
                ExpectRequest(request, HttpMethod.Post, PollPath + "create");
                writes++;
                using var command = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                return Response(PollReceipt(command.RootElement.GetProperty("operationId").GetString()!, "create"));
            }
            ExpectRequest(request, HttpMethod.Get, ActivityPath);
            reads.Add(clock.GetTimestamp());
            return Response(ReminderRows(clock.GetUtcNow(), closes, 10, 10, wave, votedExceptFirst: reads.Count == 5));
        };

        var scopeRef = await fixture.OpenAsync();
        var read = new { schemaVersion = 1, scopeRef };
        var write = new { schemaVersion = 1, scopeRef, command = PollIntents()[0].Command };
        Ok(await fixture.DispatchAsync(Read, read));
        Check(Ok(await fixture.DispatchAsync(CreatePoll, write)).TryGetProperty("activities", out _), "one write refreshes within budget");
        clock.Advance(TimeSpan.FromSeconds(1));
        fixture.Host.ObserveActivitiesRealtimeConnection(fixture.Host.CurrentContext!, fixture.Host.Generation);
        var blocked = Ok(await fixture.DispatchAsync(CreatePoll, write));
        Check(blocked.GetProperty("refreshError").ValueEquals("activities.readBudgetExceeded") && reads.Count == 2 &&
            writes == 2 && delivered == 0 && !File.Exists(ReminderFile(fixture)), "one due window and the next write both skip excess reads");

        clock.Advance(TimeSpan.FromMinutes(1));
        Ok(await fixture.DispatchAsync(Read, read)); // Re-establishes the current connection's authority.
        clock.Advance(TimeSpan.Zero);
        Check(reads.Count == 3 && delivered == 0, "the skipped 100 polls are not replayed after reconnect");
        clock.Advance(TimeSpan.FromMinutes(1));
        wave = 1;
        closes = clock.GetUtcNow().AddMinutes(45);
        Ok(await fixture.DispatchAsync(Read, read));
        clock.Advance(TimeSpan.Zero);
        Check(reads.Count == 5 && delivered == 1 && reads.All(start =>
            reads.Count(at => at >= start && clock.GetElapsedTime(start, at) < TimeSpan.FromMinutes(1)) <= 2),
            "a fresh 100-poll window uses one GET and the rolling account limit holds");
    }

    private static async Task ReminderConfirmationCannotCrossDeadlineAsync()
    {
        using var fixture = new Fixture();
        var clock = fixture.ActivityClock;
        var reads = 0;
        var presentations = 0;
        fixture.Host.ConfigureActivityReminders(fixture.DataRoot, () => true, (_, _) =>
        {
            presentations++;
            return Task.CompletedTask;
        });
        var scopeRef = await fixture.OpenAsync();
        fixture.Wire.Reply = _ =>
        {
            if (++reads == 2) clock.Advance(TimeSpan.FromSeconds(6));
            return Response(PollActivityRead(false, serverTime: PollTime, closesAt: PollTime.AddSeconds(5)));
        };
        Ok(await fixture.DispatchAsync(Read, new { schemaVersion = 1, scopeRef }));
        clock.Advance(TimeSpan.Zero);
        Check(reads == 2 && presentations == 0 && !File.Exists(ReminderFile(fixture)),
            "a pre-deadline server projection arriving after the deadline writes no attempted receipt");
    }

    private static string StressPollId(int wave, int organization, int poll) =>
        $"aaaaaaaa-1111-4111-8111-{wave:0000}{organization:0000}{poll:0000}";

    private static object ReminderRows(DateTimeOffset now, DateTimeOffset closes, int organizationCount, int pollCount,
        int wave = 0, bool votedExceptFirst = false) => new
    {
        schemaVersion = 1, complete = true,
        organizations = Enumerable.Range(0, organizationCount).Select(organization => new
        {
            scopeType = "COMMUNITY", scopeId = organization == 0 ? CommunityCode : "fixture-" + organization,
            serverTime = now,
            viewerCapabilities = new { canCreatePoll = true, canCreateEvent = false },
            polls = Enumerable.Range(0, pollCount).Select(poll => new
            {
                pollId = StressPollId(wave, organization, poll), pollRevision = 1, status = "OPEN", closesAt = closes,
                viewerHasVoted = votedExceptFirst && (organization != 0 || poll != 0), canVote = true
            }),
            events = Array.Empty<object>()
        })
    };

    private sealed class ManualReminderTime(DateTimeOffset initial) : TimeProvider
    {
        private readonly object _gate = new();
        private long _now;
        private ManualTimer? _timer;
        public override long TimestampFrequency => TimeSpan.TicksPerSecond;
        public override long GetTimestamp() { lock (_gate) return _now; }
        public override DateTimeOffset GetUtcNow() => initial.AddTicks(GetTimestamp());
        internal Action? TimerChanged { get; set; }
        internal int TimerCreations { get; private set; }
        internal bool TimerArmed { get { lock (_gate) return _timer is { Due: < long.MaxValue }; } }

        internal void Advance(TimeSpan amount)
        {
            ManualTimer? due = null;
            lock (_gate)
            {
                _now += amount.Ticks;
                if (_timer is { } current && current.Due <= _now)
                {
                    current.Due = long.MaxValue;
                    due = current;
                }
            }
            due?.Fire();
        }

        public override ITimer CreateTimer(TimerCallback callback, object? state, TimeSpan dueTime, TimeSpan period)
        {
            lock (_gate)
            {
                TimerCreations++;
                _timer = new ManualTimer(this, callback, state);
                _timer.Change(dueTime, period);
                return _timer;
            }
        }

        private sealed class ManualTimer(ManualReminderTime clock, TimerCallback callback, object? state) : ITimer
        {
            internal long Due { get; set; }
            internal void Fire() => callback(state);
            public bool Change(TimeSpan dueTime, TimeSpan period)
            {
                lock (clock._gate)
                    Due = dueTime == Timeout.InfiniteTimeSpan ? long.MaxValue : clock._now + dueTime.Ticks;
                clock.TimerChanged?.Invoke();
                return true;
            }
            public void Dispose() => Change(Timeout.InfiniteTimeSpan, Timeout.InfiniteTimeSpan);
            public ValueTask DisposeAsync() { Dispose(); return ValueTask.CompletedTask; }
        }
    }
}
