//
//  MetricsRow.swift
//  CA Earthquake Predictor
//
//  Created by David Nishimoto on 12/5/26.
//

import Foundation
import SceneKit
import SwiftUI

// MARK: - Rows

struct MetricsRows: View {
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

