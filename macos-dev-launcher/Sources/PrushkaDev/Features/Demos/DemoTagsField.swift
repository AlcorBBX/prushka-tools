import SwiftUI

/// Tag chips with remove buttons, a field to add one, and tags already used by other demos.
struct DemoTagsField: View {
    @Binding var tags: [String]
    var suggestions: [String]
    @Environment(\.colorScheme) private var scheme
    @State private var input = ""

    private var unused: [String] {
        suggestions.filter { !tags.contains($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(tags, id: \.self) { tag in
                    HStack(spacing: 4) {
                        Text(tag)
                        Button {
                            tags.removeAll { $0 == tag }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .bold))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(tag)")
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .foregroundStyle(LauncherTheme.tint(.demos))
                    .background(Capsule(style: .continuous).fill(LauncherTheme.tint(.demos).opacity(0.16)))
                }
                TextField(tags.isEmpty ? "Add tag" : "Add", text: $input)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .frame(width: 90)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule(style: .continuous).fill(LauncherTheme.field(scheme)))
                    .onSubmit(addInput)
            }
            if !unused.isEmpty {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(unused, id: \.self) { tag in
                        Button("+ \(tag)") { add(tag) }
                            .buttonStyle(.plain)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .pointingHandCursor()
                    }
                }
            }
        }
    }

    private func addInput() {
        add(input)
        input = ""
    }

    private func add(_ raw: String) {
        let tag = raw.trimmed.lowercased()
        guard !tag.isEmpty, !tags.contains(tag) else { return }
        tags.append(tag)
    }
}
