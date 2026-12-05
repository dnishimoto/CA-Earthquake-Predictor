//
//  ContentView.swift
//  CA Earthquake Predictor
//
//  Created by David Nishimoto on 12/4/26.
//

import SwiftUI
import MapKit

struct ContentView: View {
    /// Camera framing that covers Alaska through Central America.
    private static let northAmerica = MapCameraPosition.region(
        MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 45, longitude: -105),
            span: MKCoordinateSpan(latitudeDelta: 55, longitudeDelta: 80)
        )
    )

    // Default to the last 30 days, evaluated in Boise time.
    @State private var startDate = BoiseTime.calendar.date(byAdding: .day, value: -30, to: .now) ?? .now
    @State private var endDate = Date.now
    @State private var quakes: [Earthquake] = []
    @State private var isLoading = false
    @State private var statusMessage: String?
    @State private var selectedID: Earthquake.ID?
    @State private var position = ContentView.northAmerica
    @State private var loadTask: Task<Void, Never>?
    @State private var minimumSize = QuakeSizeFilter.m2_5

    // Alleya ML forecast state
    @State private var forecast: AlleyaForecast?
    @State private var alleyaResult: AlleyaRunResult?
    @State private var historyEvents: [Earthquake] = []
    @State private var historyStart = Date.now
    @State private var forecastCutoff = Date.now
    @State private var isForecasting = false
    @State private var forecastMessage: String?
    @State private var showAlleyaPanel = false

    private static let forecastTag = "alleya-forecast"
    /// One engine for the app's lifetime; it persists what it learns to disk.
    private static let engine = AlleyaEngine()

    /// Alleya's history is limited to its North American forecast region.
    private let regionalClient = USGSEarthquakeClient(
        minMagnitude: 2.5,
        region: .init(minLatitude: ForecastRegion.minLatitude, maxLatitude: ForecastRegion.maxLatitude,
                      minLongitude: ForecastRegion.minLongitude, maxLongitude: ForecastRegion.maxLongitude)
    )

    private var selectedQuake: Earthquake? {
        visibleQuakes.first { $0.id == selectedID }
    }

    /// Fetched quakes at or above the size chosen in the dropdown.
    private var visibleQuakes: [Earthquake] {
        quakes.filter { $0.magnitude >= minimumSize.rawValue }
    }

    private var futureZones: [StressZone] {
        forecast?.futureZones ?? []
    }

    private var selectedZone: StressZone? {
        futureZones.first { Self.zoneTag($0) == selectedID }
    }

    private static func zoneTag(_ zone: StressZone) -> String {
        "\(forecastTag)-\(zone.bin)"
    }

    var body: some View {
        Map(position: $position, selection: $selectedID) {
            // Current stress: orange areas where prior quakes released strain in the last 30 days.
            ForEach(forecast?.currentStress ?? []) { area in
                MapCircle(
                    center: CLLocationCoordinate2D(latitude: area.latitude, longitude: area.longitude),
                    radius: 40_000 + 160_000 * area.relativeStrain.squareRoot()
                )
                .foregroundStyle(.orange.opacity(0.2))
                .stroke(.orange.opacity(0.7), lineWidth: 1)
            }
            ForEach(visibleQuakes) { quake in
                Annotation(
                    "M\(quake.magnitude.formatted(.number.precision(.fractionLength(1))))",
                    coordinate: quake.coordinate,
                    anchor: .bottom
                ) {
                    QuakePin(color: color(for: quake.magnitude))
                }
                .annotationTitles(.hidden)
                .tag(quake.id)
            }
            // Future stress: one blue F pin per predicted zone.
            ForEach(futureZones) { zone in
                Annotation(
                    "Forecast M\(zone.magnitude.formatted(.number.precision(.fractionLength(1))))",
                    coordinate: CLLocationCoordinate2D(latitude: zone.latitude, longitude: zone.longitude),
                    anchor: .bottom
                ) {
                    ForecastPin(magnitude: zone.magnitude, probability: zone.largeProbability[2])
                }
                .annotationTitles(.hidden)
                .tag(Self.zoneTag(zone))
            }
        }
        .mapStyle(.standard(elevation: .flat))
        .mapControls {
            MapCompass()
            MapScaleView()
        }
        .safeAreaInset(edge: .top) {
            controlPanel
        }
        .safeAreaInset(edge: .bottom) {
            if let quake = selectedQuake {
                detailCard(for: quake)
            } else if let zone = selectedZone, let forecast {
                zoneCard(for: zone, in: forecast)
            }
        }
        .sheet(isPresented: $showAlleyaPanel) {
            if let alleyaResult {
                AlleyaPanelView(result: alleyaResult, engine: Self.engine, historyEvents: historyEvents,
                                historyStart: historyStart, cutoff: forecastCutoff)
            }
        }
    }

    // MARK: - Controls

    private var controlPanel: some View {
        VStack(spacing: 8) {
            HStack {
                DatePicker("From", selection: $startDate, in: ...endDate, displayedComponents: .date)
                DatePicker("To", selection: $endDate, in: startDate..., displayedComponents: .date)
            }
            // Show and interpret the picked days in Boise local time.
            .environment(\.timeZone, BoiseTime.timeZone)

            HStack {
                Picker("Quake size", selection: $minimumSize) {
                    ForEach(QuakeSizeFilter.allCases) { size in
                        Text(size.title).tag(size)
                    }
                }
                .pickerStyle(.menu)

                Button {
                    fetch()
                } label: {
                    Label("Fetch Quakes", systemImage: "arrow.down.circle")
                }
                .buttonStyle(.borderedProminent)
                .disabled(isLoading)

                Button {
                    withAnimation { position = Self.northAmerica }
                } label: {
                    Label("North America", systemImage: "scope")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.bordered)

                Spacer()

                if isLoading {
                    ProgressView()
                } else if let statusMessage {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                } else if !quakes.isEmpty {
                    Text("\(visibleQuakes.count.formatted()) events")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Button {
                    runForecast()
                } label: {
                    Label("Forecast Next 30 Days", systemImage: "sparkles")
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
                .disabled(isForecasting)

                Button {
                    showAlleyaPanel = true
                } label: {
                    Label("Alleya ML details", systemImage: "square.grid.3x3.fill")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.bordered)
                .disabled(alleyaResult == nil)

                Spacer()

                if isForecasting {
                    ProgressView()
                } else if let forecastMessage {
                    Text(forecastMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
            }
        }
        .padding()
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .padding(.horizontal)
    }

    private func detailCard(for quake: Earthquake) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("M\(quake.magnitude.formatted(.number.precision(.fractionLength(1))))")
                    .font(.title2.bold())
                    .foregroundStyle(color(for: quake.magnitude))
                Text(quake.place)
                    .font(.headline)
                Spacer()
                Button {
                    selectedID = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel("Close")
            }
            Text("Boise: \(BoiseTime.format(quake.time))")
            Text(BoiseTime.formatUTC(quake.time))
                .foregroundStyle(.secondary)
            Text("Depth: \(quake.depthKm.formatted(.number.precision(.fractionLength(1)))) km")
                .foregroundStyle(.secondary)
        }
        .font(.subheadline)
        .padding()
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .padding(.horizontal)
    }

    private func zoneCard(for zone: StressZone, in forecast: AlleyaForecast) -> some View {
        let oneDecimal = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1))
        let percent = FloatingPointFormatStyle<Double>.Percent.percent.precision(.fractionLength(0))
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("F  M\(zone.magnitude.formatted(oneDecimal))")
                    .font(.title2.bold())
                    .foregroundStyle(.blue)
                Text("90% interval M\(zone.magnitudeLow.formatted(oneDecimal))–\(zone.magnitudeHigh.formatted(oneDecimal))")
                    .font(.headline)
                Spacer()
                Button {
                    selectedID = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel("Close")
            }
            Text("Window: \(forecast.windowStart.formatted(date: .abbreviated, time: .omitted)) – "
                + "\(forecast.windowEnd.formatted(date: .abbreviated, time: .omitted))")
            Text("P(M4.5+ here) 7 d \(zone.largeProbability[0].formatted(percent)) · "
                + "14 d \(zone.largeProbability[1].formatted(percent)) · "
                + "30 d \(zone.largeProbability[2].formatted(percent))")
            Text("Stress index ×\(zone.stressIndex.formatted(oneDecimal)) vs. this area's long-term rate")
            Text("Chance this is where North America's largest quake of the window occurs: "
                + zone.hostProbability.formatted(percent))
                .foregroundStyle(.secondary)
            Text("Leading explanation: \(zone.dominantMechanism.title) · "
                + "uncertainty \(zone.epistemicShare.formatted(percent)) epistemic")
                .foregroundStyle(.secondary)
            Text("Experimental statistical forecast — not an official earthquake prediction.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .font(.subheadline)
        .padding()
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .padding(.horizontal)
    }

    // MARK: - Data

    private func fetch() {
        // The window runs from Boise midnight on the start day through Boise midnight
        // after the end day, then is sent to USGS as UTC.
        let calendar = BoiseTime.calendar
        let start = calendar.startOfDay(for: startDate)
        let endDay = calendar.startOfDay(for: endDate)
        guard let end = calendar.date(byAdding: .day, value: 1, to: endDay) else { return }

        loadTask?.cancel()
        isLoading = true
        statusMessage = nil
        selectedID = nil

        let client = USGSEarthquakeClient(minMagnitude: minimumSize.rawValue)
        loadTask = Task {
            defer { isLoading = false }
            do {
                let result = try await client.fetchEarthquakes(start: start, end: end)
                quakes = result
                statusMessage = result.isEmpty ? "No events returned for the specified range." : nil
            } catch is CancellationError {
                // A newer fetch replaced this one.
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }

    /// Fetches a year of North American history ending at the selected "To" date, lets Alleya
    /// learn walk-forward from it, then forecasts the following 30 days as the blue F pin.
    private func runForecast() {
        let calendar = BoiseTime.calendar
        guard let endOfDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: endDate)) else { return }
        let cutoff = min(endOfDay, .now)
        let start = cutoff.addingTimeInterval(-AlleyaEngine.historyDays * 86_400)

        isForecasting = true
        forecastMessage = "Fetching a year of history…"
        Task {
            defer { isForecasting = false }
            do {
                let events = try await regionalClient.fetchEarthquakes(start: start, end: cutoff)
                forecastMessage = "Alleya is learning from \(events.count.formatted()) events…"
                let result = await Self.engine.run(events: events, historyStart: start, cutoff: cutoff)
                historyEvents = events
                historyStart = start
                forecastCutoff = cutoff
                alleyaResult = result
                forecast = result.forecast
                if result.forecast != nil {
                    selectedID = Self.forecastTag
                    forecastMessage = "Forecast ready (\(result.metrics.cycles) validated cycles)"
                } else {
                    forecastMessage = "Not enough history to forecast."
                }
            } catch {
                forecastMessage = error.localizedDescription
            }
        }
    }

    /// Quakes at or above this magnitude are shown as large (red); below it as small (yellow).
    private static let largeQuakeMagnitude = 4.5

    private func color(for magnitude: Double) -> Color {
        magnitude >= Self.largeQuakeMagnitude ? .red : .yellow
    }
}

/// Minimum quake size offered in the filter dropdown.
enum QuakeSizeFilter: Double, CaseIterable, Identifiable {
    case m2_5 = 2.5, m3 = 3.0, m4 = 4.0, m4_5 = 4.5, m5 = 5.0, m6 = 6.0

    var id: Double { rawValue }
    var title: String { "M\(rawValue.formatted(.number.precision(.fractionLength(0...1))))+" }
}

/// Classic map pin for an observed quake, colored by size.
private struct QuakePin: View {
    let color: Color

    var body: some View {
        Image(systemName: "mappin")
            .font(.title2.weight(.bold))
            .foregroundStyle(color)
            .shadow(color: .black.opacity(0.6), radius: 1)
    }
}

/// Blue "F" pin marking Alleya's forecast.
private struct ForecastPin: View {
    var body: some View {
        VStack(spacing: 0) {
            Text("F")
                .font(.headline.bold())
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(.blue, in: .circle)
                .overlay(Circle().stroke(.white, lineWidth: 2))
            Rectangle()
                .fill(.blue)
                .frame(width: 3, height: 14)
        }
        .shadow(color: .black.opacity(0.4), radius: 2)
        .accessibilityLabel("Forecast")
    }
}

#Preview {
    ContentView()
}
