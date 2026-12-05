//
//  AlleyaStages.swift
//  CA Earthquake Predictor
//
//  The eight functional stages of Alleya ML. Each stage reads the outputs of earlier
//  stages, writes its results into its band of the 100 × 100 grid, and (for learning
//  stages) receives feedback from validation through the coordination stage.
//

import Foundation

/// Completeness magnitude of the USGS query (M2.5+, half a rounding step below).
nonisolated let alleyaCompletenessMagnitude = 2.45
/// Threshold for a "large" event in probability statements and calibration.
nonisolated let alleyaLargeMagnitude = 3.5
/// Forecast horizons, in days, reported by the simulation stage.
nonisolated let alleyaHorizons: [Double] = [7, 14, 30]

// MARK: - 1. Data perception (1,000 cells, one per 3° bin)

nonisolated struct BinObservation: Sendable {
    var totalCount = 0
    var recentCount = 0          // last 30 days
    var previousCount = 0        // 30–60 days ago
    var largestRecent: Double?
    var magnitudes: [Double] = []
    var largeRecentEvents: [(magnitude: Double, ageDays: Double)] = []
    var daysSinceLast: Double?
    var weightedLatitude = 0.0, weightedLongitude = 0.0, locationWeight = 0.0
    /// Cumulative Benioff strain (Σ √energy, in √J) released in the last 30 days — the
    /// "current stress" indicator built from prior quake locations and sizes.
    var recentStrain = 0.0
    var anomaly = 0.0            // Poisson z-score: last 30 days vs long-term expectation
    var previousAnomaly = 0.0    // same for 30–60 days ago
    var unusual = false
    var isolated = false         // unusual while every neighbour is calm

    /// Expected count in a 30-day window, estimated only from activity *older* than `excludingDays`
    /// so a swarm in the window being tested does not inflate (and damp) its own baseline. A weak
    /// prior of 0.5 events per 30 days keeps short histories from producing extreme z-scores.
    func baselineMonthly(historyDays: Double, excludingDays: Double = 30) -> Double {
        let olderCount: Int
        switch excludingDays {
        case ..<30: olderCount = totalCount
        case ..<60: olderCount = totalCount - recentCount
        default: olderCount = totalCount - recentCount - previousCount
        }
        let olderDays = max(historyDays - excludingDays, 0)
        return (Double(olderCount) + 0.5) / (olderDays + 30) * 30
    }

    /// Energy- and recency-weighted epicentre, falling back to the bin centre.
    var epicenter: (latitude: Double, longitude: Double)? {
        locationWeight > 0 ? (weightedLatitude / locationWeight, weightedLongitude / locationWeight) : nil
    }
}

nonisolated struct PerceptionReport: Sendable {
    var bins = [BinObservation](repeating: BinObservation(), count: ForecastRegion.binCount)
    var historyDays = 1.0
    var accepted = 0
    var missingMagnitude = 0
    var duplicates = 0
    var outOfRegion = 0
    var rejectedFuture = 0
    var unusualDepth = 0
    var unusualBins = 0
    var isolatedBins = 0
}

nonisolated enum PerceptionStage {
    static func perceive(events: [Earthquake], historyStart: Date, cutoff: Date,
                         state: inout AlleyaState) -> PerceptionReport {
        var report = PerceptionReport()
        report.historyDays = max(1, cutoff.timeIntervalSince(historyStart) / 86_400)
        var seen = Set<String>()

        for event in events {
            // Leakage guard: perception may only see what was known before the cutoff.
            guard event.time < cutoff else { report.rejectedFuture += 1; continue }
            guard event.time >= historyStart else { continue }
            guard seen.insert(event.id).inserted else { report.duplicates += 1; continue }
            guard let bin = ForecastRegion.bin(latitude: event.latitude, longitude: event.longitude) else {
                report.outOfRegion += 1
                continue
            }
            report.accepted += 1
            if event.depthKm < -10 || event.depthKm > 800 { report.unusualDepth += 1 }

            let age = cutoff.timeIntervalSince(event.time) / 86_400
            var obs = report.bins[bin]
            obs.totalCount += 1
            if age < 30 { obs.recentCount += 1 } else if age < 60 { obs.previousCount += 1 }
            obs.daysSinceLast = min(obs.daysSinceLast ?? .infinity, age)

            // Magnitude 0 means USGS sent no magnitude; keep the event but not its size.
            if event.magnitude >= alleyaCompletenessMagnitude {
                obs.magnitudes.append(event.magnitude)
                if age < 30 {
                    obs.largestRecent = max(obs.largestRecent ?? 0, event.magnitude)
                    // Gutenberg–Richter energy log10 E = 1.5 M + 4.8, so √E = 10^(0.75 M + 2.4).
                    obs.recentStrain += pow(10, 0.75 * event.magnitude + 2.4)
                }
                if event.magnitude >= 4, age < 120 {
                    obs.largeRecentEvents.append((event.magnitude, age))
                }
                let weight = pow(10, 0.5 * (event.magnitude - 2.5)) * exp(-age / 180)
                obs.weightedLatitude += weight * event.latitude
                obs.weightedLongitude += weight * event.longitude
                obs.locationWeight += weight
            } else {
                report.missingMagnitude += 1
            }
            report.bins[bin] = obs
        }

        for b in 0..<ForecastRegion.binCount {
            let obs = report.bins[b]
            // Each window is compared with the activity that preceded it, never with itself.
            let expectedRecent = obs.baselineMonthly(historyDays: report.historyDays, excludingDays: 30)
            let expectedPrevious = obs.baselineMonthly(historyDays: report.historyDays, excludingDays: 60)
            report.bins[b].anomaly = (Double(obs.recentCount) - expectedRecent) / sqrt(expectedRecent + 0.5)
            report.bins[b].previousAnomaly = (Double(obs.previousCount) - expectedPrevious) / sqrt(expectedPrevious + 0.5)
        }

        // Cellular rule: a perception cell activates from its own anomaly and its neighbours'.
        for b in 0..<ForecastRegion.binCount {
            let neighbors = ForecastRegion.neighbors(of: b)
            let meanNeighborZ = neighbors.map { report.bins[$0].anomaly }.reduce(0, +) / Double(max(neighbors.count, 1))
            let peer = 1 / (1 + exp(-meanNeighborZ))
            let obs = report.bins[b]
            state.grid.transition(.perception, b, input: min(max(obs.anomaly, -4), 4) / 2, peerActivation: peer)
            state.grid[.perception, b].value = log1p(Double(obs.recentCount))
            state.grid[.perception, b].uncertainty = 1 / sqrt(1 + Double(obs.totalCount))
            state.grid[.perception, b].strength = obs.totalCount > 0 ? 1 : 0

            let activation = state.grid[.perception, b].activation
            if activation > state.anomalyThreshold, obs.recentCount >= 3 {
                report.bins[b].unusual = true
                report.unusualBins += 1
                if peer < 0.55 {
                    report.bins[b].isolated = true
                    report.isolatedBins += 1
                }
            }
        }
        return report
    }
}

