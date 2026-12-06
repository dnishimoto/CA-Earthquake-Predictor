//
//  AboutView.swift
//  CA Earthquake Predictor
//
//  Explains, by analogy, how the Alleya ML earthquake forecasting pipeline works.
//  Styled as a geology field-guide brochure.
//

import SwiftUI

// MARK: - Brochure palette

private enum Geo {
    static let parchment = Color(red: 0.96, green: 0.93, blue: 0.86)
    static let sandstone = Color(red: 0.84, green: 0.70, blue: 0.50)
    static let rust      = Color(red: 0.70, green: 0.35, blue: 0.20)
    static let basalt    = Color(red: 0.17, green: 0.17, blue: 0.19)
    static let moss      = Color(red: 0.33, green: 0.42, blue: 0.28)
    static let slate     = Color(red: 0.30, green: 0.36, blue: 0.42)

    static func heading(_ size: CGFloat) -> Font {
        .system(size: size, weight: .bold, design: .serif)
    }
}

/// One step of the pipeline, told twice: once as an analogy and once as what the app really does.
private struct PipelineStep: Identifiable {
    var id: String { title }
    let number: String
    let title: String
    let systemImage: String
    let analogy: String
    let reality: String
    let stratum: Color
}

/// Wavy contour-line divider reminiscent of a topographic map.
private struct ContourLine: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let midY = rect.midY
        p.move(to: CGPoint(x: 0, y: midY))
        var x: CGFloat = 0
        let step: CGFloat = 20
        var up = true
        while x < rect.width {
            p.addQuadCurve(
                to: CGPoint(x: x + step, y: midY),
                control: CGPoint(x: x + step / 2, y: midY + (up ? -6 : 6))
            )
            x += step
            up.toggle()
        }
        return p
    }
}

private struct ContourDivider: View {
    var body: some View {
        VStack(spacing: 2) {
            ContourLine().stroke(Geo.sandstone, lineWidth: 1.2)
            ContourLine().stroke(Geo.sandstone.opacity(0.6), lineWidth: 1)
                .offset(x: 8)
            ContourLine().stroke(Geo.sandstone.opacity(0.3), lineWidth: 0.8)
                .offset(x: 16)
        }
        .frame(height: 18)
        .clipped()
        .accessibilityHidden(true)
    }
}

struct AboutView: View {
    @Environment(\.dismiss) private var dismiss

