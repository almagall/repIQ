import Foundation

struct PlateCalculator {
    struct PlateResult {
        let plates: [Double] // plates per side, sorted largest to smallest
        let barWeight: Double
        let totalWeight: Double
        let isExact: Bool // whether plates perfectly match the target

        var perSideWeight: Double {
            (totalWeight - barWeight) / 2.0
        }
    }

    /// Calculates plates per side for a given total weight, using the plates
    /// the user's gym has. Returns nil if weight is at or below bar weight.
    static func calculate(
        totalWeight: Double,
        unit: WeightUnit = .current,
        barWeight: Double? = nil
    ) -> PlateResult? {
        let barWeight = barWeight ?? unit.barWeight
        guard totalWeight > barWeight else { return nil }
        let perSide = (totalWeight - barWeight) / 2.0
        let available = unit.plates

        if let exact = fewestPlates(summingTo: perSide, from: available) {
            return PlateResult(plates: exact, barWeight: barWeight, totalWeight: totalWeight, isExact: true)
        }
        // Not loadable with these plates: show the closest load underneath.
        var remaining = perSide
        var plates: [Double] = []
        for plate in available {
            while remaining >= plate - 0.01 {
                plates.append(plate)
                remaining -= plate
            }
        }
        return PlateResult(plates: plates, barWeight: barWeight, totalWeight: totalWeight, isExact: false)
    }

    /// The fewest plates (any number of each) that make `target` exactly,
    /// heaviest first. Greedy — biggest plate first — is only correct when
    /// every plate divides the next, as in a full set; with gaps it isn't:
    /// 50 per side from 45/35/25/10 is 25 + 25, but greedy takes a 45 and
    /// strands 5. Weights are in quarter units (1.25 kg is 5), so this is a
    /// small exact coin-change table rather than floating point arithmetic.
    private static func fewestPlates(summingTo target: Double, from plates: [Double]) -> [Double]? {
        let scale = 4.0
        let goal = Int((target * scale).rounded())
        guard goal > 0, abs(Double(goal) / scale - target) < 0.01 else { return nil }
        let sizes = plates.map { Int(($0 * scale).rounded()) }.filter { $0 > 0 }
        guard !sizes.isEmpty, goal <= 40_000 else { return nil }

        // count[a] = fewest plates making a; last[a] = plate used to reach a.
        var count = [Int](repeating: .max, count: goal + 1)
        var last = [Int](repeating: 0, count: goal + 1)
        count[0] = 0
        for amount in 1...goal {
            // Heaviest first so ties prefer bigger plates (fewer, cleaner loads).
            for size in sizes.sorted(by: >) where size <= amount && count[amount - size] != .max {
                if count[amount - size] + 1 < count[amount] {
                    count[amount] = count[amount - size] + 1
                    last[amount] = size
                }
            }
        }
        guard count[goal] != .max else { return nil }

        var result: [Double] = []
        var amount = goal
        while amount > 0 {
            result.append(Double(last[amount]) / scale)
            amount -= last[amount]
        }
        return result.sorted(by: >)
    }
}
