using System.Text.RegularExpressions;
using StarBridge.Core.Events;

namespace StarBridge.Core.Parsing;

public sealed partial class RegexLogEventParser
{
    private const string Notice = @"^<[^>]+>\s+\[Notice\]\s+";
    private static readonly Regex InjuryAdded = new(Notice +
        @"<SHUDEvent_OnNotification>\s+Added\s+notification\s+""\s*(?:" +
        @"Severe\s+Injury\s+Detected\s*-\s*(?<part>Head|Torso|Left\s+arm|Right\s+arm|Left\s+leg|Right\s+leg)\s*-\s*Tier\s+1\s+Treatment\s+Required|" +
        @"(?:检测到重度伤势|檢測到重度傷勢)\s*-\s*(?<part>头部|頭部|躯干|軀幹|左臂|右臂|左腿|右腿)\s*-\s*需要接受\s*1\s*(?:级治疗|級治療))" +
        @"\s*[:：]\s*""\s*\[(?<id>[0-9]{1,32})\]\s+to\s+queue\.\s+New\s+queue\s+size:\s*[0-9]+\b",
        RegexOptions.CultureInvariant, TimeSpan.FromMilliseconds(100));

    private static readonly Regex SurgerySuccess = new(Notice +
        @"<MED BED HEAL>\s+Actor:\s*(?<actor>[^\s|()]+)\s+\(Non-Authoritative\s+CLIENT:\s*[^()|]+\)\s*\|\s*" +
        @"\[CEntityComponentMedBed::HandleComponentEvent:\d+\]\s*\|\s*->\s*Perform\s+surgery\s+event\s+Success,\s*" +
        @"med\s+bed\s+name:\s*[^,]+,\s*vehicle\s+name:\s*[^,]+,\s*" +
        @"head:\s*(true|false)\s+torso:\s*(true|false)\s+leftArm:\s*(true|false)\s+rightArm:\s*(true|false)\s+" +
        @"leftLeg:\s*(true|false)\s+rightLeg:\s*(true|false)\s+\[Team_ActorFeatures\]\[Actor\]\s*$",
        RegexOptions.CultureInvariant, TimeSpan.FromMilliseconds(100));

    private static FleetEvent? ParseInjuryEvidence(string line)
    {
        if (line.Length > 4096 || line.Contains('\r') || line.Contains('\n') || ParseTimestamp(line) is not { } at)
            return null;
        var added = InjuryAdded.Match(line);
        if (added.Success)
        {
            var part = Regex.Replace(added.Groups["part"].Value, @"\s+", "") switch
            {
                "Head" or "头部" or "頭部" => InjuryPart.Head,
                "Torso" or "躯干" or "軀幹" => InjuryPart.Torso,
                "Leftarm" or "左臂" => InjuryPart.LeftArm,
                "Rightarm" or "右臂" => InjuryPart.RightArm,
                "Leftleg" or "左腿" => InjuryPart.LeftLeg,
                "Rightleg" or "右腿" => InjuryPart.RightLeg,
                _ => InjuryPart.None
            };
            return new(FleetEventType.TierOneInjury, "LocalPlayer", Timestamp: at)
                { Parts = part, NotificationId = added.Groups["id"].Value };
        }
        var surgery = SurgerySuccess.Match(line);
        if (!surgery.Success) return null;
        // The six positional captures follow the bit order of InjuryPart.
        var healed = InjuryPart.None;
        for (var index = 0; index < 6; index++)
            if (surgery.Groups[index + 1].Value == "true") healed |= (InjuryPart)(1 << index);
        return new(FleetEventType.MedBedSurgery, surgery.Groups["actor"].Value, Timestamp: at) { Parts = healed };
    }
}
