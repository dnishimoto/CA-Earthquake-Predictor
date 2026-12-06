//
//  AlleyaPhysics.swift
//  CA Earthquake Predictor
//
//  Physics layer of Alleya ML. Seven physically based modules turn the USGS catalog plus a small
//  built-in North American fault / fluid database into per-bin rate modifiers that the hypothesis,
//  simulation and coordination stages use:
//
//   1. Multi-generation ETAS with anisotropic, strike-aligned spatial kernels. Later generations
//      cascade across the 1,000-bin lattice as a cellular rule (each bin passes offspring to itself
//      and its neighbours through a precomputed kernel).
//   2. Coulomb failure stress change ΔCFS = Δτ + μ′Δσn from recent M5+ ruptures (2-D dislocation
//      pair), converted to a seismicity-rate change with Dieterich (1994) rate-and-state friction.
//   3. Geodetic strain rate and interseismic coupling (arctan locked-fault profile) → tectonic
//      stressing rate and a background-rate loading factor.
//   4. Transient aseismic slip: slow-slip events and tremor zones as stress sources, plus a catalog
//      swarm proxy on subduction / volcanic structures.
//   5. Pore-fluid pressure diffusion from injection, geothermal and magmatic sources (effective
//      normal-stress reduction; Segall & Lu 2015 rate response).
//   6. Fault geometry (dip, seismogenic depth), segmentation, multi-segment connectivity and BPT
//      renewal from the elapsed time since the last major rupture.
//   7. Time-varying completeness Mc(t) after large mainshocks (Helmstetter et al. 2006) and
//      foreshock / swarm probability gains.
//
//  The built-in values are rounded, approximate literature values intended as defaults only. Live
//  GNSS / InSAR strain, tremor catalogs, injection logs, focal mechanisms or authoritative fault
//  databases can be supplied through `PhysicsInputs`; without them each module falls back to its
//  neutral value (factor 1), so the layer never invents a signal it has no data for.
//

import Foundation
import CoreLocation

// MARK: - Constants

nonisolated enum PhysicsConstants {
    /// Crustal shear modulus (30 GPa) in MPa.
    static let shearModulusMPa = 30_000.0
    static let poissonRatio = 0.25
    /// Effective friction μ′ = μ(1 − B) in ΔCFS = Δτ + μ′Δσn.
    static let effectiveFriction = 0.4
    /// Rate-and-state constitutive parameter Aσ (Dieterich 1994), MPa.
    static let aSigmaMPa = 0.04
    /// Floor on the tectonic stressing rate (stable continental interior), MPa/yr.
    static let minimumStressingRate = 1e-4
    static let maximumAftershockDurationYears = 100.0
    /// The 2-D dislocation solution is singular at the rupture tips, so ΔCFS is clipped to ±1 MPa.
    static let coulombClipMPa = 1.0
    static let daysPerYear = 365.25
    /// Mainshocks at least this large degrade catalog completeness (coda masking).
    static let maskingMagnitude = 5.0
    /// Smallest catalog earthquake treated as a ΔCFS source.
    static let coulombSourceMagnitude = 5.0
    /// Strain rate of a stable interior with no mapped structure nearby, 1/yr.
    static let backgroundStrainRate = 1e-9
    /// Typical bin-averaged plate-boundary strain rate used as the geodetic reference, 1/yr.
    static let referenceStrainRate = 3e-8

    static func decimalYear(_ date: Date) -> Double {
        1970 + date.timeIntervalSince1970 / (365.2425 * 86_400)
    }
}

// MARK: - Fault geometry, segmentation and renewal data

nonisolated enum FaultMechanism: String, Codable, Sendable {
    case rightLateral, leftLateral, thrust, normal

    var title: String {
        switch self {
        case .rightLateral: "right-lateral strike-slip"
        case .leftLateral: "left-lateral strike-slip"
        case .thrust: "thrust / megathrust"
        case .normal: "normal"
        }
    }
}

nonisolated struct FaultSegment: Sendable {
    var name: String
    /// Segment centre; a bin belongs to the nearest segment of its nearest structure.
    var latitude: Double
    var longitude: Double
    var lengthKm: Double
    /// Long-term slip (or plate-convergence) rate.
    var slipRateMmPerYear: Double
    /// Interseismic coupling: 0 = freely creeping, 1 = fully locked.
    var coupling: Double
    var characteristicMagnitude: Double
    var meanRecurrenceYears: Double?
    /// Decimal year of the last major rupture (historical or paleoseismic).
    var lastRuptureYear: Double?
}

nonisolated struct FaultModel: Sendable {
    /// Matches `TectonicLine.id` in GlobalTectonicFeatures.
    var structureID: String
    var mechanism: FaultMechanism
    var dipDegrees: Double
    var seismogenicDepthKm: Double
    /// Brownian-passage-time aperiodicity α.
    var aperiodicity = 0.5
    var segments: [FaultSegment]
}

