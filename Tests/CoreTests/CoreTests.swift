import CoreGraphics
import Foundation
import Testing
@testable import Core

/// A small project: two groups, two loose photos and one photo that is gone. All names are made up.
func sampleData() -> PhotoData {
    PhotoData(json: [
        "title": "Albumi 1",
        "groups": [["a1", "a2", "a3"], ["b1", "b2"]],
        "single": ["s1", "s2", "gone1"],
        "names": ["Ryhmä 1", "Ryhmä 2"],
        "type": [
            "a1": [88, 125, "värikuva", "pyöreät kulmat"], "a2": [88, 125, "värikuva", "pyöreät kulmat"], "a3": [88, 125, "värikuva", "pyöreät kulmat"],
            "b1": [60, 60, "mustavalkoinen", ""], "b2": [60, 60, "mustavalkoinen", ""],
            "s1": [88, 125, "värikuva", "pyöreät kulmat"], "s2": [100, 150, "värikuva", "suorat kulmat"],
        ],
        "cap": ["b1": "Häät 23.5.1953", "b2": "Häät 23.05.1953"],
        "gone": ["gone1"],
        "firstYears": ["a1": 1975, "a2": 1975, "a3": 1975, "b1": 1955, "b2": 1955, "s1": 1975, "s2": 1978],
    ])
}

@Suite struct Dates {
    @Test func fullDate() {
        let d = CaptionDate(caption: "Häät 23.05.1953, kirkko")
        #expect(d?.text == "23.5.1953")
        #expect(d?.year == 1953)
        #expect(d?.isFull == true)
    }

    @Test func captionThatIsOnlyTheYearIsNoCaption() {
        var data = sampleData()
        data.captions = ["b1": " Häät 23.5.1953 ", "b2": "  ", "s1": "1953"]
        let s = Sorting(data: data, state: UserState())
        #expect(s.caption(of: "b1") == "Häät 23.5.1953")
        #expect(s.caption(of: "b2") == nil)
        #expect(s.caption(of: "s1") == nil)
        #expect(s.caption(of: "a1") == nil)
    }

    @Test func onlyYear() {
        #expect(CaptionDate(caption: "Kesä 1971 mökillä")?.text == "1971")
        #expect(CaptionDate(caption: "Kuva 12345") == nil)
        #expect(CaptionDate(caption: "ä1971")?.year == 1971)
    }

    @Test(arguments: [
        ("24.6.1976", "24.6.1976", false), ("6.1976", "6.1976", false), ("1976", "1976", false),
        ("n. 1977", "1977", true), ("noin 3.1980", "3.1980", true),
    ])
    func userYear(input: String, date: String, approx: Bool) {
        var info = AlbumInfo()
        let ok = info.setYear(from: input)
        #expect(ok)
        #expect(info.date == date)
        #expect(info.approx == approx)
        #expect(info.userYear == Int(date.suffix(4)))
    }

    @Test func badUserYear() {
        var info = AlbumInfo()
        let month13 = info.setYear(from: "13.1976")
        let word = info.setYear(from: "jotain")
        let blank = info.setYear(from: "  ")
        #expect(!month13)
        #expect(!word)
        #expect(blank)
        #expect(info.userYear == nil)
    }

    @Test func documentID() {
        #expect(UserState.documentID("new:Häät 2") == "new_58H_228_228t_322")
        #expect(UserState.documentID("2024-05-12-001") == "2024-05-12-001")
    }
}

@Suite struct Sortings {
    @Test func startsFromTheGroups() {
        let s = Sorting(data: sampleData(), state: UserState())
        #expect(s.albums == [Album(key: "a1", photos: ["a1", "a2", "a3"]), Album(key: "b1", photos: ["b1", "b2"])])
        #expect(s.loose == ["s1", "s2"])
        #expect(s.name(of: "b1") == "Ryhmä 2")
    }

    @Test func yearsComeFromCaptionsAndPrints() {
        let s = Sorting(data: sampleData(), state: UserState())
        // An album does not take the date or the year of a caption. The first years give the estimate.
        #expect(s.dating(ofAlbum: "b1").year == 1955)
        #expect(s.dating(ofAlbum: "b1").isEstimate)
        #expect(s.dating(ofAlbum: "a1").year == 1975)
        #expect(s.looseDating(of: "s2").year == 1978)
        #expect(s.sortedAlbums().map(\.key) == ["b1", "a1"])
    }

    @Test func yearLabels() {
        var state = UserState()
        var info = AlbumInfo(name: "Juhannus")
        _ = info.setYear(from: "n. 24.6.1968")
        state.albums["a1"] = info
        let s = Sorting(data: sampleData(), state: state)
        #expect(info.userDate == "24.6.1968")
        #expect(info.userYearText == "n. 24.6.1968")
        #expect(AlbumInfo().userYearText == nil)
        let user = s.dating(ofAlbum: "a1")
        #expect(user.text == "n. 24.6.1968" && !user.isEstimate)
        let caption = s.dating(ofAlbum: "b1")
        #expect(caption.text == "n. 1955" && caption.isEstimate)
        let estimate = Sorting(data: sampleData(), state: UserState()).dating(ofAlbum: "a1")
        #expect(estimate.text == "n. 1975" && estimate.isEstimate)
        #expect(s.state.albums["a1"]?.userDate == "24.6.1968")
    }

    @Test func photoYearLabels() {
        var state = UserState()
        state.years["s1"] = 1961
        let s = Sorting(data: sampleData(), state: state)
        #expect(s.dating(of: "b2").text == "23.5.1953")
        #expect(s.dating(of: "a2").text == "n. 1975")
        #expect(s.dating(of: "s1").text == "1961")
        #expect(s.dating(of: "s2").text == "n. 1978")
    }

    @Test func decadesFromSearchText() {
        #expect(Sorting.decade(searching: "1950") == 1950)
        #expect(Sorting.decade(searching: "195") == 1950)
        #expect(Sorting.decade(searching: "50") == 1950)
        #expect(Sorting.decade(searching: "10") == 2010)
        #expect(Sorting.decade(searching: "50-luku") == 1950)
        #expect(Sorting.decade(searching: "1950-LUKU") == 1950)
        #expect(Sorting.decade(searching: "50s") == 1950)
        #expect(Sorting.decade(searching: "1955") == nil)
        #expect(Sorting.decade(searching: "5") == nil)
        #expect(Sorting.decade(searching: "1700") == nil)
        #expect(Sorting.decade(searching: "häät") == nil)
    }

    @Test func albumsByKeyAndName() {
        var state = UserState()
        state.albums["b1"] = AlbumInfo(name: "Aamu")
        let s = Sorting(data: sampleData(), state: state)
        #expect(s.album("b1") == Album(key: "b1", photos: ["b1", "b2"]))
        #expect(s.album("x") == nil)
        #expect(s.albumsByName().map(\.name) == ["Aamu", "Ryhmä 1"])
        #expect(s.albumsByName(except: "b1").map(\.key) == ["a1"])
    }

    @Test func userYearChangesNoOtherPhoto() {
        var state = UserState()
        var info = AlbumInfo(name: "Kesä")
        _ = info.setYear(from: "1972")
        state.albums["a1"] = info
        let s = Sorting(data: sampleData(), state: state)
        #expect(s.dating(ofAlbum: "a1").year == 1972)
        #expect(s.looseDating(of: "s1").year == 1975)
        #expect(s.looseDating(of: "s2").year == 1978)
    }

    @Test func estimateOrder() {
        var data = PhotoData(json: ["single": ["p", "q"], "firstYears": ["p": 2026], "type": ["q": [60, 60, "mustavalkoinen", ""]]])
        #expect(Sorting(data: data, state: UserState()).looseDating(of: "p").year == 2026)
        // The print type gives no year. A photo with no first year gets the year of today.
        #expect(Sorting(data: data, state: UserState()).looseDating(of: "q").year == Sorting.thisYear)
        data.captions = ["p": "Kesä 1971"]
        #expect(Sorting(data: data, state: UserState()).looseDating(of: "p").year == 1971)
        var state = UserState()
        state.years["p"] = 1965
        #expect(Sorting(data: data, state: state).looseDating(of: "p").year == 1965)
        #expect(PhotoData(file: data.file!)?.firstYears == ["p": 2026])
    }

    @Test func movesAndOrder() {
        var state = UserState()
        state.moves = ["a2": "b1", "s1": "new:Kesä", "b2": loosePlace]
        var info = AlbumInfo()
        info.order = ["a2", "b1"]
        state.albums["b1"] = info
        let s = Sorting(data: sampleData(), state: state)
        #expect(s.albums.map(\.key) == ["a1", "b1", "new:Kesä"])
        #expect(s.albums[1].photos == ["a2", "b1"])
        #expect(s.loose == ["b2", "s2"])
        #expect(s.name(of: "new:Kesä") == "Kesä")
    }

    @Test func timelineAndExport() {
        let s = Sorting(data: sampleData(), state: UserState())
        let t = s.timeline()
        #expect(t.map(\.decade) == [1950, 1970])
        #expect(t[0].years.map(\.year) == [1955])
        #expect(t[1].years.map(\.year) == [1975])
        #expect(t[1].loose == ["s1", "s2"])
        #expect(s.exportPlan(ids: ids(s)).albums == [
            .init(key: "b1", name: "Ryhmä 2", folder: "1950-luku", photos: ["id-b1", "id-b2"], existing: nil),
            .init(key: "a1", name: "Ryhmä 1", folder: "1970-luku", photos: ["id-a1", "id-a2", "id-a3"], existing: nil),
        ])
    }

    /// A Photos id for each photo.
    func ids(_ s: Sorting) -> [String: String] { Dictionary(uniqueKeysWithValues: s.photos.map { ($0, "id-" + $0) }) }

    @Test func exportKeepsAlbumsWithTheSameName() {
        var state = UserState()
        state.albums["a1"] = AlbumInfo(name: "Joulu")
        state.albums["b1"] = AlbumInfo(name: "Joulu")
        let s = Sorting(data: sampleData(), state: state)
        // An older version made only one of them. The album of the same decade gets it.
        let old = ExportedAlbum(id: "P1", name: "Joulu", folder: "1970-luku")
        let plan = s.exportPlan(ids: ids(s), inPhotos: [old])
        #expect(plan.albums.map(\.name) == ["Joulu", "Joulu"])
        #expect(plan.albums.map(\.existing) == [nil, "P1"])
        #expect(plan.unknown.isEmpty)
        // The next export finds both by their ids, also when Photos has them in another folder or with another name.
        let both = [ExportedAlbum(id: "P1", name: "Muu", folder: ""), ExportedAlbum(id: "P2", name: "Joulu", folder: "1970-luku")]
        #expect(s.exportPlan(ids: ids(s), written: ["a1": "P1", "b1": "P2"], inPhotos: both).albums.map(\.existing) == ["P2", "P1"])
    }

    @Test func exportFollowsANewNameAndRemovesItsOldAlbums() {
        var state = UserState()
        state.albums["a1"] = AlbumInfo(name: "Juhannus")
        let s = Sorting(data: sampleData(), state: state)
        let old = ExportedAlbum(id: "P3", name: "Poistettu", folder: "1960-luku")
        let other = ExportedAlbum(id: "P4", name: "Oma", folder: "")
        let plan = s.exportPlan(ids: ids(s), written: ["a1": "P1", "b1": "P2", "new:Poistettu": "P3"],
                                inPhotos: [ExportedAlbum(id: "P1", name: "Ryhmä 1", folder: "1970-luku"), old, other])
        // The user removed the album P2 in Photos, so the export makes it again.
        #expect(plan.albums.map(\.name) == ["Ryhmä 2", "Juhannus"])
        #expect(plan.albums.map(\.existing) == [nil, "P1"])
        #expect(plan.removed == [old])
        // The app did not make this album, so it stays.
        #expect(plan.unknown == [other])
    }

    @Test func exportTellsTheMissingPhotos() {
        let s = Sorting(data: sampleData(), state: UserState())
        let b = ExportedAlbum(id: "P2", name: "Ryhmä 2", folder: "1950-luku")
        let plan = s.exportPlan(ids: ["a1": "id-a1", "a3": "id-a3"], inPhotos: [b])
        #expect(plan.albums.map(\.photos) == [["id-a1", "id-a3"]])
        #expect(plan.missing == [.init(name: "Ryhmä 2", count: 2), .init(name: "Ryhmä 1", count: 1)])
        // The album with no photos is still in the project, so its album in Photos is not unknown.
        #expect(plan.unknown.isEmpty)
    }
}

