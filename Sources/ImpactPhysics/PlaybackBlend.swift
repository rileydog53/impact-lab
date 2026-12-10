import simd

/// Smooth-playback in-between pictures. ILLUSTRATIVE ONLY: a blend is a straight-line mix of two calculated
/// frames, not a solver state. It must be drawn but never measured, exported or fed to a gauge. The returned
/// frame keeps the real gauges, energies, contacts, links and fragments of the nearer calculated frame.
extension AssemblyReplayFrame {
    /// True when `other` has exactly the same shape as this frame, so positions and fields can be mixed one to one.
    public func hasSameTopology(as other: AssemblyReplayFrame) -> Bool {
        guard bodies.count == other.bodies.count, fragments.count == other.fragments.count else { return false }
        for (a, b) in zip(bodies, other.bodies) {
            guard a.body.position.count == b.body.position.count,
                  a.body.mesh.elements.count == b.body.mesh.elements.count,
                  a.cracks.count == b.cracks.count, a.pieces.count == b.pieces.count,
                  a.elementPieces == b.elementPieces,
                  a.strain.count == b.strain.count, a.plasticStrain.count == b.plasticStrain.count,
                  a.plasticWork.count == b.plasticWork.count, a.dissipation.count == b.dissipation.count,
                  a.damage.count == b.damage.count, a.stress.count == b.stress.count,
                  a.temperature.count == b.temperature.count, a.pocketHeat.count == b.pocketHeat.count
            else { return false }
        }
        return true
    }

    /// The picture a fraction `t` (0 to 1) of the way from this frame to `next`, or nil when the two frames differ
    /// in shape (a tear, a new fragment); the caller then shows the nearest real frame. At `t == 0` the result
    /// equals this frame's body data exactly, and at `t == 1` it equals `next`'s.
    public func blended(toward next: AssemblyReplayFrame, fraction t: Double) -> AssemblyReplayFrame? {
        guard hasSameTopology(as: next), t.isFinite else { return nil }
        let w = min(1, max(0, t))
        let base = w < 0.5 ? self : next
        let mixed: [AssemblyReplayBody] = zip(bodies, next.bodies).enumerated().map { index, pair in
            AssemblyReplayFrame.mix(pair.0, pair.1, w, nearer: base.bodies[index])
        }
        var frame = AssemblyReplayFrame(
            time: base.time, bodies: mixed, gauges: base.gauges, energies: base.energies,
            relativeMotion: base.relativeMotion, momentum: base.momentum,
            angularMomentum: base.angularMomentum, peakRelativePenetration: base.peakRelativePenetration,
            peakPenetrationDepth: base.peakPenetrationDepth, links: base.links, contacts: base.contacts,
            fragments: base.fragments)
        frame.gas = base.gas   // gas pictures are not blended: the nearer real frame's is shown
        return frame
    }

    private static func lerp(_ a: [Double], _ b: [Double], _ w: Double) -> [Double] {
        zip(a, b).map { w >= 1 ? $1 : $0 + ($1 - $0) * w }
    }

    private static func lerp(_ a: [Point], _ b: [Point], _ w: Double) -> [Point] {
        zip(a, b).map { w >= 1 ? $1 : $0 + ($1 - $0) * w }
    }

    private static func mix(_ a: AssemblyReplayBody, _ b: AssemblyReplayBody, _ w: Double,
                            nearer: AssemblyReplayBody) -> AssemblyReplayBody {
        var body = nearer.body
        body.position = lerp(a.body.position, b.body.position, w)
        body.velocity = lerp(a.body.velocity, b.body.velocity, w)
        let stress = zip(a.stress, b.stress).map { x, y in
            w >= 1 ? y : AssemblyStress(equivalent: x.equivalent + (y.equivalent - x.equivalent) * w,
                           pressure: x.pressure + (y.pressure - x.pressure) * w,
                           maximumPrincipal: x.maximumPrincipal + (y.maximumPrincipal - x.maximumPrincipal) * w,
                           minimumPrincipal: x.minimumPrincipal + (y.minimumPrincipal - x.minimumPrincipal) * w)
        }
        var out = AssemblyReplayBody(
            body: body, strain: lerp(a.strain, b.strain, w), plasticStrain: lerp(a.plasticStrain, b.plasticStrain, w),
            plasticWork: lerp(a.plasticWork, b.plasticWork, w), dissipation: lerp(a.dissipation, b.dissipation, w),
            damage: lerp(a.damage, b.damage, w), stress: stress, cracks: nearer.cracks,
            fracture: nearer.fracture, pieces: nearer.pieces)
        out.temperature = lerp(a.temperature, b.temperature, w)
        out.pocketHeat = lerp(a.pocketHeat, b.pocketHeat, w)
        out.elementPieces = nearer.elementPieces
        out.chargeRemaining = lerp(a.chargeRemaining, b.chargeRemaining, w)
        return out
    }
}
