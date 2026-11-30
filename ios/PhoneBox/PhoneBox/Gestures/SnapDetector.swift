import AVFoundation
import SoundAnalysis

/// Hears finger snaps with Apple's built-in sound classifier, entirely on the phone.
/// Audio buffers go straight from the microphone into the analyzer in memory: nothing is recorded, saved or sent.
final class SnapDetector: NSObject, SNResultsObserving {
    var onSnap: (() -> Void)?
    var threshold: Double = 0.75
    var requireDouble = false

    private let engine = AVAudioEngine()
    private var analyzer: SNAudioStreamAnalyzer?
    private let queue = DispatchQueue(label: "pb.snap.analysis")
    private var lastSnap: Date = .distantPast
    private var lastFire: Date = .distantPast
    private(set) var running = false

    func start() {
        guard !running else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            // mixWithOthers: the panel's radio and Now Playing keep playing; defaultToSpeaker: no earpiece routing.
            try session.setCategory(.playAndRecord, mode: .measurement,
                                    options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
            try session.setActive(true)

            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0 else { return }
            let analyzer = SNAudioStreamAnalyzer(format: format)
            let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
            request.windowDuration = CMTime(seconds: 0.5, preferredTimescale: 48_000)
            request.overlapFactor = 0.75
            try analyzer.add(request, withObserver: self)
            self.analyzer = analyzer

            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, time in
                self?.queue.async { self?.analyzer?.analyze(buffer, atAudioFramePosition: time.sampleTime) }
            }
            engine.prepare()
            try engine.start()
            running = true
        } catch {
            stop()
        }
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        if engine.isRunning { engine.stop() }
        analyzer?.removeAllRequests()
        analyzer = nil
        running = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: SNResultsObserving

    func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let result = result as? SNClassificationResult else { return }
        // The built-in classifier's label is "finger_snapping"; match loosely in case a future version renames it.
        let snap = result.classifications.first { $0.identifier.lowercased().contains("snap") }
        guard let confidence = snap?.confidence, confidence >= threshold else { return }

        let now = Date()
        // Overlapping windows report one snap several times: ignore repeats within 0.25 s.
        guard now.timeIntervalSince(lastSnap) > 0.25 else { return }
        let previous = lastSnap
        lastSnap = now
        if requireDouble {
            guard now.timeIntervalSince(previous) < 1.0 else { return }
            lastSnap = .distantPast // a third snap starts a new pair
        }
        guard now.timeIntervalSince(lastFire) > 1.0 else { return }
        lastFire = now
        DispatchQueue.main.async { [weak self] in self?.onSnap?() }
    }

    func request(_ request: SNRequest, didFailWithError error: Error) {
        DispatchQueue.main.async { [weak self] in self?.stop() }
    }
}
