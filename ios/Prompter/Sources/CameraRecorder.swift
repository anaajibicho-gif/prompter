import AVFoundation
import Foundation
import Photos
import SwiftUI
import UIKit

struct RecordedShot: Identifiable {
    let id = UUID()
    let url: URL
    let duration: TimeInterval
    let startWordIndex: Int
}

final class CameraRecorder: NSObject, ObservableObject {
    let session = AVCaptureSession()

    @Published var isSessionRunning = false
    @Published var cameraError: String?
    @Published var cameraInfoText = "off"
    @Published var minZoom: Double = 1.0
    @Published var maxZoom: Double = 5.0
    @Published var audioLevel: Float = 0

    @Published var isRecording = false
    @Published var isPaused = false
    @Published var shotCount = 0
    @Published var elapsedSeconds: TimeInterval = 0
    @Published var isFinalizing = false
    @Published var completedVideoURL: URL?

    var onAudioSampleBuffer: ((CMSampleBuffer) -> Void)?

    private let sessionQueue = DispatchQueue(label: "prompter.camera.session")
    private let audioQueue = DispatchQueue(label: "prompter.camera.audio")

    private var videoInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private let movieOutput = AVCaptureMovieFileOutput()
    private let audioOutput = AVCaptureAudioDataOutput()

    private var shots: [RecordedShot] = []
    private var pendingFinishAfterSegment = false
    private var pendingDiscardAfterSegment = false
    private var currentSegmentStartWord = 0
    private var currentSegmentStartTime = Date()
    private var timer: Timer?
    private var segmentStartDate: Date?
    private var accumulatedDuration: TimeInterval = 0
    private var currentSettings = PrompterSettings()
    private var lastVUUpdate: CFAbsoluteTime = 0

    func configureAndStart(settings: PrompterSettings) {
        currentSettings = settings
        Task {
            let granted = await requestPermissions()
            guard granted else {
                await MainActor.run {
                    self.cameraError = "Camera or microphone access is off. Enable both in Settings → Prompter."
                }
                return
            }
            sessionQueue.async { [weak self] in
                self?.setupSession(settings: settings)
            }
        }
    }

