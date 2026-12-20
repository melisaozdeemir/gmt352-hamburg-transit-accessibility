"""Choropleth of query Q1: share of each Stadtteil within reach of a stop.

Inputs : ilsinirlari.gpkg (Stadtteil polygons) and q1a.csv (columns stadtteil, pct), exported from Q1a.
Output : q1_coverage_map.png
Needs  : pip install shapely matplotlib pandas
"""
import sqlite3, struct, sys
import pandas as pd
import matplotlib.pyplot as plt
from matplotlib.patches import PathPatch
from matplotlib.path import Path
from matplotlib.colors import BoundaryNorm, ListedColormap
from shapely import wkb

gpkg, csv, out = sys.argv[1:4] if len(sys.argv) > 3 else ("ilsinirlari.gpkg", "q1a.csv", "q1_coverage_map.png")

def geom_from_gpkg(blob):
    flags = blob[3]
    env = {0: 0, 1: 32, 2: 48, 3: 48, 4: 64}[(flags >> 1) & 7]
    return wkb.loads(bytes(blob[8 + env:]))

con = sqlite3.connect(gpkg)
geomcol = con.execute("select column_name from gpkg_geometry_columns").fetchone()[0]
rows = con.execute(f'select stadtteil_name, "{geomcol}" from appstadtteile').fetchall()
shapes = {n: geom_from_gpkg(b) for n, b in rows}
cov = pd.read_csv(csv).set_index("stadtteil")["pct"]

bins = [0, 25, 50, 75, 90, 99.95, 100.1]
colors = ["#7f2704", "#d94801", "#fd8d3c", "#fdd0a2", "#9ecae1", "#2171b5"]
labels = ["0 to 25", "25 to 50", "50 to 75", "75 to 90", "90 to 99.9", "100"]
norm = BoundaryNorm(bins, len(colors)); cmap = ListedColormap(colors)

def patch(poly, fc):
    verts, codes = [], []
    for ring in [poly.exterior, *poly.interiors]:
        xy = list(ring.coords)
        verts += xy; codes += [Path.MOVETO] + [Path.LINETO] * (len(xy) - 2) + [Path.CLOSEPOLY]
    return PathPatch(Path(verts, codes), fc=fc, ec="white", lw=0.4)

fig, ax = plt.subplots(figsize=(9, 8))
main = {n: g for n, g in shapes.items() if n != "Neuwerk"}   # Neuwerk lies about 100 km away in the North Sea
def draw(axis, items):
    for name, g in items.items():
        v = cov.get(name)
        fc = "#cccccc" if v is None else cmap(norm(v))
        for poly in (g.geoms if hasattr(g, "geoms") else [g]):
            axis.add_patch(patch(poly, fc))
draw(ax, main)
minx, miny, maxx, maxy = [f(s.bounds[i] for s in main.values()) for i, f in enumerate((min, min, max, max))]
ax.set_xlim(minx - 9000, maxx + 9000); ax.set_ylim(miny - 8000, maxy + 6000)
ax.set_aspect("equal"); ax.axis("off")

# labels for the least covered Stadtteile, placed outside the map with leader lines
offsets = {"Wohldorf-Ohlstedt": (9000, 5500), "Duvenstedt": (-9500, 7500), "Rissen": (-8500, 2500),
           "Francop": (-8500, -6000), "Moorburg": (-1000, -9500)}
for name, (dx, dy) in offsets.items():
    c = shapes[name].representative_point()
    ax.annotate(f"{name} {cov[name]:.1f}%", (c.x, c.y), (c.x + dx, c.y + dy), fontsize=7.5, ha="center",
                arrowprops=dict(arrowstyle="-", color="#444", lw=0.6),
                bbox=dict(boxstyle="round,pad=0.25", fc="white", ec="#555", lw=0.4))

# Neuwerk inset
ins = ax.inset_axes([0.02, 0.76, 0.17, 0.17])
draw(ins, {"Neuwerk": shapes["Neuwerk"]})
b = shapes["Neuwerk"].bounds
ins.set_xlim(b[0] - 500, b[2] + 500); ins.set_ylim(b[1] - 500, b[3] + 500)
ins.set_aspect("equal"); ins.set_xticks([]); ins.set_yticks([])
ins.set_title(f"Neuwerk (island)\n{cov['Neuwerk']:.1f}%, no stops", fontsize=7.5)

handles = [plt.Rectangle((0, 0), 1, 1, fc=c, ec="white") for c in colors]
ax.legend(handles, labels, title="Area within reach of a stop (%)", loc="lower center", bbox_to_anchor=(0.5, -0.02), ncol=6, columnspacing=1.2, handlelength=1.2,
          fontsize=8, title_fontsize=8, frameon=False)
ax.set_title("Hamburg: share of each Stadtteil within reach of a public transport stop (Q1)\n"
             "500 m buffer for bus, 1,000 m for U-Bahn, S-Bahn and ferry", fontsize=10)
fig.text(0.01, 0.01, "Data: HVV GTFS (dl-de/by-2-0, Hamburger Verkehrsverbund GmbH); Stadtteil boundaries: ALKIS Hamburg",
         fontsize=6.5, color="#555")
fig.savefig(out, dpi=200, bbox_inches="tight")
print("saved", out)
