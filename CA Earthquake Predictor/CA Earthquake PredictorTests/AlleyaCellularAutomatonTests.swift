//
//  AlleyaCellularAutomatonTests.swift
//  CA Earthquake PredictorTests
//
//  Unit tests for the Alleya ML cellular automaton: the grid and its transition rule,
//  each of the eight stages, the statistical helpers, and the end-to-end feedback cycle.
//

import Foundation
import Testing
@testable import CA_Earthquake_Predictor

// MARK: - Helpers

private let day = 86_400.0
private let referenceDate = Date(timeIntervalSince1970: 1_700_000_000)

private func quake(_ id: String, magnitude: Double = 3.0, daysBefore cutoff: Date, _ days: Double,
                   latitude: Double = 36.2, longitude: Double = -118.8) -> Earthquake {
    Earthquake(id: id, magnitude: magnitude, place: "Test", time: cutoff.addingTimeInterval(-days * day),
               latitude: latitude, longitude: longitude, depthKm: 10)
}

private func slotProbability(bin: Int, host: Double, large: [Double] = [0.1, 0.2, 0.3]) -> SlotProbability {
    SlotProbability(bin: bin, hostProbability: host, largeProbability: large,
                    expectedCount: 1, epistemicVariance: 0, aleatoricVariance: 1)
}

private func forecast(bin: Int, latitude: Double, longitude: Double, windowStart: Date) -> AlleyaForecast {
    AlleyaForecast(
        windowStart: windowStart, windowEnd: windowStart.addingTimeInterval(30 * day),
        bin: bin, latitude: latitude, longitude: longitude,
        magnitude: 4.6, magnitudeLow: 4.0, magnitudeHigh: 5.5,
        hostProbability: 0.4, largeProbability: [0.3, 0.5, 0.8],
        dominantMechanism: .background, mechanismWeights: [1, 0, 0, 0], epistemicShare: 0.2,
        regionMedian: 4.6, regionLow: 4.0, regionHigh: 5.5,
        regionSamples: [4.0, 4.3, 4.6, 4.9, 5.5],
        hostProbabilities: [bin: 0.4], binLargeProbabilities: [bin: 0.8],
        topBins: [], jointLarge: [])
}

// MARK: - Grid and transition rule

struct CellularGridTests {

    @Test func stagesTileTheWholeGridWithoutOverlap() {
        var covered = [Int](repeating: 0, count: AlleyaGrid.cellCount)
        for stage in AlleyaStage.allCases {
            for index in stage.cellRange { covered[index] += 1 }
            #expect(stage.cellCount == stage.rows.count * AlleyaGrid.side)
        }
        #expect(covered.allSatisfy { $0 == 1 })
        #expect(AlleyaGrid().cells.count == 10_000)
    }

    @Test func stageSubscriptAddressesTheCorrectGlobalCell() {
        var grid = AlleyaGrid()
        grid[.memory, 7].value = 42
        #expect(grid.cells[AlleyaStage.memory.cellRange.lowerBound + 7].value == 42)
        #expect(grid.cells.filter { $0.value == 42 }.count == 1)
    }

    @Test func transitionIsGradedBoundedAndCountsUpdates() {
        var grid = AlleyaGrid()
        // Extreme inputs saturate (floating point may round to exactly 0 or 1) but never escape [0, 1].
        for input in stride(from: -50.0, through: 50, by: 5) {
            grid.transition(.perception, 0, input: input)
            let activation = grid[.perception, 0].activation
            #expect(activation >= 0 && activation <= 1)
        }
        #expect(grid[.perception, 0].updates == 21)

        // Ordinary inputs give a graded value strictly between the extremes, not a binary on/off.
        for input in stride(from: -1.0, through: 1, by: 0.25) {
            var fresh = AlleyaGrid()
            fresh.transition(.perception, 0, input: input)
            let activation = fresh[.perception, 0].activation
            #expect(activation > 0.01 && activation < 0.99)
        }
    }

    @Test func transitionIncreasesWithInputAndPeerActivation() {
        func activation(input: Double, peer: Double) -> Double {
            var grid = AlleyaGrid()
            grid.transition(.hypothesis, 3, input: input, peerActivation: peer)
            return grid[.hypothesis, 3].activation
        }
        #expect(activation(input: 1, peer: 0.5) > activation(input: 0, peer: 0.5))
        #expect(activation(input: 0, peer: 0.5) > activation(input: -1, peer: 0.5))
        #expect(activation(input: 0, peer: 0.9) > activation(input: 0, peer: 0.1))
    }

    @Test func accurateCellsRespondMoreStronglyToInput() {
        var reliable = AlleyaGrid(), unreliable = AlleyaGrid()
        reliable[.simulation, 0].accuracy = 0.95
        unreliable[.simulation, 0].accuracy = 0.05
        reliable.transition(.simulation, 0, input: 1)
        unreliable.transition(.simulation, 0, input: 1)
        #expect(reliable[.simulation, 0].activation > unreliable[.simulation, 0].activation)
    }

