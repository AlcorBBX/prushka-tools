import Foundation

/// Editable form state for one demo. Text fields stay strings so partial input never breaks
/// the form; `patch()` and `createPayload()` turn them into the `demo-admin.mjs` JSON contract.
struct DemoDraft: Equatable, Sendable {
    var slug = ""
    var title = ""
    var artist = ""
    var tags: [String] = []
    var songID = ""
    var lyricTiming: DemoLyricTiming = .sourceLyrics
    var keepDraft = false
    var album = ""
    var key = ""
    var tempo = ""
    var guitar = ""
    var leadGuitar = ""
    var bass = ""
    var drums = ""
    var vocals = ""
    var extraGuitars = ""

    static func new() -> DemoDraft {
        DemoDraft()
    }

    init() {}

    init(record: DemoRecord) {
        let config = record.config
        let meta = config?.meta ?? record.projectMeta
        slug = record.id
        title = record.title
        artist = record.artist
        tags = record.tags
        songID = config?.songId.map(String.init) ?? ""
        lyricTiming = config?.lyricTiming.flatMap(DemoLyricTiming.init(rawValue:)) ?? .keep
        keepDraft = config?.keepDraft ?? false
        album = meta?.album ?? ""
        key = meta?.key ?? ""
        tempo = meta?.tempo.map(Self.format) ?? ""
        let indexes = config?.indexes
        guitar = indexes?.guitar.map(String.init) ?? ""
        leadGuitar = indexes?.leadGuitar.map(String.init) ?? ""
        bass = indexes?.bass.map(String.init) ?? ""
        drums = indexes?.drums.map(String.init) ?? ""
        vocals = indexes?.vocals.map(String.init) ?? ""
        extraGuitars = indexes?.extraGuitars?.map(String.init).joined(separator: ", ") ?? ""
    }

    /// First problem that blocks saving, phrased for the form.
    func validationError(isNew: Bool) -> String? {
        if isNew && !DemoPaths.isSlug(slug) { return "Slug must be lowercase words joined by dashes, e.g. man-in-the-box." }
        if title.trimmed.isEmpty { return "Title is required." }
        if isNew && artist.trimmed.isEmpty { return "Artist is required." }
        guard let id = Int(songID.trimmed), id > 0 else { return "Song id must be a positive number from the tab catalog." }
        _ = id
        if !tempo.trimmed.isEmpty, (Double(tempo.trimmed) ?? 0) <= 0 { return "Tempo must be a positive number." }
        for (name, value) in [("Rhythm", guitar), ("Lead", leadGuitar), ("Bass", bass), ("Drums", drums), ("Vocals", vocals)]
        where !value.trimmed.isEmpty && Int(value.trimmed) == nil {
            return "\(name) track must be a track number."
        }
        if extraIndexes == nil { return "Extra guitars must be track numbers separated by commas." }
        return nil
    }

    /// `save` patch for an existing demo.
    func patch() -> [String: Any] {
        var meta: [String: Any] = ["album": album.trimmed, "key": key.trimmed]
        if let tempo = Double(tempo.trimmed) { meta["tempo"] = tempo }
        var config: [String: Any] = [
            "songId": Int(songID.trimmed) ?? 0,
            "lyricTiming": lyricTiming.rawValue,
            "keepDraft": keepDraft,
            "meta": meta,
        ]
        config["indexes"] = indexesJSON ?? NSNull()
        return [
            "catalog": ["title": title.trimmed, "artist": artist.trimmed, "tags": tags],
            "config": config,
        ]
    }

    /// `create` payload for a new demo.
    func createPayload() -> [String: Any] {
        var payload: [String: Any] = [
            "id": slug.trimmed,
            "songId": Int(songID.trimmed) ?? 0,
            "title": title.trimmed,
            "artist": artist.trimmed,
            "tags": tags,
            "album": album.trimmed,
            "key": key.trimmed,
        ]
        if let tempo = Double(tempo.trimmed) { payload["tempo"] = tempo }
        if let indexesJSON { payload["indexes"] = indexesJSON }
        return payload
    }

    private var extraIndexes: [Int]? {
        let parts = extraGuitars.split(separator: ",").map { String($0).trimmed }.filter { !$0.isEmpty }
        let numbers = parts.compactMap(Int.init)
        return numbers.count == parts.count ? numbers : nil
    }

    private var indexesJSON: [String: Any]? {
        var result: [String: Any] = [:]
        for (name, value) in [("guitar", guitar), ("leadGuitar", leadGuitar), ("bass", bass), ("drums", drums), ("vocals", vocals)] {
            if let number = Int(value.trimmed) { result[name] = number }
        }
        if let extras = extraIndexes, !extras.isEmpty { result["extraGuitars"] = extras }
        return result.isEmpty ? nil : result
    }

    private static func format(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(value)
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
