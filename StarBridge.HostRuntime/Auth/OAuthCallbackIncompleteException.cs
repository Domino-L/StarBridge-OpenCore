namespace StarBridge.HostRuntime.Auth;

public sealed class OAuthCallbackIncompleteException()
    : InvalidOperationException("SCM authorization result was incomplete.");
