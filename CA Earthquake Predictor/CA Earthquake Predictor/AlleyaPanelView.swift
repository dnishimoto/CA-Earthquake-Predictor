//
//  AlleyaPanelView.swift
//  CA Earthquake Predictor
//
//  Inspector for Alleya ML: the live 100 × 100 grid, evaluation metrics,
//  the forecast log with validated outcomes, and the stage-ablation study.
//

import SwiftUI

struct AlleyaPanelView: View {
    let result: AlleyaRunResult
    let engine: AlleyaEngine
    let historyEvents: [Earthquake]
    let historyStart: Date
    let cutoff: Date

    @Environment(\.dismiss) private var dismiss
    @State private var ablation: [AblationResult] = []
    @State private var isRunningAblation = false
    @State private var confirmReset = false

    var body: some View {
        NavigationStack {
            List {
                Section("Cellular grid (100 × 100)") {
                    AlleyaGridCanvas(activations: result.activations)
                        .aspectRatio(1, contentMode: .fit)
                        .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    ForEach(AlleyaStage.allCases) { stage in
                        HStack {
                            Circle().fill(AlleyaGridCanvas.color(for: stage)).frame(width: 10, height: 10)
                            Text(stage.title)
                            Spacer()
                            Text("\(stage.cellCount.formatted()) cells")
                                .foregroundStyle(.secondary)
                        }
                        .font(.footnote)
                    }
                }

                Section("Walk-forward evaluation") {
                    MetricsRows(metrics: result.metrics)
                }

                Section("Pipeline log") {
                    ForEach(Array(result.log.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.footnote)
                    }
                }

                Section("Forecast log") {
                    ForEach(result.forecastLog.reversed()) { forecast in
                        ForecastLogRow(forecast: forecast)
                    }
                }

                Section {
                    Button {
                        runAblation()
                    } label: {
                        HStack {
                            Label("Run ablation study", systemImage: "square.split.2x2")
                            if isRunningAblation {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isRunningAblation)
                    ForEach(ablation) { variant in
                        DisclosureGroup(variant.name) {
                            MetricsRows(metrics: variant.metrics)
                        }
                    }
                } header: {
                    Text("Ablation")
                } footer: {
                    Text("Each variant starts from a fresh state and uses the same data, 30-day temporal splits and random seed.")
                }

                Section {
                    Button("Reset learned state", role: .destructive) {
                        confirmReset = true
                    }
                }
            }
            .navigationTitle("Alleya ML")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog("Erase everything Alleya has learned?", isPresented: $confirmReset,
                                titleVisibility: .visible) {
                Button("Reset", role: .destructive) {
                    Task { await engine.reset() }
                }
            }
        }
    }

    private func runAblation() {
        isRunningAblation = true
        Task {
            ablation = await engine.runAblation(events: historyEvents, historyStart: historyStart, cutoff: cutoff)
            isRunningAblation = false
        }
    }
}

// MARK: - Grid

struct AlleyaGridCanvas: View {
    let activations: [Double]

    static func color(for stage: AlleyaStage) -> Color {
        Color(hue: Double(stage.rawValue) / Double(AlleyaStage.allCases.count), saturation: 0.75, brightness: 0.9)
    }

    var body: some View {
        Canvas { context, size in
            let side = AlleyaGrid.side
            let cell = min(size.width, size.height) / CGFloat(side)
            for stage in AlleyaStage.allCases {
                let color = Self.color(for: stage)
                for index in stage.cellRange where index < activations.count {
                    let rect = CGRect(x: CGFloat(index % side) * cell, y: CGFloat(index / side) * cell,
                                      width: cell, height: cell)
                    context.fill(Path(rect), with: .color(color.opacity(0.1 + 0.9 * activations[index])))
                }
            }
        }
        .accessibilityLabel("Alleya cellular grid activity")
    }
}

// MARK: - Rows

private struct MetricsRows: View {
    let metrics: AlleyaMetrics

    var body: some View {
        row("Validated 30-day cycles", Double(metrics.cycles), digits: 0)
        row("Magnitude MAE", metrics.magnitudeMAE)
        row("Magnitude RMSE", metrics.magnitudeRMSE)
        row("Mean location error (km)", metrics.meanDistanceKm, digits: 0)
        row("Location hit rate", metrics.hostHitRate)
        row("Location NLL", metrics.hostNLL)
        row("Joint NLL (top 2 locations)", metrics.jointNLL)
        row("CRPS (regional max magnitude)", metrics.crps)
        row("Brier score (M4.5+)", metrics.brier, digits: 3)
        row("Calibration error (ECE)", metrics.calibrationError, digits: 3)
        row("90% interval coverage", metrics.intervalCoverage)
        row("Mean interval width", metrics.intervalWidth)
        row("Adaptation gain (MAE early − late)", metrics.adaptationGain)
        row("Processing time (s)", metrics.processingSeconds, digits: 1)
        row("Memory (KB)", Double(metrics.memoryBytes) / 1024, digits: 0)
    }

    private func row(_ title: String, _ value: Double, digits: Int = 2) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value.isFinite ? value.formatted(.number.precision(.fractionLength(digits))) : "—")
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .font(.footnote)
    }
}

private struct ForecastLogRow: View {
    let forecast: AlleyaForecast

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(forecast.windowStart.formatted(date: .abbreviated, time: .omitted)) – "
                + "\(forecast.windowEnd.formatted(date: .abbreviated, time: .omitted))")
                .font(.subheadline.bold())
            Text("Forecast M\(forecast.magnitude.formatted(.number.precision(.fractionLength(1)))) at "
                + "\(forecast.latitude.formatted(.number.precision(.fractionLength(1)))), "
                + "\(forecast.longitude.formatted(.number.precision(.fractionLength(1))))")
                .font(.footnote)
            if let outcome = forecast.outcome {
                Text(outcomeText(outcome))
                    .font(.footnote)
                    .foregroundStyle(outcome.hostHit ? .green : .orange)
            } else {
                Text("Awaiting outcome")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func outcomeText(_ outcome: CycleRecord) -> String {
        guard let observed = outcome.observedLargest else { return "No M2.5+ events observed" }
        var text = "Observed largest M\(observed.formatted(.number.precision(.fractionLength(1))))"
        if let km = outcome.distanceKm { text += ", \(Int(km)) km away" }
        return text + (outcome.hostHit ? " — location hit" : " — location miss")
    }
}