@Suite struct Stores {
    func store() throws -> Store {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let project = Project(folder: folder)
        let d = try JSONSerialization.data(withJSONObject: [
            "groups": [["a1", "a2", "a3"], ["b1", "b2"]], "single": ["s1", "s2"], "names": ["Ryhmä 1", "Ryhmä 2"],
            "cap": ["b1": "Häät 1953"],
            "firstYears": ["a1": 1975, "a2": 1975, "a3": 1975, "b1": 1975, "b2": 1975, "s1": 1975, "s2": 1975],
        ])
        try d.write(to: project.dataURL)
        return Store(project: project)
    }

    @Test func eachActionCallsWillChange() throws {
        let store = try store()
        var calls = 0
        store.willChange = { calls += 1 }
        store.rename(album: "a1", to: "Juhannus")
        store.add(["s1"], to: "a1")
        store.add(["s1"], to: "a1")
        #expect(calls == 2)
    }

    @Test func newAlbumAndDelete() throws {
        let store = try store()
        let key = store.newAlbum(["a2", "s1"])
        #expect(key == "new:Uusi albumi")
        #expect(store.sorting.albums.last == Album(key: key, photos: ["a2", "s1"]))
        #expect(store.newAlbum(["s2"]) == "new:Uusi albumi 2")
        store.delete(album: key)
        #expect(store.sorting.place(of: "a2") == "a1")
        #expect(store.sorting.place(of: "s1") == loosePlace)
    }

    @Test func changesStayInTheFiles() throws {
        let store = try store()
        store.rename(album: "a1", to: "Juhannus")
        #expect(store.setYear(album: "a1", from: "n. 1968"))
        store.add(["b2"], to: "a1")
        store.merge("b1", into: "a1")
        let again = Store(project: Project(folder: store.project.folder))
        #expect(again.sorting.albums.first == Album(key: "a1", photos: ["a1", "a2", "a3", "b2", "b1"]))
        #expect(again.sorting.name(of: "a1") == "Juhannus")
        #expect(again.sorting.dating(ofAlbum: "a1").text == "n. 1968")
        #expect(again.state == store.state)
    }

    @Test func theProjectKeepsTheExportedAlbums() throws {
        let project = try store().project
        project.setExported(album: "a1", id: "P1")
        project.setExported(album: "new:Joulu", id: "P2")
        #expect(Project(folder: project.folder).exportedAlbums == ["a1": "P1", "new:Joulu": "P2"])
        project.forgetExported(ids: ["P1"])
        #expect(Project(folder: project.folder).exportedAlbums == ["new:Joulu": "P2"])
    }

    @Test func importKeepsACopy() throws {
        let store = try store()
        let project = store.project
        store.rename(album: "a1", to: "Juhannus")
        let before = try Data(contentsOf: project.stateURL)
        project.backUp("ennen-tuontia")
        let copies = try FileManager.default.contentsOfDirectory(at: project.backups, includingPropertiesForKeys: nil)
        #expect(copies.count == 1)
        #expect(copies.first?.lastPathComponent.hasPrefix("ennen-tuontia-") == true)
        #expect(try Data(contentsOf: copies[0].appendingPathComponent("state.json")) == before)
    }

    @Test func looseOrder() throws {
        let store = try store()
        let albums = store.sorting.albums
        #expect(store.sorting.timeline().last?.loose == ["s1", "s2"])
        let decade = try #require(store.timeline.last?.decade)
        store.put(["s2"], in: .loose(decade: decade), order: ["s2", "s1"])
        #expect(store.sorting.timeline().last?.loose == ["s2", "s1"])
        // The order of the loose photos is no album and no place.
        #expect(store.sorting.albums == albums)
        #expect(store.sorting.place(of: "s1") == loosePlace)
        // A new loose photo comes after the photos in the order of the user.
        store.removeFromAlbum(["b2"])
        let again = Store(project: Project(folder: store.project.folder))
        #expect(again.sorting.loose.contains("b2"))
        #expect(Array(again.sorting.timeline().flatMap(\.loose).filter { $0 != "b2" }) == ["s2", "s1"])
        #expect(again.state == store.state)
    }

    @Test func moveToDecade() throws {
        let store = try store()
        // A photo in an album leaves the album and gets the middle year of an empty decade.
        store.move(["a2"], toDecade: 1920)
        #expect(store.sorting.place(of: "a2") == loosePlace)
        #expect(store.sorting.looseDating(of: "a2").year == 1925)
        #expect(store.sorting.timeline().first { $0.decade == 1920 }?.loose == ["a2"])
        // A photo from the same decade keeps its year. The caption of b1 gives 1953.
        store.move(["b1"], toDecade: 1950)
        #expect(store.sorting.place(of: "b1") == loosePlace)
        #expect(store.sorting.looseDating(of: "b1").year == 1953)
    }
}

@Suite struct Undo {
    /// A store with an undo manager that makes one undo group for each action.
    func store() throws -> (Store, UndoManager) {
        let store = try Stores().store()
        let undo = UndoManager()
        undo.groupsByEvent = false
        store.undoManager = undo
        return (store, undo)
    }

    /// Does one action of the user in its own undo group.
    func act(_ undo: UndoManager, _ action: () -> Void) {
        undo.beginUndoGrouping()
        action()
        undo.endUndoGrouping()
    }

    @Test func undoAndRedo() throws {
        let (store, undo) = try store()
        let before = store.state
        act(undo) { store.newAlbum(["a2", "s1"]) }
        let after = store.state
        #expect(undo.undoActionName == "Uusi albumi")
        undo.undo()
        #expect(store.state == before)
        #expect(Store(project: Project(folder: store.project.folder)).state == before)
        undo.redo()
        #expect(store.state == after)
        #expect(Store(project: Project(folder: store.project.folder)).state == after)
    }
}

@Suite struct Put {
    @Test func photoFromAnotherAlbumGoesToItsPlace() throws {
        let (store, undo) = try Undo().store()
        let before = store.state
        Undo().act(undo) { store.put(["b2"], in: .album("a1"), order: ["a1", "b2", "a2", "a3"]) }
        #expect(store.photos(in: .album("a1")) == ["a1", "b2", "a2", "a3"])
        #expect(store.photos(in: .album("b1")) == ["b1"])
        #expect(undo.undoActionName == "Siirto albumiin")
        undo.undo()
        #expect(store.state == before)
    }

    @Test func newOrderInTheSameAlbum() throws {
        let (store, undo) = try Undo().store()
        Undo().act(undo) { store.put(["a3"], in: .album("a1"), order: ["a3", "a1", "a2"]) }
        #expect(store.photos(in: .album("a1")) == ["a3", "a1", "a2"])
        #expect(store.sorting.place(of: "a3") == "a1")
        #expect(undo.undoActionName == "Järjestyksen muutos")
    }

    @Test func sameOrderIsNoChange() throws {
        let (store, undo) = try Undo().store()
        let before = store.state
        Undo().act(undo) { store.put(["a2"], in: .album("a1"), order: ["a1", "a2", "a3"]) }
        // The undo manager keeps the empty group. The group has no action name.
        #expect(undo.undoActionName.isEmpty)
        #expect(store.state == before)
    }

    @Test func photoToTheLoosePhotosOfAnotherDecade() throws {
        let (store, undo) = try Undo().store()
        let before = store.state
        // b1 is from 1953. The loose photos s1 and s2 are from 1975.
        Undo().act(undo) { store.put(["b1"], in: .loose(decade: 1970), order: ["s1", "b1", "s2"]) }
        #expect(store.sorting.place(of: "b1") == loosePlace)
        #expect(store.sorting.looseDating(of: "b1").year == 1975)
        #expect(store.photos(in: .loose(decade: 1970)) == ["s1", "b1", "s2"])
        #expect(undo.undoActionName == "Siirto irtokuviin")
        undo.undo()
        #expect(store.state == before)
        #expect(Store(project: Project(folder: store.project.folder)).state == before)
    }

    @Test func eachActionIsOneUndo() throws {
        let (store, undo) = try Undo().store()
        let actions: [(String, () -> Void)] = [
            ("Siirto albumiin", { store.add(["s1"], to: "a1") }),
            ("Poisto albumista", { store.removeFromAlbum(["a2"]) }),
            ("Siirto vuosikymmenelle", { store.move(["a3"], toDecade: 1920) }),
            ("Nimen muutos", { store.rename(album: "a1", to: "Juhannus") }),
            ("Vuoden muutos", { store.setYear(album: "a1", from: "n. 1968") }),
            ("Uusi albumi", { store.newAlbum(["b2"]) }),
            ("Albumien yhdistäminen", { store.merge("b1", into: "a1") }),
            ("Albumin poisto", { store.delete(album: "a1") }),
        ]
        for (name, action) in actions {
            let before = store.state
            Undo().act(undo, action)
            #expect(undo.undoActionName == name)
            #expect(store.state != before)
            undo.undo()
            #expect(store.state == before, "\(name)")
            undo.redo()
        }
    }
}

@Suite struct Groups {
    @Test func selectionByClicks() {
        var s = PhotoSelection()
        s.toggle("a2")
        s.toggle("b1")
        #expect(s.photos == ["a2", "b1"])
        s.toggle("a2")
        #expect(s.photos == ["b1"])
        // A ⇧-click adds the range from the anchor in the same strip.
        s.toggle("a1")
        s.extend(to: "a3", in: ["a1", "a2", "a3", "a4"])
        #expect(s.photos == ["b1", "a1", "a2", "a3"])
        // A ⇧-click in another strip adds only the photo and moves the anchor.
        s.extend(to: "s2", in: ["s1", "s2"])
        #expect(s.photos == ["b1", "a1", "a2", "a3", "s2"])
        #expect(s.anchor == "s2")
        s.extend(to: "s1", in: ["s1", "s2"])
        #expect(s.contains("s1"))
        s.clear()
        #expect(s.isEmpty)
        #expect(s.anchor == nil)
    }

