//
//  AlleyaPanelView.swift
//  CA Earthquake Predictor
//
//  Inspector for Alleya ML: the live 100 × 100 grid, evaluation metrics,
//  the forecast log with validated outcomes, and the stage-ablation study.
//

import SwiftUI
import SceneKit
import SwiftUI


struct AlleyaPanelView: View {
    let result: AlleyaRunResult
    let engine: AlleyaEngine
    let historyEvents: [Earthquake]
    let historyStart: Date
    let cutoff: Date
    var onReset: (() -> Void)? = nil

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
                    Task {
                        await engine.reset()
                        ablation = []
                        onReset?()
                        dismiss()
                    }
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

