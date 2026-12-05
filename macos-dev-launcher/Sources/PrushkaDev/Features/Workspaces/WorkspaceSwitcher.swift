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

/// Sidebar header: current workspace with a menu to switch, add, or manage.
struct WorkspaceSwitcher: View {
    @Environment(LauncherModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    var showsLabels: Bool

    var body: some View {
        Menu {
            WorkspaceMenuItems(model: model)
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
                    .fill(Color.primary.opacity(0.05))
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: false, vertical: true)
        .help("Switch workspace (⌃⌘1–9)")
        .accessibilityLabel("Workspace: \(model.workspaceName)")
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

    private func addFolder() {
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
