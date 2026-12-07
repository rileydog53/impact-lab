# Sandbox feel: jobs and prompts (2026-12-07)

Joseph's goal: building your own scene is fast and fun. Each job below owns its own files, so they can run at the same time without colliding. External agents (Hydrogen, GPT, Antigravity) get UI and boilerplate only, never meshing, solver or physics. A Claude thread reviews every branch, wires them together and opens one PR; Joseph OKs the merge.

| Job | Who | Files it may change | Branch |
|---|---|---|---|
| 1 Shape mode (merge same-material bodies) | Claude (this thread) | `OutlineEditing.swift`, `AssemblyEditor.swift`, `GeometrySmoke.swift`, new `ShapeMode.swift` | `claude/project-thread-fi0hez` |
| 2 Smooth playback | Claude thread, Sonnet medium | `AssemblyExperiment.swift`, new `PlaybackBlend.swift` | `claude/smooth-playback` |
| 3 Drag and drop shapes and materials | Hydrogen | new `BuildPalette.swift`, `AssemblyCanvas.swift` (drop only), `AssemblyLab.swift` (place the palette) | `sandbox/drag-drop` |
| 4 Quick parts | GPT | new `QuickParts.swift` only | `sandbox/quick-parts` |
| 5 Construction shortcuts and add by numbers | Antigravity | new `SelectionTransforms.swift`, new `AddByNumbers.swift`, `AboutCredits.swift` (`ImpactLabCommands` only) | `sandbox/shortcuts` |
| 6 Integration | Claude (this thread) | wiring only: quick parts into the palette and menu, merge shortcut | `claude/project-thread-fi0hez` |

All paths are under `Sources/ImpactLab/`.

## Shared rules for every external agent (already inside each prompt)
- Read `CLAUDE.md` first and follow it (plain words, `.hoverHelp` for hover text, no credits on working screens).
- Touch only the files listed for your job. Do not touch `Sources/ImpactPhysics`, `Sources/ImpactGeometry`, tests, saved scenes, or CI.
- Build only with `scripts/build.sh build` on a Mac (never a bare `swift build` in a worktree). If you cannot build, say so; Swift 6.3 rejects slow-to-type-check expressions, so split long expressions.
- Push your branch and open a DRAFT pull request against `main`. Never merge, never force-push.
- Report: what you did, what you could not check, what you guessed.

## Job 1: Shape mode (this thread)
What exists: `join(target:with:)` in `OutlineEditing.swift` unions two outlines with Clipper2 (`PolygonBoolean.join`) and the result meshes as one body. Gaps found 2026-12-07:
1. Hidden in Arrange, needs Multi-select or Shift-click, only two bodies.
2. Needs an exact touch; a hand-placed gap of a fraction of a millimetre refuses the join.
3. Keeps the first body's material even when the other is a different material, silently.
4. No word on what a merged body means physically.

