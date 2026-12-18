<!-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. -->
<!-- THE POSE STUDIO (route darsPose): pose mode with its joints listed on the left, the picked one's handles as
     sliders on the right, the camera put on whatever you pick. The middle is left to the game: his orange joint
     balls, their arrows and rings work there as ever, and the right mouse button circles the camera round. -->
<template>
  <div class="ps-root">
    <!-- the game's part of the screen: the pointer passed on to pose mode (its balls, arrows, rings - the left
         button, the wheel on a picked hand). The camera: the buttons on the right -->
    <div class="ps-pad" @pointerdown="padDown" @pointermove="padMove" @pointerup="padUp" @pointerleave="padLeave"
      @wheel.prevent="padWheel" @contextmenu.prevent @auxclick.prevent @mousedown.middle.prevent></div>
    <div class="ps-top ps-panel">
      <span class="ps-kicker">DARS · Pose studio</span>
      <span class="ps-crumb">Car: <b>{{ st.model || "-" }}</b></span>
      <span class="ps-crumb">Setup: <b>{{ st.configName || "none yet" }}</b><span v-if="st.dirty" class="ps-dirty"> · unsaved</span></span>
      <span class="ps-grow"></span>
      <BngButton accent="main" @click="save">Save for this car</BngButton>
      <BngButton accent="outlined" @click="askExit">Back to the game</BngButton>
    </div>

    <div v-if="st.msg" class="ps-msg ps-panel">{{ st.msg }}</div>

    <div v-if="st.on" class="ps-left ps-panel">
      <!-- the walk-through: every position this car has, one after another -->
      <div class="ps-sec">Walk-through</div>
      <div v-if="!tools.walk" class="ps-pad1">
        <BngButton accent="main" @click="walk('start')">Step through every position</BngButton>
        <div class="ps-hint ps-hint0">Seat, wheel, pedals, shifter, handbrake... each held for you to fix, then Next. Save at the end.</div>
      </div>
      <div v-else class="ps-pad1 ps-walk">
        <div class="ps-walk-n">Step {{ tools.walk.i }} of {{ tools.walk.n }}</div>
        <div class="ps-walk-t">{{ tools.walk.t }}</div>
        <div class="ps-hint ps-hint0">{{ tools.walk.tip }}</div>
        <div v-for="f in tools.walk.flags" :key="f" class="ps-flag">⚠ {{ f }}</div>
        <div class="ps-row">
          <BngButton accent="outlined" :disabled="tools.walk.i <= 1" @click="walk('back')">Back</BngButton>
          <BngButton v-if="tools.walk.i < tools.walk.n" accent="main" @click="walk('next')">Next</BngButton>
          <BngButton v-else accent="main" @click="walk('finish')">Finish and save</BngButton>
        </div>
        <div class="ps-row">
          <BngButton accent="ghost" @click="walk('again')">Show this step again</BngButton>
          <BngButton accent="ghost" @click="walk('stop')">Stop</BngButton>
        </div>
      </div>
      <template v-if="tools.cpIssues && tools.cpIssues.length && !tools.walk">
        <div class="ps-sec">Check pass ({{ tools.cpAt }})</div>
        <div v-for="f in tools.cpIssues" :key="f" class="ps-flag ps-flag-l">⚠ {{ f }}</div>
      </template>
      <div class="ps-sec">Posing</div>
      <div class="ps-acts">
        <span v-for="a in st.acts" :key="a.k" class="ps-act" :class="{ on: st.act === a.k }" @click="setAct(a.k)">{{ a.t }}</span>
      </div>
      <template v-if="st.hbEnd">
        <div class="ps-sec">Handbrake lever</div>
        <div class="ps-acts">
          <span class="ps-act" :class="{ on: st.hbEnd === 'rest' }" @click="hbEnd('rest')">At rest</span>
          <span class="ps-act" :class="{ on: st.hbEnd === 'pull' }" @click="hbEnd('pull')">Pulled</span>
          <span v-if="st.hbPosed" class="ps-act" @click="hbEnd('auto')">Forget the pulled pose</span>
        </div>
        <div class="ps-hint">Pose the handbrake hand on the lever at rest, then pulled. When you pull it, the hand goes from one to the other round the lever.</div>
      </template>
      <template v-if="st.rangeEnd">
        <div class="ps-sec">Range lever</div>
        <div class="ps-acts">
          <span class="ps-act" :class="{ on: st.rangeEnd === 'hi' }" @click="rangeEnd('hi')">High</span>
          <span class="ps-act" :class="{ on: st.rangeEnd === 'lo' }" @click="rangeEnd('lo')">Low</span>
        </div>
        <div class="ps-hint">Pose the hand on the lever in high, then in low. When the range changes, the hand goes from one to the other with the lever.</div>
      </template>
      <template v-if="st.act === 'ctl'">
        <div class="ps-sec">Controls in this car</div>
        <div class="ps-hint">Pick one: his hand goes to it and stays. Pose it with "Hand on the control" and the hand's fingers.</div>
        <template v-for="cg in ctlGroups" :key="cg.name">
          <div class="ps-sub2">{{ cg.name }}</div>
          <div v-for="c in cg.list" :key="c.t" class="ps-joint" :class="{ on: c.t === st.ctl }" @click="pickCtl(c.t)">
            {{ c.name }}<span v-if="c.moves" class="ps-tag">moves</span>
          </div>
        </template>
        <template v-if="st.ctl">
          <div class="ps-sec">This control</div>
          <div class="ps-hint" v-if="!st.ctlReady">{{ st.ctlStatus && st.ctlStatus.startsWith('out of reach') ? "Out of his reach from the seat." : "His hand is on its way..." }}</div>
          <div class="ps-sub2">Hand</div>
          <div class="ps-acts">
            <span class="ps-act" :class="{ on: !st.ctlHand }" @click="ctlSet('hand', 0)">Either (nearest)</span>
            <span class="ps-act" :class="{ on: st.ctlHand === 1 }" @click="ctlSet('hand', 1)">Left</span>
            <span class="ps-act" :class="{ on: st.ctlHand === 2 }" @click="ctlSet('hand', 2)">Right</span>
          </div>
          <div class="ps-sub2">Touch</div>
          <div class="ps-acts">
            <span class="ps-act" :class="{ on: !st.ctlTouch }" @click="ctlSet('g', 0)">Auto{{ st.ctlTouchAuto ? " (" + st.ctlTouchAuto + ")" : "" }}</span>
            <span v-for="(n, i) in touchNames" :key="n" class="ps-act" :class="{ on: st.ctlTouch === i + 1 }" @click="ctlSet('g', i + 1)">{{ n }}</span>
          </div>
          <template v-if="st.ctlMoves">
            <div class="ps-sub2">Its moving part</div>
            <div class="ps-acts">
              <span class="ps-act" :class="{ on: st.ctlEnd !== 'b' }" @click="ctlEnd('a')">At rest</span>
              <span class="ps-act" :class="{ on: st.ctlEnd === 'b' }" @click="ctlEnd('b')">Moved</span>
            </div>
            <div class="ps-hint">Pose the hand with it at rest, then moved. When it's used, the hand rides it from one to the other.</div>
          </template>
        </template>
      </template>
      <template v-for="g in groups" :key="g.name">
        <div class="ps-sec">{{ g.name }}</div>
        <div v-for="j in g.joints" :key="j.id" class="ps-joint" :class="{ on: j.id === st.sel, off: !j.usable }"
          @click="j.usable && pick(j.id)">{{ j.name }}</div>
      </template>
    </div>

    <div v-if="st.on" class="ps-right ps-panel">
      <div class="ps-kicker">{{ selName || "Pick a joint" }}</div>
      <div class="ps-sub" v-if="!st.sel">From the list, or click an orange ball on him.</div>
      <!-- how far the picked hand / foot is from what it holds -->
      <div v-if="tools.readout" class="ps-read" :class="tools.readout.ok ? 'ps-ok' : 'ps-warn'">● {{ tools.readout.t }}</div>
      <!-- click to place, nudges -->
      <template v-if="tools.canPlace">
        <div class="ps-sec">Place it</div>
        <div class="ps-row">
          <BngButton :accent="tools.placeArmed ? 'main' : 'outlined'" @click="place('arm')">{{ tools.placeArmed ? "Click on the screen..." : "Click to place" }}</BngButton>
          <span v-if="tools.placing" class="ps-sub">placing...</span>
        </div>
        <div class="ps-nudge">
          <span></span><BngButton accent="ghost" @click="nudge('fwd', 1)">Fwd</BngButton><span></span>
          <BngButton accent="ghost" @click="nudge('left', 1)">Left</BngButton>
          <BngButton accent="ghost" @click="nudge('up', 1)">Up</BngButton>
          <BngButton accent="ghost" @click="nudge('left', -1)">Right</BngButton>
          <span></span><BngButton accent="ghost" @click="nudge('fwd', -1)">Back</BngButton>
          <BngButton accent="ghost" @click="nudge('up', -1)">Down</BngButton>
        </div>
        <label class="ps-fine"><input type="checkbox" v-model="fine" /> Fine steps (1 mm instead of 5 mm)</label>
        <div class="ps-sub" v-if="tools.placeMsg">{{ tools.placeMsg }}</div>
        <div class="ps-sub">Keys: arrows forward / back / left / right, Page Up / Down up / down, Shift for fine, P to click-place.</div>
      </template>
      <template v-if="st.handPoses && st.handPoses.length">
        <div class="ps-sec">Hand poses</div>
        <div class="ps-acts ps-acts-flush">
          <span v-for="p in st.handPoses" :key="p.k" class="ps-act" @click="handPose(p.k)">{{ p.t }}</span>
        </div>
        <div class="ps-sub">Sets every finger at once, for what this hand is doing now. Fine-tune with the sliders.</div>
        <div class="ps-row"><BngButton accent="outlined" @click="mirrorHand">Mirror this hand to the other</BngButton></div>
        <div class="ps-sub">Copies this hand's pose (fingers, the hand's move / turn, wrist, elbow) onto the other hand, mirrored - for what the hands are doing now. The other hand's own pose for it is replaced.</div>
      </template>
      <div v-for="c in st.controls" :key="c.key" class="ps-ctl">
        <div class="ps-ctl-h"><span>{{ c.name }}</span><span class="ps-val">{{ fmtCtl(c, vals[c.key]) }}</span></div>
        <BngSlider :model-value="vals[c.key]" :min="c.lo" :max="c.hi" :step="stepOf(c)" :debounce="0" :emit-while-dragging="true"
          @update:modelValue="v => slide(c, v)" @interactionStart="dragging[c.key] = true" @interactionEnd="endDrag(c)" />
      </div>

      <template v-if="st.knob && st.knob.from">
        <div class="ps-sec ps-mt">Gear lever</div>
        <div class="ps-sub">
          <span :class="st.knob.from === 'model' ? 'ps-ok' : 'ps-warn'">●</span>
          {{ st.knob.from === "model" ? "Knob found from its model" : "Model not found: hand on the lever's pivot" }}
          <span v-if="st.knob.mesh"> · {{ st.knob.mesh }}</span>
        </div>
        <div class="ps-sub" v-if="st.knob.split"><span class="ps-blue">●</span> Range lever: {{ st.knob.split }}</div>
      </template>
      <div class="ps-sec ps-mt">Camera</div>
      <div class="ps-row">
        <BngButton accent="outlined" :disabled="!st.sel" @click="cam('focus')">Focus on the joint</BngButton>
        <BngButton accent="outlined" :disabled="!st.cam" @click="cam('free')">Free camera</BngButton>
      </div>
      <div class="ps-row" v-if="st.cam">
        <BngButton accent="ghost" @click="cam('orbit', 0, 10)">▲ Up</BngButton>
        <BngButton accent="ghost" @click="cam('orbit', 0, -10)">▼ Down</BngButton>
      </div>
      <div class="ps-row" v-if="st.cam">
        <BngButton accent="ghost" @click="cam('orbit', -20, 0)">◀ Left</BngButton>
        <BngButton accent="ghost" @click="cam('orbit', 20, 0)">Right ▶</BngButton>
      </div>
      <div class="ps-row" v-if="st.cam">
        <BngButton accent="ghost" @click="cam('zoom', 0.8)">Closer</BngButton>
        <BngButton accent="ghost" @click="cam('zoom', 1.25)">Further</BngButton>
      </div>
      <div class="ps-sub">The free camera stays where it is when you pick a joint. Focus on the joint to circle it with the arrows; Free camera lets it go.</div>
    </div>

    <div class="ps-bottom ps-panel">
      <span>Click a ball: pick a joint</span><span>Drag its arrows: move · its rings: turn (Shift: fine)</span>
      <span>Mouse wheel on a picked hand: open / close it</span><span>Camera: the buttons on the right</span>
    </div>

    <div v-if="exitAsk" class="ps-modal">
      <div class="ps-box ps-panel">
        <div class="ps-kicker">Unsaved changes</div>
        <p>Save this car's pose before going back to the game?</p>
        <div class="ps-row">
          <BngButton accent="main" @click="leave('save')">Save and go back</BngButton>
          <BngButton accent="outlined" @click="leave('keep')">Go back, keep them unsaved</BngButton>
          <BngButton accent="destructive" @click="leave('discard')">Discard them</BngButton>
          <BngButton accent="ghost" @click="exitAsk = false">Stay</BngButton>
        </div>
      </div>
    </div>
  </div>
