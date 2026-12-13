import Charts
import SwiftUI

/// One plotted sample. `segment` breaks the line where the source has no value (unvoiced frames).
private struct AudioQaChartSample: Identifiable {
    let id: Int
    let series: String
    let segment: Int
    let time: Double
    let value: Double
}

private func samples(
    _ points: [AudioQaPitchPoint],
    series: String,
    value: (AudioQaPitchPoint) -> Double?
) -> [AudioQaChartSample] {
    var result: [AudioQaChartSample] = []
    var segment = 0
    var gap = false
    for (index, point) in points.enumerated() {
        guard let raw = value(point), raw.isFinite, raw > 0 else {
            gap = true
            continue
        }
        if gap, !result.isEmpty { segment += 1 }
        gap = false
        result.append(AudioQaChartSample(id: index, series: series, segment: segment, time: point.timeSec, value: raw))
    }
    return result
}

struct AudioQaPitchChart: View {
    let points: [AudioQaPitchPoint]

    private var tint: Color { LauncherTheme.tint(.audioQa) }

    var body: some View {
        let reference = samples(points, series: "Reference") { $0.groundTruthHz }
        let detected = samples(points, series: "Detected") { $0.detectedHz }
        let all = (reference + detected).map(\.value)
        let low = (all.min() ?? 100) / 1.12
        let high = (all.max() ?? 1000) * 1.12

        VStack(alignment: .leading, spacing: 6) {
            Text("Pitch, Hz")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            if all.isEmpty {
                empty
            } else {
                Chart {
                    ForEach(reference) { sample in
                        LineMark(
                            x: .value("Time", sample.time),
                            y: .value("Hz", sample.value),
                            series: .value("Line", "ref-\(sample.segment)")
                        )
                        .foregroundStyle(by: .value("Series", sample.series))
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 3]))
                    }
                    ForEach(detected) { sample in
                        LineMark(
                            x: .value("Time", sample.time),
                            y: .value("Hz", sample.value),
                            series: .value("Line", "det-\(sample.segment)")
                        )
                        .foregroundStyle(by: .value("Series", sample.series))
                        .lineStyle(StrokeStyle(lineWidth: 1.8))
                    }
                }
                .chartForegroundStyleScale(["Reference": Color.secondary, "Detected": tint])
                .chartYScale(domain: low...high, type: .log)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 6)) { value in
                        AxisGridLine().foregroundStyle(Color.primary.opacity(0.06))
                        AxisValueLabel {
                            if let seconds = value.as(Double.self) {
                                Text(String(format: "%.1fs", seconds))
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: octaveTicks(low: low, high: high)) { value in
                        AxisGridLine().foregroundStyle(Color.primary.opacity(0.06))
                        AxisValueLabel {
                            if let hz = value.as(Double.self) {
                                Text(String(format: "%.0f", hz))
                            }
                        }
                    }
                }
                .chartLegend(position: .top, alignment: .trailing)
                .frame(height: 160)
                .accessibilityLabel("Reference and detected pitch over time")
            }
        }
    }

    private var empty: some View {
        Text("No pitch frames in this scenario.")
            .font(.caption)
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, minHeight: 60)
    }
}

/// Octaves of A (55, 110, 220, 440 Hz…) inside the domain; a log axis gets no automatic ticks.
private func octaveTicks(low: Double, high: Double) -> [Double] {
    var ticks: [Double] = []
    var hz = 27.5
    while hz <= high {
        if hz >= low { ticks.append(hz) }
        hz *= 2
    }
    if ticks.count < 2 {
        ticks = [low * 1.06, high / 1.06].map { ($0 / 10).rounded() * 10 }
    }
    return ticks
}

struct AudioQaErrorChart: View {
    let points: [AudioQaPitchPoint]

    /// Errors past a semitone are a wrong note; clip there so small drift stays readable.
    private let clip = 120.0
    private let tolerance = 50.0

    var body: some View {
        let errors = samples(points, series: "Error") { point in
            point.errorCents.map { min(abs($0), clip) + 0.0001 }
        }
        let clipped = points.contains { abs($0.errorCents ?? 0) > clip }
        let top = min(max(errors.map(\.value).max() ?? 10, tolerance * 1.2), clip)

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Absolute error, cents")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                if clipped {
                    Text("clipped at \(Int(clip))¢")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            if errors.isEmpty {
                Text("No voiced frames to compare.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, minHeight: 40)
            } else {
                Chart {
                    ForEach(errors) { sample in
                        AreaMark(
                            x: .value("Time", sample.time),
                            y: .value("Cents", sample.value),
                            series: .value("Line", "err-\(sample.segment)")
                        )
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Color.red.opacity(0.35), Color.red.opacity(0.05)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        LineMark(
                            x: .value("Time", sample.time),
                            y: .value("Cents", sample.value),
                            series: .value("Line", "err-\(sample.segment)")
                        )
                        .foregroundStyle(Color.red.opacity(0.85))
                        .lineStyle(StrokeStyle(lineWidth: 1.3))
                    }
                    RuleMark(y: .value("Tolerance", tolerance))
                        .foregroundStyle(Color.orange.opacity(0.7))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .annotation(position: .top, alignment: .trailing, spacing: 2) {
                            Text("\(Int(tolerance))¢")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                }
                .chartYScale(domain: 0...top)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 6)) { value in
                        AxisGridLine().foregroundStyle(Color.primary.opacity(0.06))
                        AxisValueLabel {
                            if let seconds = value.as(Double.self) {
                                Text(String(format: "%.1fs", seconds))
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine().foregroundStyle(Color.primary.opacity(0.06))
                        AxisValueLabel()
                    }
                }
                .frame(height: 90)
                .accessibilityLabel("Absolute pitch error over time")
            }
        }
    }
}
