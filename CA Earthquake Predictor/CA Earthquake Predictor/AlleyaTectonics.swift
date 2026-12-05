//
//  AlleyaTectonics.swift
//  CA Earthquake Predictor
//
//  Turns GlobalTectonicFeatures (faults, subduction zones, volcanoes) into a fixed structural
//  prior for every 3° forecast bin. Alleya uses it to:
//   • raise the background-rate prior near mapped plate-boundary structures,
//   • set the b-value prior (volcanic areas typically have higher b-values),
//   • cap simulated magnitudes at a structure-dependent physical maximum,
//   • favour relationships between bins on the same structure (stress transfer along it),
//   • steer coordination's attention toward structurally active bins.
//

import Foundation
import CoreLocation

nonisolated struct TectonicContext: Sendable {
    /// Nearest mapped fault or subduction zone and its distance from the bin's centre.
    var nearestStructureID: String?
    var nearestStructureName: String?
    var nearestStructureKind: TectonicLine.Kind?
    var structureDistanceKm: Double
    var nearestVolcanoName: String?
    var volcanoDistanceKm: Double
    /// 0 (far from any mapped feature) … 1 (on a structure).
    var proximity: Double
    /// Largest physically plausible magnitude for this setting.
    var maxMagnitude: Double
    /// Prior mean Gutenberg–Richter b-value: 1.3 within reach of a volcano, otherwise 1.0.
    var priorBValue: Double

    /// Short description for the UI, e.g. "San Andreas Fault (12 km)".
    var label: String? {
        if let name = nearestStructureName, structureDistanceKm <= TectonicPrior.structureReachKm {
            return "\(name) (\(Int(structureDistanceKm.rounded())) km)"
        }
        if let name = nearestVolcanoName, volcanoDistanceKm <= TectonicPrior.volcanoReachKm {
            return "\(name) volcano (\(Int(volcanoDistanceKm.rounded())) km)"
        }
        return nil
    }
}

nonisolated enum TectonicPrior {
    /// Distance within which a bin is considered to lie on a structure / volcanic field.
    static let structureReachKm = 150.0
    static let volcanoReachKm = 60.0

    /// One context per forecast bin, computed once.
    static let contexts: [TectonicContext] = (0..<ForecastRegion.binCount).map { bin in
        let center = ForecastRegion.center(of: bin)
        return context(latitude: center.latitude, longitude: center.longitude)
    }

    static func context(latitude: Double, longitude: Double) -> TectonicContext {
        var best: (line: TectonicLine, distance: Double)?
        for line in GlobalTectonicFeatures.faultLines + GlobalTectonicFeatures.subductionZones {
            let d = distanceKm(latitude: latitude, longitude: longitude, to: line)
            if d < best?.distance ?? .infinity { best = (line, d) }
        }
        var volcano: (VolcanoLocation, Double)?
        for v in GlobalTectonicFeatures.volcanoes {
            let d = ForecastRegion.distanceKm(latitude, longitude, v.latitude, v.longitude)
            if d < volcano?.1 ?? .infinity { volcano = (v, d) }
        }

        let structureDistance = best?.distance ?? .infinity
        let volcanoDistance = volcano?.1 ?? .infinity
        let isSubduction = best?.line.kind == .subductionZone

        // Subduction interfaces influence a wider band than crustal faults.
        let structureProximity = isSubduction ? exp(-structureDistance / 150) : exp(-structureDistance / 75)
        let volcanoProximity = 0.6 * exp(-volcanoDistance / 30)
        let proximity = min(1, max(structureProximity, volcanoProximity))

        // Physical magnitude ceilings by setting (megathrusts ≫ crustal faults ≫ stable interior).
        var maxMagnitude = 7.5
        if structureDistance <= structureReachKm {
            maxMagnitude = isSubduction ? 9.5 : 8.3
        }
        // A volcano within reach sets the volcanic b-value prior even when a fault or trench is also
        // nearby (e.g. arc volcanoes above subduction zones); the structure still sets maxMagnitude.
        let volcanic = volcanoDistance <= volcanoReachKm
        return TectonicContext(
            nearestStructureID: best?.line.id,
            nearestStructureName: best?.line.name,
            nearestStructureKind: best?.line.kind,
            structureDistanceKm: structureDistance,
            nearestVolcanoName: volcano?.0.name,
            volcanoDistanceKm: volcanoDistance,
            proximity: proximity,
            maxMagnitude: maxMagnitude,
            priorBValue: volcanic ? 1.3 : 1.0)
    }

    /// True when both bins lie on the same mapped structure, so stress can transfer along it.
    static func shareStructure(_ a: Int, _ b: Int) -> Bool {
        let ca = contexts[a], cb = contexts[b]
        guard let id = ca.nearestStructureID, id == cb.nearestStructureID else { return false }
        return ca.structureDistanceKm <= structureReachKm && cb.structureDistanceKm <= structureReachKm
    }

    /// Shortest distance from a point to a polyline, using a local equirectangular projection
    /// (accurate enough at the scale of a 3° bin) and handling the antimeridian.
    static func distanceKm(latitude: Double, longitude: Double, to line: TectonicLine) -> Double {
        let kmPerDegreeLatitude = 110.57
        let kmPerDegreeLongitude = 111.32 * cos(latitude * .pi / 180)
        func project(_ lat: Double, _ lon: Double) -> (x: Double, y: Double) {
            var dLon = lon - longitude
            if dLon > 180 { dLon -= 360 } else if dLon < -180 { dLon += 360 }
            return (dLon * kmPerDegreeLongitude, (lat - latitude) * kmPerDegreeLatitude)
        }
        let points = line.coordinates.map { project($0.latitude, $0.longitude) }
        guard let first = points.first else { return .infinity }
        var best = hypot(first.x, first.y)
        for (a, b) in zip(points, points.dropFirst()) {
            let dx = b.x - a.x, dy = b.y - a.y
            let lengthSquared = dx * dx + dy * dy
            let t = lengthSquared > 0 ? min(1, max(0, -(a.x * dx + a.y * dy) / lengthSquared)) : 0
            best = min(best, hypot(a.x + t * dx, a.y + t * dy))
        }
        return best
    }
}