    @Test func reinforceMovesAccuracyTowardTheClampedScore() {
        var grid = AlleyaGrid()
        grid.reinforce(.validation, 0, score: 1, learningRate: 0.12)
        #expect(abs(grid[.validation, 0].accuracy - (0.5 + 0.12 * 0.5)) < 1e-12)

        grid.reinforce(.validation, 1, score: 7, learningRate: 1)   // clamped to 1
        #expect(grid[.validation, 1].accuracy == 1)
        grid.reinforce(.validation, 2, score: -3, learningRate: 1)  // clamped to 0
        #expect(grid[.validation, 2].accuracy == 0)
    }

    @Test func learningParametersStartAtTheSpecifiedValues() {
        let parameters = LearningParameters()
        #expect(parameters.learningRate == 0.12)
        #expect(parameters.discountFactor == 0.90)
        #expect(parameters.explorationRate == 0.20)
        #expect(parameters.minimumExplorationRate == 0.10)
    }
}

// MARK: - Geography and statistics

struct RegionAndDistributionTests {

    @Test func everyBinCenterMapsBackToItsBin() {
        for bin in 0..<ForecastRegion.binCount {
            let center = ForecastRegion.center(of: bin)
            #expect(ForecastRegion.bin(latitude: center.latitude, longitude: center.longitude) == bin)
        }
        #expect(ForecastRegion.bin(latitude: 0, longitude: -100) == nil)
        #expect(ForecastRegion.bin(latitude: 40, longitude: 10) == nil)
    }

    @Test func neighborCountsRespectGridEdges() {
        #expect(ForecastRegion.neighbors(of: 0).count == 3)    // corner
        #expect(ForecastRegion.neighbors(of: 1).count == 5)    // bottom edge
        #expect(ForecastRegion.neighbors(of: ForecastRegion.longitudeBins + 1).count == 8)
    }

    @Test func greatCircleDistanceMatchesKnownValue() {
        let sanFranciscoToLosAngeles = ForecastRegion.distanceKm(37.7749, -122.4194, 34.0522, -118.2437)
        #expect(abs(sanFranciscoToLosAngeles - 559) < 5)
    }

    @Test func seededGeneratorIsReproducibleAndUniformIsInRange() {
        var a = SeededGenerator(state: 99), b = SeededGenerator(state: 99)
        for _ in 0..<1_000 {
            let u = a.uniform()
            #expect(u == b.uniform())
            #expect(u >= 0 && u < 1)
        }
    }

    @Test func gammaAndPoissonSamplersHaveTheRightMeans() {
        var rng = SeededGenerator(state: 7)
        let n = 20_000.0
        let gammaMean = (0..<Int(n)).reduce(0.0) { sum, _ in
            sum + Distributions.gamma(shape: 3, rate: 2, using: &rng)
        } / n
        #expect(abs(gammaMean - 1.5) < 0.05)

        let smallShapeMean = (0..<Int(n)).reduce(0.0) { sum, _ in
            sum + Distributions.gamma(shape: 0.5, rate: 1, using: &rng)
        } / n
        #expect(abs(smallShapeMean - 0.5) < 0.03)

        let poissonMean = (0..<Int(n)).reduce(0.0) { sum, _ in
            sum + Double(Distributions.poisson(mean: 4, using: &rng))
        } / n
        #expect(abs(poissonMean - 4) < 0.1)

        let largePoissonMean = (0..<Int(n)).reduce(0.0) { sum, _ in
            sum + Double(Distributions.poisson(mean: 50, using: &rng))
        } / n
        #expect(abs(largePoissonMean - 50) < 0.5)
        #expect(Distributions.poisson(mean: 0, using: &rng) == 0)
    }

    @Test func quantileStudentTAndLikelihoodHelpers() {
        #expect(Distributions.quantile([1, 2, 3, 4, 5], 0.5) == 3)
        #expect(Distributions.quantile([1, 2, 3, 4, 5], 0.25) == 2)
        #expect(Distributions.quantile([1, 2], 0.5) == 1.5)
        #expect(Distributions.quantile([], 0.5).isNaN)

        #expect(abs(Distributions.studentT95(degreesOfFreedom: 1_000) - 1.645) < 0.01)
        #expect(Distributions.studentT95(degreesOfFreedom: 5) > Distributions.studentT95(degreesOfFreedom: 50))

        let expected = 3 * log(2.0) - 2 - log(6.0)
        #expect(abs(Distributions.poissonLogLikelihood(count: 3, mean: 2) - expected) < 1e-12)
    }

