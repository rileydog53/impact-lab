import Foundation
import simd

/// A small piece that has broken off and is moving, as the viewer draws it: a streak along its own velocity.
/// Where it is, which way and how fast it moves, and its temperature all come from the recorded solver state
/// (piece centre of mass, piece momentum, mean element temperature). The streak length and glow are an
/// illustration of those numbers, not extra physics.
public struct FragmentSpark: Sendable {
    public let position, velocity: Point
    public let speed: Double
    /// Mean temperature of the piece (K) when heat softening is on, else nil.
    public let temperature: Double?
    /// 0...1 glow from temperature above room (white-hot near melting); 0 when the temperature is not calculated.
    public let glow: Double
}

public enum FragmentSparks {
    /// A piece counts as small when it is under this share of the body's mass and is not the largest piece.
    public static let smallShare = 0.08
    /// Slower pieces are just falling debris, not streaking away.
    public static let minimumSpeed = 1.0

    public static func sparks(in item: AssemblyReplayBody, melting: Double? = nil) -> [FragmentSpark] {
        guard item.pieces.count > 1 else { return [] }
        let total = item.pieces.reduce(0) { $0 + $1.mass }
        guard total > 0, let largest = item.pieces.max(by: { $0.mass < $1.mass }) else { return [] }
        let room = IllustrativeHeating.roomTemperature
        let hot = (melting ?? 1300) - room
        return item.pieces.compactMap { piece in
            guard piece.id != largest.id, piece.mass <= smallShare * total else { return nil }
            let speed = simd_length(piece.velocity)
            guard speed >= minimumSpeed else { return nil }
            let glow = piece.temperature.map { min(1, max(0, ($0 - room) / hot)) } ?? 0
            return FragmentSpark(position: piece.center, velocity: piece.velocity, speed: speed,
                                 temperature: piece.temperature, glow: glow)
        }
    }
}
