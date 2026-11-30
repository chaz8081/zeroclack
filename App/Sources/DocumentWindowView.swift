import SwiftUI

/// Shows a bundled markdown file verbatim (monospaced keeps its tables readable).
struct DocumentWindowView: View {
    let document: BundledDocument
    @State private var text = ""

    var body: some View {
        ScrollView {
            Text(text)
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .frame(minWidth: 680, minHeight: 480)
        .task {
            do {
                text = try document.load()
            } catch {
                text = String(describing: error)
            }
        }
    }
}
