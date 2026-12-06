//
//  AlleyaEngine.swift
//  CA Earthquake Predictor
//
//  Runs the Alleya ML pipeline and its continuous feedback cycle:
//  perception → coordination → relationships → hypotheses (+ memory) → simulation →
//  probability → forecast, then — once the outcome is known — validation and learning
//  distributed back through every stage. State persists between app launches.
//

import Foundation

// MARK: - Persistent state

nonisolated struct AlleyaState: Codable, Sendable {
    var grid = AlleyaGrid()
    var parameters = LearningParameters()
    var relationships: [Relationship]
    var memory: [MemoryEpisode] = []
    var hypothesisSets: [HypothesisSet] = []
    /// Q-value of each explanation type (background, clustering, migration, quiescence).
    var mechanismQ = [0.0, 0, 0, 0]
    /// Global rate calibration learned from observed vs predicted counts.
    var rateScale = 1.0
    /// Perception activation level above which a bin is flagged unusual.
    var anomalyThreshold = 0.8
    var binError = [Double](repeating: 0, count: ForecastRegion.binCount)
    var binEpistemic = [Double](repeating: 0.5, count: ForecastRegion.binCount)
    /// Validated observed − forecast magnitudes, used for Student-t predictive intervals.
    var magnitudeResiduals: [Double] = []
    var cycleHistory: [CycleRecord] = []
    var forecastLog: [AlleyaForecast] = []
    /// End of the latest outcome window already learned from.
    var trainedThrough: Date?
    /// Physics-layer parameters fitted from validated windows (nil until the first update).
    var physicsCalibration: PhysicsCalibration?
    var rng: SeededGenerator

    init(seed: UInt64 = 0xA11E_7A) {
        var rng = SeededGenerator(state: seed)
        relationships = RelationshipStage.initialRelationships(rng: &rng)
        self.rng = rng
    }
}

// MARK: - Forecast output

/// The "F" pin: where the largest North American earthquake of the next 30 days is most likely
/// to occur, its expected magnitude and the supporting probability information.
nonisolated struct AlleyaForecast: Codable, Sendable, Identifiable {
    var id = UUID()
    var windowStart: Date
    var windowEnd: Date
    var bin: Int
    var latitude: Double
    var longitude: Double
    /// Posterior predictive median magnitude, with a 90% credible interval.
    var magnitude: Double
    var magnitudeLow: Double
    var magnitudeHigh: Double
    /// P(this location hosts the largest event in the region during the window).
    var hostProbability: Double
    /// P(M4.5+ here) within 7, 14 and 30 days.
    var largeProbability: [Double]
    var dominantMechanism: Mechanism
    var mechanismWeights: [Double]
    var epistemicShare: Double
    /// Distribution of the largest magnitude anywhere in the region.
    var regionMedian: Double
    var regionLow: Double
    var regionHigh: Double
    var regionSamples: [Double]
    var hostProbabilities: [Int: Double]
    var binLargeProbabilities: [Int: Double]
    /// The two leading locations and their joint M4.5+ distribution (both, first, second, neither).
    var topBins: [Int]
    var jointLarge: [Double]
    var outcome: CycleRecord?
    /// Predicted future stress zones (one F pin each). Optional so older saved forecasts still load.
    var futureZones: [StressZone]?
    /// Current stress areas derived from where prior quakes released strain in the last 30 days.
    var currentStress: [CurrentStressArea]?
}

/// A location where Alleya expects elevated seismic stress release in the forecast window.
nonisolated struct StressZone: Codable, Sendable, Identifiable {
    var id: Int { bin }
    var bin: Int
    var latitude: Double
    var longitude: Double
    /// Largest magnitude expected here in 30 days: median and 90% interval.
    var magnitude: Double
    var magnitudeLow: Double
    var magnitudeHigh: Double
    /// P(M4.5+ here) within 7, 14 and 30 days.
    var largeProbability: [Double]
    /// Expected 30-day event rate relative to this location's long-term background (1 = normal).
    var stressIndex: Double
    /// P(this is where the region's largest quake of the window occurs).
    var hostProbability: Double
    var dominantMechanism: Mechanism
    var epistemicShare: Double
    /// Nearest mapped tectonic feature, e.g. "San Andreas Fault (12 km)". Optional for older saves.
    var tectonicSetting: String?
    /// Physical magnitude ceiling used for this zone's simulations.
    var maxMagnitude: Double?
    /// Physics-layer diagnostics (ETAS, ΔCFS, geodesy, renewal, fluids, completeness). Optional for older saves.
    var physics: ZonePhysics?
}