// MARK: - 2. Relationship discovery (2,000 cells: a local and a distant link per bin)

nonisolated enum RelationshipStatus: String, Codable, Sendable {
    /// Observed co-movement, not yet tested out of sample.
    case candidate
    /// Has predicted the target's activity out of sample. Still statistical — not proven causal.
    case predictive
    case retired
}

nonisolated struct Relationship: Codable, Sendable {
    var source: Int
    var target: Int
    var isDistant: Bool
    /// Signed EMA of lagged anomaly co-movement (source 30–60 d ago → target last 30 d).
    var strength = 0.0
    var support = 0
    var hits = 0
    var status = RelationshipStatus.candidate

    var hitRate: Double { support == 0 ? 0.5 : Double(hits) / Double(support) }
}

nonisolated enum RelationshipStage {
    static func initialRelationships(rng: inout SeededGenerator) -> [Relationship] {
        var result: [Relationship] = []
        result.reserveCapacity(2 * ForecastRegion.binCount)
        for b in 0..<ForecastRegion.binCount {
            result.append(Relationship(source: b, target: randomNeighbor(of: b, rng: &rng), isDistant: false))
            result.append(Relationship(source: b, target: randomDistant(from: b, rng: &rng), isDistant: true))
        }
        return result
    }

    static func randomNeighbor(of bin: Int, rng: inout SeededGenerator) -> Int {
        let neighbors = ForecastRegion.neighbors(of: bin)
        return neighbors[Int(rng.uniform() * Double(neighbors.count)) % neighbors.count]
    }

    static func randomDistant(from bin: Int, rng: inout SeededGenerator) -> Int {
        while true {
            let candidate = Int(rng.uniform() * Double(ForecastRegion.binCount)) % ForecastRegion.binCount
            let dr = abs(candidate / ForecastRegion.longitudeBins - bin / ForecastRegion.longitudeBins)
            let dc = abs(candidate % ForecastRegion.longitudeBins - bin % ForecastRegion.longitudeBins)
            if dr > 2 || dc > 2 { return candidate }
        }
    }

    /// Tests each link out of sample, then updates its strength; unreliable links are retired
    /// and replaced by a newly explored link. Returns the number of retired links.
    @discardableResult
    static func learn(perception: PerceptionReport, state: inout AlleyaState) -> Int {
        let lr = state.parameters.learningRate
        var retired = 0
        for i in state.relationships.indices {
            var r = state.relationships[i]
            let source = perception.bins[r.source], target = perception.bins[r.target]
            guard source.totalCount > 0, target.totalCount > 0 else {
                state.grid.transition(.relationship, i, input: 0)
                continue
            }
            let zs = min(max(source.previousAnomaly, -3), 3) / 3
            let zt = min(max(target.anomaly, -3), 3) / 3

            // Out-of-sample test before learning from this cycle.
            if abs(r.strength) > 0.1, abs(zs) > 0.33 {
                r.support += 1
                if abs(zt) > 0.1, (r.strength * zs > 0) == (zt > 0) { r.hits += 1 }
                state.grid.reinforce(.relationship, i, score: r.hitRate, learningRate: lr)
            }
            r.strength += lr * (zs * zt - r.strength)

            if r.support >= 4 {
                if r.hitRate >= 0.6 { r.status = .predictive } else if r.hitRate < 0.4 { r.status = .retired }
            }
            if r.support >= 6, abs(r.strength) < 0.03 { r.status = .retired }

            if r.status == .retired {
                retired += 1
                let newTarget = r.isDistant
                    ? randomDistant(from: r.source, rng: &state.rng)
                    : randomNeighbor(of: r.source, rng: &state.rng)
                r = Relationship(source: r.source, target: newTarget, isDistant: r.isDistant)
            }
            state.relationships[i] = r
            state.grid.transition(.relationship, i, input: r.strength * zs * 3)
            state.grid[.relationship, i].value = r.strength
            state.grid[.relationship, i].strength = abs(r.strength)
        }
        return retired
    }

    /// Activity expected to propagate into `bin` along learned links (dimensionless, ≥ 0).
    static func migrationSignal(into bin: Int, incoming: [Int: [Int]], perception: PerceptionReport,
                                relationships: [Relationship]) -> Double {
        var signal = 0.0
        for index in incoming[bin] ?? [] {
            let r = relationships[index]
            guard r.status != .retired else { continue }
            let zs = min(max(perception.bins[r.source].anomaly, -3), 3) / 3
            // Links along the same mapped fault or trench carry stress transfer more readily.
            let structural = TectonicPrior.shareStructure(r.source, r.target) ? 1.5 : 1
            signal += max(0, r.strength * zs) * (r.status == .predictive ? 1 : 0.5) * structural
        }
        return signal
    }
}

