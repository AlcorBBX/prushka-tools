import Foundation

/// Finds a first workspace when none is saved: the nearest folder above the app
/// (or the sources) that has a launcher registry.
enum RepoRoot {
    static func hasRegistry(_ url: URL) -> Bool {
        WorkspaceProbe.registryCandidates.contains { candidate in
            FileManager.default.fileExists(atPath: url.appendingPathComponent(candidate).path)
        }
    }

    static func detect(hints: [URL] = defaultHints()) -> URL? {
        for hint in hints {
            if let found = walk(from: hint) {
                return found
            }
        }
        return nil
    }

    static func walk(from start: URL) -> URL? {
        var current = start.standardizedFileURL
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: current.path, isDirectory: &isDirectory), !isDirectory.boolValue {
            current.deleteLastPathComponent()
        }

        for _ in 0..<12 {
            if hasRegistry(current) {
                return current
            }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path {
                return nil
            }
            current = parent
        }
        return nil
    }

    static func defaultHints() -> [URL] {
        [
            URL(fileURLWithPath: #filePath),
            Bundle.main.bundleURL,
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        ]
    }
}

/// Locates the launcher's own source tree for Rebuild & Relaunch, independent of
/// the active workspace.
enum LauncherSources {
    static func locate(
        bundleURL: URL = Bundle.main.bundleURL,
        sourceFile: URL = URL(fileURLWithPath: #filePath)
    ) -> URL? {
        var candidates: [URL] = []
        // dist/Prushka L.app → launcher root
        if bundleURL.pathExtension == "app" {
            candidates.append(bundleURL.deletingLastPathComponent().deletingLastPathComponent())
        }
        // Sources/PrushkaDev/Shared/RepoRoot.swift → launcher root
        var dir = sourceFile.deletingLastPathComponent()
        for _ in 0..<4 {
            candidates.append(dir)
            dir.deleteLastPathComponent()
        }
        for candidate in candidates {
            if case .success = Safety.launcherPackageScript(launcherRoot: candidate) {
                return candidate.standardizedFileURL
            }
        }
        return nil
    }
}
