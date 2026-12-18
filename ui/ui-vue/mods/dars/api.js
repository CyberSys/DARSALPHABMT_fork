// DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved.
// Talking to the mod's game side: the same three calls the old HUD app made (driverArms.uiGetState / uiSet / uiAction).
import { useBridge } from "@/bridge"

function engineLua(code) {
  const { api } = useBridge()
  return new Promise(resolve => {
    try { api.engineLua(code, resolve) } catch (e) { resolve(null) }
  })
}

// (a statement run as it is - no answer wanted. With an answer the code is put inside a call as its argument,
// so it has to be an expression: an 'if ... end' there was a Lua error)
function fire(code) {
  const { api } = useBridge()
  try { api.engineLua(code) } catch (e) {}
}

function luaVal(v) {
  if (typeof v === "boolean") return v ? "true" : "false"
  if (typeof v === "number") return isFinite(v) ? String(v) : "0"
  return JSON.stringify(String(v))
}

// the status, and with full: the settings, the setups list and the steering animations
export async function getState(full) {
  const res = await engineLua(`driverArms and driverArms.uiGetState(${full ? "true" : "false"}) or ""`)
  if (!res) return null
  try { return typeof res === "string" ? JSON.parse(res) : res } catch (e) { return null }
}

export function setValue(key, value) {
  fire(`if driverArms then driverArms.uiSet(${JSON.stringify(key)}, ${luaVal(value)}) end`)
}

export function action(name) {
  fire(`if driverArms then driverArms.uiAction(${JSON.stringify(name)}) end`)
}

export function runLua(code) { return engineLua(code) }

// LIVE: the pause menu stops the game; with this on (the default) the DARS pages set it running again, so what
// you change shows on him straight away. Kept per browser (the UI's own storage)
export function liveOn() {
  try { return window.localStorage.getItem("darsLive") !== "0" } catch (e) { return true }
}
export function setLive(on) {
  try { window.localStorage.setItem("darsLive", on ? "1" : "0") } catch (e) {}
  if (on) keepRunning()
}
export function keepRunning() {
  fire("if simTimeAuthority and simTimeAuthority.getPause and simTimeAuthority.getPause() then simTimeAuthority.pause(false) end")
}

// a statement run with no answer wanted (the pose studio's calls)
export function fireLua(code) { fire(code) }

// to the pose studio's own screen (pose mode starts as it opens - its route's enter hook)
export function openPoseStudio() {
  fire(`if ui_router and ui_router.navigate then ui_router.navigate("darsPose") end`)
}
