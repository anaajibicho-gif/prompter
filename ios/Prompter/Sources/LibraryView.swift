import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var store: ScriptStore
    @State private var path: [UUID] = []
    @State private var recordingScript: ScriptItem?
    @State private var searchText = ""

    private var filteredScripts: [ScriptItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.sortedScripts }
        return store.sortedScripts.filter {
            $0.title.lowercased().contains(q) || $0.body.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                PrompterTheme.bg.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Spacer()
                            Button {
                                let created = store.createScript()
                                path.append(created.id)
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(PrompterTheme.text)
                                    .frame(width: 40, height: 40)
                                    .background(PrompterTheme.surface2, in: Circle())
                            }
                            .accessibilityLabel("New script")
                        }
                        .padding(.bottom, 6)

                        Text("Scripts")
                            .font(.system(size: 34, weight: .bold))
                            .foregroundStyle(PrompterTheme.text)
                            .padding(.bottom, 4)

                        if !store.scripts.isEmpty {
                            Text("Speak, and your script follows along.")
                                .font(.system(size: 15))
                                .foregroundStyle(PrompterTheme.text2)
                                .padding(.bottom, 16)
                        }

                        if store.scripts.count >= 4 {
                            searchBar
                                .padding(.bottom, 14)
                        }

                        if store.scripts.isEmpty {
                            emptyState
                        } else if filteredScripts.isEmpty {
                            Text("No scripts match “\(searchText)”.")
                                .font(.system(size: 16))
                                .foregroundStyle(PrompterTheme.text2)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 48)
                        } else {
                            scriptList
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 32)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: UUID.self) { scriptID in
                EditorView(scriptID: scriptID) { script in
                    recordingScript = script
                }
            }
            .fullScreenCover(item: $recordingScript) { script in
                RecorderView(script: script)
                    .environmentObject(store)
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(PrompterTheme.text3)
            TextField("Search scripts…", text: $searchText)
                .font(.system(size: 16))
                .foregroundStyle(PrompterTheme.text)
                .autocorrectionDisabled()
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(PrompterTheme.text3)
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(PrompterTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
        )
    }

    private var emptyState: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(PrompterTheme.surface)
                .frame(width: 76, height: 76)
                .overlay {
                    Image(systemName: "text.alignleft")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(PrompterTheme.amber)
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
                )
                .padding(.bottom, 22)

            Text("Your first script")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(PrompterTheme.text)
                .padding(.bottom, 8)

            Text("Paste in what you want to say. When you record, it scrolls right under your camera lens.")
                .font(.system(size: 16))
                .foregroundStyle(PrompterTheme.text2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 290)
                .padding(.bottom, 26)

            HStack(spacing: 10) {
                Button {
                    let created = store.createScript()
                    path.append(created.id)
                } label: {
                    Text("New script")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.black)
                        .frame(height: 44)
                        .padding(.horizontal, 20)
                        .background(PrompterTheme.text, in: Capsule())
                }

                Button {
                    let sample = store.createScript(title: "Sample intro", body: ScriptItem.sampleBody)
                    path.append(sample.id)
                } label: {
                    Text("Try a sample")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(PrompterTheme.text)
                        .frame(height: 44)
                        .padding(.horizontal, 18)
                        .background(PrompterTheme.surface2, in: Capsule())
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 64)
    }

    private var scriptList: some View {
        VStack(spacing: 0) {
            let items = filteredScripts
            ForEach(Array(items.enumerated()), id: \.element.id) { idx, script in
                if idx > 0 {
                    Divider()
                        .background(Color.white.opacity(0.14))
                        .padding(.leading, 18)
                }
                scriptRow(script)
            }
        }
        .background(PrompterTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
        )
    }

    private func scriptRow(_ script: ScriptItem) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(script.displayTitle)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(PrompterTheme.text)
                    .lineLimit(1)

                Text("\(script.wordCount) words · \(script.readTimeLabel) · \(script.updatedAt.formatted(.dateTime.month(.abbreviated).day()))")
                    .font(.system(size: 14).monospacedDigit())
                    .foregroundStyle(PrompterTheme.text2)
                    .lineLimit(1)

                if !script.previewText.isEmpty {
                    Text(script.previewText)
                        .font(.system(size: 14))
                        .foregroundStyle(PrompterTheme.text3)
                        .lineLimit(2)
                        .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                path.append(script.id)
            }

            Button {
                if script.previewText.isEmpty {
                    path.append(script.id)
                } else {
                    recordingScript = script
                }
            } label: {
                ZStack {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.9), lineWidth: 2.5)
                        .frame(width: 44, height: 44)
                    Circle()
                        .fill(PrompterTheme.red)
                        .frame(width: 30, height: 30)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Record \(script.displayTitle)")
        }
        .padding(.vertical, 14)
        .padding(.leading, 18)
        .padding(.trailing, 14)
        .contextMenu {
            Button {
                if !script.previewText.isEmpty { recordingScript = script }
            } label: {
                Label("Record", systemImage: "record.circle")
            }
            Button {
                let copy = store.duplicate(script)
                path.append(copy.id)
            } label: {
                Label("Duplicate", systemImage: "doc.on.doc")
            }
            Button(role: .destructive) {
                store.delete(script.id)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }
}
