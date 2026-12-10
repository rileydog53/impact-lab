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
}