// MARK: - 3. Historical memory (1,500 cells, one episode each)

nonisolated struct MemoryEpisode: Codable, Sendable {
    var bin: Int
    var windowStart: Date
    var windowEnd: Date
    var features: [Double]
    var predictedLargeProbability: Double
    var predictedMagnitude: Double
    var observedMagnitude: Double?
    var observedCount: Int
    /// Observed − predicted magnitude (0 when nothing happened).
    var magnitudeError: Double
    var wasMiss: Bool
    var priority: Double
}

nonisolated struct MemoryRecall: Sendable {
    /// Weighted mean (observed − predicted) magnitude over matched episodes that had an event.
    var bias = 0.0
    var largeEventRate = 0.0
    var matches = 0
    /// Magnitude errors of matched episodes, used for per-area Student-t interval widening.
    var residuals: [Double] = []
}

nonisolated enum MemoryStage {
    static let capacity = 1_500

    static func features(_ obs: BinObservation, historyDays: Double) -> [Double] {
        [
            log1p(Double(obs.recentCount)),
            log1p(Double(obs.totalCount) * 30 / historyDays),
            (obs.largestRecent ?? alleyaCompletenessMagnitude) - alleyaCompletenessMagnitude,
            min(max(obs.anomaly, -5), 5) / 5,
            min(obs.daysSinceLast ?? 365, 365) / 365
        ]
    }

    /// k-nearest similar past conditions. Only episodes whose outcome was known by `cutoff`
    /// are eligible, so memory never leaks future outcomes into a prediction.
    static func recall(features: [Double], cutoff: Date, memory: [MemoryEpisode], k: Int = 8) -> MemoryRecall {
        let eligible = memory.filter { $0.windowEnd <= cutoff }
        guard !eligible.isEmpty else { return MemoryRecall() }

        // Standardize each feature by its spread across eligible memories so no single feature
        // (e.g. log counts) dominates the similarity.
        var scale = [Double](repeating: 1, count: features.count)
        if eligible.count >= 2 {
            for j in features.indices {
                let values = eligible.map { $0.features[j] }
                let mean = values.reduce(0, +) / Double(values.count)
                let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count - 1)
                scale[j] = max(sqrt(variance), 1e-3)
            }
        }

        var scored: [(distance: Double, episode: MemoryEpisode)] = []
        for episode in eligible {
            var d = 0.0
            for j in features.indices {
                let z = (features[j] - episode.features[j]) / scale[j]
                d += z * z
            }
            scored.append((sqrt(d), episode))
        }
        scored.sort { $0.distance < $1.distance }

        var recall = MemoryRecall()
        var totalWeight = 0.0, biasWeight = 0.0
        for (distance, episode) in scored.prefix(k) {
            let w = 1 / (0.05 + distance)
            totalWeight += w
            recall.largeEventRate += w * ((episode.observedMagnitude ?? 0) >= alleyaLargeMagnitude ? 1 : 0)
            recall.matches += 1
            // Magnitude bias only from episodes where something actually happened.
            if episode.observedMagnitude != nil {
                biasWeight += w
                recall.bias += w * episode.magnitudeError
                recall.residuals.append(episode.magnitudeError)
            }
        }
        recall.bias = biasWeight > 0 ? recall.bias / biasWeight : 0
        recall.largeEventRate /= totalWeight
        return recall
    }

    /// Stores an experience. Failures get higher priority so they are kept longer.
    static func store(_ episode: MemoryEpisode, state: inout AlleyaState) {
        if let i = state.memory.firstIndex(where: { $0.bin == episode.bin && $0.windowStart == episode.windowStart }) {
            state.memory[i] = episode
        } else if state.memory.count < capacity {
            state.memory.append(episode)
        } else if let weakest = state.memory.indices.min(by: { state.memory[$0].priority < state.memory[$1].priority }) {
            state.memory[weakest] = episode
        }
    }

    /// Ages priorities and mirrors memory slots onto the grid.
    static func refreshCells(state: inout AlleyaState) {
        for i in state.memory.indices {
            state.memory[i].priority *= 0.97
            let episode = state.memory[i]
            state.grid.transition(.memory, i, input: episode.priority - 1)
            state.grid[.memory, i].value = episode.magnitudeError
            state.grid[.memory, i].strength = episode.priority
        }
    }
}

// MARK: - 4. Hypothesis generation (1,500 cells: 375 bins × 4 competing explanations)