    @Test func groupInTheOrderOfThePage() {
        var s = PhotoSelection()
        for p in ["s1", "b2", "a3", "x"] { s.toggle(p) }
        let blocks = [["a1", "a2", "a3"], ["b1", "b2"], ["s1", "s2"]]
        #expect(s.ordered(in: blocks) == ["a3", "b2", "s1", "x"])
        #expect(s.group(of: "b2", in: blocks) == ["a3", "b2", "s1", "x"])
        // A photo outside the selection moves alone.
        #expect(s.group(of: "a1", in: blocks) == ["a1"])
    }

    @Test func groupOrderAtTheDropPlace() {
        // The order of the drop has the dragged photo b2 between a1 and a2. The group goes there.
        #expect(GroupMove.order(["a1", "b2", "a2", "a3"], lead: "b2", group: ["a3", "b2", "s1"]) == ["a1", "a3", "b2", "s1", "a2"])
        #expect(GroupMove.order(["a1", "a2"], lead: "a2", group: ["a2"]) == ["a1", "a2"])
        #expect(GroupMove.order(["a1", "a2", "a3"], group: ["s1", "a2"], atStart: true) == ["s1", "a2", "a1", "a3"])
        #expect(GroupMove.order(["a1", "a2", "a3"], group: ["s1", "a2"], atStart: false) == ["a1", "a3", "s1", "a2"])
        #expect(GroupMove.name("Siirto albumiin", count: 3) == "Siirto albumiin (3 kuvaa)")
        #expect(GroupMove.name("Siirto albumiin", count: 1) == "Siirto albumiin")
    }

    @Test func dragOfAGroup() {
        let d = DragSession()
        d.begin(.photo("b2"), group: ["a3", "b2"])
        #expect(d.group == ["a3", "b2"])
        #expect(d.isLifted("a3") && d.isLifted("b2") && !d.isLifted("a1"))
        d.release()
        #expect(!d.isLifted("a3"))
        // A group without the dragged photo is no group.
        d.begin(.photo("a1"), group: ["a3"])
        #expect(d.group == ["a1"])
    }

    @Test func dropOfAGroupIsOneUndo() throws {
        let (store, undo) = try Undo().store()
        let before = store.state
        let group = ["a3", "b2", "s1"]
        let order = GroupMove.order(["b1", "b2"], lead: "b2", group: group)
        Undo().act(undo) { store.put(group, in: .album("b1"), order: order) }
        #expect(store.photos(in: .album("b1")) == ["b1", "a3", "b2", "s1"])
        #expect(store.photos(in: .album("a1")) == ["a1", "a2"])
        #expect(undo.undoActionName == "Siirto albumiin (3 kuvaa)")
        undo.undo()
        #expect(store.state == before)
        #expect(Store(project: Project(folder: store.project.folder)).state == before)
    }

    @Test func groupToTheLoosePhotos() throws {
        let (store, undo) = try Undo().store()
        // b1 is from 1953, the loose photos from 1975.
        Undo().act(undo) { store.put(["a2", "b1"], in: .loose(decade: 1970), order: ["s1", "a2", "b1", "s2"]) }
        #expect(store.photos(in: .loose(decade: 1970)) == ["s1", "a2", "b1", "s2"])
        #expect(store.sorting.place(of: "b1") == loosePlace)
        #expect(undo.undoActionName == "Siirto irtokuviin (2 kuvaa)")
    }

    @Test func menuActionsOnAGroup() throws {
        let (store, undo) = try Undo().store()
        let actions: [(String, () -> Void)] = [
            ("Siirto albumiin (2 kuvaa)", { store.add(["s1", "s2"], to: "a1") }),
            ("Poisto albumista (3 kuvaa)", { store.removeFromAlbum(["a2", "b2", "s1"]) }),
            ("Siirto vuosikymmenelle (2 kuvaa)", { store.move(["a3", "b1"], toDecade: 1920) }),
            ("Uusi albumi", { store.newAlbum(["a1", "b2"]) }),
        ]
        for (name, action) in actions {
            let before = store.state
            Undo().act(undo, action)
            #expect(undo.undoActionName == name)
            undo.undo()
            #expect(store.state == before, "\(name)")
            undo.redo()
        }
    }

    @Test func addKeepsTheOrderOfTheGroup() throws {
        let store = try Stores().store()
        store.add(["s2", "b2", "a1"], to: "a1")
        #expect(store.photos(in: .album("a1")) == ["a1", "a2", "a3", "s2", "b2"])
        store.move(["a2", "b1"], toDecade: 1950)
        #expect(store.sorting.looseDating(of: "b1").year == 1953)
        #expect(store.sorting.place(of: "a2") == loosePlace)
    }
}

@Suite struct Filter {
    @Test func topicMatchesWithoutCase() {
        let f = AlbumFilter(topic: "hää|vihki")
        #expect(f.matches("Häät 1953"))
        #expect(f.matches("HÄÄT"))
        #expect(f.matches("Vihkiminen"))
        #expect(!f.matches("Joulu"))
    }

    @Test func wordBoundaryIsAsInJavaScript() {
        let f = AlbumFilter(topic: #"lapsi|lapset|vauva|pojat|kk\b"#)
        #expect(f.matches("Vauva 3 kk"))
        #expect(f.matches("3 kk:n ikäinen"))
        #expect(!f.matches("Kkoo"))
    }

    @Test func defaultGroupNameIsNoVisit() {
        let f = AlbumFilter(topic: AlbumFilter.topics.first { $0.title == "Kahvit ja vierailut" }!.pattern)
        #expect(!f.matches("Ryhmä 12"))
        #expect(f.matches("Ryhmäkuva pihalla"))
        #expect(f.matches("Kahvit mummolassa"))
    }

    @Test func anniversariesHaveATopic() {
        let f = AlbumFilter(topic: AlbumFilter.topics.first { $0.title == "Merkkipäivät" }!.pattern)
        for name in ["80-vuotispäivät", "60-vuotisjuhlat", "Vuosijuhla", "Syntymäpäivä 1962", "Synttärit", "Nimipäivät", "Merkkipäivä"] {
            #expect(f.matches(name), "\(name)")
        }
        #expect(!f.matches("Juhannuspäivä"))
        #expect(!f.matches("Hääpäivä"))
    }

    @Test func searchAndTopicCombine() {
        let f = AlbumFilter(topic: "joulu", text: "  MUMMOLA ")
        #expect(f.isOn)
        #expect(f.matches("Joulu mummolassa"))
        #expect(!f.matches("Joulu kotona"))
        #expect(!f.matches("Mummola kesällä"))
        #expect(!AlbumFilter(text: "  ").isOn)
    }

    @Test func countsHideEmptyTopics() {
        let names = ["Häät", "Joulu 1960", "Joulu 1961"]
        let counts = AlbumFilter().topicCounts(names)
        #expect(counts.map(\.topic.title) == ["Kaikki albumit", "Häät", "Joulu"])
        #expect(counts.map(\.count) == [3, 1, 2])
        // The selected topic stays in the list with no albums.
        #expect(AlbumFilter(topic: "rippi").topicCounts(names).map(\.count) == [3, 1, 0, 2])
    }

    @Test func timelineShowsOnlyAlbums() {
        let a = Album(key: "a", photos: ["a1"]), b = Album(key: "b", photos: ["b1"])
        let timeline = [
            Decade(decade: 1950, years: [YearRow(year: 1953, albums: [a]), YearRow(year: 1955, albums: [b])], loose: []),
            Decade(decade: 1960, years: [YearRow(year: 1961, albums: [b])], loose: ["s1"]),
            Decade(decade: 1970, years: [YearRow(year: 1971, albums: [b])], loose: []),
        ]
        let names = ["a": "Häät", "b": "Joulu"]
        let shown = AlbumFilter(topic: "hää|vihki").apply(to: timeline) { names[$0]! }
        #expect(shown.map(\.decade) == [1950])
        #expect(shown[0].years.map(\.year) == [1953])
        let all = AlbumFilter().apply(to: timeline) { names[$0]! }
        #expect(all.map(\.decade) == [1950, 1960, 1970])
        #expect(all.allSatisfy { $0.loose.isEmpty })
    }

    @Test func keptAlbumShowsUntilTheFilterChanges() {
        var f = AlbumFilter(topic: "joulu")
        f.keep("new")
        #expect(f.shows("new", name: "Uusi albumi"))
        #expect(!f.shows("other", name: "Uusi albumi 2"))
        f.topic = "joulu"
        #expect(f.shows("new", name: "Uusi albumi"))
        f.text = "mummola"
        #expect(!f.shows("new", name: "Uusi albumi"))
        // Without a filter, all albums show, so there is nothing to keep.
        var off = AlbumFilter()
        off.keep("new")
        off.topic = "joulu"
        #expect(!off.shows("new", name: "Uusi albumi"))
    }
}

@Suite struct Strips {
    let square = CGSize(width: 10, height: 10)
    let wide = CGSize(width: 20, height: 10)
    let tall = CGSize(width: 10, height: 20)

    @Test func oneRowWithoutWidth() {
        let a = StripArrangement(sizes: [square, tall, wide], width: .infinity, spacing: 4)
        #expect(a.rows == [0, 0, 0])
        #expect(a.frames.map(\.minX) == [0, 14, 28])
        // The photos of a row are centred on the middle line of the row.
        #expect(a.frames.map(\.minY) == [5, 0, 5])
        #expect(a.size == CGSize(width: 48, height: 20))
    }

    @Test func photoThatDoesNotFitStartsARow() {
        let a = StripArrangement(sizes: [square, square, wide, square], width: 35, spacing: 4)
        #expect(a.rows == [0, 0, 1, 1])
        #expect(a.frames[2].origin == CGPoint(x: 0, y: 14))
        #expect(a.bottoms == [10, 24])
        #expect(a.size == CGSize(width: 34, height: 24))
    }

    @Test func scaleMultipliesTheSizes() {
        let a = StripArrangement(sizes: [square, square], width: .infinity, spacing: 4, scale: 2)
        #expect(a.frames[1] == CGRect(x: 24, y: 0, width: 20, height: 20))
    }

    @Test func dropGoesBeforeThePhotoRightOfThePoint() {
        let a = StripArrangement(sizes: [square, square, square], width: .infinity, spacing: 4)
        let photos = ["a", "b", "c"]
        #expect(a.order(photos, dropping: "x", at: CGPoint(x: 1, y: 5)) == ["x", "a", "b", "c"])
        #expect(a.order(photos, dropping: "x", at: CGPoint(x: 12, y: 5)) == ["a", "x", "b", "c"])
        #expect(a.order(photos, dropping: "x", at: CGPoint(x: 100, y: 5)) == ["a", "b", "c", "x"])
    }

