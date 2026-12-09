#!/usr/bin/env python3
"""Make an Impact Lab scene of N thin alternating layers hit by a steel ball.

Usage: python3 generate_layers.py [layers<=63] [speed_m_per_s] [--cracking] > layers.json
Layers are separate bodies (contact only, not bonded). The scene format allows at most 64 bodies in total.
This is the same arrangement the app's Repeat Body tool makes (copies named "Layer 2", "Layer 3", ... with every second
copy taking the alternate material); the file just lists the bodies.
--cracking writes a "fracture" setting on every layer, using the Library's own starting numbers (docs/SCENE_AI_MATERIALS.md).
A file with no "fracture" setting does not crack at all, unlike a new body made in the app.
"""
import json, sys
args = [a for a in sys.argv[1:] if not a.startswith("--")]
cracking = "--cracking" in sys.argv
n = int(args[0]) if len(args) > 0 else 24
speed = float(args[1]) if len(args) > 1 else 80.0
if not 1 <= n <= 63:
    sys.exit("layers must be 1 to 63 (64 bodies is the format limit, one is the striker)")
t, gap, h, r = 0.003, 0.0005, 0.08, 0.01
mats = ["aluminum-6061-t6", "copper-c11000-annealed"]
crack = {"aluminum-6061-t6": {"strength": 3.1e8, "energy": 10880}, "copper-c11000-annealed": {"strength": 2.25e8, "energy": 1000}}
parts = []
for i in range(n):
    part = {"name": f"Layer {i+1:02d}", "size": [t, h], "center": [round(i*(t+gap), 6), 0], "material": mats[i % 2]}
    if cracking:
        part["fracture"] = dict(crack[mats[i % 2]])
    parts.append(part)
parts.append({"name": "Striker", "shape": "round", "size": [2*r, 2*r], "center": [round(-(t/2 + gap + r), 6), 0],
              "velocity": [speed, 0], "material": {"profile": "structural-steel-a36", "elasticOnly": True}})
json.dump({"description": f"{n} alternating thin layers hit at {speed} m/s (generated" + (", cracking on" if cracking else "") + ")",
           "duration": 0.0003, "parts": parts, "monitor": "Layer 01"}, sys.stdout, indent=2)
print()
