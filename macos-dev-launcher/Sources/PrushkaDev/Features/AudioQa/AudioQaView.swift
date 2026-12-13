import SwiftUI

struct AudioQaView: View {
    @Environment(LauncherModel.self) private var model
    @Environment(AudioQaStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !model.rootIsValid {
                GroupedCard {
                    Text("Point Settings at the Prushka checkout. Audio QA runs from front/.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(14)
                }
            } else {
                AudioQaTabs()
                AudioQaRunBar()
                if let error = store.error {
                    ErrorBanner(message: error)
                }
                switch store.screen {
                case .overview:
                    AudioQaOverview()
                case .results:
                    AudioQaResults()
                case .builder:
                    AudioQaBuilder()
                }
            }
        }
        .onAppear {
            guard model.rootIsValid else { return }
            store.reload(root: URL(fileURLWithPath: model.repoRoot))
        }
    }
}

// MARK: - Tabs

private struct AudioQaTabs: View {
    @Environment(AudioQaStore.self) private var store

    private var tint: Color { LauncherTheme.tint(.audioQa) }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(AudioQaScreen.allCases) { screen in
                let selected = store.screen == screen
                Button {
                    store.screen = screen
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: screen.symbol)
                            .font(.system(size: 11, weight: .semibold))
                        Text(screen.title)
                            .font(.system(size: 13, weight: .medium))
                        if screen == .results, let failed = store.report?.failed, failed > 0 {
                            Text("\(failed)")
                                .font(.system(size: 10.5, weight: .bold))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.red))
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .foregroundStyle(selected ? tint : Color.primary)
                    .background {
                        Capsule(style: .continuous)
                            .fill(selected ? tint.opacity(0.18) : Color.primary.opacity(0.05))
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Run bar

/// Always-visible run controls: what to run, run/cancel, live status, and the collapsible output.
private struct AudioQaRunBar: View {
    @Environment(LauncherModel.self) private var model
    @Environment(AudioQaStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var tint: Color { LauncherTheme.tint(.audioQa) }

    var body: some View {
        GroupedCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    scopeMenu
                    runButton
                    status
                    Spacer(minLength: 8)
                    Button {
                        withAnimation(LauncherMotion.easeOutQuick(reduceMotion: reduceMotion)) {
                            store.showsLog.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("Output")
                            Image(systemName: "chevron.down")
                                .rotationEffect(.degrees(store.showsLog ? 180 : 0))
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointingHandCursor()
                    .disabled(store.log.isEmpty)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)

                if store.showsLog, !store.log.isEmpty {
                    CardDivider()
                    ConsolePane(
                        source: store,
                        revision: store.log.utf16.count,
                        isLive: store.running,
                        emptyPlaceholder: "Run to see output."
                    )
                    .frame(height: 220)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(LauncherTheme.field(scheme))
                }
            }
        }
    }

    private var scopeMenu: some View {
        Menu {
            Button("All suites") { store.scope = "all" }
            Divider()
            ForEach(AudioQaCatalog.sections) { section in
                Section(section.title) {
                    ForEach(AudioQaCatalog.suites(in: section.id)) { suite in
                        Button(suite.title) {
                            store.scope = "suite"
                            store.selectedSuite = suite.id
                        }
                    }
                }
            }
            Divider()
            Menu("Single scenario") {
                ForEach(scenarioGroups, id: \.folder) { group in
                    Menu(group.folder) {
                        ForEach(group.files, id: \.path) { file in
                            Button(file.deletingPathExtension().lastPathComponent) {
                                store.scope = "scenario"
                                store.selectedScenario = file.path
                            }
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: scopeSymbol)
                    .foregroundStyle(tint)
                Text(scopeTitle)
                    .lineLimit(1)
            }
            .font(.system(size: 13, weight: .medium))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.06)))
        .disabled(store.running)
        .help("Choose what to run")
    }

    @ViewBuilder
    private var runButton: some View {
        if store.running {
            PillButton(title: "Cancel", symbol: "stop.fill", kind: .tinted(.red)) {
                store.cancel()
            }
            .agentTarget("audio-cancel")
        } else {
            PillButton(title: "Run", symbol: "play.fill", kind: .filled(tint)) {
                Task {
                    await store.run(root: URL(fileURLWithPath: model.repoRoot), extraPath: model.loginShellPath)
                }
            }
            .keyboardShortcut("r", modifiers: [.command])
            .agentTarget("audio-run")
        }
    }

    @ViewBuilder
    private var status: some View {
        if store.running {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(lastLogLine ?? "Starting…")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        } else if let report = store.report {
            HStack(spacing: 6) {
                StatusChip(
                    title: report.failed == 0 ? "All passed" : "\(report.failed) failed",
                    tint: report.failed == 0 ? .green : .red
                )
                Text(AudioQaFormat.runDate(report))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var lastLogLine: String? {
        store.log
            .split(separator: "\n", omittingEmptySubsequences: true)
            .last
            .map(String.init)
    }

    private var scopeTitle: String {
        switch store.scope {
        case "all":
            return "All suites"
        case "scenario":
            let name = URL(fileURLWithPath: store.selectedScenario).deletingPathExtension().lastPathComponent
            return name.isEmpty ? "Choose scenario" : name
        default:
            return AudioQaCatalog.suites.first { $0.id == store.selectedSuite }?.title ?? store.selectedSuite
        }
    }

    private var scopeSymbol: String {
        switch store.scope {
        case "all": "square.stack.3d.up"
        case "scenario": "doc"
        default: "folder"
        }
    }

    private var scenarioGroups: [(folder: String, files: [URL])] {
        var order: [String] = []
        var buckets: [String: [URL]] = [:]
        for file in store.scenarioFiles {
            let folder = file.deletingLastPathComponent().lastPathComponent
            if buckets[folder] == nil { order.append(folder) }
            buckets[folder, default: []].append(file)
        }
        return order.map { ($0, buckets[$0] ?? []) }
    }
}

// MARK: - Overview

private struct AudioQaOverview: View {
    @Environment(LauncherModel.self) private var model
    @Environment(AudioQaStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let report = store.report {
                stats(report)
            } else {
                GroupedCard {
                    Label("No runs yet. Pick a suite above and press Run.", systemImage: "waveform")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(14)
                }
            }
            suites
            if let engine = store.report?.engine {
                Text(engine)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 4)
            }
        }
    }

    private func stats(_ report: AudioQaRunFile) -> some View {
        let summary = report.summary
        return VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Last run")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                AudioQaStatTile(
                    title: "Passed",
                    value: "\(report.passedCount)/\(report.total)",
                    detail: report.delta.map { "\(AudioQaFormat.signed($0.failed)) failed vs previous" },
                    tint: report.failed == 0 ? .green : .red,
                    progress: report.total > 0 ? Double(report.passedCount) / Double(report.total) : 0
                )
                AudioQaStatTile(
                    title: "Median error",
                    value: AudioQaFormat.cents(summary.medianAbsCents),
                    detail: report.delta.map { "\(AudioQaFormat.signed($0.medianAbsCents))¢ vs previous" },
                    tint: AudioQaFormat.centsTint(summary.medianAbsCents)
                )
                AudioQaStatTile(
                    title: "p95 / max",
                    value: AudioQaFormat.cents(summary.p95AbsCents),
                    detail: "max \(AudioQaFormat.cents(summary.maxAbsCents))",
                    tint: AudioQaFormat.centsTint(summary.p95AbsCents)
                )
                AudioQaStatTile(
                    title: "Voice P / R",
                    value: "\(AudioQaFormat.ratio(summary.voicePrecision)) / \(AudioQaFormat.ratio(summary.voiceRecall))",
                    detail: "score dev \(AudioQaFormat.number(summary.scoreDeviation))",
                    tint: min(summary.voicePrecision, summary.voiceRecall) >= 0.9 ? .green : .orange
                )
            }
        }
    }

