//
//  AlleyaCore.swift
//  CA Earthquake Predictor
//
//  Core building blocks of Alleya ML: the 100 × 100 cellular grid, its eight
//  functional stages, the adaptive transition rule, forecast geography and the
//  random/statistical helpers used by the simulation and probability stages.
//

import Foundation

// MARK: - Stages

/// The eight functional groups of the 100 × 100 grid, laid out as horizontal bands of rows.
/// Row counts × 100 columns give the 10,000-cell allocation from the architecture spec.
nonisolated enum AlleyaStage: Int, CaseIterable, Codable, Sendable, Identifiable {
    case perception, relationship, memory, hypothesis, simulation, probability, validation, coordination

    var id: Int { rawValue }

    var rows: Range<Int> {
        switch self {
        case .perception: 0..<10       // 1,000 cells
        case .relationship: 10..<30    // 2,000 cells
        case .memory: 30..<45          // 1,500 cells
        case .hypothesis: 45..<60      // 1,500 cells
        case .simulation: 60..<70      // 1,000 cells
        case .probability: 70..<80     // 1,000 cells
        case .validation: 80..<90      // 1,000 cells
        case .coordination: 90..<100   // 1,000 cells
        }
    }

    var cellRange: Range<Int> { rows.lowerBound * AlleyaGrid.side ..< rows.upperBound * AlleyaGrid.side }
    var cellCount: Int { cellRange.count }

    var title: String {
        switch self {
        case .perception: "Data Perception"
        case .relationship: "Relationship Discovery"
        case .memory: "Historical Memory"
        case .hypothesis: "Hypothesis Generation"
        case .simulation: "Predictive Simulation"
        case .probability: "Probability & Uncertainty"
        case .validation: "Validation & Adaptive Learning"
        case .coordination: "Coordination & Control"
        }
    }
}

// MARK: - Cells and grid

/// Internal state of one automaton cell. Values are graded (not binary) so a cell can hold
/// numbers, relationship strengths, probabilities and uncertainty.
nonisolated struct CellState: Codable, Sendable {
    /// Graded activation in 0...1.
    var activation: Double = 0
    /// Stage-specific numeric content (rate, strength, error, magnitude, probability ...).
    var value: Double = 0
    /// 0 = certain, 1 = no knowledge.
    var uncertainty: Double = 1
    /// Evidence / connection strength.
    var strength: Double = 0
    /// Running accuracy of this cell's past contributions; scales how strongly it reacts to input.
    var accuracy: Double = 0.5
    var updates: Int = 0
}

nonisolated struct AlleyaGrid: Codable, Sendable {
    static let side = 100
    static let cellCount = side * side

    var cells = [CellState](repeating: CellState(), count: cellCount)

    subscript(stage: AlleyaStage, local: Int) -> CellState {
        get { cells[stage.cellRange.lowerBound + local] }
        set { cells[stage.cellRange.lowerBound + local] = newValue }
    }

    /// Adaptive transition rule. The new activation is a sigmoid of the incoming signal, the cell's
    /// previous activation (persistence) and its peers' activation (communication). The input weight
    /// grows with the cell's measured accuracy, so cells that have contributed useful information
    /// respond more strongly — this is how validation reshapes the automaton's transitions.
    mutating func transition(_ stage: AlleyaStage, _ local: Int, input: Double, peerActivation: Double = 0.5) {
        var cell = self[stage, local]
        let inputWeight = 2.0 * (0.5 + cell.accuracy)
        let drive = inputWeight * input + 1.2 * (cell.activation - 0.5) + 1.0 * (peerActivation - 0.5)
        cell.activation = 1 / (1 + exp(-drive))
        cell.updates += 1
        self[stage, local] = cell
    }

    /// Blends a new accuracy observation into a cell using the learning rate.
    mutating func reinforce(_ stage: AlleyaStage, _ local: Int, score: Double, learningRate: Double) {
        var cell = self[stage, local]
        cell.accuracy += learningRate * (min(max(score, 0), 1) - cell.accuracy)
        self[stage, local] = cell
    }
}

// MARK: - Learning parameters

nonisolated struct LearningParameters: Codable, Sendable {
    var learningRate = 0.12
    var discountFactor = 0.90
    var explorationRate = 0.20
    var minimumExplorationRate = 0.10
    var explorationDecay = 0.97
}

// MARK: - Forecast geography

