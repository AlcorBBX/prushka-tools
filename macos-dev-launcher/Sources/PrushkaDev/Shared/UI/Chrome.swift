import SwiftUI

struct PageHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 32, weight: .bold))
                .tracking(-0.4)
            Text(subtitle)
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct SectionLabel: View {
    let title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title.uppercased())
            .font(.caption.weight(.semibold))
            .tracking(0.6)
            .foregroundStyle(.secondary)
            .padding(.leading, 4)
    }
}

struct GroupedCard<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LauncherTheme.card(scheme))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(LauncherTheme.stroke(scheme), lineWidth: 1)
        }
    }
}

struct ModeChip: View {
    var title: String

    private var tint: Color {
        switch title {
        case "Prod": Color(red: 0.93, green: 0.55, blue: 0.28)
        case "Memory": LauncherTheme.tint(.settings)
        case "Fix": Color(red: 0.20, green: 0.72, blue: 0.48)
        case "Check": Color(red: 0.22, green: 0.48, blue: 0.98)
        case "Hook": Color(red: 0.58, green: 0.34, blue: 0.96)
        case "Run": Color(red: 0.16, green: 0.70, blue: 0.78)
        default: LauncherTheme.tint(.services)
        }
    }

    var body: some View {
        StatusChip(title: title, tint: tint)
    }
}

struct StatusChip: View {
    var title: String
    var tint: Color

    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(tint)
            .background(Capsule(style: .continuous).fill(tint.opacity(0.16)))
    }
}

struct CardDivider: View {
    var body: some View {
        Divider()
            .padding(.leading, 16)
            .opacity(0.85)
    }
}

struct StatusDot: View {
    var running: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if running && !reduceMotion {
                PulsingDot()
            } else {
                Circle().fill(running ? Color.green : Color.secondary.opacity(0.45))
            }
        }
        .frame(width: 8, height: 8)
        .accessibilityElement()
        .accessibilityLabel(running ? "Running" : "Stopped")
    }
}

/// Green pulse drawn by Core Animation. A SwiftUI `repeatForever` animation re-renders the window
/// on every frame and kept an idle app at about 15% CPU.
private struct PulsingDot: NSViewRepresentable {
    func makeNSView(context: Context) -> PulsingDotView { PulsingDotView() }
    func updateNSView(_ view: PulsingDotView, context: Context) {}
}

private final class PulsingDotView: NSView {
    private let dot = CALayer()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.addSublayer(dot)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        dot.backgroundColor = NSColor.systemGreen.cgColor
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dot.frame = bounds
        dot.cornerRadius = bounds.height / 2
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        dot.removeAllAnimations()
        guard window != nil else { return }
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 1
        scale.toValue = 1.35
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0.45
        let pulse = CAAnimationGroup()
        pulse.animations = [scale, fade]
        pulse.duration = 1.05
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        pulse.isRemovedOnCompletion = false
        pulse.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 24)
        dot.add(pulse, forKey: "pulse")
    }
}

struct AgentControlBanner: View {
    @Environment(AgentCoordinator.self) private var agent

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                StatusDot(running: true)
                Text("Agent is using the app")
                    .font(.callout.weight(.semibold))
                Spacer(minLength: 0)
            }
            if let cursor = agent.cursor {
                Text(cursor.line)
                    .font(.callout.weight(.semibold))
            }
            ForEach(earlier) { step in
                Text(step.line)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: 0.20, green: 0.48, blue: 0.95).opacity(0.16))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(agent.cursor.map { "Agent is using the app. \($0.line)" } ?? "Agent is using the app")
    }

    private var earlier: [AgentCursor] {
        Array(agent.trail.dropLast().suffix(3).reversed())
    }
}

private struct AgentTarget: ViewModifier {
    @Environment(AgentCoordinator.self) private var agent
    var id: String

    private var active: Bool {
        agent.controlling && !id.isEmpty && agent.cursor?.targetID == id
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                if active {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color(red: 0.20, green: 0.48, blue: 0.95), lineWidth: 2)
                }
            }
            .background {
                if active {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(red: 0.20, green: 0.48, blue: 0.95).opacity(0.14))
                }
            }
            .modifier(AgentScrollAnchor(id: id))
    }
}

private struct AgentScrollAnchor: ViewModifier {
    var id: String

    func body(content: Content) -> some View {
        if id.isEmpty {
            content
        } else {
            content.id(id)
        }
    }
}

private struct AgentRowHighlight: ViewModifier {
    @Environment(AgentCoordinator.self) private var agent
    var ids: [String]

    private var active: Bool {
        guard agent.controlling, let target = agent.cursor?.targetID else { return false }
        return ids.contains(target)
    }

    func body(content: Content) -> some View {
        content.overlay {
            if active {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color(red: 0.20, green: 0.48, blue: 0.95).opacity(0.7), lineWidth: 1.5)
            }
        }
    }
}

extension View {
    func agentTarget(_ id: String) -> some View {
        modifier(AgentTarget(id: id))
    }