nonisolated enum Mechanism: Int, CaseIterable, Codable, Sendable {
    /// Long-term Gutenberg–Richter background rate.
    case background
    /// Omori–Utsu aftershock decay after recent M4+ events (Reasenberg–Jones generic parameters).
    case clustering
    /// Activity propagating along relationships learned between regions.
    case migration
    /// A recent rate deficit followed by renewed activity (seismic-gap idea).
    case quiescence

    var title: String {
        switch self {
        case .background: "Background rate"
        case .clustering: "Aftershock clustering"
        case .migration: "Stress migration"
        case .quiescence: "Quiescence / gap"
        }
    }
}

nonisolated struct HypothesisSet: Codable, Sendable {
    var bin: Int
    /// Posterior plausibility of each explanation for this bin.
    var weights: [Double]
    /// Daily M2.5+ rate implied by each explanation in the current cycle.
    var rates: [Double] = [0, 0, 0, 0]
    /// Cumulative log-likelihood advantage over the background explanation.
    var evidence: [Double] = [0, 0, 0, 0]
    /// Background-rate posterior Gamma(shape, rate) and b-value posterior Gamma(shape, rate).
    var rateShape = 1.0, rateRate = 1.0
    var bShape = 10.0, bRate = 10.0 / log(10.0)
    /// Physics-layer multiplier on the background rate (geodesy × renewal × pore fluids).
    /// Optional so states saved before the physics layer still load.
    var loading: Double?
    /// Physics-layer magnitude ceiling from segmentation and coupling.
    var ceiling: Double?

    var extras: [Double] { rates.map { $0 - rates[0] } }
}

nonisolated enum HypothesisStage {
    static let slotCount = 375

    static func prior(state: AlleyaState, enabled: Bool) -> [Double] {
        guard enabled else { return [1, 0, 0, 0] }
        let q = state.mechanismQ
        let maxQ = q.max() ?? 0
        let e = q.map { exp($0 - maxQ) }
        let total = e.reduce(0, +)
        return e.map { max(0.02, $0 / total) }
    }

    /// Generates/refreshes competing explanations for every active bin. With a physics field the
    /// background is loaded by geodesy, renewal and fluids, clustering uses the multi-generation ETAS
    /// cascade, and migration is scaled by Coulomb and aseismic-transient stress transfer.
    static func generate(activeBins: [Int], perception: PerceptionReport, state: inout AlleyaState,
                         relationshipsEnabled: Bool, hypothesesEnabled: Bool, physics: PhysicsField? = nil) {
        var existing: [Int: HypothesisSet] = [:]
        for set in state.hypothesisSets { existing[set.bin] = set }

        var incoming: [Int: [Int]] = [:]
        for (i, r) in state.relationships.enumerated() { incoming[r.target, default: []].append(i) }

        let priorWeights = prior(state: state, enabled: hypothesesEnabled)
        var sets: [HypothesisSet] = []
        for bin in activeBins {
            var set = existing[bin] ?? HypothesisSet(bin: bin, weights: priorWeights)
            if !hypothesesEnabled { set.weights = [1, 0, 0, 0] }
            let obs = perception.bins[bin]

            let tectonics = TectonicPrior.contexts[bin]

            // Background: Gamma(α₀, 365 d) prior updated with the bin's history. Bins on mapped
            // faults, subduction zones or volcanic fields get up to 5× the prior rate of bins far
            // from any structure (α₀ from 0.25 to 1.25).
            set.rateShape = 0.5 * (0.5 + 2 * tectonics.proximity) + Double(obs.totalCount)
            set.rateRate = (365 + perception.historyDays) / state.rateScale
            let field = physics?.bins[bin]
            set.loading = field?.backgroundLoading
            set.ceiling = field?.magnitudeCeiling
            let background = set.rateShape / set.rateRate * (set.loading ?? 1)

            // b-value: exponential magnitude likelihood with a Gamma prior centred on the setting's
            // typical b-value (1.0 tectonic, 1.3 volcanic).
            let excess = obs.magnitudes.reduce(0) { $0 + ($1 - alleyaCompletenessMagnitude) }
            set.bShape = 10 + Double(obs.magnitudes.count)
            set.bRate = 10 / (tectonics.priorBValue * log(10.0)) + excess

            var aftershocks = 0.0
            if let field {
                // Multi-generation ETAS cascade (completeness- and swarm-corrected) from every parent.
                aftershocks = field.etasWindowCount
            } else {
                // Clustering: Reasenberg–Jones expected count over the next 30 days.
                let a = -1.67, b = 0.91, p = 1.08, c = 0.05
                for event in obs.largeRecentEvents {
                    let productivity = pow(10, a + b * (event.magnitude - alleyaCompletenessMagnitude))
                    let t1 = event.ageDays + c, t2 = event.ageDays + 30 + c
                    aftershocks += productivity * (pow(t2, 1 - p) - pow(t1, 1 - p)) / (1 - p)
                }
            }
            let clustering = state.rateScale * aftershocks / 30

            // Physical stress transfer (ΔCFS and slow slip) can raise or, in a stress shadow, lower the rate.
            let stressTransfer = background * ((field?.stressTransferFactor ?? 1) - 1)
            let migration = stressTransfer + (relationshipsEnabled
                ? background * min(3, 2 * RelationshipStage.migrationSignal(
                    into: bin, incoming: incoming, perception: perception, relationships: state.relationships))
                : 0)

            let expectedRecent = obs.baselineMonthly(historyDays: perception.historyDays, excludingDays: 30)
            let deficit = expectedRecent >= 3 && Double(obs.recentCount) <= expectedRecent - 2 * sqrt(expectedRecent)
            let quiescence = deficit ? 0.5 * background : 0

            set.rates = [background, background + clustering, background + migration, background + quiescence]
            sets.append(set)
        }
        state.hypothesisSets = sets
        refreshCells(state: &state)
    }

    static func refreshCells(state: inout AlleyaState) {
        for (slot, set) in state.hypothesisSets.enumerated() {
            for m in 0..<4 {
                let cell = slot * 4 + m
                // A competing explanation is "generated" (driven) only when it differs from background.
                let generated = m == 0 || set.extras[m] > 0
                state.grid.transition(.hypothesis, cell, input: generated ? (set.weights[m] - 0.25) * 4 : -2)
                state.grid[.hypothesis, cell].value = set.weights[m]
                state.grid[.hypothesis, cell].strength = set.evidence[m]
            }
        }
    }

    /// Bayesian evidence update of each bin's explanations plus a Q-learning update of how useful
    /// each explanation type has been overall.
    static func learn(observedCounts: [Int: Int], state: inout AlleyaState) {
        let lr = state.parameters.learningRate, gamma = state.parameters.discountFactor
        var rewardSum = [Double](repeating: 0, count: 4), rewardCount = [Double](repeating: 0, count: 4)

        for slot in state.hypothesisSets.indices {
            var set = state.hypothesisSets[slot]
            let n = observedCounts[set.bin] ?? 0
            let logL = set.rates.map { Distributions.poissonLogLikelihood(count: n, mean: $0 * 30) }
            let maxL = logL.max() ?? 0
            var posterior = zip(set.weights, logL).map { $0 * exp($1 - maxL) }
            let total = posterior.reduce(0, +)
            if total > 0 { posterior = posterior.map { $0 / total } }

            for m in 0..<4 {
                // Keep a floor so alternative explanations are never eliminated prematurely.
                set.weights[m] = max(0.02, (1 - lr) * set.weights[m] + lr * posterior[m])
                set.evidence[m] += logL[m] - logL[0]
                if m > 0, set.extras[m] > 0 {
                    rewardSum[m] += min(max(logL[m] - logL[0], -2), 2)
                    rewardCount[m] += 1
                }
                state.grid.reinforce(.hypothesis, slot * 4 + m, score: posterior[m], learningRate: lr)
            }
            let sum = set.weights.reduce(0, +)
            set.weights = set.weights.map { $0 / sum }
            state.hypothesisSets[slot] = set
        }

        let maxQ = state.mechanismQ.max() ?? 0
        for m in 0..<4 {
            let reward = rewardCount[m] > 0 ? rewardSum[m] / rewardCount[m] : 0
            state.mechanismQ[m] += lr * (reward + gamma * maxQ - state.mechanismQ[m])
        }
    }
}

