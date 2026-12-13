using System.Net;

namespace StarBridge.HostRuntime.Auth;

public sealed class OAuthAuthorizationExpiredException()
    : HttpRequestException("SCM authorization expired. Sign in again.", null, HttpStatusCode.BadRequest);
