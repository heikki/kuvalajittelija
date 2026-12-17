import Foundation

/// The numbers of the grouping. The file ryhmittely.json in the project folder can change them.
/// tools/grouping-eval.py measures the numbers against the albums of the user.
/// The defaults gave the least work for the user in the measure of 17.12.2026 (482 photos, 59 albums).
nonisolated struct GroupingSettings: Codable, Equatable, Sendable {
    /// The largest average distance in one group.
    var threshold = 0.9
    /// The weight of the difference of the print size, for each mm above 0.6 mm.
    var paperWeight = 0.5
    /// The weight of the difference of black and white and colour.
    var colourWeight = 3.0
    /// The weight of the difference of the colour cast.
    var castWeight = 1.0
    /// Photos that were scanned near in time are often from one session. The distance gets smaller by this much at most.
    var timeBonus = 0.3
    /// The time in seconds where the bonus of the scan time is about a third of its maximum.
    var timeScale = 600.0

    static let fileName = "ryhmittely.json"

    init() {}

    /// Reads the settings of a project folder. A missing value keeps its default.
    static func read(from folder: URL) -> GroupingSettings {
        guard let d = try? Data(contentsOf: folder.appendingPathComponent(fileName)) else { return GroupingSettings() }
        return (try? JSONDecoder().decode(GroupingSettings.self, from: d)) ?? GroupingSettings()
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = GroupingSettings()
        threshold = try c.decodeIfPresent(Double.self, forKey: .threshold) ?? d.threshold
        paperWeight = try c.decodeIfPresent(Double.self, forKey: .paperWeight) ?? d.paperWeight
        colourWeight = try c.decodeIfPresent(Double.self, forKey: .colourWeight) ?? d.colourWeight
        castWeight = try c.decodeIfPresent(Double.self, forKey: .castWeight) ?? d.castWeight
        timeBonus = try c.decodeIfPresent(Double.self, forKey: .timeBonus) ?? d.timeBonus
        timeScale = try c.decodeIfPresent(Double.self, forKey: .timeScale) ?? d.timeScale
    }

    /// The bonus of the scan time for two photos. Gives 0 when a time is missing.
    func timeBonus(_ a: Double?, _ b: Double?) -> Double {
        guard let a, let b, timeBonus > 0, timeScale > 0 else { return 0 }
        return timeBonus * exp(-abs(a - b) / timeScale)
    }
}
