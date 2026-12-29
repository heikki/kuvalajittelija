import AppKit
import Combine
import Photos
import SwiftUI

/// The measure of the smoothness of the time line. KL_PERF=1 starts it.
/// The page scrolls from the top to the bottom and back at a steady speed. Then the pointer zoom of the small photos runs.
/// Last, a pinch in the middle of the page changes the size of the small photos from the stored size to 140 points (or 64 points) and back in 2 s.
/// The measure writes the frame times to the standard error and quits.
enum PerfProbe {
    static let on = ProcessInfo.processInfo.environment["KL_PERF"] != nil
    /// Tells a small photo to zoom as if the pointer comes on it (true) or leaves it (false).
    static let hover = PassthroughSubject<(String, Bool), Never>()
    /// The places of the small photos. The time line sets it.
    static weak var frames: PhotoFrames?
    /// Sets the size of the small photos as a pinch does. Nil ends the pinch and keeps the stored size.
    static let pinch = PassthroughSubject<Double?, Never>()
    /// Gives the distance of the anchor photo of a pinch from its place under the pinch point. The time line sets it.
    static var drift: (() -> CGFloat?)?
    /// True when the pinch of the measure is over the side bar of the loose photos. KL_PERF_SIDEBAR=1 sets it.
    static let sidebar = ProcessInfo.processInfo.environment["KL_PERF_SIDEBAR"] != nil
    /// The key of the stored size that the pinch of the measure changes.
    static var defaultSize: Double { sidebar ? LooseSidebar.defaultSize : 128 }
    static var sizeKey: String { sidebar ? LooseSidebar.sizeKey : TimelineView.sizeKey }
}

extension View {
    /// Lets the measure zoom a small photo. The view does not change when the measure is off.
    @ViewBuilder func perfHover(_ photo: String, _ zoom: @escaping (Bool) -> Void) -> some View {
        if PerfProbe.on {
            onReceive(PerfProbe.hover) { p, inside in if p == photo { zoom(inside) } }
        } else {
            self
        }
    }
}

extension View {
    /// Lets the measure pinch the page. The view does not change when the measure is off.
    @ViewBuilder func perfPinch(_ set: @escaping (Double?) -> Void) -> some View {
        if PerfProbe.on {
            onReceive(PerfProbe.pinch, perform: set)
        } else {
            self
        }
    }
}

struct FrameStats {
    var times: [Double] = []

    func report(_ name: String) -> String {
        guard !times.isEmpty else { return "\(name): no frames\n" }
        let sorted = times.sorted()
        let median = sorted[sorted.count / 2]
        let over16 = times.filter { $0 > 1 / 60.0 + 0.0005 }.count
        let over33 = times.filter { $0 > 1 / 30.0 + 0.0005 }.count
        let late = times.filter { $0 > median * 1.5 }.count
        let p99 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.99))]
        let total = times.reduce(0, +)
        return String(format: "%@: %d frames in %.2f s, median %.1f ms, p99 %.1f ms, worst %.1f ms, over 16.7 ms %d, over 33 ms %d, over 1.5 × median %d\n",
                      name, times.count, total, median * 1000, p99 * 1000, sorted.last! * 1000, over16, over33, late)
    }
}

/// Scrolls the native view with the display link and keeps the time of each frame.
@MainActor
final class NativePerf: NSObject {
    let view: NSView
    let done: (String) -> Void
    var scroll: NSScrollView!
    var link: CADisplayLink?
    var last: CFTimeInterval = 0
    var phase = 0
    var stats = [FrameStats(), FrameStats(), FrameStats(), FrameStats(), FrameStats()]
    /// The main thread work of each frame: from the display link call until the run loop waits again.
    var busy = [FrameStats(), FrameStats(), FrameStats(), FrameStats(), FrameStats()]
    var tickStart: CFTimeInterval?
    var observer: CFRunLoopObserver?
    /// The scroll speed in points per second.
    let speed: CGFloat = Double(ProcessInfo.processInfo.environment["KL_PERF_SPEED"] ?? "") ?? 1500
    var hoverList: [String] = []
    var hoverStart: CFTimeInterval = 0
    var hoverIndex = -1
    var pinchStart: CFTimeInterval = 0
    /// The largest distance of the anchor photo from the pinch point after a frame of the pinch.
    var maxDrift: CGFloat = 0
    var startHeight: CGFloat = 0
    var pinchRounds = 1
    var pinchBack = false

    init(view: NSView, done: @escaping (String) -> Void) {
        self.view = view
        self.done = done
    }

