import Foundation

/// Instrument or kit a lane can switch to (`demo-admin.mjs tracks`).
struct DemoInstrument: Codable, Equatable, Hashable, Sendable, Identifiable {
    var id: String
    var label: String
}

/// One lane of a demo project: mixer state plus the arrangement instrument.
struct DemoTrack: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var kind: String
    var name: String
    var muted: Bool
    var hidden: Bool
    var volume: Double
    var pan: Double
    var arrangementKind: String?
    var instrument: String?
    var instruments: [DemoInstrument]
    var blocks: Int
    var removable: Bool

    /// Short label of the lane kind for the row.
    var kindLabel: String {
        switch kind {
        case "instrumental": "Guitar"
        case "midi": "MIDI"
        case "fx": "FX"
        case "backing-vocals": "Backing vocals"
        default: kind.prefix(1).uppercased() + kind.dropFirst()
        }
    }

    var instrumentLabel: String? {
        guard let instrument else { return nil }
        return instruments.first { $0.id == instrument }?.label ?? instrument
    }

    /// Fields the user changed compared with `base`, in `tracks-save` form. Nil when unchanged.
    func change(from base: DemoTrack) -> [String: Any]? {
        var fields: [String: Any] = [:]
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name != base.name { fields["name"] = name }
        if muted != base.muted { fields["muted"] = muted }
        if hidden != base.hidden { fields["hidden"] = hidden }
        if abs(volume - base.volume) > 0.0005 { fields["volume"] = (volume * 1000).rounded() / 1000 }
        if abs(pan - base.pan) > 0.0005 { fields["pan"] = (pan * 1000).rounded() / 1000 }
        if let instrument, instrument != base.instrument { fields["instrument"] = instrument }
        guard !fields.isEmpty else { return nil }
        fields["id"] = id
        return fields
    }
}

struct DemoTracksResponse: Codable, Sendable {
    var demo: String
    var tracks: [DemoTrack]
    var note: String?
}

/// Text form of lane levels for the editable fields next to the sliders.
enum DemoLevel {
    /// Volume 0…1 as a whole percent, e.g. "75%".
    static func volumeText(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }

    /// Parses "75", "75%" or "75.5" into 0…1. Nil when not a number.
    static func parseVolume(_ text: String) -> Double? {
        let cleaned = text
            .replacingOccurrences(of: "%", with: "")
            .replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: .whitespaces)
        guard let percent = Double(cleaned), percent.isFinite else { return nil }
        return min(100, max(0, percent)) / 100
    }

    /// Pan −1…1 as "C", "L30" or "R30".
    static func panText(_ value: Double) -> String {
        let percent = Int((abs(value) * 100).rounded())
        if percent == 0 { return "C" }
        return value < 0 ? "L\(percent)" : "R\(percent)"
    }

    /// Parses "C", "L30", "R30", "-30" or "30" (percent, negative is left) into −1…1.
    static func parsePan(_ text: String) -> Double? {
        let cleaned = text.uppercased()
            .replacingOccurrences(of: "%", with: "")
            .replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: .whitespaces)
        if cleaned == "C" || cleaned == "0" { return 0 }
        var sign = 1.0
        var number = Substring(cleaned)
        if number.hasPrefix("L") {
            sign = -1
            number = number.dropFirst()
        } else if number.hasPrefix("R") {
            number = number.dropFirst()
        }
        guard let percent = Double(number.trimmingCharacters(in: .whitespaces)), percent.isFinite else { return nil }
        return min(1, max(-1, sign * percent / 100))
    }
}