    func agentRow(_ ids: [String]) -> some View {
        modifier(AgentRowHighlight(ids: ids))
    }
}

struct ErrorBanner: View {
    let message: String

    var body: some View {
        Text(message)
            .font(.callout)
            .foregroundStyle(.red)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color.red.opacity(0.1))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .textSelection(.enabled)
    }
}

struct NavIcon: View {
    let section: AppSection
    var size: CGFloat = 28

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
            .fill(LauncherTheme.tint(section).gradient)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: section.symbol)
                    .font(.system(size: size * 0.46, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .shadow(color: .black.opacity(0.28), radius: 1, y: 1)
    }
}

struct SidebarColumn: View {
    @Environment(LauncherModel.self) private var model
    @Environment(AgentCoordinator.self) private var agent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    var showsLabels: Bool
    @State private var hovered: AppSection?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            WorkspaceSwitcher(showsLabels: showsLabels)
                .padding(.bottom, 6)
            ForEach(model.availableSections) { section in
                Button {
                    select(section)
                } label: {
                    HStack(spacing: 10) {
                        NavIcon(section: section)
                        if showsLabels {
                            Text(section.title)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(.primary)
                            Spacer(minLength: 0)
                        }
                    }
                    .padding(.horizontal, showsLabels ? 8 : 6)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(background(for: section))
                    }
                    .overlay {
                        if model.section == section {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(LauncherTheme.tint(section).opacity(0.28), lineWidth: 1)
                        }
                    }
                }
                .buttonStyle(PressStyle())
                .help(section.title)
                .onHover { hovering in
                    hovered = hovering ? section : (hovered == section ? nil : hovered)
                }
                .keyboardShortcut(shortcut(for: section), modifiers: [.command])
                .accessibilityLabel(section.title)
                .accessibilityAddTraits(model.section == section ? .isSelected : [])
            }
            agentStatus
        }
        .padding(6)
        .frame(width: showsLabels ? 232 : 52)
        .background(LauncherTheme.sidebar(scheme))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(LauncherTheme.stroke(scheme), lineWidth: 1)
        }
        .shadow(color: .black.opacity(scheme == .dark ? 0.28 : 0.06), radius: 8, y: 2)
    }

    private var agentStatus: some View {
        HStack(spacing: 8) {
            StatusDot(running: agent.listening)
            if showsLabels {
                Text("Agent")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, showsLabels ? 8 : 6)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(agent.listening ? "Agent listening" : "Agent stopped")
    }

    private func background(for section: AppSection) -> Color {
        if model.section == section {
            return LauncherTheme.tint(section).opacity(0.18)
        }
        if hovered == section {
            return Color.primary.opacity(0.06)
        }
        return .clear
    }

    private func select(_ section: AppSection) {
        withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86)) {
            model.section = section
        }
    }

    private func shortcut(for section: AppSection) -> KeyEquivalent {
        switch section {
        case .services: "1"
        case .checks: "2"
        case .git: "3"
        case .tools: "4"
        case .demos: "5"
        case .logs: "6"
        case .audioQa: "7"
        case .settings: "8"
        // Added later; the older shortcuts keep their numbers.
        case .content: "9"
        }
    }
}

struct SectionChips: View {
    @Environment(LauncherModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        FlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(model.availableSections) { section in
                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86)) {
                            model.section = section
                        }
                    } label: {
                        HStack(spacing: 7) {
                            NavIcon(section: section, size: 22)
                            Text(section.title)
                                .font(.system(size: 13, weight: .medium))
                        }
                        .fixedSize()
                        .padding(.leading, 5)
                        .padding(.trailing, 11)
                        .padding(.vertical, 4)
                        .background {
                            Capsule(style: .continuous)
                                .fill(
                                    model.section == section
                                        ? LauncherTheme.tint(section).opacity(0.18)
                                        : Color.primary.opacity(0.05)
                                )
                        }
                    }
                    .buttonStyle(PressStyle())
                }
        }
    }
}

/// Left-aligned wrapping row: children keep their natural size and flow onto new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        let proposed = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        return CGSize(width: proposed ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                    proposal: ProposedViewSize(size)
                )
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty {
            rows.append(current)
        }
        return rows
    }
}

/// Capsule action button used across sections.
struct PillButton: View {
    enum Kind {
        case filled(Color)
        case tinted(Color)
        case plain
    }

    let title: String
    var symbol: String?
    var kind: Kind = .plain
    var action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 11, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
            }
            .fixedSize()
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .foregroundStyle(foreground)
            .background(Capsule(style: .continuous).fill(background))
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
    }

    private var foreground: Color {
        switch kind {
        case .filled: .white
        case .tinted(let tint): tint
        case .plain: .primary
        }
    }

    private var background: Color {
        switch kind {
        case .filled(let tint): tint
        case .tinted(let tint): tint.opacity(0.15)
        case .plain: Color.primary.opacity(0.07)
        }
    }
}
