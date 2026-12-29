import AudioToolbox
import Foundation

/// The coins' clink. It follows the silent switch.
enum PiggySound {
    /// Loaded once, the first time it sounds.
    private static let clink: SystemSoundID = {
        var sound: SystemSoundID = 0
        if let url = Bundle.main.url(forResource: "clink", withExtension: "wav") { AudioServicesCreateSystemSoundID(url as CFURL, &sound) }
        return sound
    }()

    static func playClink() { AudioServicesPlaySystemSound(clink) }
}