nonisolated enum FaultDatabase {
    /// Rounded, approximate values from public syntheses (UCERF3, USGS NSHM, paleoseismic and
    /// historical catalogs). Replace via `PhysicsInputs.faultModels` with an authoritative source.
    static let northAmerica: [FaultModel] = [
        FaultModel(structureID: "fault-san-andreas", mechanism: .rightLateral, dipDegrees: 90,
                   seismogenicDepthKm: 15, segments: [
            FaultSegment(name: "San Andreas – Coachella / San Bernardino", latitude: 33.9, longitude: -116.6,
                         lengthKm: 200, slipRateMmPerYear: 20, coupling: 0.9, characteristicMagnitude: 7.7,
                         meanRecurrenceYears: 180, lastRuptureYear: 1690),
            FaultSegment(name: "San Andreas – Mojave / Carrizo (1857)", latitude: 34.9, longitude: -118.9,
                         lengthKm: 350, slipRateMmPerYear: 34, coupling: 0.95, characteristicMagnitude: 7.9,
                         meanRecurrenceYears: 150, lastRuptureYear: 1857.02),
            FaultSegment(name: "San Andreas – Parkfield", latitude: 35.9, longitude: -120.43,
                         lengthKm: 30, slipRateMmPerYear: 34, coupling: 0.5, characteristicMagnitude: 6.0,
                         meanRecurrenceYears: 22, lastRuptureYear: 2004.74),
            FaultSegment(name: "San Andreas – central creeping section", latitude: 36.5, longitude: -121.0,
                         lengthKm: 150, slipRateMmPerYear: 34, coupling: 0.05, characteristicMagnitude: 5.5),
            FaultSegment(name: "San Andreas – northern (1906)", latitude: 38.4, longitude: -123.0,
                         lengthKm: 470, slipRateMmPerYear: 24, coupling: 0.9, characteristicMagnitude: 7.9,
                         meanRecurrenceYears: 230, lastRuptureYear: 1906.30)
        ]),
        FaultModel(structureID: "fault-queen-charlotte-fairweather", mechanism: .rightLateral, dipDegrees: 85,
                   seismogenicDepthKm: 15, segments: [
            FaultSegment(name: "Queen Charlotte (1949)", latitude: 53.6, longitude: -133.0,
                         lengthKm: 500, slipRateMmPerYear: 50, coupling: 0.8, characteristicMagnitude: 8.1,
                         meanRecurrenceYears: 150, lastRuptureYear: 1949.64),
            FaultSegment(name: "Fairweather (1958)", latitude: 58.3, longitude: -136.8,
                         lengthKm: 300, slipRateMmPerYear: 45, coupling: 0.85, characteristicMagnitude: 7.8,
                         meanRecurrenceYears: 110, lastRuptureYear: 1958.52)
        ]),
        FaultModel(structureID: "fault-denali", mechanism: .rightLateral, dipDegrees: 90,
                   seismogenicDepthKm: 15, segments: [
            FaultSegment(name: "Denali – central (2002)", latitude: 63.4, longitude: -146.0,
                         lengthKm: 340, slipRateMmPerYear: 10, coupling: 0.85, characteristicMagnitude: 7.9,
                         meanRecurrenceYears: 400, lastRuptureYear: 2002.84),
            FaultSegment(name: "Denali – eastern", latitude: 61.5, longitude: -141.0,
                         lengthKm: 300, slipRateMmPerYear: 5, coupling: 0.8, characteristicMagnitude: 7.6)
        ]),
        FaultModel(structureID: "fault-motagua-polochic", mechanism: .leftLateral, dipDegrees: 90,
                   seismogenicDepthKm: 15, segments: [
            FaultSegment(name: "Motagua (1976)", latitude: 15.1, longitude: -89.3,
                         lengthKm: 230, slipRateMmPerYear: 18, coupling: 0.7, characteristicMagnitude: 7.5,
                         meanRecurrenceYears: 200, lastRuptureYear: 1976.09),
            FaultSegment(name: "Polochic (1816)", latitude: 15.4, longitude: -91.0,
                         lengthKm: 200, slipRateMmPerYear: 5, coupling: 0.6, characteristicMagnitude: 7.5,
                         meanRecurrenceYears: 200, lastRuptureYear: 1816.3)
        ]),
        FaultModel(structureID: "subduction-cascadia", mechanism: .thrust, dipDegrees: 12,
                   seismogenicDepthKm: 25, segments: [
            FaultSegment(name: "Cascadia – northern / central (1700)", latitude: 46.5, longitude: -124.9,
                         lengthKm: 600, slipRateMmPerYear: 35, coupling: 0.7, characteristicMagnitude: 9.0,
                         meanRecurrenceYears: 500, lastRuptureYear: 1700.07),
            FaultSegment(name: "Cascadia – southern (1700)", latitude: 41.5, longitude: -124.6,
                         lengthKm: 400, slipRateMmPerYear: 30, coupling: 0.6, characteristicMagnitude: 8.5,
                         meanRecurrenceYears: 240, lastRuptureYear: 1700.07)
        ]),
        FaultModel(structureID: "subduction-alaska-aleutian", mechanism: .thrust, dipDegrees: 15,
                   seismogenicDepthKm: 40, segments: [
            FaultSegment(name: "Prince William Sound (1964)", latitude: 60.8, longitude: -147.5,
                         lengthKm: 400, slipRateMmPerYear: 50, coupling: 0.9, characteristicMagnitude: 9.2,
                         meanRecurrenceYears: 600, lastRuptureYear: 1964.24),
            FaultSegment(name: "Kodiak (1964)", latitude: 57.5, longitude: -152.5,
                         lengthKm: 400, slipRateMmPerYear: 55, coupling: 0.8, characteristicMagnitude: 8.5,
                         meanRecurrenceYears: 500, lastRuptureYear: 1964.24),
            FaultSegment(name: "Semidi (1938, 2021 Chignik)", latitude: 55.8, longitude: -156.8,
                         lengthKm: 250, slipRateMmPerYear: 60, coupling: 0.8, characteristicMagnitude: 8.2,
                         meanRecurrenceYears: 80, lastRuptureYear: 2021.57),
            FaultSegment(name: "Shumagin gap (2020 Simeonof)", latitude: 54.7, longitude: -160.0,
                         lengthKm: 200, slipRateMmPerYear: 62, coupling: 0.3, characteristicMagnitude: 7.8,
                         lastRuptureYear: 2020.55),
            FaultSegment(name: "Unimak (1946)", latitude: 53.5, longitude: -164.5,
                         lengthKm: 250, slipRateMmPerYear: 65, coupling: 0.5, characteristicMagnitude: 8.6,
                         lastRuptureYear: 1946.25)
        ]),
        FaultModel(structureID: "subduction-middle-america", mechanism: .thrust, dipDegrees: 20,
                   seismogenicDepthKm: 40, segments: [
            FaultSegment(name: "Michoacán (1985)", latitude: 18.1, longitude: -102.5,
                         lengthKm: 170, slipRateMmPerYear: 55, coupling: 0.6, characteristicMagnitude: 8.0,
                         meanRecurrenceYears: 80, lastRuptureYear: 1985.72),
            FaultSegment(name: "Guerrero gap", latitude: 17.2, longitude: -100.8,
                         lengthKm: 200, slipRateMmPerYear: 55, coupling: 0.5, characteristicMagnitude: 8.0,
                         meanRecurrenceYears: 100, lastRuptureYear: 1911.95),
            FaultSegment(name: "Oaxaca (2020)", latitude: 15.9, longitude: -96.1,
                         lengthKm: 100, slipRateMmPerYear: 60, coupling: 0.6, characteristicMagnitude: 7.4,
                         meanRecurrenceYears: 50, lastRuptureYear: 2020.48),
            FaultSegment(name: "Chiapas – Tehuantepec", latitude: 14.8, longitude: -94.0,
                         lengthKm: 200, slipRateMmPerYear: 70, coupling: 0.4, characteristicMagnitude: 8.0)
        ]),
        FaultModel(structureID: "subduction-lesser-antilles", mechanism: .thrust, dipDegrees: 20,
                   seismogenicDepthKm: 40, segments: [
            FaultSegment(name: "Guadeloupe – Antigua (1843)", latitude: 16.5, longitude: -61.0,
                         lengthKm: 300, slipRateMmPerYear: 20, coupling: 0.2, characteristicMagnitude: 8.0,
                         meanRecurrenceYears: 500, lastRuptureYear: 1843.10)
        ])
    ]
}

// MARK: - Fluid, transient-slip and geodetic inputs

nonisolated enum FluidKind: String, Sendable {
    case wastewater, geothermal, magmatic, reservoir

    var title: String {
        switch self {
        case .wastewater: "wastewater injection"
        case .geothermal: "geothermal operations"
        case .magmatic: "magmatic / hydrothermal system"
        case .reservoir: "reservoir impoundment"
        }
    }
}

nonisolated struct FluidSource: Sendable {
    var name: String
    var latitude: Double
    var longitude: Double
    var kind: FluidKind
    /// Decimal years when pressurisation started and (optionally) stopped.
    var startYear: Double
    var endYear: Double?
    /// Overpressure at the source radius, MPa.
    var overpressureMPa: Double
    /// Hydraulic diffusivity, m²/s.
    var diffusivity: Double
    var sourceRadiusKm = 5.0
}

nonisolated enum FluidDatabase {
    /// Approximate, illustrative defaults. Supply site-specific injection / pressure logs through
    /// `PhysicsInputs.fluidSources` for real use.
    static let northAmerica: [FluidSource] = [
        FluidSource(name: "Central Oklahoma disposal", latitude: 35.8, longitude: -97.4, kind: .wastewater,
                    startYear: 2009, overpressureMPa: 1.0, diffusivity: 1.0),
        FluidSource(name: "Delaware Basin disposal", latitude: 31.6, longitude: -103.9, kind: .wastewater,
                    startYear: 2014, overpressureMPa: 1.0, diffusivity: 1.0),
        FluidSource(name: "Raton Basin disposal", latitude: 37.2, longitude: -104.9, kind: .wastewater,
                    startYear: 2001, overpressureMPa: 0.5, diffusivity: 0.5),
        FluidSource(name: "Paradox Valley brine injection", latitude: 38.3, longitude: -108.9, kind: .wastewater,
                    startYear: 1996, endYear: 2019, overpressureMPa: 1.0, diffusivity: 0.3),
        FluidSource(name: "The Geysers", latitude: 38.8, longitude: -122.8, kind: .geothermal,
                    startYear: 2003, overpressureMPa: 0.5, diffusivity: 0.5),
        FluidSource(name: "Salton Sea geothermal field", latitude: 33.17, longitude: -115.6, kind: .geothermal,
                    startYear: 1982, overpressureMPa: 0.5, diffusivity: 0.5),
        FluidSource(name: "Coso geothermal field", latitude: 36.03, longitude: -117.8, kind: .geothermal,
                    startYear: 1987, overpressureMPa: 0.3, diffusivity: 0.5),
        FluidSource(name: "Long Valley Caldera", latitude: 37.7, longitude: -118.9, kind: .magmatic,
                    startYear: 1980, overpressureMPa: 0.3, diffusivity: 0.3),
        FluidSource(name: "Yellowstone", latitude: 44.6, longitude: -110.5, kind: .magmatic,
                    startYear: 1985, overpressureMPa: 0.3, diffusivity: 0.3)
    ]
}

/// A geodetically observed (or modelled) slow-slip event treated as an aseismic stress source.
nonisolated struct SlowSlipEvent: Sendable {
    var name: String
    var latitude: Double
    var longitude: Double
    var start: Date
    var durationDays: Double
    /// Geodetic moment magnitude of the slow slip.
    var momentMagnitude: Double
}

