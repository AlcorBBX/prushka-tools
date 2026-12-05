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
        shortLog: String
    ) async -> Result<String, Safety.Failure> {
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
        return .success(message)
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

        Required format — Conventional Commits WITH a scope in parentheses:
          type(scope): Subject line in sentence case or imperative mood

        Then a blank line, then a short body as "-" bullets when there is more than one notable change.

        Scope rules:
        - ALWAYS include a scope when staged paths imply a module, type, feature, or folder (e.g. ProcessRunner, GitView, Safety, package-app).
        - Prefer the primary Swift type / file stem / feature name from the staged diff, not the repo name "\(repoLabel)".
        - If several areas change, pick the dominant one; do not omit the scope.
        - Example header: feat(ProcessRunner): Enhance PATH handling for GUI applications

        Match the tone of recent commits in the log (header + bullets when that style appears).
        Output ONLY the commit message text. No markdown fences, no quotes, no explanation, no trailing commentary.
        If there are no staged changes, say so in one short sentence.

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