    @Test func crpsPenalizesForecastsFurtherFromTheOutcome() {
        let samples = [4.0, 4.5, 5.0, 5.5, 6.0]
        #expect(Distributions.crps(samples: samples, observed: 5) < Distributions.crps(samples: samples, observed: 7))
    }
}

// MARK: - Stage 1: perception

struct PerceptionStageTests {

    @Test func perceptionCleansAndOrganizesIncomingEvents() {
        let cutoff = referenceDate
        var events: [Earthquake] = []
        for i in 0..<20 { events.append(quake("recent\(i)", daysBefore: cutoff, Double(i) + 0.5)) }
        for i in 0..<10 { events.append(quake("old\(i)", daysBefore: cutoff, 60 + Double(i) * 25)) }
        events.append(quake("recent0", daysBefore: cutoff, 1))                       // duplicate id
        events.append(quake("ocean", daysBefore: cutoff, 2, latitude: 0, longitude: -100))  // outside region
        events.append(quake("nomag", magnitude: 0, daysBefore: cutoff, 3))            // missing magnitude
        events.append(quake("future", daysBefore: cutoff, -1))                        // after cutoff

        var state = AlleyaState()
        let report = PerceptionStage.perceive(events: events, historyStart: cutoff.addingTimeInterval(-365 * day),
                                              cutoff: cutoff, state: &state)
        let bin = ForecastRegion.bin(latitude: 36.2, longitude: -118.8)!

        #expect(report.duplicates == 1)
        #expect(report.outOfRegion == 1)
        #expect(report.missingMagnitude == 1)
        #expect(report.rejectedFuture == 1)
        #expect(report.accepted == 31)
        #expect(report.bins[bin].totalCount == 31)
        #expect(report.bins[bin].recentCount == 21)
        #expect(report.bins[bin].magnitudes.count == 30)
        #expect(report.bins[bin].recentStrain > 0)
    }

    @Test func aBurstOfActivityIsFlaggedUnusualAndActivatesItsCell() {
        let cutoff = referenceDate
        var events = (0..<25).map { quake("burst\($0)", daysBefore: cutoff, Double($0) + 0.5) }
        events += (0..<5).map { quake("base\($0)", daysBefore: cutoff, 100 + Double($0) * 40) }

        var state = AlleyaState()
        let report = PerceptionStage.perceive(events: events, historyStart: cutoff.addingTimeInterval(-365 * day),
                                              cutoff: cutoff, state: &state)
        let bin = ForecastRegion.bin(latitude: 36.2, longitude: -118.8)!

        #expect(report.bins[bin].anomaly > 3)
        #expect(report.bins[bin].unusual)
        #expect(report.bins[bin].isolated)       // neighbours are quiet
        #expect(state.grid[.perception, bin].activation > state.anomalyThreshold)
        #expect(state.grid[.perception, bin].strength == 1)
    }
}

// MARK: - Stage 2: relationship discovery

struct RelationshipStageTests {

    @Test func initialLinksAreOneLocalAndOneDistantPerBin() {
        var rng = SeededGenerator(state: 1)
        let links = RelationshipStage.initialRelationships(rng: &rng)
        #expect(links.count == AlleyaStage.relationship.cellCount)
        for (i, link) in links.enumerated() {
            #expect(link.source == i / 2)
            if link.isDistant {
                let dr = abs(link.target / ForecastRegion.longitudeBins - link.source / ForecastRegion.longitudeBins)
                let dc = abs(link.target % ForecastRegion.longitudeBins - link.source % ForecastRegion.longitudeBins)
                #expect(dr > 2 || dc > 2)
            } else {
                #expect(ForecastRegion.neighbors(of: link.source).contains(link.target))
            }
        }
    }

    private static func report(source: Int, target: Int, sourceZ: Double, targetZ: Double) -> PerceptionReport {
        var report = PerceptionReport()
        report.bins[source].totalCount = 10
        report.bins[target].totalCount = 10
        report.bins[source].previousAnomaly = sourceZ
        report.bins[target].anomaly = targetZ
        return report
    }

    @Test func consistentLaggedCoMovementBecomesAPredictiveLink() {
        let source = 41, target = 42
        var state = AlleyaState()
        state.relationships = [Relationship(source: source, target: target, isDistant: false)]
        let report = Self.report(source: source, target: target, sourceZ: 3, targetZ: 3)

        for _ in 0..<10 { RelationshipStage.learn(perception: report, state: &state) }

        let link = state.relationships[0]
        #expect(link.strength > 0.5)
        #expect(link.support > 0 && link.hits == link.support)
        #expect(link.status == .predictive)
        #expect(state.grid[.relationship, 0].accuracy > 0.5)
    }

