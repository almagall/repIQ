import Foundation
import Testing
@testable import repIQ

/// When an Apple Health body-weight reading replaces the profile's.
@MainActor
struct BodyWeightSyncTests {
    private let now = Date(timeIntervalSince1970: 1_780_000_000)

    private func reading(_ kg: Double, daysAgo: Double = 0) -> HealthKitService.BodyWeightReading {
        .init(kilograms: kg, date: now.addingTimeInterval(-daysAgo * 86_400))
    }

    @Test func aFirstReadingApplies() {
        #expect(BodyWeightSync.shouldApply(reading(82.4), lastApplied: nil, current: 80))
    }

    @Test func onlyANewerReadingThanTheLastAppliedOneApplies() {
        let lastApplied = now.addingTimeInterval(-86_400)
        #expect(BodyWeightSync.shouldApply(reading(82.4), lastApplied: lastApplied, current: 80))
        #expect(!BodyWeightSync.shouldApply(reading(82.4, daysAgo: 2), lastApplied: lastApplied, current: 80))
        #expect(!BodyWeightSync.shouldApply(reading(82.4, daysAgo: 1), lastApplied: lastApplied, current: 80))
    }

    @Test func theSameWeightIsNotRewritten() {
        #expect(!BodyWeightSync.shouldApply(reading(82.42), lastApplied: nil, current: 82.4))
    }

    @Test func anEmptyReadingNeverApplies() {
        #expect(!BodyWeightSync.shouldApply(reading(0), lastApplied: nil, current: nil))
    }
}
