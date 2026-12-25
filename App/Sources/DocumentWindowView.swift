import SwiftUI

/// Shows a bundled markdown file as a formatted page.
struct DocumentWindowView: View {
    let document: BundledDocument
    @State private var text = ""

    var body: some View {
        DocumentPageView(markdown: text)
            .frame(minWidth: 680, idealWidth: 760, minHeight: 480, idealHeight: 640)
            .task {
                do {
                    text = try document.load()
                } catch {
                    text = String(describing: error)
                }
            }
    }
}
