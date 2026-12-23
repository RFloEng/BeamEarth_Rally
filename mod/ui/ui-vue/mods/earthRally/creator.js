// The rally creator's page: a map (one canvas) and a side panel, plain DOM so that it also runs in a browser for the
// tests. mount(element, bridge) -> { destroy }. bridge: bridge.js, or a stand-in (tests/creator.html).
import * as M from "./model.js"

const CSS = `
.erc { position:absolute; inset:0; display:flex; background:#14181d; color:#eee; font:14px/1.35 "Segoe UI",Roboto,sans-serif; user-select:none; }
.erc * { box-sizing:border-box; }
.erc-side { width:370px; flex:none; display:flex; flex-direction:column; background:#1d2329; border-right:1px solid #000; }
.erc-head { padding:12px 14px 8px; display:flex; align-items:center; gap:8px; }
.erc-head b { font-size:19px; flex:1; }
.erc-body { flex:1; overflow-y:auto; padding:0 14px 14px; }
.erc h4 { margin:16px 0 6px; font-size:12px; letter-spacing:.06em; text-transform:uppercase; color:#ff9a3c; }
.erc button { background:#323b45; color:#eee; border:1px solid #46525e; border-radius:4px; padding:6px 10px; font:inherit; cursor:pointer; }
.erc button:hover { background:#414d59; }
.erc button:focus-visible, .erc input:focus-visible, .erc select:focus-visible { outline:2px solid #ffb066; outline-offset:1px; }
.erc button.main { background:#e8700a; border-color:#ff8f2e; color:#fff; font-weight:600; }
.erc button.main:hover { background:#ff8420; }
.erc button.on { background:#ff9a3c; border-color:#ffc58c; color:#1a1208; font-weight:600; }
.erc button:disabled { opacity:.4; cursor:default; }
.erc button.x { padding:2px 8px; }
.erc input[type=text], .erc select { background:#0f1317; color:#fff; border:1px solid #46525e; border-radius:4px; padding:6px 8px; font:inherit; width:100%; user-select:text; }
.erc .row { display:flex; gap:6px; align-items:center; margin:6px 0; }
.erc .row > .grow { flex:1; min-width:0; }
.erc .stage { border:1px solid #323b45; border-radius:5px; padding:8px; margin:6px 0; background:#20272e; cursor:pointer; }
.erc .stage.sel { border-color:#ff9a3c; background:#2a2621; cursor:default; }
.erc .stage .t { display:flex; gap:8px; align-items:baseline; }
.erc .stage .t b { color:#ff9a3c; white-space:nowrap; }
.erc .stage .t span { flex:1; overflow:hidden; text-overflow:ellipsis; white-space:nowrap; }
.erc .dim { color:#a3b0bc; } .erc .bad { color:#ff8a78; } .erc .note { color:#f3cf7a; } .erc .good { color:#8be08b; }
.erc .small { font-size:12.5px; }
.erc table { width:100%; border-collapse:collapse; } .erc td { padding:2px 0; vertical-align:top; } .erc td + td { text-align:right; white-space:nowrap; padding-left:8px; }
.erc tr.road { cursor:pointer; } .erc tr.sel td { background:#22303f; } .erc tr.road.sel td { color:#fff; }
.erc button.link { background:none; border:0; padding:0; color:inherit; text-align:left; text-decoration:underline; } .erc button.link:hover { color:#fff; }
.erc-foot { padding:10px 14px; border-top:1px solid #000; background:#191f25; }
.erc-map { position:relative; flex:1; overflow:hidden; cursor:grab; outline:none; } .erc-map.draw { cursor:crosshair; } .erc-map.drag { cursor:grabbing; }
.erc-map canvas { position:absolute; inset:0; width:100%; height:100%; }
.erc-search { position:absolute; top:12px; left:12px; width:330px; }
.erc-search .hits { background:#1d2329; border:1px solid #46525e; border-radius:4px; margin-top:4px; max-height:280px; overflow-y:auto; }
.erc-search .hits:empty { display:none; }
.erc-search .hits > * { display:block; width:100%; text-align:left; border:0; border-radius:0; background:none; padding:7px 10px; }
.erc-tip { position:absolute; top:12px; left:50%; transform:translateX(-50%); margin-left:120px; background:rgba(20,24,29,.92); border:1px solid #ff9a3c; border-radius:5px; padding:8px 14px; max-width:46%; }
.erc-tip:empty { display:none; }
.erc-tools { position:absolute; right:12px; top:56px; display:flex; flex-direction:column; gap:6px; }
.erc-credit { position:absolute; right:6px; bottom:4px; font-size:11px; color:#fff; text-shadow:0 0 3px #000,0 0 3px #000; max-width:70%; text-align:right; pointer-events:none; }
`
const PLACES = [["parc", "Closed Park", "P", "#2f7de1"], ["service", "Service", "S", "#27a05a"], ["finish", "Finish", "F", "#111"]]
const COLORS = ["#ff5a36", "#ffc21a", "#3ddc6f", "#4ab4ff", "#d77bff", "#ff7bb0", "#9be22d", "#20d6c7"]
const ROUTE_GAP_MS = 1100, ROUTE_WAIT_MS = 45000     // (the routers' fair use: about one question a second)
const TILES_ASKED = 128

