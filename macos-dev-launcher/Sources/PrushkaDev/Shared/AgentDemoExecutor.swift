import Foundation

/// Runs `/v1/demos` commands through `DemoStore`, so they show up in the Demos section.
@MainActor
enum AgentDemoExecutor {
    static func run(_ command: AgentCommand, model: LauncherModel, demos: DemoStore) async -> AgentHTTPResponse {
        guard let env = DemoEnv(model: model) else {
            return AgentHTTPResponse.json(400, .object(["error": .string("Checkout is not available.")]))
        }
        switch command {
        case .demos:
            guard let output = await demos.agentList(env: env) else { return failure(demos, status: 500) }
            return AgentHTTPResponse(status: 200, body: Data(output.utf8))
        case .demo(let id):
            guard let output = await demos.agentGet(id: id, env: env) else { return failure(demos, status: 404) }
            if demos.loaded, demos.demos.contains(where: { $0.id == id }), demos.agentBlocker == nil {
                demos.select(id)
            }
            return AgentHTTPResponse(status: 200, body: Data(output.utf8))
        case .createDemo(let id, let json, let importTab):
            let ok = await demos.agentCreate(id: id, json: json, importTab: importTab, env: env)
            return await result(ok, id: id, demos: demos, env: env, log: importTab)
        case .saveDemo(let id, let json):
            let ok = await demos.agentSave(id: id, json: json, env: env)
            return await result(ok, id: id, demos: demos, env: env)
        case .demoCover(let id, let file):
            guard FileManager.default.isReadableFile(atPath: file) else {
                return AgentHTTPResponse.json(400, .object(["error": .string("Cover file does not exist or is not readable.")]))
            }
            let ok = await demos.agentCover(id: id, file: URL(fileURLWithPath: file), env: env)
            return await result(ok, id: id, demos: demos, env: env)
        case .demoFetch(let id, let force):
            let ok = await demos.agentRun(id: id, env: env) { await $0.fetch(force: force, env: env) }
            return await result(ok, id: id, demos: demos, env: env, log: true)
        case .demoFill(let id, let download):
            let ok = await demos.agentRun(id: id, env: env) { await $0.fill(download: download, env: env) }
            return await result(ok, id: id, demos: demos, env: env, log: true)
        case .demoNotes(let id):
            let ok = await demos.agentRun(id: id, env: env) { await $0.notesFromLead(env: env) }
            return await result(ok, id: id, demos: demos, env: env, log: true)
        case .demoMirror(let id):
            let ok = await demos.agentRun(id: id, env: env) { await $0.syncPackageCopy(env: env) }
            return await result(ok, id: id, demos: demos, env: env)
        case .deleteDemo(let id):
            let ok = await demos.agentRun(id: id, env: env) { await $0.delete(env: env) }
            guard ok else { return failure(demos, status: 500) }
            return AgentHTTPResponse.json(200, .object([
                "deleted": .string(id),
                "notice": demos.notice.map(JSONValue.string) ?? .null,
            ]))
        case .demoTracks(let id):
            guard let output = await demos.admin(["tracks", "--demo", id], env: env, quiet: true) else {
                return failure(demos, status: 404)
            }
            if demos.agentBlocker == nil, demos.demos.contains(where: { $0.id == id }) || !demos.loaded {
                _ = await demos.agentSelect(id: id, env: env)
            }
            return AgentHTTPResponse(status: 200, body: Data(output.utf8))
        case .saveDemoTracks(let id, let json):
            let ok = await demos.agentRun(id: id, env: env) { await $0.saveTracks(id: id, json: json, env: env) }
            return await result(ok, id: id, demos: demos, env: env)
        default:
            return AgentHTTPResponse.json(404, .object(["error": .string("not a demo command")]))
        }
    }

    /// `{ demo, notice, log }` on success; `{ error, log }` with 500 otherwise.
    private static func result(
        _ ok: Bool,
        id: String,
        demos: DemoStore,
        env: DemoEnv,
        log: Bool = false
    ) async -> AgentHTTPResponse {
        guard ok else { return failure(demos, status: 500, log: log) }
        var object: [String: Any] = [:]
        if let output = await demos.agentGet(id: id, env: env),
           let parsed = try? JSONSerialization.jsonObject(with: Data(output.utf8)) {
            object["demo"] = parsed
        }
        object["notice"] = demos.notice ?? NSNull()
        object["log"] = !log || demos.log.isEmpty ? NSNull() : AgentText.tail(demos.log, max: 8_000)
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return AgentHTTPResponse(status: 200, body: data)
    }

    private static func failure(_ demos: DemoStore, status: Int, log: Bool = false) -> AgentHTTPResponse {
        var fields: [String: JSONValue] = [
            "error": .string(demos.error ?? "Demo command failed."),
        ]
        if log, !demos.log.isEmpty {
            fields["log"] = .string(AgentText.tail(demos.log, max: 8_000))
        }
        return AgentHTTPResponse.json(status, .object(fields))
    }
}
