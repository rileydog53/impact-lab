#!/usr/bin/env python3
"""Make an Impact Lab scene of N thin alternating layers hit by a steel ball.

Usage: python3 generate_layers.py [layers<=63] [speed_m_per_s] > layers.json
Layers are separate bodies (contact only, not bonded). The scene format allows at most 64 bodies in total.
"""
import json, sys
n = int(sys.argv[1]) if len(sys.argv) > 1 else 24
speed = float(sys.argv[2]) if len(sys.argv) > 2 else 80.0
if not 1 <= n <= 63:
    sys.exit("layers must be 1 to 63 (64 bodies is the format limit, one is the striker)")
t, gap, h, r = 0.003, 0.0005, 0.08, 0.01
mats = ["aluminum-6061-t6", "copper-c11000-annealed"]
parts = [{"name": f"Layer {i+1:02d}", "size": [t, h], "center": [round(i*(t+gap), 6), 0], "material": mats[i % 2]} for i in range(n)]
parts.append({"name": "Striker", "shape": "round", "size": [2*r, 2*r], "center": [round(-(t/2 + gap + r), 6), 0],
              "velocity": [speed, 0], "material": {"profile": "structural-steel-a36", "elasticOnly": True}})
json.dump({"description": f"{n} alternating thin layers hit at {speed} m/s (generated)", "duration": 0.0003,
           "parts": parts, "monitor": "Layer 01"}, sys.stdout, indent=2)
print()
