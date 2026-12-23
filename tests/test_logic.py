"""Runs the plugin's pure Lua (kml.lua, logic.lua) under LuaJIT, the game's Lua. pip install lupa; python tests/test_logic.py"""
import math
import os
import sys
from pathlib import Path

try:
    from lupa.luajit21 import LuaRuntime
except ImportError:
    from lupa import LuaRuntime

sys.stdout.reconfigure(encoding="utf-8")
SRC = Path(__file__).resolve().parents[1] / "mod/lua/ge/extensions/earthRally"
lua = LuaRuntime(unpack_returned_tuples=True, encoding="utf-8")


def load(name):
    r = lua.execute((SRC / f"{name}.lua").read_text(encoding="utf-8"))
    return r


K, L = load("kml"), load("logic")
T = lua.table_from


def real_kmls():
    root = os.environ.get("RALLY_KMLS")
    return sorted(Path(root).rglob("*.kml")) if root else []


def pts(seq):
    return T([T(p) for p in seq])


def path(l):
    return [(p[1], p[2]) for p in l.values()]


def stage(name, line, extra=""):
    c = " ".join(f"{lo},{la},0" for la, lo in line)
    return f"<Folder><name>{name}</name><Placemark><name>{name}</name><LineString><coordinates>{c}</coordinates></LineString></Placemark>{extra}</Folder>"


def point(name, la, lo, style=""):
    return f"<Placemark><name>{name}</name><styleUrl>{style}</styleUrl><Point><coordinates>{lo},{la}</coordinates></Point></Placemark>"


def kml(body):
    return f'<?xml version="1.0"?><kml xmlns="x"><Document><name>Rally &amp; Test</name>{body}</Document></kml>'


A = [(43.0 + i * 0.001, -4.0) for i in range(41)]       # 4.45 km north, 111 m steps
B = [(43.1, -4.0 + i * 0.01) for i in range(6)]         # 814 m steps: sparse


def rally(body):
    doc = K.parse(kml(body))
    assert not isinstance(doc, tuple), doc
    r = L.read(doc)
    assert not isinstance(r, tuple), r
    return r


def kinds(items):
    out = []
    for it in items.values():
        out.append(it.kind + (str(it.n) if it.n else ""))
    return out


def test_parse():
    r = rally(stage("SS 1+3 - Uno", A) + stage("SS 2 - Dos", B))
    assert r.name == "Rally & Test"
    assert [s.sparse for s in r.stages.values()] == [False, True]
    assert K.parse("PK\x03\x04")[0] is None and K.parse("hello")[0] is None and K.parse("")[0] is None
    d = K.parse(kml("<Placemark><name><![CDATA[SS1 <b> & x]]></name><LineString><coordinates>-4,43 -4,43 -4,43.01</coordinates></LineString></Placemark>"))
    p = d.placemarks[1]
    assert p.name == "SS1 <b> & x" and len(p.lines[1]) == 2


def test_numbers():
    f = lambda s: list(L.stageNumbers(s).values()) if L.stageNumbers(s) else None
    assert f("SS 1+3+5 - TC-A - Saro") == [1, 3, 5]
    assert f("TC2 Alto") == [2] and f("Tramo 4/7: X") == [4, 7] and f("ES-3") == [3]
    assert f("Path") is None and f("TC-A - Saro") is None and f("Essen 4") is None
    assert L.shortName("SS 1+3+5 - TC-A - Saro") == "TC-A - Saro" and L.shortName("Alto") == "Alto"


def test_itinerary():
    sv, cs, cf = point("Service Park", 43.2, -4), point("Ceremonial Start", 42.9, -4), point("Ceremonial Finish", 42.8, -4)
    r = rally(stage("SS 1+3 - Uno", A) + stage("SS 2+4 - Dos", B) + sv + cs + cf + stage("Shakedown", A))
    assert kinds(L.itinerary(r)) == ["start", "liaison", "stage1", "liaison", "stage2", "liaison", "service", "liaison",
                                     "stage3", "liaison", "stage4", "liaison", "finish"]
    assert "service" not in kinds(L.itinerary(r, T({"service": False})))
    # lines only: no road section before the first stage
    r = rally(stage("Uno", A) + stage("Dos", B))
    assert kinds(L.itinerary(r)) == ["stage1", "liaison", "stage2"]


def test_drawn_backwards():
    m = point("Salida - SS 1", *A[-1], "#marker_stageStartMarker") + point("Llegada - SS 1", *A[0], "#marker_stageFinishMarker")
    assert path(rally(stage("SS 1", A, m)).stages[1].points) == A[::-1]
    m = point("Salida - SS 1", *A[0], "") + point("Llegada - SS 1", *A[-1], "")
    assert path(rally(stage("SS 1", A, m)).stages[1].points) == A
    # a loop (both markers at the same end) stays as drawn
    m = point("Salida", *A[-1]) + point("Llegada", *A[-1])
    assert path(rally(stage("SS 1", A, m)).stages[1].points) == A


