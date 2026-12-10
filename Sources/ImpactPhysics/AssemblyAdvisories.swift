import Foundation
import simd

// Mesh-dependent size limits, the fracture on/off status of a body, and advisory (never blocking) resolution notes.

extension AssemblyPart {
    /// The smallest body the standard mesh accepts, in metres. Every earlier scene satisfies it.
    public static let baseMinimumSize = 0.025

    /// The body size that spans about three nominal elements of a mesh (25 mm at the standard ≈9 mm mesh,
    /// 25 mm ÷ n on a ×n mesh). Advisory only since 2026-11-24 (Joseph's decision 2): a smaller block or round
    /// body still gets at least three cells across, so its elements are simply smaller, its time step shorter
    /// and its run longer. `sizeAdvisory` says so; the run-cost estimate gives the time.
    public static func minimumSize(resolution: AssemblyScene.Resolution) -> Double {
        baseMinimumSize / Double(resolution.rawValue)
    }

    /// An enclosure needs a 5 mm wall that is at most 40% of its smaller side, so its smaller side is at
    /// least 12.5 mm. This is the enclosure's own geometry rule; an outline body with a hole has no such limit.
    public static let minimumEnclosureSide = 0.0125

    private var lowerSize: Double {
        shape == .enclosure ? max(Self.acceptedSizeRange.lowerBound, Self.minimumEnclosureSide) : Self.acceptedSizeRange.lowerBound
    }

    /// Accepted heights. The same for every mesh: resolution is advice, not a limit.
    public func sizeRange(resolution: AssemblyScene.Resolution) -> ClosedRange<Double> {
        lowerSize...Self.maximumSize
    }

    public func widthRange(resolution: AssemblyScene.Resolution) -> ClosedRange<Double> {
        lowerSize...Self.maximumSize
    }

    // MARK: Fracture status

    public enum FractureStatus: Equatable, Sendable {
        case on
        case off
        /// Cracking is off but the scene's "Metal can tear" setting is on, so metal can still tear.
        case tearing
        /// Material fracture cannot be switched on for this body, with the plain-text cause and what to change.
        case unavailable(String)

        public var tag: String {
            switch self {
            case .on: "fracture on"
            case .off: "fracture off"
            case .tearing: "tearing on"
            case .unavailable: "fracture n/a"
            }
        }
    }

    /// Why Material fracture cannot be enabled, or nil when it can (whether or not it is currently on).
    public var fractureUnavailableReason: String? {
        if shape == .round {
            return "Round bodies cannot fracture: they use an elliptical mesh with no grid of element faces for cracks to open along. Use a rectangular block."
        }
        if bondedLayer != nil && notch != nil {
            return "A bonded-layer block cannot also have a V-notch. Remove the notch to let the layers crack and delaminate."
        }
        if support?.isFixture == true {
            return "A fixed support is rigid and never calculated as a deforming body, so it cannot fracture. Clamp an edge instead to hold it and let it crack."
        }
        // A Library material with no sourced crack numbers can still crack with numbers the user types
        // (Joseph, 2026-11-25); the editor says plainly that those numbers are not from a source.
        return nil
    }

    public var fractureStatus: FractureStatus {
        if fracture != nil { return .on }
        if let reason = fractureUnavailableReason { return .unavailable(reason) }
        return .off
    }
}

extension AssemblyScene {
    /// The part's fracture status, with "tearing on" in place of "off" when Metal can tear is on for the scene.
    public func fractureStatus(of part: AssemblyPart) -> AssemblyPart.FractureStatus {
        let status = part.fractureStatus
        return status == .off && ductileTearingOn ? .tearing : status
    }

    /// A resolution advisory for a body, or nil. It never blocks an edit or a run: it compares the number of
    /// elements the mesh places across a slender block's thickness with the roughly 8 that a bending response
    /// of linear triangles usually needs, and only speaks when that body can plausibly be loaded in bending.
    public func bendingAdvisory(for part: AssemblyPart) -> String? {
        guard part.shape == .block, part.support != .fixed else { return nil }
        let long = max(part.size.x, part.size.y), thin = min(part.size.x, part.size.y)
        guard long / thin >= 4 else { return nil }
        let refinement = (part.refinement ?? resolution).rawValue
        let across = max(3, Int((thin / 0.009).rounded())) * refinement
        guard across < 8 else { return nil }
        let clamped = part.support != nil
        let others = parts.count > 1
        let hasGravity = (gravity ?? 0) > 0
        guard clamped || others || hasGravity else { return nil }
        let cause = clamped ? "it is clamped" : hasGravity ? "gravity acts on it" : "it can be struck or loaded by another body"
        return "Note: this thin body has only about \(across) triangles across its thickness and \(cause), so it may bend. Bending usually needs about 8 or more across; with fewer it comes out too stiff. Not a limit: compare with a finer mesh."
    }
}

