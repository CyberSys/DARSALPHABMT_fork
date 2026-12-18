// DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved.
// The DARS tab in the pause menu: one button per page, each opening the settings card for it (card 1) with the
// car / setup card beside it (card 2).
import { lua } from "@/bridge"
import { SECTIONS } from "./schema.js"
import PoseStudio from "./PoseStudio.vue"

const TAB = "dars"
const DIR = "/ui/ui-vue/mods/dars"

// the pose studio's own screen: over the running game (not paused, the HUD apps hidden, no bars), pose mode on
// while it's open (its enter / leave hooks - driverArms.poseStudioEnter / Leave)
const ROUTE_SOURCE = "dars.routes"
const ROUTES = [
  {
    path: "/dars-pose",
    name: "darsPose",
    component: PoseStudio,
    meta: {
      uiNav: false,
      triggerPause: false,
      infoBar: { visible: false, showSysInfo: false },
      topBar: { visible: false },
      uiApps: { shown: false },
      luaRoute: {
        title: "DARS pose studio",
        backTarget: "play",
        onEnter: "driverArms.poseStudioEnter",
        onLeave: "driverArms.poseStudioLeave",
      },
    },
  },
]
function toLuaRoutes(records) {
  return records.map(r => ({ name: r.name, path: r.path, meta: r.meta }))
}

export async function onLoad() {
  // (the screen's failing to register never stops the tab)
  try {
    window.bngRoutes.add([{ path: ROUTE_SOURCE, routes: ROUTES }])
    const res = await lua.extensions.ui_router_routeManager.registerModRoutes(ROUTE_SOURCE, toLuaRoutes(ROUTES))
    if (!res?.success) {
      window.bngRoutes.remove([ROUTE_SOURCE])
      console.error("DARS: could not register the pose studio screen", res?.errors)
    }
  } catch (e) { console.error("DARS: pose studio screen", e) }
  const pa = lua.extensions.ui_pause_actions
  await pa.registerModTab({
    id: TAB,
    label: "DARS",
    icon: "steeringWheelSporty",
    card2ComponentName: `${DIR}/SideCard.vue`,
  })
  for (const s of SECTIONS) {
    await pa.registerModButton({
      id: `dars-${s.id}`,
      tabId: TAB,
      label: s.label,
      icon: s.icon,
      componentName: `${DIR}/SettingsCard.vue`,
      props: { section: s.id },
      card2ComponentName: `${DIR}/SideCard.vue`,
      card2Props: { section: s.id },
    })
  }
  await pa.registerModButton({
    id: "dars-pose",
    tabId: TAB,
    label: "Pose studio",
    icon: "personSolid",
    componentName: `${DIR}/PoseCard.vue`,
    card2ComponentName: `${DIR}/SideCard.vue`,
  })
}

export async function onUnload() {
  await lua.extensions.ui_pause_actions.unregisterModTab(TAB)
  try {
    window.bngRoutes.remove([ROUTE_SOURCE])
    await lua.extensions.ui_router_routeManager.unregisterModRoutes(ROUTE_SOURCE, { fallbackRoute: "play" })
  } catch (e) {}
}