    @Test func freePlaceMovesPastTheMiddleOfAPhoto() {
        // The free place of "a" is first. The point is left of the middle of "b", so the order stays.
        let a = StripArrangement(sizes: [square, square, square], width: .infinity, spacing: 4)
        #expect(a.order(["a", "b", "c"], dropping: "a", at: CGPoint(x: 18, y: 5)) == ["a", "b", "c"])
        #expect(a.order(["a", "b", "c"], dropping: "a", at: CGPoint(x: 20, y: 5)) == ["b", "a", "c"])
    }

    @Test func pointFindsItsRow() {
        let a = StripArrangement(sizes: [square, square, square, square], width: 25, spacing: 4)
        let photos = ["a", "b", "c", "d"]
        // A point in the gap between the rows goes to the row above it.
        #expect(a.order(photos, dropping: "x", at: CGPoint(x: 100, y: 11)) == ["a", "b", "x", "c", "d"])
        #expect(a.order(photos, dropping: "x", at: CGPoint(x: 1, y: 13)) == ["a", "b", "x", "c", "d"])
        #expect(a.order(photos, dropping: "x", at: CGPoint(x: 12, y: 20)) == ["a", "b", "c", "x", "d"])
    }

    @Test func rowWithOnlyTheFreePlaceKeepsTheOrder() {
        let a = StripArrangement(sizes: [square, square, wide], width: 25, spacing: 4)
        #expect(a.order(["a", "b", "x"], dropping: "x", at: CGPoint(x: 1, y: 20)) == ["a", "b", "x"])
    }

    @Test func higherStripCentresThePhotos() {
        // Two rows of 24 points in a strip of 40 points. The free band above the rows is 8 points.
        let a = StripArrangement(sizes: [square, square], width: 15, spacing: 4)
        #expect(a.size.height == 24)
        #expect(a.order(["a", "b"], dropping: "x", at: CGPoint(x: 100, y: 19)) == ["a", "b", "x"])
        #expect(a.order(["a", "b"], dropping: "x", at: CGPoint(x: 100, y: 19), height: 40) == ["a", "x", "b"])
    }

    @Test func veryWidePhotoFitsInTheRow() {
        let a = StripArrangement(sizes: [CGSize(width: 100, height: 40)], width: 50)
        #expect(a.frames == [CGRect(x: 0, y: 0, width: 50, height: 20)])
    }

    @Test func emptyStrip() {
        let a = StripArrangement(sizes: [], width: .infinity, spacing: 4)
        #expect(a.size == .zero)
        #expect(a.order([], dropping: "x", at: .zero) == ["x"])
    }
}

@Suite struct Drags {
    @Test func photoDragShowsItsHighlightsAndEdge() {
        let drag = DragSession()
        drag.begin(.photo("a1"))
        #expect(drag.photo == "a1" && drag.liftedPhoto == "a1" && drag.album == nil && drag.isActive)
        // A strip and its album row give the same key. The highlight stays until the pointer leaves both.
        drag.enter("open")
        drag.enter("open")
        drag.leave("open")
        #expect(drag.isHighlighted("open"))
        drag.leave("open")
        #expect(!drag.isHighlighted("open"))
        drag.set(edge: DropEdge(album: "b1", atStart: true))
        drag.leaveEdge(of: "a1")
        #expect(drag.edge == DropEdge(album: "b1", atStart: true))
        drag.leaveEdge(of: "b1")
        #expect(drag.edge == nil)
    }

    @Test func albumDragHasNoEdge() {
        let drag = DragSession()
        drag.begin(.album("a1"))
        #expect(drag.liftedAlbum == "a1" && drag.photo == nil)
        drag.set(edge: DropEdge(album: "b1", atStart: false))
        #expect(drag.edge == nil)
    }

    @Test func dropEndsAll() {
        let drag = DragSession()
        drag.begin(.photo("a1"))
        drag.enter("new")
        drag.set(edge: DropEdge(album: "b1", atStart: true))
        drag.drop()
        #expect(drag.item == nil && drag.lifted == nil && drag.highlights.isEmpty && drag.edge == nil && !drag.isActive)
    }

    @Test func releaseKeepsTheItemForALateDrop() {
        let drag = DragSession()
        drag.begin(.photo("a1"))
        drag.enter("new")
        drag.release()
        #expect(drag.photo == "a1")
        #expect(drag.lifted == nil && drag.highlights.isEmpty && !drag.isActive)
        // The next drag starts clean.
        drag.begin(.album("b1"))
        #expect(drag.photo == nil && drag.album == "b1")
    }

    @Test func previewChangesAtMostOnceInTheInterval() {
        let drag = DragSession()
        #expect(drag.previewWait(at: 100) == 0)
        drag.previewChanged(at: 100)
        #expect(abs(drag.previewWait(at: 100.05) - 0.07) < 1e-9)
        #expect(drag.previewWait(at: 100.2) == 0)
    }
}

@Suite struct Frames {
    /// A page that shows the content from 100 to 500. One strip at 200 in the content,
    /// with the photos a and b of 50 × 40.
    func frames() -> PhotoFrames {
        let f = PhotoFrames()
        f.page = CGRect(x: 0, y: 50, width: 800, height: 400)
        f.origin = CGPoint(x: 0, y: -50)
        let s = StripFrame()
        s.rect = CGRect(x: 100, y: 200, width: 300, height: 40)
        s.places = ["a": CGRect(x: 0, y: 0, width: 50, height: 40), "b": CGRect(x: 54, y: 0, width: 50, height: 40)]
        f.strips = ["a": s, "b": s]
        return f
    }

    @Test func placeOfAPhotoInTheTimeLine() {
        let f = frames()
        #expect(f.scroll == 100)
        #expect(f.frame("a") == CGRect(x: 100, y: 150, width: 50, height: 40))
        #expect(f.frame("b") == CGRect(x: 154, y: 150, width: 50, height: 40))
    }

    @Test func photoAtAPoint() {
        let f = frames()
        #expect(f.photo(at: CGPoint(x: 160, y: 160)) == "b")
        #expect(f.photo(at: CGPoint(x: 80, y: 160)) == nil)
        #expect(f.photo(at: CGPoint(x: 152, y: 160)) == nil)
        // A point above the visible area has no photo.
        #expect(f.photo(at: CGPoint(x: 160, y: 20)) == nil)
    }

    @Test func nearestPhotoAndPinchAnchor() throws {
        let f = frames()
        #expect(f.nearest(to: CGPoint(x: 400, y: 170))?.photo == "b")
        f.pointer = CGPoint(x: 179, y: 160)
        let a = try #require(PinchAnchor(at: f.pinchPoint, in: f))
        #expect(a.photo == "b")
        #expect(a.unit == 0.25)
        #expect(a.outside == 0)
        #expect(a.drift(in: f) == 0)
        // The page scrolls 10 points down. The photo moves 10 points up.
        f.origin.y -= 10
        #expect(a.drift(in: f) == -10)
    }

    @Test func restZoomIsSmallerOnALargePhoto() {
        #expect(PhotoFrames.restZoom(CGSize(width: 48, height: 36)) == 1.25)
        #expect(PhotoFrames.restZoom(CGSize(width: 100, height: 75)) == 1.25)
        #expect(PhotoFrames.restZoom(CGSize(width: 150, height: 200)) == 1.125)
        #expect(PhotoFrames.restZoom(CGSize(width: 320, height: 240)) == 1.078125)
        // The photo under the pointer shows whole.
        let f = frames()
        f.whole = ["a"]
        #expect(f.zoom("a") == 1)
        #expect(f.zoom("b") == 1.25)
    }

    @Test func pinchBesideAShortRowKeepsThatRow() throws {
        let f = PhotoFrames()
        f.page = CGRect(x: 0, y: 0, width: 1000, height: 600)
        // A short row at the height of the point, and a long row below it. The long row has a photo nearer to the point.
        let short = StripFrame(), long = StripFrame()
        short.rect = CGRect(x: 0, y: 100, width: 1000, height: 40)
        short.places = ["short": CGRect(x: 0, y: 0, width: 40, height: 40)]
        long.rect = CGRect(x: 0, y: 160, width: 1000, height: 40)
        long.places = ["long": CGRect(x: 780, y: 0, width: 40, height: 40)]
        f.strips = ["short": short, "long": long]
        let a = try #require(PinchAnchor(at: CGPoint(x: 800, y: 130), in: f))
        #expect(a.photo == "short")
        #expect(a.unit == 0.75)
        // The point is 8 points below the short row. The distance stays 8 points when the photo grows.
        let b = try #require(PinchAnchor(at: CGPoint(x: 20, y: 148), in: f))
        #expect(b.photo == "short")
        #expect(b.outside == 8)
        short.places = ["short": CGRect(x: 0, y: 0, width: 80, height: 80)]
        #expect(b.drift(in: f) == 40)
    }

    @Test func pinchPointWithoutPointerIsTheMiddle() {
        let f = frames()
        #expect(f.pinchPoint == CGPoint(x: 400, y: 250))
        f.pointer = CGPoint(x: 10, y: 10)
        #expect(f.pinchPoint == CGPoint(x: 400, y: 250))
    }

    /// A page of 400 points with albums of one photo of 100 × 100. Each row is 124 points high, with 6 points between the rows.
    func album(count: Int, scroll: CGFloat) -> PhotoFrames {
        let f = PhotoFrames()
        f.page = CGRect(x: 0, y: 0, width: 800, height: 400)
        f.origin = CGPoint(x: 0, y: -scroll)
        for i in 0..<count {
            let s = StripFrame()
            s.inset = 12
            s.side = 100
            s.order = ["p\(i)"]
            s.sizes = [CGSize(width: 100, height: 100)]
            s.rect = CGRect(x: 0, y: CGFloat(i) * 130 + 12, width: 800, height: 100)
            s.places = ["p\(i)": CGRect(x: 0, y: 0, width: 100, height: 100)]
            f.strips["p\(i)"] = s
        }
        return f
    }

    @Test func pinchPlanKeepsTheAnchorAndTheFarStrips() throws {
        let f = album(count: 20, scroll: 1000)
        // The point is in the middle of the photo 9, which is at 1182 in the content.
        let a = try #require(PinchAnchor(at: CGPoint(x: 50, y: 232), in: f))
        #expect(a.photo == "p9" && a.unit == 0.5)
        let plan = try #require(PinchPlan(anchor: a, in: f, scroll: 1000, content: 2660))
        let step = plan.step(to: 2)
        // The strips from 8 to 10 show or are near the view. The strip 8 is 100 points higher, and the middle of the photo moves by 50 points.
        #expect((0..<20).filter { f.strips["p\($0)"]?.pinchScale == 2 } == [8, 9, 10])
        #expect(step.scroll == 1150)
        #expect(step.content == 2960)
        // The end of the pinch changes all strips.
        let end = plan.step(to: 2, all: true)
        #expect(f.allStrips.allSatisfy { $0.pinchScale == 2 })
        #expect(end.scroll == 1950)
        #expect(end.content == 4660)
    }