</template>

<script setup>
import { ref, reactive, computed, onMounted, onUnmounted } from "vue"
import { BngButton, BngSlider } from "@/common/components/base"
import { runLua, fireLua, keepRunning } from "./api.js"

const st = ref({ on: false, joints: [], controls: [], acts: [] })
const vals = reactive({})
const dragging = reactive({})
const exitAsk = ref(false)
const fine = ref(false)
// (41_posetools: click to place, how far off, the walk-through, the check pass's list)
const tools = computed(() => st.value.tools || {})
let timer = null, sendTimer = {}
const arr = x => (Array.isArray(x) ? x : x && typeof x === "object" ? Object.values(x) : [])

// ---- the pointer over the game (the pad): sent on to the game - where it is, the left button, the wheel - at most
// ~40 a second while it moves (the camera itself: the buttons on the right)
const pad = { x: 0.5, y: 0.5, down: false, orbit: false, ox: 0, oy: 0, odx: 0, ody: 0, lastSend: 0, timer: null }
function padPos(e) {
  const w = window.innerWidth || 1, h = window.innerHeight || 1
  pad.x = e.clientX / w
  pad.y = e.clientY / h
}
function sendMouse(clicked = false, wheel = 0, inside = true) {
  fireLua(`if driverArms and driverArms.poseStudioMouse then driverArms.poseStudioMouse(${pad.x.toFixed(4)}, ${pad.y.toFixed(4)}, ${pad.down}, ${clicked}, ${wheel}, ${inside}) end`)
  pad.lastSend = performance.now()
}
function flushOrbit() {
  pad.timer = null
  if (pad.odx === 0 && pad.ody === 0) return
  fireLua(`if driverArms and driverArms.poseStudioOrbit then driverArms.poseStudioOrbit(${pad.odx}, ${pad.ody}) end`)
  pad.odx = pad.ody = 0
}
function padDown(e) {
  padPos(e)
  try { e.target.setPointerCapture(e.pointerId) } catch (err) {}
  if (e.button === 0) { pad.down = true; sendMouse(true) }
}
function padMove(e) {
  padPos(e)
  if (performance.now() - pad.lastSend > 25) sendMouse()
}
function padUp(e) {
  padPos(e)
  if (e.button === 0) { pad.down = false; sendMouse() }
}
function padLeave() { if (!pad.down && !pad.orbit) sendMouse(false, 0, false) }
function padWheel(e) { padPos(e); sendMouse(false, e.deltaY < 0 ? 1 : -1) }

