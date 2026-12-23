// The creator's calls to the game: earthRally_core (core.lua), and BeamNG.Earth's own map functions for the tiles and
// the search. Each returns a promise (undefined when the game answers nil).
const TILE_DIR = "/temp/beamngEarth/maptiles2/"

// a value as a Lua expression
export function luaArg(v) { return v === undefined || v === null ? "nil" : typeof v === "number" ? String(v) : JSON.stringify(String(v)) }
export function luaJson(v) { return `jsonDecode(${JSON.stringify(JSON.stringify(v))})` }

export function gameBridge() {
  const run = code => { if (window.bngApi && window.bngApi.engineLua) window.bngApi.engineLua(code) }
  const ask = expr => new Promise(done => {
    if (window.bngApi && window.bngApi.engineLua) window.bngApi.engineLua(expr, done)
    else done(undefined)
  })
  const ours = (f, args = "") => ask(`earthRally_core and earthRally_core.${f}(${args}) or nil`)
  const earth = (f, args = "") => ask(`beamngEarth_settings and beamngEarth_settings.${f} and beamngEarth_settings.${f}(${args}) or nil`)
  return {
    init: () => ours("creatorInit"),
    load: file => ours("creatorLoad", luaArg(file)),
    save: d => ours("creatorSave", luaJson(d)),
    route: (a, b) => ours("creatorRoute", [a[0], a[1], b[0], b[1]].map(luaArg).join(",")),
    routeResult: id => ours("creatorRouteResult", luaArg(id)),
    // (asked every second: BeamNG.Earth gives the car's controls back when its map stops asking)
    state: () => earth("uiMapState"),
    tiles: list => earth("mapTiles", luaJson(list)),
    tileUrl: (layer, z, x, y) => TILE_DIR + (layer === "sat" ? "" : layer === "satp" ? "prov/" : layer + "/") +
      `${z}/${x}/${y}${layer === "labels" ? ".png" : ".jpg"}`,
    search: q => earth("uiGeocode", `${luaArg(q)}, true`),
    searchResult: id => earth("uiGeocodeResult", luaArg(id)),
    typing: on => run(`if setCEFTyping then setCEFTyping(${on ? "true" : "false"}) end`),
    opened: on => run(`if earthRally_core then earthRally_core.creatorShown(${on ? "true" : "false"}) end; if beamngEarth_settings and beamngEarth_settings.mapOpened then beamngEarth_settings.mapOpened(${on ? "true" : "false"}) end`),
    close: drive => run((drive ? "if earthRally_core then earthRally_core.creatorDrive() end; " : "") +
      "if ui_router and ui_router.navigate then ui_router.navigate('play') else guihooks.trigger('ChangeState', {state = 'play'}) end"),
  }
}
