import AppKit
import Foundation
import Observation

/// State and actions of the Demos section. Every file change goes through
/// `front/apps/web/scripts/demo-admin.mjs`; tab import runs the existing fill scripts.
@MainActor
@Observable
public final class DemoStore {
    public init() {}

    private(set) var demos: [DemoRecord] = []
    private(set) var loaded = false
    var selectedID: String?
    private(set) var isNew = false
    var draft = DemoDraft()
    private(set) var baseline = DemoDraft()
    var search = ""

    /// Label of the running operation, or nil when idle.
    private(set) var busy: String?
    private(set) var log = ""
    /// Bumped with every `log` change, so the console can refresh without comparing strings.
    private(set) var logRevision = 0
    private(set) var logTitle = ""
    var error: String?
    var notice: String?
    /// Cover chosen for a demo that is not created yet.
    private(set) var pendingCover: URL?
    /// Bumped when a cover is picked for a new demo; saved covers are keyed by `DemoPoster.updatedAt`.
    private(set) var coverRevision = 0
    var confirmingDelete = false
    /// Saved lanes of the selected demo, and the editable copy.
    var tracks: [DemoTrack] = []
    var trackDraft: [DemoTrack] = []
    /// Lanes marked for removal on the next Save.
    var removedTracks: Set<String> = []
    /// Demo the loaded lanes belong to.
    var tracksDemoID: String?

    /// Where the user wants to go while the form has unsaved edits; the view asks what to do with them.
    var pendingTarget: DemoTarget?
    /// Edits a running Save already took, so switching meanwhile needs no question.
    @ObservationIgnored private var saving: DemoFormEdits?

    @ObservationIgnored private var process: ManagedProcess?

    var selected: DemoRecord? {
        guard let selectedID else { return nil }
        return demos.first { $0.id == selectedID }
    }

    var filtered: [DemoRecord] {
        let query = search.trimmed.lowercased()
        guard !query.isEmpty else { return demos }
        return demos.filter {
            $0.id.contains(query) || $0.title.lowercased().contains(query) || $0.artist.lowercased().contains(query)
        }
    }

    var isDirty: Bool { isNew || draft != baseline || tracksDirty }
    var hasEditor: Bool { isNew || selected != nil }

    /// Drops state that belongs to the previous workspace.
    public func reset() {
        process?.terminate()
        process = nil
        demos = []
        loaded = false
        selectedID = nil
        isNew = false
        draft = DemoDraft()
        baseline = DemoDraft()
        busy = nil
        log = ""
        logTitle = ""
        error = nil
        notice = nil
        pendingCover = nil
        confirmingDelete = false
        pendingTarget = nil
        clearTracks()
    }

    // MARK: - Selection

    private var edits: DemoFormEdits {
        DemoFormEdits(draft: draft, lanes: trackDraft, removed: removedTracks)
    }

    /// Opens `target` for the user. Returns false when unsaved edits need an answer first.
    func request(_ target: DemoTarget) -> Bool {
        let current: DemoTarget? = isNew ? .new : selectedID.map(DemoTarget.demo)
        // Choosing the open demo again must not reset its form.
        if target == current { return true }
        if hasUnsavedEdits && saving != edits {
            pendingTarget = target
            return false
        }
        open(target)
        return true
    }

    func open(_ target: DemoTarget) {
        pendingTarget = nil
        switch target {
        case .new: startNew()
        case .demo(let id): select(id)
        }
    }

    /// Saves, then opens `target`. Stays on the current demo, with its edits, when saving fails.
    func saveThenOpen(_ target: DemoTarget, env: DemoEnv) async -> Bool {
        let origin = selectedID
        guard await save(env: env), selectedID == origin, !isNew else { return false }
        let name = selected?.title ?? origin ?? ""
        open(target)
        // Named, because the form already shows another demo.
        notice = String(localized: "Saved \(name).")
        return true
    }

