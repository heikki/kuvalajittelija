import SwiftUI

/// The sheet of the import: the user chooses the albums of Photos for a new project.
/// The albums are in groups by their folder. The check box of a folder selects or clears all its albums.
struct ImportSheet: View {
    let albums: [Library.Album]
    let preselected: Set<String>
    /// True when a sorting exists. The import then keeps it and adds the new photos as loose photos, or starts again on request.
    let hasProject: Bool
    /// Imports the chosen albums. The flag is true when the import starts a new sorting.
    let onImport: ([Library.Album], Bool) -> Void
    @State private var chosen = Set<String>()
    @State private var confirming = false
    @Environment(\.dismiss) private var dismiss

    /// The folders in the order of the albums. The albums at the top level come first.
    private var folders: [(name: String, albums: [Library.Album])] {
        var order: [String] = [], byFolder: [String: [Library.Album]] = [:]
        for a in albums {
            if byFolder[a.folder] == nil { order.append(a.folder) }
            byFolder[a.folder, default: []].append(a)
        }
        order.sort { $0.isEmpty != $1.isEmpty ? $0.isEmpty : $0.localizedStandardCompare($1) == .orderedAscending }
        return order.map { ($0, byFolder[$0]!) }
    }

    private var selected: [Library.Album] { albums.filter { chosen.contains($0.id) } }

    private func isOn(_ id: String) -> Binding<Bool> {
        Binding(get: { chosen.contains(id) }, set: { if $0 { chosen.insert(id) } else { chosen.remove(id) } })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tuo albumit Kuvista").font(.headline)
            Text(hasProject
                 ? "Valitse albumit. Uudet kuvat tulevat irtokuviin, ja nykyinen lajittelu säilyy. Pidä mukana olevat albumit valittuina: jos poistat valinnan, albumin kuvat piilotetaan."
                 : "Valitse albumit. Niiden kuvat tulevat irtokuviin.")
                .fixedSize(horizontal: false, vertical: true)
            List {
                ForEach(folders, id: \.name) { folder in
                    Section {
                        ForEach(folder.albums, id: \.id) { album in
                            Toggle(isOn: isOn(album.id)) {
                                Text("\(album.title) (\(album.count))").lineLimit(1).truncationMode(.middle)
                            }
                            .padding(.leading, 12)
                        }
                    } header: {
                        Toggle(sources: folder.albums.map { isOn($0.id) }, isOn: \.self) {
                            Text(folder.name.isEmpty ? "Albumit ilman kansiota" : folder.name).lineLimit(1).truncationMode(.middle)
                        }
                    }
                }
            }
            .toggleStyle(.checkbox)
            .frame(minHeight: 200, idealHeight: 360)
            HStack {
                Button("Valitse kaikki") { chosen = Set(albums.map(\.id)) }
                Button("Ei mitään") { chosen = [] }
                Spacer()
                if hasProject {
                    Button("Aloita alusta…") { confirming = true }.disabled(chosen.isEmpty)
                }
                Button("Kumoa", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Tuo") { onImport(selected, false) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(chosen.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 520, height: 560)
        .onAppear { chosen = preselected.intersection(albums.map(\.id)) }
        .confirmationDialog("Aloitetaanko lajittelu alusta?", isPresented: $confirming) {
            Button("Aloita alusta", role: .destructive) { onImport(selected, true) }
            Button("Kumoa", role: .cancel) {}
        } message: {
            Text("Kaikki kuvat menevät irtokuviin. Albumien nimet, vuodet ja siirrot poistuvat. Voit perua tämän komennolla Kumoa (⌘Z), ja kopio nykyisestä lajittelusta tallentuu kansioon varmuuskopiot.")
        }
    }
}
