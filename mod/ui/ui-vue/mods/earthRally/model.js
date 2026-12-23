// The rally being drawn, without the page: map math, stages, numbering, itinerary, what is saved. Pure, tested by
// tests/test_creator.mjs (node).
export const TILE = 256, MIN_Z = 2, MAX_Z = 18
const MAX_LAT = 85.05112878, M_PER_DEG = 111320
const rad = Math.PI / 180

export function project(lat, lon, z) {
  const s = TILE * 2 ** z, phi = Math.max(-MAX_LAT, Math.min(MAX_LAT, lat)) * rad
  return [(lon + 180) / 360 * s, (1 - Math.log(Math.tan(phi) + 1 / Math.cos(phi)) / Math.PI) / 2 * s]
}
export function unproject(x, y, z) {
  const s = TILE * 2 ** z
  const lon = ((x / s * 360) % 360 + 360) % 360 - 180
  return [Math.atan(Math.sinh(Math.PI - 2 * Math.PI * y / s)) / rad, lon]
}

export function dist(a, b) {
  const x = ((b[1] - a[1] + 540) % 360 - 180) * Math.cos(a[0] * rad), y = b[0] - a[0]
  return Math.hypot(x, y) * M_PER_DEG
}
export function length(pts) {
  let d = 0
  for (let i = 1; i < pts.length; i++) d += dist(pts[i - 1], pts[i])
  return d
}
const r6 = p => [Math.round(p[0] * 1e6) / 1e6, Math.round(p[1] * 1e6) / 1e6]

// no gap longer than `gap` metres: logic.lua takes a line with long gaps for a sketch and plans its road again
export function dense(pts, gap = 200) {
  const out = []
  pts.forEach((p, i) => {
    if (i) {
      const a = pts[i - 1], n = Math.ceil(dist(a, p) / gap)
      for (let k = 1; k < n; k++) out.push([a[0] + (p[0] - a[0]) * k / n, a[1] + (p[1] - a[1]) * k / n])
    }
    out.push(p)
  })
  return out
}

// ---- roads: the way between two points, asked once each -------------------------------------------------
export const key = (a, b) => [...r6(a), ...r6(b)].join(",")

// the road through the stage's points: { pts, waiting, missing } (missing: pieces with no road, drawn straight)
export function road(st, roads) {
  if (st.fixed) return { pts: st.fixed, waiting: 0, missing: 0 }
  const pts = []
  let waiting = 0, missing = 0
  for (let i = 1; i < st.vias.length; i++) {
    const a = st.vias[i - 1], b = st.vias[i], r = st.snap ? roads.get(key(a, b)) : null
    if (st.snap && (!r || r.state === "wait")) waiting++
    if (st.snap && r && r.state === "fail") missing++
    const piece = r && r.state === "ok" ? r.pts : [a, b]
    for (const p of piece) {
      const last = pts[pts.length - 1]
      if (!last || last[0] !== p[0] || last[1] !== p[1]) pts.push(p)
    }
  }
  if (!pts.length && st.vias.length) pts.push(st.vias[0])
  return { pts, waiting, missing }
}

// the road through a road section's points
export const way = (vias, roads) => road({ vias, snap: true }, roads)

// An imported line made one with points to move: the few vertices that shape it (their indices are returned). Its road
// stays as it is between them.
export function loosen(st, roads, most = 8) {
  if (!st.fixed) return null
  const p = st.fixed, keep = [0, p.length - 1], c = Math.cos(p[0][0] * rad)
  const off = (k, a, b) => {
    const bx = (b[1] - a[1]) * c, by = b[0] - a[0], x = (p[k][1] - a[1]) * c, y = p[k][0] - a[0], L = bx * bx + by * by
    const t = L ? Math.max(0, Math.min(1, (x * bx + y * by) / L)) : 0
    return Math.hypot(x - bx * t, y - by * t)
  }
  while (keep.length < Math.min(most, p.length)) {
    let best = 0, at = -1
    for (let i = 1; i < keep.length; i++) for (let k = keep[i - 1] + 1; k < keep[i]; k++) { const d = off(k, p[keep[i - 1]], p[keep[i]]); if (d > best) { best = d; at = k } }
    if (at < 0) break
    keep.push(at)
    keep.sort((x, y) => x - y)
  }
  st.vias = keep.map(i => [...p[i]])
  for (let i = 1; i < keep.length; i++) {
    const pts = p.slice(keep[i - 1], keep[i] + 1)
    roads.set(key(st.vias[i - 1], st.vias[i]), { state: "ok", pts, dist: length(pts) })
  }
  st.fixed = null
  st.snap = true
  return keep
}

