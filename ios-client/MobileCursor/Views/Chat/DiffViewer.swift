import SwiftUI

struct DiffViewer: View {
    let diff: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView(.horizontal) {
                ScrollView {
                    Text(AttributedString(highlightedDiff))
                        .font(.system(.footnote, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
            }
            .background(Color.black.opacity(0.85))
            .navigationTitle("git diff")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
    }

    private var highlightedDiff: AttributedString {
        var result = AttributedString()
        for line in diff.split(separator: "\n", omittingEmptySubsequences: false) {
            var attr = AttributedString(String(line) + "\n")
            if line.hasPrefix("+") && !line.hasPrefix("+++") {
                attr.foregroundColor = .green
            } else if line.hasPrefix("-") && !line.hasPrefix("---") {
                attr.foregroundColor = .red
            } else if line.hasPrefix("@@") {
                attr.foregroundColor = .cyan
            } else {
                attr.foregroundColor = .secondary
            }
            result.append(attr)
        }
        if diff.isEmpty {
            return AttributedString("(clean working tree)")
        }
        return result
    }
}
