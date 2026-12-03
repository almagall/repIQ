import Foundation
import Supabase

struct ProfileService: Sendable {
    func fetchProfile(userId: UUID) async throws -> Profile {
        try await supabase.from("profiles")
            .select()
            .eq("id", value: userId.uuidString)
            .single()
            .execute()
            .value
    }

    /// The only way `weight_unit` may change. Stored weights are in the
    /// user's unit, so the column is never written directly: the server
    /// converts every weight the user owns and flips the unit in one
    /// transaction (`switch_weight_unit`, 20261130 migration).
    func updateEquipmentSettings(userId: UUID, settings: EquipmentSettings) async throws {
        struct Payload: Encodable { let equipment_settings: EquipmentSettings }
        try await supabase.from("profiles")
            .update(Payload(equipment_settings: settings))
            .eq("id", value: userId.uuidString)
            .execute()
    }

    func switchWeightUnit(to unit: WeightUnit) async throws {
        try await supabase.rpc("switch_weight_unit", params: ["new_unit": unit.rawValue]).execute()
    }

    func updateRestTimer(userId: UUID, seconds: Int) async throws {
        try await supabase.from("profiles")
            .update(["rest_timer_default": "\(seconds)"])
            .eq("id", value: userId.uuidString)
            .execute()
    }

    func updateUsernameAndBio(userId: UUID, username: String?, bio: String?) async throws {
        struct Payload: Encodable {
            let username: String?
            let bio: String?
        }
        try await supabase.from("profiles")
            .update(Payload(username: username, bio: bio))
            .eq("id", value: userId.uuidString)
            .execute()
    }

    // MARK: - Onboarding

    func updateOnboarding(
        userId: UUID,
        experienceLevel: String?,
        trainingGoal: String?,
        sex: String? = nil,
        birthDate: Date? = nil,
        heightCm: Double? = nil,
        bodyWeightKg: Double? = nil,
        injuries: [String]? = nil
    ) async throws {
        struct Payload: Encodable {
            let has_completed_onboarding: Bool
            let experience_level: String?
            let training_goal: String?
            let sex: String?
            let birth_date: String?
            let height_cm: Double?
            let body_weight_kg: Double?
            let injuries: [String]?
        }
        let dateFormatter: DateFormatter = {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd"
            return f
        }()
        try await supabase.from("profiles")
            .update(Payload(
                has_completed_onboarding: true,
                experience_level: experienceLevel,
                training_goal: trainingGoal,
                sex: sex,
                birth_date: birthDate.map { dateFormatter.string(from: $0) },
                height_cm: heightCm,
                body_weight_kg: bodyWeightKg,
                injuries: (injuries?.isEmpty ?? true) ? nil : injuries
            ))
            .eq("id", value: userId.uuidString)
            .execute()
    }

    /// Body weight alone — what an Apple Health reading updates, without
    /// touching the rest of the body profile.
    func updateBodyWeight(userId: UUID, kilograms: Double) async throws {
        struct Payload: Encodable { let body_weight_kg: Double }
        try await supabase.from("profiles")
            .update(Payload(body_weight_kg: kilograms))
            .eq("id", value: userId.uuidString)
            .execute()
    }

    /// Updates the body / injury fields collected at onboarding. All five
    /// fields are independently nullable; passing `nil` clears the column.
    /// Storage is canonical metric (kg / cm) — call sites convert from the
    /// user's preferred unit before invoking.
    func updateBodyProfile(
        userId: UUID,
        sex: String?,
        birthDate: Date?,
        heightCm: Double?,
        bodyWeightKg: Double?,
        injuries: [String]?
    ) async throws {
        struct Payload: Encodable {
            let sex: String?
            let birth_date: String?
            let height_cm: Double?
            let body_weight_kg: Double?
            let injuries: [String]?
        }
        let dateFormatter: DateFormatter = {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd"
            return f
        }()
        try await supabase.from("profiles")
            .update(Payload(
                sex: sex,
                birth_date: birthDate.map { dateFormatter.string(from: $0) },
                height_cm: heightCm,
                body_weight_kg: bodyWeightKg,
                injuries: (injuries?.isEmpty ?? true) ? nil : injuries
            ))
            .eq("id", value: userId.uuidString)
            .execute()
    }

    func hasCompletedOnboarding(userId: UUID) async throws -> Bool {
        let profile: Profile = try await supabase.from("profiles")
            .select()
            .eq("id", value: userId.uuidString)
            .single()
            .execute()
            .value
        return profile.safeHasCompletedOnboarding
    }
}