// where in the list of points (vias[0], ..., the last) a new one goes: between the two it lengthens the way least
export function slot(vias, p) {
  let best = Infinity, at = 1
  for (let i = 1; i < vias.length; i++) {
    const d = dist(vias[i - 1], p) + dist(p, vias[i]) - dist(vias[i - 1], vias[i])
    if (d < best) { best = d; at = i }
  }
  return at
}

// The parts of a road section that run along a stage: { length, parts = [points...], stages = [index...] }. Crossing one
// is not that; nor are its first and last metres, where it leaves a stage and comes to the next.
const NEAR_M = 14, STEP_M = 25, END_M = 150
export function overlap(pts, lines) {
  const total = length(pts), at = dense(pts, STEP_M), hits = []
  const c = Math.cos((pts[0] || [0])[0] * rad) * M_PER_DEG
  const cell = 0.002, grid = new Map()
  lines.forEach((l, n) => { for (let i = 1; i < l.length; i++) {
    const a = l[i - 1], b = l[i]
    for (let y = Math.floor(Math.min(a[0], b[0]) / cell) - 1; y <= Math.floor(Math.max(a[0], b[0]) / cell) + 1; y++)
      for (let x = Math.floor(Math.min(a[1], b[1]) / cell) - 1; x <= Math.floor(Math.max(a[1], b[1]) / cell) + 1; x++) {
        const k = y + "," + x
        grid.has(k) ? grid.get(k).push([a, b, n]) : grid.set(k, [[a, b, n]])
      }
  } })
  let s = 0
  at.forEach((p, i) => {
    if (i) s += dist(at[i - 1], p)
    let on = -1
    if (s > END_M && s < total - END_M) for (const [a, b, n] of grid.get(Math.floor(p[0] / cell) + "," + Math.floor(p[1] / cell)) || []) {
      const bx = (b[1] - a[1]) * c, by = (b[0] - a[0]) * M_PER_DEG, x = (p[1] - a[1]) * c, y = (p[0] - a[0]) * M_PER_DEG, L = bx * bx + by * by
      const t = L ? Math.max(0, Math.min(1, (x * bx + y * by) / L)) : 0
      if (Math.hypot(x - bx * t, y - by * t) < NEAR_M) { on = n; break }
    }
    hits.push(on)
  })
  const out = { length: 0, parts: [], stages: [] }
  for (let i = 0; i < at.length; i++) {
    if (hits[i] < 0) continue
    let j = i
    while (j + 1 < at.length && hits[j + 1] >= 0) j++
    const part = at.slice(i, j + 1), L = length(part)
    if (L > 200) {
      out.length += L
      out.parts.push(part)
      for (let k = i; k <= j; k++) if (!out.stages.includes(hits[k])) out.stages.push(hits[k])
    }
    i = j
  }
  return out
}

// A saved stage's line cut back into the roads between its points, so that they need not be asked again
export function fillRoads(st, points, roads) {
  let from = 0
  for (let i = 1; i < st.vias.length; i++) {
    let to = points.length - 1
    if (i < st.vias.length - 1) {
      let best = Infinity
      for (let j = from + 1; j < points.length; j++) {
        const d = dist(points[j], st.vias[i])
        if (d < best - 0.01) { best = d; to = j }
        else if (best < 60 && d > best + 400) break         // (the first time the road comes by, not a later one)
      }
    }
    const pts = points.slice(from, to + 1)
    if (pts.length >= 2) roads.set(key(st.vias[i - 1], st.vias[i]), { state: "ok", pts, dist: length(pts) })
    from = to
  }
}

