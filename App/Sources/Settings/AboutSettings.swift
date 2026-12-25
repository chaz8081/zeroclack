import SwiftUI

/// Name, version and the documents that ship with the app.
struct AboutSettings: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openURL) private var openURL

    /// The app's Info.plist, unless a test draws another.
    var info = Bundle.main.infoDictionary ?? [:]

    /// What changed in each version. It opens in the browser: zclack itself fetches nothing.
    static let changelog = URL(string: "https://github.com/chaz8081/zeroclack/blob/main/CHANGELOG.md")!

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
            Text("Version \(Self.version(info))")
                .foregroundStyle(.secondary).textSelection(.enabled)
            if let source = Self.sourceDate(info) {
                Text(source).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Text("Private dictation. Your voice and text never leave this Mac.")
                .multilineTextAlignment(.center)
            HStack {
                Button("Privacy…") { openWindow(id: WindowID.privacy) }
                Button("Acknowledgements…") { openWindow(id: WindowID.acknowledgements) }
                Button("Diagnostics…") {
                    WindowFront.open(WindowID.diagnostics) { openWindow(id: $0) }
                }
            }
            .padding(.top, 8)
            Button("What's New…") { openURL(Self.changelog) }
            Text("What's New opens GitHub in your browser.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(28)
    }

    /// Such as "0.2.0 (249)". The build number is how many commits it was built from.
    static func version(_ info: [String: Any] = Bundle.main.infoDictionary ?? [:]) -> String {
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    /// Such as "Source code of December 21, 2026, 3 days old": how old this copy is, since zclack
    /// never looks for updates. The date is that of the commit it was built from, which
    /// Tools/ci/build-app.sh records. A build from Xcode has none, and then this is nil. A date
    /// after today gets no age: the Mac's clock or the commit's date is off.
    static func sourceDate(
        _ info: [String: Any] = Bundle.main.infoDictionary ?? [:], now: Date = .now, timeZone: TimeZone = .current
    ) -> String? {
        // Both days are read as days in UTC, so that no daylight saving change shortens one.
        var days = Calendar(identifier: .gregorian)
        days.timeZone = .gmt
        var local = days
        local.timeZone = timeZone
        guard let text = info["ZclackSourceDate"] as? String,
              let date = try? Date(text, strategy: .iso8601.year().month().day()),
              let today = days.date(from: local.dateComponents([.year, .month, .day], from: now))
        else { return nil }
        let written = date.formatted(Date.FormatStyle(
            locale: Locale(identifier: "en_US"), calendar: days, timeZone: .gmt
        ).year().month(.wide).day())
        let age = days.dateComponents([.year, .month, .day], from: date, to: today)
        let (years, months, rest) = (age.year ?? 0, age.month ?? 0, age.day ?? 0)
        func old(_ count: Int, _ unit: String) -> String { "\(count) \(unit)\(count == 1 ? "" : "s") old" }
        let words: String? =
            if date > today { nil }
            else if years > 0 { old(years, "year") }
            else if months > 0 { old(months, "month") }
            else if rest > 0 { old(rest, "day") }
            else { "from today" }
        return "Source code of \(written)" + (words.map { ", \($0)" } ?? "")
    }
}
