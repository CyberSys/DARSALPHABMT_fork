// DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved.
// What each DARS page shows: groups of a switch, check boxes and sliders, each bound to one of the mod's settings
// (the same keys the old HUD app used). Values are sent as they are; the units only change how they read.

const S = (k, t, min, max, step, def) => ({ k, t, min, max, step, def })

export const SECTIONS = [
  { id: "car", label: "In the car", icon: "steeringWheelCommon" },
  { id: "driving", label: "Driving", icon: "car" },
  { id: "camera", label: "Camera", icon: "camera" },
  { id: "onfoot", label: "On foot", icon: "person" },
  { id: "seats", label: "Seats", icon: "seatArrowInLeft" },
  { id: "ai", label: "Other drivers", icon: "peopleOutline" },
]

// the clothes' colours (driverArms_data/walker/colors.json) - the AI drivers' choices
const COLOURS = [{ v: "random", t: "Random" }, { v: "red", t: "Red" }, { v: "blue", t: "Blue" }, { v: "green", t: "Green" },
  { v: "yellow", t: "Yellow" }, { v: "orange", t: "Orange" }, { v: "purple", t: "Purple" }, { v: "brown", t: "Brown" },
  { v: "navy", t: "Navy" }, { v: "white", t: "White" }, { v: "grey", t: "Grey" }, { v: "darkgrey", t: "Dark grey" }, { v: "black", t: "Black" }]