/// A zone of episodic tremor and slip. When the last episode is known, an upcoming episode expected
/// inside the forecast window is added as a (probability-weighted) slow-slip source.
nonisolated struct EpisodicTremorZone: Sendable {
    var name: String
    var latitude: Double
    var longitude: Double
    var recurrenceDays: Double
    var durationDays: Double
    var typicalMagnitude: Double
    var lastEpisodeStart: Date?
}

/// A GNSS / InSAR strain-rate estimate that overrides the modelled value for its bin.
nonisolated struct GeodeticStrainRate: Sendable {
    var latitude: Double
    var longitude: Double
    /// Maximum shear strain rate, 1/yr.
    var strainRatePerYear: Double
    var coupling: Double?
}

/// Event-specific fault orientation (e.g. from a moment tensor) for ΔCFS sources.
nonisolated struct FocalMechanism: Sendable {
    /// Geographic strike, degrees clockwise from north.
    var strikeDegrees: Double
    var dipDegrees: Double
    var mechanism: FaultMechanism
}

nonisolated struct PhysicsInputs: Sendable {
    var faultModels = FaultDatabase.northAmerica
    var fluidSources = FluidDatabase.northAmerica
    var tremorZones: [EpisodicTremorZone] = [
        EpisodicTremorZone(name: "Northern Cascadia ETS", latitude: 48.0, longitude: -123.5,
                           recurrenceDays: 430, durationDays: 20, typicalMagnitude: 6.6),
        EpisodicTremorZone(name: "Guerrero slow-slip zone", latitude: 17.5, longitude: -100.0,
                           recurrenceDays: 1_460, durationDays: 180, typicalMagnitude: 7.5)
    ]
    var slowSlipEvents: [SlowSlipEvent] = []
    var strainRates: [GeodeticStrainRate] = []
    /// Keyed by `Earthquake.id`.
    var focalMechanisms: [String: FocalMechanism] = [:]
    var etas = ETASModel()

    static let northAmericaDefaults = PhysicsInputs()

    /// Mechanism, dip and seismogenic depth of a mapped structure (database, else by kind).
    func geometry(for line: TectonicLine) -> (mechanism: FaultMechanism?, dip: Double, depth: Double) {
        if let model = faultModels.first(where: { $0.structureID == line.id }) {
            return (model.mechanism, model.dipDegrees, model.seismogenicDepthKm)
        }
        return line.kind == .subductionZone ? (.thrust, 15, 40) : (nil, 90, 15)
    }

    /// Nearest database segment of a structure and the distance to its centre.
    func segment(of structureID: String, latitude: Double,
                 longitude: Double) -> (model: FaultModel, segment: FaultSegment, distanceKm: Double)? {
        guard let model = faultModels.first(where: { $0.structureID == structureID }) else { return nil }
        let ranked = model.segments.map {
            ($0, ForecastRegion.distanceKm(latitude, longitude, $0.latitude, $0.longitude))
        }
        guard let best = ranked.min(by: { $0.1 < $1.1 }), best.1 <= best.0.lengthKm / 2 + 250 else { return nil }
        return (model, best.0, best.1)
    }
}

// MARK: - Geometry helpers

nonisolated struct StructureFix: Sendable {
    var line: TectonicLine
    var distanceKm: Double
    /// Local strike of the nearest polyline segment, radians counter-clockwise from east.
    var strike: Double
}

nonisolated enum PhysicsGeometry {
    static let kmPerDegreeLatitude = 110.57
    static let samplesPerSide = 5
    static let lines = GlobalTectonicFeatures.faultLines + GlobalTectonicFeatures.subductionZones

    /// Local east / north offset (km) of a point from an origin, handling the antimeridian.
    static func offsetKm(from lat0: Double, _ lon0: Double, to lat: Double, _ lon: Double) -> (east: Double, north: Double) {
        var dLon = lon - lon0
        if dLon > 180 { dLon -= 360 } else if dLon < -180 { dLon += 360 }
        let midLatitude = (lat + lat0) / 2 * .pi / 180
        return (dLon * 111.32 * cos(midLatitude), (lat - lat0) * kmPerDegreeLatitude)
    }

    static func point(from lat0: Double, _ lon0: Double, east: Double, north: Double) -> (latitude: Double, longitude: Double) {
        (lat0 + north / kmPerDegreeLatitude, lon0 + east / (111.32 * max(cos(lat0 * .pi / 180), 0.05)))
    }

    /// Strike angle (radians counter-clockwise from east) from a geographic strike in degrees.
    static func mathAngle(geographicStrikeDegrees strike: Double) -> Double {
        (90 - strike) * .pi / 180
    }

    static func nearestStructure(latitude: Double, longitude: Double) -> StructureFix? {
        var best: StructureFix?
        for line in lines {
            let points = line.coordinates.map { offsetKm(from: latitude, longitude, to: $0.latitude, $0.longitude) }
            for (a, b) in zip(points, points.dropFirst()) {
                let dx = b.east - a.east, dy = b.north - a.north
                let lengthSquared = dx * dx + dy * dy
                let t = lengthSquared > 0 ? min(1, max(0, -(a.east * dx + a.north * dy) / lengthSquared)) : 0
                let distance = hypot(a.east + t * dx, a.north + t * dy)
                if distance < best?.distanceKm ?? .infinity {
                    best = StructureFix(line: line, distanceKm: distance, strike: atan2(dy, dx))
                }
            }
        }
        return best
    }

    /// Nearest structure of every bin centre, computed once.
    static let binStructures: [StructureFix?] = (0..<ForecastRegion.binCount).map { bin in
        let center = ForecastRegion.center(of: bin)
        return nearestStructure(latitude: center.latitude, longitude: center.longitude)
    }

    /// Strike of the bin's structure when the bin lies on it, used as the receiver-fault orientation.
    static func receiverStrike(of bin: Int) -> Double? {
        guard let fix = binStructures[bin], fix.distanceKm <= TectonicPrior.structureReachKm else { return nil }
        return fix.strike
    }

    /// 5 × 5 evenly spaced sample points inside every bin, computed once.
    static let samplePoints: [[(latitude: Double, longitude: Double)]] = (0..<ForecastRegion.binCount).map { bin in
        let row = bin / ForecastRegion.longitudeBins, column = bin % ForecastRegion.longitudeBins
        let n = Double(samplesPerSide), size = ForecastRegion.binDegrees
        var points: [(latitude: Double, longitude: Double)] = []
        for i in 0..<samplesPerSide {
            for j in 0..<samplesPerSide {
                points.append((ForecastRegion.minLatitude + (Double(row) + (Double(i) + 0.5) / n) * size,
                               ForecastRegion.minLongitude + (Double(column) + (Double(j) + 0.5) / n) * size))
            }
        }
        return points
    }

    /// Bins within `radius` rows / columns of `bin` (including itself).
    static func bins(around bin: Int, radius: Int) -> [Int] {
        let row = bin / ForecastRegion.longitudeBins, column = bin % ForecastRegion.longitudeBins
        var result: [Int] = []
        for r in max(0, row - radius)...min(ForecastRegion.latitudeBins - 1, row + radius) {
            for c in max(0, column - radius)...min(ForecastRegion.longitudeBins - 1, column + radius) {
                result.append(r * ForecastRegion.longitudeBins + c)
            }
        }
        return result
    }
}

// MARK: - Scaling relations

nonisolated enum SourceScaling {
    /// Subsurface rupture length (Wells & Coppersmith 1994, all slip types), km.
    static func ruptureLengthKm(magnitude: Double) -> Double {
        pow(10, -2.44 + 0.59 * magnitude)
    }

    /// Seismic moment (N·m) from moment magnitude.
    static func moment(magnitude: Double) -> Double {
        pow(10, 1.5 * magnitude + 9.1)
    }

    /// Magnitude of a rupture of the given length: Strasser et al. (2010) for subduction
    /// interfaces, Wells & Coppersmith (1994) surface rupture length otherwise.
    static func magnitude(lengthKm: Double, mechanism: FaultMechanism) -> Double {
        mechanism == .thrust ? 4.868 + 1.392 * log10(lengthKm) : 5.08 + 1.16 * log10(lengthKm)
    }
}

