import Foundation

enum WeightUnit: String, Codable, CaseIterable, Sendable {
    case lbs
    case kg

    var displayName: String {
        switch self {
        case .lbs: return "lbs"
        case .kg: return "kg"
        }
    }

    /// Short form for tight spots: the logger ring, plate labels, "155 lb × 8".
    var symbol: String {
        switch self {
        case .lbs: return "lb"
        case .kg: return "kg"
        }
    }

    // MARK: - The user's unit

    private static let storageKey = "weightUnit"

    /// The signed-in user's unit. Every stored weight is already in it — a
    /// switch converts the user's whole history server-side
    /// (`switch_weight_unit`) — so nothing reading a weight converts; this is
    /// only for the unit-dependent *constants* (increments, plates, bar) and
    /// labels. Kept in UserDefaults so it is right before the profile loads,
    /// including on an offline launch.
    static var current: WeightUnit {
        get { UserDefaults.standard.string(forKey: storageKey).flatMap(WeightUnit.init(rawValue:)) ?? .lbs }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: storageKey) }
    }

    // MARK: - Unit- and gym-dependent constants

    /// What the user's gym has in this unit (`EquipmentSettings`).
    private var equipment: EquipmentSettings.PerUnit { EquipmentSettings.current[self] }

    /// Smallest prescribed jump for the equipment: a pair of the smallest
    /// plate the gym has for a barbell, the rack's step for dumbbells, the
    /// usual stack step for cables and machines.
    func increment(for equipment: String) -> Double {
        loadGrid(for: equipment).step
    }

    /// The weights this equipment can actually be set to. Barbell weights
    /// count from the bar, everything else from zero.
    func loadGrid(for equipment: String) -> LoadGrid {
        switch equipment {
        case "bodyweight":
            return LoadGrid(base: 0, step: 0)
        case "dumbbell":
            return LoadGrid(base: 0, step: self.equipment.dumbbellStep)
        case "barbell", "smith_machine":
            let smallest = self.equipment.plates.min() ?? (self == .lbs ? 2.5 : 1.25)
            return LoadGrid(base: barWeight, step: smallest * 2)
        default:
            // Cables, machines and anything else: the usual stack step.
            let step = self == .lbs ? AppConstants.WeightIncrements.cableLbs : AppConstants.WeightIncrements.cableKg
            return LoadGrid(base: 0, step: step)
        }
    }

    var barWeight: Double { equipment.barWeight }

    /// The plates the gym has, heaviest first.
    var plates: [Double] { equipment.plates.sorted(by: >) }

    /// Smallest meaningful difference in this unit — for "same load"
    /// tolerances and feedback copy, not for prescribing.
    var fineStep: Double { self == .lbs ? 2.5 : 1.25 }

    /// The logger's −/+ steppers: one and two loadable jumps, so every tap
    /// lands on a weight the user can actually put together.
    func stepperSteps(for equipment: String) -> (fine: Double, coarse: Double) {
        let step = increment(for: equipment)
        let fine = step > 0 ? step : fineStep
        return (fine, fine * 2)
    }

    /// Converts a value in this unit to pounds — for the few things defined
    /// in pounds (strength-standard tables, "you lifted a grand piano").
    func toPounds(_ value: Double) -> Double {
        self == .lbs ? value : value / 0.45359237
    }

    /// Body weight is stored in kg regardless of unit (`profiles.body_weight_kg`).
    func fromKilograms(_ kg: Double) -> Double {
        self == .kg ? kg : kg / 0.45359237
    }
}

struct Profile: Codable, Identifiable, Sendable {
    let id: UUID
    var email: String
    var username: String?
    var bio: String?
    var weightUnit: WeightUnit?
    var restTimerDefault: Int?
    var hasCompletedOnboarding: Bool?
    var experienceLevel: String?
    var trainingGoal: String?
    /// 'male', 'female', or 'prefer_not_to_say'. Optional.
    var sex: String?
    var birthDate: Date?
    /// Height stored in centimeters regardless of display unit.
    var heightCm: Double?
    /// Body weight stored in kilograms regardless of display unit.
    var bodyWeightKg: Double?
    /// Injury tags ('knee', 'lower_back', 'shoulder', 'wrist', 'hip', 'neck').
    var injuries: [String]?
    /// The user's gym. Nil until they edit it (defaults apply).
    var equipmentSettings: EquipmentSettings?
    var createdAt: Date
    var updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case id, email, username, bio, sex, injuries
        case weightUnit = "weight_unit"
        case restTimerDefault = "rest_timer_default"
        case hasCompletedOnboarding = "has_completed_onboarding"
        case experienceLevel = "experience_level"
        case trainingGoal = "training_goal"
        case birthDate = "birth_date"
        case heightCm = "height_cm"
        case bodyWeightKg = "body_weight_kg"
        case equipmentSettings = "equipment_settings"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    /// Safe accessor with default fallback
    var safeWeightUnit: WeightUnit { weightUnit ?? .lbs }
    var safeRestTimer: Int { restTimerDefault ?? 120 }
    var safeHasCompletedOnboarding: Bool { hasCompletedOnboarding ?? false }
}
