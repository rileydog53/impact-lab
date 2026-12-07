#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation
import ImpactPhysics

/// Run this identical probe against both revisions, on the same toolchain.
/// Hash binary64 words in order, including optional-field presence and terminal state.
func gasDefaultTrace() throws {
    let examples = try [(ShowcasePreset.gasPocket.rawValue, ShowcasePreset.gasPocket.scene())]
        + VesselExample.allCases.filter { $0 != .platePunch }.map { ($0.rawValue, try $0.scene()) }
    for (name, scene) in examples {
        var s = try AssemblySimulation(scene)
        var digest = SHA256()
        var steps = 0
        var words: [UInt64] = []
        func sample() {
            words.append(s.time.bitPattern)
            let e = s.energies
            for value in [e.kinetic, e.elastic, e.contact, e.connection, e.hardening, e.plastic, e.fracture,
                          e.cohesive, e.gravitational, e.viscous, e.gripWork, e.pocketGas, e.pocketHeat,
                          e.pocketReleased, e.pocketVented, e.contactLoss, e.total] { words.append(value.bitPattern) }
            for r in s.gasPocketReadings {
                for value in [r.volume, r.pressure, r.temperature, r.amount, r.startVolume, r.startPressure,
                              r.gamma, r.released, r.releasedToGas, r.releasedAsHeat, r.vented, r.crackVolume,
                              r.peakNonUniformity] { words.append(value.bitPattern) }
                for value in [r.releaseStart, r.breachTime, r.breachPressure, r.ventWidth] {
                    words.append(value == nil ? 0 : 1)
                    if let value { words.append(value.bitPattern) }
                }
            }
            words.withUnsafeBytes { digest.update(bufferPointer: $0) }
            words.removeAll(keepingCapacity: true)
        }
        sample()
        while s.step() { steps += 1; sample() }
        for i in 0..<s.bodyCount {
            let body = s.body(i)
            for field in [body.position, body.velocity] {
                field.withUnsafeBytes { digest.update(bufferPointer: $0) }
            }
            for t in body.mesh.elements {
                words.append(contentsOf: [UInt64(t.a), UInt64(t.b), UInt64(t.c)])
            }
        }
        words.withUnsafeBytes { digest.update(bufferPointer: $0) }
        let hex = digest.finalize().map { String(format: "%02x", $0) }.joined()
        print("\(name) | \(steps) steps | \(s.failure ?? (s.time >= scene.duration ? "finished" : "early stop")) | \(hex)")
    }
}