// MARK: - 5. Predictive simulation (1,000 cells, one trajectory each per batch)

nonisolated struct SimulationResult: Sendable {
    var trajectories = 0
    var slotCount: Int
    var hostCounts: [Int]
    var hostMagnitudes: [[Double]]
    /// Largest simulated magnitude in each slot, for every trajectory that produced an event there.
    var slotMagnitudes: [[Double]]
    var regionMax: [Double] = []
    var expectedCountSum: [Double]
    var expectedCountSquareSum: [Double]
    /// Row-major [slot][horizon] sum of P(M4.5+) over trajectories.
    var largeProbabilitySum: [Double]
    /// Row-major [trajectory][slot] flag: did the slot produce an M4.5+ event?
    var largeIndicator: [Bool] = []
    var mechanismUse = [Int](repeating: 0, count: 4)
    var constraintViolations = 0

    init(slotCount: Int) {
        self.slotCount = slotCount
        hostCounts = Array(repeating: 0, count: slotCount)
        hostMagnitudes = Array(repeating: [], count: slotCount)
        slotMagnitudes = Array(repeating: [], count: slotCount)
        expectedCountSum = Array(repeating: 0, count: slotCount)
        expectedCountSquareSum = Array(repeating: 0, count: slotCount)
        largeProbabilitySum = Array(repeating: 0, count: slotCount * alleyaHorizons.count)
    }
}

