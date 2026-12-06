import Foundation

/// What the solver computed for each real experiment, copied from a recorded `ImpactCheck --real-experiments` run.
/// Empty until a run is recorded: the app then says "not run yet" and never invents a number.
public struct RealExperimentResult: Sendable {
    public enum Verdict: String, Sendable { case close = "Close", gap = "Gap", bigGap = "Big gap" }
    public let simulatedValue: Double
    public let mesh: String
    public let recorded: String       // date and build of the run
    public let note: String           // plain words on the gap and why
    /// Verdict from the fraction `(simulated - measured) / measured` and the case's pre-set tolerance:
    /// within `closeWithin` is Close, within three times that is Gap, beyond is Big gap.
    public func verdict(for experiment: RealExperiment) -> Verdict? {
        guard let measured = experiment.measuredValue, measured != 0 else { return nil }
        let miss = abs(simulatedValue - measured) / abs(measured)
        return miss <= experiment.closeWithin ? .close : (miss <= 3 * experiment.closeWithin ? .gap : .bigGap)
    }
}

public enum RealExperimentResults {
    public static let recorded: [String: RealExperimentResult] = [
        "VC-01": RealExperimentResult(
            simulatedValue: 0.647, mesh: "6 elements across the thickness (x6; x4 gave 0.658)", recorded: "2026-12-06, PR 97 build",
            note: "The lab's copper shortens more than the real rod: 0.647 against 0.795 measured at 166 m/s (about 19% low). At 120 m/s it is 0.799 against House's fit of 0.884 (about 10% low). The gap grows with speed and does not change between the two meshes, so it is not a mesh effect. Likely reasons, not tested: the Library copper is annealed (softer) while the real rod was half-hard, and plane strain is not a round rod. Both are unproven here."),
        "VC-08": RealExperimentResult(
            simulatedValue: 108.0, mesh: "1.2 mm", recorded: "2026-12-06, PR 97 build",
            note: "The wall opened at 108 MPa against 66.5 MPa measured (about 62% high). Likely reasons, not tested: stronger 1045 steel stands in for the pipe's A106 steel, the pressure ramp is a fast guess, and tearing depends on the mesh. Treat the pressure as not predicted by the lab yet."),
    ]
}