    @Test func linksThatKeepFailingAreRetiredAndReplaced() {
        let source = 41, target = 42
        var state = AlleyaState()
        state.relationships = [Relationship(source: source, target: target, isDistant: false, strength: 1)]
        let report = Self.report(source: source, target: target, sourceZ: 3, targetZ: -3)

        var retired = 0
        for _ in 0..<4 { retired += RelationshipStage.learn(perception: report, state: &state) }

        let link = state.relationships[0]
        #expect(retired == 1)
        #expect(link.support == 0 && link.status == .candidate)
        #expect(link.source == source && !link.isDistant)
        #expect(ForecastRegion.neighbors(of: source).contains(link.target))
    }

    @Test func linksBetweenEmptyBinsAreNotLearned() {
        var state = AlleyaState()
        state.relationships = [Relationship(source: 41, target: 42, isDistant: false)]
        RelationshipStage.learn(perception: PerceptionReport(), state: &state)
        #expect(state.relationships[0].strength == 0)
        #expect(state.relationships[0].support == 0)
    }

    @Test func migrationSignalIsStrongerAlongAMappedStructure() {
        // Two adjacent bins on the San Andreas Fault vs. two adjacent bins in Kansas.
        let faultA = ForecastRegion.bin(latitude: 35.9, longitude: -120.4)!
        let faultB = ForecastRegion.bin(latitude: 34.5, longitude: -117.5)!
        let plainA = ForecastRegion.bin(latitude: 39.5, longitude: -98.0)!
        let plainB = ForecastRegion.bin(latitude: 39.5, longitude: -101.0)!
        #expect(TectonicPrior.shareStructure(faultA, faultB))
        #expect(!TectonicPrior.shareStructure(plainA, plainB))

        var report = PerceptionReport()
        report.bins[faultA].anomaly = 3
        report.bins[plainA].anomaly = 3
        let links = [
            Relationship(source: faultA, target: faultB, isDistant: false, strength: 0.5, status: .predictive),
            Relationship(source: plainA, target: plainB, isDistant: false, strength: 0.5, status: .predictive)
        ]
        let incoming = [faultB: [0], plainB: [1]]
        let alongFault = RelationshipStage.migrationSignal(into: faultB, incoming: incoming, perception: report,
                                                            relationships: links)
        let acrossPlains = RelationshipStage.migrationSignal(into: plainB, incoming: incoming, perception: report,
                                                             relationships: links)
        #expect(abs(alongFault - 1.5 * acrossPlains) < 1e-12)
    }
}

// MARK: - Stage 3: historical memory

struct MemoryStageTests {

    private static func episode(bin: Int, start: Date, error: Double = 0, priority: Double = 1,
                                features: [Double] = [0, 0, 0, 0, 0]) -> MemoryEpisode {
        MemoryEpisode(bin: bin, windowStart: start, windowEnd: start.addingTimeInterval(30 * day),
                      features: features, predictedLargeProbability: 0.2, predictedMagnitude: 4,
                      observedMagnitude: 4 + error, observedCount: 3, magnitudeError: error,
                      wasMiss: false, priority: priority)
    }

    @Test func fullMemoryReplacesTheLowestPriorityExperience() {
        var state = AlleyaState()
        state.memory = (0..<MemoryStage.capacity).map {
            Self.episode(bin: $0 % 1_000, start: referenceDate.addingTimeInterval(Double($0) * day), priority: 5)
        }
        state.memory[7].priority = 0.1

        MemoryStage.store(Self.episode(bin: 999, start: .distantFuture, priority: 3), state: &state)
        #expect(state.memory.count == MemoryStage.capacity)
        #expect(state.memory[7].windowStart == .distantFuture)
    }

    @Test func sameBinAndWindowIsUpdatedNotDuplicated() {
        var state = AlleyaState()
        MemoryStage.store(Self.episode(bin: 3, start: referenceDate, error: 0.1), state: &state)
        MemoryStage.store(Self.episode(bin: 3, start: referenceDate, error: 0.9), state: &state)
        #expect(state.memory.count == 1)
        #expect(state.memory[0].magnitudeError == 0.9)
    }

    @Test func recallWeightsTheMostSimilarExperiences() {
        let past = referenceDate.addingTimeInterval(-90 * day)
        let memory = [
            Self.episode(bin: 1, start: past, error: 1.0, features: [1, 1, 1, 0, 0]),
            Self.episode(bin: 2, start: past, error: -1.0, features: [5, 5, 5, 1, 1])
        ]
        let recall = MemoryStage.recall(features: [1, 1, 1, 0, 0], cutoff: referenceDate, memory: memory)
        #expect(recall.matches == 2)
        #expect(recall.bias > 0.5)   // dominated by the identical situation
        #expect(recall.largeEventRate > 0.5)
    }