// MARK: - 1. Multi-generation ETAS with anisotropic kernels

nonisolated struct ETASModel: Sendable {
    /// Productivity K: direct M≥Mc offspring of an M = Mc parent per unit Omori integral.
    var productivity = 0.0073
    /// Productivity exponent (log10 units): offspring ∝ 10^(α(M − Mc)).
    var alpha = 0.9
    /// Omori–Utsu c (days) and p.
    var c = 0.01
    var p = 1.1
    var bValue = 1.0
    var maxMagnitude = 8.5
    /// Horizon over which a parent's offspring count toward the branching ratio, days.
    var horizonDays = 3_650.0
    var maxGenerations = 6
    /// Kernel shape: f(r) ∝ (1 + r²/d²)^−q.
    var kernelExponent = 1.5

    /// Mean magnitude above completeness of a Gutenberg–Richter event: 1 / (b ln 10).
    var meanExcessMagnitude: Double { 1 / (bValue * log(10.0)) }

    /// ∫ (t + c)^−p dt from t1 to t2 (days).
    func omoriIntegral(from t1: Double, to t2: Double) -> Double {
        (pow(max(t1, 0) + c, 1 - p) - pow(max(t2, 0) + c, 1 - p)) / (p - 1)
    }

    /// Expected direct M≥Mc offspring of one parent that fall inside the window [age, age + window].
    func directOffspring(magnitude: Double, ageDays: Double, windowDays: Double, scale: Double) -> Double {
        scale * productivity * pow(10, alpha * (magnitude - alleyaCompletenessMagnitude))
            * omoriIntegral(from: ageDays, to: ageDays + windowDays)
    }

    /// Branching ratio n: mean number of direct offspring per event (truncated Gutenberg–Richter).
    func branchingRatio(scale: Double) -> Double {
        let d = bValue - alpha
        let meanProductivity = bValue / d * (1 - pow(10, -d * (maxMagnitude - alleyaCompletenessMagnitude)))
        return scale * productivity * meanProductivity * omoriIntegral(from: 0, to: horizonDays)
    }

    /// Effective branching within a window: offspring of window events that also fall inside it,
    /// assuming parents occur on average halfway through. Capped below criticality.
    func windowBranching(scale: Double, windowDays: Double) -> Double {
        let inside = omoriIntegral(from: 0, to: windowDays / 2) / omoriIntegral(from: 0, to: horizonDays)
        return min(0.8, branchingRatio(scale: scale) * inside)
    }

    /// Fraction of a parent's offspring landing in each bin. The kernel is sampled at fixed
    /// equal-mass quantiles (8 radii × 16 angles) and stretched along the strike of the parent's
    /// structure with an aspect ratio that grows with rupture length (area-preserving).
    func kernelFractions(latitude: Double, longitude: Double, magnitude: Double, strike: Double?) -> [Int: Double] {
        let length = SourceScaling.ruptureLengthKm(magnitude: magnitude)
        let scale = max(3, 0.5 * length)
        let aspect = strike == nil ? 1 : min(4, 1 + length / 20)
        let theta = strike ?? 0
        let radii = 8, angles = 16
        let weight = 1 / Double(radii * angles)
        var result: [Int: Double] = [:]
        for k in 0..<radii {
            let u = (Double(k) + 0.5) / Double(radii)
            let r = scale * sqrt(max(pow(1 - u, 1 / (1 - kernelExponent)) - 1, 0))
            for j in 0..<angles {
                let phi = 2 * Double.pi * (Double(j) + 0.5) / Double(angles)
                let along = r * cos(phi) * aspect, across = r * sin(phi) / aspect
                let east = along * cos(theta) - across * sin(theta)
                let north = along * sin(theta) + across * cos(theta)
                let p = PhysicsGeometry.point(from: latitude, longitude, east: east, north: north)
                if let bin = ForecastRegion.bin(latitude: p.latitude, longitude: p.longitude) {
                    result[bin, default: 0] += weight
                }
            }
        }
        return result
    }
}

nonisolated enum ETASCascade {
    /// Per-bin spreading of a typical later-generation event (M = Mc + 1/(b ln 10)) placed at five
    /// of the bin's sub-points. This is the cellular rule that moves the cascade across the lattice.
    static let propagation: [[(bin: Int, fraction: Double)]] = {
        let model = ETASModel()
        let magnitude = alleyaCompletenessMagnitude + model.meanExcessMagnitude
        return (0..<ForecastRegion.binCount).map { bin in
            let strike = PhysicsGeometry.receiverStrike(of: bin)
            var total: [Int: Double] = [:]
            let points = PhysicsGeometry.samplePoints[bin].enumerated().filter { [6, 8, 12, 16, 18].contains($0.offset) }
            for (_, point) in points {
                for (target, fraction) in model.kernelFractions(latitude: point.latitude, longitude: point.longitude,
                                                                magnitude: magnitude, strike: strike) {
                    total[target, default: 0] += fraction / Double(points.count)
                }
            }
            return total.map { (bin: $0.key, fraction: $0.value) }.sorted { $0.bin < $1.bin }
        }
    }()

    /// Expected later-generation counts per bin, generation by generation, from the first generation.
    static func cascade(firstGeneration: [Double], windowBranching n: Double,
                        maxGenerations: Int) -> (total: [Double], generations: Int) {
        var total = firstGeneration
        var current = firstGeneration
        var generations = 1
        for _ in 1..<maxGenerations {
            var next = [Double](repeating: 0, count: current.count)
            var mass = 0.0
            for source in current.indices where current[source] > 1e-6 {
                for (target, fraction) in propagation[source] {
                    let offspring = n * current[source] * fraction
                    next[target] += offspring
                    mass += offspring
                }
            }
            guard mass > 1e-4 else { break }
            for b in total.indices { total[b] += next[b] }
            current = next
            generations += 1
        }
        return (total, generations)
    }
}

// MARK: - 2. Coulomb failure stress change and rate-and-state response

nonisolated struct StressSource: Sendable {
    var latitude: Double
    var longitude: Double
    var magnitude: Double
    /// Radians counter-clockwise from east.
    var strike: Double
    /// nil when the slip sense is unknown: only the shear (lobe) term is used.
    var mechanism: FaultMechanism?
    var dipDegrees: Double
    var seismogenicDepthKm: Double
    /// Days from the stress step to the forecast cutoff.
    var ageDays: Double
    /// Probability weight (1 for observed events, < 1 for expected ones).
    var weight = 1.0
}