    /// The pipeline told as a popcorn pot watched by a team of kitchen specialists.
    private let steps: [PipelineStep] = [
        PipelineStep(
            number: "1",
            title: "Perception — the spotter",
            systemImage: "eye",
            analogy: "Someone watches the pot and writes down every pop: where it happened, how loud it was, and when. They ignore echoes (duplicates) and anything outside the pot, and they flag patches of the pot that are popping much more than usual.",
            reality: "A year of USGS M2.5+ quakes is sorted into 3° map squares. Each square gets counts, sizes, released strain, and an \"is this unusual?\" score compared with its own history.",
            stratum: Color(red: 0.86, green: 0.75, blue: 0.55)
        ),
        PipelineStep(
            number: "2",
            title: "Relationships — the pattern noticer",
            systemImage: "point.3.connected.trianglepath.dotted",
            analogy: "This specialist notices that when the left side of the pot gets busy, the middle often gets busy a few seconds later. Each hunch is tested on the next round; hunches that keep failing are thrown away and replaced with new ones.",
            reality: "Links between nearby and distant squares are scored on whether activity in one predicts activity in the other a month later. Reliable links become \"predictive\"; unreliable ones are retired.",
            stratum: Color(red: 0.80, green: 0.62, blue: 0.42)
        ),
        PipelineStep(
            number: "3",
            title: "Memory — the cook's notebook",
            systemImage: "book.closed",
            analogy: "An experienced cook remembers, \"The last time the pot looked like this, here's what happened.\" Bad calls are remembered longest so they aren't repeated.",
            reality: "Past forecasts are stored as episodes. For each square, the most similar past situations are recalled to correct for consistent over- or under-prediction.",
            stratum: Color(red: 0.72, green: 0.50, blue: 0.34)
        ),
        PipelineStep(
            number: "4",
            title: "Hypotheses — the debate team",
            systemImage: "bubble.left.and.bubble.right",
            analogy: "Four people argue about why kernels pop: \"It's just the steady heat\" (background), \"One pop sets off its neighbors\" (aftershocks), \"Heat is spreading over from the next patch\" (migration), and \"That quiet corner is overdue\" (quiescence). Whoever has been right more often gets more say.",
            reality: "Each square gets four competing rate models. Their weights are updated with Bayesian evidence after every validated month, so the best explanation for each place wins out over time.",
            stratum: Color(red: 0.62, green: 0.42, blue: 0.30)
        ),
        PipelineStep(
            number: "★",
            title: "Physics — knowing the stove",
            systemImage: "flame",
            analogy: "Kernels sitting right over the burner pop more, and a big pop jostles the kernels around it. Knowing where the burner is keeps the team from guessing blindly.",
            reality: "Mapped faults, subduction zones and volcanic fields, ETAS aftershock cascades, Coulomb stress transfer, slow slip and fluid sources raise or lower each square's expected rate and cap its largest plausible magnitude.",
            stratum: Geo.rust
        ),
        PipelineStep(
            number: "5",
            title: "Simulation — rehearsing the future",
            systemImage: "dice",
            analogy: "Instead of making one guess, the team plays out the next 30 seconds a thousand different ways, rolling dice for which explanation is right each time.",
            reality: "1,000+ random 30-day futures are simulated. Each one draws an event count and the largest magnitude for every square, respecting physical limits.",
            stratum: Geo.moss
        ),
        PipelineStep(
            number: "6",
            title: "Probability — the bookmaker",
            systemImage: "percent",
            analogy: "Tally the rehearsals: \"In 620 of 1,000 runs the biggest pop came from this spot.\" That tally becomes the odds.",
            reality: "Simulations are turned into P(M4.5+) at 7, 14 and 30 days, a median magnitude with a 90% interval, and the chance each square hosts the region's largest quake. These become the blue F pins.",
            stratum: Color(red: 0.40, green: 0.48, blue: 0.40)
        ),
        PipelineStep(
            number: "7",
            title: "Validation — the scorekeeper",
            systemImage: "checkmark.seal",
            analogy: "After the 30 seconds are up, compare the predictions with what really popped and hand out praise and blame to every specialist.",
            reality: "Forecasts are scored once their window closes (location hit, magnitude error, Brier score, calibration). The feedback updates every stage — the app learns walk-forward and never peeks at the future.",
            stratum: Geo.slate
        ),
        PipelineStep(
            number: "8",
            title: "Coordination — the head chef",
            systemImage: "person.3",
            analogy: "The head chef decides where to focus attention and, when the call is close, says \"run more rehearsals before we decide.\"",
            reality: "Coordination picks which squares get full analysis and triggers an extra simulation batch when the leading locations are nearly tied.",
            stratum: Geo.basalt
        )
    ]

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        hero
                            .id(Section.top)
                        VStack(alignment: .leading, spacing: 22) {
                            introduction
                            ContourDivider()
                            sectionHeader("Field Guide: The Eight Specialists",
                                          subtitle: "Cross-section of the forecasting pipeline")
                            ForEach(steps) { step in
                                stepCard(step)
                                    .id(Section.step(step.id))
                            }
                            ContourDivider()
                            mapLegend
                                .id(Section.mapKey)
                            disclaimer
                                .id(Section.disclaimer)
                        }
                        .padding(.horizontal)
                        .padding(.bottom, 24)
                    }
                }
                .background(Geo.parchment.ignoresSafeArea())
                .navigationTitle("How It Works")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(Geo.parchment, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        sectionMenu(proxy: proxy)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .tint(Geo.rust)
                    }
                }
            }
        }
    }

    // MARK: - Section navigation

    /// Scroll targets for the toolbar's jump-to-section menu.
    private enum Section: Hashable {
        case top
        case step(String)
        case mapKey
        case disclaimer
    }

    private func sectionMenu(proxy: ScrollViewProxy) -> some View {
        Menu {
            Button("Top", systemImage: "arrow.up.to.line") {
                scroll(to: .top, with: proxy)
            }
            Divider()
            ForEach(steps) { step in
                Button(step.title, systemImage: step.systemImage) {
                    scroll(to: .step(step.id), with: proxy)
                }
            }
            Divider()
            Button("Map Key", systemImage: "map") {
                scroll(to: .mapKey, with: proxy)
            }
            Button("Disclaimer", systemImage: "exclamationmark.triangle") {
                scroll(to: .disclaimer, with: proxy)
            }
        } label: {
            Image(systemName: "info.circle")
        }
        .tint(Geo.rust)
        .help("Jump to a section of the guide.")
        .accessibilityLabel("Sections")
    }

    private func scroll(to section: Section, with proxy: ScrollViewProxy) {
        withAnimation {
            proxy.scrollTo(section, anchor: .top)
        }
    }

    // MARK: - Sections

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            Image("earthquake")
                .resizable()
                .scaledToFill()
                .frame(height: 220)
                .clipped()
            LinearGradient(
                colors: [.clear, Geo.basalt.opacity(0.85)],
                startPoint: .center,
                endPoint: .bottom
            )
            VStack(alignment: .leading, spacing: 4) {
                Text("GEOLOGY FIELD GUIDE")
                    .font(.caption.weight(.semibold))
                    .tracking(3)
                    .foregroundStyle(Geo.sandstone)
                Text("Reading the Restless Crust")
                    .font(Geo.heading(28))
                    .foregroundStyle(.white)
            }
            .padding()
        }
        .frame(height: 220)
        .clipped()
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("CA Earthquake Predictor")
                .font(Geo.heading(24))
                .foregroundStyle(Geo.basalt)
            Text("The Earth's crust is like a pot of popcorn on a stove. You can't say exactly which kernel will pop next, but by watching where and how often kernels have been popping, and knowing where the burner is hottest, you can make good odds about where the next big pop will be.")
                .foregroundStyle(Geo.basalt)
         
        }
    }

    private func sectionHeader(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(.caption.weight(.bold))
                .tracking(2)
                .foregroundStyle(Geo.rust)
            Text(subtitle)
                .font(Geo.heading(20))
                .foregroundStyle(Geo.basalt)
        }
    }

    private func stepCard(_ step: PipelineStep) -> some View {
        HStack(alignment: .top, spacing: 0) {
            // Rock-strata band on the left edge
            Rectangle()
                .fill(step.stratum)
                .frame(width: 10)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text(step.number)
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(step.stratum, in: .circle)
                    Label(step.title, systemImage: step.systemImage)
                        .font(Geo.heading(17))
                        .foregroundStyle(Geo.basalt)
                }
                Text(step.analogy)
                    .foregroundStyle(Geo.basalt)

                VStack(alignment: .leading, spacing: 4) {
                    Text("SPECIMEN NOTES — IN THE APP")
                        .font(.caption2.weight(.bold))
                        .tracking(1.5)
                        .foregroundStyle(step.stratum)
                    Text(step.reality)
                        .font(.subheadline)
                        .foregroundStyle(Geo.slate)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Geo.sandstone.opacity(0.18), in: .rect(cornerRadius: 8))
            }
            .padding()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.7))
        .clipShape(.rect(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Geo.sandstone.opacity(0.6), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.08), radius: 3, y: 2)
    }

    private var mapLegend: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("Map Key", subtitle: "Reading the map")
            VStack(alignment: .leading, spacing: 10) {
                legendRow(color: .yellow, text: "Yellow pins — quakes below M4.5 (small pops).")
                legendRow(color: .red, text: "Red pins — quakes of M4.5 or larger (loud pops).")
                legendRow(color: .orange, text: "Orange circles — where strain was released in the last 30 days (the hot spots in the pot).")
                legendRow(color: .blue, text: "Blue F pins — places where the next 30 days are forecast to be busiest, filtered by your acceptance level.")
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.7), in: .rect(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Geo.basalt.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [5, 3]))
            )
        }
    }

    private func legendRow(color: Color, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle()
                .fill(color)
                .overlay(Circle().stroke(Geo.basalt.opacity(0.5), lineWidth: 0.5))
                .frame(width: 12, height: 12)
            Text(text)
                .foregroundStyle(Geo.basalt)
        }
    }

    private var disclaimer: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(Geo.rust)
            Text("This is an experimental statistical forecast, not an official earthquake prediction. Like popcorn, the crust keeps surprises — always follow guidance from USGS and local emergency services.")
                .font(.footnote)
                .foregroundStyle(Geo.slate)
        }
        .padding()
        .background(Geo.rust.opacity(0.1), in: .rect(cornerRadius: 10))
    }
}

#Preview {
    AboutView()
}