nonisolated enum SimulationStage {
    static let trajectoriesPerBatch = 1_000

    /// Runs one batch of stochastic 30-day trajectories. Each trajectory samples, per bin, one
    /// competing explanation (ε-greedy), a rate and a b-value from their posteriors, an event count
    /// and the largest magnitude, then checks physical constraints.
    static func simulate(into result: inout SimulationResult, state: inout AlleyaState,
                         stochastic: Bool, sampleParameters: Bool) {
        let sets = state.hypothesisSets
        let epsilon = state.parameters.explorationRate
        let batch = stochastic ? trajectoriesPerBatch : 1
        let ln10 = log(10.0)

        for _ in 0..<batch {
            var bestSlot = -1, bestMagnitude = -Double.infinity
            var flags = [Bool](repeating: false, count: sets.count)

            for (slot, set) in sets.enumerated() {
                let background = (sampleParameters
                    ? Distributions.gamma(shape: set.rateShape, rate: set.rateRate, using: &state.rng)
                    : set.rateShape / set.rateRate) * (set.loading ?? 1)
                var bValue = (sampleParameters
                    ? Distributions.gamma(shape: set.bShape, rate: set.bRate, using: &state.rng)
                    : set.bShape / set.bRate) / ln10
                if bValue < 0.5 || bValue > 2 {
                    result.constraintViolations += 1
                    bValue = min(max(bValue, 0.5), 2)
                }

                let rate: Double
                if stochastic {
                    let mechanism = pickMechanism(weights: set.weights, epsilon: epsilon, rng: &state.rng)
                    result.mechanismUse[mechanism] += 1
                    // A stress shadow gives a negative extra; a rate can never drop below zero.
                    rate = max(0, background + set.extras[mechanism])
                } else {
                    rate = max(0, background + zip(set.weights, set.extras).reduce(0) { $0 + $1.0 * $1.1 })
                }

                let mean = rate * 30
                result.expectedCountSum[slot] += mean
                result.expectedCountSquareSum[slot] += mean * mean

                let largeFraction = pow(10, -bValue * (alleyaLargeMagnitude - alleyaCompletenessMagnitude))
                for (h, days) in alleyaHorizons.enumerated() {
                    result.largeProbabilitySum[slot * alleyaHorizons.count + h] += 1 - exp(-rate * days * largeFraction)
                }

                var magnitude: Double
                if stochastic {
                    // Largest of N Gutenberg–Richter magnitudes via inverse CDF of the maximum,
                    // with an integer event count N drawn from the Poisson distribution.
                    let count = Distributions.poisson(mean: mean, using: &state.rng)
                    guard count >= 1 else { continue }
                    let u = state.rng.uniform()
                    magnitude = alleyaCompletenessMagnitude
                        - log10(max(1 - pow(u, 1 / Double(count)), 1e-12)) / bValue
                } else {
                    // Deterministic projection: the median of the 30-day maximum under a Poisson
                    // process, P(max < m) = exp(−mean · 10^(−b(m − Mc))). When P(no event) =
                    // exp(−mean) ≥ ½ the median outcome is "no event", so none is recorded.
                    guard mean > log(2.0) else { continue }
                    magnitude = alleyaCompletenessMagnitude + log10(mean / log(2.0)) / bValue
                }
                // Physical ceiling from the tectonic setting (megathrust, crustal fault or interior),
                // tightened by fault segmentation and coupling when the physics layer supplies one.
                let ceiling = min(TectonicPrior.contexts[set.bin].maxMagnitude, set.ceiling ?? .infinity)
                if !magnitude.isFinite || magnitude > ceiling {
                    result.constraintViolations += 1
                    magnitude = ceiling
                }
                flags[slot] = magnitude >= alleyaLargeMagnitude
                result.slotMagnitudes[slot].append(magnitude)
                if magnitude > bestMagnitude {
                    bestMagnitude = magnitude
                    bestSlot = slot
                }
            }

            if bestSlot >= 0 {
                result.hostCounts[bestSlot] += 1
                result.hostMagnitudes[bestSlot].append(bestMagnitude)
            }
            let regionMax = bestSlot >= 0 ? bestMagnitude : alleyaCompletenessMagnitude
            // Trajectory t always maps to simulation cell t % 1,000, so a second close-call batch
            // updates the same cells in order and validation can credit them consistently.
            let cell = Self.cell(forTrajectory: result.trajectories)
            result.regionMax.append(regionMax)
            result.largeIndicator.append(contentsOf: flags)
            result.trajectories += 1

            state.grid.transition(.simulation, cell, input: (regionMax - alleyaLargeMagnitude) / 1.5)
            state.grid[.simulation, cell].value = regionMax
        }
    }

    /// Simulation cell that represents trajectory `index` (batches wrap around the 1,000 cells).
    static func cell(forTrajectory index: Int) -> Int {
        index % AlleyaStage.simulation.cellCount
    }

    private static func pickMechanism(weights: [Double], epsilon: Double, rng: inout SeededGenerator) -> Int {
        if rng.uniform() < epsilon { return Int(rng.uniform() * 4) % 4 }
        var u = rng.uniform() * weights.reduce(0, +)
        for (m, w) in weights.enumerated() {
            u -= w
            if u <= 0 { return m }
        }
        return 0
    }
}

// MARK: - 6. Probability and uncertainty (1,000 cells, one per bin)

nonisolated struct SlotProbability: Sendable {
    var bin: Int
    var hostProbability: Double
    var magnitudeMedian: Double?
    var magnitudeLow: Double?
    var magnitudeHigh: Double?
    /// Largest magnitude expected in this bin over 30 days (median and 90% interval),
    /// regardless of whether it is the largest in the region.
    var zoneMagnitude: Double?
    var zoneMagnitudeLow: Double?
    var zoneMagnitudeHigh: Double?
    /// P(at least one M4.5+) at 7, 14 and 30 days.
    var largeProbability: [Double]
    var expectedCount: Double
    /// Var(λT): uncertainty from limited knowledge of the rate and the explanation.
    var epistemicVariance: Double
    /// E[λT]: irreducible Poisson randomness.
    var aleatoricVariance: Double

    var epistemicShare: Double {
        let total = epistemicVariance + aleatoricVariance
        return total > 0 ? epistemicVariance / total : 0
    }
}

