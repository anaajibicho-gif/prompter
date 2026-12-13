import Foundation
import SwiftUI

enum VideoShape: String, Codable, CaseIterable {
    case vertical
    case horizontal
}

enum VideoQuality: String, Codable, CaseIterable {
    case p720 = "720"
    case p1080 = "1080"

    var label: String {
        switch self {
        case .p720: return "720p"
        case .p1080: return "1080p"
        }
    }
}

enum ScrollMode: String, Codable, CaseIterable {
    case voice
    case steady

    var label: String {
        switch self {
        case .voice: return "Voice"
        case .steady: return "Steady"
        }
    }
}

struct ScriptItem: Identifiable, Codable, Equatable, Hashable {
    var id: UUID = UUID()
    var title: String = ""
    var body: String = ""
    var updatedAt: Date = Date()

    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled script" : trimmed
    }

    var wordCount: Int {
        let stripped = body.replacingOccurrences(of: #"\[[^\]]+\]"#, with: " ", options: .regularExpression)
        return stripped.split { $0.isWhitespace || $0.isNewline }.count
    }

    var readTimeLabel: String {
        let n = wordCount
        if n < 70 { return "<1 min" }
        let mins = max(1, Int(round(Double(n) / 145.0)))
        return "~\(mins) min"
    }

    var previewText: String {
        body.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static let sampleBody = """
Hey everyone, quick update from today. [smile]

I used to spend way too long doing five or six takes just to get one clean thirty-second clip. [pause]

Now the script sits right under the lens and moves smoothly as I talk, so I can pause between thoughts, reset my framing, and keep every single shot crisp and in sync.
"""
}

struct PrompterSettings: Codable, Equatable {
    var scrollMode: ScrollMode = .voice
    var scrollSpeed: Double = 45
    var fontSize: Double = 34
    var prompterHeightPercent: Double = 40
    var backdropPercent: Double = 45
    var narrowColumn: Bool = true
    var dimSpokenWords: Bool = true
    var showGrid: Bool = false
    var countdownEnabled: Bool = true
    var autoListenOnRecord: Bool = true
    var mirrorText: Bool = false
    var mirrorFrontCamera: Bool = false
    var videoShape: VideoShape = .vertical
    var videoQuality: VideoQuality = .p1080
    var useFrontCamera: Bool = true
    var zoomFactor: Double = 1.0
}

@MainActor
final class ScriptStore: ObservableObject {
    @Published var scripts: [ScriptItem] = [] {
        didSet { persistScripts() }
    }

    @Published var settings: PrompterSettings = PrompterSettings() {
        didSet { persistSettings() }
    }

    private let scriptsKey = "prompter.scripts.v1"
    private let settingsKey = "prompter.settings.v2"

    init() {
        load()
    }

    var sortedScripts: [ScriptItem] {
        scripts.sorted { $0.updatedAt > $1.updatedAt }
    }

    @discardableResult
    func createScript(title: String = "", body: String = "") -> ScriptItem {
        let item = ScriptItem(title: title, body: body, updatedAt: Date())
        scripts.append(item)
        return item
    }

    @discardableResult
    func duplicate(_ item: ScriptItem) -> ScriptItem {
        let copyTitle = item.displayTitle + " (copy)"
        return createScript(title: copyTitle, body: item.body)
    }

    func update(_ item: ScriptItem) {
        if let idx = scripts.firstIndex(where: { $0.id == item.id }) {
            var updated = item
            updated.updatedAt = Date()
            scripts[idx] = updated
        }
    }

    func delete(_ id: UUID) {
        scripts.removeAll { $0.id == id }
    }

    func cleanupIfEmpty(_ id: UUID) {
        guard let item = scripts.first(where: { $0.id == id }) else { return }
        if item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            item.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            delete(id)
        }
    }

    private func load() {
        if let data = UserDefaults.standard.data(forKey: scriptsKey),
           let decoded = try? JSONDecoder().decode([ScriptItem].self, from: data) {
            scripts = decoded
        }
        if let data = UserDefaults.standard.data(forKey: settingsKey),
           let decoded = try? JSONDecoder().decode(PrompterSettings.self, from: data) {
            settings = decoded
        }
    }

    private func persistScripts() {
        if let data = try? JSONEncoder().encode(scripts) {
            UserDefaults.standard.set(data, forKey: scriptsKey)
        }
    }

    private func persistSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: settingsKey)
        }
    }
}

enum PrompterTheme {
    static let bg = Color(red: 0.024, green: 0.024, blue: 0.027)
    static let surface = Color(red: 0.071, green: 0.071, blue: 0.082)
    static let surface2 = Color(red: 0.106, green: 0.106, blue: 0.125)
    static let surface3 = Color(red: 0.153, green: 0.153, blue: 0.180)
    static let text = Color(red: 0.961, green: 0.961, blue: 0.969)
    static let text2 = Color(red: 0.631, green: 0.631, blue: 0.667)
    static let text3 = Color(red: 0.431, green: 0.431, blue: 0.471)
    static let amber = Color(red: 1.0, green: 0.710, blue: 0.278)
    static let amberInk = Color(red: 0.102, green: 0.071, blue: 0.024)
    static let red = Color(red: 1.0, green: 0.271, blue: 0.227)
    static let green = Color(red: 0.196, green: 0.843, blue: 0.294)
}
