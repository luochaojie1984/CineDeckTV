import Foundation
import AudioToolbox

@MainActor
public enum UISoundPlayer {
    private static var sounds: [String: SystemSoundID] = [:]
    private static var lastCue: TimeInterval = -.infinity

    private static func cue(_ name: String, gap: TimeInterval) {
        let now = ProcessInfo.processInfo.systemUptime
        guard (name != "Glide" || now - lastCue > gap), !UserDefaults.standard.bool(forKey: "cinedeck.quietUI") else { return }
        if sounds[name] == nil {
            guard let url = Bundle.main.url(forResource: name, withExtension: "wav") else { return }
            var id: SystemSoundID = 0
            guard AudioServicesCreateSystemSoundID(url as CFURL, &id) == 0 else { return }
            sounds[name] = id
        }
        if let id = sounds[name] {
            lastCue = now
            AudioServicesPlaySystemSound(id)
        }
    }

    public static func focusMove() { cue("Glide", gap: 0.135) }
    public static func select() { cue("Confirm", gap: 0.035) }
    public static func error() { cue("Notice", gap: 0) }
}
