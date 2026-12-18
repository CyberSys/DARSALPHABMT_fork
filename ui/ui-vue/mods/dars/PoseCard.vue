<!-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. -->
<!-- The DARS tab's Pose studio page: what it is, and the button that opens it. -->
<template>
  <div class="dars-card">
    <div class="dars-head">
      <div class="dars-kicker">DARS</div>
      <div class="dars-title">Pose studio</div>
    </div>
    <div class="dars-body">
      <p>Pose your driver joint by joint, for this car. The game keeps running and the car is held where it is.</p>
      <ul>
        <li>Pick a joint from the list - or click an orange ball on him - and the camera flies to it.</li>
        <li>Move and turn it with the sliders, or drag its arrows and rings on screen.</li>
        <li>Turn and zoom the camera round the joint with the camera buttons. <b>Free camera</b> lets it go.</li>
        <li>Pick what he's doing (gas, clutch, shifter, handbrake...) to fit each one.</li>
        <li><b>Save for this car</b> keeps it. Going back to the game asks if anything's unsaved.</li>
      </ul>
      <div class="dars-foot">
        <BngButton accent="main" @click="open">Open the pose studio</BngButton>
      </div>
    </div>
  </div>
</template>

<script setup>
import { BngButton } from "@/common/components/base"
import { openPoseStudio } from "./api.js"
defineProps({ section: { type: String, default: "" } })
function open() { openPoseStudio() }
</script>

<style lang="scss" scoped>
.dars-card { color: #e9edf2; }
.dars-head { padding: 1rem 1.25rem 0.75rem; border-bottom: 1px solid rgba(255, 255, 255, 0.08); }
.dars-kicker { font-size: 0.8rem; letter-spacing: 0.14em; color: #ffb066; font-weight: 600; }
.dars-title { font-size: 1.4rem; font-weight: 600; margin-top: 0.25rem; }
.dars-body { padding: 1rem 1.25rem; line-height: 1.5; }
.dars-body ul { margin: 0.75rem 0 0 1.25rem; }
.dars-body li { margin: 0.3rem 0; }
.dars-foot { display: flex; justify-content: flex-end; padding-top: 1rem; }
</style>
