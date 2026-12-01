import Foundation
import Supabase

@Observable
final class ProfileViewModel {
    var profile: Profile?
    var isLoading = false
    var errorMessage: String?

    private let profileService = ProfileService()
    private let authService = AuthService()

    func loadProfile() async {
        isLoading = true
        do {
            guard let userId = try? await supabase.auth.session.user.id else { return }
            profile = try await profileService.fetchProfile(userId: userId)
            if let unit = profile?.weightUnit { WeightUnit.current = unit }
            if let equipment = profile?.equipmentSettings { EquipmentSettings.current = equipment }
        } catch {
            errorMessage = "Failed to load profile."
        }
        isLoading = false
    }

    /// Applies on this phone at once — prescriptions use it from the next
    /// workout — then saves to the account so other devices get it.
    func updateEquipmentSettings(_ settings: EquipmentSettings) async -> Bool {
        EquipmentSettings.current = settings
        profile?.equipmentSettings = settings
        guard let profile else { return false }
        do {
            try await profileService.updateEquipmentSettings(userId: profile.id, settings: settings)
            return true
        } catch {
            return false
        }
    }

    var isSwitchingUnit = false
    var unitSwitchError: String?

    /// Converts the user's whole history to `unit`. Refused while a workout
    /// is open or anything is waiting to upload: both hold weights in the old
    /// unit that would land after the conversion and never be converted.
    func switchWeightUnit(to unit: WeightUnit, workoutInProgress: Bool) async {
        guard let profile, profile.safeWeightUnit != unit else { return }
        unitSwitchError = nil
        if workoutInProgress {
            unitSwitchError = "Finish or discard your current workout before changing units."
            return
        }
        isSwitchingUnit = true
        defer { isSwitchingUnit = false }

        await SyncOutbox.shared.flush(waitingAtMost: .seconds(15))
        if SyncOutbox.shared.hasPendingWork {
            unitSwitchError = "Some workouts haven't uploaded yet. Try again when you're online."
            return
        }
        do {
            try await profileService.switchWeightUnit(to: unit)
            WeightUnit.current = unit
            self.profile?.weightUnit = unit
        } catch {
            unitSwitchError = "Couldn't change units — nothing was changed. Check your connection and try again."
        }
    }

    func updateRestTimer(_ seconds: Int) async {
        guard let profile else { return }
        do {
            try await profileService.updateRestTimer(userId: profile.id, seconds: seconds)
            self.profile?.restTimerDefault = seconds
        } catch {
            errorMessage = "Failed to update rest timer."
        }
    }

    func updateUsernameAndBio(username: String?, bio: String?) async {
        guard let profile else { return }
        do {
            try await profileService.updateUsernameAndBio(userId: profile.id, username: username, bio: bio)
            self.profile?.username = username
            self.profile?.bio = bio
        } catch {
            errorMessage = "Failed to update username."
        }
    }

    /// Persists body/injury profile data and reflects it on the in-memory
    /// profile so dependent views update without an extra fetch.
    func updateBodyProfile(
        sex: String?,
        birthDate: Date?,
        heightCm: Double?,
        bodyWeightKg: Double?,
        injuries: [String]?
    ) async throws {
        guard let profile else { return }
        try await profileService.updateBodyProfile(
            userId: profile.id,
            sex: sex,
            birthDate: birthDate,
            heightCm: heightCm,
            bodyWeightKg: bodyWeightKg,
            injuries: injuries
        )
        self.profile?.sex = sex
        self.profile?.birthDate = birthDate
        self.profile?.heightCm = heightCm
        self.profile?.bodyWeightKg = bodyWeightKg
        self.profile?.injuries = injuries
    }

    func signOut() async {
        do {
            try await authService.signOut()
        } catch {
            errorMessage = "Failed to sign out."
        }
    }
}
