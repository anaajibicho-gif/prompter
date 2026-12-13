import SwiftUI
import UIKit

struct RecorderView: View {
    @EnvironmentObject private var store: ScriptStore
    @Environment(\.dismiss) private var dismiss

    let script: ScriptItem

    @StateObject private var camera = CameraRecorder()
    @StateObject private var voice = VoiceFollower()

    @State private var showSettings = false
    @State private var countdownValue: Int?
    @State private var isBusyWithCountdown = false
    @State private var toastMessage: String?
    @State private var isSteadyScrolling = false
    @State private var steadyTimer: Timer?

    private var settings: PrompterSettings { store.settings }
    private var isScrollActive: Bool {
        settings.scrollMode == .voice ? voice.isListening : isSteadyScrolling
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()

                // Live camera preview
                CameraPreviewView(
                    session: camera.session,
                    mirrorPreview: settings.useFrontCamera && settings.mirrorFrontCamera
                )
                .ignoresSafeArea()
                .opacity(camera.isSessionRunning ? 1 : 0)
                .animation(.easeInOut(duration: 0.35), value: camera.isSessionRunning)

                // Optional rule-of-thirds framing grid
                if settings.showGrid {
                    FramingGridOverlay()
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }

                if let err = camera.cameraError {
                    Text(err)
                        .font(.system(size: 15))
                        .foregroundStyle(PrompterTheme.text2)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 36)
                } else if !camera.isSessionRunning {
                    Text("Waiting for camera…")
                        .font(.system(size: 15))
                        .foregroundStyle(PrompterTheme.text3)
                }

                // Teleprompter overlay right below the camera lens
                VStack(spacing: 0) {
                    Spacer().frame(height: 52)
                    prompterOverlay(totalHeight: geo.size.height)
                    Spacer()
                }

                // Top & Bottom bars
                VStack {
                    topBar
                    Spacer()
                    if settings.scrollMode == .steady {
                        steadySpeedHud
                            .padding(.bottom, 8)
                    }
                    bottomBar
                }