// ---- the rally ------------------------------------------------------------------------------------------
let serial = 0
export const newStage = (n) => ({ id: ++serial, name: `Stage ${n}`, passes: 1, vias: [], snap: true, fixed: null, marks: null })
export const newRally = () => ({ name: "My rally", file: null, ours: false, parc: null, start: null, service: null, finish: null, stages: [], links: {} })
// (links: the points a road section must pass, by its key: "<from>><to>", each a stage's id or a place's name)
export const MAX_LINK = 10          // (BeamNG.Earth's GPS takes ten on the way)

// what creator.lua's load gives -> the rally, its known roads put into `roads`
const list = v => Array.isArray(v) ? v : v && typeof v === "object" ? Object.values(v) : []   // (an empty Lua table comes as {})
export function fromSaved(d, roads) {
  const r = Object.assign(newRally(), { name: d.name || "Rally", file: d.file, ours: !!d.ours })
  for (const k of ["parc", "start", "service", "finish"]) r[k] = d[k] ? list(d[k]) : null
  const all = list(d.stages).map((s, i) => {
    const st = Object.assign(newStage(i + 1), { name: s.name || `Stage ${i + 1}`, snap: s.snap !== false })
    const nums = list(s.numbers), pts = list(s.points).map(list), vias = list(s.vias).map(list), m = s.marks || {}
    st.passes = Math.max(1, nums.length)
    st.marks = { startAt: m.startAt || null, finishAt: m.finishAt || null, stopAt: m.stopAt || null, tcAt: m.tcAt || null, own: list(m.own) }
    if (vias.length >= 2) {
      st.vias = vias
      if (st.snap && !s.sparse) fillRoads(st, pts, roads)
    } else if (s.sparse && pts.length <= 40) st.vias = pts       // (a sketch: its road is planned now)
    else { st.fixed = pts; st.vias = [pts[0], pts[pts.length - 1]] }
    return { st, first: nums.length ? nums[0] : 1e6 + i, nums }
  })
  all.sort((a, b) => a.first - b.first)
  r.stages = all.map(a => a.st)
  // the road sections' points: each to the section with those ends
  const ways = list(d.links).map(l => list(l).map(list)).filter(l => l.length > 2)
  for (const x of itinerary(r, r.stages.map(s => s.fixed || s.vias))) {
    if (x.kind !== "road" || r.links[x.key]) continue
    const w = ways.find(l => dist(l[0], x.from) < 1600 && dist(l[l.length - 1], x.to) < 1600)
    const near = w && ways.reduce((a, l) => ends(l, x) < ends(a, x) ? l : a, w)
    if (near) r.links[x.key] = near.slice(1, -1)
  }
  const now = numbers(r.stages)
  r.renumbered = all.some((a, i) => a.nums.length && a.nums.join() !== now[i].join())
  return r
}

const ends = (l, x) => dist(l[0], x.from) + dist(l[l.length - 1], x.to)

// the numbers each stage is driven under: all once in order, then again those with more passes
export function numbers(stages) {
  const out = stages.map(() => [])
  let n = 0
  const most = Math.max(0, ...stages.map(s => s.passes))
  for (let p = 1; p <= most; p++) stages.forEach((s, i) => { if (s.passes >= p) out[i].push(++n) })
  return out
}

export function targetTime(dur, margin) { return Math.max(60, Math.ceil((dur * margin + 60) / 60 - 1e-6) * 60) }

