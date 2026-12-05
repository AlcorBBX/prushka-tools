import Foundation
import Observation

struct ServiceVariant: Identifiable, Equatable, Sendable {
    let id: String
    let chip: String

    var modeOption: ModeOption {
        ModeOption(id: id, chip: chip)
    }
}

struct ServiceFamily: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let group: String
    let variants: [ServiceVariant]
    let defaultVariantID: String

    func variant(id: String) -> ServiceVariant? {
        variants.first { $0.id == id }
    }
}

struct ServiceGroupInfo: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let families: [ServiceFamily]
}

/// Builds the Services layout from a workspace registry.
///
/// Registry units may set `group`, `family`, and `chip`; otherwise units sharing a
/// `label` become one row, the chip is the id suffix (`web-dev` → `Dev`), and the
/// group is "Services".
enum ServiceCatalog {
    static func build(units: [RegistryUnit]) -> [ServiceGroupInfo] {
        var groupOrder: [String] = []
        var familyOrder: [String: [String]] = [:]
        var familyUnits: [String: [RegistryUnit]] = [:]
        var familyGroup: [String: String] = [:]

        for unit in units {
            let group = nonEmpty(unit.group) ?? "Services"
            let familyKey = nonEmpty(unit.family) ?? slug(unit.label)
            if !groupOrder.contains(group) {
                groupOrder.append(group)
            }
            if familyUnits[familyKey] == nil {
                familyOrder[group, default: []].append(familyKey)
                familyGroup[familyKey] = group
            }
            familyUnits[familyKey, default: []].append(unit)
        }

        return groupOrder.map { group in
            let families = (familyOrder[group] ?? []).compactMap { key -> ServiceFamily? in
                guard let members = familyUnits[key], let first = members.first else { return nil }
                let variants = members.map { ServiceVariant(id: $0.id, chip: chip(for: $0)) }
                let preferred = variants.first { $0.chip == "Dev" } ?? variants[0]
                return ServiceFamily(
                    id: key,
                    title: first.label,
                    group: familyGroup[key] ?? group,
                    variants: variants,
                    defaultVariantID: preferred.id
                )
            }
            return ServiceGroupInfo(id: slug(group), title: group, families: families)
        }
        .filter { !$0.families.isEmpty }
    }

    static func chip(for unit: RegistryUnit) -> String {
        if let chip = nonEmpty(unit.chip) {
            return chip
        }
        guard let dash = unit.id.lastIndex(of: "-") else { return "Run" }
        let suffix = unit.id[unit.id.index(after: dash)...]
        return suffix.isEmpty ? "Run" : suffix.prefix(1).uppercased() + suffix.dropFirst()
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        return value
    }

    static func slug(_ value: String) -> String {
        let lowered = value.lowercased()
        let mapped = lowered.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : "-" }
        return String(mapped).split(separator: "-").joined(separator: "-")
    }
}

@MainActor
@Observable
final class ServiceLogState: ConsoleTextSource {
    var lastLine = ""
    var logRevision = 0
    var hasContent = false

    @ObservationIgnored
    private var storage = ""

    var consoleText: String { storage }

    func applyFileTail(_ text: String) {
        let capped: String
        if text.count > 48_000 {
            let trimmed = String(text.suffix(36_000))
            if let newline = trimmed.firstIndex(of: "\n") {
                capped = "…\n" + String(trimmed[trimmed.index(after: newline)...])
            } else {
                capped = "…\n" + trimmed
            }
        } else {
            capped = text
        }

        guard capped != storage else { return }
        storage = capped
        hasContent = !capped.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if let last = capped.split(whereSeparator: \.isNewline).last.map(String.init) {
            let line = last.trimmingCharacters(in: .whitespacesAndNewlines)
            lastLine = line.isEmpty ? "" : String(line.suffix(200))
        } else {
            lastLine = ""
        }
        logRevision &+= 1
    }

    func clear() {
        guard !storage.isEmpty || hasContent || !lastLine.isEmpty else { return }
        storage = ""
        lastLine = ""
        hasContent = false
        logRevision &+= 1
    }
}
