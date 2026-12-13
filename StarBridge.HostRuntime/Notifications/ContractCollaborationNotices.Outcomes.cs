namespace StarBridge.HostRuntime.Notifications;

internal sealed partial class ContractCollaborationNotices
{
    internal const string Completed = "ContractCompleted";
    internal const string Failed = "ContractFailed";
    internal const string Abandoned = "ContractAbandoned";
    internal const string Ended = "ContractClosed";
    internal const string OwnAccepted = "ContractOwnAccepted";
    internal const string LimitReached = "ContractLimitReached";

    internal static string? EndKind(string? state) => state switch
    {
        "COMPLETED" => Completed,
        "FAILED" => Failed,
        "ABANDONED" => Abandoned,
        "ENDED" or "WITHDRAWN" => Ended,
        _ => null
    };

    internal static bool IsEnding(string kind) => kind is Completed or Failed or Abandoned or Ended;
    private static bool IsOutcome(string kind) => IsEnding(kind) || kind is OwnAccepted or LimitReached;

    private static bool ValidTiming(ContractCollaborationNotice row)
    {
        if (row.ElapsedSeconds is not { } elapsed) return !row.Joined && row.PreviousSeconds is null;
        return row.Kind is Completed or Failed && elapsed is >= 0 and <= 43200 &&
            (row.PreviousSeconds is null || row.Kind == Completed && row.PreviousSeconds > elapsed);
    }

    internal static (string Title, string Detail) Copy(ContractCollaborationNotice row, string language)
    {
        if (!IsOutcome(row.Kind)) return Copy(row.Kind, row.ContractTitle, row.Count, row.DisplayName, language);

        var zh = language.StartsWith("zh", StringComparison.OrdinalIgnoreCase);
        var tw = language is "zh-TW" or "zh-Hant" or "zh-HK";
        if (row.Kind == LimitReached)
            return tw ? ("接不了新合約", "合約數已滿") : zh ? ("接不了新合约", "合约数已满") :
                ("Unable to accept a new contract", "Contract limit reached");

        var (cnAction, twAction, enAction) = row.Kind switch
        {
            Completed => ("完成", "完成", "Completed"),
            Failed => ("合约失败", "合約失敗", "Failed"),
            Abandoned => ("已放弃", "已放棄", "Abandoned"),
            Ended => ("合约已结束", "合約已結束", "Ended"),
            _ => ("已接受", "已接受", "Accepted")
        };
        var action = tw ? twAction : zh ? cnAction : enAction;
        if (row.Count > 1)
        {
            if (!zh) return ($"{action} {row.Count} contracts", "");
            var contracts = tw ? $"{row.Count} 份合約" : $"{row.Count} 份合约";
            return row.Kind switch
            {
                Failed => (contracts + (tw ? "失敗" : "失败"), ""),
                Ended => (contracts + (tw ? "已結束" : "已结束"), ""),
                _ => ($"{action} {contracts}", "")
            };
        }

        var contract = row.ContractTitle ?? (tw ? "一份合約" : zh ? "一份合约" : "a contract");
        var title = zh ? action + (row.ContractTitle is null ? contract : $"《{contract}》") : $"{action} {contract}";
        if (row.ElapsedSeconds is not { } elapsed) return (title, "");

        var detail = (tw ? "用時 " : zh ? "用时 " : "Time: ") + Duration(elapsed, zh, tw);
        if (row.PreviousSeconds is not null)
            title += tw ? "· 新紀錄" : zh ? "· 新纪录" : " · New record";
        var notes = new List<string>();
        if (row.Joined) notes.Add(tw ? "從你加入算" : zh ? "从你加入算" : "since you joined");
        if (row.PreviousSeconds is { } before)
            notes.Add((tw ? "原最快 " : zh ? "原最快 " : "previous best ") + Duration(before, zh, tw));
        if (notes.Count > 0)
            detail += zh ? "（" + string.Join("，", notes) + "）" : " (" + string.Join(", ", notes) + ")";
        return (title, detail);
    }

    private static string Duration(double seconds, bool zh, bool tw)
    {
        var duration = TimeSpan.FromSeconds(Math.Floor(seconds));
        return duration.TotalHours >= 1
            ? (zh ? $"{(int)duration.TotalHours} {(tw ? "小時" : "小时")} {duration.Minutes:00} 分" :
                $"{(int)duration.TotalHours} h {duration.Minutes:00} min")
            : (zh ? $"{duration.Minutes} 分 {duration.Seconds:00} 秒" : $"{duration.Minutes} min {duration.Seconds:00} sec");
    }
}
