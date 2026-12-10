import SwiftUI

/// Lanes of the selected demo: name, instrument, mute, visibility, volume, pan, removal.
struct DemoTracksSection: View {
    @Environment(DemoStore.self) private var store

    var body: some View {
        @Bindable var store = store
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                SectionLabel("Tracks")
                Spacer(minLength: 0)
                if store.tracksDirty {
                    Button("Revert tracks") { store.revertTracks() }
                        .buttonStyle(.borderless)
                        .font(.caption)
                }
            }
            GroupedCard {
                VStack(alignment: .leading, spacing: 0) {
                    if store.trackDraft.isEmpty {
                        Text(store.selected?.files.webAsset == false ? "No project file yet. Run Fill first." : "Loading tracks…")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(14)
                    } else {
                        ForEach($store.trackDraft) { $track in
                            DemoTrackRow(
                                track: $track,
                                removed: store.removedTracks.contains(track.id),
                                onRemove: { store.toggleRemoved(track.id) }
                            )
                            if track.id != store.trackDraft.last?.id {
                                Divider().padding(.leading, 14)
                            }
                        }
                    }
                }
            }
            Text("Changes are saved into both project copies and the fill config, so Fill keeps them. Volume and mute are the demo's starting mix.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .agentTarget("demo-tracks")
    }
}

/// One lane row. Removed lanes stay listed (dimmed) until Save, with Undo.
struct DemoTrackRow: View {
    @Binding var track: DemoTrack
    let removed: Bool
    let onRemove: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                iconButton(
                    track.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    help: track.muted ? "Unmute" : "Mute",
                    tint: track.muted ? .orange : .secondary
                ) { track.muted.toggle() }
                iconButton(
                    track.hidden ? "eye.slash" : "eye",
                    help: track.hidden ? "Show lane" : "Hide lane",
                    tint: track.hidden ? .orange : .secondary
                ) { track.hidden.toggle() }
                TextField("Track name", text: $track.name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(LauncherTheme.field(scheme)))
                    .accessibilityLabel("Track name")
                    .frame(minWidth: 160)
                    .layoutPriority(1)
                Text(track.kindLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
                Spacer(minLength: 0)
                instrumentControl
                if track.removable {
                    iconButton(
                        removed ? "arrow.uturn.backward" : "trash",
                        help: removed ? "Keep this track" : "Remove track on Save",
                        tint: removed ? .accentColor : .secondary,
                        action: onRemove
                    )
                }
            }
            HStack(spacing: 14) {
                slider(
                    "Volume", value: $track.volume, range: 0...1,
                    label: "\(Int((track.volume * 100).rounded()))%"
                )
                slider("Pan", value: $track.pan, range: -1...1, label: panLabel)
                    .frame(maxWidth: 220)
                    .onTapGesture(count: 2) { track.pan = 0 }
            }
            .disabled(removed)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .opacity(removed ? 0.45 : 1)
        .overlay(alignment: .center) {
            if removed {
                Text("Removed on Save")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(.background))
            }
        }
    }

    @ViewBuilder
    private var instrumentControl: some View {
        if track.instruments.count > 1 {
            Picker("Instrument", selection: Binding(
                get: { track.instrument ?? "" },
                set: { track.instrument = $0 }
            )) {
                ForEach(track.instruments) { Text($0.label).tag($0.id) }
            }
            .labelsHidden()
            .fixedSize()
            .disabled(removed)
            .help("Instrument")
        } else if let label = track.instrumentLabel, label != track.kindLabel {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var panLabel: String {
        let percent = Int((abs(track.pan) * 100).rounded())
        if percent == 0 { return "C" }
        return track.pan < 0 ? "L\(percent)" : "R\(percent)"
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, label: String) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)
            Slider(value: value, in: range)
                .controlSize(.small)
                .accessibilityLabel(title)
            Text(label)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .trailing)
        }
    }

    private func iconButton(_ symbol: String, help: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}
