import SwiftUI

/// Form for a one-source synthetic scenario. Shows only the fields the chosen kind uses.
struct AudioQaBuilder: View {
    @Environment(LauncherModel.self) private var model
    @Environment(AudioQaStore.self) private var store

    private var tint: Color { LauncherTheme.tint(.audioQa) }

    var body: some View {
        @Bindable var store = store
        VStack(alignment: .leading, spacing: 16) {
            section("Scenario") {
                row("Id") {
                    TextField("custom-sine", text: $store.draftID)
                        .font(.system(size: 13, design: .monospaced))
                }
                row("Title") { TextField("Custom sine", text: $store.draftTitle) }
                row("Suite") {
                    Picker("Suite", selection: $store.draftSuite) {
                        ForEach(AudioQaCatalog.sections) { section in
                            Section(section.title) {
                                ForEach(AudioQaCatalog.suites(in: section.id)) { suite in
                                    Text(suite.title).tag(suite.id)
                                }
                            }
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                row("Seed") { number($store.draftSeed, width: 80) }
            }

            section("Source") {
                row("Kind") {
                    Picker("Kind", selection: $store.draftKind) {
                        Text("Sine").tag("sine")
                        Text("Vocal").tag("vocal")
                        Text("Noise").tag("noise")
                        Text("Accompaniment").tag("accompaniment")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                if store.draftKind == "sine" {
                    row("Role", hint: "Instrument tones must not count as the singer") {
                        Picker("Role", selection: $store.draftRole) {
                            Text("Vocal").tag("vocal")
                            Text("Instrument").tag("instrument")
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                }
                if store.draftKind == "vocal" {
                    row("Vowel") {
                        Picker("Vowel", selection: $store.draftFormant) {
                            Text("ah").tag("ah")
                            Text("ee").tag("ee")
                            Text("oo").tag("oo")
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                }
                if store.draftKind != "noise" {
                    row("Frequency", unit: "Hz", hint: noteName) { number($store.draftFrequency) }
                }
                row("Gain", unit: "0–1") { number($store.draftGain) }
                if store.draftKind == "sine" || store.draftKind == "vocal" {
                    row("Detune", unit: "cents", hint: "Within ±15¢ counts as a hit") { number($store.draftCents) }
                    row("Vibrato", unit: "cents") { number($store.draftVibrato) }
                }
                if store.draftKind == "noise" {
                    row("Color") {
                        Picker("Color", selection: $store.draftNoise) {
                            Text("White").tag("white")
                            Text("Pink").tag("pink")
                            Text("Brown").tag("brown")
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                    row("SNR", unit: "dB") { number($store.draftSnr) }
                }
            }

            section("Render") {
                row("Duration", unit: "s") { number($store.draftDuration) }
                row("Sample rate") {
                    Picker("Sample rate", selection: $store.draftRate) {
                        Text("44.1 kHz").tag("44100")
                        Text("48 kHz").tag("48000")
                        Text("22.05 kHz").tag("22050")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }

            HStack(spacing: 10) {
                PillButton(title: "Preview", symbol: "speaker.wave.2.fill", kind: .filled(tint)) {
                    Task {
                        await store.preview(root: root, extraPath: model.loginShellPath)
                    }
                }
                .disabled(store.running)
                PillButton(title: "Save scenario", symbol: "square.and.arrow.down") {
                    store.saveDraft(root: root)
                }
                .disabled(store.running)
                Spacer(minLength: 0)
                Text("Saved to .audio-qa/scenarios/\(store.draftID).json")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .agentTarget("audio-builder")
    }

    private var root: URL {
        URL(fileURLWithPath: model.repoRoot)
    }

    /// Nearest equal-tempered note for the typed frequency.
    private var noteName: String? {
        guard let hz = Double(store.draftFrequency), hz > 0 else { return nil }
        let midi = Int((69 + 12 * log2(hz / 440)).rounded())
        let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
        return "≈ \(names[((midi % 12) + 12) % 12])\(midi / 12 - 1)"
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        let rows = content()
        return VStack(alignment: .leading, spacing: 8) {
            SectionLabel(title)
            GroupedCard {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                    rows
                }
                .padding(14)
            }
        }
    }

    private func row<Control: View>(
        _ title: String,
        unit: String? = nil,
        hint: String? = nil,
        @ViewBuilder control: () -> Control
    ) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.trailing)
                .frame(minWidth: 84, alignment: .trailing)
            HStack(spacing: 8) {
                control()
                    .textFieldStyle(.roundedBorder)
                if let unit {
                    Text(unit)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let hint {
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func number(_ text: Binding<String>, width: CGFloat = 96) -> some View {
        TextField("", text: text)
            .font(.system(size: 13, design: .monospaced))
            .multilineTextAlignment(.trailing)
            .frame(width: width)
    }
}
