import AVKit
import SwiftUI

struct ReviewView: View {
    let videoURL: URL
    let duration: TimeInterval
    let shots: Int
    let onRetake: () -> Void
    let onSave: () async throws -> Void

    @State private var player: AVPlayer?
    @State private var isSaving = false
    @State private var savedSuccess = false
    @State private var errorMessage: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    Text(headerText)
                        .font(.system(size: 15, weight: .semibold).monospacedDigit())
                        .foregroundStyle(PrompterTheme.text2)
                    Spacer()
                }
                .overlay(alignment: .trailing) {
                    ShareLink(item: videoURL) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(PrompterTheme.surface2, in: Circle())
                    }
                    .padding(.trailing, 16)
                }
                .padding(.top, 12)
                .padding(.bottom, 8)

                if let player {
                    VideoPlayer(player: player)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Spacer()
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(PrompterTheme.red)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                }

                HStack(spacing: 12) {
                    Button {
                        player?.pause()
                        onRetake()
                    } label: {
                        Text("Retake")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(PrompterTheme.surface2, in: Capsule())
                    }

                    Button {
                        saveVideo()
                    } label: {
                        HStack(spacing: 8) {
                            if isSaving {
                                ProgressView().tint(.black)
                            } else if savedSuccess {
                                Image(systemName: "checkmark")
                            }
                            Text(savedSuccess ? "Saved to Photos" : "Save to Photos")
                        }
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(savedSuccess ? PrompterTheme.green : .white, in: Capsule())
                    }
                    .disabled(isSaving || savedSuccess)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
        }
        .onAppear {
            let p = AVPlayer(url: videoURL)
            player = p
            p.play()
        }
        .onDisappear {
            player?.pause()
        }
    }

    private var headerText: String {
        let total = max(0, Int(duration))
        let formatted = "\(total / 60):\(String(format: "%02d", total % 60))"
        return shots > 1 ? "\(formatted) · \(shots) shots stitched" : formatted
    }

    private func saveVideo() {
        isSaving = true
        errorMessage = nil
        Task {
            do {
                try await onSave()
                await MainActor.run {
                    isSaving = false
                    savedSuccess = true
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                }
            } catch {
                await MainActor.run {
                    isSaving = false
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}
