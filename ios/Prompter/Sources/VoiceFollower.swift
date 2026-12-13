import AVFoundation
import Foundation
import Speech

struct ScriptWord: Identifiable, Equatable {
    let id: Int
    let raw: String
    let normalized: String
    let isCue: Bool
    let hasLeadingNewline: Bool
    let isParagraphBreak: Bool
}

@MainActor
final class VoiceFollower: ObservableObject {
    @Published private(set) var words: [ScriptWord] = []
    @Published var currentWordIndex: Int = 0
    @Published private(set) var isListening: Bool = false
    @Published var errorMessage: String?

    private let recognizer: SFSpeechRecognizer? = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let bufferQueue = DispatchQueue(label: "prompter.speech.buffer")
    private var restartWorkItem: DispatchWorkItem?
    private var consecutiveErrors = 0

    private static let numberWords = [
        "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
        "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen", "twenty"
    ]

    var progress: Double {
        guard !words.isEmpty else { return 0 }
        return min(1.0, max(0.0, Double(currentWordIndex) / Double(max(1, words.count - 1))))
    }

    func loadScript(_ text: String) {
        words = Self.tokenize(text)
        currentWordIndex = 0
    }

    func reset() {
        currentWordIndex = 0
    }

    func jumpToWord(_ index: Int) {
        guard !words.isEmpty else {
            currentWordIndex = 0
            return
        }
        currentWordIndex = max(0, min(words.count - 1, index))
    }

    func toggleListening() {
        if isListening {
            stopListening()
        } else {
            startListening()
        }
    }

    func startListening() {
        guard !isListening else { return }
        consecutiveErrors = 0

        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch status {
                case .authorized:
                    self.beginRecognitionSession()
                case .denied, .restricted:
                    self.errorMessage = "Speech recognition is blocked. Enable it in Settings → Prompter, or use Steady scroll."
                    self.isListening = false
                case .notDetermined:
                    self.isListening = false
                @unknown default:
                    self.isListening = false
                }
            }
        }
    }

    func stopListening() {
        isListening = false
        restartWorkItem?.cancel()
        restartWorkItem = nil
        teardownTask()
    }

    nonisolated func appendAudioSampleBuffer(_ sampleBuffer: CMSampleBuffer) {
        bufferQueue.async { [weak self] in
            self?.request?.appendAudioSampleBuffer(sampleBuffer)
        }
    }

    private func beginRecognitionSession() {
        guard let recognizer, recognizer.isAvailable else {
            errorMessage = "Speech recognizer isn't available right now."
            isListening = false
            return
        }

        teardownTask()

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            req.requiresOnDeviceRecognition = true
        }

        bufferQueue.sync {
            self.request = req
        }
        isListening = true

        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let result {
                    self.consecutiveErrors = 0
                    self.onHeard(result.bestTranscription.formattedString)
                    if result.isFinal && self.isListening {
                        self.scheduleRestart()
                    }
                } else if error != nil && self.isListening {
                    self.consecutiveErrors += 1
                    if self.consecutiveErrors >= 5 {
                        self.errorMessage = "Voice follow paused. Switch to Steady scroll in Settings if needed."
                        self.stopListening()
                    } else {
                        self.scheduleRestart()
                    }
                }
            }
        }
    }

    private func scheduleRestart() {
        guard isListening else { return }
        restartWorkItem?.cancel()
        let delay = min(1.5, 0.2 + Double(consecutiveErrors) * 0.25)
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.isListening else { return }
            self.beginRecognitionSession()
        }
        restartWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func teardownTask() {
        task?.cancel()
        task = nil
        bufferQueue.sync {
            self.request?.endAudio()
            self.request = nil
        }
    }

    // Matches the last 4 heard words against the upcoming script window, skipping stage cues like [pause].
    func onHeard(_ transcript: String) {
        let heard = transcript
            .split { $0.isWhitespace || $0.isNewline }
            .map { Self.normalize(String($0)) }
            .filter { !$0.isEmpty }
            .suffix(4)
            .map { $0 }

        guard !heard.isEmpty, !words.isEmpty else { return }

        let at = currentWordIndex
        let start = max(0, at - 3)
        let end = min(words.count - 1, at + 28)
        guard start <= end else { return }

        var best = -1
        var bestScore = 0

        for j in start...end {
            if words[j].isCue { continue }
            var k = 0
            var cursor = j
            while k < heard.count, cursor >= 0 {
                if words[cursor].isCue {
                    cursor -= 1
                    continue
                }
                if words[cursor].normalized == heard[heard.count - 1 - k] {
                    k += 1
                    cursor -= 1
                } else {
                    break
                }
            }
            if k == 0 { continue }

            let ahead = j - at
            let lastWord = heard[heard.count - 1]
            let prevWordLen = heard.count >= 2 ? heard[heard.count - 2].count : 0

            let ok = k >= 3
                || (k == 2 && ahead <= 12 && (lastWord.count + prevWordLen) >= 6)
                || (ahead <= 3 && lastWord.count >= 5)

            if ok && (k > bestScore || (k == bestScore && abs(ahead) < abs(best - at))) {
                best = j
                bestScore = k
            }
        }

        if best + 1 > currentWordIndex {
            var next = min(words.count - 1, best + 1)
            while next < words.count - 1 && words[next].isCue {
                next += 1
            }
            currentWordIndex = next
        }
    }

    static func normalize(_ raw: String) -> String {
        let lowered = raw
            .lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .filter { $0.isLetter || $0.isNumber || $0 == "'" }

        if let num = Int(lowered), num >= 0, num < numberWords.count {
            return numberWords[num]
        }
        return lowered
    }

    static func tokenize(_ text: String) -> [ScriptWord] {
        var result: [ScriptWord] = []
        let lines = text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: .newlines)
        var wordID = 0
        var pendingNewline = false
        var pendingParagraph = false
        let cueRegex = try? NSRegularExpression(pattern: #"\[[^\]]+\]|\S+"#)

        for (lineIdx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                if !result.isEmpty {
                    pendingParagraph = true
                    pendingNewline = true
                }
                continue
            }
            if lineIdx > 0 && !result.isEmpty {
                pendingNewline = true
            }

            let nsLine = trimmed as NSString
            let matches = cueRegex?.matches(in: trimmed, range: NSRange(location: 0, length: nsLine.length)) ?? []

            for (tokIdx, match) in matches.enumerated() {
                let s = nsLine.substring(with: match.range)
                let isCue = s.hasPrefix("[") && s.hasSuffix("]")
                let display = isCue ? String(s.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces) : s
                result.append(
                    ScriptWord(
                        id: wordID,
                        raw: display,
                        normalized: isCue ? "" : normalize(s),
                        isCue: isCue,
                        hasLeadingNewline: tokIdx == 0 && pendingNewline,
                        isParagraphBreak: tokIdx == 0 && pendingParagraph
                    )
                )
                wordID += 1
                if tokIdx == 0 {
                    pendingNewline = false
                    pendingParagraph = false
                }
            }
        }

        return result
    }
}
