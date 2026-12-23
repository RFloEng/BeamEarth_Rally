"""The road book (roadbook.lua), the creator's files (creator.lua, kml.lua) and the scenarios (scenario.lua).
python tests/test_roadbook.py"""
import json
import subprocess
from pathlib import Path

import test_logic as base

lua, K, L, T = base.lua, base.K, base.L, base.T
R = base.load("roadbook").use(L)
C = base.load("creator").use(K, L)
S = base.load("scenario")


def deep(x):
    if isinstance(x, dict):
        return T({k: deep(v) for k, v in x.items() if v is not None})
    if isinstance(x, (list, tuple)):
        return T([deep(v) for v in x])
    return x


# north 1 km, right (east) 1 km, a roundabout left out to the north, 1 km
KX = 111320 * 0.7313537
P = [(43 + i * 100 / 111320, -4.0) for i in range(11)]
P += [(P[10][0], -4 + i * 100 / KX) for i in range(1, 11)]
P += [(P[10][0] + i * 100 / 111320, P[20][1]) for i in range(1, 11)]


def step(kind, off, mod=None, **k):
    i = min(30, round(off / 100))
    return dict(type=kind, offset=off, modifier=mod, name=k.pop("name", ""), location={"lat": P[i][0], "lon": P[i][1]}, **k)


def test_book():
    steps = [step("depart", 0, name="CA-1"), step("new name", 400, "straight", name="CA-2"), step("turn", 1000, "right", name="Calle Real"),
             step("roundabout", 2000, "right", exit=2, bearingBefore=90, bearingAfter=130), step("exit roundabout", 2010, "right", name="N-623", bearingBefore=20, bearingAfter=0),
             step("arrive", 3000)]
    b = R.build(deep(dict(points=P, dist=3000, dur=300, steps=steps)), deep(dict(kind="control", name="Time control SS1", before=120)))
    rows = list(b.rows.values())
    assert [r.kind for r in rows] == ["start", "turn", "round", "zone", "control"], [r.kind for r in rows]
    assert rows[1].text == "Turn right" and abs(rows[1].turn - 90) < 1 and rows[1].road == "Calle Real"
    assert rows[2].text == "Roundabout, 2nd exit" and abs(rows[2].turn + 90) < 1 and rows[2].road == "N-623"
    assert abs(rows[4].at - 2880) < 3 and abs(rows[3].at - 2855) < 3 and abs(rows[2].part - 1000) < 3
    # the car along it: the next row, off the road, back on it
    at, off, nxt = R.follow(b, 0, P[5][0], P[5][1])
    assert abs(at - 500) < 1 and off < 1 and nxt == 2
    at, off, nxt = R.follow(b, at, P[5][0], P[5][1] + 0.005)
    assert off > 300 and abs(at - 500) < 1 and nxt == 2, "off the road the book stays"
    at, off, nxt = R.follow(b, at, P[15][0], P[15][1])
    assert abs(at - 1500) < 2 and nxt == 3
    # without bearings or steps (an older app): still a book
    b = R.build(deep(dict(points=P, dist=3000, dur=300)), deep(dict(kind="place", name="Service")))
    assert [r.kind for r in b.rows.values()] == ["start", "place"]
    assert R.build(deep(dict(points=[], dist=1)), deep(dict(kind="place"))) is None
    assert [R.words(d) for d in (3, -30, 90, -140, 179)] == ["Straight on", "Keep left", "Turn right", "Hard left", "Turn round"]


def saved():
    line = [[43 + i * 0.001, -4.0] for i in range(41)]
    return dict(name='Rally "Á" & <b>', parc=[42.99, -4.05], service=[43.06, -4.0], links=[dict(points=[[42.99, -4.05], [43, -4]], vias=[[42.99, -4.05], [42.995, -4.03], [43, -4]])], stages=[
        dict(name="SS 1+3 - Saro & Co", points=line, vias=[line[0], line[20], line[40]], snap=True, marks=dict(tcAt=[42.999, -4], own=[[43.02, -4]])),
        dict(name="SS 2 - Dos", points=[[43.05, -4], [43.07, -4.02]], vias=[[43.05, -4], [43.07, -4.02]], snap=False)])