const groups = computed(() => {
  const order = ["Body", "Right arm", "Left arm", "Right hand", "Left hand", "Right leg", "Left leg", "Controls"]
  const by = {}
  for (const j of st.value.joints || []) (by[j.group] = by[j.group] || []).push(j)
  return order.filter(n => by[n]).map(n => ({ name: n, joints: by[n] }))
})
const selName = computed(() => ((st.value.joints || []).find(j => j.id === st.value.sel) || {}).name)

async function refresh() {
  const res = await runLua(`driverArms and driverArms.poseStudioState and driverArms.poseStudioState() or ""`)
  if (!res) return
  let d
  try { d = typeof res === "string" ? JSON.parse(res) : res } catch (e) { return }
  // (an empty list comes from the game as {} - not a list: made one)
  for (const k of ["joints", "controls", "acts", "ctlList", "handPoses"]) d[k] = arr(d[k])
  st.value = d
  for (const c of d.controls) if (!dragging[c.key]) vals[c.key] = c.value
}

function call(fn, ...args) {
  const a = args.map(v => (typeof v === "number" ? String(v) : JSON.stringify(String(v)))).join(", ")
  fireLua(`if driverArms and driverArms.${fn} then driverArms.${fn}(${a}) end`)
}
function pick(id) { call("poseStudioSelect", id); setTimeout(refresh, 60) }
function setAct(k) { call("poseStudioAct", k); setTimeout(refresh, 80) }
function hbEnd(e) { call("poseStudioHbEnd", e); setTimeout(refresh, 80) }
function rangeEnd(e) { call("poseStudioRangeEnd", e); setTimeout(refresh, 80) }
// (the controls - 38_controls)
const touchNames = ["Fingertip", "Press", "Grab", "Pull", "Pinch"]
const ctlGroups = computed(() => {
  const by = {}, order = []
  for (const c of arr(st.value.ctlList)) { if (!by[c.group]) { by[c.group] = []; order.push(c.group) } by[c.group].push(c) }
  return order.map(n => ({ name: n, list: by[n] }))
})
function pickCtl(t) { call("poseStudioCtl", Number(t)); setTimeout(refresh, 80) }
function ctlEnd(e) { call("poseStudioCtlEnd", e); setTimeout(refresh, 80) }
function ctlSet(f, v) { call("poseStudioCtlSet", f, Number(v)); setTimeout(refresh, 80) }
function handPose(k) { call("poseStudioHandPose", k); setTimeout(refresh, 80) }
function mirrorHand() { call("poseStudioMirrorHand"); setTimeout(refresh, 80) }
function cam(cmd, a = 0, b = 0) { call("poseStudioCam", cmd, a, b); setTimeout(refresh, 80) }
function walk(cmd) { call("poseStudioWalk", cmd); setTimeout(refresh, 120) }
function place(cmd) { call("poseStudioPlace", cmd); setTimeout(refresh, 60) }
function nudge(ax, sign, f) { call("poseStudioNudge", ax, sign, (f ?? fine.value) ? 1 : 0); setTimeout(refresh, 120) }
// the keys: arrows / Page Up / Down nudge the picked joint (Shift: fine), P arms click to place
function onKey(e) {
  if (!st.value.on || !st.value.sel || !tools.value.canPlace) return
  const t = e.target && e.target.tagName
  if (t === "INPUT" || t === "TEXTAREA") return
  const f = e.shiftKey || fine.value
  const map = { ArrowUp: ["fwd", 1], ArrowDown: ["fwd", -1], ArrowLeft: ["left", 1], ArrowRight: ["left", -1], PageUp: ["up", 1], PageDown: ["up", -1] }
  if (map[e.key]) { e.preventDefault(); nudge(map[e.key][0], map[e.key][1], f); return }
  if (e.key === "p" || e.key === "P") { e.preventDefault(); place("arm") }
}
function save() { fireLua(`if driverArms then driverArms.uiAction("save") end`); setTimeout(refresh, 300) }

