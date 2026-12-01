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

    // MARK: - Unit-dependent constants

    /// Smallest prescribed jump for the equipment: one pair of the smallest
    /// common plates, or the next dumbbell/stack step.
    func increment(for equipment: String) -> Double {
        switch (equipment, self) {
        case ("bodyweight", _): return 0
        case ("dumbbell", .lbs): return AppConstants.WeightIncrements.dumbbellLbs
        case ("dumbbell", .kg): return AppConstants.WeightIncrements.dumbbellKg
        case ("cable", .lbs), ("machine", .lbs): return AppConstants.WeightIncrements.cableLbs
        case ("cable", .kg), ("machine", .kg): return AppConstants.WeightIncrements.cableKg
        case (_, .lbs): return AppConstants.WeightIncrements.barbellLbs
        case (_, .kg): return AppConstants.WeightIncrements.barbellKg
        }
    }

    var barWeight: Double {
        switch self {
        case .lbs: return AppConstants.Defaults.barWeight
        case .kg: return AppConstants.Defaults.barWeightKg
        }
    }

    /// Standard plates, heaviest first.
    var plates: [Double] {
        switch self {
        case .lbs: return [45, 35, 25, 10, 5, 2.5]
        case .kg: return [25, 20, 15, 10, 5, 2.5, 1.25]
        }
    }

    /// The logger's fine and coarse weight steppers.
    var fineStep: Double { self == .lbs ? 2.5 : 1.25 }
    var coarseStep: Double { self == .lbs ? 5 : 2.5 }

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
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    /// Safe accessor with default fallback
    var safeWeightUnit: WeightUnit { weightUnit ?? .lbs }
    var safeRestTimer: Int { restTimerDefault ?? 120 }
    var safeHasCompletedOnboarding: Bool { hasCompletedOnboarding ?? false }
}