    @Test func priorityDecaysAndIsMirroredOntoTheGrid() {
        var state = AlleyaState()
        state.memory = [Self.episode(bin: 1, start: referenceDate, error: 0.4, priority: 2)]
        MemoryStage.refreshCells(state: &state)
        #expect(abs(state.memory[0].priority - 1.94) < 1e-12)
        #expect(state.grid[.memory, 0].value == 0.4)
        #expect(state.grid[.memory, 0].updates == 1)
    }
}

// MARK: - Stage 4: hypothesis generation

struct HypothesisStageTests {

    @Test func competingExplanationsAreGeneratedFromTheEvidence() {
        let bin = ForecastRegion.bin(latitude: 36.2, longitude: -118.8)!
        var report = PerceptionReport()
        report.historyDays = 90
        report.bins[bin].totalCount = 30
        report.bins[bin].recentCount = 2                         // well below the expected 10 → quiescence
        report.bins[bin].magnitudes = Array(repeating: 3.0, count: 30)
        report.bins[bin].largeRecentEvents = [(magnitude: 6.0, ageDays: 1)]  // → aftershock clustering

        var state = AlleyaState()
        HypothesisStage.generate(activeBins: [bin], perception: report, state: &state,
                                 relationshipsEnabled: true, hypothesesEnabled: true)

        let set = try! #require(state.hypothesisSets.first)
        let background = set.rates[Mechanism.background.rawValue]
        #expect(set.rates[Mechanism.clustering.rawValue] > background)
        #expect(abs(set.rates[Mechanism.quiescence.rawValue] - 1.5 * background) < 1e-12)
        #expect(abs(set.weights.reduce(0, +) - 1) < 1e-9)
        #expect(state.grid[.hypothesis, Mechanism.clustering.rawValue].updates == 1)
    }

    @Test func disablingHypothesesLeavesOnlyTheBackgroundExplanation() {
        let bin = ForecastRegion.bin(latitude: 36.2, longitude: -118.8)!
        var report = PerceptionReport()
        report.bins[bin].totalCount = 5
        var state = AlleyaState()
        HypothesisStage.generate(activeBins: [bin], perception: report, state: &state,
                                 relationshipsEnabled: false, hypothesesEnabled: false)
        #expect(state.hypothesisSets[0].weights == [1, 0, 0, 0])
    }

    @Test func structuralPriorRaisesTheRateOnAFaultComparedWithTheInterior() {
        let fault = ForecastRegion.bin(latitude: 35.9, longitude: -120.4)!
        let interior = ForecastRegion.bin(latitude: 39.5, longitude: -98.0)!
        var report = PerceptionReport()
        report.bins[fault].totalCount = 0
        report.bins[interior].totalCount = 0
        var state = AlleyaState()
        HypothesisStage.generate(activeBins: [fault, interior], perception: report, state: &state,
                                 relationshipsEnabled: false, hypothesesEnabled: true)
        #expect(state.hypothesisSets[0].rates[0] > 3 * state.hypothesisSets[1].rates[0])
    }

    @Test func evidenceFavorsTheExplanationThatMatchesWhatHappened() {
        var state = AlleyaState()
        state.hypothesisSets = [HypothesisSet(bin: 0, weights: [0.25, 0.25, 0.25, 0.25],
                                              rates: [0.01, 1.0, 0.01, 0.01])]
        HypothesisStage.learn(observedCounts: [0: 30], state: &state)

        let weights = state.hypothesisSets[0].weights
        #expect(weights[Mechanism.clustering.rawValue] > 0.25)
        #expect(weights[Mechanism.background.rawValue] < 0.25)
        #expect(weights.allSatisfy { $0 > 0.01 })                 // alternatives preserved
        #expect(abs(weights.reduce(0, +) - 1) < 1e-9)
        #expect(state.hypothesisSets[0].evidence[Mechanism.clustering.rawValue] > 0)
        #expect(state.mechanismQ[Mechanism.clustering.rawValue] > 0)
    }
}

// MARK: - Stages 5 and 6: simulation and probability

struct SimulationAndProbabilityTests {

    private static func state(bins: [Int], shape: Double, rate: Double, bValue: Double) -> AlleyaState {
        var state = AlleyaState()
        state.hypothesisSets = bins.map { bin in
            var set = HypothesisSet(bin: bin, weights: [1, 0, 0, 0])
            set.rateShape = shape
            set.rateRate = rate
            set.rates = [shape / rate, shape / rate, shape / rate, shape / rate]
            set.bShape = 1_000
            set.bRate = 1_000 / (bValue * log(10.0))
            return set
        }
        return state
    }

