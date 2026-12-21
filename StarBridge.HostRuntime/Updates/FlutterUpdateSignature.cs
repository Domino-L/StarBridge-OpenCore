using System.Security.Cryptography;
using System.Text;

namespace StarBridge.HostRuntime.Updates;

internal static class FlutterUpdateSignature
{
    // Shared by v3 installer manifests and the independent service-notice contract.
    internal static void Verify(string payload, string signatureText, string key)
    {
        byte[] signature;
        try { signature = Convert.FromBase64String(signatureText); }
        catch (FormatException) { throw new InvalidDataException("manifest-signature-invalid"); }
        using var rsa = RSA.Create();
        rsa.FromXmlString(key);
        if (rsa.KeySize < 2048 || !rsa.VerifyData(Encoding.UTF8.GetBytes(payload), signature,
            HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1))
            throw new InvalidDataException("manifest-signature-invalid");
    }
}
