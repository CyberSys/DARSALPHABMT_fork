<!-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. -->
<!-- Beside every DARS page: this car, its setup (saved or not), the setups to load, save / reload / reset all. -->
<template>
  <div class="dars-side">
    <div class="dars-kicker">This car</div>
    <div class="dars-car">{{ st.model || "On foot / no car" }}</div>
    <div class="dars-setup">
      Setup: <b>{{ st.configName || "none yet" }}</b>
      <span v-if="st.dirty" class="dars-dirty">unsaved changes</span>
    </div>
    <div class="dars-btns">
      <BngButton accent="main" @click="act('save')">Save</BngButton>
      <BngButton accent="outlined" @click="act('reload')">Reload the car's setup</BngButton>
    </div>

    <!-- (you left a car with unsaved changes: its answer here) -->
    <div v-if="st.leftDirty" class="dars-left">
      You left the <b>{{ st.leftDirty }}</b> with unsaved changes. Save them?
      <div class="dars-btns">
        <BngButton accent="main" @click="act('leftAnswer:save')">Save</BngButton>
        <BngButton accent="destructive" @click="act('leftAnswer:discard')">Discard</BngButton>
      </div>
    </div>

    <div class="dars-kicker dars-mt">Setups</div>
    <div class="dars-list">
      <div v-for="c in configs" :key="c" class="dars-item" :class="{ on: c === sel }" @click="sel = c">{{ c }}</div>
      <div v-if="!configs.length" class="dars-empty">No saved setups yet.</div>
    </div>
    <!-- (this car's settings saved under a name - a setup of its own, this car then using it) -->
    <div class="dars-saveas">
      <input v-model="newName" class="dars-input" maxlength="40" placeholder="Save as a new setup..." @keydown.enter="saveAs" @keydown.stop @keyup.stop />
      <BngButton accent="outlined" :disabled="!newName.trim()" @click="saveAs">Save as</BngButton>
    </div>
    <div class="dars-btns">
      <BngButton accent="outlined" :disabled="!sel" @click="act('cfgLoad:' + sel)">Load</BngButton>
      <BngButton accent="destructive" :disabled="!sel" @click="del">{{ delArmed ? "Click again to delete" : "Delete" }}</BngButton>
    </div>

    <div class="dars-live dars-mt">
      <BngSwitch :model-value="live" @valueChanged="toggleLive" />
      <span>Keep the game running while DARS is open (see changes live)</span>
    </div>

    <div class="dars-btns dars-mt">
      <BngButton accent="attentionoutlined" @click="resetAll">{{ resetArmed ? "Click again: every setting back to default" : "Reset everything for this car" }}</BngButton>
    </div>
  </div>
</template>

<script setup>
import { ref, onMounted, onUnmounted } from "vue"
import { BngButton, BngSwitch } from "@/common/components/base"
import { getState, action, liveOn, setLive } from "./api.js"

defineProps({ section: { type: String, default: "" } })

const st = ref({})
const configs = ref([])
const sel = ref("")
const delArmed = ref(false)
const resetArmed = ref(false)
const live = ref(liveOn())
const newName = ref("")
function saveAs() {
  const n = newName.value.trim().replace(/[\\/:*?"<>|]/g, "")
  if (!n) return
  act("cfgSave:" + n)
  newName.value = ""
}
function toggleLive(v) { live.value = v; setLive(v) }
let timer = null, tick = 0

async function refresh(full) {
  const d = await getState(full)
  if (!d) return
  st.value = d.status || {}
  if (d.configs) configs.value = Array.isArray(d.configs) ? d.configs : []
}
function act(name) { action(name); setTimeout(() => refresh(true), 300) }
function arm(flag) { flag.value = true; setTimeout(() => (flag.value = false), 3000) }
function del() {
  if (!delArmed.value) return arm(delArmed)
  delArmed.value = false
  act("cfgDelete:" + sel.value)
  sel.value = ""
}
function resetAll() {
  if (!resetArmed.value) return arm(resetArmed)
  resetArmed.value = false
  act("resetAll")
}

onMounted(() => {
  refresh(true)
  timer = setInterval(() => { tick++; refresh(tick % 3 === 0) }, 1000)
})
onUnmounted(() => { if (timer) clearInterval(timer) })
</script>

<style lang="scss" scoped>
.dars-left { margin-top: 0.75rem; padding: 0.6rem 0.7rem; border-left: 3px solid #f07d1a; background: rgba(240, 125, 26, 0.1); font-size: 0.9rem; line-height: 1.35; }
.dars-saveas { display: flex; gap: 0.5rem; align-items: center; margin-top: 0.5rem; }
.dars-input { flex: 1 1 auto; min-width: 0; padding: 0.35rem 0.5rem; border-radius: 0.25rem; border: 1px solid rgba(255, 255, 255, 0.2);
  background: rgba(0, 0, 0, 0.35); color: #e9edf2; font: inherit; }
.dars-input:focus { outline: none; border-color: #f07d1a; }
.dars-side { padding: 1rem 1.25rem; color: #e9edf2; display: flex; flex-direction: column; gap: 0.5rem; }
.dars-kicker { font-size: 0.8rem; letter-spacing: 0.14em; color: #ffb066; font-weight: 600; text-transform: uppercase; }
.dars-mt { margin-top: 1rem; }
.dars-car { font-size: 1.3rem; font-weight: 600; }
.dars-setup { opacity: 0.85; }
.dars-dirty { margin-left: 0.5rem; color: #ffb066; font-size: 0.85rem; }
.dars-btns { display: flex; flex-wrap: wrap; gap: 0.5rem; }
.dars-list { max-height: 12rem; overflow-y: auto; border: 1px solid rgba(255, 255, 255, 0.08); border-radius: 0.4rem; }
.dars-item { padding: 0.45rem 0.75rem; cursor: pointer; }
.dars-item:hover { background: rgba(255, 255, 255, 0.05); }
.dars-item.on { background: rgba(240, 125, 26, 0.18); }
.dars-live { display: flex; align-items: center; gap: 0.75rem; }
.dars-empty { padding: 0.6rem 0.75rem; opacity: 0.6; }
</style>
