import Foundation
import ImpactPhysics

/// `ImpactCheck --job-examples [only=<word>]`: the phase 2 scene pack (JobExample) and the gas-pocket showcase on flowing gas.
/// 1. Every job example builds, runs to its end without a solver failure, and closes its energy books (within 2%).
///    Wall time is printed so slow ones can be labelled on the start screen.
/// 2. The gas-pocket showcase, run with the uniform gas and with the flowing gas: both finish, books within 2%, and the pocket's
///    peak size agrees within 15%. This is the check behind switching that showcase to flowing gas.
/// Numerical bookkeeping only: a closed ledger and a finished run do not show the result is right in detail.
func jobExamplesCheck() throws {
    setvbuf(stdout, nil, _IOLBF, 0)
    let args = CommandLine.arguments
    let only = args.first { $0.hasPrefix("only=") }.map { String($0.dropFirst(5)).lowercased() }

    struct Result {
        var ledger = 0.0, seconds = 0.0, steps = 0, time = 0.0, pieces = 1, maxVolumeRatio = 1.0
        var failure: String?, stopped = false, released = 0.0, kinetic = 0.0, fracture = 0.0
    }
    func run(_ scene: AssemblyScene, timeout: Double) -> Result {
        let clock = Date()
        var r = Result()
        var s: AssemblySimulation
        do { s = try AssemblySimulation(scene) } catch { r.failure = "could not start: \(error)"; return r }
        if let issue = s.initialIssue { r.failure = issue; return r }
        while s.time < scene.duration - 1e-15 {
            guard s.step() else { break }
            r.steps += 1
            let e = s.energies
            if s.initialEnergy + e.pocketReleased > 0 {
                r.ledger = max(r.ledger, abs(e.total - s.initialEnergy) / (s.initialEnergy + abs(e.gripWork) + e.pocketReleased))
            }
            if let p = s.gasPocketReading(0), p.startVolume > 0 { r.maxVolumeRatio = max(r.maxVolumeRatio, p.volume / p.startVolume) }
            if Date().timeIntervalSince(clock) > timeout { r.stopped = true; break }
        }
        r.failure = s.failure
        let e = s.energies
        r.released = e.pocketReleased; r.kinetic = e.kinetic; r.fracture = e.fracture
        r.pieces = (0..<s.bodyCount).compactMap { s.fractureReading($0)?.pieces }.reduce(0, +)
        r.time = s.time
        r.seconds = Date().timeIntervalSince(clock)
        return r
    }
    func describe(_ r: Result, duration: Double) -> String {
        String(format: "t %.1f of %.1f µs in %d steps, %.0f s wall; %@worst ledger %.2e; pieces %d; pocket peak %.2fx; released %.1f J/m, fracture %.1f J/m, kinetic %.1f J/m",
               r.time * 1e6, duration * 1e6, r.steps, r.seconds,
               r.failure.map { "FAILED: \($0); " } ?? (r.stopped ? "STOPPED at time limit; " : ""),
               r.ledger, r.pieces, r.maxVolumeRatio, r.released, r.fracture, r.kinetic)
    }

    print("Phase 2 job examples (numerical bookkeeping only; nothing here is a real-world validation).")
    for example in JobExample.allCases where only == nil || "\(example)".lowercased().contains(only!) {
        let scene = try example.scene()
        let r = run(scene, timeout: 900)
        print("\(example.rawValue): " + describe(r, duration: scene.duration))
        require(r.failure == nil, "\(example.rawValue): \(r.failure ?? "")")
        require(!r.stopped, "\(example.rawValue): did not finish in 900 s")
        require(r.time >= scene.duration - 1e-9, "\(example.rawValue): ended early at \(r.time) s")
        require(r.ledger < 0.02, "\(example.rawValue): energy books off by \(100 * r.ledger)%")
    }

    if only == nil || only == "gaspocket" {
        let flowScene = try ShowcasePreset.gasPocket.scene()
        require(flowScene.parts[0].gasPocket?.flow != nil, "gas-pocket showcase is not on the flowing gas")
        var uniformScene = flowScene
        uniformScene.parts[0].gasPocket!.flow = nil
        let uniform = run(uniformScene, timeout: 900)
        let flow = run(flowScene, timeout: 900)
        print("Gas pocket showcase, uniform gas: " + describe(uniform, duration: flowScene.duration))
        print("Gas pocket showcase, flowing gas: " + describe(flow, duration: flowScene.duration))
        for (name, r) in [("uniform", uniform), ("flowing", flow)] {
            require(r.failure == nil && !r.stopped && r.time >= flowScene.duration - 1e-9, "gas pocket showcase (\(name)) did not finish: \(r.failure ?? "")")
            require(r.ledger < 0.02, "gas pocket showcase (\(name)): energy books off by \(100 * r.ledger)%")
        }
        let ratio = flow.maxVolumeRatio / uniform.maxVolumeRatio
        print(String(format: "  pocket peak size, flowing over uniform: %.3f", ratio))
        require(abs(ratio - 1) < 0.15, "gas pocket showcase: flowing gas peak size differs from the uniform gas by \(100 * (ratio - 1))%")
    }
    print("PASS: job examples run and close their books (numerical only).")
}
