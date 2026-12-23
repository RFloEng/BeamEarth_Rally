import { useBridge } from "@/bridge"
import RallyCreator from "./RallyCreator.vue"

// The rally creator: a full-screen page, opened from the Earth Rally window (earthRally_core.openCreator).
const SOURCE = "earthRally.routes"
const routes = [{
  path: "/earth-rally-creator",
  name: "earthRallyCreator",
  component: RallyCreator,
  // (no bars of the game: they would lie over the panel's buttons)
  meta: { luaRoute: { title: "Rally creator", backTarget: "play" }, infoBar: { visible: false, showSysInfo: false }, topBar: { visible: false } },
}]

export async function onLoad() {
  const { lua } = useBridge()
  window.bngRoutes.add([{ path: SOURCE, routes }])
  const r = await lua.extensions.ui_router_routeManager.registerModRoutes(SOURCE, routes.map(x => ({ name: x.name, path: x.path, meta: x.meta })))
  if (!r?.success) {
    window.bngRoutes.remove([SOURCE])
    console.error("Earth Rally: the rally creator's page could not be registered", r?.errors)
  }
}

export async function onUnload() {
  const { lua } = useBridge()
  window.bngRoutes.remove([SOURCE])
  await lua.extensions.ui_router_routeManager.unregisterModRoutes(SOURCE, { fallbackRoute: "play" })
}
