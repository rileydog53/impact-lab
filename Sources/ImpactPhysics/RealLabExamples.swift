import Foundation

/// Everyday lab examples built from Library materials (steel benches and rollers, natural rubber bodies).
/// The JSON here is identical to docs/lab-examples-real (checked by ImpactCheck --real-lab-examples) and is
/// read through the same scene-file reader as any imported file. Generated from the files; edit those first.
public enum RealLabExample: String, CaseIterable, Sendable {
    case rubber_block_on_bench = "Rubber Block Resting on a Steel Bench"
    case rubber_ball_drop = "Rubber Ball Dropped on a Steel Bench"
    case rubber_strip_sag = "Rubber Strip Sagging Under Its Weight"
    case rubber_bar_bend = "Rubber Bar Bent Over Steel Rollers"
    case hanging_rubber_blocks = "Hanging Rubber Blocks, Unloaded vs Preloaded"

    public var fileName: String {
        switch self {
        case .rubber_block_on_bench: "rubber-block-on-bench.json"
        case .rubber_ball_drop: "rubber-ball-drop.json"
        case .rubber_strip_sag: "rubber-strip-sag.json"
        case .rubber_bar_bend: "rubber-bar-three-point-bend.json"
        case .hanging_rubber_blocks: "hanging-rubber-blocks.json"
        }
    }

