import Foundation
import ImpactPhysics
import simd

// `ImpactCheck --consumed-charge`: a solid charge that burns away into the open gas (J6).
// Numbers here are test scenes, not real objects: the charge's burn time, energy, gas share and density are the
// category's TYPICAL, UNCHECKED values (PocketFill); its stiffness and the blocks' material are guesses for the test.

private let cell = 1e-3                       // lattice square and gas cell, 1 mm
private let block = Material(young: 2e9, density: 1000, poisson: 0.3)   // light test block (guess)
private let frame = Material(young: 200e9, density: 7800, poisson: 0.3) // rigid box wall (fixed; values unused)

private func squares(_ i0: Int, _ i1: Int, _ j0: Int, _ j1: Int) -> [(Int, Int)] {
    var out: [(Int, Int)] = []
    for j in j0..<j1 { for i in i0..<i1 { out.append((i, j)) } }
    return out
}

private func chargeBody(key: Int, _ cells: [(Int, Int)], fill: String, velocity: Point = .zero) -> OpenGasBody {
    OpenGasBody(key: key, mesh: OpenGasBody.latticeMesh(cells, size: cell), material: block, velocity: velocity,
                charge: ConsumedCharge(fill: PocketFill(id: fill)!, triggerTime: 0))
}

private func blockBody(key: Int, _ cells: [(Int, Int)]) -> OpenGasBody {
    OpenGasBody(key: key, mesh: OpenGasBody.latticeMesh(cells, size: cell), material: block)
}

/// Runs until the charge is gone (plus `extra` steps) or `maxSteps`; records the books every step.
private func run(_ scene: inout OpenGasScene, maxSteps: Int, extra: Int = 0, every: (OpenGasBooks) -> Void = { _ in }) throws -> Int {
    var gone = -1
    for s in 0..<maxSteps {
        guard scene.step() else { throw ConsumedChargeFailure.step("step \(s) failed at t = \(scene.time): \(scene.failure); area \(scene.books().chargeArea)") }
        let b = scene.books()
        every(b)
        if gone < 0 && b.chargeArea == 0 { gone = s }
        if gone >= 0 && s >= gone + extra { return s + 1 }
    }
    return maxSteps
}

private enum ConsumedChargeFailure: Error { case step(String), failed(Int) }

private func line(_ ok: Bool, _ text: String) -> Bool {
    print("  \(ok ? "PASS" : "FAIL")  \(text)")
    return ok
}

