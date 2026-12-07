# Writing an Impact Lab scene JSON (guide for AI assistants)

Short version of [`SCENE_FORMAT.md`](SCENE_FORMAT.md), written so another AI (for example ChatGPT) can produce a file the app opens. Everything here was checked against `Sources/ImpactPhysics/SceneDocument.swift` (the reader), `AssemblyScene.swift`, `SettingIssues.swift` and the in-app guide `Sources/ImpactLab/SceneFormatGuide.swift`. Where the code and `SCENE_FORMAT.md` disagree, this guide follows the code and says so. Nothing here was run: no Swift toolchain was available, and none of the JSON below has been opened in the app or in `ImpactCheck`. The examples are modelled on files in `docs/scene-examples` and `docs/layered-examples`. What the solver computes, and what is illustrative, is a separate question this file does not answer.

## Rules to give the AI

1. Output one JSON object only (no comments, no trailing commas, no markdown inside the file).
2. Use only the settings listed below. **Unknown or misspelled keys are errors, not ignored.**
3. SI units: metres, seconds, m/s, pascals, kg/m³. Angles in degrees. x points right, y up. 2-D plane strain.
4. Leave out anything you do not need. Omitted settings take workshop defaults.
5. Every body needs a unique `name` and a `size` (outline bodies may omit `size`).
6. Bodies must start apart: leave a small clearance (a few millimetres). Overlapping or touching bodies still open, but Calculate stays disabled.

## Top-level fields (all optional except `parts` in practice)

| Field | Value | Default / range |
|---|---|---|
| `parts` | list of bodies | max 64 |
| `connections` | list of springs / breakable links | max 12 |
| `gauges` | list of measurement points | max 8 |
| `duration` | seconds | 0.12; 0.0001 to 2 |
| `gravity` | m/s² downward, or `true` (9.80665) | off; 0 to 50 |
| `bulkViscosity` | `true`, `false`, or `{ "linear": 0.06, "quadratic": 1.2 }` | off |
| `meshResolution` | `"standard"`, `"fine"`, `"extraFine"`, `"x4"` to `"x7"`, or integer 1 to 7 | standard |
| `monitor` | body name shown in the motion plot | first body |
| `relativeTo` | body name; must differ from the monitored body | none |
| `groups` | `[{ "members": ["A", "B"] }]` | none |
| `bodyOrder` | list of body names | file order |
| `heatSoftening`, `ductileTearing` | `true` / `false` | off. Accepted by the reader; **not described in SCENE_FORMAT.md or the in-app guide, and I did not trace what they do. Do not write them unless asked.** |
| `assemblyVersion` | must be `1` if present | 1 |
| `description`, `$schema` | free text / editor hint | accepted |

The timestep is never set by the file.

## Bodies (`parts[]`)

| Key | Meaning | Limits (from code) |
|---|---|---|
| `name` | required text | 1 to 48 characters, unique |
| `shape` | `block` (alias rectangle), `enclosure` (hollow, alias hollow), `round` (aliases circle, ellipse), `outline` (alias polygon) | default `block`, or `outline` if `outline` given |
| `size` | `[width, height]` in m; for `round`, the two diameters | each 0.0005 to 10 m accepted |
| `center` | `[x, y]` body centre, m | each -10 to 10 |
| `angle` | degrees, counter-clockwise | -360 to 360 |
| `velocity` | `[vx, vy]` m/s, uniform | each -1000 to 1000 (code). SCENE_FORMAT.md says 150; the code and in-app guide say 1000, with advisory notes above 150 and 300. |
| `wall` | enclosure wall thickness, m | 0.005 to 0.4 x smaller size |
| `material` | see below | soft elastic (E 1 MPa, 1000 kg/m³, nu 0) |
| `plasticity` | custom materials only | see below |
| `fracture` | `{ "strengthFraction": 0.03, "energy": 7 }` or `{ "strength": Pa, "energy": J/m² }` (not both strength forms; `energy` required with `strength`); optional `meshPattern` `aligned`/`staggered` | fraction 0.005 to 0.08, energy 0.5 to 50 (fraction form); strength 1e4 to 4e9 Pa, energy 0.5 to 1e6 (real-unit form) |
| `refinement` | this body's mesh level, same values as `meshResolution` | scene mesh |
| `notch` | `{ "centerFraction", "widthFraction", "depthFraction" }` (defaults 0, 0.2, 0.2); not with `bondedLayer` | |
| `support` | `fixed` (rigid bench, never moves, ignores gravity, cannot have fracture or plasticity), `clampLeft`, `clampRight`, `clampBottom`, `clampTop` (aliases like `bench`, `ground` exist) | |
| `friction` | 0 to 2 | typical value for the material pair |
| `grip` | `{ "edge": "left/right/bottom/top", "velocity": [vx, vy], "ramp": s }`, all three required | speed at most 10 m/s, ramp 1e-7 to 10 s; not on a fixed support |
| `outline` | `{ "outer": [[x,y],...], "holes": [...], "meshSize": m }` | `outer` required; >= 3 points; see SCENE_FORMAT.md |
| `gasPocket` | passed through as written | **Not covered in the other docs; do not write it.** |
| `id` | optional UUID or readable text used as an alias | generated |

