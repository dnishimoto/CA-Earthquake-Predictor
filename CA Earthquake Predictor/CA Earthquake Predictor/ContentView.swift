//
//  ContentView.swift
//  CA Earthquake Predictor
//
//  Created by David Nishimoto on 12/4/26.
//

import SwiftUI
import MapKit

enum MapSelection: Hashable {
    case quake(Earthquake.ID)
    case zone(Int)
}

struct ContentView: View {
    /// Camera framing that covers all of California.
    private static let california = MapCameraPosition.region(
        MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 37.2, longitude: -119.4),
            span: MKCoordinateSpan(latitudeDelta: 10.5, longitudeDelta: 10.5)
        )
    )

    // Default to the last 30 days, evaluated in Boise time.
    @State private var startDate = BoiseTime.calendar.date(byAdding: .day, value: -30, to: .now) ?? .now
    @State private var endDate = Date.now
    @State private var quakes: [Earthquake] = []
    @State private var isLoading = false
    @State private var statusMessage: String?
    @State private var selection: MapSelection?
    @State private var position = ContentView.california
    @State private var loadTask: Task<Void, Never>?
    @State private var minimumSize = QuakeSizeFilter.m3
    /// Minimum chance of M4.5+ within 30 days for a future zone to be shown as an F pin.
    @State private var acceptance = ForecastAcceptance.p50

    // Alleya ML forecast state
    @State private var forecast: AlleyaForecast?
    @State private var alleyaResult: AlleyaRunResult?
    @State private var historyEvents: [Earthquake] = []
    @State private var historyStart = Date.now
    @State private var forecastCutoff = Date.now
    @State private var isForecasting = false
    /// Fraction (0...1) of cellular automaton cycles completed; nil when the automaton isn't running.
    @State private var automatonProgress: Double?
    @State private var forecastMessage: String?
    @State private var showAlleyaPanel = false
    @State private var showAbout = false
    /// JSON snapshot of the automaton's data, regenerated after each forecast.
    @State private var exportURL: URL?
    @State private var isFetchingAndForecasting = false

    /// One engine for the app's lifetime; it persists what it learns to disk.
    private static let engine = AlleyaEngine()

    /// Alleya's history is limited to its North American forecast region.
    private let regionalClient = USGSEarthquakeClient(
        minMagnitude: 2.5,
        region: .init(minLatitude: ForecastRegion.minLatitude, maxLatitude: ForecastRegion.maxLatitude,
                      minLongitude: ForecastRegion.minLongitude, maxLongitude: ForecastRegion.maxLongitude)
    )

    private var selectedQuake: Earthquake? {
        guard case .quake(let id) = selection else { return nil }
        return visibleQuakes.first { $0.id == id }
    }

    /// Fetched quakes at or above the size chosen in the dropdown.
    private var visibleQuakes: [Earthquake] {
        quakes.filter { $0.magnitude >= minimumSize.rawValue }
    }

    /// Future zones above the chosen acceptance percentage, plus the single most likely location
    /// of the region's largest quake so there is always at least one F pin.
    private var futureZones: [StressZone] {
        guard let forecast else { return [] }
        return (forecast.futureZones ?? []).filter {
            $0.largeProbability[2] > acceptance.rawValue || $0.bin == forecast.bin
        }
    }

    private var selectedZone: StressZone? {
        guard case .zone(let bin) = selection else { return nil }
        return futureZones.first { $0.bin == bin }
    }

    var body: some View {
        Map(position: $position, selection: $selection) {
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
                .tag(MapSelection.quake(quake.id))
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
                .tag(MapSelection.zone(zone.bin))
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
                                historyStart: historyStart, cutoff: forecastCutoff,
                                onReset: clearForecastState)
            }
        }
        .sheet(isPresented: $showAbout) {
            AboutView()
        }
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button {
                    showAbout = true
                } label: {
                    Image(systemName: "info.circle")
                }
                .help("Learn about the earthquake data, filters, and map.")
                .accessibilityLabel("Earthquake information")

                if let exportURL {
                    ShareLink(item: exportURL) {
                        Image(systemName: "square.and.arrow.down")
                    }
                    .help("Export the model data as a JSON file.")
                    .accessibilityLabel("Export JSON")
                } else {
                    Image(systemName: "square.and.arrow.down")
                        .foregroundStyle(.tertiary)
                        .help("Generate model data before exporting JSON.")
                        .accessibilityLabel("JSON export unavailable")
                }
            }
        }
    }



    private var controlPanel: some View {

        // Scrolls horizontally so all controls remain reachable on narrow screens.
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {

                // MARK: - Always Visible Date Range

                VStack(spacing: 4) {
                    DatePicker(
                        "From",
                        selection: $startDate,
                        in: ...endDate,
                        displayedComponents: .date
                    )
                    .datePickerStyle(.compact)
                    .help("Select the beginning of the earthquake search period.")

                    DatePicker(
                        "To",
                        selection: $endDate,
                        in: startDate...,
                        displayedComponents: .date
                    )
                    .datePickerStyle(.compact)
                    .help("Select the end of the earthquake search period.")
                }

                Divider()
                    .frame(height: 24)

                // MARK: - Earthquake Magnitude

                Picker("Magnitude", selection: $minimumSize) {
                    ForEach(QuakeSizeFilter.allCases) { size in
                        Text(size.title).tag(size)
                    }
                }
                .pickerStyle(.menu)
                .help("Choose the minimum earthquake magnitude.")

                // MARK: - Fetch and Forecast

                Button {
                    Task {
                        isFetchingAndForecasting = true
                        isLoading = true
                        isForecasting = true
                        do {
                            await withCheckedContinuation { continuation in
                                fetch()
                                // Wait for fetch completion by polling isLoading
                                Task {
                                    while isLoading {
                                        try? await Task.sleep(nanoseconds: 50_000_000)
                                    }
                                    continuation.resume()
                                }
                            }
                            runForecast()
                        } catch {
                            // Errors handled inside fetch & runForecast
                        }
                        isFetchingAndForecasting = false
                        isLoading = false
                        isForecasting = false
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.circle.fill")
                        Image(systemName: "sparkles")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
                .help("Fetch earthquakes and generate the 30-day forecast.")
                .accessibilityLabel("Fetch and forecast earthquakes")
                .disabled(isLoading || isForecasting || isFetchingAndForecasting)

                // MARK: - Forecast Acceptance

                Picker("Acceptance", selection: $acceptance) {
                    ForEach(ForecastAcceptance.allCases) { level in
                        Text(level.title).tag(level)
                    }
                }
                .pickerStyle(.menu)
                .tint(.blue)
                .help("Select the acceptance criteria for forecast results.")

                Button {
                    showAlleyaPanel = true
                } label: {
                    Image(systemName: "square.grid.3x3.fill")
                }
                .buttonStyle(.bordered)
                .help("Inspect the machine learning model, analysis, and results.")
                .accessibilityLabel("Machine learning details")
                .disabled(alleyaResult == nil)

                // MARK: - Activity Status

                if let automatonProgress {
                    ProgressView(value: automatonProgress)
                        .progressViewStyle(.linear)
                        .frame(width: 80)
                        .help("Running the cellular automaton: \(automatonProgress.formatted(.percent.precision(.fractionLength(0)))) complete.")
                        .accessibilityLabel("Cellular automaton progress")
                } else if isFetchingAndForecasting {
                    ProgressView()
                        .controlSize(.small)
                        .help("Fetching earthquake data and calculating the earthquake forecast.")
                } else if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .help("Loading earthquake data.")
                } else if isForecasting {
                    ProgressView()
                        .controlSize(.small)
                        .help("Calculating the earthquake forecast.")
                }

                if let statusMessage {
                    Text(statusMessage)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if let forecastMessage {
                    Text(forecastMessage)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if forecast != nil {
                    Text("\(futureZones.count) zones")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .help("Number of forecast zones generated.")
                }

                Spacer(minLength: 2)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
        }
        .environment(\.timeZone, BoiseTime.timeZone)
        .controlSize(.regular)
        .background(
            .regularMaterial,
            in: RoundedRectangle(cornerRadius: 10)
        )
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
                    selection = nil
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
                    selection = nil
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
            if let setting = zone.tectonicSetting {
                Text("Tectonic setting: \(setting)"
                    + (zone.maxMagnitude.map { " · max plausible M\($0.formatted(oneDecimal))" } ?? ""))
            }
            Text("Chance this is where North America's largest quake of the window occurs: "
                + zone.hostProbability.formatted(percent))
                .foregroundStyle(.secondary)
            Text("Leading explanation: \(zone.dominantMechanism.title) · "
                + "uncertainty \(zone.epistemicShare.formatted(percent)) epistemic")
                .foregroundStyle(.secondary)
            if let physics = zone.physics {
                ForEach(physics.lines, id: \.self) { line in
                    Text(line)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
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

    private func clearForecastState() {
        if case .zone = selection {
            selection = nil
        }
        forecast = nil
        alleyaResult = nil
        historyEvents = []
        // Remove the exported snapshot so the erased state can't still be shared.
        if let exportURL { try? FileManager.default.removeItem(at: exportURL) }
        exportURL = nil
        forecastMessage = nil
    }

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
        selection = nil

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

                // Stream progress from the engine actor back to the main actor for the progress bar.
                let (progressStream, progressContinuation) = AsyncStream.makeStream(
                    of: Double.self, bufferingPolicy: .bufferingNewest(1))
                automatonProgress = 0
                let progressTask = Task {
                    for await value in progressStream {
                        automatonProgress = value
                    }
                }
                let result = await Self.engine.run(events: events, historyStart: start, cutoff: cutoff) { value in
                    progressContinuation.yield(value)
                }
                progressContinuation.finish()
                await progressTask.value
                automatonProgress = nil
                historyEvents = events
                historyStart = start
                forecastCutoff = cutoff
                alleyaResult = result
                forecast = result.forecast
                exportURL = try? await Self.engine.exportFile(events: events, historyStart: start, cutoff: cutoff)
                if let forecast = result.forecast {
                    selection = .zone(forecast.bin)
                    // Clear the message so the live "N F zones" count (which follows the
                    // acceptance filter) is shown instead.
                    forecastMessage = nil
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

