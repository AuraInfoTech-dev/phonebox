import Foundation

/// User choices for snap-to-wake and hand gestures, kept in UserDefaults on this iPhone only.
/// Nothing here (and no camera or audio data) is ever sent to the computer.
final class GestureSettings: ObservableObject {
    static let shared = GestureSettings()

    private let defaults = UserDefaults.standard

    /// Listen for a finger snap (on-device Sound Analysis) and wake the panel.
    @Published var snapEnabled: Bool { didSet { save("snapEnabled", snapEnabled) } }
    /// Ask for two snaps within a second, so a single desk knock or clap never wakes the panel.
    @Published var doubleSnap: Bool { didSet { save("doubleSnap", doubleSnap) } }
    /// How sure the classifier must be that a sound was a snap (0.5–0.95).
    @Published var snapSensitivity: Double { didSet { save("snapSensitivity", snapSensitivity) } }

    /// Track one hand with the front camera (on-device Vision) and turn gestures into panel actions.
    @Published var gesturesEnabled: Bool { didSet { save("gesturesEnabled", gesturesEnabled) } }
    /// Keep the camera on all the time instead of only for a while after a snap. Warmer phone, more battery.
    @Published var gesturesAlwaysOn: Bool { didSet { save("gesturesAlwaysOn", gesturesAlwaysOn) } }
    /// Seconds the camera stays on after a snap or the last gesture.
    @Published var awakeSeconds: Double { didSet { save("awakeSeconds", awakeSeconds) } }
    /// Swap left and right swipes, if the direction feels backwards in your orientation.
    @Published var flipSwipe: Bool { didSet { save("flipSwipe", flipSwipe) } }

    /// Shortcut ids (from the agent's Shortcuts page) run by a held open palm and by a pinch. Empty = do nothing.
    @Published var palmShortcut: String { didSet { save("palmShortcut", palmShortcut) } }
    @Published var pinchShortcut: String { didSet { save("pinchShortcut", pinchShortcut) } }

    private init() {
        let d = UserDefaults.standard
        snapEnabled = d.object(forKey: "pb.g.snapEnabled") as? Bool ?? false
        doubleSnap = d.object(forKey: "pb.g.doubleSnap") as? Bool ?? false
        snapSensitivity = d.object(forKey: "pb.g.snapSensitivity") as? Double ?? 0.75
        gesturesEnabled = d.object(forKey: "pb.g.gesturesEnabled") as? Bool ?? false
        gesturesAlwaysOn = d.object(forKey: "pb.g.gesturesAlwaysOn") as? Bool ?? false
        awakeSeconds = d.object(forKey: "pb.g.awakeSeconds") as? Double ?? 15
        flipSwipe = d.object(forKey: "pb.g.flipSwipe") as? Bool ?? false
        palmShortcut = d.string(forKey: "pb.g.palmShortcut") ?? ""
        pinchShortcut = d.string(forKey: "pb.g.pinchShortcut") ?? ""
    }

    private func save(_ key: String, _ value: Any) {
        defaults.set(value, forKey: "pb.g." + key)
        GestureController.shared.settingsChanged()
    }
}
