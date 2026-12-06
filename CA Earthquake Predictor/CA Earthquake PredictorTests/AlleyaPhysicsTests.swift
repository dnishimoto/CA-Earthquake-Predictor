//
//  AlleyaPhysicsTests.swift
//  CA Earthquake PredictorTests
//
//  Unit tests for the Alleya physics layer: ETAS cascades and kernels, ΔCFS, rate-and-state,
//  renewal, completeness, pore pressure and the neutral behaviour without data.
//

import Foundation
import Testing
@testable import CA_Earthquake_Predictor

struct AlleyaPhysicsTests {

    private static let source = StressSource(latitude: 35, longitude: -118, magnitude: 7, strike: 0,
                                             mechanism: .rightLateral, dipDegrees: 90,
                                             seismogenicDepthKm: 15, ageDays: 1)

    private static func cfs(east: Double, north: Double) -> Double {
        let p = PhysicsGeometry.point(from: 35, -118, east: east, north: north)
        return CoulombModel.deltaCFS(from: source, latitude: p.latitude, longitude: p.longitude, receiverStrike: 0)
    }

    @Test func coulombLoadsTheTipsAndDropsStressOnTheRupture() {
        #expect(Self.cfs(east: 60, north: 0) > 0)
        #expect(Self.cfs(east: -60, north: 0) > 0)
        #expect(Self.cfs(east: 0, north: 0.5) < 0)
        // Right-lateral E–W rupture: the NE quadrant ahead of the east tip is compressed.
        #expect(Self.cfs(east: 50, north: 12) < Self.cfs(east: 50, north: -12))
    }

    @Test func rateAndStateRaisesLoadedAndLowersShadowedRates() {
        let up = CoulombModel.rateFactor(deltaCFS: 0.1, ageDays: 1, windowDays: 30, stressingRateMPaPerYear: 0.003)
        let down = CoulombModel.rateFactor(deltaCFS: -0.1, ageDays: 1, windowDays: 30, stressingRateMPaPerYear: 0.003)
        let none = CoulombModel.rateFactor(deltaCFS: 0, ageDays: 1, windowDays: 30, stressingRateMPaPerYear: 0.003)
        #expect(up > 1 && down < 1 && abs(none - 1) < 1e-12)
    }

    @Test func renewalHazardGrowsWithElapsedTime() {
        let late = RenewalModel.hazardRatio(elapsed: 300, window: 30 / 365.25, mean: 150, aperiodicity: 0.5)
        let early = RenewalModel.hazardRatio(elapsed: 10, window: 30 / 365.25, mean: 150, aperiodicity: 0.5)
        #expect(late > 1 && early < 0.01)
    }

    @Test func etasIsSubcriticalAndCascadesAddLaterGenerations() {
        let etas = ETASModel()
        #expect(etas.branchingRatio(scale: 1) < 1)
        let bin = ForecastRegion.bin(latitude: 36, longitude: -119.5)!
        var first = [Double](repeating: 0, count: ForecastRegion.binCount)
        first[bin] = 10
        let n = etas.windowBranching(scale: 1, windowDays: 30)
        let result = ETASCascade.cascade(firstGeneration: first, windowBranching: n, maxGenerations: 6)
        let total = result.total.reduce(0, +)
        #expect(total > 10 && total <= 10 / (1 - n) + 1e-9)
        #expect(result.generations > 1)
    }

    @Test func strikeAlignedKernelSpreadsAlongTheStructure() {
        let etas = ETASModel()
        let home = ForecastRegion.bin(latitude: 36, longitude: -119.5)!
        let aligned = etas.kernelFractions(latitude: 36, longitude: -119.5, magnitude: 7.5, strike: 0)
        let isotropic = etas.kernelFractions(latitude: 36, longitude: -119.5, magnitude: 7.5, strike: nil)
        let east = home + 1, north = home + ForecastRegion.longitudeBins
        #expect((aligned[east] ?? 0) > (isotropic[east] ?? 0))
        #expect((aligned[north] ?? 0) <= (isotropic[north] ?? 0))
    }

    @Test func completenessRecoversAfterAMainshock() {
        #expect(CompletenessModel.magnitude(afterMainshock: 7, days: 0.01) > 3.5)
        #expect(CompletenessModel.magnitude(afterMainshock: 7, days: 100) == alleyaCompletenessMagnitude)
        #expect(CompletenessModel.missingAftershocks(mainshock: 7, ageDays: 10, etas: ETASModel(), scale: 1) > 0)
    }

    @Test func injectionRaisesPorePressureThatDecaysWithDistance() {
        let source = FluidDatabase.northAmerica[0]
        let near = PoroelasticModel.pressure(source, distanceKm: 10, year: source.startYear + 5)
        let far = PoroelasticModel.pressure(source, distanceKm: 200, year: source.startYear + 5)
        #expect(near.pressure > far.pressure && near.pressure > 0)
        #expect(PoroelasticModel.pressure(source, distanceKm: 10, year: source.startYear - 1).pressure == 0)
    }

    @Test func physicsIsNeutralWithoutEventsAwayFromStructuresAndFluids() {
        var inputs = PhysicsInputs()
        inputs.fluidSources = []
        let cutoff = Date(timeIntervalSince1970: 1_700_000_000)
        let field = PhysicsStage.compute(events: [], historyStart: cutoff.addingTimeInterval(-365 * 86_400),
                                         cutoff: cutoff, perception: PerceptionReport(), inputs: inputs, calibration: nil)
        let interior = ForecastRegion.bin(latitude: 39.5, longitude: -98)!
        let bin = field.bins[interior]
        #expect(bin.etasWindowCount == 0)
        #expect(bin.coulombFactor == 1 && bin.transientFactor == 1 && bin.fluidFactor == 1)
        #expect(bin.renewalFactor == 1 && bin.magnitudeCeiling == nil)
    }

    @Test func aRecentLargeQuakeDrivesTriggeringAndStressTransfer() {
        let cutoff = Date(timeIntervalSince1970: 1_700_000_000)
        let mainshock = Earthquake(id: "m7", magnitude: 7.0, place: "Test", time: cutoff.addingTimeInterval(-2 * 86_400),
                                   latitude: 35.0, longitude: -118.9, depthKm: 10)
        let field = PhysicsStage.compute(events: [mainshock], historyStart: cutoff.addingTimeInterval(-365 * 86_400),
                                         cutoff: cutoff, perception: PerceptionReport(),
                                         inputs: PhysicsInputs(), calibration: nil)
        let bin = ForecastRegion.bin(latitude: 35.0, longitude: -118.9)!
        #expect(field.bins[bin].etasWindowCount > 10)
        #expect(field.coulombSources == 1)
        #expect(field.bins.contains { abs($0.coulombFactor - 1) > 0.01 })
        // Segment / renewal data attach to bins whose centre lies on the fault (central California).
        let onFault = ForecastRegion.bin(latitude: 36.2, longitude: -120.4)!
        #expect(field.bins[onFault].segmentName != nil)
    }
}
