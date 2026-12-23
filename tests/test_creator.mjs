// The rally creator's pure part (model.js, bridge.js's Lua text). node tests/test_creator.mjs
import assert from "node:assert/strict"
import * as M from "../mod/ui/ui-vue/mods/earthRally/model.js"
import { luaArg, luaJson } from "../mod/ui/ui-vue/mods/earthRally/bridge.js"

const st = (name, passes, vias, more = {}) => Object.assign(M.newStage(1), { name, passes, vias }, more)
const a = [43, -4], b = [43.02, -4], c = [43.04, -4.01]

// map math there and back
for (const p of [a, [-33.4, 151.2], [64, 179.9]]) {
  const q = M.unproject(...M.project(p[0], p[1], 14), 14)
  assert(M.dist(p, q) < 0.01)
}
assert(Math.abs(M.dist(a, b) - 0.02 * 111320) < 1)

// numbering
const n = (...p) => M.numbers(p.map(x => ({ passes: x })))
assert.deepEqual(n(2, 2), [[1, 3], [2, 4]])
assert.deepEqual(n(3, 1, 2), [[1, 4, 6], [2], [3, 5]])

// roads: waiting, found, none
const roads = new Map(), s = st("A", 2, [a, b, c])
assert.equal(M.road(s, roads).waiting, 2)
roads.set(M.key(a, b), { state: "ok", pts: [a, [43.01, -4.002], b], dist: 2300, dur: 200 })
roads.set(M.key(b, c), { state: "fail" })
let w = M.road(s, roads)
assert.deepEqual([w.pts.length, w.waiting, w.missing], [4, 0, 1])
assert.equal(M.road({ ...s, snap: false }, roads).pts.length, 3)

// saved: a stage with a piece missing stays a sketch, a whole one is dense
const r = Object.assign(M.newRally(), { name: "X", parc: [42.99, -4.05], stages: [s, st("B", 1, [c, [43.06, -4.01]], { snap: false })] })
let d = M.toSave(r, roads)
assert.deepEqual(d.stages.map(x => x.name), ["SS 1+3 - A", "SS 2 - B"])
assert.equal(d.stages[0].points.length, 3)
assert(d.stages[1].points.length > 10)
roads.set(M.key(b, c), { state: "ok", pts: [b, [43.03, -4.004], c], dist: 2400, dur: 200 })
d = M.toSave(r, roads)
for (const x of d.stages) for (let i = 1; i < x.points.length; i++) assert(M.dist(x.points[i - 1], x.points[i]) <= 201)

// opened again: the same road, nothing to ask, the same numbers
const again = new Map(), back = M.fromSaved({ ...d, ours: true, stages: d.stages.map((x, i) => ({ ...x, name: ["A", "B"][i], numbers: [[1, 3], [2]][i] })) }, again)
assert.equal(back.renumbered, false)
w = M.road(back.stages[0], again)
assert.deepEqual([w.waiting, w.missing, w.pts.length], [0, 0, d.stages[0].points.length])
assert.deepEqual(back.stages[0].vias, d.stages[0].vias)

// a loop driven twice over the same start: cut at the right places
const loop = [[43, -4], [43.01, -4], [43.01, -3.99], [43, -3.99], [43, -4]], lv = [loop[0], loop[2], loop[4]]
const lr = new Map(), ls = st("L", 1, lv)
M.fillRoads(ls, M.dense(loop), lr)
assert(Math.abs(M.length(M.road(ls, lr).pts) - M.length(loop)) < 1)

// somebody else's KML: a dense line is kept as it is, a sketch gets its road, odd numbers are told
const other = M.fromSaved({ name: "O", stages: [{ name: "D", numbers: [2], points: M.dense([a, b]) }, { name: "S", numbers: [1], points: [a, b, c], sparse: true }], links: {} }, new Map())
assert.deepEqual(other.stages.map(x => [x.name, !!x.fixed, x.vias.length]), [["S", false, 3], ["D", true, 2]])
assert.equal(other.renumbered, false)
assert.equal(M.fromSaved({ stages: [{ name: "D", numbers: [1, 2], points: M.dense([a, b]) }, { name: "E", numbers: [3], points: M.dense([a, b]) }] }, new Map()).renumbered, true)

