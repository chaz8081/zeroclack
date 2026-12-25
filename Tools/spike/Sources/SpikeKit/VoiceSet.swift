/// A recorded voice has a neutral label, never a name.
public enum VoiceSet {
    public static func isLabel(_ name: String) -> Bool {
        name.wholeMatch(of: #/voice-[0-9]{2,}/#) != nil
    }
}
