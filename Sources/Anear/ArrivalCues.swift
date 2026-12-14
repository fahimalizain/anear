import AnearCore
import AppKit

/// The arrival cues a panel cannot provide: a macOS system sound by name and a
/// trackpad tap. Both are best effort and silent when the hardware or the named
/// system sound is missing.
enum ArrivalCues {
    static func play(_ sound: ArrivalSound) {
        guard let name = sound.systemName else { return }
        NSSound(named: NSSound.Name(name))?.play()
    }

    /// Harmless on a Mac without a trackpad: the performer simply does nothing.
    static func haptic() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }
}
