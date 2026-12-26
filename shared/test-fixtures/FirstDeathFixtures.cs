internal static class FirstDeathFixtures
{
    private const string Stamp = "<2026-10-28T12:00:21Z> [Notice] ";
    private const string Message = "\"Please wait, local medical responders are on the way.: \" [6]";
    internal const string Downed = Stamp + "<SHUDEvent_OnNotification> Added notification " + Message + " to queue.";
    internal const string Confirm = Stamp + "<UpdateNotificationItem> Notification " + Message + ", Action: RemoveIgnore";
    internal const string Death = Downed + "\n" + Confirm + "\n";
    internal const string OtherCorpse = Stamp +
        "<Adding non kept item [CSCActorCorpseUtils::PopulateItemPortForItemRecoveryEntitlement]> " +
        "Item 'Synthetic - Class(body_01_noMagicPocket)' Port Name 'Body_ItemPort'";
}
