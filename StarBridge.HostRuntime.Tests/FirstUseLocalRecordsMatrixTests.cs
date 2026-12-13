using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Onboarding;
using StarBridge.HostRuntime.Records;
using StarBridge.NativeBridge;

internal static partial class FirstUseBusinessOwnerTests
{
    internal enum RecordsOutcome { Success, ChoiceLocked, ReceiptLocked, Retry }

    internal static IEnumerable<(string Name, Func<Task> Test)> LocalRecordsMatrixCases
    {
        get
        {
            foreach (var (row, mode) in new[] { (1, "local/offline"), (2, "online account"), (3, "online device") })
            foreach (var (column, outcome) in new[] { (1, RecordsOutcome.Success), (2, RecordsOutcome.ChoiceLocked),
                         (3, RecordsOutcome.ReceiptLocked), (4, RecordsOutcome.Retry) })
            {
                yield return ($"Local detailed records A{row}.{column} {mode} {outcome}",
                    row == 1 ? () => FirstUseCompletionRuntimeTests.LocalRecordsDeviceOutcome(outcome)
                        : () => ProductOnlineProtocol(false, choiceFixture: row == 3 ? RecordsChoiceFixture.NoModule : RecordsChoiceFixture.None,
                            matrixOutcome: outcome));
            }
            foreach (var (row, prior) in new[] { (1, RecordsChoiceFixture.DefaultOn), (2, RecordsChoiceFixture.None),
                         (3, RecordsChoiceFixture.None), (4, RecordsChoiceFixture.ExplicitOn),
                         (5, RecordsChoiceFixture.Unconfirmed), (6, RecordsChoiceFixture.ReadOnly) })
            {
                yield return ($"Local detailed records B{row} online opt-out with prior choice", row switch
                {
                    2 => LocalDetailedRecordsReplaceInheritanceAfterRestart,
                    3 => () => ProductOnlineProtocol(false, matrixOutcome: RecordsOutcome.ReceiptLocked, retryColdAccountChoice: true),
                    4 => () => ProductOnlineProtocol(false, recordsChoice: false, choiceFixture: prior, settingsAfterCompletion: true),
                    _ => () => ProductOnlineProtocol(false, recordsChoice: false, choiceFixture: prior)
                });
            }
            yield return ("Local detailed records B7 unknown account choice source pauses until onboarding retries",
                () => ProductOnlineProtocol(false, matrixOutcome: RecordsOutcome.ReceiptLocked,
                    retryColdAccountChoice: true, corruptAccountSource: true));
            yield return ("Local detailed records B7 legacy account choice without provenance remains explicit",
                () => ProductOnlineProtocol(false, recordsChoice: false, choiceFixture: RecordsChoiceFixture.LegacyExplicitOn));
            yield return ("Local detailed records C1 returning startup preserves both choice files",
                () => ProductOnlineProtocol(false, completed: true, recordsChoice: false, returningSetting: true, verifyReturningDevice: true));
            yield return ("Local detailed records C2 cold identity confirmation keeps the device opt-out",
                () => ProductOnlineProtocol(false, completed: true, recordsChoice: false, confirmColdIdentity: true));
            yield return ("Local detailed records C3 a damaged device choice pauses until settings repairs it",
                () => ProductOnlineProtocol(false, recordsChoice: false, corruptDevice: true));
#if DEBUG
            yield return ("Local detailed records C4 a failed choice write keeps same-process recording paused",
                () => ProductOnlineProtocol(false, recordsChoice: false, corruptDevice: true, failWhilePaused: true));
#endif
            yield return ("Local detailed records C5 candidate choices reach disk only on activation",
                FirstUseLocalRecordsChoiceTests.CandidateActivationBoundary);
            yield return ("Local detailed records C6 installed inactive choice survives restart",
                FirstUseLocalRecordsChoiceTests.AcceptedChoiceBeforeActivation);
            foreach (var (enabled, choice) in new[] { (false, "off"), (true, "on") })
                yield return ($"Local detailed records C7 recovered identity pauses device inheritance until settings selects {choice}",
                    () => ProductOnlineProtocol(false, completed: true, recordsChoice: false, confirmColdIdentity: true,
                        repairRecoveredDeviceChoice: enabled));
            yield return ("Local detailed records receipt stays readable by 0.7.2.1 after identity confirmation",
                () => ProductOnlineProtocol(false, completed: true, recordsChoice: false, confirmColdIdentity: true));
            yield return ("Local detailed records receipt stays readable by 0.7.2.1 after recovery",
                () => ProductOnlineProtocol(false, completed: true, recordsChoice: false, confirmColdIdentity: true,
                    repairRecoveredDeviceChoice: false));
            yield return ("Local detailed records unreadable setup binding pauses",
                () => ProductOnlineProtocol(false, completed: true, recordsChoice: false, confirmColdIdentity: true,
                    corruptSetupBinding: true));
            yield return ("Local detailed records receipt forms stay readable by 0.7.3", CheckRollback073ReceiptForms);
        }
    }

