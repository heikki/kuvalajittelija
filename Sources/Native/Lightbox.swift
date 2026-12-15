import AppKit
import SwiftUI

extension EnvironmentValues {
    /// The namespace of the flight of a photo between its small copy and the lightbox.
    @Entry var photoNamespace: Namespace.ID? = nil
}

extension View {
    /// Joins the view to the flight of a photo, when the view is in a namespace.
    @ViewBuilder
    func flight(_ photo: String, _ ns: Namespace.ID?) -> some View {
        if let ns { matchedGeometryEffect(id: photo, in: ns) } else { self }
    }
}

/// A large view of one photo over the page. The photo flies from its small copy and back.
/// The arrow keys show the other photos of the same album or loose photo block.
struct Lightbox: View {
    let store: Store
    let ui: TimelineState
    let images: PhotoImages
    /// Closes the lightbox. The caller first scrolls the page so that the small copy is in view.
    let close: () -> Void
    @Environment(\.photoNamespace) private var ns
    @Environment(\.textScale) private var scale
    @State private var big: NSImage?
    @State private var moving = false
    @FocusState private var focused: Bool

    var body: some View {
        if let photo = ui.lightbox {
            ZStack {
                Rectangle()
                    .fill(.black.opacity(0.85))
                    .background(.ultraThinMaterial)
                    .ignoresSafeArea()
                    .onTapGesture { if moving { moving = false } else { close() } }
                    .transition(.opacity)
                VStack(spacing: 10) {
                    photoView(photo)
                    Text(title(photo))
                        .font(.scaled(15, .regular, scale))
                        .foregroundStyle(.white)
                    Text(caption(photo))
                        .font(.scaled(17, .regular, scale).italic())
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 700 * scale)
                    if moving {
                        MovePicker(photo: photo, store: store) { moving = false; close() }
                            .frame(width: 480 * scale)
                    } else {
                        Button("Siirrä albumiin…") { moving = true }
                            .keyboardShortcut("m", modifiers: [])
                    }
                }
                .padding(24)
                .transition(.opacity)
            }
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onAppear { focused = true }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .home, .end, .escape]) { press in
                key(press, photo) ? .handled : .ignored
            }
            .task(id: "\(images.generation)/\(photo)") {
                big = nil
                big = await images.image(photo, points: 1000)
            }
        }
    }

    /// The photo, as large as the window lets it be, with its own shape.
    func photoView(_ photo: String) -> some View {
        GeometryReader { geo in
            let image = big ?? images.anyCached(photo)
            let fit = Self.fit(image?.size ?? CGSize(width: 3, height: 2), in: geo.size)
            Group {
                if let image {
                    Image(nsImage: image).resizable().interpolation(.high)
                } else {
                    Rectangle().fill(.quaternary)
                }
            }
            .frame(width: fit.width, height: fit.height)
            .flight(photo, ns)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
            .onTapGesture { if !moving { close() } }
        }
    }

    static func fit(_ s: CGSize, in box: CGSize) -> CGSize {
        guard s.width > 0, s.height > 0, box.width > 0, box.height > 0 else { return .zero }
        let k = min(box.width / s.width, box.height / s.height)
        return CGSize(width: s.width * k, height: s.height * k)
    }

    // MARK: Texts

    /// The album of the photo and its place in it, for example "Juhannus · 3/12".
    func title(_ photo: String) -> String {
        let sorting = store.sorting
        let place = sorting.place(of: photo)
        var t: String
        if place == loosePlace {
            let d = Sorting.decade(sorting.estimate(photo))
            let hasYears = store.timeline.first { $0.decade == d }.map { !$0.years.isEmpty } ?? false
            t = (hasYears ? "Muut " : "") + "\(d)-luvun kuvat"
        } else {
            t = sorting.name(of: place)
        }
        let seq = ui.sequence(of: photo, store)
        if seq.count > 1, let i = seq.firstIndex(of: photo) { t += " · \(i + 1)/\(seq.count)" }
        return t
    }

    /// The year and the caption. An album gives its year. A loose photo gives the year of the user, of its caption, or an estimate.
    func caption(_ photo: String) -> String {
        let sorting = store.sorting
        let place = sorting.place(of: photo)
        let year: String
        if place != loosePlace, let album = sorting.albums.first(where: { $0.key == place }) {
            let t = sorting.yearText(of: place, photos: album.photos)
            year = t.isEmpty ? "n. \(sorting.estimate(album: place, photos: album.photos))" : t
        } else if let y = store.state.years[photo] {
            year = String(y)
        } else if let d = sorting.captionDate(of: photo) {
            year = d.text
        } else {
            year = "n. \(sorting.estimate(photo))"
        }
        let cap = (store.data.captions[photo] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return cap.isEmpty || cap == year ? year : "\(year) · “\(cap)”"
    }

    // MARK: Keys

    /// Arrow: one photo. Shift and arrow: ten photos. Home and End: the first and the last photo.
    /// Option and arrow: move the photo one place in its album. Escape: close.
    func key(_ press: KeyPress, _ photo: String) -> Bool {
        if press.key == .escape {
            if moving { moving = false } else { close() }
            return true
        }
        guard !moving else { return false }
        let seq = ui.sequence(of: photo, store)
        guard let i = seq.firstIndex(of: photo) else { return false }
        let place = store.sorting.place(of: photo)
        if press.modifiers.contains(.option), press.key == .leftArrow || press.key == .rightArrow {
            guard place != loosePlace else { return true }
            let t = i + (press.key == .rightArrow ? 1 : -1)
            guard t >= 0, t < seq.count else { return true }
            var order = seq
            order.remove(at: i)
            order.insert(photo, at: t)
            store.perform("Järjestyksen muutos") { store.reorder(album: place, order) }
            return true
        }
        var j = i
        switch press.key {
        case .leftArrow: j = max(0, i - (press.modifiers.contains(.shift) ? 10 : 1))
        case .rightArrow: j = min(seq.count - 1, i + (press.modifiers.contains(.shift) ? 10 : 1))
        case .home: j = 0
        case .end: j = seq.count - 1
        default: return false
        }
        if j != i { ui.lightbox = seq[j] }
        return true
    }
}

