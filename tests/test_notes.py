"""The pacenote geometry (notes.lua) on roads of known shape. python tests/test_notes.py"""
import math
import sys
import traceback

import test_logic as base

N = base.load("notes").use(base.L)
pts = base.pts


def road(*parts, spacing=12.0, lat0=43.0, lon0=-4.0):
    """parts: ('s', metres) or ('l'|'r', radius, degrees) -> latitude / longitude points like a map's road."""
    x = y = 0.0
    h = 0.3
    out = [(x, y)]
    for p in parts:
        length = p[1] if p[0] == "s" else p[1] * math.radians(p[2])
        k = 0 if p[0] == "s" else (1 if p[0] == "r" else -1) / p[1]
        n = max(1, round(length / spacing))
        for _ in range(n):
            d = length / n
            h += k * d / 2
            chord = d if k == 0 else 2 / abs(k) * math.sin(d * abs(k) / 2)
            x += chord * math.sin(h)
            y += chord * math.cos(h)
            h += k * d / 2
            out.append((x, y))
    c = math.cos(math.radians(lat0)) * 111320
    return pts([(lat0 + b / 111320, lon0 + a / c) for a, b in out])


def corners(r):
    return list(N.corners(r).values())


def test_straight():
    assert corners(road(("s", 800))) == []
    assert corners(road(("s", 300), ("r", 900, 20), ("s", 300))) == []


def test_known_corners():
    cs = corners(road(("s", 200), ("r", 60, 60), ("s", 150), ("l", 25, 80), ("s", 200)))
    assert [c.dir for c in cs] == [1, -1]
    a, b = cs
    assert abs(a.angle - 60) < 6 and abs(b.angle - 80) < 8
    assert 105 < a.raw < 150, a.raw
    assert 44 < b.raw < 66, b.raw
    assert abs(a.s0 - 200) < 15 and abs(a.s1 - 263) < 18


def test_hairpin_and_square():
    (h,) = corners(road(("s", 150), ("r", 14, 175), ("s", 150), spacing=8))
    assert h.descriptor == "hairpin" and h.dir == 1, (h.descriptor, h.raw, h.angle)
    (q,) = corners(road(("s", 150), ("l", 9, 90), ("s", 150), spacing=7))
    assert q.descriptor == "square" and q.dir == -1, (q.descriptor, q.raw, q.angle)


def test_shape():
    (t,) = corners(road(("s", 150), ("r", 110, 35), ("r", 40, 50), ("s", 150)))
    assert t.shape == "tightens", (t.shape, t.angle)
    (o,) = corners(road(("s", 150), ("r", 40, 50), ("r", 110, 35), ("s", 150)))
    assert o.shape == "opens"
    (c,) = corners(road(("s", 150), ("r", 70, 80), ("s", 150)))
    assert c.shape is None


def test_kink_is_not_a_hard_corner():
    """A map's 14 degree kink between two long straight pieces is a fast bend."""
    cs = corners(road(("s", 300), ("r", 1, 14), ("s", 300), spacing=60))
    assert all(c.diameter > 260 for c in cs), [c.diameter for c in cs]


def test_build():
    ns = list(N.build(road(("s", 200), ("r", 60, 60), ("s", 12), ("l", 60, 60), ("s", 300))).values())
    assert ns[0].corner is None and ns[0].s == 0 and 185 < ns[0].after < 215
    assert ns[1].corner.dir == 1 and ns[2].corner.dir == -1 and ns[-1].finish
    assert ns[1].after < 30 and ns[2].before == ns[1].after and 270 < ns[2].after < 310
    assert all(a.s <= b.s for a, b in zip(ns, ns[1:]))


def test_real_stages():
    for f in base.real_kmls():
        for st in base.L.read(base.K.parse(f.read_text(encoding="utf-8"))).stages.values():
            if st.sparse:
                continue
            ns = list(N.build(st.points).values())
            km = ns[-1].s / 1000
            cs = [n.corner for n in ns if n.corner]
            hp = sum(1 for c in cs if c.descriptor and "airpin" in c.descriptor)
            print(f"    {st.name[:38]:38} {km:5.1f} km  {len(cs) / km:4.1f} corners/km  {hp} hairpins  "
                  f"diameters {sorted(round(c.diameter) for c in cs)[len(cs) // 2]} median")
            assert 1 < len(cs) / km < 20, st.name


if __name__ == "__main__":
    bad = 0
    for n, fn in list(globals().items()):
        if n.startswith("test_") and callable(fn):
            try:
                fn()
                print("ok  ", n)
            except Exception as e:
                bad += 1
                print("FAIL", n, repr(e))
                traceback.print_exc(limit=-1)
    sys.exit(bad)
