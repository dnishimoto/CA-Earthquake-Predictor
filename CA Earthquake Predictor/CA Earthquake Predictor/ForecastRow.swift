//
//  ForecastRow.swift
//  CA Earthquake Predictor
//
//  Created by David Nishimoto on 12/5/26.
//

import Foundation
import SceneKit
import SwiftUI

struct ForecastLogRow: View {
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