extension AssemblyScene {
    /// The cohesive length E·Gc/σ² of a body with fracture on, in metres, or nil when fracture is off.
    /// It sets how small triangles must be for a crack to start and run on the mesh.
    public func cohesiveLength(for part: AssemblyPart) -> Double? {
        guard let fracture = part.fracture, part.fractureUnavailableReason == nil else { return nil }
        let strength = fracture.resolvedStrength(young: part.material.young)
        guard strength > 0 else { return nil }
        return part.material.young * fracture.energy / (strength * strength)
    }

    /// Nominal triangle edge of a body on its mesh, in metres (structured: ≈9 mm ÷ n, at least 3 across).
    public func nominalElementSize(for part: AssemblyPart) -> Double {
        let mesh = part.refinement ?? resolution
        if part.shape == .outline, let outline = part.outline { return outline.edgeLength(resolution: mesh) }
        return min(0.009 / Double(mesh.rawValue), min(part.size.x, part.size.y) / 3)
    }

    /// Display-only note when triangles exceed 0.75 × the cohesive length. Evidence: Kalthoff-Winkler
    /// (docs/FRACTURE_VERIFICATION.md): with the cohesive length 1.4 mm, 2 and 3 mm triangles did not crack,
    /// 1.5 mm cracked but arrested early, 1 and 0.75 mm agreed on a full crack (energy within 0.2%). Never blocking.
    public func fractureResolutionAdvisory(for part: AssemblyPart) -> String? {
        guard let length = cohesiveLength(for: part) else { return nil }
        let h = nominalElementSize(for: part)
        guard h > 0.75 * length else { return nil }
        return String(format: "Note: cracking is not resolved on this mesh. Its triangles (about %.3g mm) are too large for this material's crack zone (about %.3g mm, Young's modulus × fracture energy ÷ strength²). Cracks may not start, may stop early, or may start late, and the run will not say so. In the Kalthoff-Winkler check, triangles 1.4× the crack zone did not crack, 1.1× cracked but stopped a third of the way, and 0.7× and 0.5× gave the same full crack. Not a limit: try triangles of %.2g mm or smaller and compare.",
                      h * 1000, length * 1000, 0.7 * length * 1000)
    }
}

extension AssemblyScene {
    /// Advisory notes for one body: resolution, size against the mesh, outline mesh guidance. Never blocking.
    public func advisories(for part: AssemblyPart) -> [String] {
        var notes: [String] = []
        let mesh = part.refinement ?? resolution
        if part.charge != nil { notes.append(ChargeBody.appRunNote) }
        if let bending = bendingAdvisory(for: part) { notes.append(bending) }
        if let crack = fractureResolutionAdvisory(for: part) { notes.append(crack) }
        if let capped = part.thinBlockCapNote(refinement: mesh.rawValue) { notes.append("Note: " + capped) }
        if part.shape != .outline, part.support != .fixed {
            let resolved = AssemblyPart.minimumSize(resolution: mesh)
            let small = min(part.size.x, part.size.y)
            if small < resolved - 1e-12 {
                notes.append(String(format: "Note: at %.3g mm this body is smaller than three elements (triangles) of the %@ mesh (%.3g mm), so its triangles are made smaller to fit. Each calculation step gets shorter and the run takes longer (see the time estimate). Nothing is blocked.",
                                    small * 1000, mesh.label, resolved * 1000))
            }
            if max(part.size.x, part.size.y) > AssemblyPart.sizeRange.upperBound + 1e-12 {
                notes.append(String(format: "Note: at %.4g mm this body is larger than the old 300 mm editor limit. Bigger bodies have more triangles at the same mesh, so they take longer (see the time estimate).",
                                    max(part.size.x, part.size.y) * 1000))
            }
        }
        if let advice = part.outlineAdvice(resolution: mesh) {
            let h = part.outline!.edgeLength(resolution: mesh)
            if part.outlineQuality(resolution: mesh) == nil {
                notes.append(String(format: "Mesh: triangle edges about %.3g mm, roughly %@ triangles (estimate).", h * 1000, advice.estimatedTriangles.formatted()))
            }
            if let thin = advice.thinnestSection {
                // Rows of near-equilateral triangles across a section of width t: about t / (0.87 h).
                let rows = thin / (0.866 * h)
                if rows < 8, part.support != .fixed {
                    notes.append(String(format: "Note: the narrowest part (%.3g mm) has about %.1f rows of triangles across it. If it bends, about 8 rows are usually needed; with fewer it comes out too stiff (project beam check: 4 rows about 7%% too stiff, 8 rows about 1%%). Not a limit: a mesh size of %.2g mm gives about 8.",
                                        thin * 1000, rows, thin / (8 * 0.866) * 1000))
                }
            }
            notes += advice.notes.filter { $0.level == .caution || $0.text.hasPrefix("Re-entrant") }
                .filter { !$0.text.hasPrefix("The narrowest part") }.map { "Note: " + $0.text }
        }
        return notes
    }

