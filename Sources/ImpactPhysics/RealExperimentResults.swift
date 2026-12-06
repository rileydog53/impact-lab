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
    public static let recorded: [String: RealExperimentResult] = [:]
}
