import Foundation

/// The two charge-body examples (2026-12-10), named by the job they do. The scene files live in docs/charge-examples/;
/// the same JSON is embedded here so the app needs no bundle resources. `ImpactCheck --charge-in-app` fails if the two
/// drift apart. Every number is a scene setting; the category values are typical, unchecked.
public enum ChargeExample: String, CaseIterable, Identifiable, Sendable {
    case iceSplit = "Split an ice block with a buried charge"
    case platePush = "Push a free plate with a charge in open air"

    public var id: Self { self }

    /// File name in docs/charge-examples/.
    public var fileName: String {
        switch self {
        case .iceSplit: "charge-splits-ice-block.json"
        case .platePush: "charge-pushes-free-plate.json"
        }
    }

    public var detail: String {
        switch self {
        case .iceSplit: "A small charge in a hole in a 60 x 40 mm ice block burns away like candle wax; its gas pushes the hole open and the ice cracks apart. Open the gas view."
        case .platePush: "A 6 mm charge burns away in open air next to a free aluminium plate; the gas spreads out and shoves the plate aside."
        }
    }

    public var limitations: String {
        let common = " Qualitative: the slice is per metre of depth and sealed out of plane, so the gas cannot escape through the front and back faces and keeps its pressure longer than in a real body; the gas is ideal (softer than real burnt gas at the charge's own density); the category numbers (energy, gas share, density, burn speed) are typical values, not checked against a source; the slow burn is sped up on purpose and runs faster under pressure (up to 10 times, a typical rule). Once set off the charge no longer touches other bodies. Not checked against experiments."
        switch self {
        case .iceSplit: return "A few minutes to calculate (0.1 ms on a 3 mm ice mesh). Ice is not in the materials sheet: stiffness 9 GPa is well established, strength 1 MPa and crack energy 1 J/m² are rough published values. The ice breaks into crumbs whose size follows the mesh." + common
        case .platePush: return "Under a minute to calculate." + common
        }
    }

    /// The scene document (JSON).
    public var json: String {
        switch self {
        case .iceSplit: #"{"description":"Split an ice block with a buried charge: the same scene as the kit example buried-charge-splits-ice-block.json, kept here with the open-air example as the pair to try. See that file's description for what is typical and what is simplified.","duration":0.0001,"meshResolution":"fine","parts":[{"name":"Ice block","shape":"outline","center":[0,0],"outline":{"outer":[[-0.03,-0.02],[0.03,-0.02],[0.03,0.02],[-0.03,0.02]],"holes":[[[-0.002,-0.002],[0.002,-0.002],[0.002,0.002],[-0.002,0.002]]],"meshSize":0.003},"material":{"young":9000000000.0,"density":917,"poisson":0.33},"fracture":{"strength":1000000.0,"energy":1.0}},{"name":"Buried charge","shape":"outline","center":[0,0],"outline":{"outer":[[-0.0015,-0.0015],[0.0015,-0.0015],[0.0015,0.0015],[-0.0015,0.0015]],"meshSize":0.0005},"material":{"young":5000000000.0,"density":1600,"poisson":0.3},"charge":{"fill":"slow-propellant","trigger":"time","triggerValue":0}}],"monitor":"Ice block"}"#
        case .platePush: #"{"description":"A charge in open air pushes a free plate: a 6 x 6 mm charge body (category slow-propellant, a sustained gas push) stands 2 mm from a free 4 x 30 mm aluminium plate. Set off by its timer at the start, it burns away from every exposed edge and its gas spreads into the open air around both bodies, pushing the plate. The charge's stiffness and the mesh sizes are typical values chosen by the author. The plate bends and can take a permanent set. Qualitative: per metre of depth, sealed out of plane, ideal gas. Not checked against experiments.","duration":0.0005,"meshResolution":"fine","parts":[{"name":"Charge","shape":"outline","center":[0,0],"outline":{"outer":[[-0.003,-0.003],[0.003,-0.003],[0.003,0.003],[-0.003,0.003]],"meshSize":0.001},"material":{"young":5000000000.0,"density":1600,"poisson":0.3},"charge":{"fill":"slow-propellant","trigger":"time","triggerValue":0}},{"name":"Free plate","size":[0.004,0.03],"center":[0.007,0],"material":"aluminum-6061-t6"}],"monitor":"Free plate"}"#
        }
    }

    public func scene() throws -> AssemblyScene { try AssemblyScene.document(Data(json.utf8)) }
}