    @Test func simulationRunsOneTrajectoryPerSimulationCell() {
        let bins = [ForecastRegion.bin(latitude: 35.9, longitude: -120.4)!,
                    ForecastRegion.bin(latitude: 57.0, longitude: -155.0)!]   // Kodiak, inside the region
        var state = Self.state(bins: bins, shape: 100, rate: 10, bValue: 1)
        var result = SimulationResult(slotCount: bins.count)
        SimulationStage.simulate(into: &result, state: &state, stochastic: true, sampleParameters: true)

        #expect(result.trajectories == AlleyaStage.simulation.cellCount)
        #expect(result.regionMax.count == result.trajectories)
        #expect(result.largeIndicator.count == result.trajectories * bins.count)
        #expect(result.hostCounts.reduce(0, +) == result.trajectories)
        #expect(state.grid[.simulation, 999].updates == 1)
    }

    @Test func simulatedMagnitudesRespectTheTectonicCeiling() throws {
        let interior = ForecastRegion.bin(latitude: 39.5, longitude: -98.0)!
        #expect(TectonicPrior.contexts[interior].maxMagnitude == 7.5)

        // Absurd rate and low b-value force candidate magnitudes far above the ceiling.
        var state = Self.state(bins: [interior], shape: 10_000, rate: 100, bValue: 0.5)
        var result = SimulationResult(slotCount: 1)
        SimulationStage.simulate(into: &result, state: &state, stochastic: true, sampleParameters: false)

        #expect(result.constraintViolations > 0)
        #expect(result.slotMagnitudes[0].allSatisfy { $0 <= 7.5 })
    }

    @Test func disablingSimulationGivesASingleDeterministicProjection() {
        let bin = ForecastRegion.bin(latitude: 35.9, longitude: -120.4)!
        var first = Self.state(bins: [bin], shape: 10, rate: 10, bValue: 1)
        var second = first
        var a = SimulationResult(slotCount: 1), b = SimulationResult(slotCount: 1)
        first.rng = SeededGenerator(state: 1)
        second.rng = SeededGenerator(state: 2)
        SimulationStage.simulate(into: &a, state: &first, stochastic: false, sampleParameters: false)
        SimulationStage.simulate(into: &b, state: &second, stochastic: false, sampleParameters: false)
        #expect(a.trajectories == 1)
        #expect(a.regionMax == b.regionMax)
    }

    @Test func deterministicProjectionUsesTheMedianOfThePoissonMaximum() {
        let bin = ForecastRegion.bin(latitude: 35.9, longitude: -120.4)!

        // Mean 0.5 events per 30 days: P(no event) = e^−0.5 > ½, so the median outcome is no event.
        var quiet = Self.state(bins: [bin], shape: 0.5, rate: 30, bValue: 1)
        var quietResult = SimulationResult(slotCount: 1)
        SimulationStage.simulate(into: &quietResult, state: &quiet, stochastic: false, sampleParameters: false)
        #expect(quietResult.slotMagnitudes[0].isEmpty)

        // Mean 100 events, b = 1: median max = Mc + log10(100 / ln 2).
        var busy = Self.state(bins: [bin], shape: 100, rate: 30, bValue: 1)
        var busyResult = SimulationResult(slotCount: 1)
        SimulationStage.simulate(into: &busyResult, state: &busy, stochastic: false, sampleParameters: false)
        let expected = alleyaCompletenessMagnitude + log10(100 / log(2.0))
        #expect(abs((busyResult.slotMagnitudes[0].first ?? 0) - expected) < 1e-9)
    }

    @Test func closeCallBatchCreditsEverySimulationCellConsistently() {
        let bin = ForecastRegion.bin(latitude: 35.9, longitude: -120.4)!
        var state = Self.state(bins: [bin], shape: 100, rate: 10, bValue: 1)
        var result = SimulationResult(slotCount: 1)
        SimulationStage.simulate(into: &result, state: &state, stochastic: true, sampleParameters: true)
        SimulationStage.simulate(into: &result, state: &state, stochastic: true, sampleParameters: true)

        #expect(result.trajectories == 2 * AlleyaStage.simulation.cellCount)
        #expect(SimulationStage.cell(forTrajectory: 1_234) == 234)
        // Each cell was written once per batch — no cell skipped, none written twice in one batch.
        #expect((0..<AlleyaStage.simulation.cellCount).allSatisfy { state.grid[.simulation, $0].updates == 2 })
        // The cell holds the value of the latest trajectory mapped to it.
        #expect(state.grid[.simulation, 999].value == result.regionMax[1_999])
    }