    private static async Task CheckOnlineRecordsOutcome(string root, BridgeAccountContext owner, bool deviceChoice,
        RecordsOutcome outcome, Func<bool, string?, Task> finish, Func<Task<JsonElement>> readSettings)
    {
        var receipt = new FirstUseCompletionStore(root);
        using var store = new LocalRecordsStore(root, owner);
        var accountPath = RecordsChoicePath(root, store);
        var devicePath = Path.Combine(root, FirstUseLocalRecordsChoiceStore.FileName);
        var choicePath = deviceChoice ? devicePath : accountPath;
        var choiceLock = deviceChoice ? devicePath + ".lock" : Path.ChangeExtension(accountPath, ".lock");
        var receiptLock = Path.Combine(root, "first-use-completion-v1", "state.bin.lock");
        Check(!File.Exists(choicePath) && receipt.Read() is null, "Installation alone leaves no choice or receipt");

        if (outcome == RecordsOutcome.ChoiceLocked)
        {
            using (HoldFile(choiceLock))
                await finish(false, "firstUse.storage_unavailable");
            Check(!File.Exists(choicePath) && receipt.Read() is null, "A failed choice leaves no completion");
        }
        if (outcome is RecordsOutcome.ReceiptLocked or RecordsOutcome.Retry)
        {
            using (HoldFile(receiptLock))
                await finish(true, "firstUse.completion_write_failed");
            Check(File.Exists(choicePath) && receipt.Read() is null, "The choice was written before the receipt write failed");
            if (deviceChoice)
                Check(new FirstUseLocalRecordsChoiceStore(root).Read() == FirstUseLocalRecordsChoice.Missing,
                    "An unbound device opt-in supplies no choice");
            else
            {
                var pending = store.Read();
                Check(pending is { Choice: "on", OnboardingOperationId: not null, ChoiceConfirmed: false, Enabled: false },
                    "The uncompleted account opt-in has its own operation and cannot record");
                var settings = await readSettings();
                Check(!settings.GetProperty("enabled").GetBoolean(), "The running account remains paused without a receipt");
            }
        }
        if (outcome is RecordsOutcome.Success or RecordsOutcome.Retry)
        {
            await finish(false, null);
            var saved = receipt.Read();
            Check(saved is { Mode: "online", Unconfirmed: false }, "The successful finish saves an online receipt");
            if (deviceChoice)
                Check(new FirstUseLocalRecordsChoiceStore(root).Read() == FirstUseLocalRecordsChoice.Off && !File.Exists(accountPath),
                    "The device opt-out binds to the new receipt");
            else
            {
                var settings = await readSettings();
                Check(settings.GetProperty("choice").GetString() == "off" && !settings.GetProperty("enabled").GetBoolean() &&
                    !settings.GetProperty("noticePending").GetBoolean() &&
                    store.Read() is { Choice: "off", ChoiceConfirmed: true } choice &&
                    choice.OnboardingOperationId == saved!.OperationId, "Only the completed online opt-out applies");
            }
        }
    }

    private static async Task CheckDevicePause(string root, AccountBridgeRuntime installed, NativeAccountRuntimeBinding native,
        BridgeAccountContext owner, Func<Task<JsonElement>> readSettings
#if DEBUG
        , Func<Task>? failFinish
#endif
        )
    {
        var devicePath = Path.Combine(root, FirstUseLocalRecordsChoiceStore.FileName);
        File.WriteAllText(devicePath, "{");
        using var store = new LocalRecordsStore(root, owner);
        var choicePath = RecordsChoicePath(root, store);
        var records = InstalledRecords(installed);
        async Task ExpectPaused()
        {
            var settings = await readSettings();
            var summary = (await native.DispatchAsync(BridgeEnvelope.Request("localRecords.summary", Id(),
                native.Generation, new { }, owner))).Response.Payload;
            Check(settings.GetProperty("state").GetString() == "confirmationRequired" &&
                !settings.GetProperty("enabled").GetBoolean() &&
                summary.GetProperty("state").GetString() == "confirmationRequired", "Both settings and summary show a pause");
        }

        await ExpectPaused();
#if DEBUG
        if (failFinish is not null)
        {
            FileStream? blocked = null;
            records.ChoiceWriteProbe = () =>
            {
                Check(File.Exists(Path.ChangeExtension(choicePath, ".lock")), "The choice writer already took its lease");
                blocked = new FileStream(choicePath, FileMode.CreateNew, FileAccess.ReadWrite, FileShare.None);
            };
            try { await failFinish(); }
            finally
            {
                records.ChoiceWriteProbe = null;
                blocked?.Dispose();
                if (blocked is not null) File.Delete(choicePath);
            }
            Check(blocked is not null && new FirstUseCompletionStore(root).Read() is null,
                "The real sharing violation prevented choice commit and left no receipt");
        }
#endif
        CheckNoDetailedRecords(records, owner, Path.GetDirectoryName(choicePath)!);
        await ExpectPaused();
#if DEBUG
        if (failFinish is not null) return;
#endif
        var repaired = await native.DispatchAsync(BridgeEnvelope.Request("localRecords.setEnabled", Id(),
            native.Generation, new { enabled = false }, owner));
        Check(repaired.Response.Payload.GetProperty("choice").GetString() == "off" &&
            store.Read() is { Choice: "off", ChoiceConfirmed: true }, "Settings repairs the pause durably");
    }

