import AppKit
import SwiftUI

/// The accent colour of the app. The review page uses the same colour.
extension Color {
    static let accentOrange = Color(red: 1, green: 0.42, blue: 0.29)
    /// The background of the page: white or dark green grey.
    static let page = pair(0xffffff, 0x1d211b)
    /// The side bar of the decades, and its selected decade.
    static let rail = pair(0xe9ecf1, 0x161914), railSelection = pair(0xffffff, 0x30362d)
    /// The side bar of the loose photos.
    static let looseBar = pair(0xf4f5f8, 0x262b24)
    /// The lines between the parts of the window, and the line below the title of a decade.
    static let edge = pair(0xdcdfe6, 0x373c34), rule = pair(0xc9ced7, 0x4a5146)
    /// The menus and the search field of the headers.
    static let control = pair(0xe8ebf0, 0x343a31)
    /// A control that filters the albums, and the found part of a name.
    static let active = pair(0xffe0d6, 0x5a2c1f), activeText = pair(0x6d210d, 0xffe3da)
    /// The bars of a decade: the photos in albums and the loose photos.
    static let albumBar = pair(0x4a5361, 0xa9b0a2), looseBarMark = pair(0xff7a55, 0xff6b4a)

    /// A colour for the light look and a colour for the dark look.
    private static func pair(_ light: Int, _ dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let c = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: Double(c >> 16) / 255, green: Double(c >> 8 & 255) / 255, blue: Double(c & 255) / 255, alpha: 1)
        })
    }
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
