-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 1: settings: defaults, loading / saving, named configs
-- Loaded by lua/ge/extensions/driverArms.lua; all parts share one environment, so a name
-- defined at the top level of one part is visible in all the others.
-- the mod's own time per part (ms, summed; 10_drivers' Performance line shows it a frame)
PERF_PARTS = {}
PERF_MAX = {}
PERF_KB, PERF_KB_AT = {}, {}
PERF_FRAME, PERF_PREV = {}, {}          -- (this frame's / the last frame's time per part: for the hitch lines, 10_drivers)
-- (a part's start: its time - and how much Lua memory there was, for the garbage it makes)
function perfT()
  local t = os.clock()
  PERF_KB_AT[t] = collectgarbage('count')
  return t
end
function perfAdd(name, t0)
  local ms = (os.clock() - t0) * 1000
  PERF_PARTS[name] = (PERF_PARTS[name] or 0) + ms
  PERF_FRAME[name] = (PERF_FRAME[name] or 0) + ms
  if ms > (PERF_MAX[name] or 0) then PERF_MAX[name] = ms end
  local k = PERF_KB_AT[t0]
  if k then
    PERF_KB_AT[t0] = nil
    local d = collectgarbage('count') - k
    if d > 0 then PERF_KB[name] = (PERF_KB[name] or 0) + d end
    -- (memory went down inside it: the collector ran a step there - its biggest this frame kept, for the hitch line)
    if d < -256 and (not PERF_GC_PART or -d > PERF_GC_PART[2]) then PERF_GC_PART = { name, -d, ms } end
  end
end
local abs, min, max, sin, cos, rad, sqrt, pi, floor = math.abs, math.min, math.max, math.sin, math.cos, math.rad, math.sqrt, math.pi, math.floor
local atan2 = math.atan2 or math.atan
local pairs, ipairs, type, tostring, tonumber, pcall, setmetatable, next, select = pairs, ipairs, type, tostring, tonumber, pcall, setmetatable, next, select
local math, table, string = math, table, string

M = {}
logTag = 'driverArms'


DATA_DIR = '/driverArms_data/'
SETTINGS_DIR = 'settings/DARS/'                -- (a fresh start: the old settings/driverArms/ isn't read any more)

-------------------------------------------------------------------------------
-- configuration
-------------------------------------------------------------------------------
DEFAULTS = {
  enabled          = true,
  showInAllCameras = true,    -- your own driver is also seen from outside cameras (needed for the helmet)
  showWheelGuide   = false,   -- draws the rim circle the hands are aiming at
  followSeatAdjust = true,    -- shoulders follow the driver-camera seat adjustment

  -- steering wheel, relative to the driver camera node (metres / degrees)
  wheelFwd    = 0.45,
  wheelDown   = 0.24,
  wheelSide   = 0.00,         -- + = towards car's left
  wheelRadius = 0.185,
  wheelTilt   = 22,           -- 0 = vertical wheel face, 60+ = bus/truck
  autoWheel      = true,      -- read the real steering wheel prop's position/axis every frame
  autoWheelAngle = true,
  gripLock      = true,        -- the hands locked to the rim (turn with it), with quick re-grips (02_math gripLock)      -- follow the rendered wheel's actual rotation
  exactSteer    = true,        -- the steering animation bone for bone (26_cardrv: driverArms_data/steering_exact.json - the arm,
                               -- hand and finger bones exactly as the animation's, his arms its proportions while driving)
  paddleFwd     = 0,           -- the paddle flick's hand closer (+) / further (-) along the column (m): this car's paddles
  paddleForce   = false,       -- shift with the paddles on this car (the flick on every gear change), whatever its shifter
  yokeAuto      = true,        -- a square / formula wheel found from its shape: both hands kept on its grips, turning with it
  yokeOn        = false,       -- ... or set on for this car, whatever its shape
  handsUp       = 0,           -- both hands moved round the rim, up toward twelve o'clock (+) / down (-), deg
  exactWristRoll = 0,          -- (exact steering) the wrists rolled out round the rim (deg), the hands still gripping it
  rimOffset      = 0.039,       -- move the rim plane along the wheel axis (+ = toward driver)
  invertSteer = false,
  steerScale  = 1.0,          -- if the 3D wheel turns more/less than electrics.steering

  -- AC animation mode
  useACAnim     = true,
  acAnim        = 'steering',
  acMatchRadius = true,       -- slide hands onto this car's rim radius
  seatFwd       = 0.0,        -- the app's Seat forward / back: the whole body (adds to acBodyFwd - uiSet)
  seatLean      = 0.0,        -- the app's Lean toward the wheel: chest forward, hips kept (acBodyFwd +, hipFwd -)
  acBodyFwd     = 0.0,        -- move the AC driver's shoulders (+ = towards the wheel)
  acBodyUp      = 0.0,
  acBodySide    = 0.0,        -- + = towards car's left
  acMirror      = 'auto',     -- 'auto' (mirror in right-hand-drive cars), 'on', 'off'
  acShift       = true,       -- play the AC shift animation on gear changes
  autoShifter   = true,       -- put the shifting hand on this car's real shift knob
  shiftGrabFrame = 40,        -- AC shift animation frame where the hand reaches the lever
  shifterFwd    = 0.0,        -- move where the shifting hand goes
  shifterUp     = 0.0,
  shifterSide   = 0.0,
  drawFingers   = true,
  useMeshes     = true,       -- use the old AC driver meshes (if the bake has them)
  meshHideUpper = false,      -- hide the upper-arm/shoulder pieces
  meshMode      = 'prop',     -- 'prop' = attached to the car like the steering wheel (no lag/ghosting), 'static' = scene objects
  autoReloadNew = true,
  -- drivers in AI / traffic / other cars (parked cars stay empty)
  aiDrivers     = true,
  aiMax         = 6,          -- at most this many other cars get a driver (nearest first) - each its own skinned model
  aiRange       = 100,        -- ... within this distance of the camera (m)
  aiHelmet      = true,       -- AI / traffic drivers wear the helmet (off: their own head)
  aiShirt       = 'random',   -- their clothes' colours: 'random' (each driver his own) or a colour (driverArms_data/walker/colors.json)
  aiShorts      = 'random',
  aiShoes       = 'random',
  aiReactions   = true,       -- AI / traffic drivers react when another car hits theirs (look, turn, gesture)
  aiReactHorn   = true,       -- ... and their car's horn really sounds when they honk
  aiReactMin    = 0.5,        -- ... from a jolt this sharp (g; lower = more sensitive)
  aggro         = true,       -- AI / traffic drivers get angry: tailgate, cut you off, road rage
  aggroEase     = 1.0,        -- ... how easily (x)
  aggroLen      = 30,         -- ... calming down from the top takes this long (s, once left alone)
  aggroRage     = true,       -- ... the last stage (chasing and pushing, never full-speed rams)
  aggroMax      = 3,          -- ... at most this many angry drivers at once
  aggroAI       = true,       -- ... AI drivers close to each other wind each other up too
  aiKeepDriving = true,       -- traffic doesn't pull over / wait for insurance after a small knock
  aiBudget      = 4,
  walkerReplace = true,       -- walking mode: the driver walks instead of the snowman
  walkerClips = true,         -- walking mode: motion-capture clips (idle / walk / jog / run / jump); off = built-in steps
  walkFirm = true,            -- walking mode: the walker's body held firm on its ball (off: its soft spring, as shipped)
  walkDrive = true,          -- walking mode: Unreal-style movement - the mod drives the walker (speeds, acceleration, turning by friction, braking); walk / jog / run: jog by default, sprint key held: run, walk toggle
  walkSkid = true,           -- walking mode (with walkDrive): his ball no longer rolls - held locked, its grip low, the body slid along at the drive's speed (off: the rolling ball)
  diveLiePhys = true,        -- the camera dive, lying / sliding: carried out by the walker's script every physics step (ball grip low, spin held); off: set once a frame from the game side, as before
  ragLocalGround = true,     -- the physics ragdoll: each part of his body on the ground under it (and walls it moves into), not one flat plane under all of him (off: the plane, as before)
  walkMuJoCo = true,          -- walking mode: the ragdoll's body a physics body with muscles and reactions (20_physrag; the key's name is historical)
  walkSounds = true,         -- the mod's own sounds on foot (footsteps, landings, sliding, wind, voice) - off: silent
  walkAsDriver = true,       -- walking mode: always the driver character (the walker spawned with Visual Meshes = Driver), not the beamling
  walkRagdoll = true,         -- walking mode: knocked over, he goes limp - a physics ragdoll (off: the knock-down animations)
  carAnim = true,             -- getting in / out: walk to the door, open it, climb in / out (19_car - kept in its own file, every car)
  walkFpFovOn = false,        -- walking in first person: your own field of view (walkFpFov) - off: the game's
  walkFpFov = 80,             -- (deg)
  walkCamFx = true,           -- walking mode: the screen's edges darkened a moment on a hard impact (faintly red on the hardest)
  ragMuscle = 0.45,           -- the physics body's muscle strength (1 = as built)
  ragTumble = 1.0,            -- a long fall: how much he tumbles (0 hardly at all, 1 realistic-ish, 2.5 stunt)
  ragLaunch = 1.0,            -- ... a car's hit throws him upward this much (0 off, 1 as built)
  ragLaunchFrom = 18,         -- ... from this car speed up (mph)
  ragHurt = true,             -- ... after a hard hit / landing: hurt on the ground a while (rolling, holding it, trying to push up)
  ragCarPush = true,          -- ... a slow car creeping into him: hands on it, pushed back step by step
  ragLimp = true,             -- ... up again after a hard hit: he limps for a while
  -- DARS's own extra seats (passenger places beyond the game's seats; and the walker carrying someone on his back):
  -- per car config. seatCustom false = automatic places (old cars without seats: 3 behind / across the driver;
  -- the walker: 1 on his back; cars with game seats: none); seatCustom true = seatList: each {x, y, z} is the
  -- eye's place in the vehicle's own frame (metres: x left, y back, z up from the vehicle's reference node)
  seatCustom = false,
  seatList = {},
  health = true,              -- health: bullets, car hits and hard landings hurt; at none he's down till a reset (35_health)
  healthBars = true,          -- ... the health bars (yours at the bottom, anyone else's on foot over his head)
  ragBrace = true,            -- ... walking into a car: hands out on to it

  -- cabin controls: reach for the control under the mouse/crosshair and press it on click
  reachTriggers = true,
  reachBound    = true,       -- also reach when the control's action is used from a key / controller binding
  boundHold     = 0.35,       -- after a bound-button press, stay at the control this long (s)
  reachDelay    = 0.1,       -- hover this long before the hand moves (ignores quick mouse sweeps)
  reachSpeed    = 1.0,        -- how fast the hand gets to the control and back (1 = 0.25 s)
  leanSpeed     = 0.25,        -- how fast the body leans toward a far control and back (1 = 0.25 s)
  reachHold     = 0.5,        -- stay at the control this long after the mouse leaves it
  reachSwitch   = 0.2,        -- hover a different control this long before the hand moves over to it
  reachGap      = 0.012,      -- fingertip distance in front of the control while hovering (m)
  pressDepth    = 0.025,      -- how far the finger pushes in on a click (m)
  pressTime     = 0.25,       -- click press duration (s)
  reachSplit    = 0.0,        -- controls left of this (m, from the wheel centre) use the left hand
  reachRoll     = 0,          -- twist the pointing hand (deg)
  reachShort    = 0.65,       -- short reach zone: controls up to this far from the shoulder (m) - arm, plus only
                              --   the little lean it takes
  reachLong     = 1.25,       -- long reach zone: from short out to this far the driver leans in properly (and
                              --   slides forward in the seat if needed); further controls are skipped (m)
  -- body motion from the car's g-forces
  gForceBody    = true,
  -- crashes: thrown about by the impact, then limp until you use a control
  crashEnabled  = true,
  crashThreshold = 8,         -- impact strength that counts as a crash (g, averaged over 0.1 s)
  crashThrowTime = 0.6,       -- thrown about this long after each impact, then he goes limp (s)
  crashBody     = 1.5,        -- how hard the body is thrown (x the normal g-force sway)
  crashFwd      = 12,         -- seatbelt: the most the body bends forward in a crash (deg); back: 3 deg
  crashSideMax  = 30,         -- ... and sideways (deg)
  crashLoose    = 0.7,        -- how freely the arms fly (1 = very loose)
  crashFeet     = true,       -- feet come off the pedals
  crashRoll     = true,       -- a car starting to roll over counts as a crash too
  crashRollAngle = 50,        -- ... once it has tipped this far while rolling (deg)
  crashCollide  = true,       -- arms collide with the cabin shell, the steering wheel and his own body
  camCrash      = 30,         -- driver camera follows the crash motion (%)
  gSide         = 9,          -- sideways lean per g in corners (deg/g)
  gFwd          = 7,          -- forward/back lean per g braking/accelerating (deg/g)
  gUp           = 0.03,       -- body drop per g over bumps (m/g)
  gMax          = 20,         -- max lean from g-forces (deg)
  -- the app's strengths (%): 100 as above, 0 none, 200 twice - subtle to exaggerated
  gSidePct = 100, gFwdPct = 100, gBouncePct = 100, gAirPct = 100,
  seatBelt = true,            -- belted: floats a few cm over jumps, the belt stops him in a crash; off: much further
  gFreq         = 2.2,        -- how quickly the body responds (Hz)
  gDamping      = 0.55,       -- 1 = no overshoot, lower = more sway
  -- View (driver camera)
  camGAmount    = 1.0,        -- how much the driver camera follows the g-force body motion (1: every movement of his)
  camFollowLean = true,       -- driver camera moves with the torso while leaning for a control
  camLeanAmount = 1.0,        -- overall: how much of the head movement the camera follows
  camLeanFwd    = 1.0,        -- ... of the forward/back part
  camLeanUp     = 1.0,        -- ... of the up/down part
  camLeanSide   = 1.0,        -- ... of the left/right part
  camSmooth     = 0.15,       -- smoothing of the camera movement (s, 0 = none)
  camOffsetFwd  = -0.25,       -- fixed driver camera offset: forward (+) / back (-) (m)
  camOffsetUp   = 0.0,        -- up (+) / down (-) (m)
  camOffsetSide = 0.0,        -- left (+) / right (-) (m)
  camEyeFwd     = 0.0,        -- the driver camera at his eyes (CAM_AT_EYES): moved forward (+) / back (-) from them (m)
  camEyeUp      = 0.0,        -- ... up (+) / down (-) (m)
  camEyeSide    = 0.0,        -- ... left (+) / right (-) (m)
  camFovOn      = true,       -- the driver camera's own field of view (camFov) - off: the game's
  camFov        = 75,         -- (deg)
  keyTurn       = 40,         -- ignition key: how far the hand twists (deg)
  -- gestures (app buttons / key bindings)
  gestureHand   = 'auto',     -- 'auto' (the window-side hand: left, right in right-hand drive), 'left', 'right'
  gestureHold   = 1.5,        -- how long a gesture is held (s)
  pullDist      = 0.045,      -- door handles / push-pull knobs / hood release: pull distance (m)
  visorDist     = 0.07,       -- sun visors: how far the hand moves down/up (m)
  stalkDist     = 0.03,       -- turn signal stalk: push down/up (m)
  reachFwd = 0, reachUp = 0, reachSide = 0,       -- fingertip fine offset (m)

  -- handbrake: the console-side hand leaves the wheel, grabs the lever and follows it
  handbrakeAnim = true,
  hbThreshold   = 0.01,       -- input needed before the hand goes for the lever
  hbReachTime   = 0.13,       -- seconds to reach the lever / get back to the wheel (quick: a fast pull is ~0.1 s)
  hbLockSpeed   = 1.0,        -- below this speed (m/s) a fully-up handbrake counts as locked (the game only locks it when stopped)
  hbReleaseDelay = 0.25,      -- keep holding this long after you let go of the handbrake
  hbLetGoAfter  = 3.1,        -- handbrake left fully on (parked) this long: let go of the lever
  hbLeverType   = 'auto',     -- 'auto', 'pullup' (lies back, handle rises), 'drift' (stands up, top swings back), 'foot' (a parking-brake pedal)
  hbDriftRoll   = 38,         -- drift levers are grabbed from the side: extra wrist roll (deg)
  hbGripFwd = 0.0, hbGripUp = 0.0, hbGripSide = 0.0,   -- fine grip offset (m) - from the lever's handle (measured from its model)
  hbWristRoll = 38, hbWristPitch = -90, hbWristYaw = 10, -- turn the hand on the lever (deg): roll = twist around the
                              -- forearm (grab an upright lever from the side), pitch = bend up/down, yaw = left/right
  -- THE LEVER PULLED (posed in the pose studio: Handbrake lever, Pulled): where the hand grips then and how it's
  -- turned, the same as the ones above at rest. Set (hbPullSet): the hand goes from the rest pose to this one round
  -- the lever's pivot as it's pulled, however far it is; not set - the lever's swing worked out from the car's files
  hbPullSet = false,
  hbPullFwd = 0.202, hbPullUp = 0.004, hbPullSide = -0.044,
  hbPullWristRoll = 38, hbPullWristPitch = -90, hbPullWristYaw = 10,
  fingerRadius  = 0.0095,
  -- grip: each hand opened (-1, a flat palm) or closed (+1, a fist) from the grip the animation has, on
  -- what it holds - pose mode's mouse wheel on a hand
  gripWheelL = 0, gripWheelR = 0, gripShift = 0, gripHb = 0,
  -- POSE MODE's joints (28_posedit; also sliders, Driver tab, Advanced). The hands: moved / turned off their
  -- grip on the wheel (m, car's left / forward / up; deg) - the arm bends to them
  handFwdL = 0, handSideL = 0, handUpL = 0, handPitchL = 0, handYawL = 0, handRollL = 0,
  handFwdR = 0, handSideR = 0, handUpR = 0, handPitchR = 0, handYawR = 0, handRollR = 0,
  -- the shoulders moved (m), the elbows swung round the arm (deg)
  shFwdL = 0, shSideL = 0, shUpL = 0, shFwdR = 0, shSideR = 0, shUpR = 0, elbowSwingL = 0, elbowSwingR = 0,
  -- the back: the chest leant / turned (deg) on the upper back's bend (drvHunch), the lower back bent / leant /
  -- turned (deg); the upper body moved without the hips (m - chestSide / chestUp as seatLean forward)
  chestLean = 0, chestTwist = 0, drvLowBend = 0, drvLowLean = 0, drvLowTwist = 0, chestSide = 0, chestUp = 0,
  -- the head: turned left / right, tilted (deg) on top of nodding down (drvHeadDown)
  headYaw = 0, headRoll = 0,

  -- legs & torso (AC rig, two-bone IK onto this car's pedals)
  showLegs      = true,
  showTorso     = true,
  hipFwd        = 0.0,        -- move the hips/legs (+ = toward the pedals)
  hipUp         = 0.0,
  hipSide       = 0.0,
  pedalPadDist  = 0.16,       -- distance from a pedal's hinge to the middle of its pad
  pedalHinge    = 'auto',     -- 'auto', 'hanging' (hinge above the pad), 'floor' (hinge below)
  soleGap       = 0.012,      -- gap between sole and pedal face
  heelToe       = true,       -- brake with the ball, blip the throttle with the side of the foot
  heelToeYaw    = 33,         -- degrees the right foot rotates (pivots on the ball, heel swings toward the throttle) while heel-toeing
  brakeFootUp   = 0.0,        -- right foot on the brake (normal braking): up (+) / down (-) the pedal (m)
  brakeFootSide = 0.0,        -- ... toward the throttle (+) / away (-) (m)
  brakeFootFwd  = 0.0,        -- ... forward (+) / back (-) (m)
  brakeFootYaw  = 0.0,        -- ... rotate (+ heel toward the throttle) (deg)
  heelToeLevel  = true,       -- keep the heel-toe foot no lower than the normal throttle foot
  heelToeUp     = 0.0,        -- move the heel-toe foot up (+) / down (-) along the brake pedal (m)
  heelToeSide   = 0.0,        -- move the heel-toe foot toward the throttle (+) / away (-) (m)
  footSwitchTime = 0.16,      -- seconds to move the right foot between pedals
  leftFoot      = 'auto',     -- 'auto' (from this config's gearbox: manual -> clutch, anything else -> footrest),
                              -- or forced: 'clutch', 'footrest', 'brake' (left-foot braking)
  footrestFwd   = 0.0,        -- footrest position, relative to (left of) the brake pedal
  footrestUp    = -0.03,
  footrestSide  = 0.20,
  footrestAngle = 55,         -- footrest plate angle from vertical (deg)
  torsoRecline  = 0,          -- lean the whole torso back (+) / forward (-) around the hips (deg)
  drvHunch      = 24,         -- the driver (walking character): upper back rounded forward (deg)
  drvSlump      = 10,         -- ... slumped back on his pelvis (deg)
  drvNeck       = -12,        -- ... neck forward (+) / back up (-) against the rounded back (deg)
  drvHeadDown   = 8,          -- ... head / helmet pitched down (deg)
  torsoLean     = 0,          -- tilt the torso toward the car's left (+) / right (-) around the hips (deg)
  torsoTwist    = 0,          -- turn the shoulders toward the car's left (+) / right (-) around the hips (deg)
  -- torso position = acBodyFwd / acBodyUp / acBodySide (moves chest, shoulders and hips as one;
  -- hands stay on the wheel and feet on the pedals, elbows and knees re-bend to fit)

  -- helmet (only drawn when "Show in all cameras" is on, never in the driver camera itself)
  showHelmet      = true,
  helmetFollowLook = true,    -- turn the helmet with the driver camera's look-ahead (where the car is going / counter-steer)
  helmetLookGain  = 1.0,      -- how much of the look-ahead angle the helmet follows
  helmetLookSmooth = 0.15,    -- extra smoothing of the helmet turn (s)
  helmetPitch     = 19.5,        -- chin down (+) / up (-) (deg)
  helmetFwd = 0.002, helmetUp = 0, helmetSide = 0,
  helmetSkinFwd = 0,          -- the skinned driver's helmet (its own bone): forward (+) / back (m) - pose mode's helmet joint
  helmetSkinUp = 0,           -- ... up (+) / down (m)
  helmetSkinPitch = 0,        -- ... chin down (+) / up (-) (deg)
  kneeOutL = 0, kneeOutR = 0, -- swing each knee outward (+) / inward (-) around the hip-ankle line (deg)
  kneeBendL = 0, kneeBendR = 0, -- bend each knee more (+) / straighten (-) (deg); the hip slides along the leg, the foot stays
  footFlatOnPedal = false,    -- false = natural ankle (AC's relaxed seated ankle angle, ball on the pedal)
  -- handlebars (36_handlebar: a car steered by a bar, its throttle and brake on the grips - the 6-wheeled ATV)
  barRide = true,             -- ride the bar: hands on the grips, feet on the floor (off: as a car)
  -- (each hand on its grip - pose mode's wrist joint: moved along the bar's own left / forward / up, turned round
  -- the bar (deg), the fist opened (-) / closed (+). The feet: pose mode's own foot keys, footFwd / footSlideSide ...)
  barHandSideL = 0, barHandFwdL = 0, barHandUpL = 0, barWristL = 0, barGripL = 0,
  barHandSideR = 0, barHandFwdR = 0, barHandUpR = 0, barWristR = 0, barGripR = 0,
  barWristYawL = 0, barWristYawR = 0, -- each hand turned in (+) / out round the up through its grip (deg)
  rangeFwd = 0, rangeSide = 0, rangeUp = 0, -- the right hand on the range lever in high: forward (+), left (+), up (+) (m)
  rangeLoFwd = 0, rangeLoSide = 0, rangeLoUp = 0, -- ... in low (the hand goes from one to the other as the lever moves)
  barTwist = 30,              -- the throttle hand's roll back round its grip at full throttle (deg)
  darsOccupant = true,        -- the driver's seat given the mod's own occupant (no game body to hide) - 39_occupant
  handPoses = '',             -- each finger posed for each thing each hand does (pose mode's hand joint - 37_fingers)
  ankleAngleL = 0, ankleAngleR = 0, -- extra ankle angle on top of the natural pose (deg, + = toes down)
  feetRearward = 0.127,       -- move where both feet aim back from the detected pedal point (m, 5 in)
  feetUp       = -0.10,       -- move both feet (and legs) straight up (+) / down (-) (m)
  footFwdL = 0, footFwdR = 0, -- per-foot forward (+) / back (-) (m)
  -- per-foot pivots around the ball of the foot (deg) and slide along the pedal (m)
  footPitchL = 0, footYawL = 0, footRollL = 0, footSlideUpL = 0, footSlideSideL = 0,
  footPitchR = 0, footYawR = 0, footRollR = 0, footSlideUpR = 0, footSlideSideR = 0,

  -- Procedural mode body
  shoulderWidth = 0.40,
  shoulderBack  = 0.05,       -- + = behind the eye point
  shoulderDown  = 0.22,
  upperArm      = 0.30,
  forearm       = 0.28,
  elbowOut      = 0.8,
  gripAngle     = 80,         -- 90 = "9 and 3", 60 = "10 and 2"
  handOverHand  = true,
  reachWindow   = 100,
  regrabTime    = 0.22,

  -- looks
  upperRadius   = 0.055,
  forearmRadius = 0.045,
  handRadius    = 0.036,
  sleeveColor   = {0.13, 0.14, 0.17, 1},
  handColor     = {0.06, 0.06, 0.06, 1},
}

-- EACH FOOT ACTION ITS OWN FIT (pose mode, its action picked): on top of the foot's own position, its move
-- (m: forward, left, up the pedal) and turn (deg: toes up / in / roll) while it's on that pedal - the right foot
-- on the gas, the brake, heel-toeing; the left foot on the clutch, the footrest, braking, the parking brake pedal
FOOT_STATES = { 'throttle', 'brake', 'heeltoe', 'clutch', 'footrest', 'lbrake', 'pbrake' }
FOOT_DOFS = { 'fwd', 'side', 'up', 'pitch', 'yaw', 'roll' }
for _, st in ipairs(FOOT_STATES) do for _, d in ipairs(FOOT_DOFS) do DEFAULTS['fs_' .. st .. '_' .. d] = 0 end end

-- deep copy of a settings value (tables: colours, the seat list)
function cfgDeep(v)
  if type(v) ~= 'table' then return v end
  local o = {}
  for k, x in pairs(v) do o[k] = cfgDeep(x) end
  return o
end
function cfgSame(a, b)
  if a == b then return true end
  if type(a) ~= type(b) then return false end
  if type(a) == 'number' then return abs(a - b) <= 1e-6 end
  if type(a) ~= 'table' then return false end
  for k, v in pairs(a) do if not cfgSame(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end
function copyDefaults()
  local c = {}
  for k, v in pairs(DEFAULTS) do c[k] = cfgDeep(v) end
  return c
end
cfg = copyDefaults()

function mergeInto(dst, src)
  if type(src) ~= 'table' then return end
  for k, v in pairs(src) do
    if DEFAULTS[k] ~= nil then
      if k == 'seatList' and type(v) == 'table' then dst[k] = cfgDeep(v)
      elseif type(v) == type(DEFAULTS[k]) then dst[k] = cfgDeep(v) end
    end
  end
  dst.useACAnim = true                    -- (the old tube arms are gone: always the steering animation)
end

-- old saved settings: carry renamed values over, then drop keys this version doesn't use
function migrate(src)
  if type(src) ~= 'table' then return src, false end
  local changed = false
  if src.reachSpeed == nil and type(src.reachTime) == 'number' and src.reachTime > 0 then
    src.reachSpeed = math.min(4, math.max(0.25, 0.25 / src.reachTime)); changed = true
  end
  for k in pairs(src) do
    if DEFAULTS[k] == nil then src[k] = nil; changed = true end
  end
  return src, changed
end

function readSettings(path)
  local src = jsonReadFile(path)
  if type(src) ~= 'table' then return nil end
  local clean, changed = migrate(src)
  if changed and jsonWriteFile then pcall(jsonWriteFile, path, clean, true) end   -- tidy the file once
  return clean
end

-- named configs (settings/DARS/configs/<name>.json). Every car model uses one of them:
-- settings/DARS/configs.json remembers which config each model uses (and the names, in
-- case the folder can't be listed).
CONFIG_DIR = SETTINGS_DIR .. 'configs/'
CONFIG_INDEX = SETTINGS_DIR .. 'configs.json'
function cleanName(name)
  name = tostring(name or ''):gsub('[^%w %-_]', ''):gsub('^%s+', ''):gsub('%s+$', '')
  return name:sub(1, 40)
end
function readIndex()
  local ix = jsonReadFile(CONFIG_INDEX)
  if type(ix) ~= 'table' then ix = {} end
  if type(ix.cars) ~= 'table' then ix.cars = {} end
  if type(ix.names) ~= 'table' then ix.names = {} end
  if type(ix.converted) ~= 'table' then ix.converted = {} end
  return ix
end
function writeIndex(ix)
  if jsonWriteFile then pcall(jsonWriteFile, CONFIG_INDEX, ix, true) end
end
function configExists(name)
  return name and name ~= '' and type(jsonReadFile(CONFIG_DIR .. name .. '.json')) == 'table'
end
function listConfigs()
  local out, seen = {}, {}
  local function add(n) if n and n ~= '' and not seen[n] then seen[n] = true; out[#out + 1] = n end end
  if FS and FS.findFiles then
    local okF, files = pcall(function() return FS:findFiles('/' .. CONFIG_DIR, '*.json', 0, false, false) end)
    if okF and type(files) == 'table' then
      for _, f in ipairs(files) do add(tostring(f):match('([^/]+)%.json$')) end
    end
  end
  for _, n in ipairs(readIndex().names) do if configExists(n) then add(n) end end
  table.sort(out, function(a, b) return a:lower() < b:lower() end)
  return out
end
-- remember that this car model uses config <name> (nil = none)
function linkConfig(model, name)
  if not model then return end
  local ix = readIndex()
  ix.cars[model] = name
  if name then
    local have = false
    for _, n in ipairs(ix.names) do if n == name then have = true end end
    if not have then ix.names[#ix.names + 1] = name end
  end
  writeIndex(ix)
end

-- this car model's settings: the config it uses. Returns settings, found, config name.
-- (An older per-car save, settings/DARS/<model>.json, becomes a config named after the
-- car the first time.) Nothing saved: built-in settings, "needs setup".
-- THE BUILT-IN PRESETS (driverArms_data/carPresets.json): per car model, the settings made for it (only what
-- differs from the defaults - the rest follows them). A car without a config of the player's own uses its
-- preset; "Reset" there goes back to the preset
CAR_PRESETS_FILE = DATA_DIR .. 'carPresets.json'
local presetsD = nil
function carPreset(model)
  if presetsD == nil then
    local okR, d = pcall(jsonReadFile, CAR_PRESETS_FILE)
    presetsD = (okR and type(d) == 'table') and d or false
  end
  local p = presetsD and model and presetsD[model]
  return type(p) == 'table' and type(p.values) == 'table' and p or nil
end
-- the defaults for this car: the built-in ones, with its preset over them
function defaultsFor(model)
  local c = copyDefaults()
  local p = carPreset(model)
  if p then mergeInto(c, p.values) end
  return c
end
function loadConfigFor(model)
  local c = copyDefaults()
  if not model then return c, false, nil end
  local preset = carPreset(model)
  if preset then mergeInto(c, preset.values) end
  local ix = readIndex()
  local name = ix.cars[model]
  local src = name and readSettings(CONFIG_DIR .. name .. '.json')
  if not src and not ix.converted[model] then
    local old = readSettings(SETTINGS_DIR .. model .. '.json')
    if old then
      name = cleanName(model)
      if name ~= '' and jsonWriteFile then
        if FS and FS.directoryCreate then pcall(function() FS:directoryCreate('/' .. CONFIG_DIR, true) end) end
        pcall(jsonWriteFile, CONFIG_DIR .. name .. '.json', old, true)
        linkConfig(model, name)
        local ix2 = readIndex(); ix2.converted[model] = true; writeIndex(ix2)   -- only once
      end
      src = old
    end
  end
  if src then mergeInto(c, src); return c, true, name end
  if preset then return c, true, tostring(preset.label or (model .. ' (built-in)')) end
  return c, false, nil
end

DIVE_RAG_T = 2.5                         -- a dive still in the air after this long (s): the ragdoll takes over
DIVE_LOOK_UP = 20                        -- sprinting with the camera this far up (deg): the dive and roll over anything hip high / off an edge (false: off)
DIVE_LOOK_SPEED = 3.0                    -- ... going at least this fast (m/s)

-- the AI / traffic drivers' settings (the AI Drivers tab) are the same whatever you're in - the car
-- or on foot (the walker is a vehicle of its own, with its own config: set in the car, they did
-- nothing on foot). Kept in settings/DARS/ai.json, put over the player's config each frame
AI_GLOBAL_KEYS = { 'aiDrivers', 'aiMax', 'aiRange', 'aiReactions', 'aiReactHorn', 'aiReactMin', 'aggro', 'aggroEase',
  'aggroLen', 'aggroRage', 'aggroMax', 'aggroAI', 'aiBudget', 'aiKeepDriving', 'aiHelmet', 'aiShirt', 'aiShorts', 'aiShoes' }
AI_GLOBAL_SET = {}
for _, k in ipairs(AI_GLOBAL_KEYS) do AI_GLOBAL_SET[k] = true end
AI_GLOBAL_FILE = SETTINGS_DIR .. 'ai.json'
AI_GLOBAL = nil
function aiGlobalLoad()
  if AI_GLOBAL then return AI_GLOBAL end
  AI_GLOBAL = {}
  local okR, d = pcall(function() return jsonReadFile and jsonReadFile(AI_GLOBAL_FILE) end)
  if okR and type(d) == 'table' then
    for _, k in ipairs(AI_GLOBAL_KEYS) do if d[k] ~= nil and type(d[k]) == type(DEFAULTS[k]) then AI_GLOBAL[k] = d[k] end end
  end
  return AI_GLOBAL
end
-- (an AI tab setting as it is now: the player's config has them each frame; before that, as kept)
function aiOpt(k)
  local pc = playerCtx and playerCtx.cfg
  if pc and pc[k] ~= nil then return pc[k] end
  local G = aiGlobalLoad()
  if G[k] ~= nil then return G[k] end
  return DEFAULTS[k]
end
function aiGlobalSet(k, v)
  aiGlobalLoad()[k] = v
  if jsonWriteFile then pcall(jsonWriteFile, AI_GLOBAL_FILE, AI_GLOBAL, true) end
end
-- (the player's config gets them: everything reading the AI settings reads the player's)
function aiGlobalApply(c)
  local G = aiGlobalLoad()
  if not (c and next(G)) then return end
  for k, v in pairs(G) do c[k] = v end
end
