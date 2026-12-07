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
            simulatedValue: 71.1, mesh: "1.2 mm", recorded: "2026-12-07, PIPE_FILL.md sweep (Linux build; slow fill from 20 MPa; UNIFORM gas, before the tank example switched to flowing gas on 2026-12-07; a fresh run uses flowing gas and is not the same number)",
            note: "The wall opened at 71.1 MPa against 66.5 MPa measured (about 7% high), with the gas added slowly from 20 MPa as in the real steady fill. Slower fills give 69.5 to 70.1 MPa, a 1.0 mm mesh 70.1, and flowing gas 70.7, so the fill speed no longer drives the answer. What is left is not settled: the stand-in 1045 steel keeps hardening long after the pipe's own steel would, but with the pipe's own curve the wall holds up to 74 MPa and opens at 61 MPa, and 0.7 mm has not been run with this fill. Being close does not show the lab predicts burst pressure."),
    ]
}