    private var suites: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(AudioQaCatalog.sections) { section in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        SectionLabel(section.title)
                        Text(section.summary)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    GroupedCard {
                        ForEach(Array(AudioQaCatalog.suites(in: section.id).enumerated()), id: \.element.id) { index, suite in
                            if index > 0 { CardDivider() }
                            AudioQaSuiteRow(suite: suite, stats: store.report?.bySuite[suite.id])
                        }
                    }
                }
            }
        }
        .agentTarget("audio-suites")
    }
}

private struct AudioQaSuiteRow: View {
    @Environment(LauncherModel.self) private var model
    @Environment(AudioQaStore.self) private var store
    let suite: AudioQaSuiteEntry
    let stats: AudioQaSuiteFile?
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            Button {
                openResults()
            } label: {
                HStack(spacing: 12) {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(suite.title)
                            .font(.system(size: 14, weight: .medium))
                        Text(suite.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if let stats {
                        Text(AudioQaFormat.cents(stats.medianAbsCents))
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(AudioQaFormat.centsTint(stats.medianAbsCents))
                            .help("Median absolute pitch error")
                        StatusChip(
                            title: "\(stats.passed)/\(stats.passed + stats.failed)",
                            tint: stats.failed == 0 ? .green : .red
                        )
                        .monospacedDigit()
                    } else {
                        Text("Not run")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointingHandCursor()
            .disabled(stats == nil)
            .help(stats == nil ? "" : "Show results for \(suite.title)")

            Button {
                store.scope = "suite"
                store.selectedSuite = suite.id
                Task {
                    await store.run(root: URL(fileURLWithPath: model.repoRoot), extraPath: model.loginShellPath)
                }
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(LauncherTheme.tint(.audioQa))
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(LauncherTheme.tint(.audioQa).opacity(0.14)))
            }
            .buttonStyle(PressStyle())
            .disabled(store.running)
            .opacity(store.running ? 0.4 : 1)
            .help("Run \(suite.title)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(hovering ? Color.primary.opacity(0.035) : .clear)
        .onHover { hovering = $0 }
    }

    private var dotColor: Color {
        guard let stats else { return Color.secondary.opacity(0.35) }
        return stats.failed == 0 ? .green : .red
    }

    private func openResults() {
        guard let report = store.report else { return }
        let rows = report.scenarios.filter { $0.suite == suite.id }
        store.selectedResultID = (rows.first { !$0.passed } ?? rows.first)?.key
        store.screen = .results
    }
}

private struct AudioQaStatTile: View {
    @Environment(\.colorScheme) private var scheme
    let title: String
    let value: String
    var detail: String?
    var tint: Color
    var progress: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let progress {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.08))
                        Capsule().fill(tint).frame(width: proxy.size.width * progress)
                    }
                }
                .frame(height: 4)
            }
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .background(LauncherTheme.card(scheme))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(LauncherTheme.stroke(scheme), lineWidth: 1)
        }
    }
}

