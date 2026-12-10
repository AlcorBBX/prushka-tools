import SwiftUI

/// Small text field for a lane level. Shows the formatted value; Return or leaving the field applies it,
/// Escape or an invalid entry restores the current value.
struct DemoLevelField: View {
    let title: String
    @Binding var value: Double
    let format: (Double) -> String
    let parse: (String) -> Double?
    @State private var text = ""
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
            .onChange(of: focused) { _, isFocused in
                if !isFocused { commit() }
            }
            .onSubmit(commit)
            .onExitCommand {
                text = format(value)
                focused = false
            }
    }

    private func commit() {
        if let parsed = parse(text) { value = parsed }
        text = format(value)
    }
}
