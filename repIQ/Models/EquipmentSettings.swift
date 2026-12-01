import Foundation

/// What the user's gym actually has: which plates, which bar, and how far
/// apart its dumbbells are. Kept per unit so switching lb ↔ kg doesn't lose
/// either set of choices. Saved on the profile (`profiles.equipment_settings`)
/// so it follows the account to any phone.
struct EquipmentSettings: Codable, Equatable, Sendable {
    struct PerUnit: Codable, Equatable, Sendable {
        /// Enabled plates, heaviest first. Never empty (the editor keeps one on).
        var plates: [Double]
        var barWeight: Double
        /// Gap between consecutive dumbbells on the rack.
        var dumbbellStep: Double
    }

    var lbs: PerUnit
    var kg: PerUnit

    subscript(unit: WeightUnit) -> PerUnit {
        get { unit == .lbs ? lbs : kg }
        set { if unit == .lbs { lbs = newValue } else { kg = newValue } }
    }

    static let `default` = EquipmentSettings(
        lbs: PerUnit(plates: WeightUnit.lbs.allPlates, barWeight: 45, dumbbellStep: 5),
        kg: PerUnit(plates: WeightUnit.kg.allPlates, barWeight: 20, dumbbellStep: 2.5)
    )

    // MARK: - The user's settings

    private static let storageKey = "equipmentSettings"

    /// Mirrors the profile, like `WeightUnit.current`, so prescriptions are
    /// right before the profile loads — including on an offline launch.
    static var current: EquipmentSettings {
        get {
            guard let data = UserDefaults.standard.data(forKey: storageKey),
                  let settings = try? JSONDecoder().decode(EquipmentSettings.self, from: data) else { return .default }
            return settings
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: storageKey)
            }
        }
    }
}

// MARK: - Choices offered in the editor

extension WeightUnit {
    /// Every plate the editor offers, heaviest first.
    var allPlates: [Double] {
        switch self {
        case .lbs: return [45, 35, 25, 10, 5, 2.5]
        case .kg: return [25, 20, 15, 10, 5, 2.5, 1.25]
        }
    }

    /// Standard, women's/technique and short bars.
    var barOptions: [Double] {
        switch self {
        case .lbs: return [45, 35, 33, 25, 15]
        case .kg: return [20, 15, 10, 7]
        }
    }

    var dumbbellStepOptions: [Double] {
        switch self {
        case .lbs: return [2.5, 5, 10]
        case .kg: return [1, 2, 2.5, 5]
        }
    }
}

// MARK: - Loadable weights

/// The weights a piece of equipment can actually be set to: `base + n × step`.
/// For a barbell the base is the bar and the step is a pair of the smallest
/// plate — so with no 2.5 lb plates the grid is 45, 55, 65 …, and 150 is not
/// on it even though it's a round number. Everything that prescribes a weight
/// rounds through here, never to plain multiples of an increment from zero.
struct LoadGrid: Equatable {
    let base: Double
    let step: Double

    func down(_ weight: Double) -> Double { snap(weight, .down) }
    func nearest(_ weight: Double) -> Double { snap(weight, .toNearestOrAwayFromZero) }

    private func snap(_ weight: Double, _ rule: FloatingPointRoundingRule) -> Double {
        guard step > 0 else { return weight }
        // Lighter than the bar means a fixed barbell or EZ bar (a 25 lb
        // curl), not plates on an Olympic bar: plain steps from zero, as
        // before, rather than forcing it up to the bar's weight.
        let origin = weight >= base ? base : 0
        // Rounding down, the epsilon keeps 154.9999 (floating point) from
        // dropping a step. To nearest, it breaks an exact tie downward: with
        // only 10s on a 45 bar, 155 sits between 145 and 165, and a
        // prescription should never round heavier on a coin flip.
        let nudge = rule == .down ? 1e-6 : -1e-6
        let steps = ((weight - origin) / step + nudge).rounded(rule)
        return max(0, origin + steps * step)
    }
}
