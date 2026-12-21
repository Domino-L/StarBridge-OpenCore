using System.Text;
using StarBridge.HostRuntime.Updates;

// Generated offline by D1 Get-DeltaManifestPayload/Get-DeltaFilesPayload with
// an ephemeral in-memory RSA key. Only public material is retained.
internal static partial class DeltaUpdateTests
{
    private static void CrossLanguage()
    {
        const string publicXml = @"<RSAKeyValue><Modulus>2UyZyuT7i5K+vhxWQ2Y9Bg6dS9H1AfpJ+zQX+yjqzHnMPJnJ79yWxINZVWrndFvPn3fqx8xOr1oF9KCbn1m3VLxKwd4SnXo3u5TrecpnjE/uZb4KrU5Qx9Rz3W+atI7frgrH4g+LsHnaFGkcHHoT3j1P2eiC0sZ4A/aMRiK0XklnSIImLyogZ5PRgLVj25uO77kY272davOGOBHyDTFcrdMeVRJCt3YtZDrAz2Df901R9Gtkk6rRp6C2tjXoJ5aAnjjpGICmdlbMHkp9tXB/D6F69ykEyRq5cHAJVorAYRbp4lE5CCPn2ev6C/yW4HY1NhxfasnlX+/yg5a3Ckfg6Q==</Modulus><Exponent>AQAB</Exponent></RSAKeyValue>";
        const string wire = @"{""schemaVersion"":1,""issuedAt"":""2026-12-10T00:00:00Z"",""toVersion"":""0.7.4.3"",""fullPackageSha256"":""cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"",""patches"":[{""fromVersion"":""0.7.4.2"",""downloadUrls"":[{""region"":""jp"",""url"":""https://offline.invalid/patch.exe""},{""region"":""hk"",""url"":""https://mirror.invalid/patch.exe""}],""downloadSha256"":""dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd"",""downloadBytes"":123,""fromFilesSha256"":""4839a96c88a8f9eae59d5db99f9207d00ecd02550c60ecea094109a1c9a30841""}],""signatureKeyId"":""109be7ba1f204072"",""signature"":""axNrZJerMnYwexYAlqhGHW+0yM1b0Mbn6peWIN6vwKr3kq7reVfG/iGpa6spFKBoUAY7f5G5EJLrlktEGhFzk21nSzYW5pXecdXEAQ4mJYarWAfV2dH2QkRvnMs6mx05pwH8666oDiQASpFI0Gsm3s3hGupqBjeOMF/VnLFTwKDpMMYg/nmDIGXEy5pkWAkvTSMphPJ9ks9ZY2PLSYs80tqJVeiwXFbA7ya2ru4VculhhN39Ho0OuYKKk9SirtTlvGTAaF/z3KZX4Yfn9lADsUmvkP1EGYpi0xDjdt8sn3J2WphhfVJaFt8cPTR0CHbys6SZoXESKcnjaafHVsY+WQ==""}";
        var manifest = FlutterDeltaManifest.Read(Encoding.UTF8.GetBytes(wire));
        var target = new FlutterUpdateChannelRelease("0.7.4.3", [new("jp", "https://offline.invalid/full.exe")],
            new string('c', 64), 123, "", 100, "0.7.4", false);
        manifest.Verify(target, new Dictionary<string, string> { [manifest.SignatureKeyId] = publicXml },
            new DateTimeOffset(2026, 12, 10, 0, 0, 0, TimeSpan.Zero));
        Check(true, "D1 PowerShell fixed sample cross-language signature");
        Check(FlutterDeltaInventory.Digest([
            new("Z.txt", 3, new string('a', 64)), new("中文.txt", 7, new string('b', 64))]) ==
            manifest.Patches[0].FromFilesSha256, "D1 PowerShell ordinal Unicode files digest");
    }
}