nonisolated enum CoulombModel {
    /// ΔCFS (MPa) at a point on a receiver fault parallel to `receiverStrike` (or the source).
    /// The source is a 2-D in-plane dislocation pair of length L and slip from the moment, so ΔCFS
    /// is positive off the rupture tips and negative (stress shadow) alongside it. A W/√(W² + R²)
    /// factor converts the 2-D 1/R² decay to the 3-D 1/R³ decay beyond the rupture width W.
    static func deltaCFS(from source: StressSource, latitude: Double, longitude: Double,
                         receiverStrike: Double?) -> Double {
        let length = SourceScaling.ruptureLengthKm(magnitude: source.magnitude)
        let dip = max(source.dipDegrees, 5) * .pi / 180
        let width = min(source.seismogenicDepthKm / sin(dip), length)
        let slipMeters = SourceScaling.moment(magnitude: source.magnitude)
            / (PhysicsConstants.shearModulusMPa * 1e6 * length * 1e3 * width * 1e3)
        let d = PhysicsConstants.shearModulusMPa * slipMeters / 1_000
            / (2 * .pi * (1 - PhysicsConstants.poissonRatio))

        // Point in the source frame: x along strike, y to its left.
        let offset = PhysicsGeometry.offsetKm(from: source.latitude, source.longitude, to: latitude, longitude)
        let cosS = cos(source.strike), sinS = sin(source.strike)
        let x = offset.east * cosS + offset.north * sinS
        let y = -offset.east * sinS + offset.north * cosS
        let smoothing = pow(0.05 * length + 0.5, 2)

        // Edge dislocation (Burgers vector along x) stresses, tension positive.
        func single(_ x: Double, _ y: Double) -> (xx: Double, yy: Double, xy: Double) {
            let r2 = x * x + y * y + smoothing
            let r4 = r2 * r2
            return (-d * y * (3 * x * x + y * y) / r4, d * y * (x * x - y * y) / r4, d * x * (x * x - y * y) / r4)
        }
        // +b at the left tip and −b at the right tip = uniform right-lateral slip between them.
        let a = single(x + length / 2, y), b = single(x - length / 2, y)
        let sense = source.mechanism == .leftLateral ? -1.0 : 1.0
        let sxx = sense * (a.xx - b.xx), syy = sense * (a.yy - b.yy), sxy = sense * (a.xy - b.xy)

        // Resolve on the receiver plane: tangent t along its strike, normal n to its left.
        let phi = (receiverStrike ?? source.strike) - source.strike
        let tx = cos(phi), ty = sin(phi), nx = -sin(phi), ny = cos(phi)
        let traction = tx * (sxx * nx + sxy * ny) + ty * (sxy * nx + syy * ny)
        let normal = nx * (sxx * nx + sxy * ny) + ny * (sxy * nx + syy * ny)
        // Receivers share the source's slip sense; negative traction drives right-lateral slip.
        let shear = -sense * traction
        let isStrikeSlip = source.mechanism == .rightLateral || source.mechanism == .leftLateral
        let cfs = shear + (isStrikeSlip ? PhysicsConstants.effectiveFriction * normal : 0)

        let attenuation = width / sqrt(width * width + x * x + y * y)
        let clip = PhysicsConstants.coulombClipMPa
        return min(max(cfs * attenuation * source.weight, -clip), clip)
    }

    /// Mean seismicity-rate ratio R/r over [age, age + window] after a stress step (Dieterich 1994):
    /// R/r = 1 / [(e^(−ΔCFS/Aσ) − 1) e^(−t/tₐ) + 1], with tₐ = Aσ / τ̇.
    static func rateFactor(deltaCFS: Double, ageDays: Double, windowDays: Double,
                           stressingRateMPaPerYear: Double) -> Double {
        let aSigma = PhysicsConstants.aSigmaMPa
        let ta = min(PhysicsConstants.maximumAftershockDurationYears,
                     aSigma / max(stressingRateMPaPerYear, PhysicsConstants.minimumStressingRate))
        let gamma = exp(-deltaCFS / aSigma) - 1
        let steps = 6
        var sum = 0.0
        for k in 0..<steps {
            let t = (ageDays + (Double(k) + 0.5) * windowDays / Double(steps)) / PhysicsConstants.daysPerYear
            sum += 1 / (gamma * exp(-t / ta) + 1)
        }
        return min(max(sum / Double(steps), 0.05), 20)
    }
}

// MARK: - 5. Pore-fluid pressure diffusion

nonisolated enum PoroelasticModel {
    /// Pore-pressure change (MPa) and its rate (MPa/yr) at `distanceKm` from a fluid source at
    /// `year`: P·(r₀/r)·erfc(r/√(4Dt)), with a negative source superposed after shut-in.
    static func pressure(_ source: FluidSource, distanceKm: Double, year: Double) -> (pressure: Double, rate: Double) {
        let diffusivityKm2PerYear = source.diffusivity * 1e-6 * PhysicsConstants.daysPerYear * 86_400
        let r = max(distanceKm, 0.1)
        let spreading = source.sourceRadiusKm / max(r, source.sourceRadiusKm)

        func step(_ t: Double) -> (value: Double, rate: Double) {
            guard t > 0 else { return (0, 0) }
            let z2 = r * r / (4 * diffusivityKm2PerYear * t)
            return (erfc(sqrt(z2)), r * exp(-z2) / (2 * sqrt(.pi * diffusivityKm2PerYear) * pow(t, 1.5)))
        }
        let on = step(year - source.startYear)
        let off: (value: Double, rate: Double) = source.endYear.map { step(year - $0) } ?? (value: 0, rate: 0)
        let scale = source.overpressureMPa * spreading
        return (scale * (on.value - off.value), scale * (on.rate - off.rate))
    }
}

// MARK: - 6. Renewal (Brownian passage time)

nonisolated enum RenewalModel {
    static func normalCDF(_ x: Double) -> Double { 0.5 * erfc(-x / sqrt(2)) }

    static func bptCDF(_ t: Double, mean: Double, aperiodicity alpha: Double) -> Double {
        guard t > 0 else { return 0 }
        let a = sqrt(t / mean), b = sqrt(mean / t)
        let tail = normalCDF(-(a + b) / alpha)
        return normalCDF((a - b) / alpha) + (tail > 0 ? exp(2 / (alpha * alpha)) * tail : 0)
    }

    /// P(rupture in the next `window` years | none in the `elapsed` years since the last one).
    static func conditionalProbability(elapsed: Double, window: Double, mean: Double, aperiodicity: Double) -> Double {
        let survivor = 1 - bptCDF(elapsed, mean: mean, aperiodicity: aperiodicity)
        guard survivor > 1e-12 else { return 1 }
        return (bptCDF(elapsed + window, mean: mean, aperiodicity: aperiodicity)
            - bptCDF(elapsed, mean: mean, aperiodicity: aperiodicity)) / survivor
    }

    /// Time-dependent probability gain relative to a memoryless (Poisson) model with the same mean.
    static func hazardRatio(elapsed: Double, window: Double, mean: Double, aperiodicity: Double) -> Double {
        let poisson = 1 - exp(-window / mean)
        return conditionalProbability(elapsed: elapsed, window: window, mean: mean, aperiodicity: aperiodicity) / poisson
    }
}

// MARK: - 7. Time-varying completeness

nonisolated enum CompletenessModel {
    /// Mc(t) after a mainshock of magnitude M, t days later (Helmstetter, Kagan & Jackson 2006).
    static func magnitude(afterMainshock m: Double, days t: Double) -> Double {
        max(alleyaCompletenessMagnitude, m - 4.5 - 0.75 * log10(max(t, 1e-3)))
    }

    /// Days until completeness recovers to the network's nominal Mc.
    static func recoveryDays(afterMainshock m: Double) -> Double {
        pow(10, (m - 4.5 - alleyaCompletenessMagnitude) / 0.75)
    }

    /// Expected M≥Mc aftershocks missing from the catalog while Mc(t) was elevated, up to `ageDays`.
    static func missingAftershocks(mainshock m: Double, ageDays: Double, etas: ETASModel, scale: Double) -> Double {
        let end = min(ageDays, recoveryDays(afterMainshock: m))
        guard end > 1e-3 else { return 0 }
        let steps = 24
        let logStart = log(1e-3), logEnd = log(end)
        var missing = 0.0
        for k in 0..<steps {
            let t0 = exp(logStart + (logEnd - logStart) * Double(k) / Double(steps))
            let t1 = exp(logStart + (logEnd - logStart) * Double(k + 1) / Double(steps))
            let mid = sqrt(t0 * t1)
            let born = etas.directOffspring(magnitude: m, ageDays: t0, windowDays: t1 - t0, scale: scale)
            let mc = magnitude(afterMainshock: m, days: mid)
            missing += born * (1 - pow(10, -etas.bValue * (mc - alleyaCompletenessMagnitude)))
        }
        return missing
    }
}

// MARK: - Physics field

nonisolated struct BinPhysics: Sendable {
    /// Expected triggered M≥Mc events in the window: all ETAS generations, completeness-corrected.
    var etasWindowCount = 0.0
    var etasDirectCount = 0.0
    /// Rate-and-state rate ratio from earthquake ΔCFS (1 = no change, < 1 = stress shadow).
    var coulombFactor = 1.0
    var peakCoulombMPa = 0.0
    /// Rate ratio from slow slip / tremor and the swarm proxy.
    var transientFactor = 1.0
    var fluidFactor = 1.0
    var porePressureMPa = 0.0
    var fluidSource: String?
    var strainRatePerYear = PhysicsConstants.backgroundStrainRate
    var stressingRateMPaPerYear = PhysicsConstants.minimumStressingRate
    var coupling: Double?
    var geodeticFactor = 1.0
    var renewalFactor = 1.0
    var segmentName: String?
    var elapsedFraction: Double?
    /// Segmentation- and coupling-aware magnitude ceiling (nil = use the tectonic prior).
    var magnitudeCeiling: Double?
    /// Completeness magnitude at the cutoff (elevated after large mainshocks).
    var currentMc = alleyaCompletenessMagnitude
    var missingEvents = 0.0
    var foreshockGain = 1.0
    var swarmLike = false

    /// Long-term loading of the background rate: geodesy × renewal × pore fluids.
    var backgroundLoading: Double { min(max(geodeticFactor * renewalFactor * fluidFactor, 0.2), 5) }
    /// Short-term stress transfer: earthquake ΔCFS × aseismic transients.
    var stressTransferFactor: Double { min(max(coulombFactor * transientFactor, 0.05), 10) }
}

