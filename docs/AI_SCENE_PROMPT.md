# Prompt template: ask any AI to write an Impact Lab scene

Copy everything between the lines into the AI (Antigravity, Hydrogen, GPT, Gemini, Claude). Fill the two bracketed parts. Attach or paste [`SCENE_JSON_GUIDE.md`](SCENE_JSON_GUIDE.md) and [`impact-lab-scene.schema.json`](impact-lab-scene.schema.json) if the AI cannot read the repository; with the repository it can open `docs/scene-ai-examples/` itself.

---

You are writing scene files for Impact Lab, a 2D materials-and-mechanics sandbox (explicit finite elements, plane strain). Follow `docs/SCENE_JSON_GUIDE.md` and validate against `docs/impact-lab-scene.schema.json`. Look at the files in `docs/scene-ai-examples/` first and copy their style.

Hard rules:
1. Each scene is one JSON object, no comments, no trailing commas, nothing else in the file.
2. SI units only: metres, seconds, m/s, pascals, kg/m3. Degrees for angles. x right, y up.
3. Unknown keys are errors. Use only keys in the guide. Material ids must come from the guide's list (or `ImpactCheck --list-materials`).
4. Every body has a unique `name` (max 48 characters) and a `size` [width, height] (a body with an `outline` may leave `size` out).
5. Bodies must start apart: leave at least 0.5 mm of clearance between any two bodies, or the Calculate button stays off.
6. At most 64 bodies, 12 connections, 8 gauges per scene. One body holds at most three bonded layers (`bondedLayer`); longer stacks are separate bodies that touch by contact only, so call them stacked plates, not a laminate.
7. Keep speeds at or below 300 m/s unless I ask otherwise; keep `duration` short (0.0002 to 0.001 s for impacts) and use `"meshResolution": "standard"` or `"fine"` so runs stay quick.
8. Engineering and science uses only (impact, penetration, shielding, drops, bending, layered materials). Name each scene by the job it does. Nothing aimed at harming people.
9. Put a one-sentence `description` in each file saying what to look for, and say which numbers are typical values you chose.

My request: [DESCRIBE THE SCENES, e.g. "four scenes, each a steel ball hitting a stack of N thin alternating aluminium/copper plates; N = 5, 10, 20, 40; speed 80 m/s"].

Output: one JSON file per scene, named `<short-job-name>.json`, in a code block each. If you can run commands, run `ImpactCheck --validate-scene <file>` on each file and fix everything it reports before answering. If you cannot, re-read each file against rules 1 to 7 and list any value you were unsure about. Do not claim a scene is physically realistic; say only that it should open.

---

## After the AI answers

1. Save each file, then run `ImpactCheck --validate-scene file1.json file2.json`. It prints GOOD (with the app's own notes and a rough run time) or REJECTED with plain-word reasons. Paste any REJECTED text back to the AI and ask for a corrected file.
2. A GOOD file opens in the app and Calculate is enabled. That says nothing about whether the physics is right: use `ImpactCheck run file.json --out dir --timeout 600` for a headless run, and treat the result as numerical, not validated.
3. Do not overwrite saved scenes; give each AI-written file a new name.