    @Test func pinchPlanStopsAtTheTop() throws {
        let f = album(count: 20, scroll: 0)
        let a = try #require(PinchAnchor(at: CGPoint(x: 50, y: 192), in: f))
        #expect(a.photo == "p1")
        let plan = try #require(PinchPlan(anchor: a, in: f, scroll: 0, content: 2660))
        let step = plan.step(to: 0.5)
        #expect(step.scroll == 0)
        // The page cannot scroll up, so the view shows the rows up to 400 points: rows of 74 points.
        #expect((0..<5).allSatisfy { f.strips["p\($0)"]?.pinchScale == 0.5 })
        #expect(f.strips["p19"]?.pinchScale == 1)
    }

    @Test func stripHasTheHeightOfItsRows() {
        let s = StripFrame()
        s.side = 100
        s.sizes = Array(repeating: CGSize(width: 100, height: 100), count: 4)
        s.rowWidth = 210
        #expect(s.height(scale: 1) == 206)
        #expect(s.height(scale: 0.5) == 106)
        #expect(s.height(scale: 2) == 818)
    }

    /// A side bar right of the page with one strip. The strip has its place in the time line, so the scroll of the page does not move it.
    @Test func stripOfTheSidebar() {
        let f = frames()
        f.sidebar = CGRect(x: 800, y: 50, width: 300, height: 400)
        let s = StripFrame()
        s.inSidebar = true
        s.rect = CGRect(x: 810, y: 100, width: 280, height: 40)
        s.places = ["l": CGRect(x: 10, y: 0, width: 40, height: 40)]
        f.strips["l"] = s
        #expect(f.frame("l") == CGRect(x: 820, y: 100, width: 40, height: 40))
        f.origin.y -= 100
        #expect(f.frame("l") == CGRect(x: 820, y: 100, width: 40, height: 40))
        #expect(f.photo(at: CGPoint(x: 830, y: 110)) == "l")
        // The pinch anchor and the strips of the page do not include the side bar.
        #expect(f.nearest(to: CGPoint(x: 830, y: 110))?.photo != "l")
        #expect(f.visibleStrips.allSatisfy { !$0.inSidebar })
        // A pinch over the side bar has its anchor in the side bar.
        #expect(!f.pointerInSidebar)
        #expect(f.sidebarPinchPoint == CGPoint(x: 950, y: 250))
        f.pointer = CGPoint(x: 840, y: 110)
        #expect(f.pointerInSidebar)
        let a = PinchAnchor(at: f.sidebarPinchPoint, in: f, inSidebar: true)
        #expect(a?.photo == "l")
        #expect(a?.inSidebar == true)
        // A closed side bar has no photos at a point.
        f.sidebar = .zero
        #expect(f.photo(at: CGPoint(x: 830, y: 110)) == nil)
    }
}

@Suite struct PageChoices {
    @Test func aSearchLooksInAllYearsAndGoesBack() {
        var c = PageChoice(decade: 1970)
        #expect(!c.showsTitles)
        c.filter.text = "kesä"
        #expect(c.decade == nil && !c.showsTitles)
        c.filter.text = "kesäl"
        c.filter.text = ""
        #expect(c.decade == 1970)
    }

    @Test func aDecadeOfTheResultStays() {
        var c = PageChoice(decade: 1970)
        c.filter.topic = "hautaj"
        c.choose(1950)
        c.filter.text = "isoäiti"
        #expect(c.decade == 1950)
        c.filter = AlbumFilter()
        #expect(c.decade == 1950)
        c.choose(nil)
        #expect(c.showsTitles)
    }

    @Test func searchFindsTheYear() {
        let f = AlbumFilter(text: "1974")
        #expect(f.matches("Kesäloma", year: "7.1974"))
        #expect(!f.matches("Kesäloma", year: "7.1973"))
        // A text without a digit looks only at the name.
        #expect(!AlbumFilter(text: "n.").matches("Kesäloma", year: "n. 1974"))
    }
}

/// Two albums and four loose photos. The album K is from 1955 and the album J from 1975. All names are made up.
@Suite struct Pages {
    func page(_ choice: PageChoice) -> Page {
        let data = PhotoData(json: [
            "groups": [["k1", "k2", "k3"], ["j1", "j2"]], "names": ["Kesä", "Joulu"],
            "single": ["m1", "m2", "v1", "v2"],
            "type": [
                "m1": [60, 60, "mustavalkoinen", ""], "m2": [60, 60, "mustavalkoinen", ""],
                "v1": [125, 88, "värikuva", ""], "v2": [125, 88, "värikuva", ""],
            ],
            "firstYears": ["k1": 1955, "k2": 1955, "k3": 1955, "j1": 1975, "j2": 1975, "m1": 1955, "m2": 1955, "v1": 1955, "v2": 1975],
        ])
        let sorting = Sorting(data: data, state: UserState())
        return choice.page(of: sorting, sorting.timeline())
    }

    @Test func theDecadeOfTheLoosePhotosGoesWithTheSearch() {
        var c = PageChoice(decade: 1970)
        c.filter.text = "kesä"
        c.looseFilter.selection = "d1950"
        #expect(page(c).looseSections.map(\.decade) == [1950])
        // The page goes back to the 1970s, so the side bar shows all loose photos of the 1970s.
        c.filter.text = ""
        #expect(c.decade == 1970 && c.looseFilter.selection == "")
        #expect(page(c).looseSections.flatMap(\.photos) == ["v2"])
        // A colour is a choice in each decade, so it stays.
        c.looseFilter.selection = "bw"
        c.choose(1950)
        #expect(page(c).looseSections.flatMap(\.photos) == ["m1", "m2"])
        #expect(page(c).looseMenu.now.title == "Mustavalkoiset")
    }

    @Test func theCountsAgreeWithTheAlbums() {
        var c = PageChoice()
        #expect(page(c).rows == [Page.Row(decade: 1950, inAlbums: 3, loose: 3, found: 0), Page.Row(decade: 1970, inAlbums: 2, loose: 1, found: 0)])
        c.filter.topic = "joulu"
        #expect(page(c).decades.flatMap(\.albums).map(\.key) == ["j1"])
        #expect(page(c).rows.map(\.found) == [0, 1])
        c.choose(1950)
        #expect(page(c).decades.isEmpty && page(c).foundInAllYears == 1)
        #expect(page(c).topics.first?.title == "1950-luvun albumit" && page(c).topics.first?.count == 1)
    }

    @Test func theKeysGoThroughThePhotos() {
        let p = page(PageChoice())
        #expect(p.blocks == [["k1", "k2", "k3"], ["j1", "j2"], ["m1", "m2", "v1"], ["v2"]])
        #expect(p.photo(.photos(1), from: "k1") == "k2")
        #expect(p.photo(.photos(10), from: "k1") == "k3")
        #expect(p.photo(.photos(1), from: "k3") == nil)
        #expect(p.photo(.photos(-1), from: "k1") == nil)
        #expect(p.photo(.first, from: "k3") == "k1" && p.photo(.last, from: "k1") == "k3")
        #expect(p.photo(.block(1), from: "k2") == "j1" && p.photo(.block(-1), from: "m2") == "j1")
        #expect(p.photo(.block(-1), from: "k2") == nil && p.photo(.block(1), from: "v2") == nil)
        // The loose photos are one list over the decades.
        #expect(p.photo(.photos(1), from: "v1") == "v2")
        // A hidden photo has no other photo beside it.
        var c = PageChoice()
        c.looseFilter.selection = "bw"
        #expect(page(c).photo(.photos(1), from: "v1") == nil && page(c).sequence(of: "v1") == ["v1"])
    }

    @Test func aPhotoMovesInItsOwnPlace() {
        let p = page(PageChoice())
        let album = p.order(moving: "k1", by: 1)
        #expect(album?.place == .album("k1") && album?.photos == ["k2", "k1", "k3"])
        #expect(p.order(moving: "k3", by: 1) == nil && p.order(moving: "k1", by: -1) == nil)
        let loose = p.order(moving: "v1", by: -1)
        #expect(loose?.place == .loose(decade: 1950) && loose?.photos == ["m1", "v1", "m2"])
        // A loose photo does not move to the next decade.
        #expect(p.order(moving: "v1", by: 1) == nil)
    }
}

@Suite struct LooseFilters {
    /// Four loose photos: two black and white from the 1950s, two colour photos from the 1980s. Two photos have tags.
    func sorting(_ state: UserState = UserState()) -> Sorting {
        Sorting(data: PhotoData(json: [
            "groups": [["a1", "a2"]],
            "single": ["m1", "m2", "v1", "v2"],
            "type": [
                "m1": [60, 60, "mustavalkoinen", ""], "m2": [60, 60, "mustavalkoinen", ""],
                "v1": [125, 88, "värikuva", ""], "v2": [125, 88, "värikuva", ""],
            ],
            "firstYears": ["a1": 1975, "a2": 1975, "m1": 1955, "m2": 1955, "v1": 1985, "v2": 1985],
            "tags": ["m1": ["talvi"], "v2": ["talvi", "lapset"]],
        ]), state: state)
    }

    @Test func choicesWithCounts() {
        let s = sorting()
        #expect(LooseFilter.all(s).count == 4)
        let groups = LooseFilter().groups(s)
        #expect(groups.map(\.title) == ["Väri", "Aika", "Aihe"])
        #expect(groups[0].choices.map(\.count) == [2, 2])
        #expect(groups[1].choices.map(\.id) == ["d1950", "d1980"])
        // Only the topics with photos show, in the order of the review page.
        #expect(groups[2].choices.map(\.title) == ["Lapset ja vauvat", "Talvi ja lumi"])
        #expect(groups[2].choices.map(\.count) == [1, 2])
    }

    @Test func selectedChoiceStaysWithNoPhotos() {
        let groups = LooseFilter(selection: "tautot").groups(sorting())
        #expect(groups[2].choices.contains { $0.id == "tautot" && $0.count == 0 })
    }

    @Test func sectionsByDecade() {
        let s = sorting()
        let t = s.timeline()
        #expect(LooseFilter().sections(t, s).map(\.title) == ["1950-luku", "1980-luku"])
        #expect(LooseFilter(selection: "ttalvi").sections(t, s).map(\.photos) == [["m1"], ["v2"]])
        #expect(LooseFilter(selection: "col").sections(t, s).map(\.decade) == [1980])
        #expect(LooseFilter(selection: "d1950").sections(t, s).map(\.photos) == [["m1", "m2"]])
    }

    @Test func oneDecadeHasItsColoursApart() {
        let s = sorting(), t = s.timeline()
        #expect(LooseFilter().sections(t, s, decade: 1950).map(\.title) == ["Mustavalkoiset"])
        #expect(LooseFilter().sections(t, s, decade: 1980).map(\.id) == ["1980col"])
        #expect(LooseFilter.all(s, decade: 1980).title == "1980-luvun irtokuvat")
        #expect(LooseFilter.all(s, decade: 1980).count == 2)
        #expect(LooseFilter().groups(s, decade: 1980).map(\.title) == ["Väri", "Aihe"])
    }

