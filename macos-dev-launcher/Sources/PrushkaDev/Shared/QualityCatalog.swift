import Foundation

enum QualityOutcome: String, Sendable, Equatable {
    case idle
    case running
    case succeeded
    case failed
    case cancelled
}

struct QualityVariant: Identifiable, Sendable, Equatable {
    let id: String
    let chip: String
    let summary: String
    let cwd: String
    let command: [String]
}

struct QualityJob: Identifiable, Sendable, Equatable {
    let id: String
    let group: String
    let title: String
    let summary: String
    let chip: String
    let cwd: String
    let command: [String]
}

struct QualityFamily: Identifiable, Sendable, Equatable {
    let id: String
    let group: String
    let title: String
    let variants: [QualityVariant]

    var defaultVariantID: String { variants[0].id }

    func variant(id: String) -> QualityVariant? {
        variants.first { $0.id == id } ?? variants.first
    }

    func job(variantID: String) -> QualityJob? {
        guard let variant = variant(id: variantID) else { return nil }
        return QualityJob(
            id: variant.id,
            group: group,
            title: title,
            summary: variant.summary,
            chip: variant.chip,
            cwd: variant.cwd,
            command: variant.command
        )
    }
}

struct QualityGroupInfo: Identifiable, Sendable, Equatable {
    let id: String
    let title: String
    let families: [QualityFamily]
}

/// Builds the Checks layout for a workspace: from registry `jobs` when present,
/// otherwise from manifests found at the workspace root.
enum QualityCatalog {
    // MARK: Registry

    static func fromRegistry(_ jobs: [RegistryJob]) -> [QualityGroupInfo] {
        var builder = Builder()
        for job in jobs {
            let familyKey = nonEmpty(job.family) ?? job.id
            let title = nonEmpty(job.title)
                ?? (nonEmpty(job.family) != nil ? job.family!.capitalized : job.label)
            builder.add(
                group: nonEmpty(job.group) ?? "Checks",
                family: familyKey,
                title: title,
                variant: QualityVariant(
                    id: job.id,
                    chip: nonEmpty(job.chip) ?? "Run",
                    summary: nonEmpty(job.summary) ?? job.command.joined(separator: " "),
                    cwd: job.cwd,
                    command: job.command
                )
            )
        }
        return builder.groups
    }

    // MARK: Detection

