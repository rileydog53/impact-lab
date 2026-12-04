"""Render frames from ImpactCheck --particle-vs-mesh dumps. Usage: python3 render.py FRAMES_DIR OUT_DIR LABEL
Colour = illustrative temperature rise (plastic dissipation / (density x specific heat)), not fed back into physics."""
import sys, glob, os, re
import numpy as np, matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.collections import LineCollection, PolyCollection
from PIL import Image

src, out, label = sys.argv[1], sys.argv[2], sys.argv[3]
os.makedirs(out, exist_ok=True)
VMAX = float(os.environ.get("VMAX", "300"))
from matplotlib.colors import LinearSegmentedColormap
cmap = LinearSegmentedColormap.from_list("heat", ["#7d8a99", "#8a3b2a", "#d9451a", "#ffb020", "#fff6c0"])
def t_of(f): return float(re.search(r"_t([\d.]+)us", f).group(1))

def draw(ax, frame):
    ax.set_facecolor("#1b1f26")
    if os.path.exists(os.path.join(src, "triangles.csv")):  # FEM
        tri = np.genfromtxt(os.path.join(src, "triangles.csv"), delimiter=",", names=True, dtype=int)
        nodes = np.genfromtxt(frame + "_nodes.csv", delimiter=",", names=True)
        heat = np.genfromtxt(frame + "_heat.csv", delimiter=",", names=True)
        for b in (0, 1):
            xy = np.c_[nodes["x"][nodes["body"] == b], nodes["y"][nodes["body"] == b]] * 1e3
            t = tri[tri["body"] == b]; h = heat["rise_K"][heat["body"] == b]
            polys = xy[np.c_[t["a"], t["b"], t["c"]]]
            ax.add_collection(PolyCollection(polys, array=h, cmap=cmap, clim=(0, VMAX), edgecolors="face", linewidths=.2))
        cr = np.atleast_1d(np.genfromtxt(frame + "_cracks.csv", delimiter=",", names=True))
        if cr.size and cr.dtype.names and len(cr) > 0 and not np.isnan(cr["x1"]).all():
            segs = np.stack([np.c_[cr["x1"], cr["y1"]], np.c_[cr["x2"], cr["y2"]]], 1) * 1e3
            ax.add_collection(LineCollection(segs, colors="cyan", linewidths=1.2))
    else:  # MPM: each particle a short streak along its most-stretched direction, length grows with stretch
        p = np.genfromtxt(frame + "_particles.csv", delimiter=",", names=True)
        x, y = p["x"] * 1e3, p["y"] * 1e3
        L = 0.06 + 0.5 * np.clip(p["stretch"] - 1, 0, 4)   # mm
        d = np.c_[p["dir_x"], p["dir_y"]] * L[:, None]
        segs = np.stack([np.c_[x, y] - d / 2, np.c_[x, y] + d / 2], 1)
        lc = LineCollection(segs, array=p["rise_K"], cmap=cmap, clim=(0, VMAX), linewidths=0.6)
        ax.add_collection(lc)
    ax.set_xlim(-25, 45); ax.set_ylim(-35, 35); ax.set_aspect("equal")
    ax.set_xlabel("mm"); ax.tick_params(labelsize=7)

kind = "particles" if glob.glob(os.path.join(src, "*_particles.csv")) else "nodes"
frames = sorted(set(f.rsplit("_", 1)[0] for f in glob.glob(os.path.join(src, f"frame*_{kind}.csv"))))
# six stills
pick = [frames[int(round(i * (len(frames) - 1) / 5))] for i in range(6)]
fig, axes = plt.subplots(2, 3, figsize=(12, 8.4), dpi=110)
for ax, f in zip(axes.flat, pick):
    draw(ax, f); ax.set_title(f"t = {t_of(f):.1f} µs", fontsize=9)
sm = plt.cm.ScalarMappable(cmap=cmap, norm=plt.Normalize(0, VMAX))
fig.colorbar(sm, ax=axes, shrink=.7, label="temperature rise, K (ILLUSTRATIVE: plastic work → heat, no conduction, no softening)")
fig.suptitle(label, fontsize=11)
fig.savefig(os.path.join(out, "stills.png")); plt.close(fig)
# animation
imgs = []
for f in frames[::2]:
    fig, ax = plt.subplots(figsize=(5.2, 5), dpi=90)
    draw(ax, f); ax.set_title(f"{label}\nt = {t_of(f):.1f} µs  (colour: illustrative heat, 0–{VMAX:.0f} K)", fontsize=7)
    fig.canvas.draw(); imgs.append(Image.fromarray(np.asarray(fig.canvas.buffer_rgba())).convert("P", palette=Image.ADAPTIVE)); plt.close(fig)
imgs[0].save(os.path.join(out, "animation.gif"), save_all=True, append_images=imgs[1:], duration=80, loop=0)
print("rendered", len(frames), "frames ->", out)
