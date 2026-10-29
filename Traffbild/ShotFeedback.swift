import AVFAudio
import SwiftUI

/// A hole on the card as the feedback sees it: which one, and what it scored.
struct HoleTick: Equatable {
    var id: Int
    var value: Int
}

extension [HoleTick] {
    /// The hole that came onto the end of the card since `old`, the others unchanged; the
    /// first hole of a fresh card counts too. Nil for a whole card at once (a photo's).
    func added(since old: [HoleTick]) -> HoleTick? {
        guard let last, !old.contains(where: { $0.id == last.id }) else { return nil }
        let rest = dropLast().map(\.id)
        return rest.isEmpty || rest == old.map(\.id) ? last : nil
    }

    /// Whether exactly one hole came off since `old`, the others kept in order.
    func removedOne(since old: [HoleTick]) -> Bool {
        let ids = map(\.id)
        return count == old.count - 1 && old.map(\.id).filter(ids.contains) == ids
    }
}

/// What the phone does as holes come and go (docs/MVP.md, "Motion means something").
enum HoleFeedback {
    /// A firm tap for a 10 as it lands and a soft one for the rest; a medium one as a hole
    /// comes off. Nothing for a whole card at once, a fresh empty card or a moved hole.
    static func haptic(_ old: [HoleTick], _ new: [HoleTick]) -> SensoryFeedback? {
        if let added = new.added(since: old) {
            return added.value == 10 ? .impact(weight: .heavy) : .impact(flexibility: .soft, intensity: 0.6)
        }
        return new.removedOne(since: old) ? .impact(weight: .medium) : nil
    }
}

/// Says a new shot aloud ("Läs upp skotten"), in Swedish, in an audio session of its own
/// that mixes with other audio and ducks it for the moment.
@MainActor
final class ShotSpeaker {
    private let synthesizer: AVSpeechSynthesizer = {
        let synthesizer = AVSpeechSynthesizer()
        synthesizer.usesApplicationAudioSession = false
        return synthesizer
    }()
    private let voice = AVSpeechSynthesisVoice(language: "sv-SE")

    func say(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        // The newest shot is the one that counts: a shot still being said gives way to it.
        synthesizer.stopSpeaking(at: .immediate)
        synthesizer.speak(utterance)
    }
}
