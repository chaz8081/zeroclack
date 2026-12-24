// Writes the README's logo and badges as SVG files, in the colors of the app icon.
// Usage: xcrun swift docs/assets/make-assets.swift docs/assets
import AppKit

/// The colors of Tools/icon/make-icon.swift.
enum Palette {
    static let indigo = "#5B4FC9", ink = "#2F2873", bar = "#4A3FB0", face = "#F6F5FF", skirt = "#B9B4EE"
}

// MARK: Logo

/// The app icon's keycap, cropped to its body: the shapes of make-icon.swift with y pointing down.
let icon = """
  <defs>
    <linearGradient id="body" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="\(Palette.indigo)"/>
      <stop offset="1" stop-color="\(Palette.ink)"/>
    </linearGradient>
  </defs>
  <rect width="824" height="824" rx="185" fill="url(#body)"/>
  <rect x="132" y="132" width="560" height="584" rx="118" fill="\(Palette.skirt)"/>
  <rect x="162" y="156" width="500" height="500" rx="96" fill="\(Palette.face)"/>
  <g fill="\(Palette.bar)">
    <rect x="234" y="351" width="44" height="110" rx="22"/>
    <rect x="312" y="296" width="44" height="220" rx="22"/>
    <rect x="390" y="236" width="44" height="340" rx="22"/>
    <rect x="468" y="306" width="44" height="200" rx="22"/>
    <rect x="546" y="351" width="44" height="110" rx="22"/>
  </g>
"""

/// The name in lowercase letters drawn for zclack, not set in a font: one round-ended stroke,
/// like the bars of the sound wave. Letters are 100 units tall, from y = 0 to the baseline.
let wordmark = [
    "M2 0H70L0 100H72", // z
    "M199 15A50 50 0 1 0 199 85", // c
    "M247 -62V100", // l
    "M397 50A50 50 0 1 0 297 50A50 50 0 1 0 397 50M397 0V100", // a
    "M533 15A50 50 0 1 0 533 85", // c
    "M581 -62V100M645 0L581 62M607 37L649 100", // k
].joined()

func logo(letters: String) -> String {
    """
    <svg xmlns="http://www.w3.org/2000/svg" width="420" height="112" viewBox="0 0 420 112" role="img" aria-label="zclack">
    <title>zclack</title>
    <g transform="scale(\(112.0 / 824))">
    \(icon)
    </g>
    <path transform="translate(145 47) scale(.41)" d="\(wordmark)" fill="none" stroke="\(letters)" stroke-width="23" stroke-linecap="round" stroke-linejoin="round"/>
    </svg>

    """
}

// MARK: Badges

/// A small key: a face on a darker skirt, with a name on the left and a value on the right.
func badge(_ name: String, _ value: String) -> String {
    let font = NSFont(name: "Helvetica-Bold", size: 11.5)!
    // The text is fitted to this width, whatever font the reader's browser uses.
    func width(_ text: String) -> Int { Int((text as NSString).size(withAttributes: [.font: font]).width.rounded(.up)) }
    let padding = 9
    let left = width(name) + 2 * padding, right = width(value) + 2 * padding
    let total = left + right
    func text(_ string: String, x: Int, fill: String) -> String {
        "<text x=\"\(x)\" y=\"16\" textLength=\"\(width(string))\" fill=\"\(fill)\">\(string)</text>"
    }
    return """
    <svg xmlns="http://www.w3.org/2000/svg" width="\(total)" height="27" viewBox="0 0 \(total) 27" role="img" aria-label="\(name): \(value)">
    <title>\(name): \(value)</title>
    <clipPath id="key"><rect width="\(total)" height="27" rx="7"/></clipPath>
    <g clip-path="url(#key)">
    <rect width="\(left)" height="27" fill="\(Palette.ink)"/>
    <rect x="\(left)" width="\(right)" height="27" fill="\(Palette.skirt)"/>
    </g>
    <path d="M\(left) 0H7A7 7 0 0 0 0 7V17A7 7 0 0 0 7 24H\(left)Z" fill="\(Palette.bar)"/>
    <path d="M\(left) 1H\(total - 7)A6 6 0 0 1 \(total - 1) 7V17A6 6 0 0 1 \(total - 7) 23H\(left)Z" fill="\(Palette.face)"/>
    <g font-family="-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif" font-size="11.5" font-weight="600">
    \(text(name, x: padding, fill: Palette.face))
    \(text(value, x: left + padding, fill: Palette.ink))
    </g>
    </svg>

    """
}

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: make-assets.swift <docs/assets>\n".utf8))
    exit(1)
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let files = [
    "logo-light.svg": logo(letters: Palette.ink),
    "logo-dark.svg": logo(letters: Palette.face),
    "badges/platform.svg": badge("macOS 26+", "Apple Silicon"),
    "badges/swift.svg": badge("Swift", "6"),
    "badges/network.svg": badge("network entitlement", "none"),
    "badges/telemetry.svg": badge("telemetry", "none"),
    "badges/license.svg": badge("license", "Apache 2.0"),
    "badges/status.svg": badge("status", "early development"),
]
for (name, svg) in files {
    try Data(svg.utf8).write(to: folder.appending(path: name))
}
print("wrote \(files.count) files to \(folder.path)")
