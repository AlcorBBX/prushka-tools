import Foundation

/// Buffer that AppKit `ConsolePane` can read without SwiftUI diffing the full string.
@MainActor
protocol ConsoleTextSource: AnyObject {
    var consoleText: String { get }
}

/// Fixed text for a `ConsolePane`.
@MainActor
final class ConsoleString: ConsoleTextSource {
    let consoleText: String

    init(_ text: String) {
        consoleText = text
    }
}