Build:
- A visible "Shape mode" (toggle in the Components header): click bodies to pick them, one "Merge into one body" button for 2 or more.
- Same material only: refuse a merge across different materials with a plain note pointing to glue / bonded layers / breakable links. Compare material identity (provenance plus numbers), not the name.
- Close small gaps: bodies within a small distance (suggest a quarter of the body's mesh edge) merge as touching; say in the note how big the gap was. Bigger gaps keep the existing refusal.
- Tooltip: "A merged body acts as one solid piece, as if cut from one block. For a weld or glue seam, connect them with a breakable link instead."
- Keep fracture settings, supports and motion of the first-picked body; refuse bodies with different motion or supports with a plain note instead of guessing.
- Checks: extend `GeometrySmoke` (merge of 3 bodies, gap closing, different-material refusal, undo). Numerical: an L made from two merged blocks against the L-Bracket preset of the same size, same impact, through `ImpactCheck`; report node count and peak readings side by side. Report if the seam shows any duplicate nodes (it must not).

## Job 2: Smooth playback (Claude thread)
Playback shows the nearest saved frame (`frameIndex` in `AssemblyExperiment.tick`), which looks choppy when frames are sparse. Draw blended in-between pictures: when two neighbouring frames have the same mesh (same node count, no new fragments), blend node positions and colour values linearly by time; otherwise show the nearest frame. Blended pictures are an illustrative effect, not computed states: measurements, gauges and exports must keep reading real frames. One small note in the playback strip's tooltip saying in-between pictures are blended. Check: a headless test that blended positions at t = frame time equal the frame exactly, and a frame with a topology change is never blended. Measure frame rate before and after on the copper tear example.

## Job 3 prompt (Hydrogen)
See the code block "HYDROGEN" in the thread post; kept identical below.

```text
HYDROGEN: Impact Lab, drag and drop shapes and materials

Repo: github.com/rileydog53/impact-lab (Swift, SwiftUI + AppKit, macOS). Branch from origin/main: sandbox/drag-drop.
Read CLAUDE.md first and follow it. Plain everyday words on screen; hover text uses the existing `.hoverHelp(_:)` modifier (Sources/ImpactLab/HoverHelp.swift), not `.help`.

Goal: a person builds a scene by dragging. A slim palette shows shapes and materials; drag a shape onto the canvas to add it where it is dropped; drag a material onto a body on the canvas to give it that material.

You may change ONLY:
- new file Sources/ImpactLab/BuildPalette.swift
- Sources/ImpactLab/AssemblyCanvas.swift (add a drop destination; do not change drawing or the existing mouse handling)
- Sources/ImpactLab/AssemblyLab.swift (place the palette next to the canvas, around line 54 where AssemblyCanvas is created)

Use what exists (read these, do not change them):
- Shapes: `OutlinePrimitive.allCases` (OutlineEditing.swift, has .icon) and `WorkshopGeometry.allCases` (AssemblyWorkshop.swift, has .icon). Insert with `experiment.insertOutline(_:)` / `experiment.insert(_:)`; both return the new body's UUID. Then move it to the drop point with `experiment.updatePart(id) { $0.center = experiment.snapped(worldPoint) }`.
- Materials: `MaterialProfile.library` grouped by `MaterialProfile.Group.allCases`, display name `profile.plainName` (see `libraryMenu` in AssemblyEditor.swift). Apply with `experiment.assignMaterial(profile, to: bodyID, target: .body, elasticOnly: MaterialTarget.body.requiresElastic(in: part))`.
- Canvas coordinates: AssemblyCanvas has a projection with `world(_ p: CGPoint) -> Point`; the private `part(at:)` finds the body under a world point (you may make it fileprivate/internal if needed).
- Editing is allowed only when `experiment.canEdit`; disable the palette otherwise. Respect `AssemblyScene.maximumParts`.
- Use SwiftUI `.draggable` / `.dropDestination` with a small Codable+Transferable payload enum defined in BuildPalette.swift (shape case by rawValue, material case by profile id).

Details:
- Palette: two sections, "Shapes" and "Materials", icons with short labels, collapsible, about 70 pt wide; materials as small coloured swatches with the plain name under them, grouped like the existing menu.
- Dropping a material on empty space does nothing and shows nothing scary. Dropping on a body highlights the body while hovering if that is simple; skip the highlight if it needs drawing changes.
- Every drop is one undo step (the experiment's edit/update functions already record undo).
- Leave a clearly marked spot in the palette for a third section "Quick parts" (another agent builds `QuickPart` in QuickParts.swift; do not create it).

Do not touch Sources/ImpactPhysics, Sources/ImpactGeometry, tests, CI, saved scenes. Build only with `scripts/build.sh build` on a Mac (never a bare `swift build`); if you cannot build, say so. Swift 6.3 is strict about slow-to-type-check expressions, so keep expressions short.
Push the branch, open a DRAFT pull request to main, never merge or force-push. Report: what you did, what you could not check, what you guessed.
```

## Job 4 prompt (GPT)
```text
GPT: Impact Lab, quick parts (ready-made bodies)

Repo: github.com/rileydog53/impact-lab (Swift, SwiftUI, macOS). Branch from origin/main: sandbox/quick-parts.
Read CLAUDE.md first and follow it. Plain everyday words.

Goal: one click gives a ready-made body with a real material and a sensible size, so a person can set up a scene in seconds.

You may change ONLY one new file: Sources/ImpactLab/QuickParts.swift. Nothing else (no menus, no wiring; another job wires it in).

In that file:
1. `struct QuickPart: Identifiable, Hashable` with `id` (stable string), `name` (plain, e.g. "Steel plate"), `icon` (SF Symbol), `detail` (one short line, e.g. "100 × 10 mm, structural steel"), and how to build it.
2. `static let all: [QuickPart]` with about 10 parts: steel plate 100 × 10 mm, thick steel block 60 × 50 mm, steel ball 10 mm, copper sheet 100 × 3 mm, aluminium plate 100 × 6 mm, glass pane 100 × 5 mm, concrete block 100 × 60 mm, rubber pad 60 × 10 mm, lab bench (fixed), titanium ball 10 mm. Pick materials from `MaterialProfile.library` by id. Read the ids from Sources/ImpactPhysics/MaterialProfile.swift (for example "structural-steel-a36", "copper-c11000-annealed", "aluminum-6061-t6") and the library list; if a material you want is not in the library, leave that part out and list it in your report. Do not invent material numbers.
3. `extension AssemblyExperiment { @discardableResult func insertQuickPart(_ quick: QuickPart, at world: Point? = nil) -> UUID? }` that:
   - builds the body like `WorkshopGeometry.makePart(number:)` does (Sources/ImpactLab/AssemblyWorkshop.swift) and inserts it the way `insert(_:)` does (read both); round bodies use shape .round; the bench uses `WorkshopGeometry.bench`.
   - applies the material with `assignMaterial(profile, to: id, target: .body, elasticOnly: MaterialTarget.body.requiresElastic(in: part))`.
   - moves the body to `world` (snapped with `snapped(_:)`) when given.
   - names the body after the part ("Steel plate 1"); respects `canEdit` and `AssemblyScene.maximumParts`; returns nil when it cannot insert.
4. `struct QuickPartsMenu: View` with a `Menu("Quick parts")` listing `QuickPart.all` (icon + name, detail as `.help`) that calls `insertQuickPart`.
Keep it one undo step per insert if the existing functions allow; if they produce two undo steps, say so in the report rather than changing other files.

Do not touch any other file. Build only with `scripts/build.sh build` on a Mac (never a bare `swift build`); if you cannot build, say so. Swift 6.3 is strict about slow-to-type-check expressions, so keep expressions short.
Push the branch, open a DRAFT pull request to main, never merge or force-push. Report: what you did, what you could not check, what you guessed.
```

## Job 5 prompt (Antigravity)
```text
ANTIGRAVITY: Impact Lab, construction shortcuts and "add by numbers"

Repo: github.com/rileydog53/impact-lab (Swift, SwiftUI, macOS). Branch from origin/main: sandbox/shortcuts.
Read CLAUDE.md first and follow it. Plain everyday words. This is UI boilerplate only: no physics, no meshing.

Goal: more ways to build. Keys to nudge, rotate and flip the selected bodies, and a small sheet to add a body by typing its size and position.

You may change ONLY:
- new file Sources/ImpactLab/SelectionTransforms.swift
- new file Sources/ImpactLab/AddByNumbers.swift
- Sources/ImpactLab/AboutCredits.swift, inside `struct ImpactLabCommands` only (menu items and keyboard shortcuts)

SelectionTransforms.swift: `extension AssemblyExperiment` with
- `nudgeSelection(by: Point)` moving every selected body (`selectedParts`) by the offset; arrow keys move by the grid step (`gridStep`, or 1 mm when it is 0), Shift+arrow by 10 times that.
- `rotateSelection(degrees:)` turning each selected body about the selection's centre (⌘R = 90°); read how AssemblyCanvas.swift rotates a body (its rotate handle) and use the same body field.
- `flipSelection(horizontal: Bool)`: for outline bodies mirror the points (see `reshape(_:to:action:)` in OutlineEditing.swift, keep holes valid), for structured shapes mirror the position about the selection centre only.
Each action is one undo step through `edit(_:_:)` or `updatePart`. Do nothing when `canEdit` is false.

AddByNumbers.swift: a sheet "Add body by numbers": shape picker (block, round body), width and height in mm, centre x and y in mm, a material picker from `MaterialProfile.library` (plain names, grouped as in `libraryMenu` in AssemblyEditor.swift). "Add" inserts with `insert(.block)` / `insert(.round)`, sets size and centre, and applies the material with `assignMaterial(...)`. Reject sizes below 1 mm or above 2 m with a plain note. Reuse `AssemblyNumberField` (AssemblyEditor.swift) if it fits.

Reaching the experiment from the menu: nothing does this yet. In SelectionTransforms.swift define a `FocusedValueKey` for the current `AssemblyExperiment` (and an `EnvironmentValues`-style accessor `focusedAssemblyExperiment`) plus a flag for showing the Add-by-numbers sheet. Do NOT attach it to any view: the integration step adds `.focusedSceneValue(...)` in AssemblyLab.swift and presents the sheet. Write down in your report exactly which one or two lines it must add.

AboutCredits.swift: in `ImpactLabCommands`, add a "Build" menu with Nudge left/right/up/down (arrow keys, plain and with Shift), Rotate 90° (⌘R, check it is free), Flip Left-Right, Flip Up-Down, and "Add Body by Numbers…" (⌘⇧N, check it is free). Items are disabled when there is no focused experiment or `canEdit` is false. Arrow keys must not fire while a text field has focus (menu shortcuts with bare arrow keys can steal them; if so, use ⌥+arrow and say so).

Do not touch any other file. Build only with `scripts/build.sh build` on a Mac (never a bare `swift build`); if you cannot build, say so. Swift 6.3 is strict about slow-to-type-check expressions, so keep expressions short.
Push the branch, open a DRAFT pull request to main, never merge or force-push. Report: what you did, what you could not check, what you guessed.
```
