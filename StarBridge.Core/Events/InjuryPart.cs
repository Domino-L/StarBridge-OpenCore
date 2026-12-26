namespace StarBridge.Core.Events;

[Flags]
public enum InjuryPart
{
    None = 0, Head = 1, Torso = 2, LeftArm = 4, RightArm = 8, LeftLeg = 16, RightLeg = 32
}
