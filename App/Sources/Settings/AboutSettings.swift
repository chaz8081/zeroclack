import SwiftUI

/// Name, version and the documents that ship with the app.
struct AboutSettings: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        // Centered, and scrolls if it ever outgrows the window.
        GeometryReader { window in
            ScrollView {
                content.frame(maxWidth: .infinity, minHeight: window.size.height)
            }
        }
    }

    private var content: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable().frame(width: 96, height: 96)
                .accessibilityHidden(true)
            Text("zclack").font(.title.bold()).accessibilityAddTraits(.isHeader)
            Text(Self.version(Bundle.main.infoDictionary ?? [:]))
                .foregroundStyle(.secondary).textSelection(.enabled)
            Text("Private dictation. Your voice and text never leave this Mac.")
                .multilineTextAlignment(.center)
            HStack {
                Button("Privacy…") { openWindow(id: WindowID.privacy) }
                Button("Acknowledgements…") { openWindow(id: WindowID.acknowledgements) }
            }
            .padding(.top, 8)
        }
        .padding(28)
    }

    static func version(_ info: [String: Any]) -> String {
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return "Version \(version) (\(build))"
    }
}