    @Test func probabilitiesAreCoherentAndIntervalsOrdered() {
        let bins = [ForecastRegion.bin(latitude: 35.9, longitude: -120.4)!,
                    ForecastRegion.bin(latitude: 57.0, longitude: -155.0)!]   // Kodiak, inside the region
        var state = Self.state(bins: bins, shape: 20, rate: 10, bValue: 1)
        var result = SimulationResult(slotCount: bins.count)
        SimulationStage.simulate(into: &result, state: &state, stochastic: true, sampleParameters: true)
        let probabilities = ProbabilityStage.estimate(simulation: result, recalls: [], state: &state, bayesian: true)

        #expect(probabilities.count == bins.count)
        #expect(probabilities.map(\.hostProbability).reduce(0, +) <= 1 + 1e-9)
        for p in probabilities {
            #expect(p.largeProbability[0] <= p.largeProbability[1])
            #expect(p.largeProbability[1] <= p.largeProbability[2])
            #expect(p.epistemicShare >= 0 && p.epistemicShare <= 1)
            if let median = p.zoneMagnitude, let low = p.zoneMagnitudeLow, let high = p.zoneMagnitudeHigh {
                #expect(low <= median && median <= high)
            } else {
                Issue.record("Every slot should have simulated magnitudes at this rate")
            }
            #expect(state.grid[.probability, p.bin].updates == 1)
        }

        let joint = ProbabilityStage.joint(simulation: result, slotA: 0, slotB: 1)
        #expect(abs(joint.reduce(0, +) - 1) < 1e-9)
    }

    @Test func studentTWideningGrowsIntervalsWhenPastErrorsAreLarge() {
        let bin = ForecastRegion.bin(latitude: 35.9, longitude: -120.4)!
        var calm = Self.state(bins: [bin], shape: 20, rate: 10, bValue: 1)
        var result = SimulationResult(slotCount: 1)
        SimulationStage.simulate(into: &result, state: &calm, stochastic: true, sampleParameters: true)

        var noisy = calm
        noisy.magnitudeResiduals = [-1.5, 1.2, -0.8, 1.9, -1.1]
        let narrow = ProbabilityStage.estimate(simulation: result, recalls: [], state: &calm, bayesian: true)[0]
        let wide = ProbabilityStage.estimate(simulation: result, recalls: [], state: &noisy, bayesian: true)[0]

        let narrowWidth = (narrow.zoneMagnitudeHigh ?? 0) - (narrow.zoneMagnitudeLow ?? 0)
        let wideWidth = (wide.zoneMagnitudeHigh ?? 0) - (wide.zoneMagnitudeLow ?? 0)
        #expect(wideWidth > narrowWidth)
    }
}

// MARK: - Stages 7 and 8: validation and coordination

struct ValidationAndCoordinationTests {

    @Test func scoringAHitRecordsAccurateMetrics() {
        let bin = ForecastRegion.bin(latitude: 36.2, longitude: -118.8)!
        let f = forecast(bin: bin, latitude: 36.2, longitude: -118.8, windowStart: referenceDate)
        let outcome = [Earthquake(id: "hit", magnitude: 5.0, place: "Test",
                                  time: referenceDate.addingTimeInterval(5 * day),
                                  latitude: 36.2, longitude: -118.8, depthKm: 8)]
        let record = ValidationStage.score(f, outcomeEvents: outcome)

        #expect(record.hostHit)
        #expect(record.observedLargest == 5.0)
        #expect(abs((record.magnitudeError ?? .nan) - 0.4) < 1e-12)
        #expect((record.distanceKm ?? .infinity) < 1)
        #expect(record.intervalCovered)
        #expect(abs(record.brier - 0.04) < 1e-12)       // (0.8 − 1)²
        #expect(abs(record.hostNLL + log(0.4)) < 1e-12)
        #expect(record.calibrationCount.reduce(0, +) == 1)
    }

    @Test func scoringAQuietWindowIsAMissWithoutMagnitudeError() {
        let bin = ForecastRegion.bin(latitude: 36.2, longitude: -118.8)!
        let record = ValidationStage.score(forecast(bin: bin, latitude: 36.2, longitude: -118.8,
                                                    windowStart: referenceDate), outcomeEvents: [])
        #expect(!record.hostHit)
        #expect(record.observedLargest == nil && record.magnitudeError == nil)
        #expect(abs(record.brier - 0.64) < 1e-12)       // (0.8 − 0)²
    }

    @Test func coordinationAllocatesAtMost375ActiveBins() {
        var report = PerceptionReport()
        for bin in 0..<400 { report.bins[bin].totalCount = bin + 1 }
        var state = AlleyaState()
        let active = CoordinationStage.allocate(perception: report, state: &state, enabled: true)

        #expect(active.count == HypothesisStage.slotCount)
        #expect(Set(active).count == active.count)
        #expect(active.allSatisfy { report.bins[$0].totalCount > 0 })
        #expect(state.grid[.coordination, 999].updates == 1)
    }

    @Test func disabledCoordinationRanksByActivityOnly() {
        var report = PerceptionReport()
        report.bins[10].totalCount = 5
        report.bins[20].totalCount = 50
        var state = AlleyaState()
        #expect(CoordinationStage.allocate(perception: report, state: &state, enabled: false) == [20, 10])
    }