nonisolated struct CurrentStressArea: Codable, Sendable, Identifiable {
    var id: Int { bin }
    var bin: Int
    var latitude: Double
    var longitude: Double
    /// Benioff strain released in the last 30 days, normalised so the strongest area is 1.
    var relativeStrain: Double
    var recentCount: Int
    var largestRecent: Double?
}

// MARK: - Metrics

nonisolated struct AlleyaMetrics: Sendable {
    var cycles = 0
    var magnitudeMAE = Double.nan
    var magnitudeRMSE = Double.nan
    var meanDistanceKm = Double.nan
    var hostHitRate = Double.nan
    var hostNLL = Double.nan
    var jointNLL = Double.nan
    var crps = Double.nan
    var brier = Double.nan
    var calibrationError = Double.nan
    var intervalCoverage = Double.nan
    var intervalWidth = Double.nan
    /// MAE of the first half of cycles minus the second half (positive = improving with experience).
    var adaptationGain = Double.nan
    var processingSeconds = 0.0
    var memoryBytes = 0

    init(records: [CycleRecord], processingSeconds: Double, memoryBytes: Int) {
        self.processingSeconds = processingSeconds
        self.memoryBytes = memoryBytes
        cycles = records.count
        guard !records.isEmpty else { return }

        func mean(_ values: [Double]) -> Double {
            values.isEmpty ? .nan : values.reduce(0, +) / Double(values.count)
        }
        let errors = records.compactMap(\.magnitudeError)
        magnitudeMAE = mean(errors.map(abs))
        magnitudeRMSE = sqrt(mean(errors.map { $0 * $0 }))
        meanDistanceKm = mean(records.compactMap(\.distanceKm))
        hostHitRate = mean(records.map { $0.hostHit ? 1 : 0 })
        hostNLL = mean(records.map(\.hostNLL))
        jointNLL = mean(records.map(\.jointNLL))
        crps = mean(records.compactMap(\.crps))
        brier = mean(records.map(\.brier))
        intervalCoverage = mean(records.filter { $0.observedLargest != nil }.map { $0.intervalCovered ? 1 : 0 })
        intervalWidth = mean(records.map(\.intervalWidth))

        // Expected calibration error over the reliability buckets.
        var predicted = [Double](repeating: 0, count: 5), observed = predicted, count = predicted
        for record in records {
            for b in 0..<5 {
                predicted[b] += record.calibrationPredicted[b]
                observed[b] += record.calibrationObserved[b]
                count[b] += record.calibrationCount[b]
            }
        }
        let total = count.reduce(0, +)
        if total > 0 {
            calibrationError = (0..<5).reduce(0) { sum, b in
                count[b] > 0 ? sum + abs(predicted[b] - observed[b]) / total : sum
            }
        }

        let half = errors.count / 2
        if half >= 2 {
            adaptationGain = mean(errors.prefix(half).map(abs)) - mean(errors.suffix(errors.count - half).map(abs))
        }
    }
}

nonisolated struct AlleyaRunResult: Sendable {
    var forecast: AlleyaForecast?
    var metrics: AlleyaMetrics
    var activations: [Double]
    var log: [String]
    var forecastLog: [AlleyaForecast]
}

/// Downloadable snapshot of the data used by the cellular automaton.
nonisolated struct AlleyaExport: Encodable, Sendable {
    struct StageLayout: Encodable, Sendable {
        var stage: String
        var firstRow: Int
        var rowCount: Int
        var firstCell: Int
        var cellCount: Int
    }

    var exportedAt: Date
    var gridSide: Int
    var historyStart: Date
    var cutoff: Date
    /// Which rows / cell indices of `state.grid.cells` belong to each stage.
    var stages: [StageLayout]
    /// The USGS events the automaton perceived and learned from.
    var inputEvents: [Earthquake]
    /// Full automaton state: cells, relationships, memory, hypotheses, parameters, history.
    var state: AlleyaState
}