function stepOf(c) {
  if (c.kind === "turn") return 1
  if (c.kind === "grip") return 0.05
  return c.hi - c.lo > 2 ? 0.5 : 0.002
}
function fmtCtl(c, v) {
  const n = parseFloat(v)
  if (!isFinite(n)) return ""
  const sg = n > 0 ? "+" : ""
  if (c.kind === "turn") return sg + n.toFixed(0) + "°"
  if (c.kind === "grip") return sg + (n * 100).toFixed(0) + "%"
  if (c.hi - c.lo <= 2) return sg + (n * 100).toFixed(1) + " cm"
  return sg + n.toFixed(1)
}
// (sent as it's dragged - ~12 a second - and once more when let go: he moves with the slider)
function slide(c, v) {
  vals[c.key] = v
  dragging[c.key] = true
  if (sendTimer[c.key]) return
  sendTimer[c.key] = setTimeout(() => { sendTimer[c.key] = null; call("poseStudioSet", c.key, vals[c.key]) }, 80)
}
function endDrag(c) {
  call("poseStudioSet", c.key, vals[c.key])
  setTimeout(() => { dragging[c.key] = false }, 400)
}

function askExit() {
  if (st.value.dirty) { exitAsk.value = true; return }
  leave("keep")
}
function leave(answer) {
  exitAsk.value = false
  if (answer === "save" || answer === "discard") call("poseStudioAnswer", answer)
  // (the route's own leave hook ends pose mode - changes kept as they are now)
  setTimeout(() => fireLua(`if ui_router and ui_router.navigate then ui_router.navigate("play") end`), answer === "keep" ? 0 : 250)
}