    @Test func coordinationRequestsMoreSimulationOnlyForCloseCalls() {
        #expect(CoordinationStage.needsMoreSimulation([slotProbability(bin: 1, host: 0.30),
                                                       slotProbability(bin: 2, host: 0.28)]))
        #expect(!CoordinationStage.needsMoreSimulation([slotProbability(bin: 1, host: 0.60),
                                                        slotProbability(bin: 2, host: 0.10)]))
    }
}

// MARK: - End-to-end feedback cycle

struct FeedbackCycleTests {

    private static let start = referenceDate
    private static let events = AlleyaSyntheticTests.syntheticCatalog(
        hotLatitude: 36.2, hotLongitude: -118.8, start: referenceDate, days: 400)

    @Test func walkForwardTouchesEveryStageOfTheGrid() async {
        var state = AlleyaState()
        var log: [String] = []
        let forecast = AlleyaEngine.walkForward(state: &state, events: Self.events, historyStart: Self.start,
                                                cutoff: Self.start.addingTimeInterval(300 * day),
                                                disabled: [], log: &log)
        #expect(forecast != nil)
        for stage in AlleyaStage.allCases {
            let touched = (0..<stage.cellCount).contains { state.grid[stage, $0].updates > 0 }
            #expect(touched, "Stage \(stage.title) never updated a cell")
        }
        #expect(!state.memory.isEmpty)
        #expect(state.cycleHistory.count == 8)       // (300 − 60) / 30 validated windows
    }

    @Test func explorationDecaysButNeverBelowTheMinimum() async {
        var state = AlleyaState()
        var log: [String] = []
        _ = AlleyaEngine.walkForward(state: &state, events: Self.events, historyStart: Self.start,
                                     cutoff: Self.start.addingTimeInterval(390 * day), disabled: [], log: &log)
        #expect(state.parameters.explorationRate < 0.20)
        #expect(state.parameters.explorationRate >= state.parameters.minimumExplorationRate)
    }

    @Test func disablingValidationStopsLearning() async {
        var state = AlleyaState()
        var log: [String] = []
        _ = AlleyaEngine.walkForward(state: &state, events: Self.events, historyStart: Self.start,
                                     cutoff: Self.start.addingTimeInterval(300 * day),
                                     disabled: [.validation], log: &log)
        #expect(state.cycleHistory.count == 8)                 // still scored for ablation
        #expect(state.mechanismQ == [0, 0, 0, 0])
        #expect(state.parameters.explorationRate == 0.20)
        #expect(state.memory.isEmpty)
    }

    @Test func runsAreReproducible() async throws {
        let cutoff = Self.start.addingTimeInterval(300 * day)
        let a = await AlleyaEngine(persistent: false).run(events: Self.events, historyStart: Self.start, cutoff: cutoff)
        let b = await AlleyaEngine(persistent: false).run(events: Self.events, historyStart: Self.start, cutoff: cutoff)
        let fa = try #require(a.forecast), fb = try #require(b.forecast)
        #expect(fa.bin == fb.bin)
        #expect(fa.magnitude == fb.magnitude)
        #expect(a.activations == b.activations)
    }

    @Test func earlierForecastsAreValidatedWhenTheirWindowCloses() async throws {
        let engine = AlleyaEngine(persistent: false)
        let first = await engine.run(events: Self.events, historyStart: Self.start,
                                     cutoff: Self.start.addingTimeInterval(300 * day))
        #expect(first.forecastLog.count == 1 && first.forecastLog[0].outcome == nil)

        let later = await engine.run(events: Self.events, historyStart: Self.start,
                                     cutoff: Self.start.addingTimeInterval(340 * day))
        let validated = try #require(later.forecastLog.first)
        #expect(validated.outcome != nil)
        #expect(later.log.contains { $0.hasPrefix("Validated forecast") })
    }

    @Test func movingTheCutoffBackwardResetsToPreventLeakage() async {
        let engine = AlleyaEngine(persistent: false)
        _ = await engine.run(events: Self.events, historyStart: Self.start,
                             cutoff: Self.start.addingTimeInterval(390 * day))
        let earlier = await engine.run(events: Self.events, historyStart: Self.start,
                                       cutoff: Self.start.addingTimeInterval(200 * day))
        #expect(earlier.log.contains { $0.contains("fresh state") })
    }

    @Test func ablationComparesTheFullArchitectureWithEachGroupDisabled() async {
        let results = await AlleyaEngine(persistent: false).runAblation(
            events: Self.events, historyStart: Self.start, cutoff: Self.start.addingTimeInterval(240 * day))
        #expect(results.count == 9)
        #expect(results.first?.name == "Full architecture")
        #expect(results.last?.name == "Without physics layer")
        #expect(results.allSatisfy { $0.metrics.cycles == 6 })
    }
}