// the rally in driving order, as logic.lua's itinerary: { kind, label, from, to, key, vias } (from / to: a road section's
// ends; vias: they and the points between)
export function itinerary(r, lines) {
  const nums = numbers(r.stages), runs = []
  r.stages.forEach((s, i) => { if (lines[i].length >= 2) nums[i].forEach(n => runs.push({ n, i })) })
  runs.sort((a, b) => a.n - b.n)
  const out = [], start = r.parc || r.start || r.service
  let at = start, id = r.parc ? "parc" : r.start ? "start" : "service", seen = new Set()
  if (start) out.push({ kind: "place", label: "Closed Park" })
  const go = (to, name, toId) => {
    const key = `${id}>${toId}`
    if (at) out.push({ kind: "road", label: `to ${name}`, from: at, to, key, vias: [at, ...(r.links[key] || []), to] })
    at = to; id = toId
  }
  for (const run of runs) {
    if (seen.has(run.i) && r.service) {
      go(r.service, "Service", "service")
      out.push({ kind: "place", label: "Service" })
      seen = new Set()
    }
    seen.add(run.i)
    const line = lines[run.i]
    go(line[0], `SS${run.n}`, r.stages[run.i].id)
    out.push({ kind: "stage", label: `SS${run.n} ${r.stages[run.i].name}`, dist: length(line), stage: run.i })
    at = line[line.length - 1]
  }
  const last = r.finish ? "finish" : r.parc ? "parc" : r.start ? "start" : "service"
  const end = r.finish || r.parc || r.start || r.service
  if (end && runs.length) {
    const name = end === r.parc ? "Closed Park" : "Finish"
    go(end, name, last)
    out.push({ kind: "place", label: name })
  }
  return out
}

// what creator.lua's save takes. A stage with a piece still without its road is saved as a sketch: the game plans it then.
export function toSave(r, roads) {
  const nums = numbers(r.stages), works = r.stages.map(s => road(s, roads))
  const whole = w => !w.waiting && !w.missing
  const saved = works.map((w, i) => (whole(w) ? dense(w.pts) : r.stages[i].vias).map(r6))
  // the road sections with points of their own, by the ends the game will see
  const shown = itinerary(r, works.map(w => w.pts)), links = [], done = new Set()
  itinerary(r, saved).forEach((x, i) => {
    if (x.kind !== "road" || x.vias.length < 3 || done.has(x.key)) return
    done.add(x.key)
    const w = way(shown[i].vias, roads)
    // (the points on the road itself: the game's GPS takes one as passed within 40 m of it)
    const on = x.vias.map((p, k) => {
      const next = k && k < x.vias.length - 1 && roads.get(key(shown[i].vias[k], shown[i].vias[k + 1]))
      return next && next.state === "ok" ? next.pts[0] : p
    })
    links.push({ points: (whole(w) ? dense(w.pts) : x.vias).map(r6), vias: on.map(r6) })
  })
  return {
    name: r.name.trim() || "My rally", file: r.file, parc: r.parc, start: r.start, service: r.service, finish: r.finish, links,
    stages: r.stages.map((s, i) => ({
      name: `SS ${nums[i].join("+")} - ${s.name.trim() || "Stage " + (i + 1)}`, snap: s.snap, marks: s.marks || undefined,
      vias: s.fixed ? undefined : s.vias.map(r6), points: saved[i],
    })),
  }
}

// things to mend or to know, for the page: [{ bad, text }]
export function problems(r, lines, works, over = []) {
  const out = []
  if (!r.stages.length) return out
  r.stages.forEach((s, i) => {
    const L = length(lines[i])
    if (lines[i].length < 2) out.push({ bad: true, text: `${s.name}: it needs a start and a finish.` })
    else if (L < 500) out.push({ text: `${s.name}: only ${Math.round(L)} m long.` })
    if (works[i].missing) out.push({ text: `${s.name}: no road found for ${works[i].missing} piece(s), drawn straight. Move a point, or turn off "Follow the roads".` })
  })
  for (const o of over) out.push({ warn: true, key: o.key, text: `The road ${o.label} runs ${(o.length / 1000).toFixed(1)} km along ${o.names}. Give it points to pass by.` })
  if (r.renumbered) out.push({ text: "The stages of this KML had other numbers: they are numbered in the order of this list." })
  if (!r.parc && !r.start && !r.service) out.push({ text: "No closed park set: the game looks for a town near the first stage." })
  return out
}