// the itinerary, with a service between the passes
r.service = [43.05, -4.03]
const it = M.itinerary(r, r.stages.map(x => M.road(x, roads).pts))
assert.deepEqual(it.map(x => x.label), ["Closed Park", "to SS1", "SS1 A", "to SS2", "SS2 B", "to Service", "Service", "to SS3", "SS3 A", "to Closed Park", "Closed Park"])
assert.equal(M.targetTime(485.6, 1.15), 660)
assert.equal(M.problems(r, [[a], [a, b]], [{}, {}])[0].bad, true)

// a road section's points: through them, kept by its key, saved on the road and found again
{
  const q = Object.assign(M.newRally(), { name: "Q", parc: [42.99, -4.05], stages: [st("A", 2, [a, b], { snap: false }), st("B", 1, [c, [43.06, -4.01]], { snap: false })] })
  const lines = q.stages.map(x => M.road(x, new Map()).pts), k = `${q.stages[0].id}>${q.stages[1].id}`, v = [43.03, -4.02], onRoad = [43.0301, -4.0201]
  q.links[k] = [v]
  const sec = M.itinerary(q, lines).filter(x => x.kind === "road")
  assert.deepEqual(sec.map(x => x.vias.length), [2, 3, 2, 2])
  assert.deepEqual(sec[1].vias, [b, v, c])
  const rd = new Map([[M.key(b, v), { state: "ok", pts: [b, onRoad], dist: 1, dur: 1 }], [M.key(v, c), { state: "ok", pts: [onRoad, c], dist: 1, dur: 1 }]])
  const sv = M.toSave(q, rd)
  assert.equal(sv.links.length, 1)
  assert.deepEqual(sv.links[0].vias, [b, onRoad, c])
  assert(sv.links[0].points.length > 5)
  const ba = M.fromSaved({ ...sv, links: [sv.links[0].vias], stages: sv.stages.map((x, i) => ({ ...x, name: "AB"[i], numbers: [[1, 3], [2]][i] })) }, new Map())
  assert.deepEqual(Object.entries(ba.links), [[`${ba.stages[0].id}>${ba.stages[1].id}`, [onRoad]]])
  assert.equal(M.slot([a, b, c], [43.03, -4.004]), 2)
  assert.equal(M.slot([a, b, c], [43.01, -4.001]), 1)
}

// a road section on a stage's road is told; one that only crosses it, or leaves its end, is not
{
  const line = M.dense([a, c])
  let o = M.overlap([[43.005, -4.02], [43.005, -4.00125], [43.03, -4.0075], [43.03, -4.03]], [[b, [43.02, -3.9]], line])
  assert(o.length > 2500 && o.length < 3000 && o.parts.length === 1 && o.stages.join() === "1", JSON.stringify([o.length, o.stages]))
  o = M.overlap([[43.02, -4.03], [43.02, -3.97]], [line])
  assert.equal(o.length, 0)
  o = M.overlap([c, [43.039, -4.00975], [43.039, -4.05]], [line])
  assert.equal(o.length, 0)
  const text = M.problems(r, r.stages.map(() => line), r.stages.map(() => ({})), [{ key: "k", label: "to SS2", length: 2700, names: "A" }])
  assert(text.some(x => x.key === "k" && /2\.7 km along A/.test(x.text)))
}

// an imported line loosened: the same road, now with points
{
  const f = st("F", 1, [a, c], { fixed: M.dense([a, [43.01, -4.01], b, c]) }), L = M.length(f.fixed), fr = new Map()
  const keep = M.loosen(f, fr)
  assert(f.vias.length >= 4 && f.vias.length <= 8 && keep.length === f.vias.length && !f.fixed)
  assert(Math.abs(M.length(M.road(f, fr).pts) - L) < 1)
}

// Lua text
assert.equal(luaArg(undefined), "nil")
assert.equal(luaArg(1.5), "1.5")
console.log(luaJson({ name: 'Parbay\u00f3n "2005" \\ it\'s\n]]' }))
console.error("ok")
