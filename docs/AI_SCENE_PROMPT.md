# Prompt: ask Gemini, ChatGPT or any AI to write an Impact Lab scene

Updated 2026-12-09 for layered bodies, hollow bodies, several clamped edges, Repeat Body, charges, "Gas reaches every body" and cracking.

## One-paste kit (Terminal on the Mac, from the repository folder)

This puts the prompt, the guide, the material table and three small examples on the clipboard in one go. Paste it into a fresh chat, then type your request as the last paragraph, for example: "Four scenes, each a steel ball hitting a stack of N thin alternating aluminium and copper plates; N = 5, 10, 20, 40; speed 80 m/s; cracking on."

```
cat docs/scene-ai-prompt.txt docs/SCENE_JSON_GUIDE.md docs/SCENE_AI_MATERIALS.md docs/scene-ai-examples/clamped-beam-weight-drop.json docs/scene-ai-examples/charge-splits-ice-block-gas-everywhere.json docs/scene-ai-examples/three-layer-plate-cracking.json | pbcopy
```

If the chat has a file limit, attach `SCENE_JSON_GUIDE.md`, `SCENE_AI_MATERIALS.md` and `impact-lab-scene.schema.json` instead, and paste only `docs/scene-ai-prompt.txt`.

---

## The prompt

It is the file [`scene-ai-prompt.txt`](scene-ai-prompt.txt) (short, plain text, no repository access needed). It says what the file format is, the hard rules (units, clearances, cracking only when `fracture` is written, neutral charge names, non-violent engineering jobs) and how to answer. Your request goes at the very end, after the kit.

## After the AI answers

1. Save each file, then run `ImpactCheck --validate-scene file1.json file2.json` (the same reader the app uses; it takes seconds and does not run the solver). It prints GOOD with the app's own notes and a rough run time, or REJECTED with plain-word reasons. Paste any REJECTED text back to the AI and ask for a corrected file. A note saying cracking is not resolved on this mesh means cracks may not show up: ask for a finer mesh or a thicker body.
2. A GOOD file also opens in the app and Calculate is enabled. That says nothing about whether the physics is right: use `ImpactCheck run file.json --out dir --timeout 600` for a headless run, and treat the result as numerical, not validated.
3. Do not overwrite saved scenes; give each AI-written file a new name.