function h(tag, props = {}, ...kids) {
  const e = document.createElement(tag)
  for (const [k, v] of Object.entries(props)) {
    if (k.startsWith("on")) e.addEventListener(k.slice(2), v)
    else if (k === "class") e.className = v
    else if (k in e && k !== "list") e[k] = v
    else e.setAttribute(k, v)
  }
  for (const c of kids.flat()) if (c !== null && c !== undefined && c !== false) e.append(c)
  return e
}
const km = m => (m / 1000).toFixed(m < 9950 ? 2 : 1) + " km"

// a drawing not saved when the page was closed by something else (the map key, the pause menu): there again next time
let draft = null

export function mount(host, api) {
  let rally = M.newRally(), roads = new Map()
  let view = { lat: 43.2, lon: -3.9, z: 6 }
  let tool = "move", sel = null                   // tool: move | draw | link | parc | service | finish; sel: the stage's id,
                                                  // or a road section's key
  let files = [], margin = 1.15, connected = null, dirty = false, message = null, confirming = null
  let undo = [], player = null, credit = "", alive = true
  let base = "map", labels = true
  const timers = new Set()
  const later = (f, ms) => { const t = setTimeout(() => { timers.delete(t); if (alive) f() }, ms); timers.add(t); return t }

  // ---- the frame -----------------------------------------------------------------------------------------
  const body = h("div", { class: "erc-body" }), foot = h("div", { class: "erc-foot" })
  const canvas = h("canvas"), tip = h("div", { class: "erc-tip" }), hits = h("div", { class: "hits" }), creditEl = h("div", { class: "erc-credit" })
  const field = (props) => h("input", Object.assign({ type: "text", onfocus: () => api.typing(true), onblur: () => api.typing(false) }, props))
  const searchBox = field({ placeholder: "Search a town, a road, or 43.27, -3.80", "aria-label": "Search a place" })
  const layerBtn = h("button", { onclick: () => { base = base === "map" ? "sat" : "map"; layerBtn.textContent = base === "map" ? "Satellite" : "Map"; draw() } }, "Satellite")
  const map = h("div", { class: "erc-map", tabIndex: 0 }, canvas,
    h("div", { class: "erc-search", onmousedown: e => e.stopPropagation() }, searchBox, hits), tip,
    h("div", { class: "erc-tools", onmousedown: e => e.stopPropagation() },
      h("button", { onclick: () => zoomBy(1), "aria-label": "Zoom in" }, "+"), h("button", { onclick: () => zoomBy(-1), "aria-label": "Zoom out" }, "\u2212"),
      layerBtn, h("button", { onclick: () => { labels = !labels; draw() } }, "Names"), h("button", { onclick: () => fit() }, "Show all")), creditEl)
  const root = h("div", { class: "erc" }, h("style", {}, CSS),
    h("div", { class: "erc-side" }, h("div", { class: "erc-head" }, h("b", {}, "Rally creator"), h("button", { onclick: () => leave(() => api.close(false)) }, "Close")), body, foot), map)
  host.append(root)

  // ---- state ---------------------------------------------------------------------------------------------
  let seen = null                                 // the selection the panel last showed
  const stage = () => rally.stages.find(s => s.id === sel) || null
  const link = () => sel && sections().find(x => x.key === sel) || null
  // the points that can be moved: a stage's, or those between a road section's ends
  const points = () => { const s = stage(); return s ? (s.fixed ? [] : s.vias) : link() && rally.links[sel] || [] }
  const works = () => rally.stages.map(s => M.road(s, roads))
  const snapshot = () => JSON.stringify(rally)
  let lastKey = null
  // before a change; edits with the same key right after each other (typing, a drag) are one step
  function touch(k = null) {
    if (!k || k !== lastKey) { undo.push(snapshot()); if (undo.length > 100) undo.shift() }
    lastKey = k
    dirty = true
    message = null
  }
  function undoLast() {
    if (!undo.length) return
    rally = JSON.parse(undo.pop())
    lastKey = null
    if (!stage() && !link()) { sel = null; if (tool === "draw" || tool === "link") tool = "move" }
    changed()
  }
  function changed() { want(); render(); draw() }

  // something that would lose the drawing: asked first
  function leave(go) {
    if (!dirty) return go()
    confirming = go
    render()
  }

  // ---- roads: one question at a time, the stages' before the road sections' -------------------------------
  const sections = () => M.itinerary(rally, works().map(w => w.pts)).filter(x => x.kind === "road")
  // the road sections that use a stage's road
  const overs = new Map()
  function overlaps() {
    const lines = works().map(w => w.pts), id = lines.map(l => l.length + ":" + (l.length ? M.key(l[0], l[l.length - 1]) + M.length(l).toFixed() : "")).join("|")
    const out = [], seen = new Set()
    for (const x of sections()) {
      const w = M.way(x.vias, roads)
      if (seen.has(x.key) || w.waiting || w.missing) continue
      seen.add(x.key)
      const k = id + "#" + x.vias.flat().join()
      if (!overs.has(k)) { if (overs.size > 200) overs.clear(); overs.set(k, M.overlap(w.pts, lines)) }
      const o = overs.get(k)
      if (o.length) out.push({ ...o, key: x.key, label: x.label, names: o.stages.map(i => rally.stages[i].name).join(" and ") })
    }
    return out
  }
  let asking = false, askTimer = null
  function next() {
    if (press && press.moved) return null                  // (a point on its way: asked when it is let go)
    for (const s of rally.stages) if (s.snap && !s.fixed) for (let i = 1; i < s.vias.length; i++) if (!roads.has(M.key(s.vias[i - 1], s.vias[i]))) return [s.vias[i - 1], s.vias[i]]
    if (tool === "draw" || works().some(w => w.waiting)) return null
    for (const x of sections()) for (let i = 1; i < x.vias.length; i++) if (!roads.has(M.key(x.vias[i - 1], x.vias[i]))) return [x.vias[i - 1], x.vias[i]]
    return null
  }
  function want() { if (!asking && !askTimer) askTimer = later(() => { askTimer = null; ask() }, 350) }
  async function ask() {
    const q = !asking && connected !== false && next()
    if (!q) return
    asking = true
    const k = M.key(q[0], q[1]), t0 = Date.now()
    roads.set(k, { state: "wait" })
    let r = await api.route(q[0], q[1])
    if (r && r.id) {
      const id = r.id
      r = null
      while (alive && !r && Date.now() - t0 < ROUTE_WAIT_MS) {
        await new Promise(d => later(d, 200))
        r = await api.routeResult(id)
      }
    }
    if (!alive) return
    const pts = r && !r.error && r.points
    // (a road that ends far from the point: there is none there)
    if (pts && pts.length >= 2 && M.dist(pts[0], q[0]) < 250 && M.dist(pts[pts.length - 1], q[1]) < 250) roads.set(k, { state: "ok", pts, dist: r.dist, dur: r.dur })
    else roads.set(k, { state: "fail", error: (r && r.error) || "no answer" })
    render()
    draw()
    later(() => { asking = false; ask() }, Math.max(0, ROUTE_GAP_MS - (Date.now() - t0)))
  }
  function retry() { for (const [k, r] of roads) if (r.state === "fail") roads.delete(k); changed() }

  // ---- the panel -----------------------------------------------------------------------------------------
  function setTool(t) { tool = t; changed() }
  function addStage() {
    touch()
    const s = M.newStage(rally.stages.length + 1)
    rally.stages.push(s)
    sel = s.id
    setTool("draw")
  }
  function move(s, by) {
    const i = rally.stages.indexOf(s), j = i + by
    if (j < 0 || j >= rally.stages.length) return
    touch()
    rally.stages.splice(i, 1)
    rally.stages.splice(j, 0, s)
    changed()
  }
  function reverse(s) {
    touch()
    s.vias.reverse()
    if (s.fixed) s.fixed.reverse()
    s.marks = null
    changed()
  }
  async function open(file) {
    const d = await api.load(file)
    if (!alive) return
    if (!d || d.error) { message = { bad: true, text: (d && d.error) || "The file could not be read." }; return render() }
    roads = new Map()
    rally = M.fromSaved(d, roads)
    undo = []; dirty = false; sel = null; tool = "move"
    message = rally.ours ? null : { text: "This KML is not the creator's: it is kept, and your version is saved as a new file." }
    fit()
    changed()
  }
  function fresh() { roads = new Map(); rally = M.newRally(); undo = []; dirty = false; sel = null; tool = "move"; message = null; changed() }
  async function save(drive) {
    const r = await api.save(M.toSave(rally, roads))
    if (!alive) return
    if (!r || r.error) { message = { bad: true, text: (r && r.error) || "The game did not answer: nothing was saved." }; return render() }
    rally.file = r.file; rally.ours = true; dirty = false
    if (!files.some(f => f.file === r.file)) files.push({ file: r.file, name: r.name.replace(/\.kml$/i, "") })
    message = { good: true, text: `Saved as ${r.name}. It is in the Earth Rally window and in the game's Scenarios.` }
    render()
    if (drive) api.close(true)
  }

  function stageCard(s, i, nums, w) {
    const on = s.id === sel, L = M.length(w.pts)
    const head = h("div", { class: "t" }, h("b", {}, "SS" + nums[i].join("+")), h("span", {}, s.name),
      h("span", { class: "dim", style: "flex:none" }, w.waiting ? "planning..." : w.pts.length > 1 ? km(L) : ""))
    if (!on) return h("div", { class: "stage", onclick: () => { sel = s.id; if (tool === "draw" || tool === "link") tool = "move"; changed() } }, head)
    const name = field({ value: s.name, maxLength: 60, "aria-label": "Stage name", id: "erc-stage-name", oninput: e => { touch("name" + s.id); s.name = e.target.value; soon() } })
    const passes = h("select", { "aria-label": "Times driven", onchange: e => { touch(); s.passes = +e.target.value; changed() } },
      [1, 2, 3, 4].map(n => h("option", { value: n, selected: n === s.passes }, n === 1 ? "Driven once" : `Driven ${n} times`)))
    return h("div", { class: "stage sel" }, head, h("div", { class: "row" }, name),
      h("div", { class: "row" }, h("div", { class: "grow" }, passes), h("button", { onclick: () => move(s, -1), disabled: i === 0, title: "Earlier" }, "\u2191"),
        h("button", { onclick: () => move(s, 1), disabled: i === rally.stages.length - 1, title: "Later" }, "\u2193")),
      s.fixed ? h("div", { class: "small dim" }, "Its line comes from the KML and is used as it is. Drag it to change it.")
        : h("label", { class: "row small" }, h("input", { type: "checkbox", checked: s.snap, onchange: e => { touch(); s.snap = e.target.checked; changed() } }), "Follow the roads"),
      h("div", { class: "row", style: "flex-wrap:wrap" },
        s.fixed && h("button", { onclick: () => { touch(); M.loosen(s, roads); changed() } }, "Edit its points"),
        s.fixed ? h("button", { onclick: () => { touch(); s.fixed = null; s.vias = []; s.marks = null; setTool("draw") } }, "Draw it again")
          : tool === "draw" ? h("button", { class: "on", onclick: () => setTool("move") }, "Done") : h("button", { onclick: () => setTool("draw") }, "Add points"),
        h("button", { onclick: () => reverse(s), disabled: s.vias.length < 2 }, "Turn round"),
        h("button", { onclick: () => { touch(); rally.stages.splice(i, 1); sel = null; tool = "move"; changed() } }, "Delete")))
  }

  let soonTimer = null
  function soon() { clearTimeout(soonTimer); soonTimer = later(() => { render(); draw() }, 400) }

  function render() {
    const was = document.activeElement, id = was && root.contains(was) ? was.id : "", at = id ? [was.selectionStart, was.selectionEnd] : null
    const w = works(), nums = M.numbers(rally.stages), lines = w.map(x => x.pts)
    const top = body.scrollTop, kids = []
    if (connected === false) kids.push(h("p", { class: "bad" }, "Not connected to the BeamNG.Earth app: no map and no roads until it is."))
    if (confirming) kids.push(h("div", { class: "stage sel" }, h("div", { class: "note" }, "This rally has changes that are not saved."),
      h("div", { class: "row" }, h("button", { class: "main", onclick: () => { const go = confirming; confirming = null; dirty = false; go() } }, "Drop them"),
        h("button", { onclick: () => { confirming = null; render() } }, "Keep drawing"))))
    kids.push(h("div", { class: "row" }, h("div", { class: "grow" }, h("select", { "aria-label": "Open a rally", onchange: e => { const f = e.target.value; e.target.value = ""; if (f) leave(() => open(f)) } },
      h("option", { value: "" }, files.length ? "Open or import a KML..." : "No KML in the folder yet"), files.map(f => h("option", { value: f.file }, f.name)))),
      h("button", { onclick: () => leave(fresh) }, "New")))
    kids.push(h("h4", {}, "Rally"), field({ value: rally.name, maxLength: 60, id: "erc-name", "aria-label": "Rally name", oninput: e => { touch("rally"); rally.name = e.target.value; soon() } }))
    kids.push(h("h4", {}, "Stages"), ...rally.stages.map((s, i) => stageCard(s, i, nums, w[i])), h("button", { class: rally.stages.length ? "" : "main", onclick: addStage }, "+ New stage"))
    kids.push(h("h4", {}, "Places (optional)"))
    for (const [k, label] of PLACES) kids.push(h("div", { class: "row" }, h("button", { class: "grow" + (tool === k ? " on" : ""), style: "text-align:left", onclick: () => setTool(tool === k ? "move" : k) },
      `${label}: ${tool === k ? "click on the map" : rally[k] ? "set, click to move it" : "set it"}`),
      rally[k] && h("button", { class: "x", "aria-label": `Remove ${label}`, onclick: () => { touch(); rally[k] = null; changed() } }, "\u00d7")))
    const iti = M.itinerary(rally, lines), over = overlaps()
    if (iti.length) {
      const opened = new Set()
      let ss = 0, rs = 0, tt = 0, all = true
      const rows = iti.map(x => {
        if (x.kind === "stage") { ss += x.dist; return h("tr", {}, h("td", {}, h("b", {}, x.label)), h("td", {}, km(x.dist))) }
        if (x.kind === "place") return h("tr", {}, h("td", {}, x.label), h("td", {}))
        const way = x.vias.slice(1).map((p, i) => roads.get(M.key(x.vias[i], p))), ok = way.every(r => r && r.state === "ok")
        const d = way.reduce((a, r) => a + (ok ? r.dist : 0), 0), t = M.targetTime(way.reduce((a, r) => a + (ok ? r.dur || 0 : 0), 0), margin)
        if (ok) { rs += d; tt += t } else all = false
        const on = x.key === sel, n = x.vias.length - 2, bad = over.some(o => o.key === x.key)
        const row = h("tr", { class: "road small " + (on ? "sel" : "dim"), onclick: () => { sel = x.key; tool = "move"; changed() } },
          h("td", {}, h("button", { class: "link" }, "road " + x.label), n ? ` by ${n} point${n > 1 ? "s" : ""}` : "", bad && h("div", { class: "note" }, "uses a stage's road")),
          h("td", {}, ok ? `${km(d)}, ${t / 60} min` : way.some(r => r && r.state === "fail") ? "no road found" : "..."))
        if (!on || opened.has(x.key)) return row
        opened.add(x.key)                                // (driven twice: the buttons once)
        return [row, h("tr", { class: "sel" }, h("td", { colSpan: 2 }, h("div", { class: "row", style: "flex-wrap:wrap" },
          tool === "link" ? h("button", { class: "on", onclick: () => setTool("move") }, "Done")
            : h("button", { class: "main", disabled: n >= M.MAX_LINK, onclick: () => setTool("link") }, "Add points to pass by"),
          h("button", { disabled: !n, onclick: () => { touch(); delete rally.links[x.key]; changed() } }, "Remove its points"))))]
      })
      kids.push(h("h4", {}, "Itinerary"), h("table", {}, rows.flat()), h("p", { class: "small dim" }, `Stages ${km(ss)}. Road sections ${all ? km(rs) + ", " + Math.round(tt / 60) + " min allowed" : "being planned"}.`))
    }
    body.replaceChildren(...kids)
    body.scrollTop = top
    if (sel !== seen) {            // (a road section chosen on the map: its buttons in view)
      seen = sel
      queueMicrotask(() => { for (const e of body.querySelectorAll("tr.sel")) e.scrollIntoView({ block: "nearest" }) })
    }

    const list = M.problems(rally, lines, w, over), waiting = w.some(x => x.waiting), bad = list.some(p => p.bad)
    const none = !rally.stages.length
    foot.replaceChildren(...list.map(p => p.key ? h("button", { class: "link small note", onclick: () => { sel = p.key; setTool("link") } }, p.text) : h("div", { class: "small " + (p.bad ? "bad" : "note") }, p.text)),
      ...(w.some(x => x.missing) ? [h("button", { onclick: retry }, "Look for the roads again")] : []),
      ...(message ? [h("div", { class: message.bad ? "bad" : message.good ? "good" : "note", role: "status" }, message.text)] : []),
      h("div", { class: "row" }, h("button", { onclick: undoLast, disabled: !undo.length }, "Undo"),
        h("button", { class: "grow", disabled: none || bad || waiting, onclick: () => save(false) }, waiting ? "Planning the roads..." : "Save"),
        h("button", { class: "main grow", disabled: none || bad || waiting, onclick: () => save(true) }, "Save and drive")))
    map.classList.toggle("draw", tool !== "move")
    const s = stage()
    tip.textContent = tool === "draw" && s ? (s.vias.length === 0 ? "Click where the stage starts" : s.vias.length === 1 ? "Click along the road, up to the finish" : "Click on to go further. Enter or Done to finish, Backspace takes the last point back")
      : tool === "link" ? "Click where the road section must pass. Enter or Done to finish"
      : tool !== "move" ? `Click where the ${PLACES.find(p => p[0] === tool)[1]} goes`
      : s || link() ? "Drag the line, or click it, to make it pass somewhere else. Drag a point to move it, right-click it to remove it" : ""
    if (id) { const e = root.querySelector("#" + id); if (e) { e.focus(); try { e.setSelectionRange(at[0], at[1]) } catch (err) { /* not a text field */ } } }
  }

  // ---- the map -------------------------------------------------------------------------------------------
  const size = () => [map.clientWidth || 1, map.clientHeight || 1]
  function toScreen(p) {
    const [w, ht] = size(), s = M.TILE * 2 ** view.z, c = M.project(view.lat, view.lon, view.z), q = M.project(p[0], p[1], view.z)
    let dx = q[0] - c[0]
    if (dx > s / 2) dx -= s
    if (dx < -s / 2) dx += s
    return [w / 2 + dx, ht / 2 + q[1] - c[1]]
  }
  function fromScreen(x, y) {
    const [w, ht] = size(), c = M.project(view.lat, view.lon, view.z)
    return M.unproject(c[0] + x - w / 2, c[1] + y - ht / 2, view.z)
  }
  function zoomTo(z, x, y) {
    z = Math.max(M.MIN_Z, Math.min(M.MAX_Z, z))
    const [w, ht] = size(), p = fromScreen(x, y), q = M.project(p[0], p[1], z)
    const c = M.unproject(q[0] - x + w / 2, q[1] - y + ht / 2, z)
    view = { lat: c[0], lon: c[1], z }
    draw()
  }
  function zoomBy(d) { const [w, ht] = size(); zoomTo(Math.round(view.z) + d, w / 2, ht / 2) }
  function goTo(p, z) { view = { lat: p[0], lon: p[1], z }; draw() }
  function fit() {
    const pts = works().flatMap(w => w.pts).concat(PLACES.map(p => rally[p[0]]).filter(Boolean))
    if (!pts.length) return
    let a = 90, b = -90, c = 180, d = -180
    for (const p of pts) { a = Math.min(a, p[0]); b = Math.max(b, p[0]); c = Math.min(c, p[1]); d = Math.max(d, p[1]) }
    const [w, ht] = size(), lo = M.project(b, c, 0), hi = M.project(a, d, 0)
    const z = Math.min(15, Math.log2(Math.max(50, w - 160) / Math.max(1e-6, hi[0] - lo[0])), Math.log2(Math.max(50, ht - 160) / Math.max(1e-6, hi[1] - lo[1])))
    const m = M.unproject((lo[0] + hi[0]) / 2, (lo[1] + hi[1]) / 2, 0)
    goTo(m, Math.max(M.MIN_Z, z))
  }

  // tiles: files that BeamNG.Earth's app writes when asked
  const ready = new Set(), images = new Map()
  let missing = [], frame = 0
  function image(layer, z, x, y) {
    const k = `${layer}/${z}/${x}/${y}`
    if (!ready.has(k)) return null
    let im = images.get(k)
    if (!im) {
      im = new Image()
      im.onload = () => draw()
      im.src = api.tileUrl(layer, z, x, y)
      images.set(k, im)
      if (images.size > 700) images.delete(images.keys().next().value)
    }
    return im.complete && im.naturalWidth ? im : null
  }
  function drawTiles(g, w, ht, layer) {
    const tz = Math.max(0, Math.min(M.MAX_Z, Math.floor(view.z))), k = 2 ** (view.z - tz), S = M.TILE * k, n = 2 ** tz
    const c = M.project(view.lat, view.lon, tz), left = c[0] - w / 2 / k, top = c[1] - ht / 2 / k
    for (let ty = Math.max(0, Math.floor(top / M.TILE)); ty <= Math.min(n - 1, Math.floor((top + ht / k) / M.TILE)); ty++) {
      for (let tx = Math.floor(left / M.TILE); tx <= Math.floor((left + w / k) / M.TILE); tx++) {
        const x = ((tx % n) + n) % n, sx = (tx * M.TILE - left) * k, sy = (ty * M.TILE - top) * k
        let im = image(layer, tz, x, ty)
        if (!im) {
          const d = Math.hypot(sx + S / 2 - w / 2, sy + S / 2 - ht / 2)
          if (!ready.has(`${layer}/${tz}/${x}/${ty}`)) missing.push([d, tz, x, ty, layer])
          if (layer === "sat") im = image("satp", tz, x, ty)
        }
        if (im) { g.drawImage(im, sx, sy, S + 0.5, S + 0.5); continue }
        for (let up = 1; up <= 5 && tz - up >= 0; up++) {        // (a coarser one, stretched, meanwhile)
          const big = image(layer, tz - up, x >> up, ty >> up)
          if (!big) continue
          const part = M.TILE / 2 ** up, m = 2 ** up - 1
          g.drawImage(big, (x & m) * part, (ty & m) * part, part, part, sx, sy, S + 0.5, S + 0.5)
          break
        }
      }
    }
  }
  function draw() { if (!frame) frame = requestAnimationFrame(() => { frame = 0; if (alive) paint() }) }

  function path(g, pts) {
    g.beginPath()
    let lx = null, ly = null
    pts.forEach((p, i) => {
      const [x, y] = toScreen(p)
      if (i && i < pts.length - 1 && Math.abs(x - lx) + Math.abs(y - ly) < 1.5) return
      i ? g.lineTo(x, y) : g.moveTo(x, y)
      lx = x; ly = y
    })
  }
  function stroke(g, pts, color, width, dash = []) {
    g.lineJoin = g.lineCap = "round"
    g.setLineDash([])
    path(g, pts)
    if (!dash.length) { g.strokeStyle = "rgba(0,0,0,.7)"; g.lineWidth = width + 3; g.stroke() }
    g.setLineDash(dash)
    g.strokeStyle = color; g.lineWidth = width; g.stroke()
    g.setLineDash([])
  }
  function badge(g, p, text, color) {
    const [x, y] = toScreen(p)
    g.font = "bold 13px Segoe UI, sans-serif"
    const w = Math.max(24, g.measureText(text).width + 12)
    g.fillStyle = color; g.strokeStyle = "#fff"; g.lineWidth = 2
    g.beginPath()
    g.moveTo(x, y); g.lineTo(x - 5, y - 9); g.lineTo(x - w / 2, y - 9); g.lineTo(x - w / 2, y - 31); g.lineTo(x + w / 2, y - 31); g.lineTo(x + w / 2, y - 9); g.lineTo(x + 5, y - 9)
    g.closePath(); g.fill(); g.stroke()
    g.fillStyle = "#fff"; g.textAlign = "center"; g.textBaseline = "middle"
    g.fillText(text, x, y - 20)
  }
  function paint() {
    const [w, ht] = size(), r = window.devicePixelRatio || 1
    if (canvas.width !== Math.round(w * r) || canvas.height !== Math.round(ht * r)) { canvas.width = Math.round(w * r); canvas.height = Math.round(ht * r) }
    const g = canvas.getContext("2d")
    g.setTransform(r, 0, 0, r, 0, 0)
    g.fillStyle = "#26303a"; g.fillRect(0, 0, w, ht)
    missing = []
    drawTiles(g, w, ht, base)
    if (labels) drawTiles(g, w, ht, "labels")
    const all = works(), nums = M.numbers(rally.stages)
    let mine = null
    for (const x of sections()) {
      const w = M.way(x.vias, roads)
      if (x.key === sel) mine = w
      else stroke(g, w.pts, "#2c6fd6", 3, w.waiting || w.missing ? [3, 7] : [9, 6])
    }
    rally.stages.forEach((s, i) => { if (s.id !== sel && all[i].pts.length > 1) stroke(g, all[i].pts, COLORS[i % COLORS.length], 4) })
    const s = stage(), i = rally.stages.indexOf(s)
    if (s && all[i].pts.length > 1) stroke(g, all[i].pts, COLORS[i % COLORS.length], 6)
    if (mine) stroke(g, mine.pts, "#3d8bff", 5)
    if (!press || !press.moved) for (const o of overlaps()) for (const p of o.parts) stroke(g, p, "#ff2bd0", 3, [6, 7])      // (a road section on a stage's road)
    for (const p of points()) {
      const [x, y] = toScreen(p)
      g.beginPath(); g.arc(x, y, 7, 0, 7); g.fillStyle = "#fff"; g.fill(); g.lineWidth = 3; g.strokeStyle = "#111"; g.stroke()
    }
    rally.stages.forEach((q, j) => {
      const pts = all[j].pts
      if (!pts.length) return
      if (pts.length > 1) {
        const [x, y] = toScreen(pts[pts.length - 1])          // the finish: a small chequered flag
        for (let a = 0; a < 3; a++) for (let b = 0; b < 3; b++) { g.fillStyle = (a + b) % 2 ? "#fff" : "#111"; g.fillRect(x + 1 + a * 5, y - 26 + b * 5, 5, 5) }
        g.strokeStyle = "#111"; g.lineWidth = 2; g.beginPath(); g.moveTo(x, y); g.lineTo(x, y - 27); g.stroke()
      }
      badge(g, pts[0], "SS" + nums[j].join("+"), q.id === sel ? "#e8700a" : "#444")
    })
    for (const [k, , letter, color] of PLACES) if (rally[k]) badge(g, rally[k], letter, color)
    if (player) {
      const [x, y] = toScreen(player)
      g.beginPath(); g.arc(x, y, 6, 0, 7); g.fillStyle = "#19b5ff"; g.fill(); g.lineWidth = 2; g.strokeStyle = "#fff"; g.stroke()
    }
    creditEl.textContent = credit
    if (missing.length) askTiles(60)
  }
  let tilesTimer = null, tilesBusy = false
  function askTiles(ms) { if (!tilesTimer && !tilesBusy) tilesTimer = later(async () => {
    tilesTimer = null
    if (!missing.length || connected === false) return
    tilesBusy = true
    const got = await api.tiles(missing.sort((a, b) => a[0] - b[0]).slice(0, TILES_ASKED).map(m => m.slice(1)))
    tilesBusy = false
    if (!alive) return
    let more = false
    for (const k of Array.isArray(got) ? got : []) if (!ready.has(k)) { ready.add(k); more = true }
    if (more) draw()
    if (missing.length) askTiles(250)
  }, ms) }

  // ---- the mouse -----------------------------------------------------------------------------------------
  // what is under the pointer: a point of the selected stage, a place, a stage's line
  function hit(x, y) {
    const close = (p, r) => { const q = toScreen(p); return Math.hypot(q[0] - x, q[1] - y) < r }
    const mine = points()
    for (let i = mine.length - 1; i >= 0; i--) if (close(mine[i], 11)) return { via: i }
    for (const [k] of PLACES) if (rally[k]) { const q = toScreen(rally[k]); if (Math.abs(q[0] - x) < 14 && y > q[1] - 33 && y < q[1] + 5) return { place: k } }
    let best = null, bestD = 9
    const all = works().map((w, i) => ({ pts: w.pts, id: rally.stages[i].id })), seen = new Set()
    for (const q of sections()) if (!seen.has(q.key)) { seen.add(q.key); all.push({ pts: M.way(q.vias, roads).pts, id: q.key }) }
    all.sort((a, b) => (b.id === sel) - (a.id === sel))       // (the selected one is meant where two share a road)
    for (const w of all) {
      let b = w.pts.length ? toScreen(w.pts[0]) : null
      for (let j = 1; j < w.pts.length; j++) {
        const a = b
        b = toScreen(w.pts[j])
        const dx = b[0] - a[0], dy = b[1] - a[1], L = dx * dx + dy * dy
        const t = L ? Math.max(0, Math.min(1, ((x - a[0]) * dx + (y - a[1]) * dy) / L)) : 0
        const d = Math.hypot(a[0] + dx * t - x, a[1] + dy * t - y)
        if (d < bestD) { bestD = d; best = { line: w.id, seg: j } }
      }
      if (best && best.line === sel) break
    }
    return best
  }
  // between which of its points a click on the stage's line falls
  function viaSlot(vias, snap, seg) {
    let n = 0
    for (let i = 1; i < vias.length; i++) {
      const r = snap ? roads.get(M.key(vias[i - 1], vias[i])) : null
      n += (r && r.state === "ok" ? r.pts.length : 2) - (i > 1 ? 1 : 0)
      if (seg < n) return i
    }
    return vias.length - 1
  }
  // a new point on the selected line, at its piece `seg` (else where it lengthens the way least): { via } as hit() gives
  // it, or null when the road section has all it can take
  function addVia(at, seg = null) {
    const s = stage(), x = link()
    if (s) {
      const keep = s.fixed && M.loosen(s, roads)
      const i = keep ? keep.findIndex(k => k >= seg) : viaSlot(s.vias, s.snap, seg)
      s.vias.splice(i, 0, at)
      s.marks = null
      return { via: i }
    }
    if (!x) return null
    const mine = rally.links[x.key] || (rally.links[x.key] = [])
    if (mine.length >= M.MAX_LINK) { message = { text: `A road section takes ${M.MAX_LINK} points at most.` }; return null }
    const i = seg === null ? M.slot(x.vias, at) : viaSlot(x.vias, true, seg)
    mine.splice(i - 1, 0, at)
    return { via: i - 1 }
  }
  const where = e => { const b = map.getBoundingClientRect(); return [(e.clientX - b.left) * map.clientWidth / b.width, (e.clientY - b.top) * map.clientHeight / b.height] }
  let press = null
  function onDown(e) {
    if (e.button !== 0) return
    map.focus()
    hits.replaceChildren()
    const [x, y] = where(e)
    press = { x, y, view: { ...view }, moved: false, hit: tool === "move" ? hit(x, y) : null }
  }
  function onMove(e) {
    if (!press) return
    const [x, y] = where(e)
    if (!press.moved && Math.hypot(x - press.x, y - press.y) < 4) return
    const on = press.hit, s = stage()
    if (!press.moved && on && (on.via !== undefined || on.place)) touch()
    if (!press.moved && on && on.line && on.line === sel) {        // (the line pulled: a new point)
      touch()
      press.hit = addVia(fromScreen(x, y), on.seg) || {}
      press.moved = true
      return draw()
    }
    press.moved = true
    if (on && on.via !== undefined) { points()[on.via] = fromScreen(x, y); if (s) s.marks = null }
    else if (on && on.place) rally[on.place] = fromScreen(x, y)
    else {
      map.classList.add("drag")
      const c = M.project(press.view.lat, press.view.lon, view.z), p = M.unproject(c[0] - x + press.x, c[1] - y + press.y, view.z)
      view = { lat: p[0], lon: p[1], z: view.z }
    }
    draw()
  }
  function onUp(e) {
    const p = press
    press = null
    map.classList.remove("drag")
    if (!p) return
    if (p.moved) { if (p.hit && (p.hit.via !== undefined || p.hit.place)) changed(); return }
    const at = fromScreen(p.x, p.y), s = stage()
    if (tool === "draw" && s) {
      const last = s.vias[s.vias.length - 1]
      if (last && M.dist(last, at) < 3) return             // (a double click is one point)
      touch(); s.vias.push(at); s.marks = null; changed()
    } else if (tool === "link") {
      if (link()) { touch(); if (!addVia(at)) undo.pop(); changed() }
    } else if (tool !== "move" && tool !== "draw") { touch(); rally[tool] = at; setTool("move") }
    else if (p.hit && p.hit.line) {
      if (p.hit.line !== sel) { sel = p.hit.line; changed() }
      else { touch(); if (!addVia(at, p.hit.seg)) undo.pop(); changed() }
    } else if (!p.hit && sel !== null) { sel = null; changed() }
  }
  function onContext(e) {
    e.preventDefault()
    const [x, y] = where(e), s = stage(), on = hit(x, y)
    if (on && on.via !== undefined) { touch(); points().splice(on.via, 1); if (s) s.marks = null; changed() }
  }
  function onWheel(e) {
    e.preventDefault()
    const [x, y] = where(e)
    zoomTo(view.z - Math.sign(e.deltaY) * 0.5, x, y)
  }
  function onKey(e) {
    const typing = e.target.tagName === "INPUT" && e.target.type === "text"
    if (e.key === "Escape") {
      e.preventDefault(); e.stopPropagation()
      if (typing) e.target.blur()
      else if (tool !== "move") setTool("move")
      else if (sel !== null) { sel = null; changed() }
      else leave(() => api.close(false))
      return
    }
    if (typing) { e.stopPropagation(); return }
    const s = stage()
    if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "z") { e.preventDefault(); undoLast() }
    else if ((tool === "draw" || tool === "link") && e.key === "Enter" && e.target === map) setTool("move")
    else if (tool === "draw" && e.key === "Backspace" && s && s.vias.length) { e.preventDefault(); touch(); s.vias.pop(); changed() }
  }
  map.addEventListener("mousedown", onDown)
  window.addEventListener("mousemove", onMove)
  window.addEventListener("mouseup", onUp)
  map.addEventListener("contextmenu", onContext)
  map.addEventListener("wheel", onWheel, { passive: false })
  root.addEventListener("keydown", onKey)
  const sizes = new ResizeObserver(draw)
  sizes.observe(map)

  // ---- search --------------------------------------------------------------------------------------------
  let seq = 0
  async function search() {
    const q = searchBox.value.trim(), n = ++seq
    const ll = q.match(/^(-?\d+(?:\.\d+)?)\s*[,; ]\s*(-?\d+(?:\.\d+)?)$/)
    if (ll && Math.abs(ll[1]) <= 90 && Math.abs(ll[2]) <= 180) { hits.replaceChildren(); return goTo([+ll[1], +ll[2]], 14) }
    if (q.length < 3) return hits.replaceChildren()
    hits.replaceChildren(h("div", { class: "dim" }, "Searching..."))
    let r = await api.search(q)
    if (r && r.id) {
      const id = r.id
      r = null
      for (let i = 0; i < 150 && alive && n === seq && !r; i++) { await new Promise(d => later(d, 150)); r = await api.searchResult(id) }
    }
    if (!alive || n !== seq) return
    const found = r && Array.isArray(r.results) ? r.results : []
    hits.replaceChildren(...(found.length ? found.slice(0, 10).map(f => h("button", { onclick: () => { hits.replaceChildren(); goTo([f.lat, f.lon], 13); map.focus() } }, f.name, f.detail ? h("div", { class: "dim small" }, f.detail) : null))
      : [h("div", { class: "dim" }, r && r.error ? "The search did not answer. Try again." : "Nothing found")]))
  }
  searchBox.addEventListener("keydown", e => { if (e.key === "Enter") search() })

  // ---- the game ------------------------------------------------------------------------------------------
  async function poll() {
    const s = await api.state()
    if (!alive) return
    const was = connected
    connected = !!(s && s.connected)
    player = s && s.player ? [s.player.lat, s.player.lon] : null
    credit = "Map: EOX, \u00a9 OpenStreetMap contributors. Routing: OSRM (FOSSGIS)" + (base === "sat" && s && s.attribution ? ". " + s.attribution : "")
    if (was !== connected) changed()
    else draw()
    later(poll, 1000)
  }
  api.opened(true)
  render()
  draw()
  map.focus()
  ;(async () => {
    const d = await api.init()
    if (!alive) return
    files = d && Array.isArray(d.files) ? d.files : []
    if (d && d.margin) margin = d.margin
    const kept = draft
    draft = null
    if (kept && !(d && d.open)) {
      ({ rally, roads, view, undo } = kept)
      dirty = true
      message = { text: "Your drawing from before, not saved yet." }
      changed()
    } else if (d && d.open) await open(d.open)
    else if (d && d.at) goTo(d.at, 12)
    render()
    poll()
  })()

  return {
    destroy() {
      alive = false
      if (dirty) {
        for (const [k, r] of roads) if (r.state === "wait") roads.delete(k)
        draft = { rally, roads, view, undo }
      }
      for (const t of timers) clearTimeout(t)
      cancelAnimationFrame(frame)
      window.removeEventListener("mousemove", onMove)
      window.removeEventListener("mouseup", onUp)
      sizes.disconnect()
      api.typing(false)
      api.opened(false)
      root.remove()
    },
    // for the tests
    peek: () => ({ rally, roads, view, tool, sel, dirty, files, toScreen }),
  }
}
