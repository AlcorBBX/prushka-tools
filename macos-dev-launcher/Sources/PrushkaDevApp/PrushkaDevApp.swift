import PrushkaDevCore
import SwiftUI

@main
struct PrushkaDevApp: App {
    @State private var model = LauncherModel()
    @State private var audio = AudioQaStore()
    @State private var demos = DemoStore()
    @State private var content = ContentStore()
    @State private var agent = AgentCoordinator()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(audio)
                .environment(demos)
                .environment(content)
                .environment(agent)
                .task {
                    await model.bootstrap()
                    await agent.start(model: model, audio: audio, demos: demos)
                }
                .onChange(of: model.workspaceRevision) { _, _ in
                    audio.reset()
                    demos.reset()
                    content.reset()
                    Task { await agent.rebind(model: model, audio: audio, demos: demos) }
                }
                .frame(minWidth: 520, minHeight: 540)
        }
        .commands {
            WorkspaceCommands(model: model)
        }
        .defaultSize(width: 1040, height: 740)
        .windowResizability(.contentMinSize)
        .windowStyle(.hiddenTitleBar)
    }
}
