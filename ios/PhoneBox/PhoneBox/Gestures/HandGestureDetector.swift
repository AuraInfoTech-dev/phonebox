import AVFoundation
import UIKit
import Vision

enum HandGesture {
    case swipeLeft, swipeRight, palm, pinch
}

/// Tracks one hand with the front camera and Apple's Vision hand-pose model, entirely on the phone.
/// Frames are analysed in memory and dropped: nothing is recorded, saved or sent. Only the gesture name leaves
/// this class.
final class HandGestureDetector: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    var onGesture: ((HandGesture) -> Void)?

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "pb.hand.vision")
    private let request: VNDetectHumanHandPoseRequest = {
        let r = VNDetectHumanHandPoseRequest()
        r.maximumHandCount = 1
        return r
    }()
    private var configured = false
    private(set) var running = false

    // Tracking state (only touched on `queue`).
    private struct Sample { let t: TimeInterval; let x: CGFloat; let y: CGFloat }
    private var trail: [Sample] = []
    private var cooldownUntil: TimeInterval = 0
    private var palmSince: TimeInterval?
    private var palmAnchor: CGPoint = .zero
    private var palmFired = false
    private var pinchSince: TimeInterval?
    private var pinchFired = false
    private var orientation: CGImagePropertyOrientation = .leftMirrored

    func start() {
        guard !running else { return }
        if !configured { configure() }
        guard configured else { return }
        updateOrientation()
        queue.async { [weak self] in
            self?.resetTracking()
            self?.session.startRunning()
        }
        running = true
    }

    func stop() {
        guard running else { return }
        running = false
        queue.async { [weak self] in self?.session.stopRunning() }
    }

    /// Call when the device rotates, so left and right stay left and right.
    func updateOrientation() {
        // The screen's own orientation: right even when the phone lies flat or has not reported a rotation yet.
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let o: CGImagePropertyOrientation
        switch scene?.interfaceOrientation ?? .portrait {
        case .portraitUpsideDown: o = .rightMirrored
        case .landscapeRight: o = .downMirrored
        case .landscapeLeft: o = .upMirrored
        default: o = .leftMirrored
        }
        queue.async { [weak self] in self?.orientation = o }
    }

    private func configure() {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .vga640x480 // plenty for one hand at desk distance, light on battery and heat
        guard
            let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
            let input = try? AVCaptureDeviceInput(device: camera),
            session.canAddInput(input)
        else { return }
        session.addInput(input)

        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)

        // 15 fps is enough to see a swipe and keeps the phone cool on a 24/7 charger.
        if (try? camera.lockForConfiguration()) != nil {
            camera.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 24)
            camera.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 24)
            camera.unlockForConfiguration()
        }
        configured = true
    }

    private func resetTracking() {
        trail.removeAll()
        palmSince = nil; palmFired = false
        pinchSince = nil; pinchFired = false
    }

    // MARK: Frames

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let now = CACurrentMediaTime()
        let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: orientation, options: [:])
        guard (try? handler.perform([request])) != nil,
              let hand = request.results?.first,
              let points = try? hand.recognizedPoints(.all)
        else {
            // A fast swipe blurs the hand for a frame or two: keep the trail, forget it only after 0.4 s.
            if let last = trail.last, now - last.t > 0.4 { resetTracking() }
            return
        }
        analyse(points, at: now)
    }

    private func point(_ p: [VNHumanHandPoseObservation.JointName: VNRecognizedPoint],
                       _ name: VNHumanHandPoseObservation.JointName) -> CGPoint? {
        guard let rp = p[name], rp.confidence > 0.3 else { return nil }
        return rp.location
    }

    private func analyse(_ p: [VNHumanHandPoseObservation.JointName: VNRecognizedPoint], at now: TimeInterval) {
        guard let wrist = point(p, .wrist), let middleMCP = point(p, .middleMCP) else { return }
        let handSize = hypot(middleMCP.x - wrist.x, middleMCP.y - wrist.y)
        guard handSize > 0.04 else { resetTracking(); return } // too far away or a misdetection
        guard now >= cooldownUntil else { return }

        // Swipe: the palm centre travels sideways fast.
        trail.append(Sample(t: now, x: middleMCP.x, y: middleMCP.y))
        trail.removeAll { now - $0.t > 0.7 }
        if let first = trail.first {
            let dx = middleMCP.x - first.x
            let dy = middleMCP.y - first.y
            if abs(dx) > 0.16, abs(dy) < abs(dx) * 0.8, now - first.t > 0.08 {
                fire(dx < 0 ? .swipeLeft : .swipeRight, at: now)
                return
            }
        }

        // Pinch: thumb tip touches index tip.
        if let thumb = point(p, .thumbTip), let index = point(p, .indexTip) {
            let gap = hypot(thumb.x - index.x, thumb.y - index.y)
            if gap < handSize * 0.28 {
                if pinchSince == nil { pinchSince = now }
                if !pinchFired, let since = pinchSince, now - since > 0.3 {
                    pinchFired = true
                    fire(.pinch, at: now, clearTrail: true)
                    return
                }
            } else if gap > handSize * 0.45 {
                pinchSince = nil; pinchFired = false // re-arm only after a clear release
            }
        }

        // Open palm: all four fingers extended (tip farther from the wrist than its PIP joint), held still.
        let fingers: [(VNHumanHandPoseObservation.JointName, VNHumanHandPoseObservation.JointName)] =
            [(.indexTip, .indexPIP), (.middleTip, .middlePIP), (.ringTip, .ringPIP), (.littleTip, .littlePIP)]
        let extended = fingers.allSatisfy { pair -> Bool in
            guard let tip = point(p, pair.0), let pip = point(p, pair.1) else { return false }
            return hypot(tip.x - wrist.x, tip.y - wrist.y) > hypot(pip.x - wrist.x, pip.y - wrist.y) * 1.15
        }
        if extended {
            if palmSince == nil { palmSince = now; palmAnchor = middleMCP }
            let drift = hypot(middleMCP.x - palmAnchor.x, middleMCP.y - palmAnchor.y)
            if drift > 0.05 { palmSince = now; palmAnchor = middleMCP } // moving: that's a swipe, not a hold
            if !palmFired, let since = palmSince, now - since > 0.8 {
                palmFired = true
                fire(.palm, at: now, clearTrail: true)
            }
        } else {
            palmSince = nil; palmFired = false
        }
    }

    private func fire(_ gesture: HandGesture, at now: TimeInterval, clearTrail: Bool = true) {
        cooldownUntil = now + 0.8
        if clearTrail { trail.removeAll() }
        DispatchQueue.main.async { [weak self] in self?.onGesture?(gesture) }
    }
}