export const GROUPS = {
  car: [
    { t: "Steering wheel", tip: "acAnim",
      checks: [{ k: "exactSteer", t: "Exact steering animation" },
               { k: "yokeAuto", t: "Square / formula wheel: find it from its shape" },
               { k: "yokeOn", t: "Square / formula wheel (this car)" }],
      sliders: [
        S("wheelFitR", "Hands in and out", -0.04, 0.04, 0.001),
        S("wheelFitD", "Hands closer further", -0.06, 0.06, 0.001),
        S("exactWristRoll", "Wrist apart", -30, 45, 1),
        S("handsUp", "Hands up and down", -40, 40, 1),
      ] },
    { t: "This car",
      checks: [
        { k: "showInAllCameras", t: "Show him in outside cameras too" },
        { k: "showHelmet", t: "Wear the helmet" },
        { k: "invertSteer", t: "Hands turn the wheel the wrong way (flip it)" },
        { k: "darsOccupant", t: "DARS driver as the seat's occupant (the car reloads once)" },
      ] },
    // (the car's own seat: the game only places it as the car is built - Apply reloads the car with it moved)
    { t: "Car seat", tipKey: "carSeatMove", sliders: [S("carSeatMove", "Forward / back", -0.25, 0.25, 0.005)],
      buttons: [{ t: "Apply (reloads the car)", a: "carSeatApply", when: "seatPending" }] },
  ],
  driving: [
    { t: "Shifting", k: "acShift", tip: "arms", checks: [{ k: "autoShifter", t: "Use this car's own shift knob" }, { k: "paddleForce", t: "Paddle shifts (this car)" }] },
    { t: "Handbrake", k: "handbrakeAnim", tip: "handbrake" },
    { t: "Reach for the triggered functions", k: "reachTriggers", both: "reachBound", tip: "cabin",
      checks: [{ k: "showWheelGuide", t: "Show the guides (wheel, pedals, handbrake, controls)" }] },
    { t: "Feet", tip: "feetMode", checks: [{ k: "heelToe", t: "Heel-toe" }],
      choices: [{ t: "Left foot", k: "leftFoot", act: "leftFoot", tip: "feetMode",
        opts: [{ v: "auto", t: "Auto" }, { v: "clutch", t: "Clutch" }, { v: "footrest", t: "Footrest" }, { v: "brake", t: "Left-foot brake" }] }] },
    { t: "Body motion", k: "gForceBody", tip: "gforce",
      checks: [{ k: "seatBelt", t: "Seat belt on" }],
      sliders: [S("gSidePct", "Lean in corners", 0, 200, 5, 100), S("gFwdPct", "Lean braking / accelerating", 0, 200, 5, 100),
                S("gBouncePct", "Bounce over bumps", 0, 200, 5, 100), S("gAirPct", "Float over jumps", 0, 200, 5, 100)] },
    { t: "Crashes", k: "crashEnabled", tip: "crash",
      checks: [{ k: "crashFeet", t: "Feet come off the pedals" }, { k: "crashRoll", t: "Rollovers count as a crash" }],
      sliders: [S("crashThreshold", "Counts as a crash from", 3, 30, 0.5, 8)] },
    { t: "Look", k: "helmetFollowLook", tip: "look" },
  ],
  camera: [
    { t: "Camera position", tip: "camPos",
      sliders: [S("camEyeFwd", "Forward / back", -0.3, 0.3, 0.002, 0), S("camEyeUp", "Up / down", -0.3, 0.3, 0.002, 0),
                S("camEyeSide", "Left / right", -0.3, 0.3, 0.002, 0)] },
    { t: "Field of view", tipKey: "camFovOn",
      checks: [{ k: "camFovOn", t: "Own field of view in the driver camera" }],
      sliders: [{ ...S("camFov", "Field of view", 40, 120, 1, 75), when: c => !!c.camFovOn }] },
    { t: "Follow his lean", k: "camFollowLean", tip: "follow" },
    { t: "Body motion", tip: "camG", sliders: [S("camGAmount", "Camera follows his body", 0, 1.5, 0.05, 1)] },
    { t: "Crashes", tip: "camCrash", sliders: [S("camCrash", "Camera follows the crash", 0, 100, 1, 30)] },
  ],
  onfoot: [
    { t: "Walking",
      checks: [
        { k: "walkAsDriver", t: "Walk as the driver (not the beamling)" },
        { k: "walkDrive", t: "Smooth walking and sprinting" },
        { k: "walkSkid", t: "Walk without the rolling ball" },
        { k: "walkSounds", t: "Sounds" },
        { k: "walkCamFx", t: "Darken the screen edges on hard impacts" },
        { k: "carAnim", t: "Walk to the door and climb in (experimental)" },
      ] },
    // (the walking camera: kept by the game side, not a setting - read from the status, set by its own actions)
    { t: "Walking camera", tip: "walkCam",
      choices: [
        { t: "View", act: "walkCam", tip: "walkCam", cur: (c, st) => (st.walkCam && st.walkCam.third ? "third" : "first"),
          opts: [{ v: "first", t: "First person" }, { v: "third", t: "Third person" }] },
        { t: "Distance", act: "walkCamDist", when: (c, st) => !!(st.walkCam && st.walkCam.third), cur: (c, st) => st.walkCam && st.walkCam.dist,
          opts: [{ v: 1.8, t: "Close" }, { v: 2.6, t: "Normal" }, { v: 3.6, t: "Far" }] },
        { t: "Side", act: "walkCamSide", when: (c, st) => !!(st.walkCam && st.walkCam.third), cur: (c, st) => st.walkCam && st.walkCam.side,
          opts: [{ v: 0, t: "Centred" }, { v: 0.4, t: "Over the shoulder" }] },
      ],
      checks: [{ k: "walkFpFovOn", t: "Own field of view in first person", when: (c, st) => !(st.walkCam && st.walkCam.third) }],
      sliders: [{ ...S("walkFpFov", "First person field of view", 50, 110, 1, 80), when: (c, st) => !(st.walkCam && st.walkCam.third) && !!c.walkFpFovOn }] },
    { t: "Pistol", checks: [{ k: "walkCrosshair", t: "Crosshair while the pistol is out" }] },
    { t: "Health", k: "health", tipKey: "health",
      checks: [{ k: "healthBars", t: "Show the health bars" }] },
    { t: "Dive", checks: [{ k: "diveLiePhys", t: "Smooth dive slide" }] },
    { t: "Knocked over",
      checks: [
        { k: "walkRagdoll", t: "Physics ragdoll when knocked over" },
        { k: "ragLocalGround", t: "Ragdoll: each body part on its own ground" },
        { k: "walkMuJoCo", t: "Physics body with muscles and reactions" },
        { k: "ragHurt", t: "Hurt on the ground after a hard hit" },
        { k: "ragCarPush", t: "Pushed back by slow cars" },
        { k: "ragLimp", t: "Limp after a hard hit" },
      ],
      sliders: [S("ragLaunch", "Thrown upward by car hits", 0, 2, 0.05, 1)] },
  ],
  seats: [],
  ai: [
    { t: "Drivers in other cars", k: "aiDrivers", tipKey: "aiDrivers",
      checks: [{ k: "aiHelmet", t: "Helmets on" }],
      sliders: [S("aiMax", "How many cars", 1, 20, 1, 6), S("aiRange", "Within", 20, 400, 5, 100)],
      choices: [
        { t: "Shirt colour", k: "aiShirt", act: "set:aiShirt", tip: "aiColours", opts: COLOURS },
        { t: "Shorts colour", k: "aiShorts", act: "set:aiShorts", tip: "aiColours", opts: COLOURS },
        { t: "Shoes colour", k: "aiShoes", act: "set:aiShoes", tip: "aiColours", opts: COLOURS },
      ] },
    { t: "Reactions", k: "aiReactions", tipKey: "aiReactions",
      checks: [{ k: "aiReactHorn", t: "Their car's horn sounds" }, { k: "aiKeepDriving", t: "Keep driving after small knocks" }] },
    { t: "Road rage", k: "aggro", tipKey: "aggro",
      checks: [{ k: "aggroRage", t: "Road rage (chasing and pushing)" }, { k: "aggroAI", t: "AI drivers wind each other up" }],
      sliders: [S("aggroEase", "How easily they get angry", 0.2, 3, 0.1, 1)] },
  ],
}

