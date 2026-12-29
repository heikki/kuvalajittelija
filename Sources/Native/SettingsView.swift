import SwiftUI

/// The look of the app: the look of the system, light or dark. The app keeps it between the starts.
enum Look: String, CaseIterable, Identifiable {
    case system, light, dark

    static let key = "look"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "Järjestelmän mukaan"
        case .light: "Vaalea"
        case .dark: "Tumma"
        }
    }

    /// Gives the look to all windows, sheets and menus of the app.
    func apply() {
        NSApp.appearance = switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    /// The stored look.
    static var stored: Look { UserDefaults.standard.string(forKey: key).flatMap(Look.init) ?? .system }
}

/// The settings window (⌘,).
struct SettingsView: View {
    @AppStorage(Look.key) private var look = Look.system

    var body: some View {
        Form {
            Picker("Ulkoasu", selection: $look) {
                ForEach(Look.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.radioGroup)
        }
        .padding(24)
        .frame(width: 360)
        .onChange(of: look) { look.apply() }
    }
}
