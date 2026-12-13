import SwiftUI

struct SettingsSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var settings: PrompterSettings

    let minZoom: Double
    let maxZoom: Double
    let cameraInfo: String
    let isRecording: Bool

    var body: some View {
        NavigationStack {
            List {
                Section("Teleprompter") {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Scroll mode")
                            Text("Voice follows your words; Steady scrolls at a set pace.")
                                .font(.caption)
                                .foregroundStyle(PrompterTheme.text2)
                        }
                        Spacer()
                        Picker("Scroll mode", selection: $settings.scrollMode) {
                            ForEach(ScrollMode.allCases, id: \.self) { m in
                                Text(m.label).tag(m)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 150)
                    }

                    if settings.scrollMode == .steady {
                        sliderRow(
                            title: "Scroll speed",
                            valueText: "\(Int(settings.scrollSpeed)) pt/s",
                            value: $settings.scrollSpeed,
                            range: 15...120,
                            step: 5
                        )
                    }

                    sliderRow(
                        title: "Text size",
                        valueText: "\(Int(settings.fontSize))",
                        value: $settings.fontSize,
                        range: 22...64,
                        step: 1
                    )
                    sliderRow(
                        title: "Prompter height",
                        valueText: "\(Int(settings.prompterHeightPercent))%",
                        value: $settings.prompterHeightPercent,
                        range: 25...80,
                        step: 1
                    )
                    sliderRow(
                        title: "Backdrop",
                        valueText: "\(Int(settings.backdropPercent))%",
                        value: $settings.backdropPercent,
                        range: 0...90,
                        step: 5
                    )

                    Toggle(isOn: $settings.narrowColumn) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Lens-lock narrow column")
                            Text("Centers lines under the camera so your eyes barely move.")
                                .font(.caption)
                                .foregroundStyle(PrompterTheme.text2)
                        }
                    }

                    Toggle(isOn: $settings.dimSpokenWords) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Dim spoken words")
                            Text("Gently fades lines you've read so your place is instant to find.")
                                .font(.caption)
                                .foregroundStyle(PrompterTheme.text2)
                        }
                    }
                }

                Section("Recording & Camera") {
                    Toggle(isOn: $settings.autoListenOnRecord) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Start scrolling when I hit record")
                            Text("Tap any line in the prompter to jump.")
                                .font(.caption)
                                .foregroundStyle(PrompterTheme.text2)
                        }
                    }

                    Toggle(isOn: $settings.countdownEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("3-second countdown")
                            Text("First shot only — resuming after a pause starts right away.")
                                .font(.caption)
                                .foregroundStyle(PrompterTheme.text2)
                        }
                    }

                    Toggle(isOn: $settings.showGrid) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Framing grid")
                            Text("Rule-of-thirds overlay to line up your eye-line.")
                                .font(.caption)
                                .foregroundStyle(PrompterTheme.text2)
                        }
                    }

                    if maxZoom > minZoom + 0.1 {
                        sliderRow(
                            title: "Camera zoom",
                            valueText: String(format: "%.1f×", settings.zoomFactor),
                            value: $settings.zoomFactor,
                            range: minZoom...maxZoom,
                            step: 0.05
                        )
                    }

                    Toggle(isOn: $settings.mirrorText) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Mirror text")
                            Text("For a teleprompter glass rig.")
                                .font(.caption)
                                .foregroundStyle(PrompterTheme.text2)
                        }
                    }

                    Toggle(isOn: $settings.mirrorFrontCamera) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Mirror front camera")
                            Text("Flips preview and saved video like a mirror.")
                                .font(.caption)
                                .foregroundStyle(PrompterTheme.text2)
                        }
                    }

                    HStack {
                        Text("Video shape")
                        Spacer()
                        Picker("Video shape", selection: $settings.videoShape) {
                            Text("Horizontal").tag(VideoShape.horizontal)
                            Text("Vertical").tag(VideoShape.vertical)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 190)
                        .disabled(isRecording)
                    }

                    HStack {
                        Text("Video quality")
                        Spacer()
                        Picker("Video quality", selection: $settings.videoQuality) {
                            ForEach(VideoQuality.allCases, id: \.self) { q in
                                Text(q.label).tag(q)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 150)
                        .disabled(isRecording)
                    }

                    HStack {
                        Text("Camera")
                        Spacer()
                        Text(cameraInfo)
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(PrompterTheme.text2)
                    }
                }
            }
            .navigationTitle("Studio Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .preferredColorScheme(.dark)
        .tint(PrompterTheme.amber)
    }

    private func sliderRow(
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                Text(valueText)
                    .foregroundStyle(PrompterTheme.text2)
                    .monospacedDigit()
            }
            Slider(value: value, in: range, step: step)
                .tint(PrompterTheme.amber)
        }
        .padding(.vertical, 4)
    }
}
