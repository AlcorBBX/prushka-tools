import SwiftUI

/// Lanes of the selected demo: name, instrument, mute, visibility, volume, pan, removal.
struct DemoTracksSection: View {
    @Environment(DemoStore.self) private var store

    var body: some View {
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
                        let lastID = store.trackDraft.last?.id
                        ForEach(store.trackDraft) { track in
                            DemoTrackRow(
                                track: track,
                                demoID: store.tracksDemoID,
                                removed: store.removedTracks.contains(track.id)
                            )
                            .equatable()
                            if track.id != lastID {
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
///
/// The row holds a copy of its lane and writes edits through the store by id. A binding into the
/// `trackDraft` array would trap when a row outlives its lane, which happens while the editor of the
/// previous demo animates out. Equatable, so moving one slider redraws only its own row.
struct DemoTrackRow: View, Equatable {
    let track: DemoTrack
    /// Demo the lane belongs to: lane ids repeat across demos.
    let demoID: String?
    let removed: Bool
    @Environment(DemoStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    nonisolated static func == (lhs: DemoTrackRow, rhs: DemoTrackRow) -> Bool {
        lhs.track == rhs.track && lhs.demoID == rhs.demoID && lhs.removed == rhs.removed
    }

    private func edit<Value>(_ field: WritableKeyPath<DemoTrack, Value>, to value: Value) {
        store.updateLane(track.id, of: demoID) { $0[keyPath: field] = value }
    }

    private func binding<Value>(_ field: WritableKeyPath<DemoTrack, Value>) -> Binding<Value> {
        Binding(get: { track[keyPath: field] }, set: { edit(field, to: $0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                iconButton(
                    track.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    help: track.muted ? "Unmute" : "Mute",
                    tint: track.muted ? .orange : .secondary
                ) { edit(\.muted, to: !track.muted) }
                iconButton(
                    track.hidden ? "eye.slash" : "eye",
                    help: track.hidden ? "Show lane" : "Hide lane",
                    tint: track.hidden ? .orange : .secondary
                ) { edit(\.hidden, to: !track.hidden) }
                TextField("Track name", text: binding(\.name))
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(LauncherTheme.field(scheme)))
                    .accessibilityLabel("Track name")
                    .frame(minWidth: 100)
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
                        tint: removed ? .accentColor : .secondary
                    ) { store.toggleRemoved(track.id) }
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    volumeSlider.frame(minWidth: 190)
                    panSlider.frame(minWidth: 190, maxWidth: 240)
                }
                VStack(spacing: 6) {
                    volumeSlider
                    panSlider
                }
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

    private var volumeSlider: some View {
        slider(
            "Volume", value: binding(\.volume), range: 0...1,
            format: DemoLevel.volumeText, parse: DemoLevel.parseVolume
        )
        .help("Volume in percent. Type a number, e.g. 75.")
    }

    private var panSlider: some View {
        slider(
            "Pan", value: binding(\.pan), range: -1...1,
            format: DemoLevel.panText, parse: DemoLevel.parsePan
        )
        .help("Type C, L30 or R30 (or -30 / 30).")
    }

    @ViewBuilder
    private var instrumentControl: some View {
        if track.instruments.count > 1 {
            Picker("Instrument", selection: Binding(
                get: { track.instrument ?? "" },
                set: { edit(\.instrument, to: $0) }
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

    private func slider(
        _ title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        format: @escaping (Double) -> String,
        parse: @escaping (String) -> Double?
    ) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)
            Slider(value: value, in: range)
                .controlSize(.small)
                .accessibilityLabel(title)
            DemoLevelField(title: title, value: value, format: format, parse: parse)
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
