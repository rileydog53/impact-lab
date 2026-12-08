import Foundation
import ImpactPhysics

func transferCheck() throws {
    func checked(_ result: Deposit?, _ label: String) -> Deposit {
        require(result != nil, "solid-to-gas transfer: no deposit for \(label)")
        return result!
    }

    func totals(_ deposit: Deposit) -> SIMD4<Double> {
        deposit.increments.reduce(.zero) { sum, cell in
            sum + SIMD4(cell.mass, cell.momentum.x, cell.momentum.y, cell.totalEnergy)
        }
    }

    // A fixed seed makes any failing case reproducible.
    var seed: UInt64 = 0x4a4
    func random() -> Double {
        seed = 6364136223846793005 &* seed &+ 1442695040888963407
        return Double(seed >> 11) * 0x1p-53
    }

    var worstScaledError = 0.0
    for trial in 0..<1000 {
        let nodeCount = 2 + trial % 15
        let cellCount = 1 + trial % 11
        let masses = (0..<nodeCount).map { _ in 10 * random() }
        let velocities = (0..<nodeCount).map { _ in SIMD2(40 * random() - 20, 40 * random() - 20) }
        let internalEnergy = 50 * random()
        let chemicalEnergy = 100 * random()
        let removed = RemovedMaterial(nodeMass: masses, nodeVelocity: velocities,
                                      internalEnergyPerMass: internalEnergy, releasedChemicalEnergy: chemicalEnergy)
        let volumes = (0..<cellCount).map { $0 % 4 == 1 ? 0.0 : 0.125 + random() }
        let weights = (0..<cellCount).map { _ in 0.125 + random() }
        let result = checked(deposit(removed, recipientVolumes: volumes, weights: weights), "trial \(trial)")

        let px = zip(masses, velocities).map { $0 * $1.x }
        let py = zip(masses, velocities).map { $0 * $1.y }
        let energy = zip(masses, velocities).map { mass, velocity in
            mass * (internalEnergy + 0.5 * (velocity.x * velocity.x + velocity.y * velocity.y))
        }.reduce(chemicalEnergy, +)
        let mass = masses.reduce(0, +)
        let expected = SIMD4(mass, px.reduce(0, +), py.reduce(0, +), energy)
        let scale = SIMD4(mass, px.map(abs).reduce(0, +), py.map(abs).reduce(0, +), energy)
        let actual = totals(result)
        for component in 0..<4 {
            let scaledError = abs(actual[component] - expected[component]) / scale[component]
            require(scaledError <= 16 * Double.ulpOfOne, "solid-to-gas transfer: trial \(trial), component \(component)")
            worstScaledError = max(worstScaledError, scaledError)
        }
        require(abs(result.weights.reduce(0, +) - 1) <= 8 * Double.ulpOfOne,
                "solid-to-gas transfer: weights did not normalize in trial \(trial)")

        var pending = PendingInventory()
        pending.store(removed)
        let stored = SIMD4(pending.mass, pending.momentum.x, pending.momentum.y, pending.totalEnergy)
        require(totals(pending.release(into: result)) == stored,
                "solid-to-gas transfer: pending release changed totals in trial \(trial)")
    }
    print("Solid-to-gas transfer: 1,000 trials, worst scaled conservation error \(worstScaledError).")

    let opposed = RemovedMaterial(nodeMass: [1, 1], nodeVelocity: [SIMD2(-3, 0), SIMD2(3, 0)],
                                  internalEnergyPerMass: 4, releasedChemicalEnergy: 5)
    let oneOpen = checked(deposit(opposed, recipientVolumes: [0, 2], weights: [99, 1]), "one open cell")
    require(oneOpen.weights == [0, 1], "solid-to-gas transfer: closed cell retained weight")
    let closed = oneOpen.increments[0]
    require(closed.mass == 0 && closed.momentum == .zero && closed.totalEnergy == 0,
            "solid-to-gas transfer: closed cell received conserved quantities")
    let open = oneOpen.increments[1]
    let density = open.conservedDensities(openVolume: 2)
    require(density.rho == 1 && density.mx == 0 && density.my == 0 && density.E == 11,
            "solid-to-gas transfer: wrong conserved density increments")
    let meanVelocity = open.momentum / open.mass
    let shortcutEnergy = 0.5 * open.mass * (meanVelocity.x * meanVelocity.x + meanVelocity.y * meanVelocity.y)
    let nodalEnergy = open.totalEnergy - open.mass * opposed.internalEnergyPerMass - opposed.releasedChemicalEnergy
    require(nodalEnergy == 9 && shortcutEnergy == 0, "solid-to-gas transfer: wrong kinetic energy for opposed nodes")
    print("Solid-to-gas transfer: nodal kinetic energy \(nodalEnergy), mean-velocity shortcut \(shortcutEnergy), lost \(nodalEnergy - shortcutEnergy).")

    require(deposit(opposed, recipientVolumes: [0, 0], weights: [1, 1]) == nil,
            "solid-to-gas transfer: fully closed grid accepted a deposit")
    var pending = PendingInventory()
    if deposit(opposed, recipientVolumes: [], weights: []) == nil {
        pending.store(opposed)
    }
    require(pending.mass == 2 && pending.momentum == .zero && pending.totalEnergy == 22,
            "solid-to-gas transfer: empty recipient list did not preserve the removed material")

    let stripVelocity = SIMD2<Double>(4, -2)
    let strip = RemovedMaterial(nodeMass: [0.25, 0.5, 1, 2.25],
                                 nodeVelocity: Array(repeating: stripVelocity, count: 4),
                                 internalEnergyPerMass: 3, releasedChemicalEnergy: 0)
    let volumes = [0.5, 0, 0.25, 2]
    let stripDeposit = checked(deposit(strip, recipientVolumes: volumes, weights: [1, 50, 2, 1]), "moving strip")
    for index in volumes.indices where volumes[index] > 0 {
        let cell = stripDeposit.increments[index]
        let gas = cell.conservedDensities(openVolume: volumes[index])
        require(SIMD2(gas.mx, gas.my) / gas.rho == stripVelocity,
                "solid-to-gas transfer: deposited gas velocity differs from the strip")
    }

    // A second removal while waiting adds nonzero signed momentum to the pending inventory.
    pending.store(strip)
    let released = pending.release(into: stripDeposit)
    require(totals(released) == SIMD4(6, 16, -8, 74),
            "solid-to-gas transfer: pending material did not come back exactly")
    require(pending.mass == 0 && pending.momentum == .zero && pending.totalEnergy == 0,
            "solid-to-gas transfer: release did not clear pending inventory")
    require(totals(pending.release(into: stripDeposit)) == .zero,
            "solid-to-gas transfer: releasing again duplicated material")
    print("Solid-to-gas transfer: closed cells, pending inventory, and moving strip passed.")
}