// every key a page sets (its "Reset this page")
export function sectionKeys(id) {
  if (id === "seats") return ["seatCustom", "seatList"]
  const keys = []
  for (const g of GROUPS[id] || []) {
    if (g.k) keys.push(g.k)
    if (g.both) keys.push(g.both)
    for (const c of g.checks || []) keys.push(c.k)
    for (const s of g.sliders || []) keys.push(s.k)
    for (const c of g.choices || []) if (c.k) keys.push(c.k)
  }
  return [...new Set(keys)]
}

// values in plain units
const U = {}
const units = (u, keys) => keys.split(" ").forEach(k => (U[k] = u))
units("cm", "wheelFitR wheelFitD carSeatMove camOffsetFwd camOffsetUp camOffsetSide camEyeFwd camEyeUp camEyeSide")
units("°", "exactWristRoll handsUp walkFpFov camFov")
units("°/g", "gSide gFwd")
units("g", "crashThreshold")
units("×", "camGAmount ragLaunch aggroEase")
units("%", "camCrash gSidePct gFwdPct gBouncePct gAirPct")
units("m", "aiRange")

export function fmt(v, s) {
  const n = parseFloat(v)
  if (!isFinite(n)) return ""
  const u = U[s.k]
  const sg = s.min < 0 && n > 0 ? "+" : ""
  if (u === "cm") { const c = n * 100; return sg + (s.step * 100 < 1 ? c.toFixed(1) : c.toFixed(0)) + " cm" }
  if (u === "%") return n.toFixed(0) + "%"
  const d = s.step >= 0.5 ? 0 : s.step >= 0.05 ? 1 : 2
  if (u === "°" || u === "°/g") return sg + n.toFixed(s.step >= 1 ? 0 : 1) + u
  if (u === "×") return sg + n.toFixed(d) + "×"
  if (u) return sg + n.toFixed(d) + " " + u
  return sg + n.toFixed(s.step >= 1 ? 0 : 2)
}
