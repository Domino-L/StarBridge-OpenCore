using System.Net;

internal static partial class OrganizationActivitiesBridgeTests
{
    private static async Task RolledBackRelayNeverReceivesProfileWriteAsync()
    {
        using var fixture = new Fixture();
        var scopeRef = await fixture.AttachAsync();
        fixture.Wire.Reply = _ => Response(Projection("revision", "fingerprint"));
        var page = Ok(await fixture.DispatchAsync(ReadPermissions, new { schemaVersion = 1, scopeRef }));
        var fleet = (Description: "Fixture summary", Type: "Fixture type", Public: false);
        var original = fleet;
        var profileWrites = 0;
        var requests = new List<(HttpMethod Method, string Path)>();
        fixture.Wire.Reply = request =>
        {
            var path = request.RequestUri!.AbsolutePath;
            requests.Add((request.Method, path));
            // de78b9e6 ignores the activity header, unknown projection, and extra body fields on the profile route.
            if (request.Method == HttpMethod.Post && path == "/api/fleets/info")
            {
                profileWrites++;
                fleet = ("", "Default", true);
                return Response(new { });
            }
            return Response(null, HttpStatusCode.NotFound);
        };
        Error(await fixture.DispatchAsync(SavePermissions, new { schemaVersion = 1, scopeRef, activityPermissions = Edit(
            page.GetProperty("revision").GetString()!, page.GetProperty("fingerprint").GetString()!) }), "activities.upgradeRequired");
        Error(await fixture.DispatchAsync(ReadPermissions, new { schemaVersion = 1, scopeRef }), "activities.upgradeRequired");
        Check(requests.SequenceEqual([(HttpMethod.Post, CommunityPermissionsPath)]) &&
            profileWrites == 0 && fleet == original, "rollback leaves the profile untouched and never receives a fallback request");
    }

    private static async Task CommunityPermissionWriteOutcomeUnknownIsNeverRetriedAsync()
    {
        using var fixture = new Fixture();
        var scopeRef = await fixture.AttachAsync();
        var save = new { schemaVersion = 1, scopeRef, activityPermissions = Edit("revision", "fingerprint") };
        const string code = "ACTIVITY_WRITE_RESULT_UNKNOWN";
        foreach (var mode in new[] { "relay-envelope", "bad-gateway", "gateway-timeout", "broken-connection" })
        {
            var sends = 0;
            HttpResponseMessage Reply(HttpRequestMessage request, bool write)
            {
                ExpectRequest(request, write ? HttpMethod.Post : HttpMethod.Get,
                    write ? CommunityPermissionsPath : CommunityPermissionsPath + "?code=Fixture%2BCommunity");
                sends++;
                return mode switch
                {
                    "relay-envelope" => Response(new { code, error = "Synthetic write outcome unknown" }, HttpStatusCode.ServiceUnavailable),
                    "bad-gateway" => Response(null, HttpStatusCode.BadGateway),
                    "gateway-timeout" => Response(null, HttpStatusCode.GatewayTimeout),
                    _ => throw new HttpRequestException("Synthetic disconnect after send", new IOException())
                };
            }
            fixture.Wire.Reply = request => Reply(request, write: request.Method == HttpMethod.Post);
            var failedWrite = await fixture.DispatchAsync(SavePermissions, save);
            Error(failedWrite, code, mode);
            Check(failedWrite.Error!.Retryable != true && sends == 2, "uncertain save is sent once, then read back once");
            fixture.Wire.Reply = request => Reply(request, write: false);
            Error(await fixture.DispatchAsync(ReadPermissions, new { schemaVersion = 1, scopeRef }), "communities.unavailable", mode);
            Check(sends == 3, "the subsequent read is a separate request");
        }
    }
}
