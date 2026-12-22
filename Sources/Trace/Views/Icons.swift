import AppKit
import SwiftUI
import TraceCore
import UniformTypeIdentifiers

/// The real icon of an app, looked up by bundle identifier. An app that is
/// not on this Mac gets a tile with its first letter.
struct AppIcon: View {
    let bundleID: String
    var size: CGFloat = 20

    private static var cache: [String: NSImage?] = [:]

    var body: some View {
        if let image = Self.installed(bundleID) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            // App icons leave a margin inside their square; so does the tile.
            LetterTile(name: RuleCondition(field: .app, op: .equals, value: bundleID).shortValue, key: bundleID, size: size * 0.84)
                .frame(width: size, height: size)
        }
    }

    static func installed(_ bundleID: String) -> NSImage? {
        if let known = cache[bundleID] { return known }
        var image: NSImage?
        if bundleID == ActivityEvent.offlineBundleID {
            let looks = NSImage.SymbolConfiguration(pointSize: 40, weight: .regular)
                .applying(.init(hierarchicalColor: .secondaryLabelColor))
            image = NSImage(systemSymbolName: "figure.walk.circle", accessibilityDescription: nil)?.withSymbolConfiguration(looks)
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            image = NSWorkspace.shared.icon(forFile: url.path)
        }
        cache[bundleID] = .some(image)
        return image
    }
}

/// A site, by its first letter. Trace never fetches anything from the
/// network, so the site's own icon is out of reach.
struct SiteIcon: View {
    let host: String
    var size: CGFloat = 22

    /// "docs.google.com" goes by google, "bbc.co.uk" by bbc.
    static func name(_ host: String) -> String {
        var parts = host.split(separator: ".").map(String.init)
        guard parts.count > 1, !parts.allSatisfy({ $0.allSatisfy(\.isNumber) }) else { return host }
        parts.removeLast()
        if parts.count > 1, let last = parts.last, ["co", "com", "net", "org", "gov", "edu", "ac"].contains(last) { parts.removeLast() }
        return parts.last ?? host
    }

    var body: some View { LetterTile(name: Self.name(host), key: Self.name(host), size: size) }
}

struct FileIcon: View {
    let path: String
    var size: CGFloat = 22

    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(for: UTType(filenameExtension: (path as NSString).pathExtension) ?? .data))
            .resizable().frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// One letter on a coloured tile. The same thing always has the same colour.
struct LetterTile: View {
    let name: String
    let key: String
    let size: CGFloat

    /// All dark enough for white letters.
    private static let colors: [UInt32] = [0x3A5BA9, 0x2F7D5B, 0xA8443B, 0x7A4FA3, 0x8A5A17, 0x1F7580, 0xA03E72, 0x4D5B6B, 0x5B6E1E, 0x6B4A3A]

    static func color(_ key: String) -> Color {
        // Swift's own hash differs from one launch to the next.
        let hash = key.lowercased().utf8.reduce(UInt64(5381)) { ($0 &* 33) ^ UInt64($1) }
        return Color(rgb: colors[Int(hash % UInt64(colors.count))])
    }

    static func letter(_ name: String) -> String {
        String(name.first { $0.isLetter || $0.isNumber } ?? "•").uppercased()
    }

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            .fill(Self.color(key).gradient)
            .frame(width: size, height: size)
            .overlay {
                Text(Self.letter(name))
                    .font(.system(size: size * 0.56, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}
