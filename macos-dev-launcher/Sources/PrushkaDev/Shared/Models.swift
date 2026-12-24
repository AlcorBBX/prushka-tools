import Foundation

struct StatusDocument: Decodable, Sendable, Equatable {
    let root: String
    let registry: String?
    let checkedAt: String
    let units: [UnitStatus]
}

struct UnitStatus: Decodable, Identifiable, Sendable, Equatable {
    let id: String
    let label: String
    let kind: String
    let state: String
    let source: String
    let pid: Int?
    let pids: [Int]
    let health: String
    let url: String?
    let logFile: String?

    var isRunning: Bool { state == "running" }

    var showsExternalBadge: Bool {
        isRunning && (source == "external" || source == "mixed")
    }
}

struct RegistryFile: Decodable, Sendable, Equatable {
    let version: Int
    /// Optional display name for the workspace.
    let name: String?
    let units: [RegistryUnit]
    let jobs: [RegistryJob]
    let tools: [RegistryTool]
    /// Arguments for `up.sh` behind "Start default" (e.g. `["dev", "all"]`). Hidden when absent.
    let defaultUp: [String]?
    /// Caption under the Services session buttons.
    let defaultUpSummary: String?

    init(
        version: Int,
        name: String? = nil,
        units: [RegistryUnit],
        jobs: [RegistryJob] = [],
        tools: [RegistryTool],
        defaultUp: [String]? = nil,
        defaultUpSummary: String? = nil
    ) {
        self.version = version
        self.name = name
        self.units = units
        self.jobs = jobs
        self.tools = tools
        self.defaultUp = defaultUp
        self.defaultUpSummary = defaultUpSummary
    }

    enum CodingKeys: String, CodingKey {
        case version, name, units, jobs, tools, defaultUp, defaultUpSummary
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        name = try container.decodeIfPresent(String.self, forKey: .name)
        units = try container.decodeIfPresent([RegistryUnit].self, forKey: .units) ?? []
        jobs = try container.decodeIfPresent([RegistryJob].self, forKey: .jobs) ?? []
        tools = try container.decodeIfPresent([RegistryTool].self, forKey: .tools) ?? []
        defaultUp = try container.decodeIfPresent([String].self, forKey: .defaultUp)
        defaultUpSummary = try container.decodeIfPresent(String.self, forKey: .defaultUpSummary)
    }
}

struct RegistryUnit: Decodable, Identifiable, Sendable, Equatable {
    let id: String
    let label: String
    let kind: String
    let cwd: String?
    let port: Int?
    let openUrl: String?
    let healthUrl: String?
    /// Services section heading (default "Services").
    let group: String?
    /// Units with the same family share one row with a mode picker (default: same label).
    let family: String?
    /// Mode chip (default: id suffix, `web-dev` → `Dev`).
    let chip: String?

    init(
        id: String,
        label: String,
        kind: String = "service",
        cwd: String? = nil,
        port: Int? = nil,
        openUrl: String? = nil,
        healthUrl: String? = nil,
        group: String? = nil,
        family: String? = nil,
        chip: String? = nil
    ) {
        self.id = id
        self.label = label
        self.kind = kind
        self.cwd = cwd
        self.port = port
        self.openUrl = openUrl
        self.healthUrl = healthUrl
        self.group = group
        self.family = family
        self.chip = chip
    }

    enum CodingKeys: String, CodingKey {
        case id, label, kind, cwd, port, openUrl, healthUrl, group, family, chip
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        label = try container.decodeIfPresent(String.self, forKey: .label) ?? id
        kind = try container.decodeIfPresent(String.self, forKey: .kind) ?? "service"
        cwd = try container.decodeIfPresent(String.self, forKey: .cwd)
        port = try container.decodeIfPresent(Int.self, forKey: .port)
        openUrl = try container.decodeIfPresent(String.self, forKey: .openUrl)
        healthUrl = try container.decodeIfPresent(String.self, forKey: .healthUrl)
        group = try container.decodeIfPresent(String.self, forKey: .group)
        family = try container.decodeIfPresent(String.self, forKey: .family)
        chip = try container.decodeIfPresent(String.self, forKey: .chip)
    }
}

