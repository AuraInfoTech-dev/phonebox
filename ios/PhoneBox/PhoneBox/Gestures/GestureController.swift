import AVFoundation
import UIKit
import WebKit

/// Snap to wake, then hand gestures for a while. Everything runs on the phone; the panel only receives
/// `window.onNativeGesture('wake' | 'next' | 'prev' | 'run:<id>')`.
final class GestureController: ObservableObject {
    static let shared = GestureController()

    /// What the camera / microphone are doing, for the settings screen.
    @Published private(set) var listening = false
    @Published private(set) var watching = false
    @Published private(set) var lastEvent = "—"
    @Published private(set) var permissionProblem: String?

    private let snap = SnapDetector()
    private let hands = HandGestureDetector()
    private weak var webView: WKWebView?
    private var sleepTimer: Timer?
    private var inForeground = true
    private var observers: [NSObjectProtocol] = []

    private init() {
        snap.onSnap = { [weak self] in self?.snapped() }
        hands.onGesture = { [weak self] in self?.handled($0) }

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.inForeground = false
            self?.apply()
        })
        observers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.inForeground = true
            self?.apply()
        })
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        observers.append(center.addObserver(forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.hands.updateOrientation()
            // the screen finishes rotating after the device reports it: read it again once it has
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self?.hands.updateOrientation() }
        })
        // Another app or a call took the microphone: start again when it is free.
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            self?.snap.stop()
            self?.apply()
        })
    }

    /// The panel's web view, set when a panel is built.
    func attach(_ webView: WKWebView) {
        self.webView = webView
        apply()
    }

    func detach(_ webView: WKWebView) {
        if self.webView === webView { self.webView = nil }
    }

    func settingsChanged() {
        DispatchQueue.main.async { [weak self] in self?.apply() }
    }

    // MARK: State

    private func apply() {
        let s = GestureSettings.shared
        let active = inForeground && webView != nil

        snap.threshold = s.snapSensitivity
        snap.requireDouble = s.doubleSnap
        if active && s.snapEnabled {
            withPermission(.audio) { [weak self] ok in
                guard let self else { return }
                if ok { self.snap.start() }
                self.listening = self.snap.running
            }
        } else {
            snap.stop()
            listening = false
        }

        if active && s.gesturesEnabled && s.gesturesAlwaysOn {
            startCamera()
        } else if !(active && s.gesturesEnabled) {
            stopCamera()
        }
        // otherwise the camera follows the wake window (startCamera on snap, stopCamera on the timer)
    }

    private func startCamera() {
        withPermission(.video) { [weak self] ok in
            guard let self, ok else { return }
            self.hands.start()
            self.watching = self.hands.running
        }
    }

    private func stopCamera() {
        sleepTimer?.invalidate()
        sleepTimer = nil
        hands.stop()
        watching = false
    }

    private func keepAwake() {
        let s = GestureSettings.shared
        guard s.gesturesEnabled, !s.gesturesAlwaysOn else { return }
        startCamera()
        sleepTimer?.invalidate()
        sleepTimer = Timer.scheduledTimer(withTimeInterval: max(5, s.awakeSeconds), repeats: false) { [weak self] _ in
            self?.stopCamera()
        }
    }

    // MARK: Events

    private func snapped() {
        lastEvent = "Snap"
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        send("wake")
        keepAwake()
    }

    private func handled(_ gesture: HandGesture) {
        let s = GestureSettings.shared
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        switch gesture {
        case .swipeLeft:
            lastEvent = "Swipe left"
            send(s.flipSwipe ? "prev" : "next")
        case .swipeRight:
            lastEvent = "Swipe right"
            send(s.flipSwipe ? "next" : "prev")
        case .palm:
            lastEvent = "Open palm"
            let id = s.palmShortcut.trimmingCharacters(in: .whitespaces)
            send(id.isEmpty ? "wake" : "run:" + id)
        case .pinch:
            lastEvent = "Pinch"
            let id = s.pinchShortcut.trimmingCharacters(in: .whitespaces)
            if !id.isEmpty { send("run:" + id) }
        }
        keepAwake()
    }

    private func send(_ command: String) {
        // Only fixed words and the user's own shortcut id reach the page, JSON-encoded so no id can break out.
        guard let data = try? JSONSerialization.data(withJSONObject: [command]),
              let array = String(data: data, encoding: .utf8) else { return }
        webView?.evaluateJavaScript("window.onNativeGesture && window.onNativeGesture(\(array)[0])")
    }

    // MARK: Permissions

    private func withPermission(_ media: AVMediaType, _ done: @escaping (Bool) -> Void) {
        let name = media == .audio ? "Microphone" : "Camera"
        switch AVCaptureDevice.authorizationStatus(for: media) {
        case .authorized:
            permissionProblem = nil
            done(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: media) { granted in
                DispatchQueue.main.async { [weak self] in
                    self?.permissionProblem = granted ? nil : "\(name) access is off. Turn it on in Settings › PhoneBox."
                    done(granted)
                }
            }
        default:
            permissionProblem = "\(name) access is off. Turn it on in Settings › PhoneBox."
            done(false)
        }
    }
}