At least one body must not be a `fixed` support.

## Materials: three ways

```json
"material": "aluminum-6061-t6"
"material": { "profile": "structural-steel-a36", "elasticOnly": true }
"material": { "young": 3e9, "density": 1200, "poisson": 0.35 }
```

- A library material is named by its **profile id** (lower-case, hyphenated); the reader also accepts the profile's display name, case-insensitive. An unknown name is an error that lists every available id, so one failed open tells you the full list.
- Ids verified in code: `structural-steel-a36`, `stainless-304-annealed`, `aluminum-6061-t6`, `copper-c11000-annealed` (the four reference profiles with plasticity), plus `acrylic-pmma`, `alumina-995`, `aluminum-5052-h32`, `aluminum-5083-h131`, `aluminum-7075-t6`, `aramid-fibre`, `boron-carbide-hot-pressed`, `borosilicate-glass`, `brass-c26000-annealed`, `carbon-fibre-epoxy-fabric`, `concrete-normal`, `ductile-iron-65-45-12`, `epoxy-bulk`, `fibreglass-g10`, `grey-iron-class30`, `hdpe`, `lead-pure`, `magnesium-az31b-h24`, `natural-rubber`, `nickel-superalloy-718`, `oak-along-grain`, `polycarbonate`, `polyethylene-fibre-uhmwpe`, `pvb-interlayer`, `sapphire-alumina-crystal`, `silicon-carbide-sintered`, `soda-lime-glass`, `soda-lime-glass-tempered`, `steel-1045-hot-rolled`, `steel-4340-hardened`, `steel-very-hard-500`, `titanium-grade2-annealed`, `titanium-ti6al4v-annealed`, `tungsten-heavy-alloy-93`, `zirconia-3y-tzp`. Uncertain: this list came from grepping the source, and the library also includes a titanium and a brass entry and other sheet-imported entries whose ids I did not extract. Not every listed id was individually confirmed to be in `MaterialProfile.library`.
- A named profile on a **body** brings its plasticity unless `"elasticOnly": true`. A profile on a **bonded layer** is elastic unless `"elasticOnly": false`.
- Do not write both a profile with plasticity and a separate `plasticity` key (error).
- Custom material ranges: Young's modulus 0.5 MPa to 1200 GPa (`young`, Pa), density 100 to 25000 kg/m³, Poisson -0.9 to 0.48 (ranges per SCENE_FORMAT.md; the numeric constants are in `Material.assemblyYoungRange` etc., which I did not open). A custom `provenance` key is also accepted.
- Custom plasticity: `{ "response": "Elastoplastic", "yieldFraction": 0.02, "hardeningFraction": 0.3 }` or a `table` `{ "points": [[strain, stressPa], ...] }`.
- A material saved in the user's own Material Library cannot be named in a file.
- Fixed supports are rigid; use `"elasticOnly": true` for steel supports.

## Connections and gauges

```json
"connections": [{ "first": "A", "second": "B", "kind": "spring", "stiffness": 20000, "preload": 0.004 }],
"gauges": [{ "name": "Rear", "body": "Plate", "location": [-0.9, 0], "usesBodyFractions": true }]
```

Connection keys: `id, first, second, firstAnchor, secondAnchor, kind (spring | breakable), stiffness, criticalExtension, span, preload`. `first` and `second` are body names. Defaults: anchors `[1,0]` and `[-1,0]` (fractions of half-size), stiffness 12000, criticalExtension 0.006. Ranges per SCENE_FORMAT.md: stiffness 500 to 250000, criticalExtension 0.0005 to 0.04, span 0 to 1.9, preload -0.05 to 0.05 m (springs only). Gauge `location` must lie inside the body.

## Minimal working example

```json
{
  "parts": [
    { "name": "Target",  "size": [0.10, 0.03] },
    { "name": "Striker", "size": [0.03, 0.03], "center": [0.07, 0], "velocity": [-5, 0] }
  ]
}
```