/// A one-shot check from the registry (lint, tests, hooks…).
struct RegistryJob: Decodable, Identifiable, Sendable, Equatable {
    let id: String
    let label: String
    let cwd: String
    let command: [String]
    let group: String?
    let family: String?
    let title: String?
    let chip: String?
    let summary: String?

    enum CodingKeys: String, CodingKey {
        case id, label, cwd, command, group, family, title, chip, summary
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        label = try container.decodeIfPresent(String.self, forKey: .label) ?? id
        cwd = try container.decodeIfPresent(String.self, forKey: .cwd) ?? "."
        command = try container.decode([String].self, forKey: .command)
        group = try container.decodeIfPresent(String.self, forKey: .group)
        family = try container.decodeIfPresent(String.self, forKey: .family)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        chip = try container.decodeIfPresent(String.self, forKey: .chip)
        summary = try container.decodeIfPresent(String.self, forKey: .summary)
    }
}

struct RegistryTool: Decodable, Identifiable, Sendable, Equatable {
    let id: String
    let label: String
    let cwd: String
    let command: [String]
    let args: [ToolArg]
    /// Short tab title in Tools (default: label).
    let short: String?

    var shortTitle: String { short ?? label }

    enum CodingKeys: String, CodingKey {
        case id, label, cwd, command, args
        case short = "shortTitle"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        label = try container.decodeIfPresent(String.self, forKey: .label) ?? id
        cwd = try container.decodeIfPresent(String.self, forKey: .cwd) ?? "."
        command = try container.decode([String].self, forKey: .command)
        args = try container.decodeIfPresent([ToolArg].self, forKey: .args) ?? []
        short = try container.decodeIfPresent(String.self, forKey: .short)
    }
}

struct ToolArg: Decodable, Identifiable, Sendable, Equatable {
    let name: String
    let flag: String
    let type: String
    let required: Bool
    let defaultBool: Bool?
    let defaultString: String?

    var id: String { name }

    enum CodingKeys: String, CodingKey {
        case name
        case flag
        case type
        case required
        case defaultValue = "default"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        flag = try container.decode(String.self, forKey: .flag)
        type = try container.decode(String.self, forKey: .type)
        required = try container.decodeIfPresent(Bool.self, forKey: .required) ?? false

        guard container.contains(.defaultValue) else {
            defaultBool = nil
            defaultString = nil
            return
        }

        if let value = try? container.decode(Bool.self, forKey: .defaultValue) {
            defaultBool = value
            defaultString = nil
            return
        }
        if let value = try? container.decode(Int.self, forKey: .defaultValue) {
            defaultBool = nil
            defaultString = String(value)
            return
        }
        if let value = try? container.decode(String.self, forKey: .defaultValue) {
            defaultBool = nil
            defaultString = value
            return
        }
        defaultBool = nil
        defaultString = nil
    }
}

enum AppSection: String, CaseIterable, Identifiable, Sendable {
    case services
    case checks
    case git
    case tools
    case demos
    case content
    case logs
    case audioQa
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .services: "Services"
        case .checks: "Checks"
        case .git: "Git"
        case .tools: "Tools"
        case .demos: "Demos"
        case .content: "Content"
        case .logs: "Logs"
        case .audioQa: "Audio QA"
        case .settings: "Settings"
        }
    }

    var subtitle: String {
        switch self {
        case .services: "Start, stop, and watch local apps"
        case .checks: "Lint, format, tests, and git hook scenarios"
        case .git: "Stage files, draft a commit message, embedded lazygit"
        case .tools: "Tab source and demo scripts"
        case .demos: "Bundled demo songs: catalog card, cover, tab import"
        case .content: "Release calendar for YouTube, TikTok, and Instagram"
        case .logs: "Output from units started here"
        case .audioQa: "Deterministic karaoke pitch scenarios"
        case .settings: "Workspaces, commit agent, and updates"
        }
    }

    var symbol: String {
        switch self {
        case .services: "square.stack.3d.up.fill"
        case .checks: "checkmark.seal.fill"
        case .git: "arrow.triangle.branch"
        case .tools: "wrench.and.screwdriver.fill"
        case .demos: "music.note.list"
        case .content: "calendar"
        case .logs: "text.alignleft"
        case .audioQa: "waveform"
        case .settings: "gearshape.fill"
        }
    }
}
