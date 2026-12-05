//
//  AlleyaBenchmarkTests.swift
//  CA Earthquake PredictorTests
//
//  Reproducible accuracy benchmark for Alleya ML on a synthetic ETAS-style catalog with known
//  structure: steady background sources, Omori aftershock cascades (Reasenberg–Jones
//  productivity) and a swarm migrating along the San Andreas Fault. Prints walk-forward metrics
//  so changes to the automaton can be compared before/after on identical data and seed.
//

import Foundation
import Testing
@testable import CA_Earthquake_Predictor

struct AlleyaBenchmarkTests {

    static let start = Date(timeIntervalSince1970: 1_700_000_000)
    static let days = 500

    /// Synthetic catalog: background + aftershock cascades + a migrating swarm.
    static func etasCatalog(seed: UInt64 = 2026) -> [Earthquake] {
        var rng = SeededGenerator(state: seed)
        var events: [Earthquake] = []
        var counter = 0
        let end = start.addingTimeInterval(Double(days) * 86_400)

        func magnitude() -> Double { min(8.0, 2.5 - log10(max(rng.uniform(), 1e-9))) }   // b = 1
        func add(_ time: Date, _ mag: Double, _ lat: Double, _ lon: Double) -> Earthquake? {
            guard time < end else { return nil }
            counter += 1
            let quake = Earthquake(id: "b\(counter)", magnitude: mag, place: "Synthetic", time: time,
                                   latitude: lat, longitude: lon, depthKm: 10)
            events.append(quake)
            return quake
        }

        // Background sources (lat, lon, events/day) on real structures plus a few interior ones.
        let sources: [(Double, Double, Double)] = [
            (35.9, -120.4, 0.30), (34.2, -117.3, 0.25), (37.6, -122.2, 0.15), (40.3, -124.3, 0.20),
            (44.5, -124.9, 0.05), (47.8, -125.5, 0.06), (51.5, -130.8, 0.08), (58.5, -137.5, 0.10),
            (59.0, -145.0, 0.35), (56.5, -154.5, 0.40), (53.5, -163.5, 0.45), (52.0, -168.5, 0.40),
            (62.8, -149.5, 0.15), (19.3, -155.3, 0.30), (17.0, -100.0, 0.30), (15.2, -94.0, 0.25),
            (13.2, -89.5, 0.20), (10.5, -86.0, 0.20), (18.6, -64.5, 0.15), (15.5, -61.0, 0.10),
            (38.0, -98.0, 0.01), (36.5, -89.5, 0.03), (44.4, -110.6, 0.05), (39.5, -119.8, 0.05)
        ]
        for (lat, lon, rate) in sources {
            for day in 0..<days {
                for _ in 0..<Distributions.poisson(mean: rate, using: &rng) {
                    _ = add(start.addingTimeInterval((Double(day) + rng.uniform()) * 86_400), magnitude(),
                            lat + (rng.uniform() - 0.5), lon + (rng.uniform() - 0.5))
                }
            }
        }

        // Migrating swarm: 1.5 events/day moving north along the San Andreas over days 200–320.
        for day in 200..<320 {
            let f = Double(day - 200) / 120
            let lat = 33.0 + 7.0 * f, lon = -115.8 - 8.3 * f
            for _ in 0..<Distributions.poisson(mean: 1.5, using: &rng) {
                _ = add(start.addingTimeInterval((Double(day) + rng.uniform()) * 86_400), magnitude(),
                        lat + 0.3 * (rng.uniform() - 0.5), lon + 0.3 * (rng.uniform() - 0.5))
            }
        }

        // Aftershock cascades from every M4+ (Reasenberg–Jones productivity, Omori–Utsu timing).
        let p = 1.08, c = 0.05, horizon = 120.0
        let omoriTotal = (pow(horizon + c, 1 - p) - pow(c, 1 - p)) / (1 - p)
        var queue = events.filter { $0.magnitude >= 4 }
        var spawned = 0
        while let parent = queue.popLast(), spawned < 20_000 {
            let expected = pow(10, -1.67 + 0.91 * (parent.magnitude - 2.45)) * omoriTotal
            for _ in 0..<min(Distributions.poisson(mean: expected, using: &rng), 3_000) {
                let u = rng.uniform()
                let t = pow(pow(c, 1 - p) + u * (pow(horizon + c, 1 - p) - pow(c, 1 - p)), 1 / (1 - p)) - c
                let spread = 0.1 * pow(10, 0.5 * (parent.magnitude - 4))
                if let child = add(parent.time.addingTimeInterval(t * 86_400), magnitude(),
                                   parent.latitude + spread * (rng.uniform() - 0.5),
                                   parent.longitude + spread * (rng.uniform() - 0.5)) {
                    spawned += 1
                    if child.magnitude >= 4 { queue.append(child) }
                }
            }
        }
        return events.sorted { $0.time < $1.time }
    }

    @Test func walkForwardBenchmark() async {
        let events = Self.etasCatalog()
        let cutoff = Self.start.addingTimeInterval(Double(Self.days) * 86_400)
        var state = AlleyaState()
        var log: [String] = []
        let clock = ContinuousClock()
        let began = clock.now
        let forecast = AlleyaEngine.walkForward(state: &state, events: events, historyStart: Self.start,
                                                cutoff: cutoff, disabled: [], log: &log)
        let seconds = Double(began.duration(to: clock.now).components.seconds)
        let m = AlleyaMetrics(records: state.cycleHistory, processingSeconds: seconds,
                              memoryBytes: AlleyaEngine.memoryBytes(state))

        func f(_ x: Double) -> String { x.formatted(.number.precision(.fractionLength(3))) }
        print("BENCHMARK events=\(events.count) cycles=\(m.cycles) brier=\(f(m.brier)) ece=\(f(m.calibrationError)) "
            + "hostNLL=\(f(m.hostNLL)) jointNLL=\(f(m.jointNLL)) crps=\(f(m.crps)) "
            + "magMAE=\(f(m.magnitudeMAE)) coverage=\(f(m.intervalCoverage)) width=\(f(m.intervalWidth)) "
            + "hitRate=\(f(m.hostHitRate)) distKm=\(f(m.meanDistanceKm)) seconds=\(f(seconds))")

        #expect(forecast != nil)
        #expect(m.cycles == (Self.days - 60) / 30)
        #expect(m.brier.isFinite && m.hostNLL.isFinite)
    }
}