(Target right edge at 0.05 m, striker left edge at 0.055 m: 5 mm clearance.)

## Realistic example: steel ball on an aluminium plate

```json
{
  "duration": 0.001,
  "meshResolution": "fine",
  "parts": [
    { "name": "Plate", "size": [0.11, 0.025], "material": "aluminum-6061-t6" },
    { "name": "Ball", "shape": "round", "size": [0.03, 0.03],
      "center": [0.072, 0], "velocity": [-40, 0],
      "material": { "profile": "structural-steel-a36", "elasticOnly": true } }
  ],
  "monitor": "Plate"
}
```

This is the example in the in-app guide. Speed and mesh fineness drive run time: a stiff metal body in a long scene can take minutes.

## Layered example

A layered body is **one block** with up to **three** layers (the body's own `material`, then `bondedLayer`, then `bondedLayer.third`). Layers are stacked along the block's **width (local x), starting at the left edge**: `interfaceFraction` is where each layer ends as a fraction of the width. Each fraction must be 0.10 to 0.90, and `third` must be at least 0.10 beyond the first fraction.

```json
{
  "duration": 0.0004,
  "meshResolution": "fine",
  "parts": [
    { "name": "Layered panel", "size": [0.2, 0.04], "center": [0, 0],
      "material": { "young": 3e9, "density": 1200, "poisson": 0.35 },
      "bondedLayer": {
        "interfaceFraction": 0.4,
        "material": "aluminum-6061-t6",
        "third": { "interfaceFraction": 0.7, "material": "structural-steel-a36" }
      } },
    { "name": "Striker", "size": [0.04, 0.04], "center": [-0.1205, 0], "velocity": [10, 0],
      "material": { "young": 3e9, "density": 1200, "poisson": 0.35 } }
  ],
  "monitor": "Layered panel"
}
```

This follows `docs/scene-examples/layered-panel.json` (gauges dropped). Layers can also carry `plasticity`, `fracture` and `bond` (a weaker interface to the previous layer); layer fracture and bond need `fracture` switched on for the body, and a layered block cannot have a `notch`. See `docs/layered-examples/` for sourced real-unit examples. A layer `fracture` on a layer with a library/provenance material must use the real-unit form (`strength` in Pa).

**Alternating thin layers (more than three):** the format has no way to put more than three layers in one body. Uncertain workaround, not tested: stack separate bodies with small clearances. Those are separate bodies touching by contact only, not bonded. Say this to the user rather than presenting it as a bonded laminate.

## Common mistakes

- Putting a key the reader does not know (for example `radius`, `position`, `width`, `E`): `radius`/`diameter` mean use `size`; `position` means use `center`; `rotation` means `angle`; `youngsModulus`/`E` mean `material.young`.
- Missing `name` ("every body needs a name") or missing `size`.
- Duplicate body names (references become ambiguous), or a reference to a name that does not exist.
- Units in mm or GPa instead of metres and pascals.
- Bodies overlapping at the start.
- Writing `fixed`, `pinned`, `constraints` as body keys: use `"support"`.
- `strength` and `strengthFraction` together; `strength` without `energy`.
- `fracture` or `plasticity` on a `fixed` support, or `fracture` on a block that also has a `notch` with layers.
- `relativeTo` equal to the monitored body.
- Trailing commas, comments, or a top level that is an array.

## Not supported (rejected with an error)

Pinned points and partial constraints; applied loads, forces or pressure (only `gravity`); `restLength`/`pretension` (use `preload`); friction as `mu`/`frictionCoefficient` (use `friction`); `restitution`; `angularVelocity`/`spin`; `temperature`/`strainRate`; `timestep`/`dt`; `mass`; metal failure (`failureStrain`); `yieldStress` (use a profile or plasticity table). The in-app guide also says fracture on a metal profile uses the illustrative or real-unit forms above; SCENE_FORMAT.md says metal fracture is illustrative and calibrated for no real metal.

## Errors you will see

All problems are listed together as `path: message`, for example `parts[1] "Ball".velocty: unknown setting; did you mean "velocity"?`, `parts[0].size: give the body's size [width, height] in metres`, `...: unknown material profile "x". Available: ...`, and `The file is not valid JSON: ...`. Out-of-range values read like `Plate: width is 0.1 mm; allowed 0.5 mm to 1e+04 mm.`

## Checking a file

`ImpactCheck run scene.json --out <dir> --timeout N` (headless), or open it in the app. A file that opens is not a validated experiment: results are numerical and, apart from checks in `ImpactCheck`, only plausible.