/// North America is divided into 3° × 3° cells; each perception, probability, validation and
/// coordination cell owns one of these 1,000 geographic bins.
nonisolated enum ForecastRegion {
    static let minLatitude = 5.0, maxLatitude = 80.0
    static let minLongitude = -170.0, maxLongitude = -50.0
    static let binDegrees = 3.0
    static let latitudeBins = 25, longitudeBins = 40
    static let binCount = latitudeBins * longitudeBins   // 1,000

    static func bin(latitude: Double, longitude: Double) -> Int? {
        guard latitude >= minLatitude, latitude < maxLatitude,
              longitude >= minLongitude, longitude < maxLongitude else { return nil }
        let row = Int((latitude - minLatitude) / binDegrees)
        let column = Int((longitude - minLongitude) / binDegrees)
        return row * longitudeBins + column
    }

    static func center(of bin: Int) -> (latitude: Double, longitude: Double) {
        let row = bin / longitudeBins, column = bin % longitudeBins
        return (minLatitude + (Double(row) + 0.5) * binDegrees,
                minLongitude + (Double(column) + 0.5) * binDegrees)
    }

    /// The 8 geographic neighbours of a bin.
    static func neighbors(of bin: Int) -> [Int] {
        let row = bin / longitudeBins, column = bin % longitudeBins
        var result: [Int] = []
        for dr in -1...1 {
            for dc in -1...1 where !(dr == 0 && dc == 0) {
                let r = row + dr, c = column + dc
                if r >= 0, r < latitudeBins, c >= 0, c < longitudeBins {
                    result.append(r * longitudeBins + c)
                }
            }
        }
        return result
    }

    /// Great-circle distance in kilometres.
    static func distanceKm(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let r = 6371.0, toRad = Double.pi / 180
        let dLat = (lat2 - lat1) * toRad, dLon = (lon2 - lon1) * toRad
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1 * toRad) * cos(lat2 * toRad) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * asin(min(1, sqrt(a)))
    }
}

// MARK: - Random numbers and distributions

/// Deterministic SplitMix64 generator so runs are reproducible.
nonisolated struct SeededGenerator: RandomNumberGenerator, Codable, Sendable {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func uniform() -> Double {
        Double(next() >> 11) / Double(1 << 53)
    }
}

nonisolated enum Distributions {
    static func normal(using rng: inout SeededGenerator) -> Double {
        let u1 = max(rng.uniform(), 1e-12), u2 = rng.uniform()
        return sqrt(-2 * log(u1)) * cos(2 * .pi * u2)
    }

    /// Marsaglia–Tsang gamma sampler (shape k, rate β).
    static func gamma(shape: Double, rate: Double, using rng: inout SeededGenerator) -> Double {
        if shape < 1 {
            let u = max(rng.uniform(), 1e-12)
            return gamma(shape: shape + 1, rate: rate, using: &rng) * pow(u, 1 / shape)
        }
        let d = shape - 1.0 / 3.0, c = 1 / sqrt(9 * d)
        while true {
            var x = 0.0, v = 0.0
            repeat {
                x = normal(using: &rng)
                v = 1 + c * x
            } while v <= 0
            v = v * v * v
            let u = rng.uniform()
            if u < 1 - 0.0331 * x * x * x * x || log(max(u, 1e-300)) < 0.5 * x * x + d * (1 - v + log(v)) {
                return d * v / rate
            }
        }
    }

    static func poisson(mean: Double, using rng: inout SeededGenerator) -> Int {
        guard mean > 0 else { return 0 }
        if mean > 30 {
            return max(0, Int((mean + sqrt(mean) * normal(using: &rng)).rounded()))
        }
        let limit = exp(-mean)
        var k = 0, p = 1.0
        repeat {
            k += 1
            p *= rng.uniform()
        } while p > limit
        return k - 1
    }

    static func poissonLogLikelihood(count: Int, mean: Double) -> Double {
        let m = max(mean, 1e-9)
        return Double(count) * log(m) - m - lgamma(Double(count) + 1)
    }

    /// Linear-interpolated quantile of an already sorted sample.
    static func quantile(_ sorted: [Double], _ p: Double) -> Double {
        guard !sorted.isEmpty else { return .nan }
        let position = p * Double(sorted.count - 1)
        let lower = Int(position), upper = min(lower + 1, sorted.count - 1)
        let fraction = position - Double(lower)
        return sorted[lower] * (1 - fraction) + sorted[upper] * fraction
    }

    /// One-sided 95% Student-t quantile (Cornish–Fisher expansion around z = 1.645).
    static func studentT95(degreesOfFreedom nu: Double) -> Double {
        let z = 1.6448536
        let n = max(nu, 1)
        return z + (z * z * z + z) / (4 * n) + (5 * pow(z, 5) + 16 * z * z * z + 3 * z) / (96 * n * n)
    }

    /// Sample-based continuous ranked probability score: E|X − y| − ½ E|X − X'|.
    static func crps(samples sorted: [Double], observed y: Double) -> Double {
        let n = Double(sorted.count)
        guard n > 0 else { return .nan }
        var term1 = 0.0, term2 = 0.0
        for (i, x) in sorted.enumerated() {
            term1 += abs(x - y)
            // For sorted samples Σ_i Σ_j |x_i − x_j| = 2 Σ_i (2i − n + 1) x_i
            term2 += (2 * Double(i) - n + 1) * x
        }
        return term1 / n - term2 / (n * n)
    }
}
