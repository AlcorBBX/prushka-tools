import SwiftUI

public struct RootView: View {
    @Environment(LauncherModel.self) private var model
    @Environment(AgentCoordinator.self) private var agent
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var layout = ShellLayout(width: 1040)

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if agent.controlling {
                AgentControlBanner()
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            PageHeader(title: model.section.title, subtitle: model.section.subtitle)
            // One container for every layout: separate branches would rebuild the section, and lose
            // its open editor and scroll position, whenever the window crosses a breakpoint.
            arrangement {
                navigation
                detail
            }
        }
        .padding(28)
        // `minWidth: 0` keeps this frame at the window width. Without it the frame grows to the widest
        // content, the measured width never shrinks, and narrow layouts are never chosen.
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onGeometryChange(for: ShellLayout.self) { proxy in
            ShellLayout(width: proxy.size.width)
        } action: { newValue in
            // Layout flips (split / rail / stacked) move whole subtrees between
            // containers; animating that crashes SwiftUI's stack layout, so
            // apply width changes without a transaction animation.
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { layout = newValue }
        }
        .background(LauncherTheme.canvas(scheme).ignoresSafeArea())
        .background(WindowChromeBinder(scheme: scheme))
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: model.section)
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: agent.controlling)
        .navigationTitle(model.workspaceName)
    }

    private var arrangement: AnyLayout {
        switch layout {
        case .split: AnyLayout(HStackLayout(alignment: .top, spacing: 28))
        case .rail: AnyLayout(HStackLayout(alignment: .top, spacing: 20))
        case .stacked: AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
        }
    }

    @ViewBuilder
    private var navigation: some View {
        if layout == .stacked {
            VStack(alignment: .leading, spacing: 12) {
                WorkspaceSwitcher(showsLabels: true)
                    .frame(maxWidth: 320)
                SectionChips()
            }
        } else {
            SidebarColumn(showsLabels: layout == .split)
        }
    }

    private var detail: some View {
        VStack(alignment: .leading, spacing: 14) {
            scrollingDetail
            if model.section == .content {
                ContentShelf()
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
    }

    private var scrollingDetail: some View {
        ScrollViewReader { proxy in
            Group {
                if model.section == .demos {
                    // Demos scrolls its list and editor separately.
                    identifiedContent
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 22) {
                            identifiedContent
                        }
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, 12)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onChange(of: agent.cursor?.token) { _, token in
                guard let token, let target = agent.cursor?.targetID, !target.isEmpty else { return }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(90))
                    guard agent.cursor?.token == token else { return }
                    withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86)) {
                        proxy.scrollTo(target, anchor: .center)
                    }
                }
            }
        }
    }

    private var identifiedContent: some View {
        detailContent
            .id("\(model.workspaceRevision)-\(model.section.rawValue)")
            .transition(.opacity.combined(with: .offset(y: 8)))
    }

    @ViewBuilder
    private var detailContent: some View {
        switch model.section {
        case .services:
            ServicesView()
        case .checks:
            ChecksView()
        case .git:
            GitView()
        case .tools:
            ToolsView()
        case .demos:
            DemosView()
        case .content:
            ContentPlanView()
        case .logs:
            LogsView()
        case .audioQa:
            AudioQaView()
        case .settings:
            SettingsView()
        }
    }
}