nonisolated enum ProbabilityStage {
    static func estimate(simulation: SimulationResult, recalls: [MemoryRecall], state: inout AlleyaState,
                         bayesian: Bool) -> [SlotProbability] {
        let n = Double(max(simulation.trajectories, 1))

        // Student-t predictive widening from validated magnitude errors (small-sample honest):
        // t₀.₉₅(k−1) · s · √(1 + 1/k). Fewer residuals → larger t → wider interval.
        func studentTWidening<C: Collection>(_ residuals: C) -> Double where C.Element == Double {
            guard bayesian, residuals.count >= 3 else { return 0 }
            let k = Double(residuals.count)
            let mean = residuals.reduce(0, +) / k
            let variance = residuals.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / (k - 1)
            return Distributions.studentT95(degreesOfFreedom: k - 1) * sqrt(variance) * sqrt(1 + 1 / k)
        }
        let regionResiduals = state.magnitudeResiduals.suffix(50)
        let regionWidening = studentTWidening(regionResiduals)
        // Systematic offset of past region-level forecasts (observed − forecast), shrunk toward 0
        // when there are few validated cycles. Only past, closed windows contribute.
        let regionBias = bayesian && !regionResiduals.isEmpty
            ? regionResiduals.reduce(0, +) / (Double(regionResiduals.count) + 5)
            : 0

        var output: [SlotProbability] = []
        for (slot, set) in state.hypothesisSets.enumerated() {
            let meanCount = simulation.expectedCountSum[slot] / n
            let epistemic = max(0, simulation.expectedCountSquareSum[slot] / n - meanCount * meanCount)
            let h = alleyaHorizons.count
            var large = simulation.largeProbabilitySum[slot * h ..< (slot + 1) * h].map { $0 / n }

            let recall = slot < recalls.count ? recalls[slot] : MemoryRecall()
            if recall.matches >= 3, large[2] > 0 {
                let blended = 0.8 * large[2] + 0.2 * recall.largeEventRate
                large = large.map { min(1, $0 * blended / large[2]) }
            }

            var probability = SlotProbability(
                bin: set.bin,
                hostProbability: Double(simulation.hostCounts[slot]) / n,
                largeProbability: large,
                expectedCount: meanCount,
                epistemicVariance: epistemic,
                aleatoricVariance: meanCount)

            let bias = recall.residuals.count >= 3 ? 0.5 * recall.bias : 0
            // Prefer errors from similar past situations in comparable areas; fall back to region-wide.
            let widening = recall.residuals.count >= 3 ? studentTWidening(recall.residuals) : regionWidening
            // Memory bias is measured against the area's own magnitude, so it corrects the zone
            // estimate only; the host estimate is debiased and widened with region-level residuals.
            if let host = interval(simulation.hostMagnitudes[slot], bias: regionBias, widening: regionWidening) {
                probability.magnitudeMedian = host.median
                probability.magnitudeLow = host.low
                probability.magnitudeHigh = host.high
            }
            if let zone = interval(simulation.slotMagnitudes[slot], bias: bias, widening: widening) {
                probability.zoneMagnitude = zone.median
                probability.zoneMagnitudeLow = zone.low
                probability.zoneMagnitudeHigh = zone.high
            }
            output.append(probability)

            state.grid.transition(.probability, set.bin, input: (large[2] - 0.5) * 4)
            state.grid[.probability, set.bin].value = large[2]
            state.grid[.probability, set.bin].uncertainty = probability.epistemicShare
            state.binEpistemic[set.bin] = probability.epistemicShare
        }
        return output
    }

    /// Median and 90% interval of simulated magnitudes, shifted by the memory bias and widened
    /// by the Student-t term from past validation errors.
    private static func interval(_ magnitudes: [Double], bias: Double,
                                 widening: Double) -> (median: Double, low: Double, high: Double)? {
        guard !magnitudes.isEmpty else { return nil }
        let samples = magnitudes.sorted()
        let median = Distributions.quantile(samples, 0.5) + bias
        let low = Distributions.quantile(samples, 0.05), high = Distributions.quantile(samples, 0.95)
        return (median,
                median - sqrt(pow(median - low, 2) + widening * widening),
                median + sqrt(pow(high - median, 2) + widening * widening))
    }

    /// 2 × 2 joint distribution (both, first only, second only, neither) of M4.5+ in two slots.
    static func joint(simulation: SimulationResult, slotA: Int, slotB: Int) -> [Double] {
        var counts = [0.0, 0, 0, 0]
        for t in 0..<simulation.trajectories {
            let a = simulation.largeIndicator[t * simulation.slotCount + slotA]
            let b = simulation.largeIndicator[t * simulation.slotCount + slotB]
            counts[a ? (b ? 0 : 1) : (b ? 2 : 3)] += 1
        }
        let n = Double(max(simulation.trajectories, 1))
        return counts.map { $0 / n }
    }
}

// MARK: - 7. Validation and adaptive learning (1,000 cells, one per bin)

nonisolated struct CycleRecord: Codable, Sendable {
    var windowStart: Date
    var observedLargest: Double?
    var forecastMagnitude: Double
    var magnitudeError: Double?
    var distanceKm: Double?
    var hostHit: Bool
    var hostNLL: Double
    var jointNLL: Double
    var crps: Double?
    var brier: Double
    var intervalCovered: Bool
    var intervalWidth: Double
    /// Reliability diagram buckets of P(M4.5+ in 30 d): predicted sum, observed sum, count.
    var calibrationPredicted: [Double]
    var calibrationObserved: [Double]
    var calibrationCount: [Double]
}

