import AppKit

/// Shows a photo in the Photos app. The command is `spotlight` of the scripting dictionary of Photos.
/// Photos has no documented link that opens one photo.
nonisolated enum PhotosApp {
    static let bundle = "com.apple.Photos"

    /// Shows the photo with the Photos id. Gives the reason when it cannot. At the first time, macOS asks the user for the permission.
    @concurrent static func show(_ id: String) async -> String? {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return "Kuvat-sovellusta ei löydy." }
        do {
            _ = try await NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
            // Photos does not take the event at once when it has just started.
            for _ in 0..<20 {
                do {
                    _ = try event(id).sendEvent(options: [.waitForReply, .canInteract], timeout: 60)
                    return nil
                } catch let error as NSError where error.code == Int(procNotFound) {
                    try await Task.sleep(for: .seconds(0.3))
                }
            }
            return "Kuvat-sovellus ei auennut."
        } catch let error as NSError {
            if error.code == Int(errAEEventNotPermitted) {
                return "Lupa puuttuu. Anna se kohdassa Järjestelmäasetukset → Tietosuoja ja suojaus → Automaatio."
            }
            return error.localizedDescription
        }
    }

    /// The command `spotlight media item id "…"`.
    private static func event(_ id: String) -> NSAppleEventDescriptor {
        func code(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
        let item = NSAppleEventDescriptor.record()
        item.setDescriptor(NSAppleEventDescriptor(typeCode: code("IPmi")), forKeyword: AEKeyword(keyAEDesiredClass))
        item.setDescriptor(.null(), forKeyword: AEKeyword(keyAEContainer))
        item.setDescriptor(NSAppleEventDescriptor(enumCode: OSType(formUniqueID)), forKeyword: AEKeyword(keyAEKeyForm))
        item.setDescriptor(NSAppleEventDescriptor(string: id), forKeyword: AEKeyword(keyAEKeyData))
        let event = NSAppleEventDescriptor(eventClass: code("IPXS"), eventID: code("spot"),
                                           targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: bundle),
                                           returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        if let object = item.coerce(toDescriptorType: DescType(typeObjectSpecifier)) {
            event.setParam(object, forKeyword: AEKeyword(keyDirectObject))
        }
        return event
    }
}
