import Foundation

enum CommitMessageGenerator {
    static let maxDiffChars = 48_000
    static let maxStatusChars = 8_000
    static let maxLogChars = 4_000

    static func generate(
        workspaceName: String = "",
        repo: NestedGitRepo,
        root: URL,
        agent: CommitAgentConfig,
        extraPath: String?,
        statusText: String,
        cachedDiff: String,
        shortLog: String,
        stagedPaths: [String] = []
    ) async -> Result<String, Safety.Failure> {
        guard !cachedDiff.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .failure(.agentFailed("Nothing is staged. Stage files first."))
        }
        let cwd: URL
        switch Safety.gitRepoURL(repo: repo, root: root) {
        case .failure(let error):
            return .failure(error)
        case .success(let url):
            cwd = url
        }

        let executable: String
        switch agent.resolveExecutable(extraPath: extraPath) {
        case .failure(let error):
            return .failure(error)
        case .success(let path):
            executable = path
        }

        let prompt = buildPrompt(
            repoLabel: repo.label,
            workspaceName: workspaceName,
            statusText: truncate(statusText, max: maxStatusChars),
            cachedDiff: truncate(cachedDiff, max: maxDiffChars),
            shortLog: truncate(shortLog, max: maxLogChars)
        )

        let arguments = agent.provider.arguments(executable: executable, model: agent.model, prompt: prompt)

        let output = await ProcessRunner.run(
            arguments: arguments,
            cwd: cwd,
            extraPath: extraPath,
            timeout: .seconds(180)
        )

        if output.cancelled {
            return .failure(.agentFailed("Cancelled."))
        }
        if output.code != 0 {
            let detail = output.combined.isEmpty ? "exit \(output.code)" : output.combined
            return .failure(.agentFailed(Self.clip(detail)))
        }

        let message = sanitizeMessage(output.stdout)
        guard !message.isEmpty else {
            return .failure(.agentFailed("\(agent.provider.label) returned an empty message."))
        }
        return .success(CommitFormat.normalize(message, stagedPaths: stagedPaths))
    }

    static func buildPrompt(
        repoLabel: String,
        workspaceName: String = "",
        statusText: String,
        cachedDiff: String,
        shortLog: String
    ) -> String {
        """
        You are writing a git commit message for the repo "\(repoLabel)"\(workspaceName.isEmpty || workspaceName == repoLabel ? "" : " in the \"\(workspaceName)\" workspace").

        STRICT FORMAT (git flow / Conventional Commits), exactly:

        type(scope): Title

        Description

        Rules:
        - type is one of: \(CommitFormat.types.joined(separator: ", ")).
        - scope is REQUIRED, in parentheses, no spaces: the dominant module, type, feature, or folder from the staged paths (e.g. ProcessRunner, GitView, registry). Never the repo name "\(repoLabel)".
        - Title: imperative mood, max 72 characters, no trailing period.
        - Exactly one blank line after the header.
        - Description is REQUIRED: 1–3 short sentences on what changed and why, or "- " bullets when there are several notable changes.
        - Example:
          feat(GitView): Move the commit editor above the status list

          Keep the draft visible while the file list grows.

        Output ONLY the commit message. No markdown fences, quotes, preamble, or commentary.

        Recent commits:
        \(shortLog.isEmpty ? "(none)" : shortLog)

        Status:
        \(statusText.isEmpty ? "(empty)" : statusText)

        Staged diff:
        \(cachedDiff.isEmpty ? "(no staged diff)" : cachedDiff)
        """
    }

    static func sanitizeMessage(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            var body = Array(lines.dropFirst())
            if let last = body.last, last.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("```") {
                body.removeLast()
            }
            text = body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if text.hasPrefix("\"") && text.hasSuffix("\"") && text.count >= 2 {
            text = String(text.dropFirst().dropLast())
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func truncate(_ text: String, max: Int) -> String {
        guard text.count > max else { return text }
        return String(text.prefix(max)) + "\n…(truncated)"
    }

    private static func clip(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= 800 { return trimmed }
        return String(trimmed.prefix(800)) + "…"
    }
}



/// Forces agent output into `type(scope): Title` + blank line + description.
enum CommitFormat {
    static let types = ["feat", "fix", "refactor", "perf", "docs", "style", "test", "build", "ci", "chore", "revert"]

    private static let header = try! NSRegularExpression(
        pattern: #"^\s*[*`"']*\s*([A-Za-z]+)\s*(?:\(([^)]*)\))?\s*(!)?\s*:\s*(.+?)\s*$"#
    )

    struct Parsed: Equatable {
        var type: String
        var scope: String?
        var breaking: Bool
        var title: String
    }

    static func parseHeader(_ line: String) -> Parsed? {
        let range = NSRange(line.startIndex..., in: line)
        guard let match = header.firstMatch(in: line, range: range) else { return nil }
        func group(_ index: Int) -> String? {
            guard let r = Range(match.range(at: index), in: line) else { return nil }
            return String(line[r])
        }
        guard let rawType = group(1)?.lowercased(), types.contains(rawType), let title = group(4) else { return nil }
        let scope = group(2)?.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "-")
        return Parsed(type: rawType, scope: scope?.isEmpty == true ? nil : scope, breaking: group(3) != nil, title: title)
    }

    static func normalize(_ raw: String, stagedPaths: [String]) -> String {
        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)

        var parsed: Parsed?
        var bodyLines: [String] = []
        if let index = lines.firstIndex(where: { parseHeader($0) != nil }) {
            parsed = parseHeader(lines[index])
            bodyLines = Array(lines[(index + 1)...])
        } else {
            let firstText = lines.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "Update files"
            parsed = Parsed(type: "chore", scope: nil, breaking: false, title: firstText)
            bodyLines = Array(lines.drop { $0 != firstText }.dropFirst())
        }
        guard var head = parsed else { return raw }

        if head.scope == nil {
            head.scope = inferScope(stagedPaths)
        }
        var title = head.title.trimmingCharacters(in: .whitespaces)
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: "`*\"'"))
        while title.hasSuffix(".") { title.removeLast() }
        if title.count > 100 { title = String(title.prefix(100)) }

        let body = bodyLines
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .drop { $0.isEmpty }
            .joined(separator: "\n")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let description = body.isEmpty ? fallbackDescription(stagedPaths) : body

        let scopePart = head.scope.map { "(\($0))" } ?? ""
        return "\(head.type)\(scopePart)\(head.breaking ? "!" : ""): \(title)\n\n\(description)"
    }

    /// Most common file stem / folder among staged paths.
    static func inferScope(_ paths: [String]) -> String? {
        guard !paths.isEmpty else { return nil }
        if paths.count == 1 {
            let url = URL(fileURLWithPath: paths[0])
            let stem = url.deletingPathExtension().lastPathComponent
            return stem.isEmpty ? nil : stem
        }
        var counts: [String: Int] = [:]
        for path in paths {
            let parts = path.split(separator: "/").map(String.init)
            let key = parts.count > 1 ? parts[parts.count - 2] : URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            counts[key, default: 0] += 1
        }
        return counts.max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }?.key
    }

    static func fallbackDescription(_ paths: [String]) -> String {
        guard !paths.isEmpty else { return "Update staged files." }
        let names = paths.prefix(5).map { URL(fileURLWithPath: $0).lastPathComponent }
        let more = paths.count > 5 ? " and \(paths.count - 5) more" : ""
        return "Update \(names.joined(separator: ", "))\(more)."
    }
}