nonisolated struct PhysicsField: Sendable {
    var bins = [BinPhysics](repeating: BinPhysics(), count: ForecastRegion.binCount)
    var directTriggered = 0.0
    var cascadeTriggered = 0.0
    var generations = 0
    var windowBranching = 0.0
    var coulombSources = 0
    var slowSlipSources = 0
    var activeFluidSources = 0
    var maskedBins = 0
    var missingEvents = 0.0
    var swarmBins = 0
    var renewalBins = 0
}

/// ETAS productivity learned from validated windows. Optional in the saved state for compatibility.
nonisolated struct PhysicsCalibration: Codable, Sendable {
    var etasProductivity = 1.0
    var updates = 0
}

// MARK: - Physics stage

nonisolated enum PhysicsStage {
    static let windowDays = 30.0

    /// Computes every physics module for the window starting at `cutoff`. Only events before the
    /// cutoff are used, so this never leaks the outcome being forecast.
    static func compute(events: [Earthquake], historyStart: Date, cutoff: Date, perception: PerceptionReport,
                        inputs: PhysicsInputs, calibration: PhysicsCalibration?) -> PhysicsField {
        var field = PhysicsField()
        let year = PhysicsConstants.decimalYear(cutoff)
        let scale = calibration?.etasProductivity ?? 1
        let etas = inputs.etas

        var seen = Set<String>()
        let usable = events.filter {
            $0.time < cutoff && $0.time >= historyStart && $0.magnitude >= alleyaCompletenessMagnitude
                && seen.insert($0.id).inserted
        }

        geodesyAndRenewal(into: &field, perception: perception, inputs: inputs, year: year)
        foreshocksAndSwarms(into: &field, events: usable, cutoff: cutoff)
        etasCascade(into: &field, events: usable, cutoff: cutoff, etas: etas, scale: scale)
        stressTransfer(into: &field, events: usable, cutoff: cutoff, inputs: inputs)
        fluids(into: &field, perception: perception, inputs: inputs, year: year)
        return field
    }

    // MARK: Modules 3 and 6: geodetic loading, segmentation and renewal

    private static func geodesyAndRenewal(into field: inout PhysicsField, perception: PerceptionReport,
                                          inputs: PhysicsInputs, year: Double) {
        var observed: [Int: [GeodeticStrainRate]] = [:]
        for rate in inputs.strainRates {
            if let bin = ForecastRegion.bin(latitude: rate.latitude, longitude: rate.longitude) {
                observed[bin, default: []].append(rate)
            }
        }
        let binWidthKm = ForecastRegion.binDegrees * PhysicsGeometry.kmPerDegreeLatitude

        for bin in 0..<ForecastRegion.binCount {
            var physics = field.bins[bin]
            let center = ForecastRegion.center(of: bin)
            var strain = PhysicsConstants.backgroundStrainRate
            let fix = PhysicsGeometry.binStructures[bin]

            if let fix, fix.distanceKm <= 400 {
                let geometry = inputs.geometry(for: fix.line)
                let segment = inputs.segment(of: fix.line.id, latitude: center.latitude, longitude: center.longitude)
                let isSubduction = fix.line.kind == .subductionZone
                let slip = segment?.segment.slipRateMmPerYear ?? (isSubduction ? 40 : 15)
                let coupling = segment?.segment.coupling ?? (isSubduction ? 0.6 : 0.7)
                // Bin-averaged gradient of the locked-fault velocity profile v(x) = (s/π)·atan(x/D).
                let lockingDepth = geometry.depth, x = fix.distanceKm, half = binWidthKm / 2
                let velocity = slip * 1e-6 * coupling / .pi
                strain += velocity * (atan((x + half) / lockingDepth) - atan((x - half) / lockingDepth)) / binWidthKm
                physics.coupling = coupling

                if fix.distanceKm <= TectonicPrior.structureReachKm, let match = segment {
                    let model = match.model, seg = match.segment
                    physics.segmentName = seg.name
                    if let mean = seg.meanRecurrenceYears, let last = seg.lastRuptureYear {
                        let elapsed = max(year - last, 0)
                        let ratio = RenewalModel.hazardRatio(elapsed: elapsed, window: windowDays / PhysicsConstants.daysPerYear,
                                                             mean: mean, aperiodicity: model.aperiodicity)
                        let weight = 0.5 * exp(-fix.distanceKm / 150)
                        physics.renewalFactor = pow(min(max(ratio, 0.2), 5), weight)
                        physics.elapsedFraction = elapsed / mean
                        field.renewalBins += 1
                    }
                    physics.magnitudeCeiling = ceiling(for: seg, in: model, year: year)
                }
            }

            if let rates = observed[bin] {
                strain = rates.map(\.strainRatePerYear).reduce(0, +) / Double(rates.count)
                let couplings = rates.compactMap(\.coupling)
                if !couplings.isEmpty { physics.coupling = couplings.reduce(0, +) / Double(couplings.count) }
            }

            physics.strainRatePerYear = strain
            physics.stressingRateMPaPerYear = max(PhysicsConstants.minimumStressingRate,
                                                  PhysicsConstants.shearModulusMPa * strain)
            // Geodesy matters most where the catalog is sparse.
            let weight = 1 / (1 + Double(perception.bins[bin].totalCount) / 20)
            let ratio = min(max(strain / PhysicsConstants.referenceStrainRate, 0.25), 4)
            physics.geodeticFactor = exp(0.5 * weight * log(ratio))
            field.bins[bin] = physics
        }
    }

    /// Creeping segments cap the size of ruptures; locked neighbours that are both late in their
    /// cycle can link into a multi-segment rupture larger than either characteristic event.
    static func ceiling(for segment: FaultSegment, in model: FaultModel, year: Double) -> Double {
        guard segment.coupling >= 0.3 else { return segment.characteristicMagnitude + 0.3 }
        func ready(_ s: FaultSegment) -> Bool {
            guard s.coupling >= 0.5, let mean = s.meanRecurrenceYears, let last = s.lastRuptureYear else { return false }
            return (year - last) / mean >= 0.7
        }
        var length = segment.lengthKm
        if ready(segment) {
            for other in model.segments where other.name != segment.name && ready(other) {
                let gap = ForecastRegion.distanceKm(segment.latitude, segment.longitude, other.latitude, other.longitude)
                if gap <= (segment.lengthKm + other.lengthKm) / 2 + 150 { length += other.lengthKm }
            }
        }
        let linked = SourceScaling.magnitude(lengthKm: length, mechanism: model.mechanism)
        return max(segment.characteristicMagnitude, length > segment.lengthKm ? linked : 0) + 0.3
    }

    // MARK: Module 7: foreshock and swarm statistics

    private static func foreshocksAndSwarms(into field: inout PhysicsField, events: [Earthquake], cutoff: Date) {
        var recent: [Int: [Earthquake]] = [:]
        for event in events where cutoff.timeIntervalSince(event.time) < 7 * 86_400 {
            if let bin = ForecastRegion.bin(latitude: event.latitude, longitude: event.longitude) {
                recent[bin, default: []].append(event)
            }
        }
        for (bin, sequence) in recent where sequence.count >= 5 {
            let magnitudes = sequence.map(\.magnitude).sorted(by: >)
            // Swarm-like: many events, no dominant mainshock (largest within 0.5 of the runner-up).
            guard magnitudes[0] - magnitudes[1] < 0.5, magnitudes[0] < 5.5 else { continue }
            // Escalating sequences (magnitude rising with time) carry a higher foreshock probability.
            let ordered = sequence.sorted { $0.time < $1.time }
            let half = ordered.count / 2
            let early = ordered.prefix(half).map(\.magnitude).reduce(0, +) / Double(max(half, 1))
            let late = ordered.suffix(ordered.count - half).map(\.magnitude).reduce(0, +)
                / Double(max(ordered.count - half, 1))
            var gain = 1 + 0.1 * Double(min(sequence.count, 20))
            if late > early + 0.2 { gain *= 1.2 }
            field.bins[bin].foreshockGain = min(gain, 3.6)
            field.bins[bin].swarmLike = true
            field.swarmBins += 1
        }
    }

    // MARK: Modules 1 and 7: multi-generation ETAS with completeness correction

    private static func etasCascade(into field: inout PhysicsField, events: [Earthquake], cutoff: Date,
                                    etas: ETASModel, scale: Double) {
        var first = [Double](repeating: 0, count: ForecastRegion.binCount)

        func spread(_ count: Double, latitude: Double, longitude: Double, magnitude: Double) {
            let fix = PhysicsGeometry.nearestStructure(latitude: latitude, longitude: longitude)
            let strike = fix.flatMap { $0.distanceKm <= TectonicPrior.structureReachKm ? $0.strike : nil }
            for (bin, fraction) in etas.kernelFractions(latitude: latitude, longitude: longitude,
                                                       magnitude: magnitude, strike: strike) {
                first[bin] += count * fraction
            }
        }

        for event in events {
            let age = cutoff.timeIntervalSince(event.time) / 86_400
            let direct = etas.directOffspring(magnitude: event.magnitude, ageDays: age, windowDays: windowDays, scale: scale)
            guard direct > 1e-4 else { continue }
            // Small parents cannot spread beyond their own bin, so skip the kernel for them.
            if event.magnitude < 4, let bin = ForecastRegion.bin(latitude: event.latitude, longitude: event.longitude) {
                first[bin] += direct
            } else {
                spread(direct, latitude: event.latitude, longitude: event.longitude, magnitude: event.magnitude)
            }

            // Coda masking: aftershocks hidden while Mc(t) was elevated still trigger their own offspring.
            guard event.magnitude >= PhysicsConstants.maskingMagnitude,
                  let bin = ForecastRegion.bin(latitude: event.latitude, longitude: event.longitude) else { continue }
            let mc = CompletenessModel.magnitude(afterMainshock: event.magnitude, days: age)
            if mc > field.bins[bin].currentMc + 1e-9 {
                if field.bins[bin].currentMc <= alleyaCompletenessMagnitude { field.maskedBins += 1 }
                field.bins[bin].currentMc = mc
            }
            let missing = CompletenessModel.missingAftershocks(mainshock: event.magnitude, ageDays: age,
                                                               etas: etas, scale: scale)
            guard missing > 1e-3 else { continue }
            field.bins[bin].missingEvents += missing
            field.missingEvents += missing
            let pseudoMagnitude = alleyaCompletenessMagnitude + etas.meanExcessMagnitude
            let pseudoAge = max(age - min(age, CompletenessModel.recoveryDays(afterMainshock: event.magnitude)) / 2, 0)
            let offspring = missing * etas.directOffspring(magnitude: pseudoMagnitude, ageDays: pseudoAge,
                                                           windowDays: windowDays, scale: scale)
            spread(offspring, latitude: event.latitude, longitude: event.longitude, magnitude: event.magnitude)
        }

        // Swarm / foreshock probability gain applies to the triggered rate of the bin.
        for bin in first.indices { first[bin] *= field.bins[bin].foreshockGain }

        let n = etas.windowBranching(scale: scale, windowDays: windowDays)
        let (total, generations) = ETASCascade.cascade(firstGeneration: first, windowBranching: n,
                                                       maxGenerations: etas.maxGenerations)
        for bin in total.indices {
            field.bins[bin].etasDirectCount = first[bin]
            field.bins[bin].etasWindowCount = total[bin]
        }
        field.directTriggered = first.reduce(0, +)
        field.cascadeTriggered = total.reduce(0, +) - field.directTriggered
        field.generations = generations
        field.windowBranching = n
    }

    // MARK: Modules 2 and 4: earthquake ΔCFS and transient aseismic slip

    private static func stressTransfer(into field: inout PhysicsField, events: [Earthquake], cutoff: Date,
                                       inputs: PhysicsInputs) {
        var earthquakeSources: [StressSource] = []
        for event in events where event.magnitude >= PhysicsConstants.coulombSourceMagnitude {
            let age = cutoff.timeIntervalSince(event.time) / 86_400
            if let focal = inputs.focalMechanisms[event.id] {
                earthquakeSources.append(StressSource(
                    latitude: event.latitude, longitude: event.longitude, magnitude: event.magnitude,
                    strike: PhysicsGeometry.mathAngle(geographicStrikeDegrees: focal.strikeDegrees),
                    mechanism: focal.mechanism, dipDegrees: focal.dipDegrees, seismogenicDepthKm: 15, ageDays: age))
            } else if let fix = PhysicsGeometry.nearestStructure(latitude: event.latitude, longitude: event.longitude),
                      fix.distanceKm <= TectonicPrior.structureReachKm {
                // Without a focal mechanism the rupture is assumed to lie on the nearest mapped structure.
                let geometry = inputs.geometry(for: fix.line)
                earthquakeSources.append(StressSource(
                    latitude: event.latitude, longitude: event.longitude, magnitude: event.magnitude,
                    strike: fix.strike, mechanism: geometry.mechanism, dipDegrees: geometry.dip,
                    seismogenicDepthKm: geometry.depth, ageDays: age))
            }
        }
        field.coulombSources = earthquakeSources.count

        var transientSources: [StressSource] = []
        func slowSlip(latitude: Double, longitude: Double, magnitude: Double, ageDays: Double, weight: Double) {
            let fix = PhysicsGeometry.nearestStructure(latitude: latitude, longitude: longitude)
            let geometry = fix.map { inputs.geometry(for: $0.line) } ?? (.thrust, 15, 40)
            transientSources.append(StressSource(
                latitude: latitude, longitude: longitude, magnitude: magnitude, strike: fix?.strike ?? 0,
                mechanism: nil, dipDegrees: geometry.dip, seismogenicDepthKm: geometry.depth,
                ageDays: max(ageDays, 0.5), weight: weight))
        }
        for sse in inputs.slowSlipEvents where sse.start < cutoff {
            let midpoint = sse.start.addingTimeInterval(min(sse.durationDays, cutoff.timeIntervalSince(sse.start) / 86_400)
                                                        * 86_400 / 2)
            slowSlip(latitude: sse.latitude, longitude: sse.longitude, magnitude: sse.momentMagnitude,
                     ageDays: cutoff.timeIntervalSince(midpoint) / 86_400, weight: 1)
        }
        for zone in inputs.tremorZones {
            guard let last = zone.lastEpisodeStart, last < cutoff else { continue }
            // Next episode expected within the window (or overdue by up to a quarter cycle).
            let next = last.addingTimeInterval(zone.recurrenceDays * 86_400)
            let lead = next.timeIntervalSince(cutoff) / 86_400
            guard lead <= windowDays, lead >= -0.25 * zone.recurrenceDays else { continue }
            slowSlip(latitude: zone.latitude, longitude: zone.longitude, magnitude: zone.typicalMagnitude,
                     ageDays: 0.5, weight: 0.5)
        }
        field.slowSlipSources = transientSources.count

        coulombFactors(sources: earthquakeSources, into: &field, keyPath: \.coulombFactor, recordPeak: true)
        coulombFactors(sources: transientSources, into: &field, keyPath: \.transientFactor, recordPeak: false)

        // Catalog proxy for aseismic transients: swarms on subduction interfaces or volcanic fields.
        for bin in field.bins.indices where field.bins[bin].swarmLike {
            let context = TectonicPrior.contexts[bin]
            let onInterface = context.nearestStructureKind == .subductionZone
                && context.structureDistanceKm <= TectonicPrior.structureReachKm
            if onInterface || context.volcanoDistanceKm <= TectonicPrior.volcanoReachKm {
                field.bins[bin].transientFactor *= 1 + 0.25 * (field.bins[bin].foreshockGain - 1)
            }
        }
    }

    /// Accumulates ΔCFS from every source at each bin's 5 × 5 sample points, converts the summed
    /// log rate ratios with rate-and-state, and averages the ratio over the bin.
    private static func coulombFactors(sources: [StressSource], into field: inout PhysicsField,
                                       keyPath: WritableKeyPath<BinPhysics, Double>, recordPeak: Bool) {
        guard !sources.isEmpty else { return }
        var logs: [Int: [Double]] = [:], stress: [Int: [Double]] = [:]
        let pointCount = PhysicsGeometry.samplesPerSide * PhysicsGeometry.samplesPerSide

        for source in sources {
            guard let home = ForecastRegion.bin(latitude: source.latitude, longitude: source.longitude) else { continue }
            let length = SourceScaling.ruptureLengthKm(magnitude: source.magnitude)
            let radius = min(3, 1 + Int(length / 150))
            for bin in PhysicsGeometry.bins(around: home, radius: radius) {
                let receiver = PhysicsGeometry.receiverStrike(of: bin)
                let stressingRate = field.bins[bin].stressingRateMPaPerYear
                var binLogs = logs[bin] ?? [Double](repeating: 0, count: pointCount)
                var binStress = stress[bin] ?? [Double](repeating: 0, count: pointCount)
                for (i, point) in PhysicsGeometry.samplePoints[bin].enumerated() {
                    let cfs = CoulombModel.deltaCFS(from: source, latitude: point.latitude, longitude: point.longitude,
                                                    receiverStrike: receiver)
                    guard abs(cfs) > 1e-5 else { continue }
                    binStress[i] += cfs
                    binLogs[i] += log(CoulombModel.rateFactor(deltaCFS: cfs, ageDays: source.ageDays,
                                                              windowDays: windowDays,
                                                              stressingRateMPaPerYear: stressingRate))
                }
                logs[bin] = binLogs
                stress[bin] = binStress
            }
        }

        for (bin, binLogs) in logs {
            let factor = binLogs.map { exp($0) }.reduce(0, +) / Double(pointCount)
            field.bins[bin][keyPath: keyPath] *= min(max(factor, 0.05), 20)
            if recordPeak, let values = stress[bin], let peak = values.max(by: { abs($0) < abs($1) }) {
                field.bins[bin].peakCoulombMPa = peak
            }
        }
    }

    // MARK: Module 5: pore-fluid pressure

    private static func fluids(into field: inout PhysicsField, perception: PerceptionReport,
                               inputs: PhysicsInputs, year: Double) {
        let reachKm = 400.0
        var active = Set<String>()
        for bin in 0..<ForecastRegion.binCount {
            let center = ForecastRegion.center(of: bin)
            let nearby = inputs.fluidSources.filter {
                $0.startYear < year
                    && ForecastRegion.distanceKm(center.latitude, center.longitude, $0.latitude, $0.longitude) <= reachKm
            }
            guard !nearby.isEmpty else { continue }
            let stressingRate = field.bins[bin].stressingRateMPaPerYear
            var total = 0.0, peakPressure = 0.0
            var strongest: (name: String, effect: Double)?
            for point in PhysicsGeometry.samplePoints[bin] {
                var factor = 1.0
                for source in nearby {
                    let distance = ForecastRegion.distanceKm(point.latitude, point.longitude, source.latitude, source.longitude)
                    let (pressure, rate) = PoroelasticModel.pressure(source, distanceKm: distance, year: year)
                    // Segall & Lu (2015) steady response: R/r = 1 + μ′ṗ / τ̇ (pressure lowers σn effective).
                    let ratio = max(0.5, 1 + PhysicsConstants.effectiveFriction * rate / stressingRate)
                    factor *= ratio
                    peakPressure = max(peakPressure, pressure)
                    let effect = abs(log(ratio))
                    if effect > (strongest?.effect ?? 1e-3) { strongest = (source.name, effect) }
                }
                total += min(factor, 20)
            }
            // The catalog background already contains induced seismicity where it is well sampled,
            // so the fluid forcing counts fully only where the catalog is sparse.
            let raw = total / Double(PhysicsGeometry.samplePoints[bin].count)
            let weight = 1 / (1 + Double(perception.bins[bin].totalCount) / 20)
            field.bins[bin].fluidFactor = exp(weight * log(raw))
            field.bins[bin].porePressureMPa = peakPressure
            field.bins[bin].fluidSource = strongest?.name
            if let name = strongest?.name { active.insert(name) }
        }
        field.activeFluidSources = active.count
    }

    // MARK: Learning

    /// Fits the ETAS productivity to validated windows: in bins where triggering was expected, the
    /// observed excess over background is compared with the cascade's prediction.
    static func learn(field: PhysicsField, observedCounts: [Int: Int], sets: [HypothesisSet],
                      calibration: inout PhysicsCalibration, learningRate: Double) {
        var predicted = 0.0, observed = 0.0
        for set in sets {
            let expected = field.bins[set.bin].etasWindowCount
            guard expected >= 0.5 else { continue }
            predicted += expected
            observed += max(0, Double(observedCounts[set.bin] ?? 0) - set.rates[0] * windowDays)
        }
        guard predicted > 0 else { return }
        let step = learningRate * log((observed + 0.5) / (predicted + 0.5))
        calibration.etasProductivity = min(max(calibration.etasProductivity * exp(step), 0.25), 4)
        calibration.updates += 1
    }
}