    /// Scene-wide advisory notes. Never blocking.
    public var sceneAdvisories: [String] {
        var notes: [String] = []
        if parts.count > Self.advisoryParts {
            notes.append("Note: \(parts.count) bodies. Every pair is checked for touching (\((parts.count * (parts.count - 1) / 2).formatted()) pairs), so the run gets slower quickly as bodies are added (see the time estimate). The old limit was \(Self.advisoryParts); up to \(Self.maximumParts) are accepted.")
        }
        if let smoothing = smoothingAdvisory { notes.append(smoothing) }
        if let speed = speedAdvisory { notes.append(speed) }
        return notes
    }

    /// Speeds above which the notes below appear, in m/s. From the 2026-12-03 sweep (docs/SPEED_SWEEP_2026-12-03.md):
    /// metal and glass-on-titanium scenes stayed clean to about 300 m/s and showed under-resolved contact above it.
    public static let speedNoteFrom = 150.0, speedStrongNoteFrom = 300.0
    /// Peak contact overlap, as a share of an element edge, above which a finished run gets a warning.
    public static let overlapWarningFraction = 0.03

    /// Plain-words note about the fastest speed in the scene. Reporting only; never blocks and changes no solver code.
    public var speedAdvisory: String? {
        let speeds = parts.map { $0.support == .fixed ? Point.zero : $0.velocity }
        var closing = 0.0
        for i in speeds.indices { for j in speeds.indices where j > i { closing = max(closing, simd_length(speeds[i] - speeds[j])) } }
        for speed in speeds { closing = max(closing, simd_length(speed)) }
        if closing > Self.speedStrongNoteFrom {
            return String(format: "Note: bodies meet at up to %.0f m/s. That is faster than this model has been checked, so treat the result as a rough picture of what happens, not as numbers. %@ Runs may stop with a message; that is the safe outcome.", closing, heatingNote)
        }
        if closing > Self.speedNoteFrom {
            return String(format: "Note: bodies meet at up to %.0f m/s. This range ran cleanly on metal and glass examples. %@", closing, heatingNote)
        }
        return nil
    }

    /// What the fast-hit notes say about heat. Contact itself stiffens with the hit speed (AssemblySimulation
    /// .fastHitStiffnessScale), so the notes no longer say contact is stretched thin.
    private var heatingNote: String {
        heatSofteningOn
            ? "Heating from bending, crushing and friction is included for metals with heat data; melting and shock heating are not."
            : "Heating and the way metals stiffen when hit fast are off for this experiment, so real behaviour will differ."
    }

    /// After-run warning when bodies were pushed into each other further than the contact can resolve.
    /// A run can finish with balanced energy and still be this far off, so the energy line alone does not show it.
    public static func overlapAdvisory(peakRelative: Double) -> String? {
        guard peakRelative > overlapWarningFraction else { return nil }
        return String(format: "Careful: at the hardest moment the bodies overlapped by %.1f%% of a triangle edge. Above about 3%% the contact is not resolving the hit well, so treat the result as a rough picture. A slower hit or a finer mesh will make it more trustworthy.", peakRelative * 100)
    }

