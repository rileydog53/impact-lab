import Foundation

/// Published experiments the lab is checked against (research/validation-cases/CASES.md, read 2026-12-06).
/// This file holds only the measured side and the honest labels. What the solver computed lives in
/// `RealExperimentResults.swift`, filled in from a recorded `ImpactCheck --real-experiments` run.
public struct RealExperiment: Identifiable, Sendable {
    public enum Fit: String, Sendable {
        case good = "Good match to the lab's 2D model"
        case approximate = "Roughly matches the lab's 2D model"
        case trendOnly = "Trend only (real test is round, the lab is a 2D slice)"
    }

    public let id: String            // CASES.csv case id
    public let title: String
    public let setup: String         // plain words
    public let measuredText: String  // what was measured, with units and the paper's own error band
    public let measuredValue: Double?
    public let unit: String
    public let fit: Fit
    public let source: String
    public let labSetup: String      // what the lab runs instead (stand-in materials, mesh)
    /// Within this fraction of the measured value the result is called "close". Fixed before the first run.
    public let closeWithin: Double
    /// Why this case has no run yet, when it has none.
    public let notRunReason: String?
}

public enum RealExperimentLibrary {
    public static let all: [RealExperiment] = [
        RealExperiment(
            id: "VC-01", title: "Copper rod hits a hard wall (Taylor test)",
            setup: "A 7.6 mm copper rod fired flat-ended at a steel wall at 166 m/s squashes from 76.2 mm to 60.55 mm long.",
            measuredText: "Final length 60.554 mm (±0.025 mm) at 166 m/s, which is 0.795 of the start length. A second shot, 11.43 mm rod at 168 m/s, gave 0.798.",
            measuredValue: 0.795, unit: "final length / start length", fit: .trendOnly,
            source: "J. W. House, Taylor Impact Testing, AFATL-TR-89-41 (1989), Table 5",
            labSetup: "Annealed C11000 copper slab 25.4 mm long and 7.6 mm thick, 2D plane strain. The real rod was half-hard copper (stronger), and a round rod can spread in every direction, so the lab's slab should shorten less in the round-rod sense and more because its copper is softer. Those two effects pull opposite ways.",
            closeWithin: 0.05, notRunReason: nil),
        RealExperiment(
            id: "VC-08", title: "Steel pipe filled with pressure until it bursts",
            setup: "A 60 mm steel pipe with a 3.7 mm wall, capped and pressurised, split open at 66.5 MPa (a second pipe: 66.4 MPa).",
            measuredText: "Burst pressure 66.5 MPa (the second pipe 66.4 MPa).",
            measuredValue: 66.5, unit: "MPa", fit: .good,
            source: "X.-K. Zhu, Applied Mechanics 6 (2025) 20, via research/vessel-data/VESSEL_DATA.csv",
            labSetup: "The 'Pressure tank bursts' example: a cross-section of the pipe in plane strain. The Library has no A106 pipe steel, so stronger 1045 steel stands in, and the gas is added slowly from 20 MPa (about 0.1 MPa per µs), still far faster than the real three-minute water fill. A fast fill overshoots (108 MPa with a 60 µs ramp). Tearing depends on the mesh.",
            closeWithin: 0.10, notRunReason: nil),
        RealExperiment(
            id: "VC-07", title: "Sphere hits thick glass: when does it crack?",
            setup: "A 12.7 mm steel ball first leaves a cone crack in 19 mm float glass at 17 m/s (glass ball 12 m/s, alumina 9.8 m/s).",
            measuredText: "Lowest crack speed 17 m/s for steel, 12 m/s for glass, 9.8 m/s for alumina.",
            measuredValue: 17, unit: "m/s", fit: .trendOnly,
            source: "A. A. Wereszczak et al., ORNL/TM-2011/259 (2011)",
            labSetup: "Not set up yet.",
            closeWithin: 0.25, notRunReason: "Needs a glass-on-cylinder scene and a crack-start detector. Next up."),
        RealExperiment(
            id: "VC-09", title: "Metal ring stretched until it breaks into pieces",
            setup: "Thin AlSi10Mg rings pulled apart at about 8,000 to 15,000 per second broke into 4 to 11 pieces, more pieces at higher rates.",
            measuredText: "4 to 11 fragments seen on video; the count rises with strain rate and varies by up to 3 at the same rate.",
            measuredValue: nil, unit: "pieces", fit: .approximate,
            source: "J. C. Nieto-Fuentes et al., Int. J. Impact Eng. 180 (2023) 104556",
            labSetup: "Not set up yet. This is the measured count trend the mesh-independence study was missing.",
            closeWithin: 0.30, notRunReason: "Needs a ring scene with an outward start speed and AlSi10Mg (not in the Library)."),
        RealExperiment(
            id: "VC-04", title: "Blunt cylinder punches through aluminium and titanium plates",
            setup: "12.7 mm cylinders go through clamped plates at roughly 190 to 245 m/s; thin plates petal, thick plates push out a plug.",
            measuredText: "Penetration speed for eight plate set-ups (191.7 to 243.8 m/s).",
            measuredValue: nil, unit: "m/s", fit: .trendOnly,
            source: "J. M. Pereira et al., NASA/TM-2013-217869 (2013)",
            labSetup: "Not set up yet.",
            closeWithin: 0.25, notRunReason: "Needs a plate-and-striker scene sweep. Judge the failure style (petals to plug), not the speed."),
        RealExperiment(
            id: "VC-05", title: "Hard strikers into thin steel sheet",
            setup: "13 mm strikers into 1 mm steel sheet; the stopping speed (ballistic limit) was 78 to 90 m/s.",
            measuredText: "Ballistic limit 78 to 90 m/s depending on nose shape.",
            measuredValue: 84, unit: "m/s", fit: .trendOnly,
            source: "K. M. Kpenyigba et al., Int. J. Impact Eng. 79 (2015) 83-94",
            labSetup: "Not set up yet.",
            closeWithin: 0.25, notRunReason: "Needs a speed sweep on a thin-sheet scene."),
        RealExperiment(
            id: "VC-03", title: "Steel rod hits a hard wall (4340 Taylor test)",
            setup: "Classic 4340 steel rod shots at 208 to 343 m/s.",
            measuredText: "The outcomes are printed only as figure dots, so no measured number was readable.",
            measuredValue: nil, unit: "", fit: .trendOnly,
            source: "G. R. Johnson and W. H. Cook (1983); W. H. Gust (1982)",
            labSetup: "Not set up.",
            closeWithin: 0.10, notRunReason: "No readable measured number yet, so there is nothing to compare against."),
        RealExperiment(
            id: "VC-06", title: "Strikers into 12 mm Weldox 460 E steel plate",
            setup: "The standard steel-plate plugging data set: stopping speed close to 300 m/s.",
            measuredText: "Ballistic limit close to 300 m/s (abstract only; the full paper was not read).",
            measuredValue: 300, unit: "m/s", fit: .trendOnly,
            source: "T. Borvik et al., Int. J. Impact Eng. 27 (2002) 19-35 (abstract only)",
            labSetup: "Not set up.",
            closeWithin: 0.25, notRunReason: "Weldox steel is not in the Library and only the abstract was read."),
    ]
}
