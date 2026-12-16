import AppKit
import Combine
import Photos
import SwiftUI
import WebKit

/// The measure of the smoothness of the page. KL_PERF=1 starts it.
/// KL_NATIVE=1 measures the native view. Without it, the measure uses the review page.
/// The page scrolls from the top to the bottom and back at a steady speed. Then the pointer zoom of the small photos runs.
/// Last, a pinch in the middle of the page changes the size of the small photos from the stored size to 140 points (or 64 points) and back in 2 s.
/// The measure writes the frame times to the standard error and quits.
enum PerfProbe {
    static let on = ProcessInfo.processInfo.environment["KL_PERF"] != nil
    /// Tells a small photo to zoom as if the pointer comes on it (true) or leaves it (false).
    static let hover = PassthroughSubject<(String, Bool), Never>()
    /// The places of the small photos. The time line sets it.
    nonisolated(unsafe) static weak var frames: PhotoFrames?
    /// Sets the size of the small photos as a pinch does. Nil ends the pinch and keeps the stored size.
    static let pinch = PassthroughSubject<Double?, Never>()
    /// Gives the distance of the anchor photo of a pinch from its place under the pinch point. The time line sets it.
    nonisolated(unsafe) static var drift: (() -> CGFloat?)?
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

/// The frame times of one part of the measure.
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
        // The page is the scroll view with the highest content. The strips are scroll views too.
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
            if stats[3].times.count == 2 { prepareStrips(); return }
            if stats[3].times.count == 3 { return }
            if pinchStart == 0 { pinchStart = now }
            var t = now - pinchStart
            if pinchRounds > 1, t >= 2 { pinchRounds -= 1; pinchStart = now; t = 0 }
            if t >= 2 { measureStrips() }
            // The last frame of the pinch has the stored size again. Thus the end of the pinch shows only the jump of the last layout.
            if t >= 2, !pinchBack { pinchBack = true; PerfProbe.pinch.send(UserDefaults.standard.object(forKey: "thumbSize") as? Double ?? 64); return }
            if t >= 2 { PerfProbe.pinch.send(nil); phase = 4; return }
            let f = t < 1 ? t : 2 - t
            measureStrips()
            // The pinch starts at the stored size, so that its first frame does not jump. KL_PERF_TO sets the other size.
            // KL_PERF_FROM starts at another size. Then the first frame jumps, and the end of the pinch jumps back.
            let base = Double(ProcessInfo.processInfo.environment["KL_PERF_FROM"] ?? "") ?? UserDefaults.standard.object(forKey: "thumbSize") as? Double ?? 64
            let to = Double(ProcessInfo.processInfo.environment["KL_PERF_TO"] ?? "") ?? (base < 110 ? 140 : 64)
            PerfProbe.pinch.send(base + (to - base) * f)
            if watches.isEmpty { measureStrips() }
        case 4:
            // The new layout at the end of the pinch.
            stats[4].times.append(dt)
            if let d = PerfProbe.drift?() { maxDrift = max(maxDrift, abs(d)) }
            measureStrips()
            if now - pinchStart >= 2.5 { finish() }
        default: break
        }
    }

    /// The visible strips during the pinch: the photo at the visible left edge at the start, and the measures.
    struct StripWatch {
        let strip: StripFrame
        let photo: String
        let unit: CGFloat
        let start: String
        var worst: CGFloat = 0
        var clamped = 0
        var frames = 0
        var lastX: CGFloat?
        var endShift: CGFloat = 0
    }
    var watches: [StripWatch] = []
    var focusX: CGFloat = 0

    /// Sets the pinch point and the scroll of the visible strips before the pinch.
    /// KL_PERF_X is the place of the pinch point as a part of the page width (default 0.5).
    /// KL_PERF_STRIPS=1 scrolls the scrollable strips in turn to the start, the middle and the end.
    func prepareStrips() {
        guard let frames = PerfProbe.frames else { return }
        let fx = Double(ProcessInfo.processInfo.environment["KL_PERF_X"] ?? "") ?? 0.5
        focusX = frames.page.minX + fx * frames.page.width
        frames.pointer = CGPoint(x: focusX, y: frames.page.midY)
        guard ProcessInfo.processInfo.environment["KL_PERF_STRIPS"] != nil else { return }
        var seen = Set<ObjectIdentifier>()
        var i = 0
        for s in visibleStrips(frames) where s.maxOffset > 0 && seen.insert(ObjectIdentifier(s)).inserted {
            s.scrollTo([0, s.maxOffset / 2, s.maxOffset][i % 3])
            i += 1
        }
    }

    func visibleStrips(_ frames: PhotoFrames) -> [StripFrame] {
        var seen = Set<ObjectIdentifier>()
        return frames.strips.values.filter { s in
            let r = frames.toTimeline(s.rect)
            return r.maxY > frames.page.minY && r.minY < frames.page.maxY && seen.insert(ObjectIdentifier(s)).inserted
        }.sorted { $0.rect.minY < $1.rect.minY }
    }

    /// Measures the distance of the photo at the visible left edge from the left edge in each visible strip.
    /// A strip at the start or the end of its scroll cannot keep the photo in place. The measure counts these frames apart.
    func measureStrips() {
        guard let frames = PerfProbe.frames else { return }
        if watches.isEmpty {
            for s in visibleStrips(frames) {
                // The photo at the visible left edge, or the nearest photo.
                var near: (photo: String, place: CGRect, d: CGFloat)?
                for (photo, place) in s.places {
                    let d = max(place.minX - s.offset, 0, s.offset - place.maxX)
                    if d < near?.d ?? .infinity { near = (photo, place, d) }
                }
                guard let n = near, frames.frame(n.photo) != nil else { continue }
                let at = s.contentWidth <= frames.toTimeline(s.rect).width + 0.5 ? "fits" : s.offset < 0.5 ? "start" : s.offset > s.maxOffset - 0.5 ? "end" : "middle"
                watches.append(StripWatch(strip: s, photo: n.photo, unit: (s.offset - n.place.minX) / max(n.place.width, 1), start: at))
            }
            return
        }
        for i in watches.indices {
            let w = watches[i]
            guard let r = frames.frame(w.photo) else { continue }
            let x = r.minX + w.unit * r.width
            let s = w.strip
            if phase == 4 {
                if let l = w.lastX { watches[i].endShift = max(w.endShift, abs(x - l)) }
                continue
            }
            watches[i].lastX = x
            watches[i].frames += 1
            if s.offset < 0.5 || s.offset > s.maxOffset - 0.5 { watches[i].clamped += 1; continue }
            watches[i].worst = max(w.worst, abs(x - frames.toTimeline(s.rect).minX))
        }
    }

    func stripReport() -> String {
        watches.map { w in
            String(format: "strip y %.0f, %d photos, start %@: drift %.1f pt in %d free frames, %d frames at an end, end shift %.1f pt, offset %.0f of %.0f\n",
                   w.strip.rect.minY, w.strip.places.count, w.start, w.worst, w.frames - w.clamped, w.clamped, w.endShift, w.strip.offset, w.strip.maxOffset)
        }.joined()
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
             + stripReport()
             + "photos access \(PHPhotoLibrary.authorizationStatus(for: .readWrite).rawValue)\n")
    }
}

