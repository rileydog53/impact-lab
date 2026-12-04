import SwiftUI

/// Plain statements of what each displayed quantity is and how far it has been checked.
/// Display only: nothing here feeds the solver.
///
/// Evidence tags follow the project rule: "verified" means a numerical check in the CI suite
/// compares it with theory or with an independent sum (numerical verification, not experimental
/// validation); "agent-reported" means it is computed but rests on inputs or checks that have only
/// been reported, not independently confirmed; "hypothesis" means an untested expectation.
enum EvidenceTag: String {
    case verified = "verified"
    case agentReported = "agent-reported"
    case hypothesis = "hypothesis"
}

enum MeasurementHonesty {
    static let storedHardening =
        "Stored hardening: the hardening-table energy the J2 model holds above initial yield. A model convention, not measured stored energy of cold work."
    /// Plain label for the modelled plastic dissipation; the technical name stays in its tooltip.
    static let plasticDissipationLabel = "Energy spent bending for good"
    static let modelledPlasticDissipation =
        "Modelled plastic dissipation: initial yield × accumulated plastic strain. The illustrative Warming view counts all of it as heat (no extra heat fraction). With Heat softening on (copper only) the solver carries a temperature and this is the part of the bending work that heats the metal, the rest staying stored as hardening."
    static let noTemperature = "Temperatures are illustrative only: computed after the run from the modelled plastic dissipation, never fed back into the physics (except copper with Heat softening on)."

    static let energyTag = EvidenceTag.verified
    static let fractureTag = EvidenceTag.agentReported

    /// Footnote under an energy readout: labels, limitations and evidence tags in one place.
    static var energyFootnote: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Calculated · energy ledger \(energyTag.rawValue) (numerical balance checks, not experimental validation) · fracture \(fractureTag.rawValue) (toughness values are experimental)")
            Text(storedHardening)
            Text(modelledPlasticDissipation)
        }
        .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
