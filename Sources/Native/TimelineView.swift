import SwiftUI

/// The accent colour of the app. The review page uses the same colour.
extension Color {
    static let accentOrange = Color(red: 1, green: 0.42, blue: 0.29)
}

/// The native view of the sorting: a time line by decades and years.
/// This version only shows the albums. The changes come in later versions.
struct TimelineView: View {
    let store: Store
    let images: PhotoImages
    @AppStorage("thumbSize") private var thumbSize: Double = 64
    /// The open album and the open loose photo block. One of each can be open at a time.
    /// The Command Line Tools have no plugin for the State macro of macOS 27.
    /// Thus the view keeps the State values without the macro.
    private var openAlbumState = State<String?>(initialValue: nil)
    private var openLooseState = State<Int?>(initialValue: nil)
    private var openAlbum: String? {
        get { openAlbumState.wrappedValue }
        nonmutating set { openAlbumState.wrappedValue = newValue }
    }
    private var openLoose: Int? {
        get { openLooseState.wrappedValue }
        nonmutating set { openLooseState.wrappedValue = newValue }
    }

    var body: some View {
        let sorting = store.sorting
        let timeline = sorting.timeline()
        VStack(spacing: 0) {
            TopBar(sorting: sorting, thumbSize: $thumbSize)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    ForEach(timeline) { decade in
                        Section {
                            ForEach(decade.years) { row in
                                YearRowView(row: row, sorting: sorting, images: images, size: thumbSize, openAlbum: openAlbumState.projectedValue)
                            }
                            if !decade.loose.isEmpty {
                                LooseView(decade: decade, images: images, size: thumbSize,
                                          isOpen: openLoose == decade.decade) {
                                    withAnimation(.snappy) { openLoose = openLoose == decade.decade ? nil : decade.decade }
                                }
                            }
                        } header: {
                            DecadeHeader(title: decade.title)
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 60)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// The title and the counts of the project, and the size of the small photos.
struct TopBar: View {
    let sorting: Sorting
    @Binding var thumbSize: Double

    var body: some View {
        let albums = sorting.albums.filter { !$0.photos.isEmpty }
        let inAlbums = albums.reduce(0) { $0 + $1.photos.count }
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(sorting.data.title.isEmpty ? "Kuvalajittelija" : sorting.data.title)
                .font(.title2.bold())
                .lineLimit(1)
            Text("\(albums.count) \(albums.count == 1 ? "albumi" : "albumia") · \(photoCount(inAlbums)) albumeissa · \(sorting.loose.count) \(sorting.loose.count == 1 ? "irtokuva" : "irtokuvaa")")
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            HStack(spacing: 6) {
                Image(systemName: "photo").imageScale(.small)
                Slider(value: $thumbSize, in: 48...180, step: 4).frame(width: 140)
                Image(systemName: "photo").imageScale(.large)
            }
            .foregroundStyle(.secondary)
            .help("Pikkukuvien koko")
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }
}

/// The title of a decade. It stays at the top while the decade scrolls.
struct DecadeHeader: View {
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 26, weight: .heavy))
            Rectangle().fill(Color.accentOrange).frame(height: 2)
        }
        .padding(.top, 14)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// One year of the time line: the year, a dot on the line, and the albums of the year.
struct YearRowView: View {
    let row: YearRow
    let sorting: Sorting
    let images: PhotoImages
    let size: Double
    @Binding var openAlbum: String?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(String(row.year))
                .font(.system(size: 20, weight: .heavy))
                .monospacedDigit()
                .frame(width: 64, alignment: .leading)
                .padding(.top, 12)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(row.albums) { album in
                    AlbumRow(album: album, sorting: sorting, images: images, size: size, isOpen: openAlbum == album.key) {
                        withAnimation(.snappy) { openAlbum = openAlbum == album.key ? nil : album.key }
                    }
                    Divider()
                }
            }
        }
        .padding(.leading, 12)
        .overlay(alignment: .topLeading) {
            Circle().fill(Color.accentOrange).frame(width: 15, height: 15).offset(x: -7.5, y: 18)
        }
        .background(alignment: .leading) {
            Rectangle().fill(.separator).frame(width: 3).offset(x: -1.5)
        }
        .padding(.leading, 20)
    }
}

