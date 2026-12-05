//
//  USGSEarthquakeClient.swift
//  CA Earthquake Predictor
//
//  Swift port of the Python USGS download script:
//  count events, split the window when it exceeds the USGS per-request limit,
//  fetch, sort by time, and drop duplicate event IDs.
//

import Foundation

nonisolated struct USGSEarthquakeClient: Sendable {
    enum ClientError: LocalizedError {
        case badURL
        case badStatus(Int)

        var errorDescription: String? {
            switch self {
            case .badURL:
                return "Could not build the USGS request URL."
            case .badStatus(let code):
                return "USGS returned HTTP status \(code)."
            }
        }
    }

    /// USGS rejects queries that would return more than 20,000 events.
    static let maxEventsPerRequest = 20_000

    struct BoundingBox: Sendable {
        var minLatitude, maxLatitude, minLongitude, maxLongitude: Double
    }

    var minMagnitude: Double = 2.5
    /// Optional geographic filter; nil means worldwide.
    var region: BoundingBox?
    var session: URLSession = .shared

    /// Number of events in the window (`/count` endpoint).
    func count(start: Date, end: Date) async throws -> Int {
        struct CountResponse: Decodable { let count: Int }
        let data = try await get(endpoint: "count", start: start, end: end, extra: [])
        return try JSONDecoder().decode(CountResponse.self, from: data).count
    }

    /// All events in `[start, end]`, sorted by time with duplicate IDs removed.
    func fetchEarthquakes(start: Date, end: Date) async throws -> [Earthquake] {
        let raw = try await fetchChunk(start: start, end: end)
        var seen = Set<String>()
        return raw
            .sorted { $0.time < $1.time }
            .filter { seen.insert($0.id).inserted }
    }

    /// Fetches one window, recursively splitting it at the midpoint while it is too large.
    /// Both halves share the midpoint (no 1-second gap like the Python version);
    /// any event returned twice is removed by the de-duplication step.
    private func fetchChunk(start: Date, end: Date) async throws -> [Earthquake] {
        try Task.checkCancellation()
        let total = try await count(start: start, end: end)
        if total == 0 { return [] }

        // Stop splitting below one minute to guarantee the recursion terminates.
        if total > Self.maxEventsPerRequest, end.timeIntervalSince(start) > 60 {
            let mid = start.addingTimeInterval(end.timeIntervalSince(start) / 2)
            async let left = fetchChunk(start: start, end: mid)
            async let right = fetchChunk(start: mid, end: end)
            return try await left + right
        }

        let data = try await get(
            endpoint: "query",
            start: start,
            end: end,
            extra: [
                URLQueryItem(name: "orderby", value: "time-asc"),
                URLQueryItem(name: "limit", value: String(Self.maxEventsPerRequest))
            ]
        )
        return try await Self.decodeFeatures(data)
    }

    private func get(endpoint: String, start: Date, end: Date, extra: [URLQueryItem]) async throws -> Data {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "earthquake.usgs.gov"
        components.path = "/fdsnws/event/1/\(endpoint)"
        // ISO 8601 with an explicit "Z", so the window is unambiguous UTC.
        components.queryItems = [
            URLQueryItem(name: "format", value: "geojson"),
            URLQueryItem(name: "starttime", value: start.formatted(.iso8601)),
            URLQueryItem(name: "endtime", value: end.formatted(.iso8601)),
            URLQueryItem(name: "minmagnitude", value: String(minMagnitude))
        ] + extra
        if let region {
            components.queryItems? += [
                URLQueryItem(name: "minlatitude", value: String(region.minLatitude)),
                URLQueryItem(name: "maxlatitude", value: String(region.maxLatitude)),
                URLQueryItem(name: "minlongitude", value: String(region.minLongitude)),
                URLQueryItem(name: "maxlongitude", value: String(region.maxLongitude))
            ]
        }

        guard let url = components.url else { throw ClientError.badURL }
        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ClientError.badStatus(http.statusCode)
        }
        return data
    }

    // MARK: - GeoJSON decoding

    private struct FeatureCollection: Decodable {
        let features: [Feature]
    }

    private struct Feature: Decodable {
        struct Properties: Decodable {
            let mag: Double?
            let place: String?
            let time: Int64 // milliseconds since 1970, UTC
        }
        struct Geometry: Decodable {
            let coordinates: [Double] // [longitude, latitude, depth km]
        }
        let id: String
        let properties: Properties
        let geometry: Geometry?
    }

    @concurrent
    private static func decodeFeatures(_ data: Data) async throws -> [Earthquake] {
        let collection = try JSONDecoder().decode(FeatureCollection.self, from: data)
        return collection.features.compactMap { feature in
            guard let coords = feature.geometry?.coordinates, coords.count >= 2 else { return nil }
            return Earthquake(
                id: feature.id,
                magnitude: feature.properties.mag ?? 0,
                place: feature.properties.place ?? "Unknown location",
                time: Date(timeIntervalSince1970: TimeInterval(feature.properties.time) / 1000),
                latitude: coords[1],
                longitude: coords[0],
                depthKm: coords.count > 2 ? coords[2] : 0
            )
        }
    }
}
