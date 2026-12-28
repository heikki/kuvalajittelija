import AppKit
import SwiftUI

/// The accent colour of the app. The review page uses the same colour.
extension Color {
    static let accentOrange = Color(red: 1, green: 0.42, blue: 0.29)
    /// The background of the page, as on the review page: warm light grey or dark green grey.
    static let page = Color(nsColor: NSColor(name: "page") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0x1d / 255, green: 0x21 / 255, blue: 0x1b / 255, alpha: 1)
            : NSColor(srgbRed: 0xf6 / 255, green: 0xf4 / 255, blue: 0xf0 / 255, alpha: 1)
    })
}

/// The size of the text, as a multiple of the normal size. Näytä › Suurenna tekstiä changes it.
extension EnvironmentValues {
    @Entry var textScale: Double = 1
}

/// Makes a change without animation, also inside an animated change.
func withoutAnimation<Result>(_ change: () throws -> Result) rethrows -> Result {
    var t = Transaction()
    t.disablesAnimations = true
    return try withTransaction(t, change)
}

extension Font {
    /// A system font at a size of the review page, multiplied by the text scale.
    static func scaled(_ size: Double, _ weight: Font.Weight = .regular, _ scale: Double) -> Font {
        .system(size: size * scale, weight: weight)
    }
}

/// Finds the scroll view around a view, so that a pinch can scroll the page, the side bar or a strip at once.
/// The scroll goes past SwiftUI, so the views in the scroll view do not make their bodies again.
/// The view gives a function that finds the scroll view. The function gives nil after the view goes away.
struct ScrollViewAccess: NSViewRepresentable {
    let found: (@escaping () -> NSScrollView?) -> Void

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        found { [weak v] in v?.enclosingScrollView }
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

extension NSScrollView {
    /// Scrolls at once to an offset. A missing value keeps the offset of its axis. The offset stays in the content.
    /// The content is the width or the height that the next layout gives to the content. Without it, the content has its size of now.
    func scrollAtOnce(x: CGFloat? = nil, y: CGFloat? = nil, content: CGFloat? = nil) {
        let clip = contentView
        let now = documentView?.frame.size ?? .zero
        let width = x == nil ? now.width : content ?? now.width, height = y == nil ? now.height : content ?? now.height
        let maxX = max(0, width - clip.bounds.width), maxY = max(0, height - clip.bounds.height)
        let p = NSPoint(x: min(max(0, x ?? clip.bounds.minX), maxX), y: min(max(0, y ?? clip.bounds.minY), maxY))
        clip.scroll(to: p)
        reflectScrolledClipView(clip)
    }
}