nonisolated enum ValidationStage {
    /// Scores a forecast against what actually happened in its window.
    static func score(_ forecast: AlleyaForecast, outcomeEvents: [Earthquake]) -> CycleRecord {
        var largestByBin: [Int: Double] = [:]
        var largest: Earthquake?
        for event in outcomeEvents where event.magnitude >= alleyaCompletenessMagnitude {
            guard let bin = ForecastRegion.bin(latitude: event.latitude, longitude: event.longitude) else { continue }
            largestByBin[bin] = max(largestByBin[bin] ?? 0, event.magnitude)
            if event.magnitude > (largest?.magnitude ?? 0) { largest = event }
        }

        let actualBin = largest.flatMap { ForecastRegion.bin(latitude: $0.latitude, longitude: $0.longitude) }
        let hostP = actualBin.flatMap { forecast.hostProbabilities[$0] } ?? 0

        var jointNLL = 0.0
        if forecast.topBins.count == 2, forecast.jointLarge.count == 4 {
            let a = (largestByBin[forecast.topBins[0]] ?? 0) >= alleyaLargeMagnitude
            let b = (largestByBin[forecast.topBins[1]] ?? 0) >= alleyaLargeMagnitude
            jointNLL = -log(max(forecast.jointLarge[a ? (b ? 0 : 1) : (b ? 2 : 3)], 1e-3))
        }

        var brier = 0.0
        var predicted = [Double](repeating: 0, count: 5), observed = predicted, count = predicted
        for (bin, p) in forecast.binLargeProbabilities {
            let o = (largestByBin[bin] ?? 0) >= alleyaLargeMagnitude ? 1.0 : 0
            brier += (p - o) * (p - o)
            let bucket = min(Int(p * 5), 4)
            predicted[bucket] += p
            observed[bucket] += o
            count[bucket] += 1
        }
        brier /= Double(max(forecast.binLargeProbabilities.count, 1))

        let observedMagnitude = largest?.magnitude
        return CycleRecord(
            windowStart: forecast.windowStart,
            observedLargest: observedMagnitude,
            forecastMagnitude: forecast.magnitude,
            magnitudeError: observedMagnitude.map { $0 - forecast.magnitude },
            distanceKm: largest.map {
                ForecastRegion.distanceKm(forecast.latitude, forecast.longitude, $0.latitude, $0.longitude)
            },
            hostHit: actualBin == forecast.bin,
            hostNLL: largest == nil ? 0 : -log(max(hostP, 1e-3)),
            jointNLL: jointNLL,
            crps: observedMagnitude.map { Distributions.crps(samples: forecast.regionSamples, observed: $0) },
            brier: brier,
            intervalCovered: observedMagnitude.map { $0 >= forecast.regionLow && $0 <= forecast.regionHigh } ?? false,
            intervalWidth: forecast.regionHigh - forecast.regionLow,
            calibrationPredicted: predicted,
            calibrationObserved: observed,
            calibrationCount: count)
    }

    static func observedCounts(_ events: [Earthquake]) -> (counts: [Int: Int], largest: [Int: Double]) {
        var counts: [Int: Int] = [:], largest: [Int: Double] = [:]
        for event in events {
            guard let bin = ForecastRegion.bin(latitude: event.latitude, longitude: event.longitude) else { continue }
            counts[bin, default: 0] += 1
            largest[bin] = max(largest[bin] ?? 0, event.magnitude)
        }
        return (counts, largest)
    }
}

// MARK: - 8. Coordination and computational control (1,000 cells, one per bin)

nonisolated enum CoordinationStage {
    /// Allocates the hypothesis/simulation budget to the bins that most need attention:
    /// active, uncertain, recently mispredicted, anomalous or hosting recent large events.
    static func allocate(perception: PerceptionReport, state: inout AlleyaState, enabled: Bool,
                         physics: PhysicsField? = nil) -> [Int] {
        var priorities: [(bin: Int, priority: Double)] = []
        for b in 0..<ForecastRegion.binCount {
            let obs = perception.bins[b]
            guard obs.totalCount > 0 else {
                state.grid.transition(.coordination, b, input: -2)
                continue
            }
            let priority = enabled
                ? log1p(Double(obs.totalCount)) * (0.5 + state.binEpistemic[b])
                    + 2 * state.binError[b]
                    + 0.3 * abs(obs.anomaly)
                    + (obs.largeRecentEvents.isEmpty ? 0 : 1)
                    + TectonicPrior.contexts[b].proximity
                    // Physics: expected triggering and any strong stress / fluid perturbation.
                    + (physics.map {
                        log1p($0.bins[b].etasWindowCount)
                            + 0.5 * abs(log($0.bins[b].stressTransferFactor * $0.bins[b].fluidFactor))
                    } ?? 0)
                : Double(obs.totalCount)
            priorities.append((b, priority))
            state.grid.transition(.coordination, b, input: priority / 3 - 1)
            state.grid[.coordination, b].value = priority
        }
        return priorities.sorted { $0.priority > $1.priority }.prefix(HypothesisStage.slotCount).map(\.bin)
    }

    /// Requests another simulation batch when the two leading locations are too close to call.
    static func needsMoreSimulation(_ probabilities: [SlotProbability]) -> Bool {
        let top = probabilities.map(\.hostProbability).sorted(by: >)
        return top.count >= 2 && top[0] - top[1] < 0.05
    }
}
