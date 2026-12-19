<!-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. -->
<!-- One DARS page: its groups - a switch for the group, check boxes, sliders - bound to the mod's settings. -->
<template>
  <div class="dars-card">
    <div class="dars-head">
      <div class="dars-kicker">DARS</div>
      <div class="dars-title">{{ title }}</div>
    </div>
    <!-- (the hover tip: a slot always there that only ever grows - to the longest tip seen - and never shrinks, so
    showing, changing or hiding a tip can't move the page back and forth; a tip that came and went below the rows made
    the page jump up and down, the row under the mouse changing each time) -->
    <div ref="tipEl" class="dars-tip" :class="{ empty: !tip }" :style="tipH ? { minHeight: tipH + 'px' } : null">
      <template v-if="tip"><b>{{ tip.t }}</b><span>{{ tip.d }}</span></template>
      <span v-else>Point at a setting to see what it does.</span>
    </div>
    <div v-if="!loaded" class="dars-wait">Waiting for the game...</div>
    <div v-else class="dars-body">
      <!-- (the Seats page: this vehicle config's passenger places - count and eye positions - 45_seats) -->
      <div v-if="section === 'seats'" class="dars-group dars-seats">
        <div class="dars-gh">
          <span class="dars-gt">Passenger seats - {{ (st.seats && st.seats.model) || st.model || "this car" }}</span>
        </div>
        <div class="dars-row">
          <span class="dars-lbl">Seats: {{ st.seats && st.seats.custom ? "custom places" : "automatic" }}</span>
          <div class="dars-seg">
            <span class="dars-opt" :class="{ on: !(st.seats && st.seats.custom) }" @click="seatAct('auto')">Automatic</span>
            <span class="dars-opt" :class="{ on: !!(st.seats && st.seats.custom) }" @click="seatAct('customise')">Customise</span>
          </div>
        </div>
        <div class="dars-seat-note">{{ (st.seats && st.seats.builtinDesc) || "" }}</div>
        <template v-if="st.seats && st.seats.custom">
          <div v-for="(s, i) in (st.seats.list || [])" :key="i" class="dars-seat">
            <div class="dars-seat-head">
              <b>Seat {{ i + 1 }}</b>
              <BngButton accent="outlined" @click="seatAct('remove:' + (i + 1))">Remove</BngButton>
            </div>
            <div v-for="ax in AXES" :key="ax.i" class="dars-row dars-srow">
              <span class="dars-lbl">{{ ax.t }}</span>
              <div class="dars-slider">
                <BngSlider :model-value="seatVal(i, ax.i)" :min="ax.min" :max="ax.max" :step="0.01" :debounce="0" :emit-while-dragging="true"
                  @update:modelValue="v => seatSlide(i, ax.i, v)" @interactionStart="seatDrag[i + ':' + ax.i] = true" @interactionEnd="seatEnd(i, ax.i)" />
                <span class="dars-val">{{ fmtM(seatVal(i, ax.i)) }}</span>
              </div>
            </div>
          </div>
          <div class="dars-row dars-gbtns">
            <BngButton accent="main" @click="seatAct('add')">Add a seat</BngButton>
          </div>
        </template>
        <div v-else class="dars-seat-note">Click Customise to set this car's own passenger seats (number and positions).</div>
        <div class="dars-seat-note">Positions are metres in the car's own frame: left / right (+ left), back / forward (+ back), up / down (+ up), from the car's reference node. More than 4 places are fine (a bus). Saved with “Save for this car”.</div>
      </div>
      <div v-for="g in groups" :key="g.t" class="dars-group" :class="{ off: g.k && !cfg[g.k] }">
        <div class="dars-gh" @mouseenter="showTip(g.t, groupTip(g))" @mouseleave="hideTip">
          <span class="dars-gt">{{ g.t }}</span>
          <BngSwitch v-if="g.k" :model-value="!!cfg[g.k]" @valueChanged="v => toggle(g, v)" />
        </div>
        <div v-for="c in visible(g.checks)" :key="c.k" class="dars-row" @mouseenter="showTip(c.t, tips.tips[c.k])" @mouseleave="hideTip">
          <span class="dars-lbl">{{ c.t }}</span>
          <BngSwitch :model-value="!!cfg[c.k]" @valueChanged="v => setBool(c.k, v)" />
        </div>
        <div v-for="s in visible(g.sliders)" :key="s.k" class="dars-row dars-srow" @mouseenter="showTip(s.t, tips.tips[s.k])" @mouseleave="hideTip">
          <span class="dars-lbl">{{ s.t }}</span>
          <div class="dars-slider">
            <BngSlider :model-value="vals[s.k]" :min="s.min" :max="s.max" :step="s.step" :debounce="0" :emit-while-dragging="true"
              @update:modelValue="v => slide(s, v)" @interactionStart="dragging[s.k] = true" @interactionEnd="endDrag(s)" />
            <span class="dars-val">{{ fmt(vals[s.k], s) }}</span>
          </div>
        </div>
        <template v-for="c in g.choices || []" :key="c.t">
          <div v-if="!c.when || c.when(cfg, st)" class="dars-row" @mouseenter="showTip(c.t, choiceTip(c))" @mouseleave="hideTip">
            <span class="dars-lbl">{{ c.t }}</span>
            <div class="dars-seg">
              <span v-for="o in c.opts" :key="o.v" class="dars-opt" :class="{ on: isOn(c, o) }" @click="choose(c, o)">{{ o.t }}</span>
            </div>
          </div>
        </template>
        <div v-if="g.buttons" class="dars-row dars-gbtns">
          <BngButton v-for="b in g.buttons" :key="b.a" accent="main" :disabled="!can(b)" @click="doAction(b.a)">{{ b.t }}</BngButton>
        </div>
      </div>
      <div class="dars-foot">
        <BngButton accent="outlined" @click="resetPage">{{ resetArmed ? "Click again to reset this page" : "Reset this page" }}</BngButton>
        <BngButton accent="main" @click="save">{{ st.dirty ? "Save for this car" : "Saved" }}</BngButton>
      </div>
    </div>
  </div>
</template>

<script setup>
import { ref, reactive, computed, watch, nextTick, onMounted, onUnmounted } from "vue"
import { BngButton, BngSlider, BngSwitch } from "@/common/components/base"
import { getState, setValue, action, liveOn, keepRunning } from "./api.js"
import { SECTIONS, GROUPS, sectionKeys, fmt } from "./schema.js"
import tips from "./tips.json"

const props = defineProps({ section: { type: String, default: "car" } })

const cfg = reactive({})
const vals = reactive({})
const seatDraft = reactive({})
const seatDrag = reactive({})
let seatSendTimer = {}
const AXES = [
  { i: 1, t: "Left (+) / right (-)", min: -6, max: 6 },
  { i: 2, t: "Back (+) / forward (-)", min: -6, max: 12 },
  { i: 3, t: "Up (+) / down (-)", min: -1, max: 4 },
]
const st = ref({})
const loaded = ref(false)
const dragging = reactive({})
const tip = ref(null)
const resetArmed = ref(false)
let timer = null, sendTimer = {}, resetTimer = null, tick = 0

const title = computed(() => (SECTIONS.find(s => s.id === props.section) || {}).label || "DARS")
// (a group only for some cars - when(cfg, status): the handlebars)
const groups = computed(() => (GROUPS[props.section] || []).filter(g => !g.when || g.when(cfg, st.value)))

function groupTip(g) { return (g.tip && tips.sections[g.tip]) || (g.tipKey && tips.tips[g.tipKey]) || (g.k && tips.tips[g.k]) || "" }
function showTip(t, d) { tip.value = d ? { t, d } : null }
const tipEl = ref(null)
const tipH = ref(0)
watch(tip, () => nextTick(() => {
  const h = tipEl.value ? tipEl.value.offsetHeight : 0
  if (h > tipH.value) tipH.value = h
}))
function hideTip() { tip.value = null }

async function refresh(full) {
  const d = await getState(full)
  if (!d) return
  st.value = d.status || {}
  // (the Seats page draft: the live values while a slider is dragged, the game's from the status otherwise)
  syncSeats(st.value)
  if (!d.cfg) return
  for (const k in d.cfg) {
    cfg[k] = d.cfg[k]
    if (typeof d.cfg[k] === "number" && !dragging[k]) vals[k] = d.cfg[k]
  }
  // (the steering wheel fit and the seat are this car's own: from the status)
  const s = st.value
  if (s.wheelFit) {
    if (!dragging.wheelFitR && typeof s.wheelFit.r === "number") vals.wheelFitR = cfg.wheelFitR = s.wheelFit.r
    if (!dragging.wheelFitD && typeof s.wheelFit.d === "number") vals.wheelFitD = cfg.wheelFitD = s.wheelFit.d
  }
  if (s.carSeat && !dragging.carSeatMove && typeof s.carSeat.value === "number") vals.carSeatMove = s.carSeat.value
  loaded.value = true
}

function syncSeats(s) {
  const list = s && s.seats && s.seats.list
  if (!Array.isArray(list)) return
  for (const k in seatDraft) if (Number(k) >= list.length) delete seatDraft[k]
  list.forEach((row, i) => {
    const dst = seatDraft[i] || (seatDraft[i] = [row[0], row[1], row[2]])
    for (let a = 0; a < 3; a++) if (!seatDrag[i + ":" + (a + 1)]) dst[a] = row[a]
  })
}
function seatVal(i, ax) {
  const row = seatDraft[i]
  const v = row ? row[ax - 1] : 0
  return typeof v === "number" && isFinite(v) ? v : 0
}
function fmtM(v) {
  const n = Number(v)
  if (!isFinite(n)) return ""
  return (n > 0 ? "+" : "") + n.toFixed(2) + " m"
}
function seatSlide(i, ax, v) {
  const row = seatDraft[i]
  if (!row) return
  row[ax - 1] = v
  const key = i + ":" + ax
  seatDrag[key] = true
  if (seatSendTimer[key]) return
  seatSendTimer[key] = setTimeout(() => {
    seatSendTimer[key] = null
    const r = seatDraft[i]
    if (r) action(`seat:set:${i + 1}:${ax}:${Number(r[ax - 1]).toFixed(3)}`)
  }, 80)
}
function seatEnd(i, ax) {
  const r = seatDraft[i]
  const key = i + ":" + ax
  if (seatSendTimer[key]) { clearTimeout(seatSendTimer[key]); seatSendTimer[key] = null }
  if (r) action(`seat:set:${i + 1}:${ax}:${Number(r[ax - 1]).toFixed(3)}`)
  setTimeout(() => { seatDrag[key] = false }, 350)
}
function seatAct(cmd) {
  action("seat:" + cmd)
  setTimeout(() => refresh(true), 250)
}

function toggle(g, v) {
  cfg[g.k] = v
  setValue(g.k, v)
  if (g.both) { cfg[g.both] = v; setValue(g.both, v) }
}
function setBool(k, v) { cfg[k] = v; setValue(k, v) }

// (sent as it's dragged - at most ~12 a second - and once more when let go)
function slide(s, v) {
  vals[s.k] = v
  dragging[s.k] = true
  if (sendTimer[s.k]) return
  sendTimer[s.k] = setTimeout(() => { sendTimer[s.k] = null; setValue(s.k, vals[s.k]) }, 80)
}
function endDrag(s) {
  setValue(s.k, vals[s.k])
  cfg[s.k] = vals[s.k]
  setTimeout(() => { dragging[s.k] = false }, 400)
}

function resetPage() {
  if (!resetArmed.value) {
    resetArmed.value = true
    resetTimer = setTimeout(() => (resetArmed.value = false), 3000)
    return
  }
  resetArmed.value = false
  action("reset:" + sectionKeys(props.section).join(","))
  setTimeout(() => refresh(true), 200)
}
function save() { action("save"); setTimeout(() => refresh(false), 300) }
// (a button that's only for when something's waiting: the car seat moved, not yet applied)
function can(b) {
  if (b.when === "seatPending") return !!(st.value.carSeat && st.value.carSeat.pending)
  return true
}
function doAction(a) { action(a); setTimeout(() => refresh(true), 500) }
// (a row of choices: a setting (k) or something the game keeps (cur, from the status); picked with its own action)
// (rows shown only sometimes - when(cfg, status): the walking camera's first-person ones)
function visible(list) { return (list || []).filter(r => !r.when || r.when(cfg, st.value)) }
function choiceTip(c) { return (c.tip && (tips.sections[c.tip] || tips.tips[c.tip])) || "" }
function isOn(c, o) {
  const v = c.cur ? c.cur(cfg, st.value) : cfg[c.k]
  return typeof o.v === "number" ? Math.abs(Number(v) - o.v) < 1e-6 : v === o.v
}
function choose(c, o) {
  if (c.k) cfg[c.k] = o.v
  action(c.act + ":" + o.v)
  setTimeout(() => refresh(true), 250)
}

onMounted(() => {
  // (live: the game kept running behind the menu, so every change shows on him as it's made)
  if (liveOn()) keepRunning()
  refresh(true)
  // (the status twice a second, everything every 3 s - only while this page is open)
  timer = setInterval(() => { tick++; refresh(tick % 6 === 0) }, 500)
})
onUnmounted(() => {
  if (timer) clearInterval(timer)
  if (resetTimer) clearTimeout(resetTimer)
  for (const k in sendTimer) if (sendTimer[k]) clearTimeout(sendTimer[k])
  for (const k in seatSendTimer) if (seatSendTimer[k]) clearTimeout(seatSendTimer[k])
})
</script>

<style lang="scss" scoped>
.dars-card { display: flex; flex-direction: column; min-height: 100%; color: #e9edf2; }
.dars-head { padding: 1rem 1.25rem 0.75rem; border-bottom: 1px solid rgba(255, 255, 255, 0.08); }
.dars-kicker { font-size: 0.8rem; letter-spacing: 0.14em; color: #ffb066; font-weight: 600; }
.dars-title { font-size: 1.4rem; font-weight: 600; margin-top: 0.25rem; }
.dars-wait { padding: 1.25rem; opacity: 0.7; }
.dars-body { padding: 0.5rem 0 0; }
.dars-group { padding: 0.25rem 0 0.5rem; border-bottom: 1px solid rgba(255, 255, 255, 0.06); }
.dars-group.off .dars-row { opacity: 0.45; }
.dars-gh { display: flex; align-items: center; justify-content: space-between; padding: 0.6rem 1.25rem 0.3rem; }
.dars-gt { font-size: 0.8rem; letter-spacing: 0.12em; text-transform: uppercase; color: #9aa4b1; }
.dars-row { display: flex; align-items: center; justify-content: space-between; gap: 1rem; padding: 0.35rem 1.25rem; }
.dars-lbl { flex: 1 1 auto; }
.dars-slider { display: flex; align-items: center; gap: 0.75rem; flex: 0 0 55%; }
.dars-slider > :first-child { flex: 1 1 auto; }
.dars-val { width: 4.5rem; text-align: right; color: #ffb066; font-variant-numeric: tabular-nums; }
.dars-tip { flex: 0 0 auto; box-sizing: border-box; height: auto; margin: 0.75rem 1.25rem 0; padding: 0.5rem 0.8rem;
  border-left: 3px solid #f07d1a; background: linear-gradient(rgba(240, 125, 26, 0.08), rgba(240, 125, 26, 0.08)), #1b1e23;
  position: sticky; top: 0; z-index: 2; display: flex; flex-direction: column; gap: 0.2rem;
  font-size: 0.85rem; line-height: 1.3; min-height: 4.5rem; }
.dars-tip.empty { opacity: 0.55; border-left-color: rgba(240, 125, 26, 0.4); }
.dars-gbtns { justify-content: flex-end; }
.dars-seg { display: flex; flex-wrap: wrap; gap: 0.3rem; justify-content: flex-end; flex: 0 0 60%; }
.dars-opt { padding: 0.25rem 0.65rem; border-radius: 1rem; border: 1px solid rgba(255, 255, 255, 0.15); font-size: 0.85rem; cursor: pointer; }
.dars-opt:hover { border-color: rgba(255, 176, 102, 0.6); }
.dars-opt.on { background: #f07d1a; border-color: #f07d1a; color: #14161a; font-weight: 600; }
.dars-foot { display: flex; justify-content: flex-end; gap: 0.75rem; padding: 1rem 1.25rem; }
.dars-seat { border: 1px solid rgba(255, 255, 255, 0.08); border-radius: 0.4rem; margin: 0.4rem 1.25rem 0.6rem; padding: 0.25rem 0 0.35rem; }
.dars-seat-head { display: flex; align-items: center; justify-content: space-between; padding: 0.45rem 0.75rem 0.15rem; }
.dars-seat-note { padding: 0.35rem 1.25rem; font-size: 0.82rem; line-height: 1.35; opacity: 0.75; }
</style>