    @Test func sectionsKeepTheOrderOfTheUser() {
        var state = UserState()
        state.albums[looseOrderKey] = AlbumInfo()
        state.albums[looseOrderKey]!.order = ["m2", "m1"]
        let s = sorting(state)
        #expect(LooseFilter().sections(s.timeline(), s).first?.photos == ["m2", "m1"])
    }

    @Test func mergeKeepsHiddenPhotosInPlace() {
        // b and d are hidden. The shown photos a, c and e change their order.
        #expect(LooseFilter.merge(["a", "b", "c", "d", "e"], shown: ["e", "a", "c"]) == ["e", "b", "a", "d", "c"])
        // The new photo x comes after c.
        #expect(LooseFilter.merge(["a", "b", "c", "d"], shown: ["a", "c", "x"]) == ["a", "b", "c", "x", "d"])
        // A new first photo comes before the first shown photo.
        #expect(LooseFilter.merge(["b", "a"], shown: ["x", "a"]) == ["b", "x", "a"])
        #expect(LooseFilter.merge([], shown: ["x"]) == ["x"])
    }

    @Test func timelineWithoutLoosePhotos() {
        let s = sorting()
        let t = s.timeline()
        #expect(t.count == 3)
        let albums = AlbumFilter().apply(to: t) { s.name(of: $0) }
        #expect(albums.map(\.decade) == [s.dating(ofAlbum: "a1").decade])
        #expect(albums.allSatisfy { $0.loose.isEmpty })
    }
}

@Suite struct Imports {
    @Test func newPhotosBecomeLoosePhotos() {
        var data = PhotoData(json: ["groups": [["a1", "a2"]], "names": ["Ryhmä 1"], "single": ["s1", "s2"], "gone": ["s2"], "title": "Albumi"])
        data.addLoose(["n2", "n1"], seen: ["a1", "s2", "n1", "n2"])
        #expect(data.groups == [["a1", "a2"]])
        #expect(data.names == ["Ryhmä 1"])
        #expect(data.single == ["n1", "n2", "s1", "s2"])
        // s2 came back. a2 and s1 are not in the source albums now.
        #expect(data.gone == ["a2", "s1"])
        #expect(data.json["title"] == "Albumi")
        #expect(data.json["gone"] == ["a2", "s1"])
    }

    @Test func aYearComesFromPhotosWhenItIsNewOrChanges() throws {
        var data = PhotoData(json: ["single": ["s1", "s2"], "firstYears": ["s1": 1962]])
        data.readYears(["s1": 2026, "s2": 2026])
        // The year of the scan does not replace the earlier year of s1.
        #expect(data.firstYears == ["s1": 1962, "s2": 2026])
        data.readYears(["s1": 2026, "s2": 2026])
        #expect(data.firstYears == ["s1": 1962, "s2": 2026])
        // The date of s1 was written to Photos, and the user changed s2 in Photos.
        data.readYears(["s1": 1962, "s2": 1980])
        #expect(data.firstYears == ["s1": 1962, "s2": 1980])
        data.readYears(["s1": 1965])
        #expect(data.firstYears == ["s1": 1965, "s2": 1980])
        // The date of an album is in Photos already, so the earlier year of the photo goes away.
        var written = PhotoData(json: ["single": ["s1"], "firstYears": ["s1": 1962]])
        written.readYears(["s1": 1970], shown: ["s1": 1970])
        #expect(written.firstYears == ["s1": 1970])
        let saved = PhotoData(file: try #require(data.file))
        #expect(saved?.firstYears == data.firstYears && saved?.photosYears == ["s1": 1965, "s2": 1980])
    }

    /// A scan of Photos: the name, the year and the caption of each photo.
    func scan(_ photos: [(String, Int, String?)]) -> LibraryScan {
        var s = LibraryScan()
        for (name, year, caption) in photos { s.add(.init(name: name, id: "id-" + name, albums: ["Albumi"], year: year, caption: caption)) }
        return s
    }

    @Test func aScanHasEachPhotoOnce() {
        var s = scan([("p", 1960, "Kesä")])
        s.add(.init(name: "p", id: "id-p", albums: ["Toinen"]))
        #expect(s.photos.count == 1 && s.photos[0].albums == ["Albumi", "Toinen"] && s.photos[0].caption == "Kesä")
    }

    @Test func aSyncTakesTheChangesOfPhotos() {
        var data = PhotoData(json: ["single": ["a", "b", "c", "d"], "cap": ["a": "Vanha", "b": "Poistettu", "c": "Tiedostosta"]])
        data.readYears(["a": 2026, "b": 2026, "c": 2026, "d": 2026])
        let now = scan([("a", 1961, "Uusi"), ("b", 2026, nil), ("c", 2026, nil), ("n", 1985, nil)])
        #expect(data.newPhotos(in: now) == ["n"])
        // Only the files of the photos whose caption went away are read.
        #expect(data.captionsToCheck(in: now) == ["b", "c"])
        let new = ["n": PhotoDetails(type: PrintType(long: 60, short: 60, colour: "värikuva"), tags: ["talvi"], caption: "Hiihto")]
        let known = KnownPhotos(shownYears: [:], fileCaptions: ["c": "Tiedostosta"])
        let changed = data.merge(now, sources: ["S"], new: new, known: known, at: Date(timeIntervalSince1970: 5))
        #expect(changed)
        #expect(data.captions == ["a": "Uusi", "c": "Tiedostosta", "n": "Hiihto"])
        #expect(data.single == ["a", "b", "c", "d", "n"] && data.gone == ["d"])
        #expect(data.firstYears == ["a": 1961, "b": 2026, "c": 2026, "d": 2026, "n": 1985])
        #expect(data.tags == ["n": ["talvi"]] && data.types["n"]?.long == 60)
        #expect(data.sources == ["S"] && data.albums["n"] == ["Albumi"] && data.synced == 5)
        // The same photos again change nothing on the time line.
        let knownAgain = KnownPhotos(shownYears: [:], fileCaptions: ["c": "Tiedostosta", "n": "Hiihto"])
        let changedAgain = data.merge(now, sources: ["S"], new: [:], known: knownAgain)
        #expect(!changedAgain)
    }

    @Test func anImportLeavesTheKnownPhotosForTheSync() throws {
        let store = try Stores().store(), project = store.project
        var data = PhotoData(json: ["single": ["p"], "cap": ["p": "Kesä 1971"]])
        _ = data.merge(scan([("p", 1971, "Kesä 1971")]), sources: ["S"], new: [:], known: KnownPhotos(shownYears: [:]))
        // The user changes the date of p in Photos. Then the user imports a new photo before the next sync.
        let now = scan([("p", 1975, "Kesä 1971"), ("n", 1980, nil)])
        _ = data.merge(now, sources: ["S"], new: [:], known: nil)
        #expect(data.photosYears == ["p": 1971, "n": 1980])
        project.save(data: data, ids: [:])
        store.reload()
        var synced = data
        let changed = synced.merge(now, sources: ["S"], new: [:], known: KnownPhotos(shownYears: store.sorting.shownYears))
        store.take(synced, ids: ["p": "id-p"], from: data, changed: changed)
        #expect(store.sorting.dating(of: "p").year == 1975)
        #expect(project.ids == ["p": "id-p"])
    }

    @Test func aSyncDoesNotReplaceAnImportThatCameDuringIt() throws {
        let store = try Stores().store(), base = try #require(store.project.data())
        var reads = 0
        store.photosChanged = { reads += 1 }
        let imported = PhotoData(json: ["single": ["n"]])
        store.replace(with: Project.Files(data: imported.file, ids: ["n": "id-n"]), state: UserState(), name: "Tuonti")
        var synced = base
        synced.captions["s1"] = "Kesä"
        store.take(synced, ids: [:], from: base, changed: true)
        #expect(store.project.data() == imported && store.project.ids == ["n": "id-n"])
        #expect(reads == 1)
    }

    @Test func aPhotoThatComesBackKeepsItsAlbum() {
        var data = PhotoData(json: ["single": ["s1", "s2"]])
        let state = UserState(json: ["moves": ["s1": ["to": "new:Joulu"]]])
        data.addLoose([], seen: ["s2"])
        #expect(Sorting(data: data, state: state).albumsWithPhotos.isEmpty)
        data.addLoose([], seen: ["s1", "s2"])
        #expect(Sorting(data: data, state: state).album("new:Joulu")?.photos == ["s1"])
    }

    @Test func photoDataKeepsTheFile() throws {
        let text = #"{"cap":{"b1":"Häät 1953"},"extra":{"x":[1,2.5,true,null]},"single":["s1"],"type":{"a1":[88,125,"värikuva"],"bad":[1]}}"#
        var data = try #require(PhotoData(file: Data(text.utf8)))
        #expect(data.types["a1"] == PrintType(long: 88, short: 125, colour: "värikuva"))
        #expect(data.types["bad"] == nil)
        // A file that does not change is written back in the same form.
        #expect(String(decoding: try #require(data.file), as: UTF8.self) == text)
        data.addTypes(["s1": PrintType(long: 60, short: 60, colour: "mustavalkoinen", corners: "suorat kulmat")])
        data.synced = 12.5
        let file = try #require(data.file)
        let again = try #require(PhotoData(file: file))
        #expect(again.types["s1"]?.corners == "suorat kulmat")
        #expect(again.types["a1"] == data.types["a1"])
        #expect(again.json["extra"] == data.json["extra"])
        #expect(again.synced == 12.5)
        #expect(again.json["type"]?["a1"] == [88, 125, "värikuva"])
    }

    @Test func stateDocumentsReadTheirValues() {
        var info = AlbumInfo(name: "Juhannus")
        _ = info.setYear(from: "n. 24.6.1968")
        info.order = ["a2", "a1"]
        let state = UserState(json: [
            "groups": ["a1": info.json(key: "a1", at: "now"), "x": "not an object"],
            "moves": ["s1": ["to": "a1"], "s2": ["to": ""]],
            "years": ["s1": ["year": 1961], "s2": ["year": "1972"], "s3": ["year": 0]],
        ])
        #expect(state.albums == ["a1": info])
        #expect(state.moves == ["s1": "a1"])
        #expect(state.years == ["s1": 1961, "s2": 1972])
        #expect(AlbumInfo(json: ["year": 1968]).year == "1968")
    }

    @Test func undoOfAnImportBringsBackTheWork() throws {
        let (store, undo) = try Undo().store()
        let project = store.project
        Undo().act(undo) { store.rename(album: "a1", to: "Juhannus") }
        let beforeFiles = project.files()
        let beforeState = store.state
        let data = try JSONSerialization.data(withJSONObject: [
            "groups": [["a1", "a2", "a3"], ["b1", "b2"], ["c1", "c2"]], "single": ["n1", "s1", "s2"],
            "names": ["Ryhmä 1", "Ryhmä 2", "Ryhmä 3"],
        ])
        var target = store.state
        target.moves["n1"] = "a1"
        undo.beginUndoGrouping()
        store.replace(with: Project.Files(data: data, ids: ["n1": "id-n1"]), state: target, name: "Tuonti")
        undo.endUndoGrouping()
        #expect(store.sorting.albums.first?.photos.contains("n1") == true)
        #expect(store.sorting.albums.map(\.key).contains("c1"))
        #expect(store.sorting.name(of: "a1") == "Juhannus")
        #expect(undo.undoActionName == "Tuonti")
        var reads = 0
        store.photosChanged = { reads += 1 }
        undo.undo()
        #expect(reads == 1)
        #expect(store.state == beforeState)
        #expect(project.files() == beforeFiles)
        #expect(!store.sorting.albums.map(\.key).contains("c1"))
        let again = Store(project: Project(folder: project.folder))
        #expect(again.state == beforeState)
        undo.redo()
        #expect(store.state == target)
        #expect(store.sorting.albums.map(\.key).contains("c1"))
    }
}

@Suite struct Changes {
    @Test func readsTheChanges() throws {
        #expect(try Change(json: ["op": "rename", "album": "a1", "name": "Juhannus"]) == .rename(album: "a1", name: "Juhannus"))
        #expect(throws: ChangeError.missing("name")) { try Change(json: ["op": "rename", "album": "a1"]) }
        #expect(throws: ChangeError.unknownOperation("delete")) { try Change(json: ["op": "delete"]) }
    }