// MARK: - Results

private struct AudioQaResults: View {
    @Environment(AudioQaStore.self) private var store
    @State private var failedOnly = false
    @State private var width: CGFloat = 800

    var body: some View {
        if let report = store.report {
            VStack(alignment: .leading, spacing: 12) {
                header(report)
                if width >= 700 {
                    HStack(alignment: .top, spacing: 14) {
                        ScrollView {
                            list(report)
                        }
                        .scrollIndicators(.automatic)
                        .frame(width: 260)
                        .frame(maxHeight: 640)
                        .fixedSize(horizontal: false, vertical: true)
                        detail(report)
                            .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        detail(report)
                        list(report)
                    }
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .agentTarget("audio-results")
            .onAppear { ensureSelection(report) }
            .onChange(of: report.id) { _, _ in ensureSelection(report) }
        } else {
            GroupedCard {
                Label("Run a suite to see pitch curves, errors, and WAV files.", systemImage: "waveform.path.ecg")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(14)
            }
            .agentTarget("audio-results")
        }
    }

    private func header(_ report: AudioQaRunFile) -> some View {
        HStack(spacing: 10) {
            Picker("Filter", selection: $failedOnly) {
                Text("All \(report.total)").tag(false)
                Text("Failed \(report.failed)").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Spacer(minLength: 8)

            if let compare = store.compare {
                let failedDelta = compare.failed - report.failed
                let medianDelta = compare.summary.medianAbsCents - report.summary.medianAbsCents
                Text("\(AudioQaFormat.signed(failedDelta)) failed · \(AudioQaFormat.signed(medianDelta))¢ median")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help("Selected run minus the current run")
            }
            if store.runFiles.count > 1 {
                Menu {
                    ForEach(store.runFiles.reversed(), id: \.path) { file in
                        Button(file.deletingPathExtension().lastPathComponent) {
                            store.loadCompare(url: file)
                        }
                    }
                    if store.compare != nil {
                        Divider()
                        Button("Clear comparison") { store.compare = nil }
                    }
                } label: {
                    Label(
                        store.compare.map { "vs \($0.id)" } ?? "Compare…",
                        systemImage: "arrow.left.arrow.right"
                    )
                    .font(.system(size: 12, weight: .medium))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        }
    }

    private func list(_ report: AudioQaRunFile) -> some View {
        let groups = AudioQaFormat.grouped(report.scenarios)
            .map { group in
                (group.id, group.title, group.scenarios
                    .filter { !failedOnly || !$0.passed }
                    .sorted { lhs, rhs in lhs.passed == rhs.passed ? false : !lhs.passed })
            }
            .filter { !$0.2.isEmpty }

        return GroupedCard {
            if groups.isEmpty {
                Text("Nothing failed in this run.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(14)
            }
            ForEach(groups, id: \.0) { _, title, scenarios in
                Text(title.uppercased())
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
                    .padding(.bottom, 4)
                ForEach(scenarios, id: \.key) { scenario in
                    AudioQaResultRow(
                        scenario: scenario,
                        selected: scenario.matches(store.selectedResultID)
                    ) {
                        store.selectedResultID = scenario.key
                    }
                }
            }
            Spacer(minLength: 6)
        }
    }

    @ViewBuilder
    private func detail(_ report: AudioQaRunFile) -> some View {
        if let scenario = report.scenarios.first(where: { $0.matches(store.selectedResultID) }) {
            AudioQaScenarioDetail(scenario: scenario)
                .id(scenario.key)
        } else {
            GroupedCard {
                Text("Select a scenario.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(14)
            }
        }
    }

    private func ensureSelection(_ report: AudioQaRunFile) {
        if report.scenarios.contains(where: { $0.matches(store.selectedResultID) }) { return }
        store.selectedResultID = (report.scenarios.first { !$0.passed } ?? report.scenarios.first)?.key
    }
}

private struct AudioQaResultRow: View {
    let scenario: AudioQaScenarioFile
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: scenario.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(scenario.passed ? Color.green : Color.red)
                Text(scenario.title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Text(AudioQaFormat.cents(scenario.metrics.pitch.median))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(AudioQaFormat.centsTint(scenario.metrics.pitch.median))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        selected
                            ? LauncherTheme.tint(.audioQa).opacity(0.18)
                            : (hovering ? Color.primary.opacity(0.05) : .clear)
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 4)
        .onHover { hovering = $0 }
        .help(scenario.title)
    }
}

private struct AudioQaScenarioDetail: View {
    @Environment(LauncherModel.self) private var model
    @Environment(AudioQaStore.self) private var store
    let scenario: AudioQaScenarioFile

    private var metrics: AudioQaMetricsFile { scenario.metrics }

    var body: some View {
        GroupedCard {
            VStack(alignment: .leading, spacing: 14) {
                titleRow
                if !scenario.failures.isEmpty {
                    failures
                }
                metricGrid
                AudioQaPitchChart(points: scenario.pitchSeries)
                AudioQaErrorChart(points: scenario.pitchSeries)
                actions
            }
            .padding(16)
        }
    }

    private var titleRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(scenario.title)
                    .font(.system(size: 17, weight: .semibold))
                Text(scenario.id)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 8)
            StatusChip(
                title: AudioQaCatalog.suites.first { $0.id == scenario.suite }?.title ?? scenario.suite,
                tint: .secondary
            )
            StatusChip(title: scenario.passed ? "Passed" : "Failed", tint: scenario.passed ? .green : .red)
        }
    }

    private var failures: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(scenario.failures, id: \.self) { failure in
                Label {
                    Text(failure)
                        .font(.system(size: 12, design: .monospaced))
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.red)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.red.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .textSelection(.enabled)
    }

    private var metricGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], alignment: .leading, spacing: 8) {
            metric("Pitch median", AudioQaFormat.cents(metrics.pitch.median), AudioQaFormat.centsTint(metrics.pitch.median))
            metric("Pitch p95", AudioQaFormat.cents(metrics.pitch.p95), AudioQaFormat.centsTint(metrics.pitch.p95))
            metric("Pitch max", AudioQaFormat.cents(metrics.pitch.max), AudioQaFormat.centsTint(metrics.pitch.max))
            metric("Timing median", "\(AudioQaFormat.number(metrics.timing.median)) ms", .primary)
            metric(
                "Voice P / R",
                "\(AudioQaFormat.ratio(metrics.voice.precision)) / \(AudioQaFormat.ratio(metrics.voice.recall))",
                min(metrics.voice.precision, metrics.voice.recall) >= 0.9 ? .primary : .orange
            )
            if metrics.scoreActual != nil || metrics.scoreExpected != nil {
                metric(
                    "Score",
                    "\(AudioQaFormat.number(metrics.scoreActual ?? 0)) / \(AudioQaFormat.number(metrics.scoreExpected ?? 0))",
                    .primary
                )
            }
        }
    }