def test_control_points():
    m = point("TC 1", 42.999, -4) + point("Stop", 43.042, -4) + point("Salida - SS 1", *A[0]) + point("CP1", 43.02, -4)
    st = rally(stage("SS 1", A, m)).stages[1]
    assert tuple(st.tcAt.values()) == (42.999, -4) and tuple(st.stopAt.values()) == (43.042, -4) and len(st.own) == 1


def test_parc():
    r = rally(stage("SS 1", A) + point("Parque cerrado", 43.1, -4.1))
    its = list(L.itinerary(r).values())
    assert [i.kind for i in its] == ["start", "liaison", "stage", "liaison", "finish"], [i.kind for i in its]
    assert its[0].lat == 43.1 and its[-1].lat == 43.1 and its[0].name == its[-1].name == "Closed Park" and its[0].place is None
    t = lambda n, c, d: T({"name": n, "class": c, "dist": d})
    assert L.parcTown(T([t("a", "village", 3000), t("b", "town", 5000), t("c", "town", 900)])).name == "b"
    assert L.parcTown(T([t("x", "", 4000)])) is None


def test_liaison_line():
    link = [A[-1], (43.05, -4.05), B[0]]
    r = rally(stage("SS 1", A) + stage("SS 2", B) + stage("Enlace 1", link))
    assert len(r.stages) == 2
    it = L.itinerary(r)[2]
    assert it.kind == "liaison" and path(it.via) == link


def test_liaison_points():
    """The creator's road sections: each its own points, one way only, not taken for another between near ends."""
    v = [A[-1], (43.05, -4.05), B[0]]
    line = [A[-1], (43.045, -4.02), (43.05, -4.05), (43.055, -4.04), B[0]]
    co = lambda p: " ".join(f"{q[1]},{q[0]}" for q in p)
    pm = "<Placemark><name>Road section 1</name><ExtendedData><Data name=\"earthRallyPoints\"><value>%s</value></Data></ExtendedData>" \
         "<LineString><coordinates>%s</coordinates></LineString></Placemark>"
    r = rally(stage("SS 1+3", A) + stage("SS 2", B) + pm % (co(v), co(line)))
    links = [i for i in L.itinerary(r).values() if i.kind == "liaison"]
    assert path(links[0].via) == v and all(i.via is None for i in links[1:])
    back = [B[-1], (43.07, -4.07), A[0]]
    r = rally(stage("SS 1+3", A) + stage("SS 2", B) + pm % (co(back), co(back)) + pm % (co(v), co(line)))
    links = [i for i in L.itinerary(r).values() if i.kind == "liaison"]
    assert path(links[0].via) == v and path(links[1].via) == back
    # the closed park moved by the game to free ground: its road sections keep their points
    out, home = [(42.99, -4.05), (42.995, -4.03), A[0]], [A[-1], (43.0, -4.06), (42.99, -4.05)]
    r = rally(stage("SS 1", A) + point("Closed Park", *out[0]) + pm % (co(out), co(out)) + pm % (co(home), co(home)))
    r.parc = T({"lat": 42.9925, "lon": -4.052, "at": lua.table(*out[0])})
    links = [i for i in L.itinerary(r).values() if i.kind == "liaison"]
    assert path(links[0].via) == [(42.9925, -4.052), *out[1:]] and path(links[1].via) == [*home[:2], (42.9925, -4.052)]


def test_geometry():
    p = pts(A)
    cum = L.cumulative(p)
    total = cum[len(A)]
    assert abs(total - 40 * 111.32) < 0.1
    s, off = L.project(p, cum, 43.0205, -4.0001)
    assert abs(s - 20.5 * 111.32) < 0.1 and abs(off - 0.0001 * 111320 * math.cos(math.radians(43.02))) < 0.1
    g = L.gate(p, cum, 1000)
    dla = 1 / 111320
    f = L.crossed(g, g.lat - dla, g.lon, g.lat + 3 * dla, g.lon)
    assert abs(f - 0.25) < 1e-6
    assert L.crossed(g, g.lat + dla, g.lon, g.lat - dla, g.lon) is None          # backwards
    assert L.crossed(g, g.lat - dla, g.lon + 0.001, g.lat + dla, g.lon + 0.001) is None   # 81 m to the side
    assert L.crossed(g, g.lat - 500 * dla, g.lon, g.lat + dla, g.lon) is None    # a teleport
    assert L.crossed(g, g.lat - dla, g.lon, g.lat, g.lon) == 1                   # exactly on it: once
    assert L.crossed(g, g.lat, g.lon, g.lat + dla, g.lon) is None