    func select(_ id: String?) {
        isNew = false
        selectedID = id
        pendingCover = nil
        confirmingDelete = false
        error = nil
        notice = nil
        if let record = selected {
            draft = DemoDraft(record: record)
            baseline = draft
        }
        if tracksDemoID != id { clearTracks() } else { revertTracks() }
    }

    func startNew() {
        selectedID = nil
        isNew = true
        draft = DemoDraft.new()
        baseline = draft
        clearTracks()
        pendingCover = nil
        confirmingDelete = false
        error = nil
        notice = nil
    }

    func revert() {
        if isNew {
            startNew()
        } else {
            draft = baseline
            revertTracks()
        }
    }

    /// Fills the slug from the title while the user has not typed one.
    func titleChanged(from old: String) {
        guard isNew else { return }
        if draft.slug.isEmpty || draft.slug == DemoPaths.slug(from: old) {
            draft.slug = DemoPaths.slug(from: draft.title)
        }
    }

    // MARK: - Loading

    /// Refreshes the list and the clean parts of the form. `lanes: false` when the caller sets the lanes itself.
    func reload(env: DemoEnv, lanes: Bool = true) async {
        guard let output = await admin(["list"], env: env, quiet: true) else { return }
        guard let list = decode(DemoListResponse.self, output) else { return }
        if demos != list.demos { demos = list.demos }
        loaded = true
        if let selectedID, let record = selected, !isNew {
            let fresh = DemoDraft(record: record)
            // Keep unsaved edits; refresh the form only when it was clean.
            if draft == baseline { draft = fresh }
            baseline = fresh
            self.selectedID = selectedID
        } else if !isNew, selectedID == nil {
            // The editor appears for the new selection and loads its lanes itself.
            select(demos.first?.id)
            return
        }
        if lanes, !isNew, selectedID != nil { await loadTracks(env: env) }
    }

    // MARK: - Save / create / delete

    @discardableResult
    func save(env: DemoEnv) async -> Bool {
        if let message = draft.validationError(isNew: isNew) {
            error = message
            return false
        }
        if !isNew, let message = trackValidationError {
            error = message
            return false
        }
        error = nil
        if isNew {
            return await create(env: env)
        }
        guard let id = selectedID else { return false }
        saving = edits
        defer { saving = nil }
        // Read both edits up front: the user may select another demo while the first command runs.
        let lanes = trackPatchJSON
        if lanes == nil, tracksDirty { revertTracks() }
        if draft != baseline {
            guard let json = Self.json(draft.patch()),
                  await savePatch(id: id, json: json, env: env, refresh: lanes == nil)
            else { return false }
        }
        guard let lanes else { return true }
        if await saveTracks(id: id, json: lanes, env: env) { return true }
        // The card may be saved already, so show what is on disk; lane edits stay in the form.
        await reload(env: env)
        return false
    }

    /// `refresh: false` when another save follows and reloads the list itself.
    func savePatch(id: String, json: String, env: DemoEnv, refresh: Bool = true) async -> Bool {
        guard await admin(["save", "--demo", id, "--json", json], env: env, label: "Saving") != nil else { return false }
        guard refresh else { return true }
        await reload(env: env)
        guard selectedID == id else { return true }
        notice = "Saved. Title, artist, album and key are in the site files now; tempo and track choices apply on the next fill."
        return true
    }

    private func create(env: DemoEnv) async -> Bool {
        guard let json = Self.json(draft.createPayload()) else { return false }
        return await create(id: draft.slug.trimmed, json: json, cover: pendingCover, importTab: true, env: env)
    }

    func create(id: String, json: String, cover: URL?, importTab: Bool, env: DemoEnv) async -> Bool {
        guard await admin(["create", "--json", json], env: env, label: "Creating") != nil else { return false }
        isNew = false
        selectedID = id
        pendingCover = nil
        await reload(env: env)
        select(id)
        if let cover, !(await applyCover(file: cover, env: env)) {
            return false
        }
        guard importTab else {
            notice = "Created \(id). Run Fill to import lyrics and arrangement from the tab."
            return true
        }
        return await fill(download: true, env: env)
    }

