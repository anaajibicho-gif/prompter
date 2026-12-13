import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct EditorView: View {
    @EnvironmentObject private var store: ScriptStore
    @Environment(\.dismiss) private var dismiss

    let scriptID: UUID
    let onRecord: (ScriptItem) -> Void

    @State private var title: String = ""
    @State private var textBody: String = ""
    @State private var showDeleteConfirm = false
    @State private var showImporter = false
    @State private var toastMessage: String?

    private var wordCount: Int {
        let stripped = textBody.replacingOccurrences(of: #"\[[^\]]+\]"#, with: " ", options: .regularExpression)
        return stripped.split { $0.isWhitespace || $0.isNewline }.count
    }

    private var statsText: String {
        guard wordCount > 0 else { return "" }
        let readTime = wordCount < 70 ? "<1 min" : "~\(max(1, Int(round(Double(wordCount) / 145.0)))) min"
        return "\(wordCount) words · \(readTime)"
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            PrompterTheme.bg.ignoresSafeArea()

            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Button {
                        commit()
                        store.cleanupIfEmpty(scriptID)
                        dismiss()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 18, weight: .semibold))
                            Text("Scripts")
                                .font(.system(size: 17))
                        }
                        .foregroundStyle(PrompterTheme.amber)
                        .frame(height: 44)
                    }

                    Spacer()

                    Button {
                        if let clip = UIPasteboard.general.string, !clip.isEmpty {
                            textBody = textBody.isEmpty ? clip : textBody + "\n\n" + clip
                            commit()
                            showToast("Pasted from clipboard")
                        } else {
                            showToast("Clipboard is empty")
                        }
                    } label: {
                        Image(systemName: "doc.on.clipboard")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(PrompterTheme.text2)
                            .frame(width: 38, height: 38)
                            .background(PrompterTheme.surface2, in: Circle())
                    }
                    .accessibilityLabel("Paste from clipboard")

                    if !textBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        ShareLink(item: textBody, subject: Text(title.isEmpty ? "Script" : title)) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(PrompterTheme.text2)
                                .frame(width: 38, height: 38)
                                .background(PrompterTheme.surface2, in: Circle())
                        }
                        .accessibilityLabel("Share script")
                    }
                }
                .padding(.horizontal, 12)

                TextField("Untitled script", text: $title)
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(PrompterTheme.text)
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 2)
                    .onChange(of: title) { _, _ in commit() }

                Text("Tip: add cues like [pause] or [smile] — voice-follow skips them automatically.")
                    .font(.system(size: 12))
                    .foregroundStyle(PrompterTheme.text3)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 4)

                ZStack(alignment: .topLeading) {
                    if textBody.isEmpty {
                        Text("Paste or type what you want to say…")
                            .font(.system(size: 19))
                            .foregroundStyle(PrompterTheme.text3)
                            .padding(.top, 8)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $textBody)
                        .font(.system(size: 19))
                        .foregroundStyle(PrompterTheme.text)
                        .scrollContentBackground(.hidden)
                        .background(.clear)
                        .onChange(of: textBody) { _, _ in commit() }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 82)
            }

            // Bottom dock
            HStack(spacing: 8) {
                Text(statsText)
                    .font(.system(size: 14).monospacedDigit())
                    .foregroundStyle(PrompterTheme.text2)
                    .lineLimit(1)

                Spacer()

                Button {
                    showImporter = true
                } label: {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(PrompterTheme.text2)
                        .frame(width: 40, height: 40)
                        .background(PrompterTheme.surface2, in: Circle())
                }
                .accessibilityLabel("Import text file")

                Button {
                    showDeleteConfirm = true
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(PrompterTheme.text2)
                        .frame(width: 40, height: 40)
                        .background(PrompterTheme.surface2, in: Circle())
                }
                .accessibilityLabel("Delete script")

                Button {
                    commit()
                    if textBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        showToast("Add some words to your script first")
                        return
                    }
                    if let current = store.scripts.first(where: { $0.id == scriptID }) {
                        onRecord(current)
                    }
                } label: {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(PrompterTheme.red)
                            .frame(width: 10, height: 10)
                        Text("Record")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.black)
                    }
                    .frame(height: 44)
                    .padding(.horizontal, 18)
                    .background(PrompterTheme.text, in: Capsule())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(
                LinearGradient(
                    colors: [PrompterTheme.bg.opacity(0), PrompterTheme.bg.opacity(0.95), PrompterTheme.bg],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea(edges: .bottom)
            )

            if let toastMessage {
                Text(toastMessage)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(PrompterTheme.text)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 86)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            if let item = store.scripts.first(where: { $0.id == scriptID }) {
                title = item.title
                textBody = item.body
            }
        }
        .onDisappear {
            commit()
            store.cleanupIfEmpty(scriptID)
        }
        .alert("Delete this script?", isPresented: $showDeleteConfirm) {
            Button("Delete", role: .destructive) {
                store.delete(scriptID)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.plainText]) { result in
            if case .success(let url) = result {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                if let content = try? String(contentsOf: url, encoding: .utf8) {
                    textBody = content
                    if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        title = url.deletingPathExtension().lastPathComponent
                    }
                    commit()
                    showToast("Imported \(url.lastPathComponent)")
                }
            }
        }
    }

    private func commit() {
        guard var item = store.scripts.first(where: { $0.id == scriptID }) else { return }
        item.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        item.body = textBody
        store.update(item)
    }

    private func showToast(_ msg: String) {
        withAnimation { toastMessage = msg }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            withAnimation { toastMessage = nil }
        }
    }
}