onMounted(() => {
  keepRunning()
  window.addEventListener("keydown", onKey)
  refresh()
  timer = setInterval(refresh, 250)
})
onUnmounted(() => {
  if (timer) clearInterval(timer)
  window.removeEventListener("keydown", onKey)
  for (const k in sendTimer) if (sendTimer[k]) clearTimeout(sendTimer[k])
})
</script>

<style lang="scss" scoped>
.ps-root { position: fixed; inset: 0; pointer-events: none; color: #e9edf2; font-size: 1rem; }
.ps-pad { position: absolute; inset: 0; pointer-events: auto; background: transparent; }
.ps-panel { pointer-events: auto; z-index: 1; background: rgba(18, 21, 26, 0.92); border: 1px solid rgba(255, 255, 255, 0.1); border-radius: 0.6rem;
  box-shadow: 0 0.5rem 1.5rem rgba(0, 0, 0, 0.45); }
.ps-top { position: absolute; left: 1rem; right: 1rem; top: 1rem; display: flex; align-items: center; gap: 1.25rem; padding: 0.6rem 1rem; }
.ps-grow { flex: 1; }
.ps-kicker { font-size: 0.85rem; letter-spacing: 0.14em; text-transform: uppercase; color: #ffb066; font-weight: 600; }
.ps-crumb { color: #9aa4b1; } .ps-crumb b { color: #fff; } .ps-dirty { color: #ffb066; }
.ps-msg { position: absolute; left: 50%; top: 5.5rem; transform: translateX(-50%); padding: 0.8rem 1.2rem; }
.ps-left { position: absolute; left: 1rem; top: 5rem; bottom: 4.5rem; width: 18rem; overflow-y: auto; padding: 0.5rem 0; }
.ps-right { position: absolute; right: 1rem; top: 5rem; width: 22rem; max-height: calc(100% - 10rem); overflow-y: auto; padding: 1rem; }
.ps-sec { padding: 0.8rem 1rem 0.3rem; font-size: 0.75rem; letter-spacing: 0.12em; text-transform: uppercase; color: #7f8a97; }
.ps-right .ps-sec { padding-left: 0; }
.ps-mt { margin-top: 0.75rem; }
.ps-joint { padding: 0.45rem 1rem 0.45rem 1.5rem; cursor: pointer; }
.ps-joint:hover { background: rgba(255, 255, 255, 0.05); }
.ps-joint.on { background: rgba(240, 125, 26, 0.2); border-left: 3px solid #f07d1a; padding-left: calc(1.5rem - 3px); color: #fff; }
.ps-joint.off { opacity: 0.35; cursor: default; }
.ps-acts { display: flex; flex-wrap: wrap; gap: 0.35rem; padding: 0.25rem 1rem 0.5rem; }
.ps-act { padding: 0.25rem 0.6rem; border-radius: 1rem; border: 1px solid rgba(255, 255, 255, 0.15); font-size: 0.85rem; cursor: pointer; }
.ps-hint { padding: 0 1rem 0.5rem; font-size: 0.8rem; line-height: 1.3; opacity: 0.7; }
.ps-sub2 { padding: 0.4rem 1rem 0.1rem; font-size: 0.75rem; color: #9aa4b1; }
.ps-tag { margin-left: 0.5rem; font-size: 0.7rem; padding: 0 0.35rem; border-radius: 0.5rem; background: rgba(240, 125, 26, 0.25); color: #ffb066; }
.ps-acts-flush { padding-left: 0; padding-right: 0; }
.ps-act:hover { border-color: #f07d1a; }
.ps-ok { color: #40e65a; } .ps-warn { color: #ff8c1a; } .ps-blue { color: #4d8cff; }
.ps-act.on { background: #f07d1a; border-color: #f07d1a; color: #14161a; font-weight: 600; }
.ps-sub { color: #9aa4b1; font-size: 0.85rem; margin: 0.4rem 0; }
.ps-ctl { margin: 0.6rem 0; }
.ps-ctl-h { display: flex; justify-content: space-between; margin-bottom: 0.2rem; }
.ps-val { color: #ffb066; font-variant-numeric: tabular-nums; }
.ps-row { display: flex; flex-wrap: wrap; gap: 0.4rem; margin: 0.4rem 0; }
.ps-bottom { position: absolute; left: 50%; bottom: 1rem; transform: translateX(-50%); display: flex; gap: 1.5rem; padding: 0.5rem 1rem;
  font-size: 0.85rem; color: #aeb7c2; white-space: nowrap; }
.ps-modal { position: absolute; inset: 0; pointer-events: auto; z-index: 2; background: rgba(0, 0, 0, 0.45); display: flex; align-items: center; justify-content: center; }
.ps-box { padding: 1.25rem; max-width: 40rem; }
.ps-pad1 { padding: 0.25rem 1rem 0.5rem; }
.ps-hint0 { padding: 0.4rem 0 0; }
.ps-walk-n { font-size: 0.75rem; color: #9aa4b1; }
.ps-walk-t { font-size: 1.05rem; font-weight: 600; color: #fff; margin: 0.15rem 0; }
.ps-flag { color: #ffb066; font-size: 0.85rem; margin: 0.3rem 0; }
.ps-flag-l { padding: 0 1rem; }
.ps-read { font-size: 0.9rem; margin: 0.4rem 0; }
.ps-nudge { display: grid; grid-template-columns: repeat(3, 1fr); gap: 0.3rem; margin: 0.4rem 0; }
.ps-fine { display: flex; align-items: center; gap: 0.4rem; font-size: 0.85rem; color: #aeb7c2; margin: 0.3rem 0; }
.ps-box p { margin: 0.6rem 0 1rem; }
</style>
