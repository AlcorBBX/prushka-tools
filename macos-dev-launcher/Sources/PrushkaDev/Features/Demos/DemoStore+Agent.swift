import Foundation

/// Agent API entry points. They drive the same store as the UI, so the user sees the demo
/// the agent works on, and they refuse to run over unsaved edits in the Demos form.
extension DemoStore {
    /// True when the form holds edits the user has not saved (a cover picked for a new demo counts).
    var hasUnsavedEdits: Bool {
        if isNew { return draft != DemoDraft.new() || pendingCover != nil }
        return selected != nil && (draft != baseline || tracksDirty)
    }

    /// Why an agent command must wait, or nil when it can run.
    var agentBlocker: String? {
        if let busy { return "Demos is busy: \(busy)." }
        if hasUnsavedEdits { return "The Demos form has unsaved edits. Ask the user to save or revert them first." }
        return nil
    }

    /// Raw `demo-admin.mjs list` JSON.
    func agentList(env: DemoEnv) async -> String? {
        error = nil
        let output = await admin(["list"], env: env, quiet: true)
        if output != nil { await reload(env: env) }
        return output
    }

    /// Raw `demo-admin.mjs get` JSON for one demo.
    func agentGet(id: String, env: DemoEnv) async -> String? {
        error = nil
        return await admin(["get", "--demo", id], env: env, quiet: true)
    }

    /// Loads the list if needed and selects `id` in the UI. Returns an error message on failure.
    func agentSelect(id: String, env: DemoEnv) async -> String? {
        if !loaded || !demos.contains(where: { $0.id == id }) {
            await reload(env: env)
        }
        guard demos.contains(where: { $0.id == id }) else { return "Unknown demo: \(id)" }
        select(id)
        return nil
    }

    func agentSave(id: String, json: String, env: DemoEnv) async -> Bool {
        if let message = await agentSelect(id: id, env: env) {
            error = message
            return false
        }
        return await savePatch(id: id, json: json, env: env)
    }

    func agentCreate(id: String, json: String, importTab: Bool, env: DemoEnv) async -> Bool {
        if !loaded { await reload(env: env) }
        return await create(id: id, json: json, cover: nil, importTab: importTab, env: env)
    }

    func agentCover(id: String, file: URL, env: DemoEnv) async -> Bool {
        if let message = await agentSelect(id: id, env: env) {
            error = message
            return false
        }
        return await applyCover(file: file, env: env)
    }

    /// Selects the demo, then runs one of the tab import steps or delete.
    func agentRun(id: String, env: DemoEnv, _ action: (DemoStore) async -> Bool) async -> Bool {
        if let message = await agentSelect(id: id, env: env) {
            error = message
            return false
        }
        return await action(self)
    }
}
