import Foundation

/// Lane editing for the selected demo. Edits are a draft until Save, like the catalog card.
extension DemoStore {
    var tracksDirty: Bool { trackDraft != tracks || !removedTracks.isEmpty }

    /// `tracks-save` payload: changed fields per lane plus removals.
    var trackChanges: [[String: Any]] {
        let base = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        var changes: [[String: Any]] = []
        for track in trackDraft where !removedTracks.contains(track.id) {
            if let original = base[track.id], let change = track.change(from: original) {
                changes.append(change)
            }
        }
        for id in tracks.map(\.id) where removedTracks.contains(id) {
            changes.append(["id": id, "removed": true])
        }
        return changes
    }

    /// Validation message for the lane draft, or nil when it can be saved.
    var trackValidationError: String? {
        let unnamed = trackDraft.first {
            !removedTracks.contains($0.id) && $0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return unnamed == nil ? nil : "Every track needs a name."
    }

    /// Applies an edit to one lane of `demoID`. Ignored when that demo's lanes are no longer loaded.
    func updateLane(_ id: String, of demoID: String?, _ change: (inout DemoTrack) -> Void) {
        guard demoID == tracksDemoID, let index = trackDraft.firstIndex(where: { $0.id == id }) else { return }
        var track = trackDraft[index]
        change(&track)
        if track != trackDraft[index] { trackDraft[index] = track }
    }

    func toggleRemoved(_ id: String) {
        if removedTracks.contains(id) {
            removedTracks.remove(id)
        } else {
            removedTracks.insert(id)
        }
    }

    func revertTracks() {
        trackDraft = tracks
        removedTracks = []
    }

    /// Loads the lanes of the selected demo. Keeps unsaved lane edits when the lanes did not change.
    func loadTracks(env: DemoEnv) async {
        guard !isNew, let id = selectedID, selected?.files.webAsset == true else {
            clearTracks()
            return
        }
        guard let output = await admin(["tracks", "--demo", id], env: env, quiet: true),
              let response = decodeTracks(output),
              selectedID == id
        else { return }
        let keepDraft = tracksDemoID == id && tracksDirty
            && Set(response.tracks.map(\.id)) == Set(tracks.map(\.id))
        tracks = response.tracks
        tracksDemoID = id
        if !keepDraft { revertTracks() }
    }

    /// `tracks-save` JSON for the edited lanes, or nil when nothing would change.
    var trackPatchJSON: String? {
        let changes = trackChanges
        return changes.isEmpty ? nil : Self.json(["tracks": changes])
    }

    /// Saves lanes of `id`. The result is shown only while that demo is still selected.
    func saveTracks(id: String, json: String, env: DemoEnv) async -> Bool {
        guard let output = await admin(["tracks-save", "--demo", id, "--json", json], env: env, label: "Saving tracks"),
              let response = decodeTracks(output)
        else { return false }
        await reload(env: env, lanes: false)
        guard selectedID == id else { return true }
        tracks = response.tracks
        tracksDemoID = id
        revertTracks()
        notice = response.note ?? "Tracks saved in both project copies and the fill config; Fill keeps these changes."
        return true
    }

    func clearTracks() {
        tracks = []
        trackDraft = []
        removedTracks = []
        tracksDemoID = nil
    }

    private func decodeTracks(_ output: String) -> DemoTracksResponse? {
        do {
            return try JSONDecoder().decode(DemoTracksResponse.self, from: Data(output.utf8))
        } catch {
            self.error = "Unexpected demo-admin output: \(error.localizedDescription)"
            return nil
        }
    }
}