func consumedChargeCheck() throws {
    var failures = 0
    func expect(_ ok: Bool, _ text: String) { if !line(ok, text) { failures += 1 } }
    print("Consumed charge (TYPICAL, UNCHECKED category values; a numbers check, not checked against experiments)")

    // 1. Closed rigid box: mass, momentum, energy.
    do {
        let ring = squares(0, 20, 0, 20).filter { $0.0 < 2 || $0.0 >= 18 || $0.1 < 2 || $0.1 >= 18 }
        var settings = OpenGasSettings(cellSize: cell)
        settings.marginCells = 3
        var scene = OpenGasScene(bodies: [
            OpenGasBody(key: 0, mesh: OpenGasBody.latticeMesh(ring, size: cell), material: frame, fixed: true),
            chargeBody(key: 1, squares(7, 13, 7, 13), fill: "slow-propellant"),
        ], settings: settings)
        let start = scene.books()
        var worstMass = 0.0, worstP = 0.0, worstE = 0.0
        let firstStep = start.stableStep
        var shrank = false
        let chargeMass = start.chargeArea * PocketFill(id: "slow-propellant")!.density!
        let gasMass0 = start.gasMass
        let steps = try run(&scene, maxSteps: 40_000, extra: 50) { b in
            worstMass = max(worstMass, abs(b.totalMass - start.totalMass) / (chargeMass + gasMass0))
            let pScale = (2 * b.released * chargeMass).squareRoot()
            if pScale > 0 { worstP = max(worstP, simd_length(b.totalMomentum - start.totalMomentum) / pScale) }
            if b.released > 0 { worstE = max(worstE, abs(b.balance - start.balance) / b.released) }
            if b.stableStep < firstStep * (1 - 1e-12) { shrank = true }
        }
        let end = scene.books()
        print(String(format: "  closed box: %d steps, t = %.3f ms, charge area left %.3g m2, released %.4g J/m, gas substeps %d, retries %d, retired %d",
                     steps, scene.time * 1e3, end.chargeArea, end.released, scene.gasSubsteps, scene.retries, scene.retiredElements))
        print("    deposits that had to wait (no open cell next to them): \(scene.pendingStores), pending flushes: \(scene.pendingFlushes)")
        print(String(format: "    gas repairs kept after 3 shorter tries: %d cell clamps, mass %.3g kg/m, energy %.3g J/m, momentum (%.3g, %.3g) N s/m",
                     scene.acceptedClamps, scene.repairMass, scene.repairEnergy, scene.repairMomentum.x, scene.repairMomentum.y))
        print(String(format: "    books: lost mass %.3g, added mass %.3g, vented %.3g kg/m; outside-air impulse book %.3g N s/m; box impulse (%.3g, %.3g)",
                     end.lostMass, end.addedMass, end.ventedMass, simd_length(end.outsideImpulse), end.fixedImpulse.x, end.fixedImpulse.y))
        expect(end.chargeArea < 1e-12, String(format: "charge burns away (area left %.3g m2)", end.chargeArea))
        expect(worstMass < 1e-9, String(format: "mass (charge + gas) constant: worst %.3g relative (limit 1e-9)", worstMass))
        expect(worstP < 1e-6, String(format: "momentum (solid + gas + box impulse) constant: worst %.3g of the charge's momentum scale (limit 1e-6)", worstP))
        expect(worstE < 1e-6, String(format: "energy (solid + gas - released) constant: worst %.3g of the released energy (limit 1e-6)", worstE))
        expect(!shrank, "solid step never shrinks as elements lose mass")
        expect(end.pendingMass == 0 && (scene.pendingStores == 0 || scene.pendingFlushes >= 1),
               "gas that had to wait for an open cell reached the gas (nothing left pending)")
    }

    // 2. Open air: the energy ledger closes within 2%.
    do {
        var settings = OpenGasSettings(cellSize: cell)
        settings.marginCells = 30
        var scene = OpenGasScene(bodies: [chargeBody(key: 0, squares(0, 6, 0, 6), fill: "slow-propellant")], settings: settings)
        let start = scene.books()
        var worstE = 0.0, worstMass = 0.0
        let steps = try run(&scene, maxSteps: 40_000, extra: 50) { b in
            if b.released > 0 { worstE = max(worstE, abs(b.balance - start.balance) / b.released) }
            worstMass = max(worstMass, abs(b.totalMass - start.totalMass) / start.totalMass)
        }
        let end = scene.books()
        print(String(format: "  open air: %d steps, t = %.3f ms, released %.4g J/m, vented %.4g J/m", steps, scene.time * 1e3, end.released, end.vented))
        expect(end.chargeArea < 1e-12, "charge burns away in open air")
        expect(worstE < 0.02, String(format: "energy ledger closes: worst %.3g of the released energy (limit 2%%)", worstE))
        expect(worstMass < 1e-9, String(format: "mass (with vented gas) constant: worst %.3g relative", worstMass))
    }

    // 3. Free-standing push, both categories: two light blocks either side, and one block on its own.
    var pushResult: [(key: Int, momentum: Point)] = []
    var pushBooks = OpenGasBooks()
    for (fill, centred) in [("slow-propellant", false), ("slow-propellant", true), ("fast-charge", false)] {
        var settings = OpenGasSettings(cellSize: cell)
        settings.marginCells = 40
        // Centred: the scene's mirror lines (x = 3 mm, y = 3 mm) on cell centres, so the grid is as symmetric as the scene.
        // The scene spans x -6..12 mm and y 0..6 mm, so lo + 40 cells + shift must put 3 mm at a cell centre.
        if centred { settings.gridShift = Point(0.5, 0.5) }
        var scene = OpenGasScene(bodies: [
            blockBody(key: 0, squares(-6, -2, 0, 6)),
            chargeBody(key: 1, squares(0, 6, 0, 6), fill: fill),
            blockBody(key: 2, squares(8, 12, 0, 6)),
        ], settings: settings)
        let steps = try run(&scene, maxSteps: 40_000, extra: 100)
        let m = scene.bodyMomenta()
        let left = m[0].momentum, right = m[1].momentum
        let asym = simd_length(left + right) / simd_length(right)
        let tag = fill + (centred ? ", grid centred on the scene" : ", default grid placement")
        print(String(format: "  %@ between two blocks: %d steps, t = %.3f ms, left block (%.4g, %.4g), right block (%.4g, %.4g) N s/m",
                     tag, steps, scene.time * 1e3, left.x, left.y, right.x, right.y))
        expect(left.x < 0 && right.x > 0, "\(tag): both blocks pushed away from the charge")
        if fill == "slow-propellant" && centred {
            expect(asym < 0.01, String(format: "\(tag): equal and opposite within 1%% (%.3g)", asym))
        } else if fill == "slow-propellant" {
            // Reported, not required: the shifted grid is not mirror-symmetric, which shows up mostly as a small sideways push.
            print(String(format: "    imbalance %.3g (along the push: %.3g), not required with the shifted grid", asym, abs(left.x + right.x) / right.x))
            pushResult = m
            pushBooks = scene.books()
        } else {
            // A sweeping front starts on one side, so the two sides need not match; reported only.
            print(String(format: "    (sweep runs left to right; imbalance %.3g, not required)", asym))
        }

        if centred { continue }
        var single = OpenGasScene(bodies: [chargeBody(key: 1, squares(0, 6, 0, 6), fill: fill), blockBody(key: 2, squares(8, 12, 0, 6))],
                                  settings: settings)
        _ = try run(&single, maxSteps: 40_000, extra: 100)
        let p = single.bodyMomenta()[0].momentum
        expect(p.x > 0, String(format: "\(fill): single block beside the charge moves away from it (%.4g, %.4g) N s/m", p.x, p.y))
    }

    // 4. Determinism: the same scene with the bodies given in another order.
    do {
        var settings = OpenGasSettings(cellSize: cell)
        settings.marginCells = 40
        var scene = OpenGasScene(bodies: [
            blockBody(key: 2, squares(8, 12, 0, 6)),
            blockBody(key: 0, squares(-6, -2, 0, 6)),
            chargeBody(key: 1, squares(0, 6, 0, 6), fill: "slow-propellant"),
        ], settings: settings)
        _ = try run(&scene, maxSteps: 40_000, extra: 100)
        let m = scene.bodyMomenta()
        let same = m.count == pushResult.count && zip(m, pushResult).allSatisfy { $0.key == $1.key && $0.momentum == $1.momentum }
            && scene.books().gasStored == pushBooks.gasStored
        expect(same, "shuffled body order gives the same answer, bit for bit")
    }

    // 5. Uniform-velocity strip (gas push on the charge off): the gas it makes moves exactly with it.
    do {
        var settings = OpenGasSettings(cellSize: cell)
        settings.marginCells = 12
        settings.gasPushesCharge = false
        let v = Point(30, -10)
        var scene = OpenGasScene(bodies: [chargeBody(key: 0, squares(0, 10, 0, 2), fill: "slow-propellant", velocity: v)], settings: settings)
        for _ in 0..<400 { guard scene.step() else { throw ConsumedChargeFailure.step("strip") } }
        let d = scene.deposited
        let u = d.momentum / d.mass
        let err = simd_length(u - v) / simd_length(v)
        print(String(format: "  strip: deposited %.4g kg/m, mean gas velocity (%.12g, %.12g) m/s", d.mass, u.x, u.y))
        expect(d.mass > 0 && err < 1e-9, String(format: "deposited gas has the strip's velocity (relative error %.3g)", err))
    }

    // 6. Last triangle beside a covered cell: it waits, then goes out exactly once when a cell opens.
    do {
        var pending = PendingInventory()
        let last = RemovedMaterial(nodeMass: [1e-4, 1e-4, 1e-4], nodeVelocity: [Point(3, 1), Point(3, 1), Point(2, 0)],
                                   internalEnergyPerMass: 50, releasedChemicalEnergy: 1.2e3)
        let blocked = OpenGasScene.depositOrStore(last, volumes: [0, 0], weights: [1, 1], pending: &pending)
        let stored = (pending.mass, pending.momentum, pending.totalEnergy)
        var flushes = 0
        var out = (mass: 0.0, momentum: Point.zero, energy: 0.0)
        for open in [[0.0, 0.0], [1e-6, 0.0], [1e-6, 2e-6], [1e-6, 2e-6]] {
            guard pending.mass > 0 else { continue }
            let probe = RemovedMaterial(nodeMass: [0], nodeVelocity: [.zero], internalEnergyPerMass: 0, releasedChemicalEnergy: 0)
            guard let w = deposit(probe, recipientVolumes: open, weights: [1, 1]) else { continue }
            let d = pending.release(into: w)
            flushes += 1
            for inc in d.increments { out.mass += inc.mass; out.momentum += inc.momentum; out.energy += inc.totalEnergy }
        }
        expect(blocked == nil && abs(stored.0 - 3e-4) < 1e-18, "last triangle with only covered cells goes to pending")
        expect(flushes == 1 && out.mass == stored.0 && out.momentum == stored.1 && out.energy == stored.2,
               "pending flushes exactly once, when a cell opens, with exactly what was stored")
    }

    print(failures == 0 ? "Consumed charge: all checks passed" : "Consumed charge: \(failures) check(s) FAILED")
    if failures > 0 { throw ConsumedChargeFailure.failed(failures) }
}