/// One album: the name, the year and the count on the left, the photos on the right.
/// A closed album shows its photos in one row that scrolls. An open album shows all its photos in rows.
struct AlbumRow: View {
    let album: Album
    let sorting: Sorting
    let images: PhotoImages
    let size: Double
    let isOpen: Bool
    let toggle: () -> Void

    var body: some View {
        let yearText = sorting.yearText(of: album.key, photos: album.photos)
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(sorting.name(of: album.key))
                    .font(.headline)
                HStack(spacing: 8) {
                    Text(yearText.isEmpty ? "arvio n. \(sorting.estimate(album: album.key, photos: album.photos))" : yearText)
                        .opacity(yearText.isEmpty ? 0.6 : 1)
                    Text(photoCount(album.photos.count))
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            .frame(minWidth: 180, idealWidth: 260, maxWidth: 300, alignment: .leading)
            PhotoStrip(photos: album.photos, images: images, size: size, isOpen: isOpen)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, isOpen ? 14 : 4)
        .background(isOpen ? Color.primary.opacity(0.05) : .clear)
        .overlay(alignment: .leading) {
            if isOpen { Rectangle().fill(.primary).frame(width: 3) }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
    }
}

/// The loose photos of a decade, after the albums of the decade.
struct LooseView: View {
    let decade: Decade
    let images: PhotoImages
    let size: Double
    let isOpen: Bool
    let toggle: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text((decade.years.isEmpty ? "" : "Muut ") + "\(decade.decade)-luvun kuvat")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                Text(photoCount(decade.loose.count))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(minWidth: 180, idealWidth: 260, maxWidth: 300, alignment: .leading)
            PhotoStrip(photos: decade.loose, images: images, size: size, isOpen: isOpen)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 4)
        .background(isOpen ? Color.primary.opacity(0.05) : .clear)
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
        // Put the block under the albums: the line (20) + the gap (12) + the year (64) + the gap (12).
        .padding(.leading, 20 + 12 + 64 + 12)
        .background(alignment: .leading) {
            Rectangle().fill(.separator).frame(width: 3).offset(x: 20 - 1.5)
        }
    }
}

/// The photos of an album or of a loose photo block.
struct PhotoStrip: View {
    let photos: [String]
    let images: PhotoImages
    let size: Double
    let isOpen: Bool

    var body: some View {
        if isOpen {
            FlowLayout(spacing: 4) {
                ForEach(photos, id: \.self) { Thumbnail(photo: $0, images: images, size: size) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ScrollView(.horizontal) {
                LazyHStack(alignment: .center, spacing: 4) {
                    ForEach(photos, id: \.self) { Thumbnail(photo: $0, images: images, size: size) }
                }
            }
            .scrollIndicators(.never)
            .frame(height: size)
        }
    }
}

/// One small photo. The photo keeps its own shape inside a square of the given size.
struct Thumbnail: View {
    let photo: String
    let images: PhotoImages
    let size: Double
    /// The view keeps the State value without the macro. See TimelineView.
    private var imageState = State<NSImage?>(initialValue: nil)
    private var image: NSImage? {
        get { imageState.wrappedValue }
        nonmutating set { imageState.wrappedValue = newValue }
    }

    var body: some View {
        Group {
            if let image {
                let fit = Self.fit(image.size, in: size)
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: fit.width, height: fit.height)
            } else {
                Rectangle().fill(.quaternary).frame(width: size, height: size)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .task(id: photo) { image = await images.image(photo, points: size) }
    }

    /// The size of a photo that fits in a square and keeps its shape.
    static func fit(_ s: CGSize, in side: Double) -> CGSize {
        guard s.width > 0, s.height > 0 else { return CGSize(width: side, height: side) }
        let k = side / max(s.width, s.height)
        return CGSize(width: (s.width * k).rounded(), height: (s.height * k).rounded())
    }
}