    @discardableResult
    func delete(env: DemoEnv) async -> Bool {
        guard let id = selectedID else { return false }
        confirmingDelete = false
        guard await admin(["delete", "--demo", id, "--confirm"], env: env, label: "Deleting") != nil else { return false }
        if selectedID == id { selectedID = nil }
        await reload(env: env)
        notice = "Deleted \(id) from the catalog, assets, imports and covers."
        return true
    }

    // MARK: - Cover

    func setCover(file: URL, env: DemoEnv) async {
        if isNew {
            pendingCover = file
            coverRevision &+= 1
            return
        }
        await applyCover(file: file, env: env)
    }

    /// Takes an image or an image file from the pasteboard (⌘V, drag and drop).
    func setCover(from pasteboard: NSPasteboard, env: DemoEnv) async {
        guard let file = Self.imageFile(from: pasteboard) else {
            error = "The clipboard has no image. Copy an image or an image file first."
            return
        }
        await setCover(file: file, env: env)
    }

    @discardableResult
    func applyCover(file: URL, env: DemoEnv) async -> Bool {
        guard let id = selectedID else { return false }
        guard let output = await admin(["poster", "--demo", id, "--file", file.path], env: env, label: "Making cover") else {
            return false
        }
        let response = decode(DemoSingleResponse.self, output)
        await reload(env: env)
        notice = response?.warning ?? "Cover saved in 4 sizes."
        return true
    }

