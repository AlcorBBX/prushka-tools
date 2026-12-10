import Foundation

/// Paths of the Prushka demo tooling, relative to the workspace root.
enum DemoPaths {
    static let webDir = "front/apps/web"
    /// The CLI that owns every demo file; its presence enables the Demos section.
    static let script = "front/apps/web/scripts/demo-admin.mjs"

    /// Same rule as `demo-admin.mjs`: lowercase words joined by single dashes.
    static func isSlug(_ value: String) -> Bool {
        value.wholeMatch(of: /[a-z0-9]+(?:-[a-z0-9]+)*/) != nil
    }

    /// Lowercase slug derived from a title, e.g. "Would?" → "would", "What's Up" → "whats-up".
    static func slug(from title: String) -> String {
        let folded = title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased()
        var result = ""
        var dash = false
        for scalar in folded.unicodeScalars {
            // Apostrophes join words, as in the existing `whats-in-the-eye`.
            if scalar == "'" || scalar == "\u{2019}" { continue }
            if CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII {
                result.unicodeScalars.append(scalar)
                dash = false
            } else if !dash && !result.isEmpty {
                result.append("-")
                dash = true
            }
        }
        return result.hasSuffix("-") ? String(result.dropLast()) : result
    }
}

/// Lyric timing modes understood by `fill-demo.mjs`.
enum DemoLyricTiming: String, CaseIterable, Identifiable, Sendable {
    case sourceLyrics = "source-lyrics"
    case keep
    case markers
    case vocalsLinear = "vocals-linear"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sourceLyrics: "From tab lyrics"
        case .keep: "Keep current"
        case .markers: "Tab markers"
        case .vocalsLinear: "Spread over vocals"
        }
    }

    var hint: String {
        switch self {
        case .sourceLyrics: "Fill imports syllable timing and melisma pitches from the tab's vocal track."
        case .keep: "Fill only refreshes the arrangement; lyrics, notes and chords stay as they are."
        case .markers: "Lyrics follow tab section markers. Needs curated sections in the config file."
        case .vocalsLinear: "Lyrics spread over vocal notes. Needs curated sections in the config file."
        }
    }
}

struct DemoIndexes: Codable, Equatable, Sendable {
    var guitar: Int?
    var leadGuitar: Int?
    var bass: Int?
    var drums: Int?
    var vocals: Int?
    var extraGuitars: [Int]?
}

struct DemoMeta: Codable, Equatable, Sendable {
    var title: String?
    var artist: String?
    var album: String?
    var key: String?
    var tempo: Double?
}

struct DemoConfig: Codable, Equatable, Sendable {
    var id: String?
    var songId: Int?
    var lyricTiming: String?
    var keepDraft: Bool?
    var refreshNotes: Bool?
    var refreshChords: Bool?
    var indexes: DemoIndexes?
    var meta: DemoMeta?
}

struct DemoPoster: Codable, Equatable, Sendable {
    var file: String
    var sizes: [Int]
    var updatedAt: Double
}

struct DemoFiles: Codable, Equatable, Sendable {
    var config: Bool
    var webAsset: Bool
    var packageAsset: Bool
    var packageInSync: Bool
    var imported: Bool
}

struct DemoCache: Codable, Equatable, Sendable {
    var songId: Int
}

/// One demo as `demo-admin.mjs list` reports it.
struct DemoRecord: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var artist: String
    var tags: [String]
    var config: DemoConfig?
    var projectMeta: DemoMeta?
    var files: DemoFiles
    var poster: DemoPoster?
    var cache: DemoCache?
    var issues: [String]
}

struct DemoListResponse: Codable, Sendable {
    var demos: [DemoRecord]
}

struct DemoSingleResponse: Codable, Sendable {
    var demo: DemoRecord
    var warning: String?
}