                // Countdown overlay (first shot only)
                if let count = countdownValue {
                    Text("\(count)")
                        .font(.system(size: 144, weight: .heavy).monospacedDigit())
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.6), radius: 24)
                        .transition(.scale(scale: 1.35).combined(with: .opacity))
                        .id(count)
                }

                // Merging indicator
                if camera.isFinalizing {
                    ZStack {
                        Color.black.opacity(0.55).ignoresSafeArea()
                        VStack(spacing: 12) {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(1.3)
                            Text("Preparing your take…")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        .padding(24)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                }

                // Toast
                if let toastMessage {
                    VStack {
                        Text(toastMessage)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(.top, 64)
                        Spacer()
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .statusBarHidden(true)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            voice.loadScript(script.body)
            camera.onAudioSampleBuffer = { [weak voice] buffer in
                voice?.appendAudioSampleBuffer(buffer)
            }
            camera.configureAndStart(settings: store.settings)
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            stopScrolling()
            camera.stopSession()
        }
        .onChange(of: store.settings) { oldVal, newSettings in
            if oldVal.scrollMode != newSettings.scrollMode {
                let wasActive = isScrollActive
                stopScrolling()
                if wasActive { startScrolling() }
            } else if oldVal.scrollSpeed != newSettings.scrollSpeed && isSteadyScrolling {
                restartSteadyTimer()
            }
            camera.updateSettings(newSettings)
        }
        .onChange(of: voice.errorMessage) { _, msg in
            if let msg {
                showToast(msg)
                voice.errorMessage = nil
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsSheetView(
                settings: $store.settings,
                minZoom: camera.minZoom,
                maxZoom: camera.maxZoom,
                cameraInfo: camera.cameraInfoText,
                isRecording: camera.isRecording
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .fullScreenCover(
            isPresented: Binding(
                get: { camera.completedVideoURL != nil },
                set: { if !$0 { camera.discardTake() } }
            )
        ) {
            if let url = camera.completedVideoURL {
                ReviewView(
                    videoURL: url,
                    duration: camera.elapsedSeconds,
                    shots: camera.shotCount,
                    onRetake: {
                        camera.discardTake()
                        voice.reset()
                    },
                    onSave: {
                        try await camera.saveToPhotos(url: url)
                    }
                )
            }
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        ZStack {
            HStack(spacing: 8) {
                Button {
                    if camera.isRecording {
                        camera.finishTake(discard: true)
                    }
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel("Close")

                if camera.isSessionRunning {
                    MicVUPill(level: camera.audioLevel)
                }

                Spacer()

                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel("Studio settings")
            }

            if camera.isRecording {
                HStack(spacing: 7) {
                    if !camera.isPaused {
                        Circle()
                            .fill(PrompterTheme.red)
                            .frame(width: 9, height: 9)
                    }
                    Text((camera.isPaused ? "Paused · " : "") + formatTime(camera.elapsedSeconds))
                        .font(.system(size: 15, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white)
                    if camera.shotCount > 1 || camera.isPaused {
                        Text("· shot \(camera.isPaused ? camera.shotCount + 1 : camera.shotCount)")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(PrompterTheme.text2)
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(.ultraThinMaterial, in: Capsule())
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
    }

    // MARK: - Prompter overlay

    private func prompterOverlay(totalHeight: CGFloat) -> some View {
        let boxHeight = max(140, totalHeight * (settings.prompterHeightPercent / 100.0))
        let dim = settings.backdropPercent / 100.0

        return ZStack(alignment: .topLeading) {
            // Subtle amber progress hairline
            GeometryReader { barGeo in
                ZStack(alignment: .leading) {
                    Color.white.opacity(0.08)
                    PrompterTheme.amber
                        .frame(width: barGeo.size.width * voice.progress)
                        .animation(.easeOut(duration: 0.25), value: voice.progress)
                }
            }
            .frame(height: 2)

            // Left reading guide bar
            RoundedRectangle(cornerRadius: 2)
                .fill(isScrollActive ? PrompterTheme.amber : Color.white.opacity(0.28))
                .frame(width: 4, height: CGFloat(settings.fontSize) * 1.15)
                .shadow(color: isScrollActive ? PrompterTheme.amber.opacity(0.6) : .clear, radius: 6)
                .offset(x: 8, y: boxHeight * 0.26)

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 10) {
                        Spacer().frame(height: boxHeight * 0.24)

                        let chunks = scriptChunks(from: voice.words)
                        ForEach(chunks) { chunk in
                            let isPast = settings.dimSpokenWords && chunk.endWordIndex < voice.currentWordIndex
                            chunkText(chunk)
                                .font(.system(size: CGFloat(settings.fontSize), weight: .semibold))
                                .foregroundStyle(.white)
                                .opacity(isPast ? 0.42 : 1.0)
                                .shadow(color: .black.opacity(0.5), radius: 8, y: 1)
                                .lineSpacing(4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(chunk.startWordIndex)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    voice.jumpToWord(chunk.startWordIndex)
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                }
                                .animation(.easeOut(duration: 0.2), value: isPast)
                        }

                        Spacer().frame(height: boxHeight * 0.75)
                    }
                    .frame(maxWidth: settings.narrowColumn ? 340 : .infinity)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, settings.narrowColumn ? 30 : 24)
                    .scaleEffect(x: settings.mirrorText ? -1 : 1, y: 1)
                }
                .onChange(of: voice.currentWordIndex) { _, newIdx in
                    let targetChunk = chunkStartIndex(for: newIdx, in: voice.words)
                    withAnimation(.easeOut(duration: 0.35)) {
                        proxy.scrollTo(targetChunk, anchor: UnitPoint(x: 0.5, y: 0.28))
                    }
                }
            }
        }
        .frame(height: boxHeight)
        .background(
            LinearGradient(
                colors: [
                    Color.black.opacity(min(0.95, dim + 0.18)),
                    Color.black.opacity(dim),
                    Color.black.opacity(0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: .black, location: 0.12),
                    .init(color: .black, location: 0.80),
                    .init(color: .clear, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    // MARK: - Steady speed HUD

    private var steadySpeedHud: some View {
        HStack(spacing: 8) {
            Button {
                store.settings.scrollSpeed = max(15, store.settings.scrollSpeed - 5)
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Color.white.opacity(0.12), in: Circle())
            }
            Text("\(Int(settings.scrollSpeed)) pt/s")
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(PrompterTheme.text2)
                .frame(minWidth: 54)
            Button {
                store.settings.scrollSpeed = min(120, store.settings.scrollSpeed + 5)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Color.white.opacity(0.12), in: Circle())
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial, in: Capsule())
    }

    // MARK: - Bottom bar

    private var bottomBar: some View {
        HStack {
            // Left: Listen / Scroll toggle
            HStack(spacing: 8) {
                Button {
                    toggleScrolling()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: scrollButtonIcon)
                            .font(.system(size: 15, weight: .semibold))
                        Text(scrollButtonTitle)
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(isScrollActive ? PrompterTheme.amberInk : .white)
                    .frame(height: 44)
                    .padding(.horizontal, 14)
                    .background(
                        isScrollActive ? AnyShapeStyle(PrompterTheme.amber) : AnyShapeStyle(.ultraThinMaterial),
                        in: Capsule()
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Center: Record / Pause button
            Button {
                handleRecordTap()
            } label: {
                ZStack {
                    Circle()
                        .strokeBorder(camera.isRecording && !camera.isPaused ? PrompterTheme.red : .white, lineWidth: 4)
                        .frame(width: 78, height: 78)

                    if camera.isRecording && !camera.isPaused {
                        Image(systemName: "pause.fill")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(.white)
                    } else {
                        Circle()
                            .fill(PrompterTheme.red)
                            .frame(width: 62, height: 62)
                    }
                }
            }
            .disabled(isBusyWithCountdown || !camera.isSessionRunning)
            .opacity(isBusyWithCountdown ? 0.6 : 1)
            .accessibilityLabel(camera.isRecording && !camera.isPaused ? "Pause" : "Record")

            // Right: Redo Shot + Done (when recording) OR Restart + Flip (when idle)
            HStack(spacing: 8) {
                if camera.isRecording {
                    if camera.isPaused && camera.shotCount > 0 {
                        Button {
                            if let rewindWord = camera.undoLastShot() {
                                voice.jumpToWord(rewindWord)
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                showToast(camera.shotCount == 0 ? "Shot cleared — rewound to start" : "Dropped last shot — script rewound")
                            }
                        } label: {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .accessibilityLabel("Redo last shot")
                    }

                    Button {
                        stopScrolling()
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        camera.finishTake()
                    } label: {
                        Text("Done")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.black)
                            .frame(height: 44)
                            .padding(.horizontal, 16)
                            .background(.white, in: Capsule())
                    }
                } else {
                    Button {
                        voice.reset()
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .accessibilityLabel("Back to the top")

                    Button {
                        store.settings.useFrontCamera.toggle()
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath.camera")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .accessibilityLabel("Switch camera")
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.top, 18)
        .padding(.bottom, 16)
        .background(
            LinearGradient(
                colors: [Color.black.opacity(0), Color.black.opacity(0.62)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
        )
    }

    private var scrollButtonIcon: String {
        if settings.scrollMode == .steady {
            return isSteadyScrolling ? "pause.fill" : "play.fill"
        }
        return voice.isListening ? "mic.fill" : "mic.slash"
    }

    private var scrollButtonTitle: String {
        if settings.scrollMode == .steady {
            return isSteadyScrolling ? "Scrolling" : "Scroll"
        }
        return voice.isListening ? "Listening" : "Listen"
    }

    // MARK: - Actions & helpers

    private func toggleScrolling() {
        if isScrollActive {
            stopScrolling()
        } else {
            startScrolling()
        }
    }

    private func startScrolling() {
        if settings.scrollMode == .voice {
            stopSteadyTimer()
            voice.startListening()
        } else {
            voice.stopListening()
            isSteadyScrolling = true
            restartSteadyTimer()
        }
    }

    private func stopScrolling() {
        voice.stopListening()
        stopSteadyTimer()
    }

    private func restartSteadyTimer() {
        steadyTimer?.invalidate()
        // Advance words smoothly based on configured speed (15..120 -> ~1.0 to 5.5 words/sec)
        let wordsPerSec = max(0.8, settings.scrollSpeed / 20.0)
        let interval = 1.0 / wordsPerSec
        steadyTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in
            Task { @MainActor in
                guard isSteadyScrolling else { return }
                if voice.currentWordIndex + 1 < voice.words.count {
                    voice.currentWordIndex += 1
                } else {
                    stopSteadyTimer()
                }
            }
        }
    }

    private func stopSteadyTimer() {
        steadyTimer?.invalidate()
        steadyTimer = nil
        isSteadyScrolling = false
    }

    private func handleRecordTap() {
        if !camera.isRecording {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            Task {
                if settings.autoListenOnRecord && settings.scrollMode == .voice && !voice.isListening {
                    voice.startListening()
                }
                await runCountdownIfNeeded()
                camera.startNewTake(startWordIndex: voice.currentWordIndex)
                if settings.autoListenOnRecord && settings.scrollMode == .steady {
                    startScrolling()
                }
            }
        } else if camera.isPaused {
            // Resuming after a pause starts IMMEDIATELY — no 3-second countdown on subsequent cuts!
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            camera.resumeTake(startWordIndex: voice.currentWordIndex)
            if settings.autoListenOnRecord {
                startScrolling()
            }
        } else {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            stopScrolling()
            camera.pauseTake()
        }
    }

    private func runCountdownIfNeeded() async {
        guard settings.countdownEnabled else { return }
        isBusyWithCountdown = true
        for n in [3, 2, 1] {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                countdownValue = n
            }
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            try? await Task.sleep(nanoseconds: 800_000_000)
        }
        countdownValue = nil
        isBusyWithCountdown = false
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return "\(total / 60):\(String(format: "%02d", total % 60))"
    }

    private func showToast(_ msg: String) {
        withAnimation { toastMessage = msg }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) {
            withAnimation { toastMessage = nil }
        }
    }

    // MARK: - Chunking & Cue Rendering

    private struct ScriptChunk: Identifiable {
        let startWordIndex: Int
        let endWordIndex: Int
        let words: [ScriptWord]
        var id: Int { startWordIndex }
    }

    private func scriptChunks(from words: [ScriptWord]) -> [ScriptChunk] {
        guard !words.isEmpty else { return [] }
        var chunks: [ScriptChunk] = []
        var buffer: [ScriptWord] = []

        for word in words {
            if !buffer.isEmpty && (word.hasLeadingNewline || buffer.count >= 6) {
                chunks.append(ScriptChunk(startWordIndex: buffer.first!.id, endWordIndex: buffer.last!.id, words: buffer))
                buffer = []
            }
            buffer.append(word)
        }
        if !buffer.isEmpty {
            chunks.append(ScriptChunk(startWordIndex: buffer.first!.id, endWordIndex: buffer.last!.id, words: buffer))
        }
        return chunks
    }

    private func chunkText(_ chunk: ScriptChunk) -> Text {
        chunk.words.enumerated().reduce(Text("")) { acc, pair in
            let (idx, word) = pair
            let sep = idx == 0 ? Text("") : Text(" ")
            if word.isCue {
                return acc + sep + Text("[\(word.raw.uppercased())]")
                    .font(.system(size: max(14, CGFloat(settings.fontSize) * 0.62), weight: .bold))
                    .foregroundColor(PrompterTheme.amber)
            } else {
                return acc + sep + Text(word.raw)
            }
        }
    }

    private func chunkStartIndex(for wordIndex: Int, in words: [ScriptWord]) -> Int {
        let chunks = scriptChunks(from: words)
        var best = 0
        for c in chunks {
            if c.startWordIndex <= wordIndex {
                best = c.startWordIndex
            } else {
                break
            }
        }
        return best
    }
}

private struct MicVUPill: View {
    let level: Float
    private let weights: [CGFloat] = [0.65, 1.0, 0.85, 0.55]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<4, id: \.self) { idx in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(barColor)
                    .frame(width: 3, height: 5 + CGFloat(level) * 16 * weights[idx])
                    .animation(.linear(duration: 0.07), value: level)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(.ultraThinMaterial, in: Capsule())
        .accessibilityLabel("Microphone level")
    }

    private var barColor: Color {
        if level > 0.75 { return PrompterTheme.amber }
        if level > 0.08 { return PrompterTheme.green }
        return Color.white.opacity(0.35)
    }
}

private struct FramingGridOverlay: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            Path { path in
                path.move(to: CGPoint(x: w / 3, y: 0))
                path.addLine(to: CGPoint(x: w / 3, y: h))
                path.move(to: CGPoint(x: 2 * w / 3, y: 0))
                path.addLine(to: CGPoint(x: 2 * w / 3, y: h))
                path.move(to: CGPoint(x: 0, y: h / 3))
                path.addLine(to: CGPoint(x: w, y: h / 3))
                path.move(to: CGPoint(x: 0, y: 2 * h / 3))
                path.addLine(to: CGPoint(x: w, y: 2 * h / 3))
            }
            .stroke(Color.white.opacity(0.28), lineWidth: 0.75)
        }
    }
}
