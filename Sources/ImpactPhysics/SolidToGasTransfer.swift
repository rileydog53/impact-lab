import Foundation
import simd

public struct RemovedMaterial {
    public var nodeMass: [Double]
    public var nodeVelocity: [SIMD2<Double>]
    public var internalEnergyPerMass: Double
    public var releasedChemicalEnergy: Double

    public init(nodeMass: [Double], nodeVelocity: [SIMD2<Double>], internalEnergyPerMass: Double,
                releasedChemicalEnergy: Double) {
        self.nodeMass = nodeMass
        self.nodeVelocity = nodeVelocity
        self.internalEnergyPerMass = internalEnergyPerMass
        self.releasedChemicalEnergy = releasedChemicalEnergy
    }

    fileprivate var totals: Deposit.Increment {
        precondition(nodeMass.count == nodeVelocity.count)
        var mass = 0.0
        var momentum = SIMD2<Double>.zero
        var kineticEnergy = 0.0
        for (removedMass, velocity) in zip(nodeMass, nodeVelocity) {
            precondition(removedMass.isFinite && removedMass >= 0)
            guard removedMass > 0 else { continue }
            let nodeMomentum = removedMass * velocity
            mass += removedMass
            momentum += nodeMomentum
            kineticEnergy += simd_dot(0.5 * nodeMomentum, velocity)
        }
        return Deposit.Increment(mass: mass, momentum: momentum,
                                 totalEnergy: kineticEnergy + mass * internalEnergyPerMass + releasedChemicalEnergy)
    }
}

public struct Deposit {
    public struct Increment {
        public let mass: Double
        public let momentum: SIMD2<Double>
        public let totalEnergy: Double

        /// Euler conserved density increments for a cut cell with positive open volume.
        public func conservedDensities(openVolume: Double) -> (rho: Double, mx: Double, my: Double, E: Double) {
            precondition(openVolume.isFinite && openVolume > 0)
            return (mass / openVolume, momentum.x / openVolume, momentum.y / openVolume, totalEnergy / openVolume)
        }
    }

    public let weights: [Double]
    public let increments: [Increment]
}

/// Returns nil when no open recipient has positive weight. Volumes and weights must be finite and nonnegative.
public func deposit(_ r: RemovedMaterial, recipientVolumes: [Double], weights: [Double]) -> Deposit? {
    precondition(recipientVolumes.count == weights.count)
    let eligible = zip(recipientVolumes, weights).map { volume, weight in
        precondition(volume.isFinite && volume >= 0 && weight.isFinite && weight >= 0)
        return volume > 0 ? weight : 0
    }
    guard let largest = eligible.max(), largest > 0 else { return nil }
    let scaled = eligible.map { $0 / largest }
    let weightSum = scaled.reduce(0, +)
    let normalized = scaled.map { $0 / weightSum }
    let totals = r.totals
    return Deposit(weights: normalized, increments: normalized.map { weight in
        Deposit.Increment(mass: totals.mass * weight, momentum: totals.momentum * weight,
                          totalEnergy: totals.totalEnergy * weight)
    })
}

public struct PendingInventory: Sendable {
    public private(set) var mass = 0.0
    public private(set) var momentum = SIMD2<Double>.zero
    public private(set) var totalEnergy = 0.0

    public init() {}

    public mutating func store(_ removed: RemovedMaterial) {
        let totals = removed.totals
        mass += totals.mass
        momentum += totals.momentum
        totalEnergy += totals.totalEnergy
    }

    /// Drains the inventory using the supplied deposit's weights. Returns only the released increments.
    /// Summing each component in recipient order recovers its stored total exactly.
    public mutating func release(into weights: Deposit) -> Deposit {
        let recipientWeights = weights.weights
        let last = recipientWeights.lastIndex { $0 > 0 }!
        precondition(mass.isFinite && momentum.x.isFinite && momentum.y.isFinite && totalEnergy.isFinite)

        var fraction = 0.0
        var previous = SIMD4<Double>.zero
        let total = SIMD4(mass, momentum.x, momentum.y, totalEnergy)
        let spacing = SIMD4(mass.ulp, momentum.x.ulp, momentum.y.ulp, totalEnergy.ulp)
        let increments = recipientWeights.enumerated().map { index, weight -> Deposit.Increment in
            guard weight > 0 else { return Deposit.Increment(mass: 0, momentum: .zero, totalEnergy: 0) }
            fraction = min(1, fraction + weight)
            // Round cumulative shares to a grid on which both the shares and their differences are exact.
            let steps = ((total * fraction) / spacing).rounded(.toNearestOrEven)
            let cumulative = index == last ? total : steps * spacing
            let delta = cumulative - previous
            previous = cumulative
            return Deposit.Increment(mass: delta[0], momentum: SIMD2(delta[1], delta[2]), totalEnergy: delta[3])
        }
        self = PendingInventory()
        return Deposit(weights: recipientWeights, increments: increments)
    }
}
