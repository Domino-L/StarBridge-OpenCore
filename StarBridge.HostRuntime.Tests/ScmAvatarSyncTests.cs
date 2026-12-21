using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

internal static partial class LegacyPasswordLoginTests
{
    // 12-14: the top bar reads the RSI avatar once per sign-in, the profile page on
    // every visit. When a later read finds a different RSI image, the top bar must
    // follow, or one account shows two pictures until sign-out.
    internal static async Task ScmAvatarSync()
    {
        const string uploaded = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=";
        const string firstBase64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==";
        var secondBase64 = uploaded["data:image/png;base64,".Length..];
        var first = "data:image/png;base64," + firstBase64;
        var second = "data:image/png;base64," + secondBase64;
        const string firstUrl = "https://robertsspaceindustries.com/media/synthetic/heap_infobox/first.png";
        const string secondUrl = "https://robertsspaceindustries.com/media/synthetic/heap_infobox/second.png";

        var cacheRoot = Path.Combine(Path.GetTempPath(), "starbridge-rsi-avatar-sync-" + Guid.NewGuid().ToString("N"));
        try
        {
            var profiles = new ScmProfileCacheStore(cacheRoot);
            var route = AccountRouteIdentity.Create("integration", "synthetic", "owner", legacyAccountId: null);
            void SelfAvatar(string? value) =>
                profiles.Save(route, new StarBridge.Core.Profiles.ScmSelfProfileContract("owner", "Pilot", value, null, null, null), DateTimeOffset.UtcNow);
            SelfAvatar(firstUrl);
            var images = new Dictionary<string, string> { [firstUrl] = firstBase64, [secondUrl] = secondBase64 };
            var outage = false;

            using var transport = new ScmAvatarTransport(uploaded);
            var uri = new Uri("http://127.0.0.1:9/");
            var oauth = new OAuthPkceClient(new ScmHttpClient(transport), new ScmBackgroundVault(),
                new ScmOAuthOptions("synthetic", uri, uri, uri, "synthetic", "synthetic", "openid profile.read", "/callback"));
            using var host = new ScmAccountBridgeHost(oauth, profiles, "integration", () => null,
                initialSession: new ScmOAuthSession("synthetic", "owner", "Pilot", "synthetic-read-token",
                    DateTimeOffset.UtcNow.AddHours(1), ["profile.read"]), profileAuthorization: new ScmBackgroundAuthorization(),
                rsiAvatarDownload: (target, _) => outage
                    ? throw new HttpRequestException("synthetic outage")
                    : Task.FromResult<byte[]?>(Convert.FromBase64String(images[target.AbsoluteUri])));
            using var dispatcher = new AccountBridgeDispatcher(host);
            var owner = host.CurrentContext!; var generation = host.Generation;
            var changes = 0;
            dispatcher.EventReady += frame => { if (frame.Name == "account.avatarChanged") changes++; };
            async Task<BridgeEnvelope> Dispatch(string name)
            {
                var result = await dispatcher.DispatchAsync(BridgeEnvelope.Request(
                    name, Guid.NewGuid().ToString("N"), generation, new { schemaVersion = 1 }, owner));
                changes += result.Events.Count(frame => frame.Name == "account.avatarChanged");
                Check(result.Response.Status == "ok", name + " succeeds");
                return result.Response;
            }
            // Null fields are left out of the payload.
            static string? Image(JsonElement owner, string name) =>
                owner.TryGetProperty(name, out var value) && value.ValueKind == JsonValueKind.String ? value.GetString() : null;
            async Task<string?> TopBarRead() => Image((await Dispatch("account.readAvatar")).Payload, "imageData");
            async Task<string?> ProfilePage() => Image((await Dispatch("personalProfile.getSelf")).Payload
                .GetProperty("profile").GetProperty("identity"), "avatarAssetId");
            async Task<string?> TopBar() => (await host.GetCurrentAsync(default)).AvatarImageData;

            Check(await ProfilePage() == first && changes == 0,
                "a profile read before the top bar has read anything announces nothing");
            Check(await TopBarRead() == first && await TopBar() == first && changes == 0,
                "the top bar's own first read announces nothing");
            Check(await ProfilePage() == first && changes == 0, "the same image again announces nothing");

            // The RSI avatar changed after sign-in; the profile page sees it first.
            SelfAvatar(secondUrl);
            Check(await ProfilePage() == second, "the profile page shows the new RSI image");
            Check(changes == 1 && await TopBar() == second,
                "the top bar takes the new image and avatarChanged is announced once");
            Check(await TopBarRead() == second && changes == 1, "the top bar's re-read finds the same image: no loop");
            Check(await ProfilePage() == second && changes == 1, "the profile page re-read finds the same image: no loop");

            // The top bar's own read can find the change too; the profile page then must re-read.
            SelfAvatar(firstUrl);
            Check(await TopBarRead() == first && changes == 2 && await TopBar() == first,
                "a change found by the top bar is announced for the profile page");
            Check(await ProfilePage() == first && changes == 2, "the profile page then shows the same image, no further announcement");

            // An outage keeps the last image: nothing changes, nothing is announced.
            SelfAvatar(secondUrl);
            outage = true;
            Check(await ProfilePage() == first && await TopBar() == first && changes == 2,
                "a failed download keeps the shown image and announces nothing");
            outage = false;

            // Confirmed no avatar clears the top bar as well.
            SelfAvatar(null);
            Check(await ProfilePage() is null && await TopBar() is null && changes == 3,
                "confirmed no avatar clears the top bar too");

            await host.LogoutAsync(owner, default);
            Check(await TopBar() is null && transport.Writes == 0, "logout clears the avatar; nothing is written");
        }
        finally
        {
            if (Directory.Exists(cacheRoot)) Directory.Delete(cacheRoot, recursive: true);
        }
        Console.WriteLine("PASS SCM avatar: a different RSI image found later updates the top bar once, no loop");
    }
}
