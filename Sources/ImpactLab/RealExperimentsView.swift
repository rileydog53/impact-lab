import SwiftUI
import ImpactPhysics

/// The lab next to published experiments. Three things stay apart on every card: what was measured (a paper),
/// what the lab computed (the solver), and how far the two are from each other, with the likely reasons.
struct RealExperimentsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Real experiments").font(.system(size: 26, weight: .semibold))
                Text("Published tests, with what was measured next to what the lab computes. A gap is shown, not hidden. The lab is a flat 2D slice, so round tests (rods, balls, discs) are good for trends, not exact numbers.")
                    .font(.callout).foregroundStyle(assemblyInk.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
                ForEach(RealExperimentLibrary.all) { RealExperimentCard(experiment: $0) }
            }
            .padding(20).frame(maxWidth: 900, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(assemblyInk)
    }
}

private struct RealExperimentCard: View {
    let experiment: RealExperiment

    private var result: RealExperimentResult? { RealExperimentResults.recorded[experiment.id] }

    private func number(_ value: Double) -> String {
        value >= 100 ? String(format: "%.0f", value) : String(format: "%.3g", value)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(experiment.title).font(.headline)
                Spacer()
                badge
            }
            Text(experiment.setup).font(.callout)
            line("Measured", experiment.measuredText)
            if let result {
                line("Lab computed", "\(number(result.simulatedValue)) \(experiment.unit) (mesh \(result.mesh), recorded \(result.recorded))")
                line("Gap", result.note)
            } else if let why = experiment.notRunReason {
                line("Lab computed", "Not run yet. \(why)")
            } else {
                line("Lab computed", "Not recorded in this build yet.")
            }
            line("What the lab runs", experiment.labSetup)
            Text("\(experiment.fit.rawValue) · \(experiment.source)")
                .font(.caption).foregroundStyle(assemblyInk.opacity(0.6))
                .hoverHelp("How well this real test fits a flat 2D model, and where the number comes from.")
        }
        .padding(14)
        .background(assemblyPanel, in: RoundedRectangle(cornerRadius: 10))
    }

    private var badge: some View {
        let text: String, color: Color
        if let result, let verdict = result.verdict(for: experiment) {
            text = verdict.rawValue
            color = verdict == .close ? assemblyMint : assemblyAmber
        } else {
            text = result == nil ? "Not run yet" : "Compared in words"
            color = assemblyInk.opacity(0.5)
        }
        return Text(text).font(.caption.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .overlay(Capsule().stroke(color)).foregroundStyle(color)
    }

    private func line(_ label: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(assemblyInk.opacity(0.65)).frame(width: 110, alignment: .leading)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }
}
