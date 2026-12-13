using StarBridge.HostRuntime.Onboarding;
using StarBridge.HostRuntime.Onboarding.Rollback073;
using StarBridge.HostRuntime.Records;
using FirstUseCompletion = StarBridge.HostRuntime.Onboarding.FirstUseCompletion;

internal static partial class FirstUseBusinessOwnerTests
{
    private static Task CheckRollback073ReceiptForms()
    {
        var root = Directory.CreateDirectory(Path.Combine(Path.GetTempPath(), "fu-w3-binding-" + Id())).FullName;
        try
        {
            var store = new FirstUseCompletionStore(root);
            var old = new Rollback073FirstUseCompletionStore(root);
            var profile = Id();
            const string source = "synthetic-source-key";
            void CheckForm(string form, bool unconfirmed, bool logDeferred = false)
            {
                var legacy = old.Read();
                var current = store.Read();
                Check(legacy is not null && current is not null &&
                    legacy.Unconfirmed == unconfirmed && legacy.LogDeferred == logDeferred &&
                    (legacy.Revision, legacy.OperationId, legacy.CompletedAt, legacy.Mode, legacy.ProfileId,
                        legacy.SourceKey, legacy.LogDeferred, legacy.Unconfirmed) ==
                    (current.Revision, current.OperationId, current.CompletedAt, current.Mode, current.ProfileId,
                        current.SourceKey, current.LogDeferred, current.Unconfirmed), "0.7.3 reads the same " + form);
            }

            var deferred = store.Save(null, Id(), "local", null, null, () => true, logDeferred: true);
            CheckForm("deferred receipt", false, logDeferred: true);
            var ordinary = store.Save(deferred, Id(), "local", profile, source, () => true);
            CheckForm("ordinary confirmed receipt", false);
            var rewritten = store.Save(ordinary, Id(), "online", profile, source, () => true,
                afterCommit: () =>
                {
                    CheckForm("unconfirmed identity receipt", true);
                    return true;
                }, preserveSetupBinding: true);
            CheckForm("confirmed identity rewrite", false);
            Check(rewritten.ConfirmedSetupOperationId == ordinary.OperationId, "The rewrite retains the confirmed setup binding");

            var failedId = Id();
            string? failure = null;
            try
            {
                store.Save(rewritten, failedId, "online", profile, source, () => true,
                    afterCommit: () => false, preserveSetupBinding: true);
            }
            catch (LocalFirstUseException error) { failure = error.Code; }
            Check(failure == "firstUse.context_changed" && store.Read() == rewritten &&
                File.Exists(FirstUseSetupBindingStore.PathFor(root, failedId)), "A failed rewrite leaves the prior receipt and binding readable");

            File.WriteAllText(Path.Combine(root, "first-use-completion-v1", "state.bin"), "damaged receipt");
            var recovered = store.Save(null, Id(), "online", profile, source, () => true,
                afterCommit: () =>
                {
                    CheckForm("unconfirmed recovered receipt", true);
                    return true;
                }, replaceUnreadable: true);
            CheckForm("confirmed recovered receipt", false);

            failure = null;
            try
            {
                store.Save(recovered, Id(), "online", profile, source, () => true,
                    afterCommit: () => throw new IOException(), preserveSetupBinding: true);
            }
            catch (LocalFirstUseException error) { failure = error.Code; }
            FirstUseCompletion? left = store.Read();
            Check(failure == "firstUse.completion_write_failed" && left is { Unconfirmed: true, SetupBindingUnknown: true },
                "The unfinished receipt remains unconfirmed and keeps the unknown binding");
            CheckForm("unconfirmed receipt left on disk", true);
            var reconfirmed = store.Save(left, Id(), "online", profile, source, () => true,
                afterCommit: () => true, preserveSetupBinding: true);
            CheckForm("reconfirmed receipt", false);
            Check(reconfirmed.SetupBindingUnknown && store.Read() == reconfirmed, "Reconfirming retains the unknown binding");

            File.Copy(FirstUseSetupBindingStore.PathFor(root, rewritten.OperationId),
                FirstUseSetupBindingStore.PathFor(root, reconfirmed.OperationId), overwrite: true);
            Check(store.Read() is { SetupBindingUnknown: false } mismatched &&
                mismatched.ConfirmedSetupOperationId == reconfirmed.OperationId,
                "A valid sidecar for another operation is ignored and a confirmed receipt falls back to its own operation");
        }
        finally { Directory.Delete(root, recursive: true); }
        return Task.CompletedTask;
    }
}
