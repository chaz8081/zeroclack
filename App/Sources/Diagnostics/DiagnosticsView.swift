import AppKit
import SwiftUI

/// The diagnostics text, exactly as it would be shared, to read and copy.
struct DiagnosticsView: View {
    let report: String
    /// Writes to the clipboard, kept to this Mac; replaced in tests.
    var copy: (String) -> Void = { _ = NSPasteboard.general.writeLocal(string: $0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Nothing is sent. Read this, then paste it into your report.")
            ScrollView {
                Text(report)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .border(.separator)
            HStack {
                Spacer()
                Button("Copy") { copy(report) }
            }
        }
        .padding(16)
        .frame(minWidth: 460, minHeight: 420)
    }
}