    public var description: String { (try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])?["description"] as? String ?? "" }

    public func scene() throws -> AssemblyScene { try AssemblyScene.document(Data(json.utf8)) }

    public var json: String {
        switch self {
        case .rubber_block_on_bench: #"""
{
  "description": "A rubber block set 0.5 mm above a steel bench (the bench is held fixed), with gravity on. It drops, settles and rocks gently on the bench. Check: the block weighs 27.36 N per metre of depth, and the average force the bench pushes back with, over the second half of the run, came out at 26.74 N (2.3% low; the block is still rocking, so this average is not a whole number of rocks). Elastic only, about 40 s to run on an M4 MacBook Air.",
  "gravity": 9.80665,
  "duration": 0.25,
  "parts": [
    { "name": "Steel bench", "size": [0.4, 0.03], "center": [0, -0.015], "support": "fixed",
      "material": { "profile": "structural-steel-a36", "elasticOnly": true } },
    { "name": "Rubber block", "size": [0.06, 0.05], "center": [0, 0.0255],
      "material": { "profile": "natural-rubber" } }
  ],
  "monitor": "Rubber block"
}
"""#
        case .rubber_ball_drop: #"""
{
  "description": "A rubber ball released from rest 40 mm above a steel bench (held fixed) falls, lands and bounces. Check before it lands: the ball's kinetic energy matches its weight times the distance fallen (39 mm) to better than 0.001%, so the fall is plain free fall (about 90 ms). On the bounce the ball's centre dips 0.55 mm below its resting height and comes back up to 57.9 mm, about 95% of where it started. That bounce height depends on the contact settings and mesh, so treat it as illustrative; the rubber here has no internal friction. About 30 s to run.",
  "gravity": 9.80665,
  "duration": 0.2,
  "parts": [
    { "name": "Steel bench", "size": [0.3, 0.03], "center": [0, -0.015], "support": "fixed",
      "material": { "profile": "structural-steel-a36", "elasticOnly": true } },
    { "name": "Rubber ball", "shape": "round", "size": [0.04, 0.04], "center": [0, 0.06],
      "material": { "profile": "natural-rubber" } }
  ],
  "monitor": "Rubber ball"
}
"""#
        case .rubber_strip_sag: #"""
{
  "description": "A rubber strip clamped at its left edge sags under its own weight. Beam theory (Timoshenko, plane strain, uniform load) predicts a static tip sag of 2.96 mm for 3 MPa rubber at 930 kg/m3. The app's time-averaged tip sag is 2.79 mm, 5.8% less than the prediction. Rubber that is almost incompressible (Poisson 0.48) makes the mesh act a little stiff, so this miss is expected and is not hidden. The tip swings between 0 and about 5.7 mm (twice the static value) because gravity switches on suddenly and there is no damping. About 5 s to run.",
  "gravity": 9.80665,
  "duration": 0.3,
  "parts": [
    { "name": "Rubber strip", "size": [0.15, 0.025], "center": [0, 0], "support": "clampLeft", "refinement": "x4",
      "material": { "profile": "natural-rubber" } }
  ],
  "gauges": [ { "body": "Rubber strip", "name": "Tip", "location": [0.07, 0] } ],
  "monitor": "Rubber strip"
}
"""#
        case .rubber_bar_bend: #"""
{
  "description": "A rubber bar rests on two steel rollers (held fixed) 260 mm apart under gravity, and a small rubber weight is lowered onto its midspan at 0.2 m/s. Measured with the weight removed, the bar's own sag at midspan is 2.24 mm against 2.60 mm from beam theory (plane strain), so the app is 13.6% too stiff here: the bar uses the standard mesh (3 rows of triangles through its thickness) to keep the run near 40 s, and near-incompressible rubber (Poisson 0.48) stiffens a coarse mesh. With the weight on, the midspan swings down to about 5.7 mm in 0.12 s. A stiffer weight was not tried because it would slow the run a lot. Elastic only, no fracture.",
  "gravity": 9.80665,
  "duration": 0.12,
  "parts": [
    { "name": "Rubber bar", "size": [0.3, 0.025], "center": [0, 0],
      "material": { "profile": "natural-rubber" } },
    { "name": "Left steel roller", "shape": "round", "size": [0.025, 0.025], "center": [-0.13, -0.02501], "support": "fixed",
      "material": { "profile": "structural-steel-a36", "elasticOnly": true } },
    { "name": "Right steel roller", "shape": "round", "size": [0.025, 0.025], "center": [0.13, -0.02501], "support": "fixed",
      "material": { "profile": "structural-steel-a36", "elasticOnly": true } },
    { "name": "Weight", "size": [0.03, 0.03], "center": [0, 0.0285], "velocity": [0, -0.2],
      "material": { "profile": "natural-rubber" } }
  ],
  "monitor": "Rubber bar"
}
"""#
        case .hanging_rubber_blocks: #"""
{
  "description": "Two equal rubber blocks hang from a steel ceiling (held fixed) on equal springs, with gravity on. The left spring starts unloaded, so its block drops and bounces about the equilibrium stretch m·g/k = 7.30 mm (block 1.488 kg per metre of depth, spring 2000). In the app it swings between 0 and 14.60 mm below its start, centred on 7.30 mm, with a period of 171 ms, as for a spring and mass. The right spring is preloaded by that stretch, so its block starts in equilibrium and stays almost still (peak speed 0.0002 m/s). About 45 s to run.",
  "gravity": 9.80665,
  "duration": 0.5,
  "parts": [
    { "name": "Steel ceiling", "size": [0.3, 0.03], "center": [0, 0.115], "support": "fixed",
      "material": { "profile": "structural-steel-a36", "elasticOnly": true } },
    { "name": "Unloaded side", "size": [0.04, 0.04], "center": [-0.07, 0],
      "material": { "profile": "natural-rubber" } },
    { "name": "Preloaded side", "size": [0.04, 0.04], "center": [0.07, 0],
      "material": { "profile": "natural-rubber" } }
  ],
  "connections": [
    { "first": "Steel ceiling", "second": "Unloaded side", "firstAnchor": [-0.4667, -1], "secondAnchor": [0, 1], "stiffness": 2000 },
    { "first": "Steel ceiling", "second": "Preloaded side", "firstAnchor": [0.4667, -1], "secondAnchor": [0, 1], "stiffness": 2000, "preload": 0.0072962 }
  ],
  "monitor": "Unloaded side"
}
"""#
        }
    }
}