    /// Conventional checks inferred from files at `root` (no registry needed).
    static func detect(root: URL) -> (groups: [QualityGroupInfo], stacks: [String]) {
        var builder = Builder()
        var stacks: [String] = []
        let fm = FileManager.default
        func has(_ relative: String) -> Bool {
            fm.fileExists(atPath: root.appendingPathComponent(relative).path)
        }

        if has("Package.swift") {
            stacks.append("Swift")
            builder.add(group: "Swift", family: "swift-build", title: "Build", variant: QualityVariant(
                id: "swift-build", chip: "Debug", summary: "swift build", cwd: ".", command: ["swift", "build"]
            ))
            builder.add(group: "Swift", family: "swift-build", title: "Build", variant: QualityVariant(
                id: "swift-build-release", chip: "Release", summary: "swift build -c release", cwd: ".",
                command: ["swift", "build", "-c", "release"]
            ))
            builder.add(group: "Swift", family: "swift-test", title: "Tests", variant: QualityVariant(
                id: "swift-test", chip: "Run", summary: "swift test", cwd: ".", command: ["swift", "test"]
            ))
        } else if let project = xcodeContainer(in: root) {
            stacks.append("Xcode")
            let flag = project.hasSuffix(".xcworkspace") ? "-workspace" : "-project"
            builder.add(group: "Xcode", family: "xcode-build", title: "Build", variant: QualityVariant(
                id: "xcode-build", chip: "Run", summary: "xcodebuild build (\(project))", cwd: ".",
                command: ["xcodebuild", flag, project, "build", "-quiet"]
            ))
        }

        if let scripts = packageScripts(root: root) {
            let manager = packageManager(root: root)
            stacks.append("Node (\(manager))")
            func script(_ names: [String]) -> String? { names.first { scripts.contains($0) } }
            func add(_ group: String, _ family: String, _ title: String, _ chip: String, _ name: String?) {
                guard let name else { return }
                builder.add(group: group, family: "node-\(family)", title: title, variant: QualityVariant(
                    id: "node-\(ServiceCatalog.slug(name))",
                    chip: chip,
                    summary: "\(manager) run \(name)",
                    cwd: ".",
                    command: [manager, "run", name]
                ))
            }
            add("Lint", "lint", "Lint", "Check", script(["lint"]))
            add("Lint", "lint", "Lint", "Fix", script(["lint:fix", "lint-fix"]))
            add("Format", "format", "Format", "Check", script(["fmt:check", "format:check", "prettier:check"]))
            add("Format", "format", "Format", "Fix", script(["fmt", "format", "prettier"]))
            add("Verify", "typecheck", "Typecheck", "Check", script(["typecheck", "type-check", "tsc", "check-types"]))
            add("Verify", "test", "Tests", "Run", script(["test"]))
            add("Verify", "test", "Tests", "Coverage", script(["test:coverage", "coverage"]))
            add("Verify", "build", "Build", "Run", script(["build"]))
        }

        if has("go.mod") {
            stacks.append("Go")
            builder.add(group: "Go", family: "go-build", title: "Build", variant: QualityVariant(
                id: "go-build", chip: "Run", summary: "go build ./...", cwd: ".", command: ["go", "build", "./..."]
            ))
            builder.add(group: "Go", family: "go-test", title: "Tests", variant: QualityVariant(
                id: "go-test", chip: "Run", summary: "go test ./...", cwd: ".", command: ["go", "test", "./..."]
            ))
            builder.add(group: "Go", family: "go-vet", title: "Vet", variant: QualityVariant(
                id: "go-vet", chip: "Check", summary: "go vet ./...", cwd: ".", command: ["go", "vet", "./..."]
            ))
        }

        if has("Cargo.toml") {
            stacks.append("Rust")
            builder.add(group: "Rust", family: "cargo-build", title: "Build", variant: QualityVariant(
                id: "cargo-build", chip: "Run", summary: "cargo build", cwd: ".", command: ["cargo", "build"]
            ))
            builder.add(group: "Rust", family: "cargo-test", title: "Tests", variant: QualityVariant(
                id: "cargo-test", chip: "Run", summary: "cargo test", cwd: ".", command: ["cargo", "test"]
            ))
            builder.add(group: "Rust", family: "cargo-clippy", title: "Clippy", variant: QualityVariant(
                id: "cargo-clippy", chip: "Check", summary: "cargo clippy", cwd: ".", command: ["cargo", "clippy"]
            ))
        }

        let targets = makeTargets(root: root)
        if !targets.isEmpty {
            stacks.append("Make")
            for target in ["lint", "check", "test", "build"] where targets.contains(target) {
                builder.add(group: "Make", family: "make-\(target)", title: "make \(target)", variant: QualityVariant(
                    id: "make-\(target)", chip: "Run", summary: "make \(target)", cwd: ".", command: ["make", target]
                ))
            }
        }

        if has(".husky/pre-commit") {
            builder.add(group: "Git hooks", family: "hooks", title: "Hooks", variant: QualityVariant(
                id: "pre-commit", chip: "Commit", summary: "Run .husky/pre-commit", cwd: ".",
                command: ["/bin/sh", ".husky/pre-commit"]
            ))
        }
        if has(".husky/pre-push") {
            builder.add(group: "Git hooks", family: "hooks", title: "Hooks", variant: QualityVariant(
                id: "pre-push", chip: "Push", summary: "Run .husky/pre-push", cwd: ".",
                command: ["/bin/sh", ".husky/pre-push"]
            ))
        }

        return (builder.groups, stacks)
    }