nonisolated struct AblationResult: Sendable, Identifiable {
    var id: String { name }
    var name: String
    var metrics: AlleyaMetrics
}

// MARK: - Engine

actor AlleyaEngine {
    static let forecastDays = 30.0
    static let historyDays = 365.0
    static let maximumCurrentStressAreas = 25

    private var state: AlleyaState
    private let storeURL: URL?
    /// Fault, fluid, geodetic and slow-slip inputs for the physics layer.
    private var physicsInputs = PhysicsInputs.northAmericaDefaults

    /// Replaces the physics inputs, e.g. with live GNSS strain rates, slow-slip events, injection
    /// records or focal mechanisms.
    func setPhysicsInputs(_ inputs: PhysicsInputs) {
        physicsInputs = inputs
    }

    init(persistent: Bool = true) {
        let url = persistent ? Self.defaultStoreURL() : nil
        storeURL = url
        if let url, let data = try? Data(contentsOf: url),
           let saved = try? Self.decoder().decode(AlleyaState.self, from: data) {
            state = saved
        } else {
            state = AlleyaState()
        }
    }

    func reset() {
        state = AlleyaState()
        save()
    }

    /// Learns from every closed 30-day window in the history, then forecasts the window that
    /// starts at `cutoff`. Only events before each prediction time are ever used to make it.
    /// `progress` receives the completed fraction (0...1) of the cellular automaton cycles.
    func run(events: [Earthquake], historyStart: Date, cutoff: Date,
             progress: (@Sendable (Double) -> Void)? = nil) -> AlleyaRunResult {
        let clock = ContinuousClock()
        let started = clock.now
        var log: [String] = []

        if let trained = state.trainedThrough, cutoff < trained {
            state = AlleyaState()
            log.append("Cutoff precedes data already learned from — started a fresh state to prevent future leakage.")
        }

        // Feedback cycle: score earlier forecasts whose windows have now closed.
        for i in state.forecastLog.indices {
            let logged = state.forecastLog[i]
            guard logged.outcome == nil, logged.windowEnd <= cutoff, logged.windowStart >= historyStart else { continue }
            let outcome = events.filter { $0.time >= logged.windowStart && $0.time < logged.windowEnd }
            let record = ValidationStage.score(logged, outcomeEvents: outcome)
            state.forecastLog[i].outcome = record
            log.append("Validated forecast for \(logged.windowStart.formatted(date: .abbreviated, time: .omitted)): "
                + (record.hostHit ? "location hit" : "location miss")
                + (record.magnitudeError.map { ", magnitude error \($0.formatted(.number.precision(.fractionLength(2))))" } ?? ""))
        }

        let forecast = Self.walkForward(state: &state, events: events, historyStart: historyStart,
                                        cutoff: cutoff, disabled: [], physics: physicsInputs, log: &log,
                                        progress: progress)
        if let forecast {
            state.forecastLog.removeAll { $0.outcome == nil && $0.windowStart == forecast.windowStart }
            state.forecastLog.append(forecast)
            state.forecastLog = Array(state.forecastLog.suffix(50))
        }
        save()

        let elapsed = started.duration(to: clock.now)
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        return AlleyaRunResult(
            forecast: forecast,
            metrics: AlleyaMetrics(records: state.cycleHistory, processingSeconds: seconds,
                                   memoryBytes: Self.memoryBytes(state)),
            activations: state.grid.cells.map(\.activation),
            log: log,
            forecastLog: state.forecastLog)
    }

    /// Re-runs the identical walk-forward evaluation from a fresh state with each functional group
    /// disabled in turn, using the same data, splits and random seed.
    func runAblation(events: [Earthquake], historyStart: Date, cutoff: Date) -> [AblationResult] {
        let removable: [AlleyaStage] = [.relationship, .memory, .hypothesis, .simulation,
                                        .probability, .validation, .coordination]
        let inputs = physicsInputs
        let variants: [(String, Set<AlleyaStage>, PhysicsInputs?)] = [("Full architecture", [], inputs)]
            + removable.map { ("Without \($0.title)", [$0], inputs) }
            + [("Without physics layer", [], nil)]
        let clock = ContinuousClock()

        return variants.map { name, disabled, physics in
            var fresh = AlleyaState()
            var log: [String] = []
            let started = clock.now
            _ = Self.walkForward(state: &fresh, events: events, historyStart: historyStart,
                                 cutoff: cutoff, disabled: disabled, physics: physics, log: &log)
            let elapsed = started.duration(to: clock.now)
            let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
            return AblationResult(name: name, metrics: AlleyaMetrics(
                records: fresh.cycleHistory, processingSeconds: seconds, memoryBytes: Self.memoryBytes(fresh)))
        }
    }

    // MARK: Pipeline

    /// `physics` nil disables the physics layer (used by the ablation study).
    static func walkForward(state: inout AlleyaState, events: [Earthquake], historyStart: Date, cutoff: Date,
                            disabled: Set<AlleyaStage>, physics: PhysicsInputs? = .northAmericaDefaults,
                            log: inout [String],
                            progress: (@Sendable (Double) -> Void)? = nil) -> AlleyaForecast? {
        let window = forecastDays * 86_400
        var t = historyStart.addingTimeInterval(60 * 86_400)
        var learned = 0
        // Total steps = every walk-forward window plus the final live forecast cycle.
        let windowCount = max(0, Int((cutoff.timeIntervalSince(t) / window).rounded(.down)))
        let totalSteps = Double(windowCount + 1)
        var completedSteps = 0.0
        progress?(0)
        while t.addingTimeInterval(window) <= cutoff {
            let end = t.addingTimeInterval(window)
            // Skip windows already learned in an earlier session (continuous, not repeated, learning).
            if state.trainedThrough.map({ end > $0 }) ?? true {
                let outcome = events.filter { $0.time >= t && $0.time < end }
                _ = cycle(state: &state, events: events, historyStart: historyStart, cutoff: t,
                          outcome: outcome, disabled: disabled, physics: physics, log: &log)
                state.trainedThrough = end
                learned += 1
            }
            t = end
            completedSteps += 1
            progress?(min(completedSteps / totalSteps, 1))
        }
        log.append("Walk-forward learning: \(learned) new validated 30-day cycles (\(state.cycleHistory.count) total).")
        let forecast = cycle(state: &state, events: events, historyStart: historyStart, cutoff: cutoff,
                             outcome: nil, disabled: disabled, physics: physics, log: &log)
        progress?(1)
        return forecast
    }

    /// One pass through all eight stages. `outcome` is nil for a live forecast and contains the
    /// window's real events during walk-forward learning.
    static func cycle(state: inout AlleyaState, events: [Earthquake], historyStart: Date, cutoff: Date,
                      outcome: [Earthquake]?, disabled: Set<AlleyaStage>,
                      physics inputs: PhysicsInputs? = .northAmericaDefaults,
                      log: inout [String]) -> AlleyaForecast? {
        let enabled = { (stage: AlleyaStage) in !disabled.contains(stage) }

        // 1. Perception
        let perception = PerceptionStage.perceive(events: events, historyStart: historyStart,
                                                  cutoff: cutoff, state: &state)
        // Physics layer: ETAS, ΔCFS, geodesy, slow slip, fluids, renewal and Mc(t) from pre-cutoff data.
        let physics = inputs.map {
            PhysicsStage.compute(events: events, historyStart: historyStart, cutoff: cutoff, perception: perception,
                                 inputs: $0, calibration: state.physicsCalibration)
        }
        // 8. Coordination allocates attention
        let active = CoordinationStage.allocate(perception: perception, state: &state, enabled: enabled(.coordination),
                                                physics: physics)
        guard !active.isEmpty else {
            log.append("Perception found no usable events before \(cutoff.formatted()).")
            return nil
        }
        // 2. Relationships
        var retired = 0
        if enabled(.relationship) { retired = RelationshipStage.learn(perception: perception, state: &state) }
        // 4. Hypotheses
        HypothesisStage.generate(activeBins: active, perception: perception, state: &state,
                                 relationshipsEnabled: enabled(.relationship), hypothesesEnabled: enabled(.hypothesis),
                                 physics: physics)
        // 3. Memory recall for each active bin
        let recalls: [MemoryRecall] = enabled(.memory)
            ? state.hypothesisSets.map {
                MemoryStage.recall(features: MemoryStage.features(perception.bins[$0.bin], historyDays: perception.historyDays),
                                   cutoff: cutoff, memory: state.memory)
            }
            : []
        // 5. Simulation and 6. Probability, with an extra batch if coordination asks for one
        var simulation = SimulationResult(slotCount: state.hypothesisSets.count)
        SimulationStage.simulate(into: &simulation, state: &state, stochastic: enabled(.simulation),
                                 sampleParameters: enabled(.probability))
        var probabilities = ProbabilityStage.estimate(simulation: simulation, recalls: recalls, state: &state,
                                                      bayesian: enabled(.probability))
        var extraBatch = false
        if enabled(.coordination), enabled(.simulation), CoordinationStage.needsMoreSimulation(probabilities) {
            SimulationStage.simulate(into: &simulation, state: &state, stochastic: true,
                                     sampleParameters: enabled(.probability))
            probabilities = ProbabilityStage.estimate(simulation: simulation, recalls: recalls, state: &state,
                                                      bayesian: enabled(.probability))
            extraBatch = true
        }

        guard let forecast = makeForecast(probabilities: probabilities, simulation: simulation,
                                          perception: perception, state: state, cutoff: cutoff,
                                          physics: physics) else { return nil }

        if outcome == nil {
            let redundant = state.hypothesisSets.reduce(0) { $0 + $1.extras.dropFirst().filter { $0 <= 0 }.count }
            log.append("Perception: \(perception.accepted) events, \(perception.missingMagnitude) missing magnitudes, "
                + "\(perception.duplicates) duplicates, \(perception.unusualBins) unusual bins "
                + "(\(perception.isolatedBins) isolated), \(perception.unusualDepth) unusual depths.")
            log.append("Coordination: \(active.count) bins allocated, \(redundant) redundant hypotheses folded into background"
                + (extraBatch ? ", extra simulation batch run (close call)." : "."))
            log.append("Relationships: \(state.relationships.filter { $0.status == .predictive }.count) predictive "
                + "(statistical, not proven causal), \(retired) retired this cycle.")
            log.append("Simulation: \(simulation.trajectories) trajectories, \(simulation.constraintViolations) constraint corrections.")
            let onStructures = active.filter { TectonicPrior.contexts[$0].label != nil }.count
            log.append("Tectonic prior: \(onStructures) of \(active.count) active bins lie on mapped faults, "
                + "subduction zones or volcanic fields.")
            if let physics {
                let two = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(2))
                let peak = physics.bins.map(\.peakCoulombMPa).max(by: { abs($0) < abs($1) }) ?? 0
                log.append("Physics – ETAS: \(physics.directTriggered.formatted(two)) direct + "
                    + "\(physics.cascadeTriggered.formatted(two)) later-generation triggered events over "
                    + "\(physics.generations) generations (window branching \(physics.windowBranching.formatted(two)), "
                    + "productivity ×\((state.physicsCalibration?.etasProductivity ?? 1).formatted(two))).")
                log.append("Physics – ΔCFS from \(physics.coulombSources) M5+ ruptures (peak \((peak * 10).formatted(two)) bar), "
                    + "\(physics.slowSlipSources) slow-slip sources, \(physics.activeFluidSources) active fluid sources, "
                    + "renewal on \(physics.renewalBins) fault bins.")
                log.append("Physics – Mc(t) elevated in \(physics.maskedBins) bins (\(physics.missingEvents.formatted(two)) "
                    + "masked aftershocks restored), \(physics.swarmBins) swarm-like bins.")
            }
        }

        // 7. Validation + feedback distribution
        if let outcome {
            let record = ValidationStage.score(forecast, outcomeEvents: outcome)
            state.cycleHistory.append(record)
            if enabled(.validation) {
                learn(record: record, outcome: outcome, cutoff: cutoff, perception: perception,
                      probabilities: probabilities, simulation: simulation, state: &state,
                      memoryEnabled: enabled(.memory), coordinationEnabled: enabled(.coordination))
                if let physics {
                    var calibration = state.physicsCalibration ?? PhysicsCalibration()
                    PhysicsStage.learn(field: physics, observedCounts: ValidationStage.observedCounts(outcome).counts,
                                       sets: state.hypothesisSets, calibration: &calibration,
                                       learningRate: state.parameters.learningRate)
                    state.physicsCalibration = calibration
                }
            }
        }
        return forecast
    }

    static func makeForecast(probabilities: [SlotProbability], simulation: SimulationResult,
                             perception: PerceptionReport, state: AlleyaState, cutoff: Date,
                             physics: PhysicsField? = nil) -> AlleyaForecast? {
        let ranked = probabilities.indices.sorted { probabilities[$0].hostProbability > probabilities[$1].hostProbability }
        guard let bestSlot = ranked.first,
              let median = probabilities[bestSlot].magnitudeMedian,
              let low = probabilities[bestSlot].magnitudeLow,
              let high = probabilities[bestSlot].magnitudeHigh else { return nil }

        let best = probabilities[bestSlot]
        let location = perception.bins[best.bin].epicenter ?? ForecastRegion.center(of: best.bin)
        let set = state.hypothesisSets[bestSlot]
        let dominant = set.weights.indices.max { set.weights[$0] < set.weights[$1] } ?? 0

        let topSlots = Array(ranked.prefix(2))
        let joint = topSlots.count == 2
            ? ProbabilityStage.joint(simulation: simulation, slotA: topSlots[0], slotB: topSlots[1])
            : []

        let region = simulation.regionMax.sorted()
        let step = max(1, region.count / 200)
        let samples = stride(from: 0, to: region.count, by: step).map { region[$0] }

        var hostProbabilities: [Int: Double] = [:], largeProbabilities: [Int: Double] = [:]
        for p in probabilities {
            if p.hostProbability > 0 { hostProbabilities[p.bin] = p.hostProbability }
            largeProbabilities[p.bin] = p.largeProbability[2]
        }

        // Future stress zones: every evaluated location, most likely first. The map filters them
        // by the user's chosen acceptance percentage, so changing it needs no new forecast.
        let zoneSlots = probabilities.indices
            .sorted { probabilities[$0].largeProbability[2] > probabilities[$1].largeProbability[2] }
        let zones: [StressZone] = zoneSlots.compactMap { slot in
            let p = probabilities[slot]
            guard let magnitude = p.zoneMagnitude, let low = p.zoneMagnitudeLow,
                  let high = p.zoneMagnitudeHigh else { return nil }
            let zoneSet = state.hypothesisSets[slot]
            let place = perception.bins[p.bin].epicenter ?? ForecastRegion.center(of: p.bin)
            let backgroundCount = zoneSet.rateShape / zoneSet.rateRate * forecastDays
            let leading = zoneSet.weights.indices.max { zoneSet.weights[$0] < zoneSet.weights[$1] } ?? 0
            return StressZone(
                bin: p.bin, latitude: place.latitude, longitude: place.longitude,
                magnitude: magnitude, magnitudeLow: low, magnitudeHigh: high,
                largeProbability: p.largeProbability,
                stressIndex: backgroundCount > 0 ? p.expectedCount / backgroundCount : 1,
                hostProbability: p.hostProbability,
                dominantMechanism: Mechanism(rawValue: leading) ?? .background,
                epistemicShare: p.epistemicShare,
                tectonicSetting: TectonicPrior.contexts[p.bin].label,
                maxMagnitude: min(TectonicPrior.contexts[p.bin].maxMagnitude, zoneSet.ceiling ?? .infinity),
                physics: physics.map { ZonePhysics($0.bins[p.bin]) })
        }

        // Current stress: where prior quakes released the most strain in the last 30 days.
        let strained = (0..<ForecastRegion.binCount)
            .filter { perception.bins[$0].recentStrain > 0 }
            .sorted { perception.bins[$0].recentStrain > perception.bins[$1].recentStrain }
            .prefix(maximumCurrentStressAreas)
        let maxStrain = strained.first.map { perception.bins[$0].recentStrain } ?? 1
        let currentStress = strained.map { bin in
            let obs = perception.bins[bin]
            let place = obs.epicenter ?? ForecastRegion.center(of: bin)
            return CurrentStressArea(bin: bin, latitude: place.latitude, longitude: place.longitude,
                                     relativeStrain: obs.recentStrain / maxStrain,
                                     recentCount: obs.recentCount, largestRecent: obs.largestRecent)
        }

        return AlleyaForecast(
            windowStart: cutoff,
            windowEnd: cutoff.addingTimeInterval(forecastDays * 86_400),
            bin: best.bin,
            latitude: location.latitude,
            longitude: location.longitude,
            magnitude: median,
            magnitudeLow: low,
            magnitudeHigh: high,
            hostProbability: best.hostProbability,
            largeProbability: best.largeProbability,
            dominantMechanism: Mechanism(rawValue: dominant) ?? .background,
            mechanismWeights: set.weights,
            epistemicShare: best.epistemicShare,
            regionMedian: Distributions.quantile(region, 0.5),
            regionLow: Distributions.quantile(region, 0.05),
            regionHigh: Distributions.quantile(region, 0.95),
            regionSamples: samples,
            hostProbabilities: hostProbabilities,
            binLargeProbabilities: largeProbabilities,
            topBins: topSlots.map { probabilities[$0].bin },
            jointLarge: joint,
            futureZones: zones,
            currentStress: currentStress)
    }

    /// Distributes what validation learned to every stage (the feedback cycle).
    static func learn(record: CycleRecord, outcome: [Earthquake], cutoff: Date, perception: PerceptionReport,
                      probabilities: [SlotProbability], simulation: SimulationResult, state: inout AlleyaState,
                      memoryEnabled: Bool, coordinationEnabled: Bool) {
        let lr = state.parameters.learningRate
        let (counts, largest) = ValidationStage.observedCounts(outcome)

        // Did the migration explanation beat background where it was proposed?
        var migrationHelped: [Int: Bool] = [:]
        for set in state.hypothesisSets where set.extras[Mechanism.migration.rawValue] > 0 {
            let n = counts[set.bin] ?? 0
            migrationHelped[set.bin] = Distributions.poissonLogLikelihood(count: n, mean: set.rates[2] * 30)
                > Distributions.poissonLogLikelihood(count: n, mean: set.rates[0] * 30)
        }

        // Hypotheses: Bayesian evidence and Q-learning of explanation types.
        HypothesisStage.learn(observedCounts: counts, state: &state)

        // Validation and probability cells: per-bin Brier score.
        for p in probabilities {
            let o = (largest[p.bin] ?? 0) >= alleyaLargeMagnitude ? 1.0 : 0
            let brier = (p.largeProbability[2] - o) * (p.largeProbability[2] - o)
            state.binError[p.bin] += lr * (brier - state.binError[p.bin])
            state.grid[.validation, p.bin].value = brier
            state.grid.transition(.validation, p.bin, input: brier * 4 - 1)
            state.grid.reinforce(.validation, p.bin, score: 1 - brier, learningRate: lr)
            state.grid.reinforce(.probability, p.bin, score: 1 - brier, learningRate: lr)
        }

        // Simulation cells: how close each trajectory came to the observed regional maximum.
        // Every trajectory (including close-call batches) credits the cell it was written to.
        if let observedMax = record.observedLargest {
            for (t, regionMax) in simulation.regionMax.enumerated() {
                let score = 1 - min(1, abs(regionMax - observedMax) / 2)
                state.grid.reinforce(.simulation, SimulationStage.cell(forTrajectory: t), score: score, learningRate: lr)
            }
        }

        if let error = record.magnitudeError {
            state.magnitudeResiduals.append(error)
            state.magnitudeResiduals = Array(state.magnitudeResiduals.suffix(200))
        }

        // Memory keeps every experience, giving mistakes higher retention priority.
        if memoryEnabled {
            for (slot, set) in state.hypothesisSets.enumerated() where slot < probabilities.count {
                let p = probabilities[slot]
                let observed = largest[set.bin]
                // Compare with this area's own predicted largest magnitude — not the larger value
                // conditional on hosting the region's maximum, which biased memory downward.
                let predicted = p.zoneMagnitude ?? alleyaCompletenessMagnitude
                let error = observed.map { $0 - predicted } ?? 0
                let o = (observed ?? 0) >= alleyaLargeMagnitude ? 1.0 : 0
                let miss = abs(p.largeProbability[2] - o) > 0.5
                MemoryStage.store(MemoryEpisode(
                    bin: set.bin,
                    windowStart: cutoff,
                    windowEnd: cutoff.addingTimeInterval(forecastDays * 86_400),
                    features: MemoryStage.features(perception.bins[set.bin], historyDays: perception.historyDays),
                    predictedLargeProbability: p.largeProbability[2],
                    predictedMagnitude: predicted,
                    observedMagnitude: observed,
                    observedCount: counts[set.bin] ?? 0,
                    magnitudeError: error,
                    wasMiss: miss,
                    priority: 1 + 2 * abs(error) + (miss ? 1 : 0)), state: &state)
            }
            MemoryStage.refreshCells(state: &state)
        }

        // Coordination broadcasts the results to relationships, probability and perception.
        if coordinationEnabled {
            for i in state.relationships.indices {
                let link = state.relationships[i]
                guard link.status != .retired, let helped = migrationHelped[link.target] else { continue }
                // Credit only links that pushed the migration signal (same rule as migrationSignal):
                // strength × source anomaly > 0. Scaling the magnitude keeps the sign intact.
                let sourceZ = min(max(perception.bins[link.source].anomaly, -3), 3) / 3
                guard link.strength * sourceZ > 0 else { continue }
                let factor = helped ? 1 + lr * 0.5 : 1 - lr * 0.5
                state.relationships[i].strength = min(max(link.strength * factor, -1), 1)
            }

            let predictedTotal = probabilities.reduce(0) { $0 + $1.expectedCount }
            let observedTotal = Double(state.hypothesisSets.reduce(0) { $0 + (counts[$1.bin] ?? 0) })
            state.rateScale = min(max(state.rateScale * exp(lr * log((observedTotal + 1) / (predictedTotal + 1))), 0.2), 5)

            let activeBins = state.hypothesisSets.map(\.bin)
            let unusual = activeBins.filter { perception.bins[$0].unusual }
            if !unusual.isEmpty {
                let rate = { (bins: [Int]) in
                    Double(bins.filter { (largest[$0] ?? 0) >= alleyaLargeMagnitude }.count) / Double(max(bins.count, 1))
                }
                // If flagged bins really were more dangerous, become more sensitive; otherwise less.
                state.anomalyThreshold += rate(unusual) > rate(activeBins) ? -lr * 0.1 : lr * 0.1
                state.anomalyThreshold = min(max(state.anomalyThreshold, 0.6), 0.95)
            }
        }

        state.parameters.explorationRate = max(state.parameters.minimumExplorationRate,
                                               state.parameters.explorationRate * state.parameters.explorationDecay)
    }

    // MARK: Export

    /// Writes the automaton's current state plus its input events to a JSON file and returns its URL.
    func exportFile(events: [Earthquake], historyStart: Date, cutoff: Date) throws -> URL {
        let export = AlleyaExport(
            exportedAt: .now,
            gridSide: AlleyaGrid.side,
            historyStart: historyStart,
            cutoff: cutoff,
            stages: AlleyaStage.allCases.map {
                .init(stage: $0.title, firstRow: $0.rows.lowerBound, rowCount: $0.rows.count,
                      firstCell: $0.cellRange.lowerBound, cellCount: $0.cellCount)
            },
            inputEvents: events,
            state: state)

        let encoder = Self.encoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(export)

        let day = cutoff.formatted(.iso8601.year().month().day())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Alleya-automaton-\(day).json")
        try data.write(to: url, options: .atomic)
        return url
    }

    // MARK: Persistence

    static func memoryBytes(_ state: AlleyaState) -> Int {
        MemoryLayout<CellState>.stride * AlleyaGrid.cellCount
            + state.relationships.count * MemoryLayout<Relationship>.stride
            + state.memory.count * (MemoryLayout<MemoryEpisode>.stride + 5 * 8)
            + state.hypothesisSets.count * (MemoryLayout<HypothesisSet>.stride + 12 * 8)
    }

    private static func defaultStoreURL() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Alleya/AlleyaState.json")
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return encoder
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(
            positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return decoder
    }

    private func save() {
        guard let storeURL else { return }
        try? FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        if let data = try? Self.encoder().encode(state) {
            try? data.write(to: storeURL, options: .atomic)
        }
    }
}
