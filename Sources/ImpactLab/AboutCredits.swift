import ImpactPhysics
import SwiftUI

/// Which build this is, so a test report can name it (Joseph, 2026-11-26: he needs a build ID he can see inside
/// the app). The bundle step writes "<date> <commit>" into CFBundleVersion; a plain `swift run` has none.
enum BuildInfo {
    static var label: String {
        let version = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        guard let version, !version.isEmpty, version != "1" else { return "development build" }
        return version
    }
}

/// Credits and licences, kept out of the experiment controls (Joseph, 2026-11-26: attribution was more prominent
/// than explanations of the controls). Opened from Help > Credits and Licences.
struct CreditsView: View {
    private let credits: [(String, String)] = [
        ("Clipper2 (polygon Cut and Join)",
         "By Angus Johnson, release 2.0.1, used unmodified under the Boost Software License 1.0. Used only by Cut and Join in the geometry editor, not by the mesher or the calculation."),
        ("Quality triangle mesher (outline bodies)",
         "Written for Impact Lab from the published methods: J. Ruppert, “A Delaunay Refinement Algorithm for Quality 2-Dimensional Mesh Generation”, Journal of Algorithms 18 (1995); J. R. Shewchuk, “Delaunay Refinement Algorithms for Triangular Mesh Generation”, Computational Geometry 22 (2002); Bowyer (1981) and Watson (1981) point insertion. No code copied from another mesher."),
        ("Shock smoothing usual values",
         "The usual values 0.06 (gentle) and 1.2 (strong) for artificial bulk viscosity are the defaults documented in the Abaqus/Explicit manual (Dassault Systèmes)."),
        ("Heat softening and fast-loading strength (metals)",
         "G. R. Johnson and W. H. Cook, “A constitutive model and data for metals subjected to large strains, high strain rates and high temperatures”, Proceedings of the 7th International Symposium on Ballistics (1983). Copper constants repeated in S. Banerjee, “Simulation of Taylor impact tests (copper)”, Int. J. Impact Engineering 32 (2005), with room temperature 294 K. Steel uses Johnson and Cook's 1006 steel constants for A36 and 1045 (estimated). 6061-T6 aluminium uses the widely repeated Lesuer fit (m 1.34, C 0.002), read from secondary sources only (estimated). Metals with no constants of their own use a typical value, m 1.0 and C 0.02, inside the range Johnson and Cook report (estimated). The reference strain rate (1/s), the 3% strength left past melting and the heat share (the model's own split of bending work into stored hardening and heat) are Impact Lab choices, not from those papers. Copper's heat share is 0.6, the middle of 0.5 to 0.7 measured for polycrystalline copper at high loading rates by D. Rittel et al., Acta Materialia 60 (2012) 3719; other metals use the classic 0.9 (Taylor and Quinney)."),
        ("Tearing energy (metals that tear)",
         "Each new bit of torn crack costs a fixed energy per square metre, the cohesive idea of A. Hillerborg, M. Modéer and P.-E. Petersson, Cement and Concrete Research 6 (1976) 773. Most metals use a placeholder of 10 kJ/m² (a guess, inside the range from the old rule to the metal's fracture toughness); 7075-T6 aluminium uses 7.8 kJ/m², worked out from its fracture toughness on MatWeb (one source). Where a tear starts comes from G. R. Johnson and W. H. Cook, Engineering Fracture Mechanics 21 (1985) 31."),
        ("Friction between bodies",
         "Typical dry sliding values for each kind of material pair (for example steel on steel 0.4, copper on steel 0.36, aluminium on steel 0.47, glass on glass 0.4), from the table in the Wikipedia article “Friction” (read 2026-12-06), cross-checked against Engineering ToolBox, “Friction – Coefficients for Common Materials and Surfaces”. Friction falls as sliding gets faster, the trend measured by J. Philippon, G. Sutter and A. Molinari, “An experimental study of friction at high sliding velocities”, Wear 257 (2004); how far and how fast it falls (to a quarter, over about 30 m/s) is an Impact Lab estimate. The limit at the softer metal's shear strength is the usual sticking-friction rule."),
        ("Contact at fast hits",
         "The contact between bodies stiffens with the closing speed, sized from the impact pressure of the two materials (their wave impedances). An Impact Lab rule, calibrated on the copper tearing example; a numerical choice, not a material property."),
        ("Freshwater ice values",
         "Ice in the job examples uses values from the CRC Handbook of Chemistry and Physics (Harvey), M. Leppäranta, Mechanics of Lake Ice (2023) section 5.2.1, L. W. Gold, Engineering Properties of Fresh-Water Ice, Journal of Glaciology (1977), and H. T. Liu and K. J. Miller, Fracture toughness of fresh-water ice, Journal of Glaciology 22 (1979). Strength and toughness are rough ranges; the full table is in research/ice-values/ICE_VALUES.md."),
        ("Material values",
         "Each Material Library entry names its own source (for example MatWeb, the Copper Development Association, Outokumpu, Pilkington, AGC and ACP Composites data sheets) with a link, shown when you pick the material."),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Impact Lab").font(.title2.weight(.semibold))
                Text("Matter in slow motion").foregroundStyle(.secondary)
                Text("Build \(BuildInfo.label)").font(.callout.monospaced())
                    .textSelection(.enabled)
                    .accessibilityIdentifier("build-id")
                Divider()
                Text("Credits and licences").font(.headline)
                ForEach(credits, id: \.0) { name, text in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).fontWeight(.medium)
                        Text(text).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 520, height: 520)
    }
}

