import Foundation
import ImpactPhysics

/// `--playback-blend`: numerical checks of the smooth-playback in-between pictures (illustrative, never measured).
/// 1. At fraction 0 and 1 the blended positions equal the calculated frames exactly.
/// 2. A midpoint lies between the two frames, node by node.
/// 3. A pair of frames whose shape differs (a different number of nodes) is never blended.
func playbackBlendCheck() throws {
    var run = try AssemblyRun(AssemblyScene.bendingFractureExample())
    var replay = AssemblyReplay(run)
    while run.step(recording: &replay) {}
    replay.finish(run)
    let frames = replay.frames
    require(frames.count > 3, "playback blend: too few frames (\(frames.count))")
    var pairs = 0, refused = 0
    for i in 0..<(frames.count - 1) {
        let a = frames[i], b = frames[i + 1]
        guard let start = a.blended(toward: b, fraction: 0), let end = a.blended(toward: b, fraction: 1),
              let mid = a.blended(toward: b, fraction: 0.5) else { refused += 1; continue }
        pairs += 1
        for k in a.bodies.indices {
            require(start.bodies[k].body.position == a.bodies[k].body.position, "blend at t=0 moved nodes (frame \(i))")
            require(end.bodies[k].body.position == b.bodies[k].body.position, "blend at t=1 moved nodes (frame \(i))")
            for n in a.bodies[k].body.position.indices {
                let p = a.bodies[k].body.position[n], q = b.bodies[k].body.position[n], m = mid.bodies[k].body.position[n]
                require(abs(m.x - (p.x + q.x) / 2) < 1e-12 && abs(m.y - (p.y + q.y) / 2) < 1e-12, "midpoint off (frame \(i))")
            }
        }
        require(mid.energies.total == b.energies.total, "blend changed the recorded energies")
    }
    require(pairs > 0, "playback blend: no pair of frames could be blended")
    print("Playback blend: \(pairs) neighbouring pairs blended exactly at 0, 1 and the midpoint; \(refused) with a shape change refused.")
    // 3. Shape change: the first frame of a finer-mesh run has a different node count.
    var fine = AssemblyScene.bendingFractureExample()
    fine.meshResolution = .fine
    var fineRun = try AssemblyRun(fine)
    var fineReplay = AssemblyReplay(fineRun)
    _ = fineRun.step(recording: &fineReplay)
    fineReplay.finish(fineRun)
    let other = fineReplay.frames[0]
    require(other.bodies[0].body.position.count != frames[0].bodies[0].body.position.count, "playback blend: test meshes match")
    require(frames[0].blended(toward: other, fraction: 0.5) == nil, "frames with different node counts were blended")
    print("Playback blend: frames with different node counts are never blended.")
}