    static func packageScripts(root: URL) -> Set<String>? {
        let url = root.appendingPathComponent("package.json")
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return nil
        }
        let scripts = object["scripts"] as? [String: Any] ?? [:]
        return Set(scripts.keys)
    }

    static func packageManager(root: URL) -> String {
        let fm = FileManager.default
        func has(_ name: String) -> Bool { fm.fileExists(atPath: root.appendingPathComponent(name).path) }
        if has("pnpm-lock.yaml") || has("pnpm-workspace.yaml") { return "pnpm" }
        if has("bun.lockb") || has("bun.lock") { return "bun" }
        if has("yarn.lock") { return "yarn" }
        return "npm"
    }

    static func xcodeContainer(in root: URL) -> String? {
        let entries = ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).sorted()
        return entries.first { $0.hasSuffix(".xcworkspace") } ?? entries.first { $0.hasSuffix(".xcodeproj") }
    }

    static func makeTargets(root: URL) -> Set<String> {
        let url = root.appendingPathComponent("Makefile")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var targets = Set<String>()
        for line in text.split(whereSeparator: \.isNewline) {
            guard let colon = line.firstIndex(of: ":"), line.first?.isLetter == true else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces)
            if !name.isEmpty, !name.contains(" "), !name.contains("=") {
                targets.insert(name)
            }
        }
        return targets
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        return value
    }

    /// Keeps first-seen order of groups and families.
    private struct Builder {
        private var groupOrder: [String] = []
        private var familyOrder: [String: [String]] = [:]
        private var families: [String: (group: String, title: String, variants: [QualityVariant])] = [:]
        private var seenIDs = Set<String>()

        mutating func add(group: String, family: String, title: String, variant: QualityVariant) {
            guard !variant.command.isEmpty, seenIDs.insert(variant.id).inserted else { return }
            if !groupOrder.contains(group) {
                groupOrder.append(group)
            }
            if families[family] == nil {
                familyOrder[group, default: []].append(family)
                families[family] = (group, title, [])
            }
            families[family]?.variants.append(variant)
        }

        var groups: [QualityGroupInfo] {
            groupOrder.compactMap { group in
                let list = (familyOrder[group] ?? []).compactMap { key -> QualityFamily? in
                    guard let entry = families[key], !entry.variants.isEmpty else { return nil }
                    return QualityFamily(id: key, group: entry.group, title: entry.title, variants: entry.variants)
                }
                return list.isEmpty ? nil : QualityGroupInfo(id: ServiceCatalog.slug(group), title: group, families: list)
            }
        }
    }
}

@MainActor
@Observable
final class QualityRunState: ConsoleTextSource {
    var outcome: QualityOutcome = .idle
    var lastLine = ""
    var exitCode: Int32?
    /// Bumped on each append so AppKit console can refresh without SwiftUI diffing the log string.
    var logRevision = 0

    @ObservationIgnored
    private var storage = ""

    @ObservationIgnored
    var process: ManagedProcess?

    var isRunning: Bool { outcome == .running }

    /// Raw console buffer; not observed — read from `NSViewRepresentable.updateNSView`.
    var consoleText: String { storage }

    func append(_ chunk: String) {
        guard !chunk.isEmpty else { return }
        storage += chunk
        // Keep a modest tail — UI only needs recent output, and huge strings freeze layout.
        if storage.count > 48_000 {
            let trimmed = String(storage.suffix(36_000))
            if let newline = trimmed.firstIndex(of: "\n") {
                storage = "…\n" + String(trimmed[trimmed.index(after: newline)...])
            } else {
                storage = "…\n" + trimmed
            }
        }
        if let last = chunk.split(whereSeparator: \.isNewline).last.map(String.init) {
            let trimmed = last.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                lastLine = String(trimmed.suffix(200))
            }
        }
        logRevision &+= 1
    }

    func resetForRun() {
        outcome = .running
        storage = ""
        lastLine = "Starting…"
        exitCode = nil
        logRevision &+= 1
    }
}
