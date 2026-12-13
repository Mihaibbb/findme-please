#!/usr/bin/env python3
"""Checks a venue file (default: HALO) the way VenuePlan.problem() cannot: the graph.

Usage: python3 -I scripts/validate_venue.py [path/to/venue.json]

Checks: every path edge refers to existing nodes; every entrance, hall and place has a graph node
and sits in one connected component with every other one; every coordinate is within 500 m of the
centre and inside the mapped area (the box of the graph nodes, with a 30 m margin; parking and road
drawings only need the 500 m); hall polygons
lie inside the building outline; stages and indoor places lie inside a hall; place radii and names
satisfy the app's PlaceDraft limits (10...500 m, 1...60 characters). Exit status 1 on any failure.
"""
import json, math, sys, collections, pathlib

default = pathlib.Path(__file__).resolve().parent.parent / "FriendFinderDemo/Sources/Venue/Resources/halo-events.json"
path = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else default
d = json.loads(path.read_text(encoding="utf-8"))
errors = []
def fail(msg): errors.append(msg)

C = d["center"]
K = 111320.0
def xy(p): return ((p[1] - C[1]) * K * math.cos(math.radians(C[0])), (p[0] - C[0]) * K)
def dist(p): return math.hypot(*xy(p))

def inside(pt, poly, tol=0.75):
    """Inside or within `tol` metres of the boundary."""
    x, y = xy(pt); P = [xy(q) for q in poly]
    for a, b in zip(P, P[1:] + P[:1]):
        dx, dy = b[0]-a[0], b[1]-a[1]; L2 = dx*dx + dy*dy
        t = 0 if L2 == 0 else max(0, min(1, ((x-a[0])*dx + (y-a[1])*dy) / L2))
        if math.hypot(x-(a[0]+t*dx), y-(a[1]+t*dy)) <= tol: return True
    c = False
    for a, b in zip(P, P[1:] + P[:1]):
        if (a[1] > y) != (b[1] > y) and x < (b[0]-a[0]) * (y-a[1]) / (b[1]-a[1]) + a[0]: c = not c
    return c

zones = {z["id"]: z for z in d["zones"]}
for z in zones.values():
    for p in z["polygon"]:
        if not inside(p, d["outline"]): fail(f"zone {z['id']} has a vertex outside the outline")

paths = d.get("paths") or {"nodes": [], "edges": []}
nodes = {}
for n in paths["nodes"]:
    if n["id"] in nodes: fail(f"duplicate node {n['id']}")
    nodes[n["id"]] = n
adj = collections.defaultdict(set)
kinds = {"alley", "footpath", "indoor", "road-crossing"}
for e in paths["edges"]:
    if e["from"] not in nodes or e["to"] not in nodes: fail(f"edge {e['from']}-{e['to']} refers to a missing node"); continue
    if e["from"] == e["to"]: fail(f"edge {e['from']} loops to itself")
    if e["kind"] not in kinds: fail(f"edge {e['from']}-{e['to']} has unknown kind {e['kind']}")
    if e["source"] not in ("osm", "estimat"): fail(f"edge {e['from']}-{e['to']} has unknown source")
    adj[e["from"]].add(e["to"]); adj[e["to"]].add(e["from"])

comp = {}
for n in nodes:
    if n in comp: continue
    stack, cid = [n], n
    while stack:
        u = stack.pop()
        if u in comp: continue
        comp[u] = cid; stack += list(adj[u])
ncomp = len(set(comp.values()))
if ncomp != 1: fail(f"the graph has {ncomp} components")

by_ref = collections.defaultdict(list)
for n in nodes.values():
    if n.get("ref"): by_ref[n["ref"]].append(n["id"])
entities = [("entrance", e) for e in d.get("entrances", [])] + [("hall", z) for z in d["zones"]] + [("place", p) for p in d.get("places", [])]
main = comp[next(iter(nodes))] if nodes else None
for kind, e in entities:
    if not by_ref.get(e["id"]): fail(f"{kind} {e['id']} has no graph node"); continue
    if comp[by_ref[e["id"]][0]] != main: fail(f"{kind} {e['id']} is not connected to the rest")

xs = [xy(n["at"]) for n in nodes.values()]
if xs:
    lo = (min(x for x, _ in xs) - 30, min(y for _, y in xs) - 30); hi = (max(x for x, _ in xs) + 30, max(y for _, y in xs) + 30)
    def mapped(p): x, y = xy(p); return lo[0] <= x <= hi[0] and lo[1] <= y <= hi[1]
else:
    mapped = lambda p: True

def check_point(label, p, area=True):
    if not (abs(p[0]) <= 90 and abs(p[1]) <= 180): fail(f"{label} is out of range"); return
    if dist(p) > 500: fail(f"{label} is more than 500 m from the centre")
    if area and not mapped(p): fail(f"{label} is outside the mapped area")

for n in nodes.values(): check_point(f"node {n['id']}", n["at"])
for e in d.get("entrances", []): check_point(f"entrance {e['id']}", e["coordinate"])
seen = set()
for p in d.get("places", []):
    if p["id"] in seen: fail(f"duplicate place {p['id']}")
    seen.add(p["id"])
    check_point(f"place {p['id']}", p["coordinate"])
    if not 10 <= p["radius"] <= 500: fail(f"place {p['id']} radius {p['radius']} outside 10...500")
    if not 1 <= len(p["name"].strip()) <= 60: fail(f"place {p['id']} name length")
    if p["category"] not in ("restaurant", "bar", "stage", "entrance", "toilets", "medical", "other"): fail(f"place {p['id']} category")
    if p["category"] == "stage" and not any(inside(p["coordinate"], z["polygon"]) for z in zones.values()): fail(f"stage {p['id']} is not inside a hall")
for k in ("parking", "roads"):
    for item in d.get(k, []):
        for q in item.get("polygon") or item.get("line"): check_point(f"{k} {item['id']} point", q, area=False)
for item in d.get("parking", []):
    if len(item["polygon"]) < 3: fail(f"parking {item['id']} needs 3 points")
for item in d.get("roads", []):
    if len(item["line"]) < 2: fail(f"road {item['id']} needs 2 points")
# indoor edges from a place node must stay inside a hall
for e in paths["edges"]:
    if e["kind"] == "indoor":
        for end in (e["from"], e["to"]):
            n = nodes.get(end)
            if n and n["id"].startswith("loc-") and not any(inside(n["at"], z["polygon"]) for z in zones.values()):
                fail(f"place node {end} has an indoor edge but lies outside every hall")

print(f"nodes {len(nodes)}, edges {len(paths['edges'])}, places {len(d.get('places', []))}, entrances {len(d.get('entrances', []))}, "
      f"parking {len(d.get('parking', []))}, roads {len(d.get('roads', []))}, components {ncomp}")
if errors:
    print("\n".join("FAIL: " + m for m in errors)); sys.exit(1)
print("OK")