/// The run history files (see RunLog) opened from the Help menu.
enum RunHistoryFiles {
    /// The log folder is created if nothing has been logged yet, so the menu item always shows somewhere.
    static func reveal() {
        guard let log = RunLog.location() else { return }
        try? FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: log.path) { NSWorkspace.shared.activateFileViewerSelecting([log]) }
        else { NSWorkspace.shared.open(log.deletingLastPathComponent()) }
    }

    static func openSummary() {
        guard let log = RunLog.location() else { return }
        let summary = RunLog.summaryLocation(for: log)
        if FileManager.default.fileExists(atPath: summary.path) { NSWorkspace.shared.open(summary) } else { reveal() }
    }
}

/// Help menu and About item.
struct ImpactLabCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.assemblyExperiment) private var experiment
    @FocusedValue(\.showAddByNumbers) private var showAddByNumbers

    private var canEdit: Bool { experiment?.canEdit == true }
    private var canTransform: Bool { canEdit && !(experiment?.selectedParts.isEmpty ?? true) }
    private var nudgeStep: Double {
        let step = experiment?.gridStep ?? 0
        return step > 0 ? step : 0.001
    }

    private func nudge(_ dx: Double, _ dy: Double) {
        let step = nudgeStep
        experiment?.nudgeSelection(by: SIMD2<Double>(dx * step, dy * step))
    }

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Impact Lab") { openWindow(id: "credits") }
        }
        CommandGroup(replacing: .help) {
            Button("Credits and Licences") { openWindow(id: "credits") }
            Divider()
            Button("Show Run History in Finder") { RunHistoryFiles.reveal() }
            Button("Open Run History Summary") { RunHistoryFiles.openSummary() }
        }
        CommandMenu("Build") {
            Button("Nudge Left") { nudge(-1, 0) }
                .keyboardShortcut(.leftArrow, modifiers: .option)
                .disabled(!canTransform)
            Button("Nudge Right") { nudge(1, 0) }
                .keyboardShortcut(.rightArrow, modifiers: .option)
                .disabled(!canTransform)
            Button("Nudge Up") { nudge(0, 1) }
                .keyboardShortcut(.upArrow, modifiers: .option)
                .disabled(!canTransform)
            Button("Nudge Down") { nudge(0, -1) }
                .keyboardShortcut(.downArrow, modifiers: .option)
                .disabled(!canTransform)
            Divider()
            Button("Nudge Left 10×") { nudge(-10, 0) }
                .keyboardShortcut(.leftArrow, modifiers: [.option, .shift])
                .disabled(!canTransform)
            Button("Nudge Right 10×") { nudge(10, 0) }
                .keyboardShortcut(.rightArrow, modifiers: [.option, .shift])
                .disabled(!canTransform)
            Button("Nudge Up 10×") { nudge(0, 10) }
                .keyboardShortcut(.upArrow, modifiers: [.option, .shift])
                .disabled(!canTransform)
            Button("Nudge Down 10×") { nudge(0, -10) }
                .keyboardShortcut(.downArrow, modifiers: [.option, .shift])
                .disabled(!canTransform)
            Divider()
            Button("Rotate 90°") { experiment?.rotateSelection(degrees: 90) }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(!canTransform)
            Button("Flip Left-Right") { experiment?.flipSelection(horizontal: true) }
                .disabled(!canTransform)
            Button("Flip Up-Down") { experiment?.flipSelection(horizontal: false) }
                .disabled(!canTransform)
            Divider()
            Button("Add Body by Numbers…") { showAddByNumbers?.wrappedValue = true }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(!canEdit)
        }
    }
}
