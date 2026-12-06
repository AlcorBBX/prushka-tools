import AppKit
import SwiftUI

enum WorkspacePicker {
    @MainActor
    static func chooseFolder(message: String, prompt: String = "Choose", startingAt path: String? = nil) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = prompt
        panel.message = message
        if let path, !path.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: path)
        }
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }
}

/// Two-letter tile for a workspace, tinted from its name so each project is recognisable.
struct WorkspaceBadge: View {
    let name: String
    var size: CGFloat = 28

    private var initials: String {
        let words = name
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .prefix(2)
        let letters = words.count >= 2
            ? words.compactMap(\.first).map(String.init).joined()
            : String(name.prefix(2))
        return letters.uppercased()
    }

    private var tint: Color {
        let hash = name.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        let hue = Double(hash % 360) / 360
        return Color(hue: hue, saturation: 0.55, brightness: 0.78)
    }

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
            .fill(tint.gradient)
            .frame(width: size, height: size)
            .overlay {
                Text(initials)
                    .font(.system(size: size * 0.4, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
            .accessibilityHidden(true)
    }
}

/// Sidebar header: current workspace; click for a popover to switch, add, or manage.
struct WorkspaceSwitcher: View {
    @Environment(LauncherModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    var showsLabels: Bool
    @State private var open = false
    @State private var hovered = false

    var body: some View {
        Button {
            open.toggle()
        } label: {
            HStack(spacing: 10) {
                WorkspaceBadge(name: model.workspaceName)
                if showsLabels {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.workspaceName)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(model.activeWorkspace?.displayPath ?? "Add a folder to start")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, showsLabels ? 8 : 6)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(hovered || open ? 0.09 : 0.05))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .onHover { hovered = $0 }
        .popover(isPresented: $open, arrowEdge: .bottom) {
            WorkspacePopover(close: { open = false })
                .environment(model)
        }
        .help("Switch workspace (⌃⌘1–9)")
        .accessibilityLabel("Workspace: \(model.workspaceName)")
    }
}

private struct WorkspacePopover: View {
    @Environment(LauncherModel.self) private var model
    var close: () -> Void
    @State private var hoveredID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("WORKSPACES")
                .font(.caption2.weight(.semibold))
                .tracking(0.6)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.bottom, 4)
            ForEach(Array(model.workspaces.ordered.enumerated()), id: \.element.id) { index, workspace in
                let active = workspace.id == model.workspaces.activeID
                Button {
                    close()
                    Task { await model.switchWorkspace(to: workspace.id) }
                } label: {
                    HStack(spacing: 10) {
                        WorkspaceBadge(name: workspace.name, size: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(workspace.name)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(workspace.exists ? .primary : .secondary)
                            Text(workspace.exists ? workspace.displayPath : "Folder missing")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 12)
                        if active {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(LauncherTheme.tint(.settings))
                        } else if index < 9 {
                            Text("⌃⌘\(index + 1)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(hoveredID == workspace.id || active ? Color.primary.opacity(active ? 0.07 : 0.1) : .clear)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!workspace.exists || active)
                .onHover { hoveredID = $0 ? workspace.id : (hoveredID == workspace.id ? nil : hoveredID) }
            }
            Divider().padding(.vertical, 6)
            row("Add Workspace…", symbol: "plus") {
                close()
                WorkspaceMenuItems(model: model).addFolder()
            }
            row("Rescan", symbol: "arrow.clockwise") {
                close()
                Task { await model.rescanWorkspace() }
            }
            row("Manage Workspaces…", symbol: "gearshape") {
                close()
                model.section = .settings
            }
        }
        .padding(8)
        .frame(width: 300)
    }

    private func row(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 24)
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.system(size: 13))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Shared by the sidebar menu and the app's Workspace menu.
struct WorkspaceMenuItems: View {
    let model: LauncherModel
    var withShortcuts = false

    var body: some View {
        let list = model.workspaces.ordered
        ForEach(Array(list.enumerated()), id: \.element.id) { index, workspace in
            let button = Button {
                Task { await model.switchWorkspace(to: workspace.id) }
            } label: {
                if workspace.id == model.workspaces.activeID {
                    Label(workspace.name, systemImage: "checkmark")
                } else {
                    Text(workspace.exists ? workspace.name : "\(workspace.name) (missing)")
                }
            }
            if withShortcuts, index < 9 {
                button.keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: [.command, .control])
            } else {
                button
            }
        }
        if !list.isEmpty {
            Divider()
        }
        Button("Add Workspace…") {
            addFolder()
        }
        .keyboardShortcut(withShortcuts ? KeyboardShortcut("o", modifiers: [.command, .shift]) : nil)
        Button("Rescan Workspace") {
            Task { await model.rescanWorkspace() }
        }
        .disabled(!model.rootIsValid)
        .keyboardShortcut(withShortcuts ? KeyboardShortcut("r", modifiers: [.command, .shift]) : nil)
        if let active = model.activeWorkspace {
            Button("Reveal in Finder") {
                model.revealWorkspace(active)
            }
        }
        Divider()
        Button("Manage Workspaces…") {
            model.section = .settings
        }
    }

    func addFolder() {
        guard let url = WorkspacePicker.chooseFolder(
            message: "Choose a project folder to add as a workspace",
            prompt: "Add",
            startingAt: model.activeWorkspace.map { URL(fileURLWithPath: $0.path).deletingLastPathComponent().path }
        ) else { return }
        Task { await model.addWorkspace(path: url.path) }
    }
}

/// App menu bar: Workspace ▸ (list with ⌃⌘1–9, add, rescan).
public struct WorkspaceCommands: Commands {
    let model: LauncherModel

    public init(model: LauncherModel) {
        self.model = model
    }

    public var body: some Commands {
        CommandMenu("Workspace") {
            WorkspaceMenuItems(model: model, withShortcuts: true)
        }
    }
}