// MARK: - Zone summary for the UI

nonisolated struct ZonePhysics: Codable, Sendable {
    var triggeredEvents: Double
    var stressTransferFactor: Double
    var peakCoulombMPa: Double
    var strainRatePerYear: Double
    var coupling: Double?
    var backgroundLoading: Double
    var segment: String?
    var elapsedFraction: Double?
    var renewalFactor: Double
    var porePressureMPa: Double
    var fluidSource: String?
    var completenessMagnitude: Double
    var foreshockGain: Double
    var transientFactor: Double

    init(_ bin: BinPhysics) {
        triggeredEvents = bin.etasWindowCount
        stressTransferFactor = bin.stressTransferFactor
        peakCoulombMPa = bin.peakCoulombMPa
        strainRatePerYear = bin.strainRatePerYear
        coupling = bin.coupling
        backgroundLoading = bin.backgroundLoading
        segment = bin.segmentName
        elapsedFraction = bin.elapsedFraction
        renewalFactor = bin.renewalFactor
        porePressureMPa = bin.porePressureMPa
        fluidSource = bin.fluidSource
        completenessMagnitude = bin.currentMc
        foreshockGain = bin.foreshockGain
        transientFactor = bin.transientFactor
    }

    /// Human-readable lines for the zone card; neutral modules are omitted.
    var lines: [String] {
        let one = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1))
        let two = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(2))
        let percent = FloatingPointFormatStyle<Double>.Percent.percent.precision(.fractionLength(0))
        var result: [String] = []
        if triggeredEvents >= 0.05 {
            result.append("ETAS cascade: \(triggeredEvents.formatted(one)) triggered M2.5+ events expected (all generations)")
        }
        if abs(peakCoulombMPa) >= 0.001 || abs(stressTransferFactor - 1) >= 0.05 {
            result.append("ΔCFS peak \(peakCoulombMPa >= 0 ? "+" : "")\((peakCoulombMPa * 10).formatted(two)) bar · "
                + "stress-transfer rate ×\(stressTransferFactor.formatted(two))")
        }
        var geodesy = "Strain rate \((strainRatePerYear * 1e9).formatted(one)) nanostrain/yr"
        if let coupling { geodesy += " · coupling \(coupling.formatted(percent))" }
        result.append(geodesy + " · background loading ×\(backgroundLoading.formatted(two))")
        if let segment {
            var renewal = "Segment: \(segment)"
            if let elapsedFraction {
                renewal += " · \(elapsedFraction.formatted(two)) of mean recurrence elapsed (×\(renewalFactor.formatted(two)))"
            }
            result.append(renewal)
        }
        if abs(transientFactor - 1) >= 0.05 {
            result.append("Aseismic transient loading ×\(transientFactor.formatted(two))")
        }
        if let fluidSource {
            result.append("Pore pressure: \(fluidSource), Δp ≈ \(porePressureMPa.formatted(two)) MPa")
        }
        if completenessMagnitude > alleyaCompletenessMagnitude + 0.05 {
            result.append("Catalog incomplete below M\(completenessMagnitude.formatted(one)) (post-mainshock coda)")
        }
        if foreshockGain > 1.01 {
            result.append("Swarm / foreshock probability gain ×\(foreshockGain.formatted(two))")
        }
        return result
    }
}