    @Test func allChangesAreOneUndoStep() throws {
        let (store, undo) = try Undo().store()
        let before = store.state
        let made = try store.apply([
            .rename(album: "a1", name: "Juhannus"),
            .setYear(album: "a1", year: "n. 1968"),
            .merge(source: "b1", target: "a1", name: nil),
            .newAlbum(photos: ["s1"], name: "Joulu"),
            .move(photos: ["s2"], album: "new:Joulu"),
        ], name: "Muutokset")
        #expect(made == ["new:Joulu"])
        #expect(store.sorting.name(of: "a1") == "Juhannus")
        #expect(store.photos(in: .album("a1")) == ["a1", "a2", "a3", "b1", "b2"])
        #expect(store.photos(in: .album("new:Joulu")) == ["s1", "s2"])
        #expect(undo.undoActionName == "Muutokset")
        undo.undo()
        #expect(store.state == before)
    }

    @Test func aNewAlbumWithAUsedNameGetsTheLaterChanges() throws {
        let store = try Stores().store()
        store.rename(album: "a1", to: "Joulu")
        let made = try store.apply([.newAlbum(photos: ["s1"], name: "Joulu"), .move(photos: ["s2"], album: "new:Joulu")], name: "Muutokset")
        #expect(made == ["new:Joulu 2"])
        #expect(store.photos(in: .album("new:Joulu 2")) == ["s1", "s2"])
        #expect(store.sorting.album("new:Joulu") == nil)
    }

    @Test func aPhotoGoesToTheAlbumThatShowsTheName() throws {
        let store = try Stores().store()
        #expect(store.add(["s1"], toAlbumNamed: "Joulu") == "new:Joulu")
        store.rename(album: "new:Joulu", to: "Pääsiäinen")
        // No album shows the name now, so the photo goes to a new album with this name, not to the renamed album.
        let key = try #require(store.add(["s2"], toAlbumNamed: " Joulu "))
        #expect(key != "new:Joulu" && store.sorting.name(of: key) == "Joulu")
        #expect(store.photos(in: .album("new:Joulu")) == ["s1"])
        // The next photo finds the album by its name.
        #expect(store.add(["b2"], toAlbumNamed: "Joulu") == nil)
        #expect(store.photos(in: .album(key)) == ["s2", "b2"])
    }

    @Test func aNameIsFreeAgainAfterTheAlbumGoes() throws {
        let store = try Stores().store()
        store.delete(album: store.newAlbum(["s1"], name: "Joulu"))
        let key = store.newAlbum(["s2"], name: "Joulu")
        #expect(store.sorting.name(of: key) == "Joulu")
    }

    @Test func aWrongChangeMakesNoChange() throws {
        let (store, _) = try Undo().store()
        let before = store.state
        #expect(throws: ChangeError.unknownAlbum("x")) {
            try store.apply([.rename(album: "a1", name: "Juhannus"), .merge(source: "x", target: "a1", name: nil)], name: "Muutokset")
        }
        #expect(throws: ChangeError.badYear("joskus")) {
            try store.apply([.setYear(album: "a1", year: "joskus")], name: "Muutokset")
        }
        #expect(store.state == before)
    }
}

@Suite struct Zooms {
    let fit = CGRect(x: 0, y: 0, width: 100, height: 100)

    @Test func pinchKeepsThePointUnderTheFingers() {
        var z = ZoomPan()
        z.pinch(by: 2, at: CGPoint(x: 100, y: 50), fit: fit)
        #expect(z.zoom == 2 && z.pan == CGSize(width: -50, height: 0))
        z.pinch(by: 3, at: CGPoint(x: 100, y: 50), fit: fit)
        #expect(z.zoom == 3 && z.pan == CGSize(width: -100, height: 0))
        z.endPinch(fit: fit, area: fit)
        #expect(z.pinchStart == nil && z.zoom == 3 && z.pan == CGSize(width: -100, height: 0))
    }

    @Test func pinchSpringsBack() {
        var z = ZoomPan()
        z.pinch(by: 0.6, at: CGPoint(x: 20, y: 20), fit: fit)
        z.endPinch(fit: fit, area: fit)
        #expect(z.isAtFit)
        z.pinch(by: 20, at: CGPoint(x: 50, y: 50), fit: fit)
        #expect(z.zoom == ZoomPan.maxZoom * 1.15)
        z.endPinch(fit: fit, area: fit)
        #expect(z.zoom == ZoomPan.maxZoom && z.pan == .zero)
    }

    @Test func dragMovesOnlyAZoomedPhotoInTheArea() {
        var z = ZoomPan()
        z.drag(by: CGSize(width: 30, height: 0), fit: fit, area: fit)
        #expect(z.isAtFit)
        z.pinch(by: 2, at: CGPoint(x: 50, y: 50), fit: fit)
        z.endPinch(fit: fit, area: fit)
        z.drag(by: CGSize(width: 30, height: 0), fit: fit, area: fit)
        z.drag(by: CGSize(width: 500, height: -10), fit: fit, area: fit)
        #expect(z.pan == CGSize(width: 50, height: -10))
        z.endDrag()
        z.move(by: CGSize(width: -20, height: 0), fit: fit, area: fit)
        #expect(z.pan == CGSize(width: 30, height: -10))
        z.reset()
        #expect(z.isAtFit && !z.isZoomed)
    }

    @Test func smallPhotoStaysInTheArea() {
        let area = CGRect(x: -100, y: 0, width: 300, height: 100)
        #expect(ZoomPan.clamp(CGSize(width: 500, height: 0), zoom: 1, fit: fit, area: area) == CGSize(width: 100, height: 0))
    }
}

@Suite struct LargePhotos {
    /// Gives the images only when the test asks for it, so that the test can choose their order.
    final class Loader {
        private var waiting: [String: CheckedContinuation<String?, Never>] = [:]
        private(set) var asked: [String] = []

        func load(_ name: String) async -> String? {
            asked.append(name)
            return await withCheckedContinuation { waiting[name] = $0 }
        }

        /// Gives an image to its load. Waits first until the load has started.
        func give(_ name: String) async {
            while waiting[name] == nil { await Task.yield() }
            waiting.removeValue(forKey: name)!.resume(returning: name)
        }
    }

    @Test func aLateImageOfAnotherPhotoDoesNotShow() async {
        let large = LargePhoto<String>(), loader = Loader()
        let a = Task { await large.show("a") { await loader.load($0) } }
        while loader.asked != ["a"] { await Task.yield() }
        let b = Task { await large.show("b") { await loader.load($0) } }
        await loader.give("b")
        await b.value
        await loader.give("a")
        await a.value
        #expect(large.image(of: "b") == "b")
        #expect(large.image(of: "a") == nil)
    }

    @Test func aPhotoGetsItsSharpImageOnEachVisit() async {
        let large = LargePhoto<String>()
        var count = 0
        func sharpen() async { await large.sharpen("a") { count += 1; return $0 + " sharp" } }
        await large.show("a") { $0 }
        #expect(large.image(of: "a") == "a")
        await sharpen()
        await sharpen()
        #expect(large.image(of: "a") == "a sharp" && count == 1)
        await large.show("b") { $0 }
        // The page is at b now, so a gets no image.
        await sharpen()
        #expect(count == 1)
        await large.show("a") { $0 }
        #expect(large.image(of: "a") == "a")
        await sharpen()
        #expect(large.image(of: "a") == "a sharp" && count == 2)
        large.clear()
        #expect(large.image(of: "a") == nil)
    }
}

@Suite struct MCPMessages {
    @Test func readsTheHeadAndTheArgumentsOfACall() throws {
        let line = Data(#"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"move","arguments":{"changes":[{"op":"loose","photos":["s1"]}]}}}"#.utf8)
        let head = try JSONDecoder().decode(MCP.Head.self, from: line)
        #expect(head.id == .number(7) && head.method == "tools/call")
        let call = try #require(try JSONDecoder().decode(MCP.Request<MCP.CallParams>.self, from: line).params)
        #expect(call.name == "move")
        let change = try #require(call.arguments?["changes"].flatMap { if case .array(let a) = $0 { a.first } else { nil } })
        #expect(try Change(json: change) == .loose(photos: ["s1"]))
        let note = try JSONDecoder().decode(MCP.Head.self, from: Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8))
        #expect(note.id == nil)
        #expect(try JSONDecoder().decode(MCP.Head.self, from: Data(#"{"id":"a","method":"ping"}"#.utf8)).id == .text("a"))
    }

    @Test func writesAnswersAsOneLine() throws {
        let d = try #require(MCP.line(MCP.Response(id: .text("x"), result: MCP.ToolResult.text("a/b", error: true))))
        #expect(d.last == 0x0A && d.dropLast().firstIndex(of: 0x0A) == nil)
        let json = try JSONDecoder().decode(JSONValue.self, from: d)
        #expect(json["jsonrpc"] == "2.0" && json["id"] == "x")
        #expect(json["result"]?["isError"] == true)
        #expect(json["result"]?["content"] == [["type": "text", "text": "a/b"]])
        let error = try JSONDecoder().decode(JSONValue.self, from: try #require(MCP.line(MCP.ErrorResponse.unknownMethod("x", id: .number(1)))))
        #expect(error["error"]?["code"] == -32601 && error["id"] == 1)
    }

    @Test func changesNeedTexts() {
        #expect(throws: ChangeError.missing("photos")) { try Change(json: ["op": "loose", "photos": ["s1", 2]]) }
        #expect(throws: ChangeError.missing("album")) { try Change(json: ["op": "move", "photos": ["s1"], "album": 3]) }
    }
}

@Suite struct PhotoDates {
    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Helsinki")!
        return c
    }()

