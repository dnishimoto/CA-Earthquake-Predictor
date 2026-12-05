//
//  Earthquake.swift
//  CA Earthquake Predictor
//

import Foundation
import CoreLocation

/// A single USGS earthquake event.
nonisolated struct Earthquake: Identifiable, Hashable, Sendable, Codable {
    let id: String
    let magnitude: Double
    let place: String
    /// Event origin time (an absolute instant; format it in UTC or Boise time as needed).
    let time: Date
    let latitude: Double
    let longitude: Double
    let depthKm: Double

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// Time zone helpers mirroring the Python script's `time_boise` column.
/// America/Boise is Mountain time with daylight saving handled automatically.
enum BoiseTime {
    static let timeZone = TimeZone(identifier: "America/Boise") ?? .current

    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }()

    static func format(_ date: Date) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: .standard)
        style.timeZone = timeZone
        return date.formatted(style) + " " + (timeZone.abbreviation(for: date) ?? "")
    }

    static func formatUTC(_ date: Date) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: .standard)
        style.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return date.formatted(style) + " UTC"
    }
}