    func start() {
        // The page is the scroll view with the highest content. The side bars are scroll views too.
        var best: NSScrollView?
        func walk(_ v: NSView) {
            if let s = v as? NSScrollView, (s.documentView?.frame.height ?? 0) > (best?.documentView?.frame.height ?? 0) { best = s }
            v.subviews.forEach(walk)
        }
        walk(view)
        guard let best else { done("perf: no scroll view\n"); return }
        scroll = best
        startHeight = best.documentView?.frame.height ?? 0
        let o = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, Int.max) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, let t = self.tickStart else { return }
                if self.phase < 5 { self.busy[self.phase].times.append(CACurrentMediaTime() - t) }
                self.tickStart = nil
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), o, .commonModes)
        observer = o
        // KL_PERF=pinch measures only the pinch, five times.
        if ProcessInfo.processInfo.environment["KL_PERF"] == "pinch" { phase = 3; pinchRounds = 5 }
        let l = view.displayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc func tick(_ l: CADisplayLink) {
        let now = l.timestamp
        tickStart = CACurrentMediaTime()
        defer { last = now }
        guard last > 0 else { return }
        let dt = now - last
        let clip = scroll.contentView
        let maxY = (scroll.documentView?.frame.height ?? 0) - clip.bounds.height
        switch phase {
        case 0, 1:
            stats[phase].times.append(dt)
            var y = clip.bounds.origin.y + (phase == 0 ? 1 : -1) * speed * dt
            y = min(max(0, y), maxY)
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
            scroll.reflectScrolledClipView(clip)
            if phase == 0, y >= maxY { phase = 1; }
            if phase == 1, y <= 0 { phase = 2; startHover() }
        case 2:
            stats[2].times.append(dt)
            // The pointer stays on each photo for 0.35 s, as on a slow pass along a row.
            let i = Int((now - hoverStart) / 0.35)
            if i != hoverIndex {
                if hoverIndex >= 0, hoverIndex < hoverList.count { PerfProbe.hover.send((hoverList[hoverIndex], false)) }
                hoverIndex = i
                if i < hoverList.count { PerfProbe.hover.send((hoverList[i], true)) } else { phase = 3 }
            }
        case 3:
            stats[3].times.append(dt)
            if let d = PerfProbe.drift?() { maxDrift = max(maxDrift, abs(d)) }
            // The size goes from the stored size to the other size in 1 s and back in 1 s.
            // The pinch starts in the middle of the page, one frame after the scroll. At the top, the page cannot scroll up to keep the photo in place.
            if stats[3].times.count == 1 {
                let fy = Double(ProcessInfo.processInfo.environment["KL_PERF_Y"] ?? "") ?? 0.5
                clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: maxY * fy))
                scroll.reflectScrolledClipView(clip)
                return
            }
            if stats[3].times.count == 2 { preparePinch(); return }
            if stats[3].times.count == 3 { return }
            if pinchStart == 0 { pinchStart = now }
            var t = now - pinchStart
            if pinchRounds > 1, t >= 2 { pinchRounds -= 1; pinchStart = now; t = 0 }
            // The last frame of the pinch has the stored size again. Thus the end of the pinch shows only the jump of the last layout.
            if t >= 2, !pinchBack { pinchBack = true; PerfProbe.pinch.send(UserDefaults.standard.object(forKey: PerfProbe.sizeKey) as? Double ?? PerfProbe.defaultSize); return }
            if t >= 2 { PerfProbe.pinch.send(nil); phase = 4; return }
            let f = t < 1 ? t : 2 - t
            // The pinch starts at the stored size, so that its first frame does not jump. KL_PERF_TO sets the other size.
            // KL_PERF_FROM starts at another size. Then the first frame jumps, and the end of the pinch jumps back.
            let base = Double(ProcessInfo.processInfo.environment["KL_PERF_FROM"] ?? "") ?? UserDefaults.standard.object(forKey: PerfProbe.sizeKey) as? Double ?? PerfProbe.defaultSize
            let to = Double(ProcessInfo.processInfo.environment["KL_PERF_TO"] ?? "") ?? (base < 110 ? 140 : 64)
            PerfProbe.pinch.send(base + (to - base) * f)
        case 4:
            // The new layout at the end of the pinch.
            stats[4].times.append(dt)
            if let d = PerfProbe.drift?() { maxDrift = max(maxDrift, abs(d)) }
            if now - pinchStart >= 2.5 { finish() }
        default: break
        }
    }

    /// Sets the pinch point before the pinch. KL_PERF_X is its place as a part of the page width (default 0.5).
    func preparePinch() {
        guard let frames = PerfProbe.frames else { return }
        let fx = Double(ProcessInfo.processInfo.environment["KL_PERF_X"] ?? "") ?? 0.5
        frames.pointer = CGPoint(x: frames.page.minX + fx * frames.page.width, y: frames.page.midY)
        if PerfProbe.sidebar { frames.pointer = CGPoint(x: frames.sidebar.midX, y: frames.sidebar.midY) }
    }

    /// Picks the visible small photos for the zoom, from the top left.
    func startHover() {
        let frames = PerfProbe.frames
        let page = frames?.page ?? .zero
        let places = (frames?.strips.keys).map(Array.init)?.compactMap { p in frames?.frame(p).map { (p, $0) } } ?? []
        hoverList = places.filter { page.contains($0.1) }
            .sorted { ($0.1.minY, $0.1.minX) < ($1.1.minY, $1.1.minX) }
            .prefix(24).map(\.0)
        hoverStart = last
    }

    func finish() {
        link?.invalidate()
        link = nil
        phase = 5
        let h = scroll.documentView?.frame.height ?? 0
        done(String(format: "perf native: page %.0f pt (%.0f pt at the start), speed %.0f pt/s, %d photos zoom\n", h, startHeight, speed, hoverList.count)
             + stats[0].report("scroll down") + stats[1].report("scroll up") + stats[2].report("zoom") + stats[3].report("pinch") + stats[4].report("pinch end")
             + busy[0].report("work down") + busy[1].report("work up") + busy[2].report("work zoom") + busy[3].report("work pinch") + busy[4].report("work pinch end")
             + String(format: "pinch anchor drift: worst %.1f pt\n", maxDrift)
             + "photos access \(PHPhotoLibrary.authorizationStatus(for: .readWrite).rawValue)\n")
    }
}

extension AppModel {
    /// Runs the measure and quits. The view gets some seconds for the photos first.
    func runPerf() {
        let wait = Double(ProcessInfo.processInfo.environment["KL_WAIT"] ?? "") ?? 6
        Task {
            try? await Task.sleep(for: .seconds(wait))
            let finish: (String) -> Void = { text in
                FileHandle.standardError.write(text.data(using: .utf8)!)
                NSApp.terminate(nil)
            }
            let p = NativePerf(view: self.window?.contentView ?? NSView(), done: finish)
            self.perf = p
            p.start()
        }
    }
}
