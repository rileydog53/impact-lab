import ImpactPhysics
import SwiftUI

/// Plain-words list of what differs between the setups of two runs, so the comparison says what was changed and
/// not only what moved. Reads the two scenes; it computes nothing about the physics.
enum RunDifferences {
    static func describe(_ first: AssemblyScene, _ second: AssemblyScene) -> [String] {
        var lines: [String] = []
        let secondByID = Dictionary(second.parts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for a in first.parts {
            guard let b = secondByID[a.id] else { lines.append("\(a.name) is only in the first run"); continue }
            lines += changes(a, b)
        }
        let firstIDs = Set(first.parts.map(\.id))
        for b in second.parts where !firstIDs.contains(b.id) { lines.append("\(b.name) is only in the second run") }
        if first.duration != second.duration {
            lines.append(String(format: "Run length: %.4g ms → %.4g ms", first.duration * 1000, second.duration * 1000))
        }
        if first.gravity != second.gravity {
            lines.append("Gravity: \(gravityWords(first.gravity)) → \(gravityWords(second.gravity))")
        }
        if first.resolution != second.resolution { lines.append("Mesh: \(first.resolution.label) → \(second.resolution.label)") }
        return lines
    }

    /// One short line for the top of a comparison, or nil when the setups match.
    static func summary(_ first: AssemblyScene, _ second: AssemblyScene, limit: Int = 4) -> String? {
        let lines = describe(first, second)
        guard !lines.isEmpty else { return nil }
        let shown = lines.prefix(limit).joined(separator: "; ")
        return lines.count > limit ? shown + "; and \(lines.count - limit) more" : shown
    }

    private static func changes(_ a: AssemblyPart, _ b: AssemblyPart) -> [String] {
        var out: [String] = []
        let name = b.name
        let speedA = hypot(a.velocity.x, a.velocity.y), speedB = hypot(b.velocity.x, b.velocity.y)
        if abs(speedA - speedB) > 1e-9 * max(1, speedA) { out.append("\(name): speed \(number(speedA)) → \(number(speedB)) m/s") }
        else if a.velocity != b.velocity { out.append("\(name): direction of travel changed") }
        let materialA = a.material.provenance?.name ?? "typed-in numbers", materialB = b.material.provenance?.name ?? "typed-in numbers"
        if materialA != materialB { out.append("\(name): material \(materialA) → \(materialB)") }
        else if a.material != b.material || a.plasticity != b.plasticity { out.append("\(name): material numbers changed") }
        if a.size != b.size {
            out.append("\(name): size \(number(a.size.x * 1000)) × \(number(a.size.y * 1000)) mm → \(number(b.size.x * 1000)) × \(number(b.size.y * 1000)) mm")
        }
        if a.center != b.center || a.angle != b.angle { out.append("\(name): moved or turned") }
        if a.support != b.support || Set(a.clampEdges) != Set(b.clampEdges) {
            out.append("\(name): held \(holdWords(a)) → \(holdWords(b))")
        }
        if a.refinement != b.refinement { out.append("\(name): finer or coarser mesh") }
        if a.fracture != b.fracture { out.append("\(name): cracking settings changed") }
        return out
    }

    private static func holdWords(_ part: AssemblyPart) -> String {
        guard let support = part.support else { return "free" }
        if support.isFixture { return "fixed support" }
        let edges = part.clampEdges.map { edge -> String in
            switch edge {
            case .clampLeft: "left"
            case .clampRight: "right"
            case .clampBottom: "bottom"
            case .clampTop: "top"
            case .fixed: "all"
            }
        }
        return "clamped on the " + edges.joined(separator: ", ")
    }

    private static func gravityWords(_ value: Double?) -> String { value.map { number($0) + " m/s²" } ?? "off" }
    private static func number(_ value: Double) -> String { String(format: "%.4g", value) }
}

/// A finished run's handle for the run pickers.
struct RunChoice: Identifiable {
    let index: Int
    let run: AssemblyComparison
    var id: Int { index }
    var title: String { run.displayName + (run.details.isEmpty ? "" : " · " + run.details) }
}

/// Step one of comparing: pick two of this session's finished runs, see what differs between their setups, then
/// look at them together. Replaces the old Pin, History and reference steps.
struct ChooseRunsSheet: View {
    let runs: [AssemblyComparison]
    let comparison: (AssemblyComparison, AssemblyComparison) -> AnyView
    @Environment(\.dismiss) private var dismiss
    @State private var firstIndex: Int
    @State private var secondIndex: Int
    @State private var showing = false

    init(runs: [AssemblyComparison], comparison: @escaping (AssemblyComparison, AssemblyComparison) -> AnyView) {
        self.runs = runs
        self.comparison = comparison
        _secondIndex = State(initialValue: max(0, runs.count - 1))
        _firstIndex = State(initialValue: max(0, runs.count - 2))
    }

    private var choices: [RunChoice] { runs.enumerated().map { RunChoice(index: $0, run: $1) } }

    var body: some View {
        if showing {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Button("‹ Pick Other Runs") { showing = false }
                    Spacer()
                }
                .padding([.top, .horizontal], 14)
                comparison(runs[firstIndex], runs[secondIndex])
            }
        } else {
            picker
        }
    }

    private var picker: some View {
        let first = runs[firstIndex], second = runs[secondIndex]
        let differences = RunDifferences.describe(first.scene, second.scene)
        return VStack(alignment: .leading, spacing: 14) {
            Text("Compare two runs").font(.title2.weight(.semibold))
            Text("Pick any two runs you have calculated in this window. Nothing is lost when you compare; each run keeps its own result.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Picker("First run", selection: $firstIndex) {
                ForEach(choices.reversed()) { Text($0.title).tag($0.index) }
            }
            Picker("Second run", selection: $secondIndex) {
                ForEach(choices.reversed()) { Text($0.title).tag($0.index) }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("What is different in the setups").font(.subheadline.weight(.medium))
                if firstIndex == secondIndex {
                    Text("These are the same run. Pick two different runs.").foregroundStyle(assemblyAmber)
                } else if differences.isEmpty {
                    Text("Nothing you set is different. Any difference in the results comes from the calculation itself.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(differences.prefix(8), id: \.self) { Text("• " + $0) }
                    if differences.count > 8 { Text("…and \(differences.count - 8) more").foregroundStyle(.secondary) }
                }
            }
            .font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Compare") { showing = true }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(firstIndex == secondIndex)
            }
        }
        .padding(22)
        .frame(width: 560)
    }
}
