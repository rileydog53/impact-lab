import Foundation

/// Crack-face stiffness prototype (experimental, off by default; research/crack-step/RESULTS.md).
///
/// Every face between two triangles of a cracking body can become a crack face. When it opens (extrinsic insertion,
/// `MaterialFracture.insert`) it gets a cohesive law whose starting stiffness is
///
///     k = max(factor × E / h, 2 σ² / G)        (Pa per metre of opening; h = the smaller neighbour altitude)
///
/// and whose closing (contact) stiffness is 4 k. The time step is fixed for the whole run, so it is sized up front for
/// every face that might ever open, and with today's factor of 30 that bound is about 100 times stricter than the wave
/// step on fine meshes (realism audit, checks 7 and 8). In this extrinsic law the stiffness does not change the
/// traction a face starts with or the energy it takes to open it (the envelope is triangular over 2 G / σ of real
/// opening whatever k is); it sets only how stiff an opened face is when it is pushed back shut or unloaded.
///
/// The 30 is a numerical choice made in the code, not a published value. The second term, 2 σ² / G, keeps the virtual
/// onset opening σ / k at no more than a quarter of the physical opening 2 G / σ; it is left as it is.
///
/// `factor` is check-only (`ImpactCheck --crack-face-factor N`). nil keeps today's 30 exactly, so every default run
/// is bit-identical. A smaller factor is also a numerical choice and changes results; see RESULTS.md before using it.
package enum CrackFaceStiffness {
    /// Today's factor, used whenever `factor` is nil.
    package static let standardFactor = 30.0
    /// Experimental override; nil = off (today's behaviour).
    package nonisolated(unsafe) static var factor: Double? = nil
    package static var current: Double { factor ?? standardFactor }

    /// Second experimental switch (off by default): size the step's reservation for a cracking body's own pieces
    /// pushing into each other to the spring that actually pushes them apart.
    ///
    /// Today a cracking body reserves `8 × (its largest boundary contact spring)` per corner. Those boundary springs are
    /// 1250 × E per metre of edge (`ContactSurface`), so the reservation is about 10,000 × E × h and shrinks with the
    /// mesh. The spring between two of its own pieces is a fixed 120 × E (`AssemblySimulation.trianglePenalty`), so on a
    /// 1 mm mesh it is about 12 times larger than what is reserved for it. At factor 30 the crack-face reservation
    /// (about 4 × 30 × E per corner) happens to cover it; at smaller factors the pieces' contact runs on too long a step
    /// (RESULTS.md: ice at factor 1 goes wrong with it on and is unaffected by the step with it off). When on, the
    /// reservation is at least one full piece-to-piece spring, `penalty × contactYoung`. A numerical choice, no source.
    /// Check-only (`ImpactCheck --sized-self-contact`); off keeps today's expression exactly.
    package nonisolated(unsafe) static var sizedSelfContact = false

    /// The per-corner stiffness reserved for a cracking body's own pieces touching.
    package static func ownContactReserve(surfaceStiffness: Double, contactYoung: Double, penalty: Double) -> Double {
        let standard = 8 * surfaceStiffness
        return sizedSelfContact ? max(standard, penalty * contactYoung) : standard
    }

    /// Third experimental switch (off by default): the piece-to-piece spring itself, as a multiple of the contact
    /// Young's modulus. Today's 120 is a numerical choice with no source. A softer spring allows a longer step when the
    /// sized reservation is on, but lets pieces overlap deeper; `--crack-step` prints the deepest overlap so that cost is
    /// visible. Check-only (`ImpactCheck --self-contact-penalty N`); nil keeps 120 exactly.
    package static let standardSelfContactPenalty = 120.0
    package nonisolated(unsafe) static var selfContactPenalty: Double? = nil
}