    private func metric(_ title: String, _ value: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var actions: some View {
        FlowLayout(spacing: 8, lineSpacing: 8) {
            if let wav = scenario.wavPath {
                PillButton(title: "Play", symbol: "play.fill", kind: .tinted(LauncherTheme.tint(.audioQa))) {
                    store.play(url: URL(fileURLWithPath: wav))
                }
                PillButton(title: "Save WAV", symbol: "square.and.arrow.down") {
                    store.export(url: URL(fileURLWithPath: wav))
                }
            }
            if let reference = scenario.referencePath {
                PillButton(title: "Save reference", symbol: "doc") {
                    store.export(url: URL(fileURLWithPath: reference))
                }
            }
            if !scenario.passed {
                PillButton(title: "Keep as regression", symbol: "pin") {
                    Task {
                        await store.saveRegression(
                            root: URL(fileURLWithPath: model.repoRoot),
                            extraPath: model.loginShellPath,
                            scenario: scenario
                        )
                    }
                }
                .disabled(store.running)
                .help("Copy this scenario into the Regression suite")
            }
        }
        .agentTarget("audio-save-\(scenario.id)")
    }
}

// MARK: - Formatting

enum AudioQaFormat {
    static func number(_ value: Double) -> String {
        if abs(value) >= 100 { return String(format: "%.0f", value) }
        if abs(value) >= 10 { return String(format: "%.1f", value) }
        return String(format: "%.2f", value)
    }