    static func imageFile(from pasteboard: NSPasteboard) -> URL? {
        let imageTypes = ["png", "jpg", "jpeg", "webp", "heic", "tif", "tiff", "gif", "bmp"]
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let file = urls.first(where: { imageTypes.contains($0.pathExtension.lowercased()) }) {
            return file
        }
        guard let image = NSImage(pasteboard: pasteboard),
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:])
        else {
            return nil
        }
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("prushka-cover-\(UUID().uuidString).png")
        do {
            try png.write(to: file)
            return file
        } catch {
            return nil
        }
    }

    // MARK: - Tab import

    @discardableResult
    func fetch(force: Bool, env: DemoEnv) async -> Bool {
        guard let songID = Int(draft.songID.trimmed), songID > 0 else {
            error = "Song id must be a positive number."
            return false
        }
        var arguments = ["node", "scripts/fetch-tab-source.mjs", "--song", String(songID)]
        if force { arguments.append("--force") }
        guard await stream(arguments, env: env, title: "Download tab \(songID)") else { return false }
        await reload(env: env)
        notice = "Tab \(songID) is in the local cache."
        return true
    }

    /// Imports arrangement (and lyrics, per lyric timing) from the cached tab, then mirrors the asset.
    @discardableResult
    func fill(download: Bool, env: DemoEnv) async -> Bool {
        guard let id = selectedID else { return false }
        if isDirty {
            error = "Save your changes first: fill reads the saved settings."
            return false
        }
        var arguments = ["node", "scripts/fill-demo.mjs", "--demo", id]
        if download { arguments.append("--fetch") }
        guard await stream(arguments, env: env, title: "Fill \(id)") else { return false }
        guard await mirror(id: id, env: env) else { return false }
        notice = "Filled from the tab. Check it in the editor; once lyrics look right, set lyric timing to Keep current."
        return true
    }

    @discardableResult
    func notesFromLead(env: DemoEnv) async -> Bool {
        guard let id = selectedID else { return false }
        let arguments = ["node", "scripts/rebuild-demo-notes-from-lead.mjs", "--demo", id]
        guard await stream(arguments, env: env, title: "Notes from lead \(id)") else { return false }
        guard await mirror(id: id, env: env) else { return false }
        notice = "Karaoke notes rebuilt from Lead Vocals."
        return true
    }

    @discardableResult
    func syncPackageCopy(env: DemoEnv) async -> Bool {
        guard let id = selectedID else { return false }
        guard await mirror(id: id, env: env) else { return false }
        notice = "Package copy updated."
        return true
    }

    func cancel() {
        process?.terminate()
    }

    private func mirror(id: String, env: DemoEnv) async -> Bool {
        let ok = await admin(["mirror", "--demo", id], env: env, label: "Syncing package copy") != nil
        await reload(env: env)
        return ok
    }

    // MARK: - Process plumbing

    /// Runs `demo-admin.mjs` and returns its stdout JSON on success.
    func admin(_ arguments: [String], env: DemoEnv, label: String? = nil, quiet: Bool = false) async -> String? {
        guard busy == nil || quiet else {
            error = "Wait for \(busy ?? "the current task") to finish."
            return nil
        }
        if let label { busy = label }
        defer { if label != nil { busy = nil } }
        let output = await ProcessRunner.run(
            arguments: ["node", "scripts/demo-admin.mjs"] + arguments,
            cwd: env.webDir,
            extraPath: env.extraPath,
            timeout: .seconds(120)
        )
        if output.code == 0 { return output.stdout }
        error = Self.errorMessage(output)
        return nil
    }

    /// Runs a long script with live output in the log pane. Returns true on success.
    private func stream(_ arguments: [String], env: DemoEnv, title: String) async -> Bool {
        guard busy == nil else {
            error = "Wait for \(busy ?? "the current task") to finish."
            return false
        }
        busy = title
        logTitle = title
        log = ""
        logRevision &+= 1
        error = nil
        notice = nil
        let output = await ProcessRunner.run(
            arguments: arguments,
            cwd: env.webDir,
            extraPath: env.extraPath,
            onChunk: { [weak self] chunk in
                Task { @MainActor in self?.appendLog(chunk) }
            },
            onStart: { [weak self] process in
                Task { @MainActor in self?.process = process }
            }
        )
        process = nil
        busy = nil
        if log.isEmpty { appendLog(output.combined) }
        if output.cancelled {
            error = "Cancelled."
            return false
        }
        if output.code != 0 {
            error = "\(title) failed (exit \(output.code)). See the output below."
            return false
        }
        return true
    }

    private func appendLog(_ chunk: String) {
        log += chunk
        // UTF-8 length is O(1); counting characters on every chunk is not.
        if log.utf8.count > 200_000 { log = String(log.suffix(120_000)) }
        logRevision &+= 1
    }

    private func decode<T: Decodable>(_ type: T.Type, _ text: String) -> T? {
        do {
            return try JSONDecoder().decode(type, from: Data(text.utf8))
        } catch {
            self.error = "Unexpected demo-admin output: \(error.localizedDescription)"
            return nil
        }
    }

    private static func errorMessage(_ output: CommandOutput) -> String {
        if let data = output.stdout.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let message = object["error"] as? String {
            return message
        }
        let text = output.combined
        return text.isEmpty ? "demo-admin exited with code \(output.code)." : String(text.suffix(600))
    }

    static func json(_ object: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

/// What the Demos form can show.
enum DemoTarget: Equatable, Sendable {
    case new
    case demo(String)
}

/// Snapshot of everything the user can edit in the form.
struct DemoFormEdits: Equatable, Sendable {
    var draft: DemoDraft
    var lanes: [DemoTrack]
    var removed: Set<String>
}

/// Where demo commands run for the active workspace.
struct DemoEnv: Sendable {
    var webDir: URL
    var extraPath: String

    init(webDir: URL, extraPath: String) {
        self.webDir = webDir
        self.extraPath = extraPath
    }

    @MainActor
    init?(model: LauncherModel) {
        guard let root = model.validatedRoot else { return nil }
        webDir = root.appendingPathComponent(DemoPaths.webDir, isDirectory: true)
        extraPath = model.loginShellPath
    }
}