def test_creator_round_trip():
    text = C.text(deep(saved()))
    assert isinstance(text, str), text
    r = L.read(K.parse(text))
    assert r.name == 'Rally "Á" & <b>' and len(r.stages) == 2 and len(r.liaisons) == 1 and len(r.liaisons[1].vias) == 3 and r.parc and r.service
    s = r.stages[1]
    assert not s.sparse and s.tcAt[1] == 42.999 and len(s.own) == 1 and r.stages[2].sparse
    items = L.itinerary(r, T({}))
    assert base.kinds(items) == ["start", "liaison", "stage1", "liaison", "stage2", "liaison", "service", "liaison", "stage3", "liaison", "finish"], base.kinds(items)
    d = C.load("/earthRally/x.kml", text)
    assert d.ours and list(d.stages[1].numbers.values()) == [1, 3] and d.stages[1].name == "Saro & Co"
    assert [base.path(l) for l in d.links.values()] == [[(42.99, -4.05), (42.995, -4.03), (43, -4)]]
    assert len(d.stages[1].vias) == 3 and d.stages[1].snap and not d.stages[2].snap and d.stages[1].marks.tcAt[1] == 42.999
    assert C.load("/earthRally/a.kml", base.kml(base.stage("SS 1 - X", base.A))).ours is False


def test_creator_refuses():
    assert C.text(deep(dict(name="x", stages=[])))[0] is None
    assert C.text(deep(dict(name="x", stages=[dict(name="SS 1", points=[[43, -4]])])))[0] is None
    assert C.text(deep(dict(name="x", stages=[dict(name="SS 1", points=[[43, -4], [200, 5]])])))[0] is None


def test_file_names():
    mine, theirs = K.CREATOR, "<kml/>"
    files = {"/earthRally/Mine.kml": mine, "/earthRally/Selaya.kml": theirs}
    f = lambda **d: C.fileFor(deep(d), "/earthRally/", lambda p: p in files, lambda p: files.get(p))
    assert f(name="New one") == "/earthRally/New one.kml"
    assert f(name="Mine", file="/earthRally/Mine.kml") == "/earthRally/Mine.kml"
    assert f(name="Selaya", file="/earthRally/Selaya.kml") == "/earthRally/Selaya 2.kml", "another's KML is never written over"
    assert f(name="Mine") == "/earthRally/Mine 2.kml"
    assert f(name="../..\\x:y") == "/earthRally/x y.kml" and f(name="..") == "/earthRally/My rally.kml"
    assert f(name="a", file="/earthRally/../settings.kml") == "/earthRally/a.kml"


def test_page_text():
    """What the page sends (bridge.js) is Lua, and the same text again."""
    out = subprocess.run(["node", str(Path(__file__).with_name("test_creator.mjs"))], capture_output=True, encoding="utf-8", timeout=60)
    assert out.returncode == 0, out.stderr
    code = out.stdout.strip()
    got = lua.execute("local jsonDecode = function(s) return s end return " + code)
    assert json.loads(got) == {"name": "Parbayón \"2005\" \\ it's\n]]"}


def test_scenarios():
    lua.execute("""DISK = {} WRITES = 0
    FS = { fileExists = function(_, p) return DISK[p] ~= nil end, removeFile = function(_, p) DISK[p] = nil end,
      findFiles = function(_, d, m) local o = {} for p in pairs(DISK) do if p:sub(1, #d) == d and p:find('earth_rally_', 1, true) then o[#o + 1] = p end end return o end }
    jsonReadFile = function(p) return DISK[p] end jsonWriteFile = function(p, d) DISK[p] = d WRITES = WRITES + 1 end""")
    g, D = lua.globals(), "/levels/beamng_earth/scenarios/"
    r = L.read(K.parse(C.text(deep(saved()))))
    text, n = S.describe(r, L.itinerary(r, T({})), L)
    assert n == 3 and text.startswith("3 special stages, 11.") and "SS3 Saro & Co, 4.5 km" in text, text
    a, b = dict(file="/earthRally/Parbayón 1.kml", name="A", text=text), dict(file="/earthRally/Parbay_n 1.kml", name="B", text="t")
    S.sync(deep([a, b]))
    names = sorted(g.DISK.keys())
    assert len(names) == 2 and all(p.startswith(D + "earth_rally_") for p in names), names
    S.sync(deep([a, b]))
    assert g.WRITES == 2, "written once"
    g.DISK[D + "earth_rally_someone.json"] = deep([dict(name="not ours")])
    S.sync(deep([b]))
    assert sorted(v[1].name for v in g.DISK.values()) == ["B", "not ours"]
    sc = next(v[1] for v in g.DISK.values() if v[1].name == "B")
    assert S.fileOf(sc) == b["file"] and S.fileOf(deep(dict(flowgraph="other.flow.json", earthRally="x"))) is None
    flow = json.loads((base.SRC / "scenario.flow.json").read_text())
    assert flow["graphs"]["1"]["nodes"] == {} and not flow["isScenario"] and str(flow["stateGraphId"]) in flow["graphs"]


if __name__ == "__main__":
    for k, f in list(globals().items()):
        if k.startswith("test_"):
            f()
            print("ok", k)
