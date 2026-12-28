import AppKit

/// Makes a test copy of the app easy to tell from the installed app: another title, and an orange ribbon on the icon.
/// The bundle, its identifier and its signature stay the same, because the permission for Photos depends on them.
enum TestMark {
    /// The places of the installed app.
    private static let installed = [NSHomeDirectory() + "/Applications/Kuvalajittelija.app", "/Applications/Kuvalajittelija.app"]
    /// True for an app in any other place, for example the build folder, and for each run with a test switch.
    static let on = !installed.contains(Bundle.main.bundleURL.resolvingSymlinksInPath().path)
        || ProcessInfo.processInfo.environment.keys.contains { $0.hasPrefix("KL_") }
    static let title = on ? "Kuvalajittelija (testi)" : "Kuvalajittelija"
    private static let ribbon = NSColor(srgbRed: 1, green: 0.55, blue: 0.05, alpha: 1)

    /// Puts the ribbon on the icon in the Dock and in the app switcher, until the app quits.
    static func markIcon() {
        guard on, let icon = NSApp.applicationIconImage else { return }
        NSApp.applicationIconImage = marked(icon)
    }

    private static func marked(_ icon: NSImage) -> NSImage {
        let side = 1024.0
        return NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            icon.draw(in: rect)
            // Draw only on the icon itself. Its corners stay round.
            NSGraphicsContext.current?.compositingOperation = .sourceAtop
            let turn = NSAffineTransform()
            turn.translateX(by: side * 0.71, yBy: side * 0.71)
            turn.rotate(byDegrees: -45)
            turn.concat()
            ribbon.setFill()
            NSRect(x: -side, y: -side * 0.1, width: side * 2, height: side * 0.2).fill(using: .sourceAtop)
            let text = NSAttributedString(string: "TESTI", attributes: [
                .font: NSFont.systemFont(ofSize: side * 0.165, weight: .heavy), .foregroundColor: NSColor(white: 0.08, alpha: 1),
            ])
            let size = text.size()
            text.draw(at: NSPoint(x: -size.width / 2, y: -size.height / 2))
            return true
        }
    }
}
