//
//  CA_Earthquake_PredictorTests.swift
//  CA Earthquake PredictorTests
//
//  Created by David Nishimoto on 12/4/26.
//

import Foundation
import Testing
@testable import CA_Earthquake_Predictor

struct AlleyaArchitectureTests {

    @Test func gridAllocationMatchesSpecification() {
        let expected: [AlleyaStage: Int] = [
            .perception: 1_000, .relationship: 2_000, .memory: 1_500, .hypothesis: 1_500,
            .simulation: 1_000, .probability: 1_000, .validation: 1_000, .coordination: 1_000
        ]
        for stage in AlleyaStage.allCases {
            #expect(stage.cellCount == expected[stage])
        }
        #expect(AlleyaStage.allCases.map(\.cellCount).reduce(0, +) == AlleyaGrid.cellCount)
        #expect(ForecastRegion.binCount == AlleyaStage.perception.cellCount)
        #expect(HypothesisStage.slotCount * Mechanism.allCases.count == AlleyaStage.hypothesis.cellCount)
    }

    @Test func crpsIsZeroForPerfectDeterministicForecast() {
        #expect(abs(Distributions.crps(samples: [5, 5, 5, 5], observed: 5)) < 1e-12)
        #expect(Distributions.crps(samples: [5, 5, 5, 5], observed: 6) > 0.99)
    }
}

struct AlleyaSyntheticTests {
    /// Synthetic catalog with a known truth: one bin is far more active than every other bin.
    static func syntheticCatalog(hotLatitude: Double, hotLongitude: Double, start: Date, days: Int) -> [Earthquake] {
        var rng = SeededGenerator(state: 42)
        var events: [Earthquake] = []
        var counter = 0

        func add(latitude: Double, longitude: Double, ratePerDay: Double) {
            for day in 0..<days {
                let n = Distributions.poisson(mean: ratePerDay, using: &rng)
                for _ in 0..<n {
                    counter += 1
                    // Gutenberg–Richter magnitudes with b = 1 above M2.5.
                    let magnitude = 2.5 - log10(max(rng.uniform(), 1e-9))
                    events.append(Earthquake(
                        id: "syn\(counter)", magnitude: magnitude, place: "Synthetic",
                        time: start.addingTimeInterval((Double(day) + rng.uniform()) * 86_400),
                        latitude: latitude + rng.uniform() * 0.5, longitude: longitude + rng.uniform() * 0.5,
                        depthKm: 10))
                }
            }
        }

        add(latitude: hotLatitude, longitude: hotLongitude, ratePerDay: 3)
        for k in 0..<20 {
            add(latitude: 20 + Double(k) * 2.5, longitude: -150 + Double(k) * 4, ratePerDay: 0.05)
        }
        return events.sorted { $0.time < $1.time }
    }

    @Test func forecastFindsTheKnownHotSpot() async throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let cutoff = start.addingTimeInterval(365 * 86_400)
        let events = Self.syntheticCatalog(hotLatitude: 36.2, hotLongitude: -118.8, start: start, days: 365)

        let engine = AlleyaEngine(persistent: false)
        let result = await engine.run(events: events, historyStart: start, cutoff: cutoff)

        let forecast = try #require(result.forecast)
        #expect(forecast.bin == ForecastRegion.bin(latitude: 36.2, longitude: -118.8))
        #expect(forecast.magnitudeLow <= forecast.magnitude && forecast.magnitude <= forecast.magnitudeHigh)
        #expect(result.metrics.cycles > 0)
    }

    @Test func perceptionNeverSeesEventsAfterTheCutoff() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let events = Self.syntheticCatalog(hotLatitude: 36.2, hotLongitude: -118.8, start: start, days: 120)
        let cutoff = start.addingTimeInterval(60 * 86_400)
        var state = AlleyaState()

        let report = PerceptionStage.perceive(events: events, historyStart: start, cutoff: cutoff, state: &state)
        let expectedFuture = events.filter { $0.time >= cutoff }.count
        #expect(report.rejectedFuture == expectedFuture)
        #expect(report.accepted == events.count - expectedFuture)
    }

    @Test func memoryRecallExcludesOutcomesNotYetKnown() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let features = [1.0, 1, 1, 0, 0.1]
        let future = MemoryEpisode(
            bin: 1, windowStart: now, windowEnd: now.addingTimeInterval(30 * 86_400), features: features,
            predictedLargeProbability: 0.1, predictedMagnitude: 3, observedMagnitude: 7, observedCount: 1,
            magnitudeError: 4, wasMiss: true, priority: 9)

        let recall = MemoryStage.recall(features: features, cutoff: now, memory: [future])
        #expect(recall.matches == 0)
    }
}