    func stopSession() {
        stopTimer()
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
            DispatchQueue.main.async {
                self.isSessionRunning = false
                self.audioLevel = 0
            }
        }
    }

    func updateSettings(_ settings: PrompterSettings) {
        let switchedCamera = settings.useFrontCamera != currentSettings.useFrontCamera
        let needsReconfigure = switchedCamera || settings.videoQuality != currentSettings.videoQuality
        currentSettings = settings

        sessionQueue.async { [weak self] in
            guard let self else { return }
            if needsReconfigure && !self.movieOutput.isRecording {
                self.reconfigureCameraInput(settings: settings, resetZoomToWidest: switchedCamera)
            }
            self.applyMirroringAndOrientation(settings: settings)
            if !switchedCamera {
                self.applyZoom(settings.zoomFactor)
            }
            self.publishCameraInfo()
        }
    }

    func applyZoom(_ factor: Double) {
        sessionQueue.async { [weak self] in
            guard let self, let device = self.videoInput?.device else { return }
            let clamped = max(Double(device.minAvailableVideoZoomFactor), min(factor, min(Double(device.maxAvailableVideoZoomFactor), 5.0)))
            do {
                try device.lockForConfiguration()
                device.videoZoomFactor = CGFloat(clamped)
                device.unlockForConfiguration()
            } catch {}
            self.publishCameraInfo()
        }
    }

    // MARK: - Multi-shot recording

    func startNewTake(startWordIndex: Int) {
        cleanupSegments()
        accumulatedDuration = 0
        shotCount = 0
        elapsedSeconds = 0
        isPaused = false
        completedVideoURL = nil
        startNextSegment(startWordIndex: startWordIndex)
    }

    func pauseTake() {
        guard isRecording, !isPaused else { return }
        if let start = segmentStartDate {
            accumulatedDuration += Date().timeIntervalSince(start)
            segmentStartDate = nil
        }
        stopTimer()
        isPaused = true
        pendingFinishAfterSegment = false
        pendingDiscardAfterSegment = false
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.movieOutput.isRecording {
                self.movieOutput.stopRecording()
            }
        }
    }

    func resumeTake(startWordIndex: Int) {
        guard isRecording, isPaused else { return }
        isPaused = false
        startNextSegment(startWordIndex: startWordIndex)
    }

    /// Drops the last recorded shot while paused and returns the word index where that shot started
    /// so the teleprompter can automatically rewind to that exact line.
    @discardableResult
    func undoLastShot() -> Int? {
        guard isRecording, isPaused, !shots.isEmpty else { return nil }
        let removed = shots.removeLast()
        try? FileManager.default.removeItem(at: removed.url)
        accumulatedDuration = max(0, accumulatedDuration - removed.duration)
        elapsedSeconds = accumulatedDuration
        shotCount = shots.count
        if shots.isEmpty {
            isRecording = false
            isPaused = false
            stopTimer()
        }
        return removed.startWordIndex
    }

    func finishTake(discard: Bool = false) {
        guard isRecording else { return }
        if !isPaused, let start = segmentStartDate {
            accumulatedDuration += Date().timeIntervalSince(start)
            segmentStartDate = nil
        }
        stopTimer()
        isRecording = false
        isPaused = false
        isFinalizing = !discard

        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.movieOutput.isRecording {
                self.pendingFinishAfterSegment = !discard
                self.pendingDiscardAfterSegment = discard
                self.movieOutput.stopRecording()
            } else if discard {
                self.cleanupSegments()
            } else {
                self.finalizeSegments()
            }
        }
    }

    func discardTake() {
        completedVideoURL = nil
        cleanupSegments()
    }

    func saveToPhotos(url: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw NSError(domain: "Prompter", code: 1, userInfo: [NSLocalizedDescriptionKey: "Photo Library permission denied. Enable it in Settings → Prompter."])
        }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }
    }

    // MARK: - Private session setup

    private func requestPermissions() async -> Bool {
        let videoOK: Bool
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: videoOK = true
        case .notDetermined: videoOK = await AVCaptureDevice.requestAccess(for: .video)
        default: videoOK = false
        }

        let audioOK: Bool
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: audioOK = true
        case .notDetermined: audioOK = await AVCaptureDevice.requestAccess(for: .audio)
        default: audioOK = false
        }

        return videoOK && audioOK
    }

    private func configureAudioSession() {
        let audioSession = AVAudioSession.sharedInstance()
        do {
            try audioSession.setCategory(
                .playAndRecord,
                mode: .videoRecording,
                options: [.defaultToSpeaker, .allowBluetooth, .mixWithOthers]
            )
            try audioSession.setActive(true)
        } catch {}
    }

    private func setupSession(settings: PrompterSettings) {
        configureAudioSession()

        session.beginConfiguration()
        session.automaticallyConfiguresApplicationAudioSession = false
        session.sessionPreset = settings.videoQuality == .p1080 ? .hd1920x1080 : .hd1280x720

        if let camera = selectCamera(front: settings.useFrontCamera),
           let vInput = try? AVCaptureDeviceInput(device: camera),
           session.canAddInput(vInput) {
            session.addInput(vInput)
            videoInput = vInput
        }

        if let mic = AVCaptureDevice.default(for: .audio),
           let aInput = try? AVCaptureDeviceInput(device: mic),
           session.canAddInput(aInput) {
            session.addInput(aInput)
            audioInput = aInput
        }

        if session.canAddOutput(movieOutput) {
            session.addOutput(movieOutput)
        }

        audioOutput.setSampleBufferDelegate(self, queue: audioQueue)
        if session.canAddOutput(audioOutput) {
            session.addOutput(audioOutput)
        }

        session.commitConfiguration()

        applyMirroringAndOrientation(settings: settings)
        updateZoomBounds()
        // Always start at the widest non-cropped zoom factor on open.
        if let device = videoInput?.device {
            applyZoom(max(Double(device.minAvailableVideoZoomFactor), settings.zoomFactor))
        }

        if !session.isRunning {
            session.startRunning()
        }

        DispatchQueue.main.async {
            self.isSessionRunning = self.session.isRunning
            self.cameraError = nil
        }
        publishCameraInfo()
    }

    private func reconfigureCameraInput(settings: PrompterSettings, resetZoomToWidest: Bool) {
        session.beginConfiguration()
        session.sessionPreset = settings.videoQuality == .p1080 ? .hd1920x1080 : .hd1280x720

        if let existing = videoInput {
            session.removeInput(existing)
            videoInput = nil
        }

        if let camera = selectCamera(front: settings.useFrontCamera),
           let newInput = try? AVCaptureDeviceInput(device: camera),
           session.canAddInput(newInput) {
            session.addInput(newInput)
            videoInput = newInput
        }

        session.commitConfiguration()
        updateZoomBounds()

        if resetZoomToWidest, let device = videoInput?.device {
            applyZoom(Double(device.minAvailableVideoZoomFactor))
        }
    }

    private func selectCamera(front: Bool) -> AVCaptureDevice? {
        let position: AVCaptureDevice.Position = front ? .front : .back
        // Prefer built-in wide angle (or virtual multi-cam on back for 0.5x ultra-wide support).
        if !front, let triple = AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back) {
            return triple
        }
        if !front, let dualWide = AVCaptureDevice.default(.builtInDualWideCamera, for: .video, position: .back) {
            return dualWide
        }
        if let wide = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position) {
            return wide
        }
        return AVCaptureDevice.default(for: .video)
    }

    private func updateZoomBounds() {
        guard let device = videoInput?.device else { return }
        let minZ = Double(device.minAvailableVideoZoomFactor)
        let maxZ = min(Double(device.maxAvailableVideoZoomFactor), 5.0)
        DispatchQueue.main.async {
            self.minZoom = minZ
            self.maxZoom = max(minZ + 0.1, maxZ)
        }
    }

    private func applyMirroringAndOrientation(settings: PrompterSettings) {
        guard let connection = movieOutput.connection(with: .video) else { return }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = settings.useFrontCamera && settings.mirrorFrontCamera
        }
        let targetAngle: CGFloat = settings.videoShape == .horizontal ? 0 : 90
        if connection.isVideoRotationAngleSupported(targetAngle) {
            connection.videoRotationAngle = targetAngle
        }
    }

    private func publishCameraInfo() {
        guard let device = videoInput?.device else {
            DispatchQueue.main.async { self.cameraInfoText = "off" }
            return
        }
        let dims = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        let zoom = String(format: "%.1f×", device.videoZoomFactor)
        DispatchQueue.main.async {
            self.cameraInfoText = "\(dims.width)×\(dims.height) · \(zoom) · native"
        }
    }

    private func startNextSegment(startWordIndex: Int) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("prompter_seg_\(UUID().uuidString).mov")

        currentSegmentStartWord = startWordIndex
        currentSegmentStartTime = Date()

        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.applyMirroringAndOrientation(settings: self.currentSettings)
            self.movieOutput.startRecording(to: url, recordingDelegate: self)
        }

        DispatchQueue.main.async {
            self.isRecording = true
            self.isPaused = false
            self.shotCount += 1
            self.segmentStartDate = Date()
            self.startTimer()
        }
    }

    private func startTimer() {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self else { return }
            let live = self.segmentStartDate.map { Date().timeIntervalSince($0) } ?? 0
            self.elapsedSeconds = self.accumulatedDuration + live
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func cleanupSegments() {
        for s in shots {
            try? FileManager.default.removeItem(at: s.url)
        }
        shots.removeAll()
    }

    private func finalizeSegments() {
        let urls = shots.map(\.url)
        guard !urls.isEmpty else {
            DispatchQueue.main.async {
                self.isFinalizing = false
            }
            return
        }

        if urls.count == 1, let single = urls.first {
            DispatchQueue.main.async {
                self.completedVideoURL = single
                self.isFinalizing = false
            }
            return
        }

        Task {
            do {
                let merged = try await Self.mergeSegments(urls)
                await MainActor.run {
                    self.completedVideoURL = merged
                    self.isFinalizing = false
                }
            } catch {
                await MainActor.run {
                    self.completedVideoURL = urls.last
                    self.isFinalizing = false
                }
            }
        }
    }

    private static func mergeSegments(_ urls: [URL]) async throws -> URL {
        let composition = AVMutableComposition()
        guard let compVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let compAudio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw NSError(domain: "Prompter", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to build composition tracks"])
        }

        var cursor = CMTime.zero
        var firstTransform: CGAffineTransform?

        for url in urls {
            let asset = AVURLAsset(url: url)
            let duration = try await asset.load(.duration)
            let range = CMTimeRange(start: .zero, duration: duration)

            if let vTrack = try await asset.loadTracks(withMediaType: .video).first {
                if firstTransform == nil {
                    firstTransform = try await vTrack.load(.preferredTransform)
                }
                try compVideo.insertTimeRange(range, of: vTrack, at: cursor)
            }
            if let aTrack = try await asset.loadTracks(withMediaType: .audio).first {
                try compAudio.insertTimeRange(range, of: aTrack, at: cursor)
            }
            cursor = CMTimeAdd(cursor, duration)
        }

        if let firstTransform {
            compVideo.preferredTransform = firstTransform
        }

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("prompter_take_\(UUID().uuidString).mp4")
        try? FileManager.default.removeItem(at: outURL)

        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw NSError(domain: "Prompter", code: 3, userInfo: [NSLocalizedDescriptionKey: "Export session unavailable"])
        }
        exporter.outputURL = outURL
        exporter.outputFileType = .mp4
        exporter.shouldOptimizeForNetworkUse = true

        await exporter.export()
        if exporter.status == .completed {
            return outURL
        }
        throw exporter.error ?? NSError(domain: "Prompter", code: 4, userInfo: [NSLocalizedDescriptionKey: "Video export failed"])
    }

    private func computeRMS(from sampleBuffer: CMSampleBuffer) -> Float {
        guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return 0 }
        var length = 0
        var dataPointer: UnsafeMutablePointer<Int8>?
        guard CMBlockBufferGetDataPointer(blockBuffer, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &dataPointer) == kCMBlockBufferNoErr,
              let dataPointer, length >= 2 else { return 0 }

        let sampleCount = length / MemoryLayout<Int16>.size
        let samples = dataPointer.withMemoryRebound(to: Int16.self, capacity: sampleCount) { $0 }
        var sum: Float = 0
        let strideStep = max(1, sampleCount / 256)
        var count = 0
        var idx = 0
        while idx < sampleCount {
            let norm = Float(samples[idx]) / Float(Int16.max)
            sum += norm * norm
            count += 1
            idx += strideStep
        }
        guard count > 0 else { return 0 }
        return min(1.0, sqrt(sum / Float(count)) * 5.0)
    }
}

extension CameraRecorder: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        if error == nil && !pendingDiscardAfterSegment {
            let dur = max(0, Date().timeIntervalSince(currentSegmentStartTime))
            shots.append(RecordedShot(url: outputFileURL, duration: dur, startWordIndex: currentSegmentStartWord))
        } else {
            try? FileManager.default.removeItem(at: outputFileURL)
        }
        if pendingDiscardAfterSegment {
            pendingDiscardAfterSegment = false
            cleanupSegments()
        } else if pendingFinishAfterSegment {
            pendingFinishAfterSegment = false
            finalizeSegments()
        }
    }
}

extension CameraRecorder: AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        onAudioSampleBuffer?(sampleBuffer)

        let now = CFAbsoluteTimeGetCurrent()
        if now - lastVUUpdate >= 0.07 {
            lastVUUpdate = now
            let level = computeRMS(from: sampleBuffer)
            DispatchQueue.main.async {
                self.audioLevel = level
            }
        }
    }
}

struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession
    let mirrorPreview: Bool

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {
        if let connection = uiView.previewLayer.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = mirrorPreview
        }
    }

    final class PreviewUIView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}