    private static async Task ExpectColdRecordsPause(NativeAccountRuntimeBinding native, AccountBridgeRuntime account,
        BridgeAccountContext owner, string choicePath)
    {
        var settings = await native.DispatchAsync(BridgeEnvelope.Request("localRecords.settings", Id(),
            native.Generation, new { }, owner));
        Check(settings.Response.Status == "ok" &&
            settings.Response.Payload.GetProperty("state").GetString() == "confirmationRequired" &&
            settings.Response.Payload.GetProperty("choice").GetString() == "unknown" &&
            !settings.Response.Payload.GetProperty("enabled").GetBoolean(), "Cold settings show a confirmation pause");
        CheckNoDetailedRecords(InstalledRecords(account), owner, Path.GetDirectoryName(choicePath)!);
    }

    private static async Task CheckRecoveredDevicePause(string root, FirstUseModeRuntime mode,
        NativeAccountRuntimeBinding native, AccountBridgeRuntime account, BridgeAccountContext owner,
        LocalRecordsStore store, string choicePath, bool enabled)
    {
        var receipts = new FirstUseCompletionStore(root);
        var devicePath = Path.Combine(root, FirstUseLocalRecordsChoiceStore.FileName);
        var deviceBytes = File.ReadAllBytes(devicePath);
        var device = new FirstUseLocalRecordsChoiceStore(root);
        Check(!File.Exists(choicePath), "The installed account has yet to choose a value");
        var review = await mode.ReadOnlineIdentityAsync(mode.Current.Revision);
        Check(review is { State: "installedReviewRequired", ConfirmationKey: not null },
            "Cold online identity needs an explicit review after receipt corruption");
        var observedIntermediate = false;
        receipts.CommittedProbe = () =>
        {
            Check(receipts.Read() is { Unconfirmed: true, SetupBindingUnknown: true } &&
                device.Read() == FirstUseLocalRecordsChoice.Unconfirmed,
                "Device inheritance pauses while the replacement receipt is unconfirmed");
            observedIntermediate = true;
        };
        mode.ColdCompletionHistory = receipts;
        Check((await mode.ConfirmOnlineIdentityAsync(mode.Current.Revision, review.ConfirmationKey!)).State == "boundOnlineIdentity" &&
            observedIntermediate, "Cold identity confirmation rebuilds the receipt");
        var recovered = receipts.Read();
        Check(recovered is { Mode: "online", Unconfirmed: false, SetupOperationId: null, SetupBindingUnknown: true } &&
            device.Read() == FirstUseLocalRecordsChoice.Unconfirmed && File.ReadAllBytes(devicePath).SequenceEqual(deviceBytes),
            "The confirmed replacement preserves the pause and the original device file");
        CheckRollback0721Receipt(root, recovered!);
        await ExpectColdRecordsPause(native, account, owner, choicePath);
        Check(!File.Exists(choicePath), "Reading the paused choice does not persist a default");

        var repaired = await native.DispatchAsync(BridgeEnvelope.Request("localRecords.setEnabled", Id(),
            native.Generation, new { enabled }, owner));
        var choice = enabled ? "on" : "off";
        Check(repaired.Response.Status == "ok" && repaired.Response.Payload.GetProperty("choice").GetString() == choice &&
            repaired.Response.Payload.GetProperty("enabled").GetBoolean() == enabled &&
            store.ReadForInstalledAccount() is { ChoiceConfirmed: true, InheritedSetupChoice: false } saved &&
            saved.Choice == choice && saved.Enabled == enabled, "Explicit settings persistently repair the paused account");
    }

    private static void CheckRollback0721Receipt(string root, FirstUseCompletion receipt)
    {
        var old = new StarBridge.HostRuntime.Onboarding.Rollback0721.FirstUseCompletionStore(root).Read();
        Check(old is not null &&
            (old.Revision, old.OperationId, old.CompletedAt, old.Mode, old.ProfileId, old.SourceKey) ==
            (receipt.Revision, receipt.OperationId, receipt.CompletedAt, receipt.Mode, receipt.ProfileId, receipt.SourceKey),
            "0.7.2.1 reads the same confirmed receipt");
    }

    private static LocalRecordsRuntime InstalledRecords(AccountBridgeRuntime installed) =>
        (LocalRecordsRuntime)typeof(AccountBridgeRuntime).GetField("_localRecords",
            System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)!.GetValue(installed)!;

    private static void CheckNoDetailedRecords(LocalRecordsRuntime records, BridgeAccountContext owner, string directory)
    {
        var now = DateTimeOffset.UtcNow;
        records.Sample(owner, now.AddSeconds(-10), now, 10, ended: true);
        Check(new[] { "records.jsonl", "ships.json", "legs.jsonl" }.All(name => !File.Exists(Path.Combine(directory, name))),
            "A paused or opted-out account does not record a real sample");
    }

    private static FileStream HoldFile(string path)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        return new(path, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
    }
}