def test_checkpoints():
    p = pts(A)
    cum = L.cumulative(p)
    c = list(L.checkpoints(p, cum, 1500).values())
    assert len(c) == 2 and abs(c[0] - cum[41] / 3) < 1e-6
    assert len(L.checkpoints(p, cum, 50000)) == 1
    own = list(L.checkpoints(p, cum, 1500, pts([(43.03, -4.0), (43.01, -4.0), (44, -4)])).values())
    assert [round(x) for x in own] == [1113, 3340]


def test_pick():
    line = [(43 + i * 0.001, -4 + 0.01 * math.sin(i / 8)) for i in range(200)]
    q = path(L.pick(pts(line), 11))
    assert len(q) == 11 and q[0] == line[0] and q[-1] == line[-1] and q == sorted(q)
    assert len(L.pick(pts(line[:5]), 11)) == 5
    assert len(L.pick(pts([(43 + i * 0.001, -4) for i in range(50)]), 11)) == 11      # a straight line


def test_fit_route():
    stage_ = [(43.0, -4.0), (43.02, -4.0), (43.04, -4.0)]
    road = [(43.0 + i * 0.001, -4.0) for i in range(41)]
    q = path(L.fitRoute(pts(road), pts(stage_)))
    assert q[0] == road[0] and q[-1] == road[-1] and len(q) == 41
    # the car faced south: 300 m the wrong way and back past the start
    detour = [(43.0 - i * 0.001, -4.0) for i in range(4)] + [(42.997 + i * 0.001, -4.0) for i in range(1, 3)] + road
    q = path(L.fitRoute(pts(detour), pts(stage_)))
    assert abs(q[0][0] - 43.0) < 1e-9 and abs(L.cumulative(pts(q))[len(q)] - 4452.8) < 1
    assert L.fitRoute(pts(road[:20]), pts(stage_))[0] is None
    assert L.fitRoute(pts([(43.01, -4.05)] + road[20:]), pts(stage_))[0] is None


def test_times():
    assert L.targetTime(600, 1.15, 60) == 780 and L.targetTime(1, 1, 0) == 60 and L.targetTime(120, 1, 0) == 120
    f = lambda t, early=True: tuple(L.controlPenalty(t, 600, early))
    assert [f(x) for x in (600, 659, 660, 725)] == [(0, 0), (0, 0), (10, 1), (20, 2)]
    assert [f(x) for x in (599, 500)] == [(10, -1), (20, -2)] and f(300, False) == (0, 0)
    assert L.fmt(59.96, True) == "1:00.0" and L.fmt(-61) == "-1:01" and L.fmt(None) == "--:--"


def test_real_kmls():
    """Real rally files: those in the folder that the environment variable RALLY_KMLS names."""
    for f in real_kmls():
        r = L.read(K.parse(f.read_text(encoding="utf-8")))
        items = L.itinerary(r)
        ns = [it.n for it in items.values() if it.kind == "stage"]
        assert ns and ns == sorted(set(ns)), (f.name, ns)         # (a file may hold only some stages)
        for st in r.stages.values():
            assert len(st.points) >= 2
            if st.startAt:
                assert L.dist(st.startAt, st.points[1]) < 60, (f.name, st.name, L.dist(st.startAt, st.points[1]))
            if st.finishAt:
                assert L.dist(st.finishAt, st.points[len(st.points)]) < 60, (f.name, st.name)
        print(f"    {r.name}: {' '.join(kinds(items))}")


def test_english_names():
    """The rally's own names are in English, whichever language the KML is in; both are understood."""
    seen = []
    for park, serv, fin, road in (("Closed Park", "Service", "Finish", "Road section 1"), ("Parque cerrado", "Asistencia", "Llegada", "Enlace 1")):
        r = rally(stage("SS 1+2", A) + point(park, 43.1, -4.1) + point(serv, 43.05, -4.05) + point(fin, 43.2, -4.1)
                  + stage(road, B))
        assert r.parc and r.service and r.finish and len(list(r.liaisons.values())) == 1, park
        its = list(L.itinerary(r).values())
        seen.append([(i.name if i.kind != "liaison" else i.toName) for i in its if i.kind != "stage"])
    assert seen[0] == seen[1] and {"Closed Park", "Service", "Finish"} <= set(seen[0]), seen


if __name__ == "__main__":
    bad = 0
    for n, fn in list(globals().items()):
        if n.startswith("test_"):
            try:
                fn()
                print("ok  ", n)
            except Exception as e:
                bad += 1
                import traceback
                print("FAIL", n, repr(e))
                traceback.print_exc(limit=-2)
    sys.exit(bad)
