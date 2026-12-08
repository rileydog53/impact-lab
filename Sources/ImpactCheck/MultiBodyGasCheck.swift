import Foundation
import ImpactPhysics
import simd

/// `--multibody-gas`: checks of `GasFlow.allBodies` (the gas sees and pushes every body, not only the one holding the pocket).
/// 1. One body only: the setting changes nothing (same numbers bit for bit as with it off).
/// 2. A soft block floating inside a pressurised cavity: off, the gas ignores it and it stays round and uncompressed;
///    on, the gas presses all round it, it shrinks, and the energy books close.
/// 3. The same scene with the bodies listed in the other order gives the same answer (no dependence on storage order).
/// Numerical checks only; they show the gas reaches other bodies and the books close, not that the pressures are right in detail.
func multiBodyGasCheck() throws {
    setvbuf(stdout, nil, _IOLBF, 0)
    let square: [[Double]] = [[-0.02, -0.02], [0.02, -0.02], [0.02, 0.02], [-0.02, 0.02]]
    let hole = (0..<24).map { k -> [Double] in
        let a = 2 * Double.pi * Double(k) / 24
        return [0.006 * cos(a), 0.006 * sin(a)]
    }
    func host(pressure: Double, all: Bool?) -> [String: Any] {
        var flow = [String: Any]()
        if let all { flow["allBodies"] = all }
        return ["name": "Block", "shape": "outline", "center": [0, 0], "support": "clampBottom",
                "outline": ["outer": square, "holes": [hole], "meshSize": 0.002],
                "material": ["young": 2e11, "density": 7800, "poisson": 0.3],
                "gasPocket": ["pressure": pressure, "flow": flow]]
    }
    let floater: [String: Any] = ["name": "Floater", "size": [0.004, 0.004], "center": [0, 0],
                                  "material": ["young": 5e6, "density": 1100, "poisson": 0.45]]
    func scene(_ parts: [[String: Any]], monitor: String) throws -> AssemblyScene {
        try AssemblyScene.document(try JSONSerialization.data(withJSONObject: ["duration": 2e-4, "monitor": monitor, "parts": parts] as [String: Any]))
    }
    func area(_ s: AssemblySimulation, _ index: Int) -> Double {
        let b = s.body(index)
        var total = 0.0
        for t in b.mesh.elements {
            let p = b.position[t.a], q = b.position[t.b], r = b.position[t.c]
            total += 0.5 * abs((q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x))
        }
        return total
    }
    struct Outcome { var ledger = 0.0, total = 0.0, kinetic = 0.0, pocketGas = 0.0, smallest = 1.0, cells = 0 }
    func run(_ scene: AssemblyScene, floater index: Int?) throws -> Outcome {
        var s = try AssemblySimulation(scene, refinement: scene.resolution.rawValue, stepLimit: .infinity)
        require(s.failure == nil, "multi-body gas: \(s.failure ?? "")")
        let start = index.map { area(s, $0) } ?? 1
        var o = Outcome()
        while s.step() {
            let e = s.energies
            o.ledger = max(o.ledger, abs(e.total - s.initialEnergy) / (s.initialEnergy + abs(e.gripWork) + e.pocketReleased))
            if let index { o.smallest = min(o.smallest, area(s, index) / start) }
        }
        require(s.failure == nil, "multi-body gas run failed: \(s.failure ?? "")")
        let e = s.energies
        o.total = e.total; o.kinetic = e.kinetic; o.pocketGas = e.pocketGas
        o.cells = s.gasPocketReading(0)?.gridCells ?? 0
        return o
    }

    // 1. One body: the setting must change nothing.
    let alone = try run(try scene([host(pressure: 101_325, all: nil)], monitor: "Block"), floater: nil)
    let aloneOn = try run(try scene([host(pressure: 101_325, all: true)], monitor: "Block"), floater: nil)
    require(alone.total == aloneOn.total && alone.kinetic == aloneOn.kinetic && alone.pocketGas == aloneOn.pocketGas && alone.cells == aloneOn.cells,
            "multi-body gas: with one body the setting changed the result")
    print("One body: the setting changes nothing (energy \(alone.total) J/m identical, \(alone.cells) cells).")

    // 2. A soft block inside a 10-atmosphere cavity.
    let off = try run(try scene([host(pressure: 1e6, all: nil), floater], monitor: "Block"), floater: 1)
    let on = try run(try scene([host(pressure: 1e6, all: true), floater], monitor: "Block"), floater: 1)
    require(off.smallest > 0.999, "multi-body gas: with the setting off the floater changed size (\(off.smallest))")
    require(on.smallest < 0.99, "multi-body gas: gas did not press on the floater (smallest area ratio \(on.smallest))")
    require(on.ledger < 0.02, "multi-body gas: energy books off by \(100 * on.ledger)%")
    print(String(format: "Floater in a 10 atm cavity: off, smallest area %.4f of start; on, %.4f; ledger error %.1e; grid %d cells off, %d on.",
                 off.smallest, on.smallest, on.ledger, off.cells, on.cells))

    // 3. Order of the bodies does not matter.
    let swapped = try run(try scene([floater, host(pressure: 1e6, all: true)], monitor: "Block"), floater: 0)
    require(abs(swapped.smallest - on.smallest) < 1e-6 * max(1, on.smallest) + 1e-9 && abs(swapped.total - on.total) <= 1e-9 * abs(on.total) + 1e-12,
            "multi-body gas: listing the bodies in the other order changed the answer (\(swapped.smallest) vs \(on.smallest))")
    print(String(format: "Other body order: same answer (smallest area %.6f vs %.6f).", swapped.smallest, on.smallest))
}
