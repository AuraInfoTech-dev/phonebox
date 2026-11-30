import SwiftUI

struct GestureSettingsView: View {
    @ObservedObject private var s = GestureSettings.shared
    @ObservedObject private var controller = GestureController.shared

    var body: some View {
        Form {
            if let problem = controller.permissionProblem {
                Section {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
            }

            Section {
                InfoRow("Microphone", value: controller.listening ? "Listening for snaps" : "Off")
                InfoRow("Camera", value: controller.watching ? "Watching for gestures" : "Off")
                InfoRow("Last gesture", value: controller.lastEvent)
            } footer: {
                Text("Everything is detected on this iPhone. No audio or video is recorded, stored or sent anywhere; the computer only receives \"wake\", \"next page\", \"previous page\" or a shortcut id. iOS shows an orange dot while the microphone is on and a green dot while the camera is on.")
            }

            Section {
                Toggle("Snap to wake", isOn: $s.snapEnabled)
                Toggle("Require two snaps", isOn: $s.doubleSnap).disabled(!s.snapEnabled)
                VStack(alignment: .leading) {
                    Text("Strictness: \(Int(s.snapSensitivity * 100))%")
                    Slider(value: $s.snapSensitivity, in: 0.5...0.95, step: 0.05)
                }
                .disabled(!s.snapEnabled)
            } header: {
                Text("Finger snap")
            } footer: {
                Text("Higher strictness means fewer false wakes from claps or knocks, but snaps must be clearer. Two snaps is the most reliable.")
            }

            Section {
                Toggle("Hand gestures", isOn: $s.gesturesEnabled)
                Toggle("Camera always on", isOn: $s.gesturesAlwaysOn).disabled(!s.gesturesEnabled)
                if s.gesturesEnabled && !s.gesturesAlwaysOn {
                    Stepper("Camera stays on \(Int(s.awakeSeconds)) s after a snap", value: $s.awakeSeconds, in: 5...120, step: 5)
                }
                Toggle("Flip swipe direction", isOn: $s.flipSwipe).disabled(!s.gesturesEnabled)
            } header: {
                Text("Hand gestures (front camera)")
            } footer: {
                Text("Swipe your hand left or right in front of the phone to change pages. Without \"always on\", the camera only runs after a snap, and each gesture keeps it on a little longer. Always on keeps the phone warmer and uses more battery.")
            }

            Section {
                TextField("Shortcut id for open palm (hold ~1 s)", text: $s.palmShortcut)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Shortcut id for pinch", text: $s.pinchShortcut)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            } header: {
                Text("Actions on the computer")
            } footer: {
                Text("Use the id of a shortcut from the agent's Shortcuts page, for example one that presses Alt+Tab or Play/Pause. Leave open palm empty to just wake the panel.")
            }
        }
        .navigationTitle("Snap & gestures")
        .navigationBarTitleDisplayMode(.inline)
    }
}