/// A search field and a list of albums. The choice moves the photo to that album, to a new album or to the loose photos.
struct MovePicker: View {
    let photo: String
    let store: Store
    let done: () -> Void
    @Environment(\.textScale) private var scale
    @State private var query = ""
    @FocusState private var focused: Bool

    struct Option: Identifiable {
        let id: String
        let text: String
    }

    var options: [Option] {
        let sorting = store.sorting
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var list = sorting.sortedAlbums().map { a -> Option in
            let y = sorting.yearText(of: a.key, photos: a.photos)
            let year = y.isEmpty ? "n. \(sorting.estimate(album: a.key, photos: a.photos))" : y
            return Option(id: a.key, text: "\(year) · \(sorting.name(of: a.key)) (\(a.photos.count))")
        }
        if !q.isEmpty {
            list = list.filter { $0.text.localizedCaseInsensitiveContains(q) }
            list.append(Option(id: newAlbumPrefix + q, text: "Uusi albumi: \(q)"))
        }
        list.append(Option(id: loosePlace, text: "Ei albumia (irtokuva)"))
        return list
    }

    var body: some View {
        let now = store.sorting.place(of: photo)
        VStack(spacing: 6) {
            TextField("Hae albumia, esim. rippi", text: $query)
                .textFieldStyle(.roundedBorder)
                .font(.scaled(16, .regular, scale))
                .focused($focused)
                .onAppear { focused = true }
                .onSubmit { if let first = options.first { choose(first.id) } }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(options) { o in
                        Button { choose(o.id) } label: {
                            Text(o.text)
                                .font(.scaled(13, .regular, scale))
                                .fontWeight(o.id == now ? .bold : .regular)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(4)
            }
            .frame(maxHeight: 260)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .windowBackgroundColor)))
        }
    }

    func choose(_ key: String) {
        let now = store.sorting.place(of: photo)
        if key.hasPrefix(newAlbumPrefix), store.sorting.albums.first(where: { $0.key == key }) == nil {
            store.perform("Uusi albumi") { store.newAlbum([photo], name: String(key.dropFirst(newAlbumPrefix.count))) }
        } else if key == loosePlace {
            if now != loosePlace { store.perform("Poisto albumista") { store.move(photo, to: loosePlace) } }
        } else if key != now {
            store.perform("Siirto albumiin") { store.add(photo, to: key) }
        }
        done()
    }
}
