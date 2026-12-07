import Foundation
import ImpactPhysics

/// `--gas-replay [quick]`: the flowing gas is kept in the replay for the gas picture.
/// 1. Still sealed air in a steel block: every recorded frame holds a gas picture, it reads about 1 atm and room
///    temperature inside the pocket, stays within the stored-cell and memory limits, and recording it leaves the solver's
///    final energies bit for bit what an unrecorded run gives (it is display only).
/// 2. Unless `quick`: the gas-pocket showcase (flowing gas, released energy): the picture shows pressure well above the
///    outside air at some frame, finite values, and a replay memory total that stays small.
/// Numerical checks only; they show the pictures are recorded and consistent, not that the gas flow itself is right.
func gasReplayCheck(quick: Bool) throws {
    func finite(_ g: GasFieldSnapshot) -> Bool {
        for k in g.pressure.indices where !g.pressure[k].isNaN {
            if !(g.pressure[k].isFinite && g.density[k].isFinite && g.temperature[k].isFinite
                 && g.velocityX[k].isFinite && g.velocityY[k].isFinite && g.pressure[k] > 0) { return false }
        }
        return true
    }

    let square: [[Double]] = [[-0.02, -0.02], [0.02, -0.02], [0.02, 0.02], [-0.02, 0.02]]
    let hole = (0..<24).map { k -> [Double] in
        let a = 2 * Double.pi * Double(k) / 24
        return [0.006 * cos(a), 0.006 * sin(a)]
    }
    let part: [String: Any] = ["name": "Block", "shape": "outline", "center": [0, 0], "support": "clampBottom",
                               "outline": ["outer": square, "holes": [hole], "meshSize": 0.002],
                               "material": ["young": 2e11, "density": 7800, "poisson": 0.3],
                               "gasPocket": ["pressure": 101_325, "flow": [String: Any]()]]
    let document: [String: Any] = ["duration": 0.0003, "monitor": "Block", "parts": [part]]
    let still = try AssemblyScene.document(try JSONSerialization.data(withJSONObject: document))

    var plain = try AssemblyRun(still)
    while plain.step() {}
    var run = try AssemblyRun(still)
    var replay = AssemblyReplay(run)
    while run.step() { replay.record(run) }
    replay.finish(run)
    require(run.simulation.failure == nil, "gas replay still run failed: \(run.simulation.failure ?? "")")
    require(run.simulation.energies.total == plain.simulation.energies.total && run.simulation.time == plain.simulation.time,
            "recording the gas picture changed the solver's result")
    require(replay.frames.count > 3 && replay.frames.allSatisfy { $0.gas.count == 1 }, "a replay frame has no gas picture")
    let first = replay.frames[1].gas[0]
    require(first.nx * first.ny <= GasFieldSnapshot.maxStoredCells, "stored gas picture is larger than its limit")
    let inside = replay.frames.last!.gas[0]
    require(replay.frames.allSatisfy { $0.gas.allSatisfy(finite) }, "gas picture holds a non-finite value")
    require(abs(inside.peakPressure / 101_325 - 1) < 0.01 && abs(inside.peakTemperature / 293.15 - 1) < 0.05,
            "still gas picture does not read 1 atm and room temperature (\(inside.peakPressure) Pa, \(inside.peakTemperature) K)")
    require(inside.peakSpeed < 1, "still gas picture shows motion (\(inside.peakSpeed) m/s)")
    let perFrame = replay.frames.last!.gasPayloadBytes
    print(String(format: "Still gas replay: %d frames, %d x %d cells (block %d), %.0f kB a frame, peak %.0f Pa, %.1f K, %.2g m/s; solver result unchanged by recording",
                 replay.frames.count, inside.nx, inside.ny, inside.block, Double(perFrame) / 1024,
                 inside.peakPressure, inside.peakTemperature, inside.peakSpeed))
    if quick { print("gas-replay quick: OK"); return }

    let scene = try ShowcasePreset.gasPocket.scene()
    require(scene.parts[0].gasPocket?.flow != nil, "gas-pocket showcase is not on the flowing gas")
    var showRun = try AssemblyRun(scene)
    var showReplay = AssemblyReplay(showRun)
    let clock = Date()
    while showRun.step() { showReplay.record(showRun) }
    showReplay.finish(showRun)
    require(showRun.simulation.failure == nil, "gas replay showcase failed: \(showRun.simulation.failure ?? "")")
    require(showReplay.frames.allSatisfy { $0.gas.count == 1 && finite($0.gas[0]) }, "showcase gas pictures missing or not finite")
    let g0 = showReplay.frames[0].gas[0]
    let peak = showReplay.frames.map { $0.gas[0].peakPressure }.max() ?? 0
    let total = showReplay.frames.reduce(0) { $0 + $1.gasPayloadBytes }
    print(String(format: "Showcase gas replay: %d frames, %d x %d cells, start peak %.2f atm, run peak %.2f atm, gas pictures %.1f MB, %.0f s",
                 showReplay.frames.count, g0.nx, g0.ny, g0.peakPressure / 101_325, peak / 101_325,
                 Double(total) / 1_048_576, Date().timeIntervalSince(clock)))
    require(peak > 1.5 * g0.ambientPressure, "showcase gas picture never rises above the outside air")
    require(total < 64 * 1_048_576, "gas pictures take too much memory (\(total) bytes)")
    print("gas-replay: OK")
}
