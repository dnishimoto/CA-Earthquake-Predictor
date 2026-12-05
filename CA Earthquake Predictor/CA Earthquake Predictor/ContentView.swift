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

    private let client = USGSEarthquakeClient(minMagnitude: 2.5)

    private var selectedQuake: Earthquake? {
        quakes.first { $0.id == selectedID }
    }

    var body: some View {
        Map(position: $position, selection: $selectedID) {
            ForEach(quakes) { quake in
                Marker(
                    "M\(quake.magnitude.formatted(.number.precision(.fractionLength(1))))",
                    systemImage: "mappin",
                    coordinate: quake.coordinate
                )
                .tint(color(for: quake.magnitude))
                .tag(quake.id)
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
                Button {
                    fetch()
                } label: {
                    Label("Fetch M2.5+ Quakes", systemImage: "arrow.down.circle")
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

        loadTask = Task {
            defer { isLoading = false }
            do {
                let result = try await client.fetchEarthquakes(start: start, end: end)
                quakes = result
                statusMessage = result.isEmpty
                    ? "No events returned for the specified range."
                    : "\(result.count.formatted()) events"
            } catch is CancellationError {
                // A newer fetch replaced this one.
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }

    /// Quakes at or above this magnitude are shown as large (red); below it as small (yellow).
    private static let largeQuakeMagnitude = 4.5

    private func color(for magnitude: Double) -> Color {
        magnitude >= Self.largeQuakeMagnitude ? .red : .yellow
    }
}

#Preview {
    ContentView()
}