    func time(_ text: String) -> Date { PhotoDate(text)!.time(in: calendar)! }

    /// The days that the app writes, for example "1.1.1972".
    func days(_ sorting: Sorting, _ now: [String: Date]) -> [String: String] {
        sorting.timesToWrite(now: now, calendar: calendar).mapValues {
            let c = calendar.dateComponents([.year, .month, .day], from: $0)
            return "\(c.day!).\(c.month!).\(c.year!)"
        }
    }

    /// The photos in the order of their times in Photos after the write.
    func order(_ sorting: Sorting, _ now: [String: Date]) -> [String] {
        let after = now.merging(sorting.timesToWrite(now: now, calendar: calendar)) { $1 }
        #expect(sorting.timesToWrite(now: after, calendar: calendar).isEmpty)
        return after.keys.sorted { after[$0]! < after[$1]! }
    }

    @Test func theTimesFollowTheOrderOfTheAlbums() {
        let data = PhotoData(json: ["single": ["a", "b", "c", "d", "e", "f"], "firstYears": ["f": 1955]])
        var state = UserState()
        for (key, year, photos) in [("new:1", "1955", ["c", "a"]), ("new:2", "1.5.1955", ["e"]), ("new:3", "1955", ["d", "b"])] {
            var info = AlbumInfo(name: key)
            _ = info.setYear(from: year)
            info.order = photos
            state.albums[key] = info
            for p in photos { state.moves[p] = key }
        }
        let sorting = Sorting(data: data, state: state)
        let scan = Dictionary(uniqueKeysWithValues: sorting.photos.map { ($0, time("13.12.2026")) })
        // The time line shows the full date first. The albums with only the year come on the next day.
        let albums = sorting.sortedAlbums().flatMap(\.photos)
        #expect(albums == ["e", "c", "a", "d", "b"])
        #expect(order(sorting, scan) == ["f"] + albums)
        #expect(days(sorting, scan)["c"] == "2.5.1955" && days(sorting, scan)["f"] == "1.1.1955")
        // The same time for all photos of the year, as an earlier version wrote it, is no order.
        let same = scan.mapValues { _ in time("1955") }
        #expect(order(sorting, same) == ["f"] + albums)
    }

    @Test func eachSourceGivesOneDating() {
        var state = UserState()
        var dated = AlbumInfo(name: "X")
        _ = dated.setYear(from: "n. 24.6.1976")
        state.albums = ["new:X": dated, "new:Y": AlbumInfo(name: "Y")]
        state.moves = ["a": "new:X", "b": "new:Y", "c": "new:Y"]
        state.years = ["a": 1950, "u": 1968]
        let s = Sorting(data: PhotoData(json: [
            "single": ["a", "b", "c", "u", "k", "e", "n"], "cap": ["a": "Häät 1951", "b": "Kesä 23.5.1963", "k": "Joulu 1971"],
            "firstYears": ["b": 1975, "c": 1975, "e": 1981],
        ]), state: state)
        func check(_ photo: String, _ source: Dating.Source, _ year: Int, _ text: String, _ date: String?) {
            let d = s.dating(of: photo)
            #expect(d.source == source && d.year == year && d.text == text && d.date?.text == date, "\(photo): \(d)")
        }
        // The album of the user comes before the caption and the year of the photo.
        check("a", .user, 1976, "n. 24.6.1976", "24.6.1976")
        check("b", .caption, 1963, "23.5.1963", "23.5.1963")
        check("c", .estimate, 1975, "n. 1975", "1.1.1975")
        check("u", .user, 1968, "1968", "1.1.1968")
        check("k", .caption, 1971, "1971", "1.1.1971")
        check("e", .estimate, 1981, "n. 1981", "1.1.1981")
        // A photo without a first year shows the year of today, but Photos does not get it.
        check("n", .estimate, Sorting.thisYear, "n. \(Sorting.thisYear)", nil)
        // The photo of an album has its own year for a move to the loose photos.
        #expect(s.looseDating(of: "a").decade == 1950)
    }

    @Test func anOldCaptionKeepsTheOrderOfTheAlbum() {
        let data = PhotoData(json: [
            "single": ["x", "p1", "p2", "p3"], "cap": ["p2": "Häät 1950"],
            "firstYears": ["x": 1976, "p1": 1976, "p2": 1976, "p3": 1976],
        ])
        var state = UserState()
        var dated = AlbumInfo(name: "X")
        _ = dated.setYear(from: "1.5.1976")
        state.albums["new:X"] = dated
        var estimated = AlbumInfo(name: "Y")
        estimated.order = ["p1", "p2", "p3"]
        state.albums["new:Y"] = estimated
        state.moves = ["x": "new:X", "p1": "new:Y", "p2": "new:Y", "p3": "new:Y"]
        let sorting = Sorting(data: data, state: state)
        let scan = Dictionary(uniqueKeysWithValues: sorting.photos.map { ($0, time("13.12.2026")) })
        // The photo with the old caption gets its own year. The photo after it does not go to the first of January.
        #expect(days(sorting, scan) == ["x": "1.5.1976", "p1": "2.5.1976", "p2": "1.1.1950", "p3": "2.5.1976"])
        #expect(order(sorting, scan) == ["p2", "x", "p1", "p3"])
    }

    @Test func aMoveChangesOnlyTheMovedPhoto() {
        let old: [Double?] = [43200, 43320, 43260, 43380]
        #expect(DayOrder.times(old, noon: 43200, end: 86400) == [43200, 43230, 43260, 43380])
        #expect(DayOrder.times([nil, nil, nil], noon: 43200, end: 86400) == [43200, 43260, 43320])
        #expect(DayOrder.times([43200, 43200, 43200], noon: 43200, end: 86400) == [43200, 43260, 43320])
        #expect(DayOrder.times([nil, 43200], noon: 43200, end: 86400) == [43140, 43200])
        // There is no space between the times, so all photos get new times.
        #expect(DayOrder.times([43200, nil, 43201], noon: 43200, end: 86400) == [43200, 43260, 43320])
        let many = DayOrder.times(Array(repeating: nil, count: 3000), noon: 43200, end: 86400)
        #expect(zip(many, many.dropFirst()).allSatisfy { $0 < $1 } && many.last! < 86400)
    }

    @Test func anExactDateInPhotosStays() {
        let sorting = Sorting(data: PhotoData(json: ["single": ["p", "q"], "firstYears": ["p": 2017, "q": 2017]]), state: UserState())
        #expect(days(sorting, ["p": time("14.7.2017"), "q": time("3.2.2017")]).isEmpty)
    }

    @Test func readsTheKnownParts() {
        #expect(PhotoDate("24.6.1976")?.text == "24.6.1976")
        #expect(PhotoDate("6.1976")?.text == "1.6.1976")
        #expect(PhotoDate("1976")?.text == "1.1.1976")
        #expect(PhotoDate("31.6.1976")?.text == "1.6.1976")
        #expect(PhotoDate("5.13.1976")?.text == "1.1.1976")
        #expect(PhotoDate("") == nil && PhotoDate("kesä 1976") == nil)
    }

    @Test func givesNoonOfTheDay() {
        let c = calendar.dateComponents([.year, .month, .day, .hour], from: time("24.6.1953"))
        #expect(c.year == 1953 && c.month == 6 && c.day == 24 && c.hour == 12)
    }

    @Test func aMorePreciseDateInPhotosAgrees() {
        #expect(PhotoDate("1976")!.agrees(with: time("24.6.1976"), in: calendar))
        #expect(PhotoDate("6.1976")!.agrees(with: time("24.6.1976"), in: calendar))
        #expect(!PhotoDate("7.1976")!.agrees(with: time("24.6.1976"), in: calendar))
        #expect(!PhotoDate("1975")!.agrees(with: time("24.6.1976"), in: calendar))
    }

    @Test func writesTheDatesOfTheTimeLine() {
        var state = UserState()
        var info = AlbumInfo(name: "Kesä")
        _ = info.setYear(from: "n. 1972")
        state.albums["a1"] = info
        state.years["s1"] = 1968
        let sorting = Sorting(data: sampleData(), state: state)
        var times = Dictionary(uniqueKeysWithValues: sorting.photos.map { ($0, time("13.12.2026")) })
        times["a2"] = time("5.7.1972")
        times["a3"] = nil
        // The photo a2 has a correct date, and a3 is not in the library. The photo s2 gets its estimated year.
        // The album b1 has no date, so its photos get the dates of their captions.
        #expect(days(sorting, times)
            == ["a1": "1.1.1972", "b1": "23.5.1953", "b2": "23.5.1953", "s1": "1.1.1968", "s2": "1.1.1978"])
    }

    @Test func anAlbumWithoutADateGivesItsEstimatedYear() {
        var data = sampleData()
        data.captions = [:]
        let sorting = Sorting(data: data, state: UserState())
        #expect(days(sorting, ["b1": time("13.12.2026"), "b2": time("3.4.1955")]) == ["b1": "1.1.1955"])
        // A photo without a first year has no estimate.
        let unknown = Sorting(data: PhotoData(json: ["single": ["p"]]), state: UserState())
        #expect(days(unknown, ["p": time("3.4.1955")]).isEmpty)
    }

    @Test func aChangeInPhotosReplacesOnlyWrittenYears() {
        var data = PhotoData(json: ["single": ["p", "q", "r", "s"], "cap": ["r": "Kesä 1971"]])
        let old = ["p": 1968, "q": 2026, "r": 1971, "s": 2026]
        data.readYears(old)
        var state = UserState()
        // The year of p is in Photos already. The year of q is not.
        state.years = ["p": 1968, "q": 1960]
        data.readYears(["p": 1970, "q": 1975, "r": 1973, "s": 1980])
        let sorting = Sorting(data: data, state: state)
        #expect(sorting.yearsChangedInPhotos(since: old) == ["p": 1970, "r": 1973])
        #expect(sorting.looseDating(of: "q").year == 1960 && sorting.looseDating(of: "s").year == 1980)
        // The write of the years of the app changes nothing.
        data.readYears(["p": 1968, "q": 1960])
        #expect(Sorting(data: data, state: state).yearsChangedInPhotos(since: ["p": 2026, "q": 2026]).isEmpty)
    }

    @Test func anAlbumUsesItsOwnPhotosWhenTheirYearsAreInPhotos() {
        var data = sampleData()
        data.captions = [:]
        var state = UserState()
        state.moves = ["a2": "b1", "a3": "b1"]
        #expect(Sorting(data: data, state: state).dating(ofAlbum: "b1").year == 1955)
        // Photos gets the year of the album for all its photos. The photos that left the album a1 do not change its year.
        data.readYears(["a1": 2026, "a2": 2026, "a3": 2026, "b1": 2026, "b2": 2026])
        data.readYears(["a1": 1975, "a2": 1955, "a3": 1955, "b1": 1955, "b2": 1955])
        let sorting = Sorting(data: data, state: state)
        #expect(sorting.dating(ofAlbum: "a1").year == 1975)
        #expect(sorting.dating(ofAlbum: "b1").year == 1955)
    }
}