extension App {
    /// Runs the measure and quits. The page gets some seconds for the photos first.
    func runPerf() {
        let wait = Double(ProcessInfo.processInfo.environment["KL_WAIT"] ?? "") ?? 6
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            let finish: (String) -> Void = { text in
                FileHandle.standardError.write(text.data(using: .utf8)!)
                NSApp.terminate(nil)
            }
            if self.showsNative {
                let p = NativePerf(view: self.nativeView, done: finish)
                self.perf = p
                p.start()
            } else {
                self.webPerf(finish)
            }
        }
    }

    /// Scrolls the review page with requestAnimationFrame and keeps the time of each frame.
    func webPerf(_ finish: @escaping (String) -> Void) {
        let speed = Double(ProcessInfo.processInfo.environment["KL_PERF_SPEED"] ?? "") ?? 1500
        let js = """
        return await new Promise(done => {
          const el = document.scrollingElement, max = el.scrollHeight - innerHeight;
          const t = [[], []]; let phase = 0, last = 0, y = 0;
          function tick(now) {
            if (last) {
              const dt = (now - last) / 1000; t[phase].push(dt);
              y = Math.min(max, Math.max(0, y + (phase ? -1 : 1) * \(speed) * dt)); el.scrollTop = y;
              if (!phase && y >= max) phase = 1;
              else if (phase && y <= 0) { done(JSON.stringify({h: el.scrollHeight, t})); return; }
            }
            last = now; requestAnimationFrame(tick);
          }
          requestAnimationFrame(tick);
        });
        """
        web.callAsyncJavaScript(js, arguments: [:], in: nil, in: .page) { r in
            guard case .success(let v) = r, let s = v as? String, let d = s.data(using: .utf8),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let t = o["t"] as? [[Double]] else {
                finish("perf web: no result \(r)\n"); return
            }
            finish(String(format: "perf web: page %.0f px, speed %.0f px/s\n", o["h"] as? Double ?? 0, speed)
                   + FrameStats(times: t[0]).report("scroll down") + FrameStats(times: t[1]).report("scroll up"))
        }
    }
}
