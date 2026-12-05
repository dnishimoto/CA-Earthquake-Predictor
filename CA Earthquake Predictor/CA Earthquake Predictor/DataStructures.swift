//
//  File.swift
//  CA Earthquake Predictor
//
//  Created by David Nishimoto on 12/5/26.
//

import Foundation
import SceneKit
import SwiftUI

/// Minimum quake size offered in the filter dropdown.
enum QuakeSizeFilter: Double, CaseIterable, Identifiable {
    case m2_5 = 2.5, m3 = 3.0, m4 = 4.0, m4_5 = 4.5, m5 = 5.0, m6 = 6.0

    var id: Double { rawValue }
    var title: String { "M\(rawValue.formatted(.number.precision(.fractionLength(0...1))))+" }
}

/// Teardrop map-pin outline: a round head that tapers to a point at the bottom centre.
private struct PinShape: Shape {
    func path(in rect: CGRect) -> Path {
        let radius = rect.width / 2
        let center = CGPoint(x: rect.midX, y: rect.minY + radius)
        let tip = CGPoint(x: rect.midX, y: rect.maxY)
        // Angle (from straight down) at which the sides leave the head tangentially.
        let tangent = acos(min(1, radius / max(tip.y - center.y, radius)))

        var path = Path()
        path.move(to: tip)
        path.addArc(center: center, radius: radius,
                    startAngle: .radians(.pi / 2 + tangent),
                    endAngle: .radians(.pi / 2 - tangent),
                    clockwise: false)
        path.closeSubpath()
        return path
    }
}

/// Acceptance threshold for future predictions: a zone becomes an F pin when its chance of an
/// M4.5+ quake within 30 days is greater than this.
enum ForecastAcceptance: Double, CaseIterable, Identifiable {
    case p10 = 0.10, p25 = 0.25, p50 = 0.50, p75 = 0.75, p90 = 0.90

    var id: Double { rawValue }
    var title: String { "> \(rawValue.formatted(.percent.precision(.fractionLength(0))))" }
}

/// Classic teardrop map pin for an observed quake, colored by size.
struct QuakePin: View {
    let color: Color

    var body: some View {
        PinShape()
            .fill(color)
            .overlay(PinShape().stroke(.black.opacity(0.45), lineWidth: 1))
            .overlay(alignment: .top) {
                Circle()
                    .fill(.white)
                    .frame(width: 6, height: 6)
                    .padding(.top, 5)
            }
            .frame(width: 16, height: 24)
            .shadow(color: .black.opacity(0.35), radius: 1, y: 1)
    }
}

/// Blue teardrop "F" pin marking a predicted future stress zone. Higher-probability zones draw larger.
struct ForecastPin: View {
    let magnitude: Double
    /// P(M4.5+ within 30 days) for the zone.
    let probability: Double

    var body: some View {
        let width = 26 + 12 * min(max(probability, 0), 1)
        VStack(spacing: 2) {
            Text("M\(magnitude.formatted(.number.precision(.fractionLength(1))))")
                .font(.caption2.bold())
                .foregroundStyle(.white)
                .padding(.horizontal, 4)
                .background(.blue, in: .capsule)
            PinShape()
                .fill(.blue)
                .overlay(PinShape().stroke(.white, lineWidth: 2))
                .overlay(alignment: .top) {
                    Text("F")
                        .font(.headline.bold())
                        .foregroundStyle(.white)
                        .frame(width: width, height: width)
                }
                .frame(width: width, height: width * 1.45)
        }
        .shadow(color: .black.opacity(0.4), radius: 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Forecast zone, magnitude \(magnitude.formatted(.number.precision(.fractionLength(1))))")
    }
}

#Preview("Pins") {
    HStack(alignment: .bottom, spacing: 24) {
        QuakePin(color: .yellow)
        QuakePin(color: .red)
        ForecastPin(magnitude: 5.2, probability: 0.4)
    }
    .padding()
    .background(.gray.opacity(0.3))
}

