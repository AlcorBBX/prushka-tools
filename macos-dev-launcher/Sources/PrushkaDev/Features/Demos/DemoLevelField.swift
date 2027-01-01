import SwiftUI

/// Small text field for a lane level. A readable entry applies while typing, so Save never misses it.
/// Leaving the field or Return only tidies the text; Escape restores the value from before the edit.
struct DemoLevelField: View {
    let title: String
    @Binding var value: Double
    let format: (Double) -> String
    let parse: (String) -> Double?
    @State private var text = ""
    @State private var valueBeforeEdit: Double?
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        TextField(title, text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 11, design: .monospaced))
            .multilineTextAlignment(.trailing)
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .frame(width: 46)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(LauncherTheme.field(scheme)))
            .focused($focused)
            .accessibilityLabel(title)
            .onAppear { text = format(value) }
            .onChange(of: value) { _, new in
                if !focused { text = format(new) }
            }
            .onChange(of: text) { _, new in
                // Text that only shows the current value (rounded) is not an edit.
                guard focused, new != format(value), let parsed = parse(new) else { return }
                value = parsed
            }
            .onChange(of: focused) { _, isFocused in
                valueBeforeEdit = isFocused ? value : nil
                if !isFocused { text = format(value) }
            }
            .onSubmit { text = format(value) }
            .onExitCommand {
                let original = valueBeforeEdit ?? value
                value = original
                text = format(original)
                focused = false
            }
    }
}