    static func cents(_ value: Double) -> String {
        "\(number(value))¢"
    }

    static func ratio(_ value: Double) -> String {
        String(format: "%.2f", value)
    }

    static func signed(_ value: Double) -> String {
        value > 0 ? "+\(number(value))" : number(value)
    }

    static func signed(_ value: Int) -> String {
        value > 0 ? "+\(value)" : "\(value)"
    }

    /// Green under 10¢, orange under 50¢, red beyond (a wrong note).
    static func centsTint(_ value: Double) -> Color {
        if value < 10 { return .green }
        if value < 50 { return .orange }
        return .red
    }

    static func runDate(_ report: AudioQaRunFile) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let raw = report.finishedAt, let date = iso.date(from: raw) else { return report.id }
        return date.formatted(.relative(presentation: .named))
    }

    static func grouped(_ scenarios: [AudioQaScenarioFile]) -> [(id: String, title: String, scenarios: [AudioQaScenarioFile])] {
        var grouped: [(id: String, title: String, scenarios: [AudioQaScenarioFile])] = []
        var placed = Set<String>()
        for section in AudioQaCatalog.sections {
            let rows = scenarios.filter { AudioQaCatalog.sectionID(for: $0.suite) == section.id }
            if rows.isEmpty { continue }
            grouped.append((section.id, section.title, rows))
            for row in rows { placed.insert(row.id) }
        }
        let leftovers = scenarios.filter { !placed.contains($0.id) }
        if !leftovers.isEmpty {
            grouped.append(("other", "Other", leftovers))
        }
        return grouped
    }
}
