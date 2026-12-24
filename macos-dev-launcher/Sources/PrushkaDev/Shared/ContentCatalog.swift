import Foundation

struct ContentCopy: Equatable, Sendable {
    var title = ""
    var description = ""
    var tags: [String] = []
    var caption = ""
}

/// One promo project under `front/promo/series/<series>/<name>/`.
struct ContentVideo: Identifiable, Equatable, Sendable {
    var series: String
    var name: String
    var seriesTitle: String
    var title: String
    /// Publishing copy: language, then platform.
    var copy: [String: [ContentPlatform: ContentCopy]] = [:]
    /// Newest rendered file per language.
    var videos: [String: URL] = [:]
    var covers: [String: URL] = [:]
    /// False for plan entries whose folder is gone.
    var exists = true

    var id: String { "\(series)/\(name)" }
    var cover: URL? { covers["en"] ?? covers.sorted { $0.key < $1.key }.first?.value }
    /// English first: finals are made in English.
    var languages: [String] {
        Set(copy.keys).union(videos.keys).sorted { ($0 == "en" ? 0 : 1, $0) < ($1 == "en" ? 0 : 1, $1) }
    }
    var isReady: Bool { !videos.isEmpty && !copy.isEmpty }

    static func missing(id: String) -> ContentVideo {
        let parts = id.split(separator: "/", maxSplits: 1).map(String.init)
        let name = parts.last ?? id
        return ContentVideo(
            series: parts.count > 1 ? parts[0] : "", name: name, seriesTitle: parts.first ?? "",
            title: name, exists: false
        )
    }
}

enum ContentCatalog {
    static let marker = "front/promo/series"

    private struct SeriesFile: Decodable { var title: String? }
    private struct PublishFile: Decodable {
        struct Fields: Decodable {
            var title: String?
            var description: String?
            var tags: [String]?
            var caption: String?
        }
        var copy: [String: [String: Fields]]?
    }

    static func scan(root: URL) -> [ContentVideo] {
        let base = root.appendingPathComponent(marker).resolvingSymlinksInPath()
        return folders(in: base).flatMap { seriesDir -> [ContentVideo] in
            let series = seriesDir.lastPathComponent
            let info = decode(SeriesFile.self, seriesDir.appendingPathComponent("series.json"))
            return folders(in: seriesDir).compactMap {
                video(at: $0, series: series, seriesTitle: info?.title ?? series)
            }
        }
    }

    private static func video(at dir: URL, series: String, seriesTitle: String) -> ContentVideo? {
        let fm = FileManager.default
        let name = dir.lastPathComponent
        let publish = dir.appendingPathComponent("publish.json")
        let output = dir.appendingPathComponent("output")
        let files = (try? fm.contentsOfDirectory(at: output, includingPropertiesForKeys: nil)) ?? []
        let videos = newest(files, name: name, kind: "[a-z]+", ext: "mp4")
        // `shared/` folders hold code, not a video.
        guard fm.fileExists(atPath: publish.path)
            || fm.fileExists(atPath: dir.appendingPathComponent("project.json").path)
            || !videos.isEmpty
        else { return nil }

        var copy: [String: [ContentPlatform: ContentCopy]] = [:]
        for (lang, platforms) in decode(PublishFile.self, publish)?.copy ?? [:] {
            for (key, fields) in platforms {
                guard let platform = ContentPlatform(rawValue: key) else { continue }
                copy[lang, default: [:]][platform] = ContentCopy(
                    title: fields.title ?? "", description: fields.description ?? "",
                    tags: fields.tags ?? [], caption: fields.caption ?? ""
                )
            }
        }
        let titles = [copy["en"]] + copy.sorted { $0.key < $1.key }.map { Optional($0.value) }
        let title = titles.compactMap { $0?[.youtube]?.title }.first { !$0.isEmpty }
        return ContentVideo(
            series: series, name: name, seriesTitle: seriesTitle,
            title: title ?? name.replacingOccurrences(of: "-", with: " ").capitalizedFirst,
            copy: copy, videos: videos,
            covers: newest(files, name: name, kind: "cover", ext: "png")
        )
    }

    /// Highest `<name>_<kind>_<lang>_vNN.<ext>` for each language.
    static func newest(_ files: [URL], name: String, kind: String, ext: String) -> [String: URL] {
        let pattern = "^\(NSRegularExpression.escapedPattern(for: name))_\(kind)_([a-z]{2})_v([0-9]+)\\.\(ext)$"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [:] }
        var best: [String: (version: Int, url: URL)] = [:]
        for url in files {
            let file = url.lastPathComponent
            guard let match = regex.firstMatch(in: file, range: NSRange(file.startIndex..., in: file)),
                  let lang = Range(match.range(at: 1), in: file),
                  let digits = Range(match.range(at: 2), in: file),
                  let version = Int(file[digits])
            else { continue }
            let key = String(file[lang])
            if version > best[key]?.version ?? -1 { best[key] = (version, url) }
        }
        return best.mapValues(\.url)
    }

    private static func folders(in url: URL) -> [URL] {
        let found = try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles
        )
        return (found ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ url: URL) -> T? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