    /// Warns before a run when "Strong smoothing for hard hits" (quadratic bulk viscosity) is likely to stop it.
    /// Read-only estimate; the solver and its guard are unchanged. While a triangle is squashed at the hit speed v,
    /// the smoothing's damping share is about b2² · v / c (BulkViscosity.damping with l·|ε̇v| ≈ v), where c = √(E/ρ)
    /// is the material's sound speed. The run stops once the step must shrink by more than a fifth, which is a
    /// damping share above about 0.22 (stepFactor 0.8). The note appears from 0.2: rubber (c ≈ 57 m/s) from about
    /// 8 m/s at b2 = 1.2, the old soft material (c ≈ 32 m/s) from about 4.4 m/s, real metals and glass
    /// (c ≈ 5 km/s) never below 150 m/s.
    public var smoothingAdvisory: String? {
        guard let viscosity = bulkViscosity, viscosity.quadratic > 0, parts.count > 1 else { return nil }
        let speeds = parts.map { $0.support == .fixed ? Point.zero : $0.velocity }
        var closing = 0.0
        for i in speeds.indices { for j in speeds.indices where j > i { closing = max(closing, simd_length(speeds[i] - speeds[j])) } }
        guard closing > 0 else { return nil }
        var slowest: (name: String, speed: Double)?
        for part in parts where part.support != .fixed {
            let materials = [part.material, part.bondedLayer?.material, part.bondedLayer?.third?.material].compactMap { $0 }
            for material in materials where material.young > 0 && material.density > 0 {
                let c = (material.young / material.density).squareRoot()
                if c < (slowest?.speed ?? .infinity) { slowest = (part.name, c) }
            }
        }
        guard let slowest, viscosity.quadratic * viscosity.quadratic * closing / slowest.speed > 0.2 else { return nil }
        return String(format: "Note: sound moves through %@ at only about %.0f m/s, and bodies here meet at up to %.0f m/s. With “Smooth out shock waves” on, the run will probably stop when they touch (“needs a shorter step”). To avoid it, turn the smoothing off, lower “Strong smoothing for hard hits”, or slow the hit.",
                      slowest.name, slowest.speed, closing)
    }

    public struct Limit: Equatable, Sendable {
        public enum Kind: String, Sendable {
            /// A physical or numerical requirement of the model.
            case numerical = "Numerical requirement"
            /// A deliberate editor boundary that keeps run time and memory manageable.
            case workshop = "Workshop limit"
            /// A fixed size in the current implementation, not a physical statement.
            case implementation = "Implementation limit"
        }
        public let name: String
        public let value: String
        public let kind: Kind
        public let cause: String
    }

    /// Each editor limit with its cause, so none is mistaken for physics.
    public static var limits: [Limit] {
        [
            Limit(name: "Body size", value: "0.5 mm to 10 m (advice below 25 mm ÷ n and above 300 mm)", kind: .implementation,
                  cause: "Input bounds only. Since 2026-11-24 size is advice, not a limit: a small body gets smaller elements and a shorter time step, a large one more triangles. The run-cost estimate gives the time and an advisory note explains the cause."),
            Limit(name: "Bodies", value: "up to \(maximumParts) (advice above \(advisoryParts))", kind: .implementation,
                  cause: "Contact checks every pair of bodies, so cost grows with the square of the count. An advisory note and the run-cost estimate report it; the upper bound only keeps the editor responsive."),
            Limit(name: "Outline mesh", value: "about \(OutlineMeshCache.triangleCeiling.formatted()) triangles per body", kind: .implementation,
                  cause: "Memory on this Mac, not physics. Outline bodies take a target edge length (12 mm ÷ n by default) and report triangle count, narrowest section and corner notes as advice."),
            Limit(name: "Connections", value: "\(maximumConnections)", kind: .implementation,
                  cause: "Springs and breakable links are stored with a fixed capacity; it is not a physical limit."),
            Limit(name: "Wall thickness", value: "5 mm to 40% of the smaller side", kind: .numerical,
                  cause: "At least two element layers through the wall; thicker than 40% leaves no hollow."),
            Limit(name: "Bending resolution", value: "about 8 elements across thickness (advisory)", kind: .numerical,
                  cause: "A guideline for linear triangles in bending, shown as a note for slender bodies. It does not block anything."),
        ]
    }
}
