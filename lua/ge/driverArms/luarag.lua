-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-------------------------------------------------------------------------------
-- driverArms add-on: the Lua ragdoll - his behaviours (the MuJoCo server's, in Lua)
-- Takes the same messages the MuJoCo server does (start / step / end / ping) and answers the same way,
-- with his body simulated here (luarag_phys.lua) - no outside program. Everything he does is the server's:
-- muscles toward the game's target pose, the stagger he catches with steps, the flinch, the car hit's limp
-- and writhe, curling up and rolling, catching his fall / landing on his feet / twisting round from a
-- prediction of his whole body's flight, protecting his head, holding where he was hit.
-- Returns a constructor: LuaRag(model, Phys) -> handler with :handle(msg) -> reply
-------------------------------------------------------------------------------
local sqrt, abs, min, max, sin, cos, atan2, acos, pi, floor = math.sqrt, math.abs, math.min, math.max, math.sin, math.cos, math.atan2, math.acos, math.pi, math.floor

-- SETTINGS (as the server's - see its notes there)
local C = {
  SUB_H = 1 / 1000,             -- the physics' short step (s)
  MUSC_EVERY_T = 0.004,         -- the muscles worked out this often (s)
  MUSC_OMEGA = 11.0, MUSC_ZETA = 0.9,
  ARM_OMEGA_K = 1.0,            -- (the arms' muscles this much quicker / slower than the rest)
  MUSC_TMAX = { arm = 110.0, elbow = 80.0, leg = 180.0, knee = 150.0, neck = 30.0, ankle = 140.0, spine = 160.0, clav = 40.0 },
  GIVE_K = 0.35, GIVE_T = 0.35, GIVE_V = 1.0,
  TUCK_TTI = 0.5, TUCK_HEAD = { 0.0, -0.45, 0.89 },
  BRACE_TTI = 0.45, BRACE_V = 1.0, BRACE_STR = 3.5, BRACE_MIN_H = 0.45,
  BAL_STEP_T = 0.26, BAL_STEP_LIFT = 0.15, BAL_STEP_MAX = 0.85, BAL_DECEL = 2.2, BAL_DIP = 0.06, BAL_LEAN = 0.12, BAL_CP_K = 1.0,
  BAL_TRACK_KP = 900.0, BAL_TRACK_KD = 160.0, BAL_LIFT_F = 160.0, BAL_SWING_KP = 350.0, BAL_SINK_KP = 2500.0, BAL_SINK_KD = 150.0,
  BAL_GIVEUP_ERR = 0.40, BAL_STEP_AT = 0.08, BAL_GIVEUP_CP = 1.3, BAL_GIVEUP_TILT = 42.0, BAL_GIVEUP_HIPS = 0.55,
  BAL_GIVEUP_STEPS = 7, BAL_GIVEUP_T = 4.0, BAL_STAND_V = 0.25, BAL_STAND_T = 0.4,
  BAL_LEG_STR = 1.0, BAL_SWING_STR = 3.0, BAL_ARM_STR = 1.2, BAL_ANKLE_STR = 1.0, BAL_SWING_I = 0.025, BAL_STANCE_I = 0.12,
  BAL_ASSIST_UP = 0.0, BAL_LEG_SUPPORT = 1.0, BAL_LEG_KP = 1400.0, BAL_LEG_KD = 160.0, BAL_LEG_TMAX = 260.0,
  BAL_ASSIST_KP = 900.0, BAL_ASSIST_KD = 120.0, BAL_ASSIST_UPRIGHT = { 650.0, 70.0 }, BAL_ASSIST_DRAG = 45.0, BAL_ASSIST_CENTRE = 260.0,
  FLINCH_T = 0.7, FLINCH_LEAN = 14.0, FLINCH_DIP = 0.07,
  REACH_CLAV = 0.45, REACH_LEAN_PER_M = 1.6, REACH_LEAN_MAX = 0.6, REACH_STR_CHEST = 1.5,
  HIT_LIMP_T = 0.10, WRITHE_T = 0.25, WRITHE_HZ = 2.2, WRITHE_STR = 1.2, AIR_T = 0.10, ANTIC_T = 0.7,
  PRED_DT = 0.03, PRED_T = 1.4, PLAN_CHANGE_T = 0.15, PRED_NEAR = 0.14,
  TUCK_V = 4.0, TUCK_STR = 2.0, TUCK_CURL = 0.55, CATCH_STR = 3.5, CATCH_EXTEND = 0.96, LAND_STR = 2.5, TWIST_TQ = 140.0, TWIST_HELP = 90.0,
  PROTECT_SPIN = 3.0, PROTECT_V = 2.2, PROTECT_STR = 2.2,
  ROLL_V = 1.6, ROLL_R = 0.32, ROLL_K = 6.0, ROLL_TMAX = 150.0,
  WOUND_T = 2.5, WOUND_STR = 1.3, HEAD_GUARD = { 0.19, 0.13 }, WOUND_OUT = 0.19, RIDE_STR = 0.35,
  REST_RELAX_T = 1.0, REST_RELAX = 0.35,
  GEOM_PAD = { root = 0.025, lowerback = 0.01, upperback = 0.015, thorax = 0.015, lclavicle = 0.012, rclavicle = 0.012,
               head = 0.005, lhumerus = 0.008, rhumerus = 0.008 },   -- his shapes this much fatter (m) - toward the mesh (the drawn body's lift does the rest)
  LAND_CALM_T = 1.2,             -- after a hard landing: this long with no catching himself / covering up ...
  LAND_CALM_V = 3.0,             -- ... unless he's moving faster than this (m/s)
  HURT_LEG_K = 0.55,             -- hurt on the ground: his legs drawn up this much more gently (they kicked him about)
  AIR_FLIP_KEEP = 0.8,           -- in the air turning head over heels faster than this (rad/s): the flips keep that way
  SETTLE_CORE_K = 0.15,          -- settling before getting up: his back / neck this weak - the limbs come round, the torso isn't rolled over
  BEH_HOLD = 0.35,
  -- THE HIGH FALL (Euphoria's): a long way down - arms windmilling (turning against his spin), legs pedalling,
  -- looking down at where he'll land, back arched; the longer / faster, the more desperate. Near the ground
  -- the landing takes over (feet / catch / twist). A small helper keeps his feet roughly down (HF_HELP)
  HF_START = 0.08,               -- in the air and falling this long (s)
  HF_BRACE_T = 0.45,             -- ... until the landing is this near (s): then ready for it
  HF_DESP_T = 0.15,              -- ... fully desperate after this much longer (s)
  HF_HZ = { 1.8, 2.4 },          -- flailing: calm - desperate (swings a second - faster, the muscles can't follow: smaller swings)
  HF_ARM_STR = { 4.5, 7.0 }, HF_LEG_STR = { 2.4, 5.0 },
  HF_LEAD = 1.0,                 -- (rad)
  HF_ARM_OUT = 0.22,             -- the flailing arms this far out to his sides (0: straight ahead - was 0.45, too spread)
  HF_TUMBLE = { 0.8, 0.5, 3.2 }, HF_TUMBLE_ROLL = 0.35, HF_TUMBLE_H = { 2.5, 6.0 },   -- off an edge: pitching over at this + this x his speed, at most (rad/s); rolled up to (rad/s)
  HF_FLIP_T = { 1.2, 2.5 },      -- the arms' way round changes every this long (s): his body turns with them
  HF_ARCH = { 0.12, 0.3 },       -- the back arched (rad)
  HURT_MIN_JOLT = 60.0,          -- where it hurts: a part's speed changing at least this fast in a step counts (m/s2)
  HURT_FOOT_JOLT = 400.0,        -- ... feet and shins only this hard (a real landing on them)
  THROWN_V = 2.5,                -- thrown by a car: the run of poses goes on along the ground while he's this fast (m/s)
  AIR_SEQ = true,                -- a long fall: a run of poses (calm, a start, windmilling, the fall loops, grabbing at the air,
                                 -- spread out, legs running, covering up, looking down, limp) - else windmilling only
  AIR_CALM_T = 0.08,             -- the first moment off the edge: falling calmly (s)
  AIR_POSE_T = { 0.3, 0.65 },    -- each pose after that held this long (s)
  AIR_FLAIL_T = { 0.9, 1.6 },
  AIR_FLAIL_STR = 1.6,           -- ... the flail clips' pose held this much harder (the arms keep up with the fast clip)    -- ... the thrashing ones (the flail clips, the fall loops) this long (s)
  AIR_CORE_K = 0.45,             -- in the air: his back and neck this strong (floppier - his arms and legs swing his body round)
  AIR_FLIP_TQ = 45.0,            -- in the air: flipping head over heels (N m, x the air tumble setting) ...
  AIR_FLIP_MAX = 4.5,            -- ... up to this fast (rad/s)
  AIR_TWIST_ANG = 0.75,          -- ... twisting at the waist: his chest turned this far against his hips, one way then the other (rad)
  AIR_TWIST_HZ = 2.0,            -- ... this often (a second; with a slower swing over it)
  AIR_TWIST_TQ = 160.0,          -- ... his back's muscles doing it, at most (N m)
  AIR_ROLL_TQ = 45.0,            -- ... his whole body rolled about its length (N m) ...
  AIR_ROLL_MAX = 3.5,            -- ... up to this fast (rad/s) - the way round changing every so often
  AIR_SWAY_TQ = 25.0,            -- ... and rocked side to side (N m)
  AIR_YAW_DAMP = 3.0,            -- ... a flat spin about the upright damped (N m per rad/s - was 18: it stopped him turning)
  AIR_TURB = 22.0,               -- in the air: tumbling from the air rushing past (N m at 12 m/s and over, x the air tumble setting)
  HF_HELP = { 0.0, 0.0 },        -- feet kept down: N m / rad, N m s / rad (0: off - his body turns as his limbs throw it)
  -- HURT ON THE GROUND: after a hard hit / landing - rolling slowly, holding it, trying to push himself up
  -- IN WATER: held up by it (his weight x this, all of him under), slowed (per kg: N s/m, N m s/rad)
  WATER_BUOY = 1.06, WATER_DRAG = 2.5, WATER_ADRAG = 0.04,
  HURT_T = { 2.5, 7.0 },         -- how long (s): a light - the hardest hit
  HURT_CAR = { 4.0, 14.0 },      -- how hurt a car makes him: hit at this speed - none, this - fully (m/s)
  HURT_LAND = { 4.5, 11.0 },     -- ... a landing at this speed - none, this - fully (m/s)
  HURT_ROLL = 35.0,              -- rolling slowly side to side (N m, his own trunk)
  HURT_PUSH_STR = 3.0,
  -- TRIPPED: his feet caught, his body pitches on at his speed; the stumble's catch-steps (or his hands)
  TRIP_GHOST = 0.8,              -- the stumble carries on at this share of his speed
  TRIP_PITCH = 0.6, TRIP_FALL_V = 3.6, TRIP_STUMBLE_V = 1.3,              -- ... his body pitching over his caught feet: this share of his speed at the hips
  -- PUSHED BY A SLOW CAR: hands on it, carried back with it
  PUSH_STEP_BEHIND = 0.12, PUSH_REACH_STR = 1.8, PUSH_LEAN = 0.15,
  FIT_ITERS = 120, FIT_MIN_ITERS = 20, FIT_SETTLED = 0.0005,               -- putting him into the game's pose: this many passes
  FIT_REST_K = 0.01,             -- ... each pass his joints eased this share back toward rest (what the points leave free)
  CAR_NEW = false,               -- (as the server's: false - the earlier impacts)
  CAR_FRICTION = 0.3, CAR_SOFT_NEW = 0.01, CAR_SOFT = 0.006,   -- (softness against one part - MuJoCo's 0.02 / 0.03 is against his whole linked body)
  SOFT_DAMP = 1.0,               -- soft contacts' damping (1: critical, as MuJoCo's)
  CAR_GRIP = 0.5,                -- (the earlier impacts) the car's grip on him (paint, glass)
  CAR_BOUNCE = 0.0,
  -- THROWN UP by a car (a helper, for the look - the 'Car hit: thrown upward' slider scales it): a car hitting
  -- him faster than the slider's 'from' speed sends him upward this much per m/s over it, at most LAUNCH_MAX,
  -- LAUNCH_T after it first touches him
  -- (a jolt from nowhere: his whole body (its centre) gaining more than this in one frame with no car on him
  -- and no throw from a car that frame - a limb caught on a mesh edge / a kerb, pushed out of it the wrong
  -- way - is taken back off him; and never sent upward faster than JOLT_UP more than he was going)
  JOLT_DV = 2.5, JOLT_UP = 1.0,
  LAUNCH_PER = 0.8, LAUNCH_MAX = 5.0, LAUNCH_T = 0.1,              -- (the earlier impacts) off the car at this share of the speed it hit him at
  SOFT_GROUND = 0.0, SOFT_SELF = 0.01,  -- contact softness (time constant, s; 0 hard)
  SOFT_LIMIT = 0.01,                   -- joint limits' softness (time constant, s; 0 hard) - MuJoCo's are soft too
  DEPEN_V = 1.5,                       -- (hard contacts: an old overlap pushed apart no faster than this, m/s - 3 popped him up off a kerb's edge)
  CAR_NEAR = 2.5,                      -- a car this near him (m, past its own size) is in the collision work, or closing on him within a second
  VEL_ITERS_SLOW = 2, SLOW_V = 0.8,    -- (moving slower than SLOW_V, no car near: this many passes - he's nearly still)
  VEL_ITERS = 4, POS_ITERS = 1,        -- the joints solved this many passes a short step (speeds / positions)
}
local PT_R = { Hips = 0.12, Spine2 = 0.13, Head = 0.11, LeftArm = 0.07, RightArm = 0.07, LeftForeArm = 0.05, RightForeArm = 0.05,
  LeftHand = 0.05, RightHand = 0.05, LeftUpLeg = 0.08, RightUpLeg = 0.08, LeftLeg = 0.06, RightLeg = 0.06,
  LeftFoot = 0.05, RightFoot = 0.05, LeftToeBase = 0.03, RightToeBase = 0.03 }
local BEH_NAMES = { limp = 'hit - limp', writhe = 'thrown - writhing', tuck = 'curled up - rolling with it', land = 'landing on his feet ahead',
  catch = 'catching his fall ahead (front)', catchside = 'catching his fall ahead (side)', twist = 'falling backwards - twisting round',
  protect = 'tumbling - protecting his head', wound = 'holding where he was hit', ride = 'on the car - carried along',
  highfall = 'falling a long way - flailing', air_calm = 'off the edge - falling calmly',
  air_windmill = 'falling - flailing his arms (back and forth)', air_flail = 'falling - thrashing (flail clip)', air_fallloop = 'falling - flailing (fall loop)', air_grab = 'falling - grabbing at the air',
  air_spread = 'falling - spread out', air_bicycle = 'falling - legs running', air_protect = 'falling - covering up',
  air_look = 'falling - looking down', air_tuck = 'thrown - balled up', settle = 'settling to get up', air_limp = 'falling - limp', hurt = 'hurt on the ground', float = 'in the water - afloat' }
local LIMBS = {   -- our points: root, middle, end; bodies: upper, lower, the parent the upper turns against; kind
  { 'LeftArm', 'LeftForeArm', 'LeftHand', 'lhumerus', 'lradius', 'thorax', 'arm' },
  { 'RightArm', 'RightForeArm', 'RightHand', 'rhumerus', 'rradius', 'thorax', 'arm' },
  { 'LeftUpLeg', 'LeftLeg', 'LeftFoot', 'lfemur', 'ltibia', 'root', 'leg' },
  { 'RightUpLeg', 'RightLeg', 'RightFoot', 'rfemur', 'rtibia', 'root', 'leg' },
}
local DRIVEN = { lhumerus = 1, lradius = 1, rhumerus = 1, rradius = 1, lfemur = 1, ltibia = 1, rfemur = 1, rtibia = 1, lowerneck = 1, upperneck = 1, head = 1, lclavicle = 1, rclavicle = 1 }
local DRIVEN_BAL = { lfoot = 1, rfoot = 1 }
local ARM_BODIES = { l = { 'lradius', 'lwrist', 'lhand' }, r = { 'rradius', 'rwrist', 'rhand' } }
local PTN = { 'Hips', 'Spine2', 'Head', 'LeftArm', 'LeftForeArm', 'LeftHand', 'RightArm', 'RightForeArm', 'RightHand',
  'LeftUpLeg', 'LeftLeg', 'LeftFoot', 'LeftToeBase', 'RightUpLeg', 'RightLeg', 'RightFoot', 'RightToeBase' }

-- (vectors: {x, y, z} with arithmetic)
local vmt = {}
vmt.__index = vmt
local function V(x, y, z) return setmetatable({ x, y, z }, vmt) end
vmt.__add = function(a, b) return V(a[1] + b[1], a[2] + b[2], a[3] + b[3]) end
vmt.__sub = function(a, b) return V(a[1] - b[1], a[2] - b[2], a[3] - b[3]) end
vmt.__mul = function(a, b)
  if type(a) == 'number' then return V(b[1] * a, b[2] * a, b[3] * a) end
  if type(b) == 'number' then return V(a[1] * b, a[2] * b, a[3] * b) end
  return V(a[1] * b[1], a[2] * b[2], a[3] * b[3])
end
vmt.__div = function(a, b) return V(a[1] / b, a[2] / b, a[3] / b) end
vmt.__unm = function(a) return V(-a[1], -a[2], -a[3]) end
local function vdot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end
local function vcross(a, b) return V(a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1]) end
local function vlen(a) return sqrt(a[1] * a[1] + a[2] * a[2] + a[3] * a[3]) end
local function vnz(a) local l = vlen(a); if l > 1e-9 then return V(a[1] / l, a[2] / l, a[3] / l) end; return V(a[1], a[2], a[3]) end
local function vh(a) return V(a[1], a[2], 0) end
local ZERO, UPZ = V(0, 0, 0), V(0, 0, 1)
local ZEROT = { 0, 0, 0 }
local function clamp(x, a, b) if x < a then return a elseif x > b then return b end; return x end

return function(model, Phys, logf)
  local log = logf or function() end
  -- (his physics shapes made out to the character's mesh where it's bulkier - the back, shoulders, hips, head,
  -- upper arms: lying on them, the mesh went through the ground)
  if C.GEOM_PAD and not model.padded then
    model.padded = true
    for _, b in ipairs(model.bodies) do
      local pad = C.GEOM_PAD[b.name]
      if pad then for _, g in ipairs(b.geoms or {}) do if g.r and g.r > 0.03 then g.r = g.r + pad end end end
    end
  end
  local H = { C = C, rags = {} }

  local function newRag()
    local R = {}
    local W = Phys(model, { subH = C.SUB_H })
    R.W = W
    local bn = W.byName
    local function body(n) return bn[n] end
    R.body = body
    -- (our points: their body, where on it)
    local ptB, ptL = {}, {}
    for _, nm in ipairs(PTN) do
      local p = model.pts[nm]
      ptB[nm], ptL[nm] = p.body, p.p
    end
    -- forces / torques the muscles hold on to between their updates
    local bf, bt = {}, {}
    for i = 1, W.N do bf[i] = { 0, 0, 0 }; bt[i] = { 0, 0, 0 } end
    local function clearF() for i = 1, W.N do local f, t = bf[i], bt[i]; f[1], f[2], f[3], t[1], t[2], t[3] = 0, 0, 0, 0, 0, 0 end end
    local function addT(i, v, k) k = k or 1; local t = bt[i]; t[1], t[2], t[3] = t[1] + v[1] * k, t[2] + v[2] * k, t[3] + v[3] * k end
    local function addF(i, v, k) k = k or 1; local f = bf[i]; f[1], f[2], f[3] = f[1] + v[1] * k, f[2] + v[2] * k, f[3] + v[3] * k end
    R.addT, R.addF = addT, addF
    R.bf, R.bt = bf, bt

    local function omega(i) return V(W.wx[i], W.wy[i], W.wz[i]) end
    local function bodyVel(i) return V(W.vx[i], W.vy[i], W.vz[i]) end
    local function rootVel() return bodyVel(body('root')) end
    local function ptsNow()
      local P = {}
      for _, nm in ipairs(PTN) do
        local l = ptL[nm]
        P[nm] = V(W.wpt(ptB[nm], l[1], l[2], l[3]))
      end
      return P
    end
    R.ptsNow = ptsNow
    local function gz() return W.ground.z end

    -- (arm bodies, by side)
    local armOf = {}
    local lowLeg = {}
    for _, nm in ipairs({ 'lfoot', 'rfoot', 'ltibia', 'rtibia' }) do if bn[nm] then lowLeg[bn[nm]] = true end end
    for s, bs in pairs(ARM_BODIES) do for _, b in ipairs(bs) do armOf[bn[b]] = s end end

    -- each driven bone's inertia about its joint, standing (its part of the body's mass at its distance)
    local s45 = sqrt(0.5)
    W.setRest(s45, s45, 0, 0, 0, 0, 0)
    local P0 = ptsNow()
    local inert = {}
    local function inertia(b, jp)
      local M, cx, cy, cz = W.subtree(body(b))
      local r = vlen(V(cx, cy, cz) - jp)
      return M * (r * r + 0.01)
    end
    for _, Lb in ipairs(LIMBS) do
      inert[Lb[4]] = inertia(Lb[4], P0[Lb[1]])
      inert[Lb[5]] = inertia(Lb[5], P0[Lb[2]])
    end
    inert.head = inertia('head', P0.Spine2)
    inert.lclavicle = max(0.05, inertia('lclavicle', P0.Spine2))
    inert.rclavicle = max(0.05, inertia('rclavicle', P0.Spine2))
    inert.thorax = max(0.5, inertia('thorax', P0.Hips))
    inert.lfoot = max(0.05, inertia('lfoot', P0.LeftFoot))
    inert.rfoot = max(0.05, inertia('rfoot', P0.RightFoot))
    R.inert = inert
    R.mass = W.totalMass
    R.muscK, R.launchK, R.launchFrom = 1.0, 1.0, 20 * 0.44704
    -- (leg chains, for the legs' own push)
    R.legBodies = { l = { 'lfemur', 'ltibia', 'lfoot' }, r = { 'rfemur', 'rtibia', 'rfoot' } }

    -- the joints' springs and damping as the server sets them each frame
    local base = {}
    for i = 1, W.N do
      local j = W.J[i]
      if j then base[i] = true end
    end

    ---------------------------------------------------------------------------
    -- the muscles' pieces
    ---------------------------------------------------------------------------
    local armBody = { [bn.lhumerus] = true, [bn.lradius] = true, [bn.rhumerus] = true, [bn.rradius] = true }
    -- a torque turning 'child' (against 'parent') so its bone 'cur' points along 'want'
    local CORE_SET = {}
    for _, nm in ipairs({ 'lowerback', 'upperback', 'thorax', 'lowerneck', 'upperneck', 'head' }) do if bn[nm] then CORE_SET[bn[nm]] = true end end
    local function drive(child, parent, cur, want, I, s, tmax, twistAxis)
      s = s * R.muscK
      tmax = tmax * R.muscK
      if R.coreK and R.coreK < 1 and CORE_SET[child] then s = s * R.coreK; tmax = tmax * R.coreK end
      if s <= 1e-3 then return end
      local c = vdot(cur, want)
      local ax = vcross(cur, want)
      local sn = vlen(ax)
      local ang = atan2(sn, c)
      local e = sn > 1e-6 and ax / sn or ZERO
      local wrel = omega(child) - omega(parent)
      wrel = wrel - twistAxis * vdot(wrel, twistAxis)
      local wn = C.MUSC_OMEGA * sqrt(s) * (armBody[child] and C.ARM_OMEGA_K or 1)
      local tau = I * (wn * wn * ang) * e - wrel * (I * 2 * C.MUSC_ZETA * wn)
      local tn = vlen(tau)
      if tn > tmax then tau = tau * (tmax / tn) end
      addT(child, tau)
      addT(parent, tau, -1)
    end
    R.drive = drive

    function R.legIK(Hh, F, a, b, fwd)
      local D = F - Hh
      local d = min(max(vlen(D), 0.05), a + b - 0.005)
      local e = vnz(D)
      local ca = clamp((a * a + d * d - b * b) / (2 * a * d), -1, 1)
      local sa = sqrt(1 - ca * ca)
      local f = fwd - e * vdot(fwd, e)
      f = vlen(f) > 1e-4 and vnz(f) or vnz(vcross(e, V(1, 0, 0)))
      local K = Hh + (e * ca + f * sa) * a
      return vnz(K - Hh), vnz(Hh + e * d - K)
    end
    function R.armIK(S, T, a, b, pole)
      local D = T - S
      local dist = vlen(D)
      local d = min(max(dist, 0.05), a + b - 0.005)
      local e = vnz(D)
      local ca = clamp((a * a + d * d - b * b) / (2 * a * d), -1, 1)
      local sa = sqrt(1 - ca * ca)
      local f = pole - e * vdot(pole, e)
      f = vlen(f) > 1e-4 and vnz(f) or vnz(vcross(e, V(0, 0, 1)))
      local E = S + (e * ca + f * sa) * a
      return vnz(E - S), vnz(S + e * d - E), max(0, dist - (a + b))
    end

    function R.reach(P, x, y, u, side, T, s, tmaxK)
      tmaxK = tmaxK or 1
      local A = side == 'l' and 'LeftArm' or 'RightArm'
      local M = side == 'l' and 'LeftForeArm' or 'RightForeArm'
      local E = side == 'l' and 'LeftHand' or 'RightHand'
      local sd = side == 'l' and 1 or -1
      local pole = vnz(-u * 0.55 + x * (sd * 0.45) + y * 0.35)
      local ud, ld, short = R.armIK(P[A], T, R.uArmL, R.fArmL, pole)
      local up_, lo_ = side == 'l' and 'lhumerus' or 'rhumerus', side == 'l' and 'lradius' or 'rradius'
      local cu = vnz(P[M] - P[A]); local cl = vnz(P[E] - P[M])
      drive(body(up_), body('thorax'), cu, ud, inert[up_], s, C.MUSC_TMAX.arm * tmaxK, cu)
      drive(body(lo_), body(up_), cl, ld, inert[lo_], s, C.MUSC_TMAX.elbow * tmaxK, cl)
      local cv_ = side == 'l' and 'lclavicle' or 'rclavicle'
      local cc = vnz(P[A] - P.Spine2)
      local rest = R.clavRest[side]
      local restW = vnz(x * rest[1] + y * rest[2] + u * rest[3])
      local want = vnz(restW + vnz(T - P[A]) * C.REACH_CLAV)
      drive(body(cv_), body('thorax'), cc, want, inert[cv_], max(1, s), C.MUSC_TMAX.clav, cc)
      return short
    end
    function R.clavHold(P, x, y, u, s)
      s = s or 1
      for _, side in ipairs({ 'l', 'r' }) do
        local A = side == 'l' and 'LeftArm' or 'RightArm'
        local cv_ = side == 'l' and 'lclavicle' or 'rclavicle'
        local cc = vnz(P[A] - P.Spine2); local rest = R.clavRest[side]
        drive(body(cv_), body('thorax'), cc, vnz(x * rest[1] + y * rest[2] + u * rest[3]), inert[cv_], s, C.MUSC_TMAX.clav, cc)
      end
    end
    function R.chestLean(P, u, T, short, s)
      if short <= 0.01 then return end
      local dirT = vnz(T - P.Spine2)
      if dirT[3] < -0.5 then return end
      local ang = min(C.REACH_LEAN_MAX, short * C.REACH_LEAN_PER_M)
      local want = vnz(u * cos(ang) + vnz(dirT - u * vdot(dirT, u)) * sin(ang))
      drive(body('thorax'), body('root'), u, want, inert.thorax, s, C.MUSC_TMAX.spine, ZERO)
    end
    function R.limbDir(P, A, ud, ld, s)
      for _, Lb in ipairs(LIMBS) do
        if Lb[1] == A then
          local a, mid, e, up, lo, par, kind = Lb[1], Lb[2], Lb[3], Lb[4], Lb[5], Lb[6], Lb[7]
          local cu = vnz(P[mid] - P[a]); local cl = vnz(P[e] - P[mid])
          drive(body(up), body(par), cu, ud, inert[up], s, C.MUSC_TMAX[kind], cu)
          local c = vdot(ud, cu); local axv = vcross(ud, cu); local sn = vlen(axv)
          if sn > 1e-6 then
            axv = axv / sn; local th = atan2(sn, c)
            ld = ld * cos(th) + vcross(axv, ld) * sin(th) + axv * (vdot(axv, ld) * (1 - cos(th)))
          end
          drive(body(lo), body(up), cl, vnz(ld), inert[lo], s, C.MUSC_TMAX[kind == 'arm' and 'elbow' or 'knee'], cl)
        end
      end
    end
    function R.headTo(P, Wf, hv, s)
      local ch = vnz(P.Head - P.Spine2)
      drive(body('head'), body('thorax'), ch, vnz(Wf(hv)), inert.head, s, C.MUSC_TMAX.neck, ch)
    end

    -- the planted leg pushing the hips with force F (world): the torques at its joints as if the foot pushed
    -- the ground with -F (MuJoCo's J^T F on the leg's joints)
    function R.legPush(foot, ankle, F)
      local Fm = -F
      for _, b in ipairs(R.legBodies[foot]) do
        local i = body(b)
        local jx, jy, jz = W.bodyFrame(i)
        local tau = vcross(ankle - V(jx, jy, jz), Fm)
        local T = C.BAL_LEG_TMAX
        tau = V(clamp(tau[1], -T, T), clamp(tau[2], -T, T), clamp(tau[3], -T, T))
        addT(i, tau); addT(W.parent[i], tau, -1)
      end
    end

    ---------------------------------------------------------------------------
    -- touching
    ---------------------------------------------------------------------------
    function R.contacts()
      local CT, n = W.contacts()
      local tw, tc, part, any = false, false, nil, false
      -- (where it hurts: the part jolted hardest by anything it hit - a car, the ground - its speed changed most
      -- in a step; feet and shins only for a really hard landing on them, not just standing / sliding on them)
      local hh = R.lastH or 0.002
      if not R.hurtSpot then
        R.prevV = R.prevV or {}
        for k = 1, n do
          local c = CT[k]
          if c.kind ~= 'self' and c.ln ~= 0 then
            local i = c.i1
            local v = bodyVel(i)
            local pv = R.prevV[i]
            if pv then
              local jolt = vlen(v - pv) / hh
              if (not lowLeg[i] or jolt > C.HURT_FOOT_JOLT) and jolt > (R.hurtJolt or C.HURT_MIN_JOLT) then
                R.hurtJolt, R.hitBody = jolt, i
              end
            end
          end
        end
        for i = 1, W.N do local pv = R.prevV[i]; if pv then pv[1], pv[2], pv[3] = W.vx[i], W.vy[i], W.vz[i] else R.prevV[i] = V(W.vx[i], W.vy[i], W.vz[i]) end end
      end
      for k = 1, n do
        local c = CT[k]
        if c.kind ~= 'self' and c.ln ~= 0 then
          any = true
          if not armOf[c.i1] then tw = true end
          if c.kind == 'car' then
            tc = true
            if not part then part = c.i1 end
          end
        end
      end
      R.touchAny = any
      return tw, tc, part
    end
    function R.carTouch()
      local CT, n = W.contacts()
      for k = 1, n do if CT[k].kind == 'car' and CT[k].ln ~= 0 then return true end end
      return false
    end
    function R.catching(h)
      local CT, n = W.contacts()
      local now = { l = false, r = false }
      for k = 1, n do
        local c = CT[k]
        if c.kind ~= 'self' and c.ln ~= 0 and armOf[c.i1] then now[armOf[c.i1]] = true end
      end
      for _, s in ipairs({ 'l', 'r' }) do
        if now[s] and not R.touching[s] then
          local w = body(s == 'l' and 'lwrist' or 'rwrist')
          if vlen(bodyVel(w)) > C.GIVE_V and R.give[s] > 0.6 then
            R.give[s] = 0.0
            R.gaveLog = (R.gaveLog or 0) + 1
          end
        end
        R.touching[s] = now[s]
        R.give[s] = R.give[s] + h
      end
    end

    ---------------------------------------------------------------------------
    -- his whole body carried forward until some part of him meets the ground
    ---------------------------------------------------------------------------
    function R.predict(P, u, y)
      local wh = W.whole()
      local com = V(wh.com[1], wh.com[2], wh.com[3]); local cv = V(wh.vel[1], wh.vel[2], wh.vel[3])
      local L = wh.L
      local I = wh.I
      -- (solve I w = L)
      local a, b, c, d, e, f, g, h_, i = I[1], I[2], I[3], I[4], I[5], I[6], I[7], I[8], I[9]
      local det = a * (e * i - f * h_) - b * (d * i - f * g) + c * (d * h_ - e * g)
      local w = ZERO
      if abs(det) > 1e-12 then
        local inv = { (e * i - f * h_) / det, (c * h_ - b * i) / det, (b * f - c * e) / det,
                      (f * g - d * i) / det, (a * i - c * g) / det, (c * d - a * f) / det,
                      (d * h_ - e * g) / det, (b * g - a * h_) / det, (a * e - b * d) / det }
        w = V(inv[1] * L[1] + inv[2] * L[2] + inv[3] * L[3], inv[4] * L[1] + inv[5] * L[2] + inv[6] * L[3], inv[7] * L[1] + inv[8] * L[2] + inv[9] * L[3])
      end
      local g0 = gz()
      local X, rad, free = {}, {}, {}
      local anyFree = false
      for k, nm in ipairs(PTN) do
        X[k] = P[nm] - com
        rad[k] = PT_R[nm] or 0.06
        free[k] = (P[nm][3] - rad[k] - g0) > C.PRED_NEAR
        if free[k] then anyFree = true end
      end
      if not anyFree then return nil end
      if P.Hips[3] - g0 < 0.3 and P.Spine2[3] - g0 < 0.3 then return nil end
      local wn = vlen(w)
      local ax = wn > 1e-6 and w / wn or V(0, 0, 1)
      local tt = C.PRED_DT
      while tt <= C.PRED_T do
        local th = wn * tt
        local s_, c_ = sin(th), cos(th)
        local function rot(v)    -- (Rodrigues)
          local kv = vcross(ax, v)
          return v * c_ + kv * s_ + ax * (vdot(ax, v) * (1 - c_))
        end
        local c_t = com + cv * tt + V(0, 0, -4.905 * tt * tt)
        local best, bi = 1e9, nil
        local Pt = {}
        for k = 1, #PTN do
          Pt[k] = c_t + rot(X[k])
          if free[k] then
            local lo = Pt[k][3] - rad[k]
            if lo < best then best, bi = lo, k end
          end
        end
        if best <= g0 then
          local first = PTN[bi]
          local up_t = rot(u); local front_t = rot(-y)
          local kind
          if (first == 'LeftFoot' or first == 'RightFoot' or first == 'LeftToeBase' or first == 'RightToeBase') and up_t[3] > 0.5 then kind = 'feet'
          elseif front_t[3] > 0.45 then kind = 'back'
          elseif front_t[3] < -0.45 or first == 'Head' or first == 'LeftLeg' or first == 'RightLeg' then kind = 'front'
          else kind = 'side' end
          local pts = {}
          for k, nm in ipairs(PTN) do pts[nm] = Pt[k] end
          return { t = tt, first = first, kind = kind, pts = pts, gz = g0, up = up_t, front = front_t, vel = cv + V(0, 0, -9.81 * tt), w = w }
        end
        tt = tt + C.PRED_DT
      end
      return nil
    end

    ---------------------------------------------------------------------------
    -- his behaviours while thrown / falling
    ---------------------------------------------------------------------------
    local function say(b_)
      if b_ ~= R.beh then
        R.behT = 0.0
        R.beh = b_
        if #R.behLog < 14 then R.behLog[#R.behLog + 1] = string.format('%s@%.1f', b_, R.t) end
        -- (logged once - not again each time it flickers back from his plain pose)
        if b_ ~= 'pose' and not (R.logged == b_ and R.t - (R.loggedT or -9) < 1.0) then
          log(string.format('ragdoll %s: %.2f s %s', tostring(R.id), R.t, BEH_NAMES[b_] or b_))
          R.logged = b_
        end
        if b_ ~= 'pose' then R.loggedT = R.t end
      end
    end
    local SD = { l = 1.0, r = -1.0 }
    local function guard(P, x, y, u, s_, up) return P.Head + vnz(-y) * C.HEAD_GUARD[1] + x * (C.HEAD_GUARD[2] * SD[s_]) + u * up end

    function R.tuck(P, x, y, u, Wf)
      for _, side in ipairs({ 'l', 'r' }) do R.reach(P, x, y, u, side, guard(P, x, y, u, side, -0.02), C.TUCK_STR) end
      for _, side in ipairs({ 'l', 'r' }) do
        R.limbDir(P, side == 'l' and 'LeftUpLeg' or 'RightUpLeg', vnz(Wf({ 0.12 * SD[side], -0.85, 0.35 })), vnz(Wf({ 0.0, 0.3, -0.95 })), C.TUCK_STR)
      end
      R.headTo(P, Wf, { 0, -0.7, 0.7 }, C.TUCK_STR)
      local want = vnz(u * cos(C.TUCK_CURL) + vnz(-y) * sin(C.TUCK_CURL))
      drive(body('thorax'), body('root'), u, want, inert.thorax, C.TUCK_STR, C.MUSC_TMAX.spine, ZERO)
    end
    function R.landFeet(P, x, y, u, Wf, pr)
      local vhh = vh(pr.vel)
      local fwd = vnz(V(-y[1], -y[2], 0))
      for _, Lb in ipairs(LIMBS) do
        local a, mid, e_, up, lo, par, kind = Lb[1], Lb[2], Lb[3], Lb[4], Lb[5], Lb[6], Lb[7]
        if kind == 'leg' then
          local Hh = P[a]
          local T = V(Hh[1], Hh[2], pr.gz + 0.10) + vhh * 0.08 + V(0, 0, 0.12)
          local tdir, sdir = R.legIK(Hh, T, R.thighL, R.shinL, fwd)
          local cu = vnz(P[mid] - P[a]); local cl = vnz(P[e_] - P[mid])
          drive(body(up), body(par), cu, tdir, inert[up] + R.mass * 0.03, C.LAND_STR, C.MUSC_TMAX[kind], cu)
          drive(body(lo), body(up), cl, sdir, inert[lo] + R.mass * 0.02, C.LAND_STR, C.MUSC_TMAX.knee, cl)
        end
      end
      for _, side in ipairs({ 'l', 'r' }) do
        local sgn = SD[side]
        R.limbDir(P, side == 'l' and 'LeftArm' or 'RightArm', vnz(Wf({ 0.75 * sgn, -0.35, -0.45 })), vnz(Wf({ 0.5 * sgn, -0.55, -0.6 })), 1.2)
      end
      R.clavHold(P, x, y, u, 1.0)
      R.headTo(P, Wf, { 0, -0.15, 1 }, 1.5)
    end
    function R.catchFall(P, x, y, u, Wf, pr, side)
      local Pt = pr.pts; local g0 = pr.gz
      local vhh = vh(pr.vel)
      local downSide = nil
      if side then
        local xl = Pt.LeftArm - Pt.RightArm
        downSide = xl[3] < 0 and 'l' or 'r'
      end
      local k = clamp(1.0 - (pr.t - 0.1) / (C.ANTIC_T - 0.1), 0, 1)
      local aim = nil
      for _, s_ in ipairs({ 'l', 'r' }) do
        local A = s_ == 'l' and 'LeftArm' or 'RightArm'
        local g = R.give[s_]
        local gk = g < C.GIVE_T and (C.GIVE_K + (1 - C.GIVE_K) * (g / C.GIVE_T)) or 1.0
        if side and s_ ~= downSide then
          R.reach(P, x, y, u, s_, guard(P, x, y, u, s_, 0.06), C.PROTECT_STR)
        else
          local S = Pt[A]
          local off = Pt[A] - Pt.Spine2
          local T = V(S[1], S[2], g0 + 0.05) + vhh * 0.06 + V(off[1] * 0.6, off[2] * 0.6, 0)
          aim = aim and (aim + T) * 0.5 or T
          -- (reaching for it with the arm nearly straight - a strut that takes his weight, not a bent arm that folds)
          local d = T - P[A]
          local reachL = C.CATCH_EXTEND * (R.uArmL + R.fArmL)
          if vlen(d) < reachL then T = P[A] + vnz(d) * reachL end
          local s = (1.0 + (C.CATCH_STR - 1.0) * k) * gk
          R.reach(P, x, y, u, s_, T, s)
        end
      end
      R.braceW = k
      if R.braceLast <= 0 and k > 0.3 then R.braceLog = R.braceLog + 1 end
      R.braceLast = k
      if aim then
        local look = vnz(aim - P.Head)
        local lv = V(vdot(look, x), vdot(look, y), vdot(look, u))
        local th = C.TUCK_HEAD
        local hv = vnz(lv * 0.5 + V(th[1], th[2], th[3]) * 0.5)
        R.headTo(P, Wf, { hv[1], hv[2], hv[3] }, 2.0)
      end
      for _, s_ in ipairs({ 'l', 'r' }) do
        R.limbDir(P, s_ == 'l' and 'LeftUpLeg' or 'RightUpLeg', vnz(Wf({ 0.08 * SD[s_], -0.25, -0.95 })), vnz(Wf({ 0.0, 0.35, -0.9 })), 0.8)
      end
    end
    function R.twist(P, x, y, u, Wf, pr)
      local front = -y
      local down = V(0, 0, -1)
      local sgn = vdot(vcross(front, down), u) > 0 and 1 or -1
      local th, rt = body('thorax'), body('root')
      local w = omega(th)
      local spinU = vdot(w, u)
      local tq = u * (sgn * C.TWIST_TQ) - u * (spinU * 15.0)
      addT(th, tq)
      addT(rt, tq, -0.5)
      addT(rt, u * (sgn * C.TWIST_HELP * 0.5))
      addT(th, u * (sgn * C.TWIST_HELP * 0.5))
      for _, s_ in ipairs({ 'l', 'r' }) do R.reach(P, x, y, u, s_, guard(P, x, y, u, s_, 0), C.PROTECT_STR) end
      R.headTo(P, Wf, C.TUCK_HEAD, 2.0)
    end
    function R.rolling(rv, h)
      local v2 = vh(rv)
      local sp = vlen(v2)
      if sp < C.ROLL_V then return end
      local rt, th = body('root'), body('thorax')
      local want = vcross(V(0, 0, 1), v2) / C.ROLL_R
      local w = omega(th)
      local I = R.mass * C.ROLL_R * C.ROLL_R * 0.4
      local tau = (want - w) * (I * C.ROLL_K)
      tau[3] = -8.0 * w[3]
      local tn = vlen(tau)
      if tn > C.ROLL_TMAX then tau = tau * (C.ROLL_TMAX / tn) end
      local k = min(1.0, (sp - C.ROLL_V) / 2.0)
      addT(th, tau, 0.5 * k)
      addT(rt, tau, 0.5 * k)
    end
    function R.carMoving(msg)
      for _, c in ipairs(msg.cars or {}) do
        local v = c.v or { 0, 0, 0 }
        if sqrt(v[1] ^ 2 + v[2] ^ 2 + v[3] ^ 2) > 1.5 then return true end
      end
      return false
    end

    -- THE HIGH FALL
    function R.highFall(P, x, y, u, Wf, h, rv, pr)
      local d = clamp((R.airT - C.HF_START) / C.HF_DESP_T, 0, 1)
      d = max(d, clamp((-rv[3] - 4) / 8, 0, 1))
      local hz = C.HF_HZ[1] + (C.HF_HZ[2] - C.HF_HZ[1]) * d
      R.hfPh = (R.hfPh or 0) + h * 2 * pi * hz
      local ph = R.hfPh
      -- (which way round the arms go: picked, and changed now and then as he panics - nothing holds him
      -- upright, so his body turns with what his arms and legs throw about)
      local th, rt = body('thorax'), body('root')
      R.hfFlip = (R.hfFlip or 0) - h
      if R.hfDir == nil or R.hfFlip <= 0 then
        R.hfDir = (R.hfDir == nil) and (math.random() < 0.5 and 1 or -1) or -R.hfDir
        R.hfFlip = C.HF_FLIP_T[1] + (C.HF_FLIP_T[2] - C.HF_FLIP_T[1]) * math.random()
      end
      local dir = R.hfDir
      local aS = C.HF_ARM_STR[1] + (C.HF_ARM_STR[2] - C.HF_ARM_STR[1]) * d
      local fwd = -y
      for _, side in ipairs({ 'l', 'r' }) do
        -- (big circles each side of him, flung out; desperate: out of step, jerking, the forearms whipping round behind)
        local sg = side == 'l' and 0 or 1
        -- (aimed ahead round the circle: the muscles lag a moving aim - this keeps the swing full and fast)
        -- (flailing, not circling: each arm swung back and forth through the front of him - up past his head,
        -- down past his hip - out of step with the other, so his chest is wrenched round with them; kept in close)
        local a = 0.35 + (1.35 + 0.35 * d) * sin(ph + sg * (2.2 + 0.7 * d)) + 0.3 * d * sin(ph * 2.3 + sg * 1.7)
        local ud = vnz(x * ((C.HF_ARM_OUT + 0.1 * d * (0.5 + 0.5 * sin(ph * 1.3 + sg))) * SD[side]) + fwd * cos(a) + u * sin(a))
        local a2 = a + 0.5 + 0.5 * d * sin(ph * 1.9 + sg)
        local ld = vnz(x * (0.1 * SD[side]) + fwd * cos(a2) + u * sin(a2))
        R.limbDir(P, side == 'l' and 'LeftArm' or 'RightArm', ud, ld, aS)
      end
      R.clavHold(P, x, y, u, 1.0)
      -- (legs running / kicking in the air: big strides, the knee snapping, scissoring out to the sides as he panics)
      local lS = C.HF_LEG_STR[1] + (C.HF_LEG_STR[2] - C.HF_LEG_STR[1]) * d
      for _, side in ipairs({ 'l', 'r' }) do
        local a = ph * (0.9 + 0.3 * d) + (side == 'r' and pi or 0) + C.HF_LEAD * 0.7
        local sw = sin(a)
        local sc = 0.1 + 0.35 * d * (0.5 + 0.5 * cos(a * 1.5))
        local ud = vnz(x * (sc * SD[side]) + fwd * ((0.7 + 0.4 * d) * sw) - u * 0.75)
        local ld = vnz(-u * 0.8 + y * (0.15 + (0.8 + 0.4 * d) * max(0, sw)) + fwd * (0.3 * max(0, -sw)))
        R.limbDir(P, side == 'l' and 'LeftUpLeg' or 'RightUpLeg', ud, ld, lS)
      end
      -- (looking down at where he'll land)
      local spot = pr and pr.pts and pr.pts.Hips or (P.Hips + vh(rv) * 0.6 + V(0, 0, -6))
      local look = vnz(spot - P.Head)
      local lv = V(vdot(look, x), vdot(look, y), vdot(look, u))
      local hv = vnz(lv * 0.6 + V(0, -0.3, 0.9) * 0.4)
      R.headTo(P, Wf, { hv[1], hv[2], hv[3] }, 1.6)
      -- (back arched)
      local arch = C.HF_ARCH[1] + (C.HF_ARCH[2] - C.HF_ARCH[1]) * d
      drive(th, rt, u, vnz(u * cos(arch) + y * sin(arch)), inert.thorax, 1.2, C.MUSC_TMAX.spine, ZERO)
      -- (a small helper: his feet kept roughly down - the arms do the rest)
      local kp, kd = C.HF_HELP[1], C.HF_HELP[2]
      if kp > 0 then
        local up = V(0, 0, 1)
        local ax = vcross(u, up); local sn = vlen(ax)
        local ang = atan2(sn, vdot(u, up))
        local e = sn > 1e-6 and ax / sn or ZERO
        local w0 = omega(rt)
        local tau = e * (kp * ang) - V(w0[1], w0[2], 0) * kd
        addT(th, tau, 0.5); addT(rt, tau, 0.5)
      end
    end

    -- THE AIR, A LONG WAY DOWN: tumbling from the air rushing past - a twist that wanders, harder the faster he falls
    -- THE AIR, A LONG WAY DOWN: tumbling the way people do - flipping head over heels (front or back,
    -- changing now and then), twisting at the waist (his top half one way, his legs the other) - never spun
    -- flat like a helicopter (the turn about the upright is damped away)
    function R.airTurb(h, rv, x, y, u, P)
      local sp = min(1.0, vlen(rv) / 12.0)
      local k = (R.tumbleK or 1.0) * (0.35 + 0.65 * sp)
      local th, rt = body('thorax'), body('root')
      local w0 = (omega(th) + omega(rt)) * 0.5
      -- (no flat spin)
      local yd = V(0, 0, -w0[3] * C.AIR_YAW_DAMP)
      addT(th, yd * 0.5); addT(rt, yd * 0.5)
      if k <= 0 or not x then return end
      -- (flips: about his left-right axis, one way for a while, then maybe the other - eased off once fast)
      -- (the way he's already turning kept: off a dive / an edge, or thrown pitching over - the flips go on
      -- with it; only once he's barely turning is the way picked at random. Picked against it, the flip's
      -- torque stopped his spin and turned him back - the dive reversed in mid air)
      R.flipT = (R.flipT or 0) - h
      local cur = vdot(w0, x)
      if not R.flipDir or R.flipT <= 0 then
        if abs(cur) > C.AIR_FLIP_KEEP then R.flipDir = cur > 0 and 1 or -1
        else R.flipDir = (math.random() < 0.5) and 1 or -1 end
        R.flipT = 1.2 + math.random() * 1.8
      elseif cur * R.flipDir < -C.AIR_FLIP_KEEP * 2 then
        R.flipDir = -R.flipDir                                     -- (spun the other way by something - a hit, the ground: gone with it)
      end
      local pitchRate = vdot(w0, x) * R.flipDir
      local fk = clamp(1 - pitchRate / C.AIR_FLIP_MAX, 0, 1)
      local pt = x * (C.AIR_FLIP_TQ * k * fk * R.flipDir)
      addT(th, pt * 0.5); addT(rt, pt * 0.5)
      -- (twisting at the waist: his chest one way, his hips the other, back and forth)
      -- (his back's muscles turning his chest against his hips toward a twist that swings one way and the
      -- other - fast from the start, at full strength: the shoulders' line against the hips' line about his spine)
      R.twPh = (R.twPh or math.random() * 6.28) + h * 2 * pi * C.AIR_TWIST_HZ
      R.twPh2 = (R.twPh2 or math.random() * 6.28) + h * 2 * pi * 0.6
      if P and P.LeftArm and P.RightArm and P.LeftUpLeg and P.RightUpLeg then
        local sp_ = vnz(P.Spine2 - P.Hips)
        local sh = P.LeftArm - P.RightArm; sh = sh - sp_ * vdot(sh, sp_)
        local hp = P.LeftUpLeg - P.RightUpLeg; hp = hp - sp_ * vdot(hp, sp_)
        if vlen(sh) > 1e-3 and vlen(hp) > 1e-3 then
          sh, hp = vnz(sh), vnz(hp)
          local a = atan2(vdot(vcross(hp, sh), sp_), vdot(hp, sh))
          local want = C.AIR_TWIST_ANG * clamp(0.8 * sin(R.twPh) + 0.35 * sin(R.twPh2), -1, 1)
          local wrel = vdot(omega(th) - omega(rt), sp_)
          local I = inert.thorax * 0.5
          local wn = C.MUSC_OMEGA * 1.4
          local tq = clamp(I * (wn * wn * (want - a) - 2 * 0.7 * wn * wrel), -C.AIR_TWIST_TQ, C.AIR_TWIST_TQ)
          addT(th, sp_ * tq); addT(rt, sp_ * -tq)
        end
      end
      -- (his whole body turned: rolled about its length one way for a while then the other, and rocked
      -- side to side - not just his limbs moving with his trunk held still)
      R.rollT = (R.rollT or 0) - h
      if not R.rollDir or R.rollT <= 0 then
        R.rollDir = (R.rollDir == nil) and ((math.random() < 0.5) and 1 or -1) or ((math.random() < 0.6) and -R.rollDir or R.rollDir)
        R.rollT = 0.8 + math.random() * 1.0
      end
      local rr = vdot(w0, u) * R.rollDir
      local rk = clamp(1 - rr / C.AIR_ROLL_MAX, 0, 1)
      local kt = (R.tumbleK or 1.0)
      local rq = u * (C.AIR_ROLL_TQ * kt * rk * R.rollDir)
      R.swPh = (R.swPh or math.random() * 6.28) + h * 2 * pi * 0.8
      local sq = y * (C.AIR_SWAY_TQ * kt * sin(R.swPh))
      addT(th, rq * 0.5); addT(rt, rq * 0.5)
      addT(th, sq * 0.5); addT(rt, sq * 0.5)
    end
    -- the poses in the air, one after another: calm off the edge, the start, then windmilling, the fall
    -- loops, grabbing at the air toward where he fell from, spread out (face down), legs running, covering
    -- up (spinning fast), looking down, limp (just hit something) - each held a second or so. The clip ones
    -- (R.air.clip) are worked out on the game side from the animation and come back as msg.airTgt
    local AIR_CLIP = { calm = true, fallloop = true, grab = true, flail = true }
    function R.airAct(P, x, y, u, Wf, h, rv, pr, spin)
      local A = R.air
      if not A then A = { mode = nil, t = 0, T = 0, n = 0, last = nil }; R.air = A end
      A.t = A.t + h
      local fall = R.airT
      local function pick()
        if not A.fromHit and fall < C.AIR_CALM_T then return 'calm', C.AIR_CALM_T - fall end
        -- (straight into flailing - arms thrashing, his body twisting - not a startled pause first)
        if A.n <= 1 and not A.shocked and not A.ground then A.shocked = true; return 'windmill', C.AIR_FLAIL_T[2] end
        if R.hitT and R.t - R.hitT < 0.6 then return 'limp', 0.8 end
        local down = vdot(-y, V(0, 0, -1))                       -- (his front toward the ground)
        if A.ground then
          -- (thrown along the ground: balled up rolling, covering up, flailing, limp, an arm out to stop himself)
          local gc = { { 'tuck', 3 }, { 'protect', 2 }, { 'windmill', 2 }, { 'limp', 1 }, { 'fallloop', 1 } }
          local tot = 0
          for _, c in ipairs(gc) do if c[1] ~= A.last then tot = tot + c[2] end end
          local r_ = math.random() * tot
          for _, c in ipairs(gc) do
            if c[1] ~= A.last then r_ = r_ - c[2]; if r_ <= 0 then return c[1], C.AIR_POSE_T[1] + (C.AIR_POSE_T[2] - C.AIR_POSE_T[1]) * math.random() end end
          end
          return 'tuck', C.AIR_POSE_T[1]
        end
        -- (a long fall: mostly thrashing - the flail clips, the fall loops; now and then a moment of something else)
        -- (the arms swung back and forth by the muscles - measured: hip to over his head, ~3 m/s - most of
        -- the time; the flail clips for variety; the fall loops barely move his arms, so seldom)
        local cand = { { 'windmill', 6 }, { 'flail', 3 }, { 'fallloop', 0.5 }, { 'look', 0.5 } }
        if fall < 2.5 then cand[#cand + 1] = { 'bicycle', 1 }; if not A.fromHit then cand[#cand + 1] = { 'grab', 0.7 } end end
        if A.fromHit then cand[#cand + 1] = { 'protect', 1 } end
        if down > 0.3 then cand[#cand + 1] = { 'spread', 0.5 } end
        if spin > 5.0 then cand[#cand + 1] = { 'protect', 1 } end   -- (spinning very fast: covering up - his own roll reaches 3.5 rad/s)
        local tot = 0
        for _, c in ipairs(cand) do if c[1] ~= A.last then tot = tot + c[2] end end
        local r_ = math.random() * tot
        for _, c in ipairs(cand) do
          if c[1] ~= A.last then
            r_ = r_ - c[2]
            if r_ <= 0 then
              local PT = (c[1] == 'flail' or c[1] == 'windmill') and C.AIR_FLAIL_T or C.AIR_POSE_T
              return c[1], PT[1] + (PT[2] - PT[1]) * math.random()
            end
          end
        end
        return 'windmill', C.AIR_POSE_T[1]
      end
      if not A.mode or A.t >= A.T or (A.mode == 'calm' and fall >= C.AIR_CALM_T) then
        local m, T = pick()
        A.last, A.mode, A.t, A.T, A.n = A.mode, m, 0, T, A.n + 1
        A.clip = AIR_CLIP[m] and m or nil
        A.seed = math.random()
        say('air_' .. m)
      end
      local m = A.mode
      R.useAirTgt = AIR_CLIP[m] and true or false
      if R.useAirTgt then
        -- (driven toward the clip's pose - as the game side sends it - at a strength by the pose)
        R.strScale = (m == 'calm' and 0.8) or (m == 'flail' and C.AIR_FLAIL_STR) or 1.0
        if not R.airTgtNow then R.highFall(P, x, y, u, Wf, h, rv, pr) ; return true end
        return false
      end
      if m == 'windmill' then R.highFall(P, x, y, u, Wf, h, rv, pr); return true end
      if m == 'limp' then return true end
      if m == 'tuck' then R.tuck(P, x, y, u, Wf); if A.ground then R.rolling(rv, h) end; return true end
      local fwd = -y
      if m == 'spread' then
        -- (skydiving: arms out wide and a little forward, legs apart, back arched, head up)
        for _, side in ipairs({ 'l', 'r' }) do
          local ud = vnz(x * (0.55 * SD[side]) + u * 0.3 + fwd * 0.5)
          R.limbDir(P, side == 'l' and 'LeftArm' or 'RightArm', ud, vnz(ud + u * 0.25), 4.5)
          R.limbDir(P, side == 'l' and 'LeftUpLeg' or 'RightUpLeg', vnz(x * (0.4 * SD[side]) - u * 0.9 + y * 0.2), vnz(x * (0.3 * SD[side]) - u * 0.8 + y * 0.45), 4.0)
        end
        R.clavHold(P, x, y, u, 1.0)
        local th, rt = body('thorax'), body('root')
        drive(th, rt, u, vnz(u * cos(0.35) + y * sin(0.35)), inert.thorax, 1.0, C.MUSC_TMAX.spine, ZERO)
        R.headTo(P, Wf, { 0, 0.35, 0.95 }, 1.4)
        return true
      end
      if m == 'bicycle' then
        -- (running in the air: big strides, arms pumping with them)
        R.bikePh = (R.bikePh or 0) + h * 2 * pi * 2.8
        local ph = R.bikePh
        for _, side in ipairs({ 'l', 'r' }) do
          local a = ph + (side == 'r' and pi or 0)
          local sw = sin(a)
          R.limbDir(P, side == 'l' and 'LeftUpLeg' or 'RightUpLeg', vnz(fwd * (0.75 * sw) - u * 0.7 + x * (0.08 * SD[side])),
            vnz(-u * 0.8 + y * (0.2 + 0.9 * max(0, sw)) + fwd * (0.3 * max(0, -sw))), 4.8)
          local b = a + pi
          R.limbDir(P, side == 'l' and 'LeftArm' or 'RightArm', vnz(x * (0.35 * SD[side]) + fwd * (0.6 * sin(b)) - u * 0.45),
            vnz(fwd * 0.7 + u * 0.4 + x * (0.1 * SD[side])), 4.0)
        end
        R.clavHold(P, x, y, u, 1.0)
        R.headTo(P, Wf, { 0, -0.45, 0.85 }, 1.2)
        return true
      end
      if m == 'protect' then
        -- (covering up: forearms over his head, knees pulled up, chin down)
        for _, side in ipairs({ 'l', 'r' }) do
          R.limbDir(P, side == 'l' and 'LeftArm' or 'RightArm', vnz(u * 0.75 + fwd * 0.35 + x * (0.45 * SD[side])),
            vnz(x * (-0.8 * SD[side]) + u * 0.25 - fwd * 0.2), 4.5)
          R.limbDir(P, side == 'l' and 'LeftUpLeg' or 'RightUpLeg', vnz(fwd * 0.85 - u * 0.35 + x * (0.12 * SD[side])), vnz(-u * 0.9 + y * 0.35), 4.8)
        end
        R.clavHold(P, x, y, u, 1.0)
        R.headTo(P, Wf, { 0, -0.6, 0.65 }, 1.6)
        return true
      end
      -- look: twisting round to see the ground coming, an arm out toward it, legs loose
      local spot = pr and pr.pts and pr.pts.Hips or (P.Hips + vh(rv) * 0.6 + V(0, 0, -6))
      local look = vnz(spot - P.Head)
      local lv = V(vdot(look, x), vdot(look, y), vdot(look, u))
      R.headTo(P, Wf, { lv[1], lv[2], max(-0.2, lv[3]) }, 1.8)
      local side = lv[1] > 0 and 'l' or 'r'
      R.limbDir(P, side == 'l' and 'LeftArm' or 'RightArm', vnz(look + x * (0.3 * SD[side])), look, 3.5)
      local th, rt = body('thorax'), body('root')
      local tw = vnz(u + look * 0.35)
      drive(th, rt, u, tw, inert.thorax, 0.9, C.MUSC_TMAX.spine, ZERO)
      return true
    end

    -- WHERE IT HURTS: from what the car hit first (its body part) - else, a hard landing, picked once (a leg
    -- most often, then his back / ribs, his head, an arm). The hand targets each frame on his body, just
    -- off its surface
    local HURT_PART = { head = 'head', lowerneck = 'head', upperneck = 'head',
      lhumerus = 'arm', lradius = 'arm', lwrist = 'arm', lhand = 'arm', rhumerus = 'arm', rradius = 'arm', rwrist = 'arm', rhand = 'arm',
      lfemur = 'leg', ltibia = 'leg', lfoot = 'leg', rfemur = 'leg', rtibia = 'leg', rfoot = 'leg',
      thorax = 'ribs', upperback = 'ribs', lclavicle = 'ribs', rclavicle = 'ribs', lowerback = 'belly', root = 'belly' }
    function R.hurtSpotPick()
      if R.hurtSpot then return R.hurtSpot end
      local kind, side
      if C.HURT_FORCE then kind = C.HURT_FORCE
      elseif R.hitBody then
        local nm
        for n, i in pairs(bn) do if i == R.hitBody then nm = n end end
        kind = nm and HURT_PART[nm] or 'ribs'
        side = nm and (nm:sub(1, 1) == 'l' and 'l' or (nm:sub(1, 1) == 'r' and nm ~= 'root' and 'r')) or nil
      else
        local r_ = math.random()
        kind = r_ < 0.4 and 'leg' or (r_ < 0.65 and 'belly' or (r_ < 0.85 and 'head' or 'arm'))
      end
      side = side or R.hurtSide or (math.random() < 0.5 and 'l' or 'r')
      R.hurtSpot = { kind = kind, side = side }
      log(string.format('ragdoll %s: hurt - holding his %s (%s)', tostring(R.id), kind == 'belly' and 'stomach' or kind, side == 'l' and 'left' or 'right'))
      return R.hurtSpot
    end
    function R.hurtSpotNow(P, y_)
      local sp = R.hurtSpotPick()
      local other = sp.side == 'l' and 'r' or 'l'
      local L_ = sp.side == 'l' and 'Left' or 'Right'
      local hands = {}
      local function onBody(pt, out_, r) return pt + vnz(out_) * r end
      local axis = vnz(P.Head - P.Hips)
      local function offAxis(pt)
        local d = pt - P.Hips
        local n = d - axis * vdot(d, axis)
        if vlen(n) < 0.03 then n = vcross(axis, V(0, 0, 1)) end
        return n
      end
      if sp.kind == 'head' then
        -- (both hands to his head, each side of it)
        local x_ = vnz(P.LeftArm - P.RightArm)
        hands[1] = { side = 'l', T = P.Head + x_ * 0.13 + axis * 0.02, k = 1.2 }
        hands[2] = { side = 'r', T = P.Head - x_ * 0.13 + axis * 0.02, k = 1.2 }
      elseif sp.kind == 'arm' then
        -- (the other hand on that elbow / forearm)
        local e = P[L_ .. 'ForeArm']
        local m = e + (P[L_ .. 'Hand'] - e) * 0.25
        hands[1] = { side = other, T = onBody(m, offAxis(m), 0.06), k = 1.8 }
      elseif sp.kind == 'leg' then
        -- (a hand - both, if it's bad - on that knee / thigh)
        local kn = P[L_ .. 'Leg']
        local th = P[L_ .. 'UpLeg'] + (kn - P[L_ .. 'UpLeg']) * 0.7
        hands[1] = { side = sp.side, T = onBody(th, offAxis(th), 0.09) }
        if R.hurtSev > 0.5 then hands[2] = { side = other, T = onBody(kn, offAxis(kn), 0.08) } end
      elseif sp.kind == 'ribs' then
        local c = P.Hips + (P.Spine2 - P.Hips) * 0.85
        local x_ = vnz(P.LeftArm - P.RightArm) * (SD[sp.side] or 1)
        local pt = c + x_ * 0.12
        hands[1] = { side = other, T = onBody(pt, x_ - axis * 0.2, C.WOUND_OUT * 0.6) }
        hands[2] = { side = sp.side, T = onBody(c + x_ * 0.05, -y_, C.WOUND_OUT * 0.8), k = 0.8 }
      else
        -- (his stomach: both hands on it)
        local c = P.Hips + (P.Spine2 - P.Hips) * 0.35
        local f_ = -y_
        local x_ = vnz(P.LeftArm - P.RightArm)
        hands[1] = { side = 'l', T = onBody(c + x_ * 0.06, f_, C.WOUND_OUT) }
        hands[2] = { side = 'r', T = onBody(c - x_ * 0.06, f_, C.WOUND_OUT) }
      end
      return { kind = sp.kind, side = sp.side, hands = hands }
    end

    -- HURT ON THE GROUND: t into it, of T
    function R.hurtAct(P, x, y, u, Wf, h, t, T)
      local k = R.hurtSev * clamp((T - t) / (0.3 * T), 0, 1)        -- (easing off toward the end)
      local w_ = 2 * pi * 0.35
      local fwd = -y
      local down = vdot(fwd, V(0, 0, 1))                            -- (his front: -1 face down, +1 face up)
      -- (knees drawn up, one then the other)
      for _, side in ipairs({ 'l', 'r' }) do
        local a = w_ * t + (side == 'r' and pi or 0)
        R.limbDir(P, side == 'l' and 'LeftUpLeg' or 'RightUpLeg', vnz(Wf({ 0.1 * SD[side], -0.35 - 0.3 * (0.5 + 0.5 * sin(a)) * k, -0.85 })),
          vnz(Wf({ 0.0, 0.45 + 0.3 * k, -0.8 })), (0.6 + 0.6 * k) * C.HURT_LEG_K)
      end
      -- (rolling slowly side to side - his own trunk)
      local th, rt = body('thorax'), body('root')
      local tq = u * (C.HURT_ROLL * k * sin(w_ * 0.8 * t))
      addT(th, tq, 0.5); addT(rt, tq, 0.5)
      -- (pushing himself up: once, and again if it's a long one)
      local g0 = gz()
      local pushing = (t > 1.0 and t < 2.0) or (T > 4.5 and t > 2.9 and t < 3.8)
      -- (where it hurts - what the car hit first, else what a hard landing would hurt): his hands to it
      local spot = R.hurtSpotNow(P, y)
      local held = {}
      for _, hd in ipairs(spot.hands) do held[hd.side] = hd end
      for _, side in ipairs({ 'l', 'r' }) do
        local A = side == 'l' and 'LeftArm' or 'RightArm'
        local hd = held[side]
        -- (pushing up: his free hands - both, face down, unless it's his head he's holding)
        if pushing and (not hd or (down < -0.3 and spot.kind ~= 'head')) then
          -- (hands flat under his shoulders, the arms straightening - his chest comes up)
          local T_ = P[A] + V(0, 0, -0.95 * (R.uArmL + R.fArmL)) + vh(fwd) * 0.1   -- (aimed through the ground: the arm straightens)
          R.reach(P, x, y, u, side, T_, C.HURT_PUSH_STR * (0.5 + 0.5 * k))
        elseif hd then
          R.reach(P, x, y, u, side, hd.T, C.WOUND_STR * (hd.k or 1))
        elseif spot.kind == 'arm' and spot.side == side then
          -- (the hurt arm held in against him)
          R.limbDir(P, A, vnz(Wf({ 0.1 * SD[side], -0.3, -0.95 })), vnz(Wf({ -0.75 * SD[side], -0.65, 0.1 })), 1.4)
        else
          R.limbDir(P, A, vnz(Wf({ 0.6 * SD[side], -0.3, -0.6 })), vnz(Wf({ 0.3 * SD[side], -0.6, -0.4 })), 0.5)
        end
      end
      -- (a hurt leg: that knee drawn up further toward the hands)
      if spot.kind == 'leg' then
        local sd = spot.side
        R.limbDir(P, sd == 'l' and 'LeftUpLeg' or 'RightUpLeg', vnz(Wf({ 0.1 * SD[sd], -0.75, -0.55 })), vnz(Wf({ 0.0, 0.7, -0.6 })), (1.0 + 0.6 * k) * C.HURT_LEG_K)
      end
      if pushing then
        if down < -0.3 then
          drive(th, rt, u, vnz(u * cos(0.3) + y * sin(0.3)), inert.thorax, 1.5 * k + 0.5, C.MUSC_TMAX.spine, ZERO)   -- (chest up off the ground)
        elseif down > 0.3 then
          drive(th, rt, u, vnz(u * cos(0.6) + fwd * sin(0.6)), inert.thorax, 2.5 * k + 0.5, C.MUSC_TMAX.spine, ZERO)  -- (trying to sit up)
        end
      end
      R.clavHold(P, x, y, u, 0.6)
      if pushing and down < -0.3 then
        R.headTo(P, Wf, { 0.1 * sin(0.7 * t), 0.3, 0.95 }, 1.5)                  -- (face down, pushing: head up, looking ahead)
      else
        R.headTo(P, Wf, { 0.15 * sin(0.7 * t), -0.35 - 0.2 * k, 0.9 }, 0.8 + 0.6 * k)
      end
    end

    function R.fallBehaviour(P, x, y, u, Wf, h, msg, tgt)
      R.woundArm = nil
      R.braceW = 0.0
      -- (settling into a get-up's first pose: just that pose, driven firmly)
      if msg.settle then R.strScale = 1.0; R.coreK = msg.settleWhole and 1.0 or C.SETTLE_CORE_K; R.useAirTgt = false; say('settle'); return false end
      -- (in the water: afloat - arms and legs slowly paddling, his head up)
      if R.waterZ and min(P.Spine2[3], P.Hips[3]) < R.waterZ + 0.6 then
        say('float')
        local ph = 2 * pi * 0.5 * R.t
        for _, side in ipairs({ 'l', 'r' }) do
          local a_ = ph + (side == 'l' and 0 or pi)
          R.limbDir(P, side == 'l' and 'LeftArm' or 'RightArm', vnz(Wf({ 0.7 * SD[side], -0.3 + 0.25 * sin(a_), -0.3 })), vnz(Wf({ 0.4 * SD[side], -0.7, 0.0 })), 0.6)
          R.limbDir(P, side == 'l' and 'LeftUpLeg' or 'RightUpLeg', vnz(Wf({ 0.1 * SD[side], -0.15 * sin(a_ * 0.8), -0.95 })), vnz(Wf({ 0.0, 0.3, -0.9 })), 0.5)
        end
        R.clavHold(P, x, y, u, 0.5)
        R.headTo(P, Wf, { 0, -0.3, 0.95 }, 1.0)
        return true
      end
      R.lastH = h
      local tw, tc, part = R.contacts()
      if R.hurtJolt and R.hitBody and not R.hurtSpot then
        local bx, by, bz = W.bodyFrame(R.hitBody)
        R.hurtSide = vdot(V(bx, by, bz) - P.Spine2, x) > 0 and 'l' or 'r'
      end
      if tc and R.hitT == nil then R.hitT = R.t end
      if tc and R.hitBody == nil and part ~= nil and not R.hurtJolt then
        R.hitBody = part
        local bx, by, bz = W.bodyFrame(part)
        R.hurtSide = vdot(V(bx, by, bz) - P.Spine2, x) > 0 and 'l' or 'r'
      end
      -- (a hard landing: how hurt it makes him - his speed coming down as he meets the ground)
      if tw and R.airT > 0.25 and R.fallVz then
        local s_ = clamp((-R.fallVz - C.HURT_LAND[1]) / (C.HURT_LAND[2] - C.HURT_LAND[1]), 0, 1)
        if s_ > R.hurtSev then R.hurtSev = s_; R.hurtSide = R.hurtSide or 'r' end
        -- (a hard one: a moment lying where he landed - no catching himself / covering up as his legs move)
        if s_ > 0.3 then R.calmUntil = R.t + C.LAND_CALM_T end
      end
      R.airT = (not tw) and (R.airT + h) or 0.0
      if not tw then R.fallVz = rootVel()[3] end
      R.groundAnyT = R.touchAny and 0.0 or ((R.groundAnyT or 9.0) + h)
      local onGround = R.groundAnyT < 0.2
      local rv = rootVel()
      local spd = vlen(rv); local vhs = vlen(vh(rv))
      local spin = vlen(omega(body('thorax')))
      if spd < 0.6 and tw then R.slowT = R.slowT + h else R.slowT = 0.0 end
      R.behT = R.behT + h
      if R.hitT ~= nil and R.t - R.hitT < C.HIT_LIMP_T then
        say('limp'); R.clavHold(P, x, y, u, 0.3); return true
      end
      R.predK = R.predK + 1
      if R.predK % 3 == 1 or R.pred == false then R.pred = R.predict(P, u, y) or nil end
      local pr = R.pred
      if pr and R.predK % 3 ~= 1 then
        local c2 = {}
        for k, v in pairs(pr) do c2[k] = v end
        c2.t = max(0.0, pr.t - h)
        pr = c2
      end
      local sinceHit = R.hitT ~= nil and (R.t - R.hitT) or 9.0
      local airborne = R.airT > C.AIR_T
      local falling = rv[3] < -1.0
      -- writhing, just after the hit
      if sinceHit < C.HIT_LIMP_T + C.WRITHE_T and not (pr and pr.t < 0.25) then
        say('writhe')
        local ph = 2 * pi * C.WRITHE_HZ * R.t
        for _, side in ipairs({ 'l', 'r' }) do
          local a_ = ph + (side == 'l' and 0 or pi)
          local ud = vnz(Wf({ 0.6 * SD[side], -0.6 * cos(a_), 0.5 * sin(a_) }))
          local ld = vnz(ud * 0.4 + Wf({ 0.0, -0.55, 0.6 }))
          R.limbDir(P, side == 'l' and 'LeftArm' or 'RightArm', ud, ld, C.WRITHE_STR)
        end
        for _, side in ipairs({ 'l', 'r' }) do
          local a_ = ph * 0.8 + (side == 'l' and 0 or pi)
          R.limbDir(P, side == 'l' and 'LeftUpLeg' or 'RightUpLeg', vnz(Wf({ 0.12 * SD[side], -0.45 - 0.3 * sin(a_), -0.8 })), vnz(Wf({ 0.0, 0.5 + 0.3 * cos(a_), -0.75 })), C.WRITHE_STR * 0.8)
        end
        R.clavHold(P, x, y, u, 1.0); R.headTo(P, Wf, { 0, -0.2, 1 }, 1.2)
        return true
      end
      R.strScale = 1.0
      -- the high fall: a long way down, the landing not near yet
      local readying = R.beh == 'land' or R.beh == 'catch' or R.beh == 'catchside' or R.beh == 'twist'
      if C.HF_HZ and airborne and not readying and R.airT > C.HF_START and rv[3] < -0.8 and not (pr and pr.t < C.HF_BRACE_T) and not (R.waterZ and P.Hips[3] < R.waterZ + 1.5) then
        R.coreK = C.AIR_CORE_K
        R.airTurb(h, rv, x, y, u, P)
        if C.AIR_SEQ then return R.airAct(P, x, y, u, Wf, h, rv, pr, spin) end
        say('highfall'); R.highFall(P, x, y, u, Wf, h, rv, pr); return true
      end
      R.coreK, R.useAirTgt = 1.0, false
      if R.air and not airborne and not R.air.fromHit then R.air = nil end
      if C.CAR_NEW and R.hitT ~= nil and tc and R.carMoving(msg) and sinceHit > C.HIT_LIMP_T then
        say('ride')
        R.strScale = C.RIDE_STR
        return false
      end
      -- hurt on the ground (a hard hit / landing): a while before he'll get up
      -- (once started, kept while his trunk's lifted off the ground pushing up - not swapped for 'tumbling' each frame)
      -- (kept through a moment off the ground - his own pushing up, a knee drawn up - not dropped for
      -- catching himself / covering up each time: the bouncing about after a hard landing)
      local calm = R.calmUntil and R.t < R.calmUntil and spd < C.LAND_CALM_V
      if R.hurtOn and R.hurtSev > 0.08 and (tw or (R.hurtT0 and R.airT < 1.0)) then
        local T = C.HURT_T[1] + (C.HURT_T[2] - C.HURT_T[1]) * R.hurtSev
        if not R.hurtT0 and R.slowT > 0.3 then R.hurtT0 = R.t end
        if R.hurtT0 and spd > 2.5 then R.hurtT0 = nil end           -- (moving off again: not yet)
        if R.hurtT0 and R.t - R.hurtT0 < T then
          say('hurt'); R.hurtAct(P, x, y, u, Wf, h, R.t - R.hurtT0, T); return true
        end
      end
      -- thrown through the air by a car: the same panicked run of poses (no calm start), till the landing's near
      -- (and on along the ground after it - sliding, rolling, bouncing - while he's still going fast)
      local thrownAir = airborne and R.airT > 0.15 and not (pr and pr.t < 0.35)
      local thrownGround = (not airborne) and spd > C.THROWN_V
      if C.AIR_SEQ and R.hitT ~= nil and (thrownAir or thrownGround) and not (R.waterZ and P.Hips[3] < R.waterZ + 1.5) then
        R.coreK = thrownAir and C.AIR_CORE_K or 1.0
        if thrownAir then R.airTurb(h, rv, x, y, u, P) end
        if R.air then R.air.fromHit = true else R.air = { mode = nil, t = 0, T = 0, n = 0, fromHit = true } end
        R.air.ground = not airborne
        return R.airAct(P, x, y, u, Wf, h, rv, pr, spin)
      end
      local fast = vhs > C.TUCK_V and (airborne or onGround) and (R.hitT ~= nil or spin > C.PROTECT_SPIN)
      local holdTuck = R.beh == 'tuck' and vhs > C.ROLL_V and R.behT < 3.0
      if fast or holdTuck then
        say('tuck')
        R.tuck(P, x, y, u, Wf)
        if onGround or (pr and pr.t < 0.2) then R.rolling(rv, h) end
        return true
      end
      local tilt = math.deg(acos(clamp(u[3], -1, 1)))
      if pr and pr.t < C.ANTIC_T and (airborne or falling or tilt > 30) and not calm then
        local k = pr.kind
        if k == 'back' and vdot(-y, UPZ) < 0.25 then k = 'front' end
        if k == 'feet' and u[3] < 0.6 then k = vdot(-y, UPZ) < 0.25 and 'front' or 'back' end
        local plan = R.plan
        if plan == 'feet' and u[3] < 0.6 then plan = nil; R.plan = nil end
        if plan == nil or not (R.beh == 'land' or R.beh == 'catch' or R.beh == 'catchside' or R.beh == 'twist') then
          R.plan, R.planAlt = k, 0.0
        elseif k ~= plan then
          R.planAlt = R.planAlt + h
          if R.planAlt > C.PLAN_CHANGE_T then R.plan, R.planAlt = k, 0.0 end
        else
          R.planAlt = 0.0
        end
        k = R.plan
        local c2 = {}
        for kk, v in pairs(pr) do c2[kk] = v end
        c2.kind = k
        pr = c2
        if k == 'feet' then say('land'); R.landFeet(P, x, y, u, Wf, pr); return true end
        if k == 'back' then say('twist'); R.twist(P, x, y, u, Wf, pr); return true end
        if k == 'side' then say('catchside'); R.catchFall(P, x, y, u, Wf, pr, true); return true end
        say('catch'); R.catchFall(P, x, y, u, Wf, pr, false); return true
      end
      if not calm and ((onGround and (spin > C.PROTECT_SPIN or spd > C.PROTECT_V) and tilt > 50) or (R.beh == 'protect' and R.behT < C.BEH_HOLD)) then
        say('protect')
        for _, side in ipairs({ 'l', 'r' }) do R.reach(P, x, y, u, side, guard(P, x, y, u, side, 0.06), C.PROTECT_STR) end
        for _, side in ipairs({ 'l', 'r' }) do
          R.limbDir(P, side == 'l' and 'LeftUpLeg' or 'RightUpLeg', vnz(Wf({ 0.1 * SD[side], -0.6, -0.75 })), vnz(Wf({ 0.0, 0.45, -0.85 })), 1.2)
        end
        R.headTo(P, Wf, C.TUCK_HEAD, 2.0)
        return true
      end
      if tw and R.slowT > 0.2 and R.slowT < C.WOUND_T + 0.2 and R.hitBody ~= nil then
        say('wound')
        local bx, by, bz = W.bodyFrame(R.hitBody)
        local hp = V(bx, by, bz)
        local side = vdot(hp - P.Spine2, x) > 0 and 'l' or 'r'
        local other = side == 'l' and 'r' or 'l'
        local a_, b_ = P.Hips, P.Head
        local ab = b_ - a_
        local tt_ = clamp(vdot(hp - a_, ab) / max(1e-6, vdot(ab, ab)), 0, 1)
        local nrm = hp - (a_ + ab * tt_)
        if vlen(nrm) < 0.05 then nrm = x * (other == 'l' and 1 or -1) end
        R.reach(P, x, y, u, other, hp + vnz(nrm) * C.WOUND_OUT, C.WOUND_STR)
        R.woundArm = other
        return false
      end
      say('pose')
      return false
    end

    ---------------------------------------------------------------------------
    -- the helper and the stagger
    ---------------------------------------------------------------------------
    function R.assist(P, u, k, dip)
      local rt, th = body('root'), body('thorax')
      local hp = P.Hips[3] - gz()
      local v = rootVel()
      local fz = R.mass * 9.81 * C.BAL_ASSIST_UP + C.BAL_ASSIST_KP * (R.hip0 - dip - hp) - C.BAL_ASSIST_KD * v[3]
      fz = clamp(fz, 0, R.mass * 9.81 * 1.6)
      local F = V(-C.BAL_ASSIST_DRAG * v[1], -C.BAL_ASSIST_DRAG * v[2], fz) * k
      if R.centreTo then
        F[1] = F[1] + (R.centreTo[1] - R.comNow[1]) * C.BAL_ASSIST_CENTRE * k
        F[2] = F[2] + (R.centreTo[2] - R.comNow[2]) * C.BAL_ASSIST_CENTRE * k
      end
      addF(rt, F)
      local want = R.leanUp or R.up0
      local ax = vcross(u, want); local sn = vlen(ax)
      local ang = atan2(sn, vdot(u, want))
      local e = sn > 1e-6 and ax / sn or ZERO
      local w = omega(th); w = V(w[1], w[2], 0)
      local tau = (e * (C.BAL_ASSIST_UPRIGHT[1] * ang) - w * C.BAL_ASSIST_UPRIGHT[2]) * k
      addT(th, tau, 0.5)
      addT(rt, tau, 0.5)
    end
    function R.stepTarget(sw, cp, feet, x)
      local st = sw == 'l' and 'r' or 'l'
      local side = sw == 'l' and 1 or -1
      local xh = vnz(V(x[1], x[2], 0))
      local tgt = cp + xh * (0.07 * side)
      local lat = vdot(vh(tgt - feet[st]), xh) * side
      if lat < 0.13 then tgt = tgt + xh * (side * (0.13 - lat)) end
      local dv = vh(tgt - feet[st])
      local L = vlen(dv)
      if L > C.BAL_STEP_MAX then tgt = vh(feet[st]) + dv * (C.BAL_STEP_MAX / L) end
      return vh(tgt)
    end
    function R.giveUp(why)
      R.mode = 'fall'
      R.standing = false
      R.assistK = R.balK
      R.downLog = why
      log(string.format('ragdoll %s: %s at %.2f s after %d step(s) - falling', tostring(R.id), why, R.t, R.bal.steps))
    end

    -- (the nearest point of a car's box to P)
    function R.boxPoint(c, P)
      local q = c.q
      local lx, ly, lz = W.qrotT(q[1], q[2], q[3], q[4], P[1] - c.p[1], P[2] - c.p[2], P[3] - c.p[3])
      local hx, hy, hz = c.h[1], c.h[2], c.h[3]
      lx, ly, lz = clamp(lx, -hx, hx), clamp(ly, -hy, hy), clamp(lz, -hz, hz)
      local wx_, wy_, wz_ = W.qrot(q[1], q[2], q[3], q[4], lx, ly, lz)
      return V(c.p[1] + wx_, c.p[2] + wy_, c.p[3] + wz_)
    end
    -- (a car against him and moving: it, and its nearest point to his chest)
    function R.pushingCar(P, still, range)
      local best, bd, bp = nil, range or 0.35, nil
      for _, c in ipairs(W.cars) do
        local cs = sqrt(c.v[1] * c.v[1] + c.v[2] * c.v[2])
        if cs > 0.2 or still then
          for _, nm in ipairs({ 'Spine2', 'Hips', 'LeftLeg', 'RightLeg' }) do
            local q = R.boxPoint(c, P[nm])
            local d = vlen(q - P[nm]) - (PT_R[nm] or 0.06)
            if d < bd then best, bd, bp = c, d, R.boxPoint(c, P.Spine2) end
          end
        end
      end
      return best, bp
    end

    function R.balance(P, x, y, u, Wf, h, msg)
      local b = R.bal
      b.t = b.t + h
      local g0 = gz()
      local rt = body('root')
      local wh = W.whole()
      local cv = V(wh.vel[1], wh.vel[2], wh.vel[3])
      local rv = rootVel()
      local feet = { l = P.LeftFoot, r = P.RightFoot }
      local x0 = R.x0; local fwd0 = vcross(x0, V(0, 0, 1))
      if R.mode == 'flinch' then
        if R.carTouch() then
          log(string.format('ragdoll %s: the car hit him while he flinched (%.2f s)', tostring(R.id), R.t))
          R.mode = 'fall'; R.assistK = 0.0; R.balK = 0.0
          return
        end
        if b.t > C.FLINCH_T then
          local tilt0 = math.deg(acos(clamp(u[3], -1, 1)))
          if tilt0 < 22 and vlen(vh(rv)) < 1.0 then
            R.mode = 'balance'; R.standing = true
            log(string.format('ragdoll %s: the car missed him - straight back to walking', tostring(R.id)))
            return
          end
          R.mode = 'balance'
          log(string.format('ragdoll %s: the car missed him - catching his balance', tostring(R.id)))
        end
      end
      -- (pushed by a slow car: while it's against him, the stagger goes along with it - no running out of time
      -- or steps; it stops / goes: he catches his balance as after any shove)
      R.pushCar, R.pushPt = nil, nil
      if R.carPush then
        -- (as far as 0.6 m: it's on its way into him - he goes with it from the start)
        local car, pt = R.pushingCar(P, true, 0.6)
        if car then
          R.pushT = 0
          R.pushCar, R.pushPt = car, pt
          R.pushV = sqrt(car.v[1] * car.v[1] + car.v[2] * car.v[2])
          -- (his stagger going along with the car - slowing as it slows)
          if b.g then
            b.gv = b.gv + (V(car.v[1], car.v[2], 0) - b.gv) * min(1, h * 5)
          end
          b.t = min(b.t, 1.0); b.steps = min(b.steps, 2)
        else
          R.pushT = R.pushT + h
          if R.pushT > 0.5 then R.carPush = nil end
        end
      end
      if b.g == nil then
        b.g = vh(P.Hips); b.gv = vh(R.startV)
        b.gf = { l = V(feet.l[1], feet.l[2], g0 + R.ankleH), r = V(feet.r[1], feet.r[2], g0 + R.ankleH) }
      end
      local sp = vlen(b.gv)
      if sp > 1e-6 and not R.pushCar then        -- (against the car: it sets his pace)
        local ns = max(0.0, sp - C.BAL_DECEL * h)
        b.gv = b.gv * (ns / sp); sp = ns
      end
      b.g = b.g + b.gv * h
      local hipH = R.hip0 - 0.04 - C.BAL_DIP * min(1.0, sp / 1.5) - (R.mode == 'flinch' and C.FLINCH_DIP or 0.0)
      local g3 = V(b.g[1], b.g[2], g0 + hipH)
      local cp = b.g + b.gv * (sqrt(hipH / 9.81) * C.BAL_CP_K)
      local gf = b.gf
      local sw = b.swing
      -- (pushed along by the car: stepping back out of its way - the foot it's catching up with, once it's
      -- fallen behind him)
      if sw == nil and b.cool <= 0 and R.mode == 'balance' and R.pushCar and sp > 0.2 then
        local cd = b.gv / sp
        local bl, br_ = vdot(vh(gf.l) - b.g, cd), vdot(vh(gf.r) - b.g, cd)
        local s_ = bl < br_ and 'l' or 'r'
        if min(bl, br_) < -C.PUSH_STEP_BEHIND then
          sw = { foot = s_, from = gf[s_] * 1, to = gf[s_] * 1, t = 0.0 }
          b.swing = sw
        end
      end
      if sw == nil and b.cool <= 0 and R.mode == 'balance' then
        local a2, b2 = vh(gf.l), vh(gf.r)
        local ab = b2 - a2
        local tt = clamp(vdot(cp - a2, ab) / max(1e-6, vdot(ab, ab)), 0, 1)
        local out = vlen(cp - (a2 + ab * tt))
        if out > C.BAL_STEP_AT then
          local lat = vdot(cp - b.g, x0)
          local s_
          if lat > 0.05 then s_ = 'l' elseif lat < -0.05 then s_ = 'r'
          else s_ = vlen(cp - vh(gf.l)) > vlen(cp - vh(gf.r)) and 'l' or 'r' end
          sw = { foot = s_, from = gf[s_] * 1, to = gf[s_] * 1, t = 0.0 }
          b.swing = sw
          b.steps = b.steps + 1
        end
      end
      local ank = { l = gf.l * 1, r = gf.r * 1 }
      if sw then
        sw.t = sw.t + h
        local q = min(1.0, sw.t / C.BAL_STEP_T)
        if q < 0.75 then
          local tg = R.stepTarget(sw.foot, cp, gf, x0)
          sw.to = V(tg[1], tg[2], g0 + R.ankleH)
        end
        local sq = q * q * (3 - 2 * q)
        local pos = sw.from * (1 - sq) + sw.to * sq
        pos[3] = g0 + R.ankleH + C.BAL_STEP_LIFT * sin(pi * q)
        ank[sw.foot] = pos
        if q >= 1.0 then
          gf[sw.foot] = sw.to * 1
          b.swing = nil; sw = nil
          b.cool = 0.04
        end
      end
      b.cool = b.cool - h
      local lean = vnz(V(0, 0, 1) + V(b.gv[1], b.gv[2], 0) * C.BAL_LEAN)
      if R.mode == 'flinch' and b.away then
        local a_ = math.rad(C.FLINCH_LEAN)
        lean = vnz(V(0, 0, cos(a_)) + V(b.away[1], b.away[2], 0) * sin(a_))
      end
      if R.pushPt then lean = vnz(lean + vnz(vh(R.pushPt - P.Hips)) * (C.PUSH_LEAN * min(1, (R.pushV or 0) / 1.0))) end      -- (leaning into the car - as it pushes)
      R.leanUp = vnz(lean + (R.up0 - V(0, 0, 1)))
      local err = vlen(vh(P.Hips - g3))
      local tilt = math.deg(acos(clamp(u[3], -1, 1)))
      if tilt > C.BAL_GIVEUP_TILT then return R.giveUp(string.format('leaning too far (%.0f deg)', tilt)) end
      if err > C.BAL_GIVEUP_ERR then return R.giveUp(string.format('held back from his stagger (%.2f m)', err)) end
      if (P.Hips[3] - g0) < C.BAL_GIVEUP_HIPS * R.hip0 then return R.giveUp('legs gave way') end
      if b.steps > C.BAL_GIVEUP_STEPS then return R.giveUp('too many steps') end
      if b.t > C.BAL_GIVEUP_T then return R.giveUp('could not settle') end
      R.balK = 1.0
      local k = R.balK
      local Fh = vh(g3 - P.Hips) * C.BAL_TRACK_KP + (b.gv - vh(rv)) * C.BAL_TRACK_KD
      addF(rt, Fh, k)
      local sink = g3[3] - P.Hips[3]
      if sink > 0 then addF(rt, V(0, 0, min(R.mass * 9.81 * 0.5, C.BAL_SINK_KP * sink - C.BAL_SINK_KD * min(0.0, rv[3]))), k) end
      local want = R.leanUp
      local ax = vcross(u, want); local sn = vlen(ax); local ang = atan2(sn, vdot(u, want))
      local e = sn > 1e-6 and ax / sn or ZERO
      local th = body('thorax')
      local w = omega(th)
      local tau = (e * (C.BAL_ASSIST_UPRIGHT[1] * ang) - V(w[1], w[2], 0) * C.BAL_ASSIST_UPRIGHT[2]) * k
      local xn = vnz(V(x[1], x[2], 0)); local yawErr = atan2(vcross(xn, x0)[3], vdot(xn, x0))
      tau[3] = tau[3] + (220.0 * yawErr - 30.0 * omega(rt)[3]) * k
      addT(th, tau, 0.5)
      addT(rt, tau, 0.5)
      local planted = {}
      for _, s in ipairs({ 'l', 'r' }) do if not (sw and sw.foot == s) then planted[#planted + 1] = s end end
      local fz = R.mass * 9.81 * C.BAL_LEG_SUPPORT + C.BAL_LEG_KP * (g3[3] - P.Hips[3]) - C.BAL_LEG_KD * rv[3]
      fz = clamp(fz, 0, R.mass * 9.81 * 1.8)
      for _, s in ipairs(planted) do R.legPush(s, feet[s], V(0, 0, fz / #planted)) end
      if sw then
        local q = min(1.0, sw.t / C.BAL_STEP_T)
        local s = sw.foot
        local lift = C.BAL_LIFT_F * max(0.0, 1.0 - q / 0.6)
        local toward = (ank[s] - feet[s]) * C.BAL_SWING_KP
        R.legPush(s, feet[s], -V(toward[1], toward[2], toward[3] + lift))
      end
      for _, Lb in ipairs(LIMBS) do
        local a, mid, e_, up, lo, par, kind = Lb[1], Lb[2], Lb[3], Lb[4], Lb[5], Lb[6], Lb[7]
        local cu = vnz(P[mid] - P[a]); local cl = vnz(P[e_] - P[mid])
        if kind == 'leg' then
          local s = a:sub(1, 4) == 'Left' and 'l' or 'r'
          local swinging = sw and sw.foot == s
          local tdir, sdir = R.legIK(P[a], ank[s], R.thighL, R.shinL, fwd0)
          local strg = swinging and C.BAL_SWING_STR or C.BAL_LEG_STR
          local Iu, Il
          if swinging then
            local q_ = min(1.0, sw.t / C.BAL_STEP_T)
            local kk = 1.0 - min(1.0, q_ / 0.6)
            Iu = inert[up] + R.mass * C.BAL_SWING_I * kk
            Il = inert[lo] + R.mass * C.BAL_SWING_I * 0.6 * kk
          else
            Iu, Il = R.mass * C.BAL_STANCE_I, R.mass * C.BAL_STANCE_I * 0.8
          end
          drive(body(up), body(par), cu, tdir, Iu, strg, C.MUSC_TMAX[kind], cu)
          drive(body(lo), body(up), cl, sdir, Il, strg, C.MUSC_TMAX.knee, cl)
          local toe = P[s == 'l' and 'LeftToeBase' or 'RightToeBase']
          local cf = vnz(toe - P[e_])
          local hz = vnz(V(cf[1], cf[2], 0))
          local flat = vnz(hz * cos(R.footSlope) - V(0, 0, sin(R.footSlope)))
          if swinging then flat = vnz(hz) end
          local ft = s == 'l' and 'lfoot' or 'rfoot'
          drive(body(ft), body(lo), cf, flat, swinging and inert[ft] or R.mass * C.BAL_STANCE_I * 0.5,
                swinging and C.BAL_SWING_STR or C.BAL_ANKLE_STR, C.MUSC_TMAX.ankle, cl)
        else
          local sd_ = a:sub(1, 4) == 'Left' and 'l' or 'r'
          local onCar = R.pushCar and vdot(vnz(vh(R.pushPt - P.Hips)), vnz(vh(-y))) > -0.2
          if R.mode == 'flinch' then
            local T = P.Head + vnz(-y) * 0.28 + x * (sd_ == 'l' and 0.11 or -0.11) - u * 0.05
            R.reach(P, x, y, u, sd_, T, 2.5)
          elseif onCar then
            -- (hands on the car: each to the nearest point of it to that shoulder, a little out to its side)
            local S = P[a] + x * (sd_ == 'l' and 0.12 or -0.12)
            local T = R.boxPoint(R.pushCar, S)
            R.reach(P, x, y, u, sd_, T, C.PUSH_REACH_STR)
          else
            local sd = a:sub(1, 4) == 'Left' and 1 or -1
            local gv3 = V(b.gv[1], b.gv[2], 0)
            local uw = vnz(Wf({ 0.8 * sd, -0.15, -0.55 }) - gv3 * 0.25)
            local lw = vnz(Wf({ 0.55 * sd, -0.45, -0.7 }) - gv3 * 0.2)
            drive(body(up), body(par), cu, uw, inert[up], C.BAL_ARM_STR, C.MUSC_TMAX.arm, cu)
            drive(body(lo), body(up), cl, lw, inert[lo], C.BAL_ARM_STR, C.MUSC_TMAX.elbow, cl)
          end
        end
      end
      if R.mode ~= 'flinch' then R.clavHold(P, x, y, u, 1.0) end
      local ch = vnz(P.Head - P.Spine2)
      local hv = R.mode == 'flinch' and { 0, -0.35, 0.94 } or { 0, 0.05, 1 }
      drive(body('head'), body('thorax'), ch, vnz(Wf(hv)), inert.head, 1.5, C.MUSC_TMAX.neck, ch)
      if R.mode == 'balance' and sw == nil and sp < 0.05 and vlen(vh(cv)) < C.BAL_STAND_V and b.t > 0.4 then
        b.still = b.still + h
        if b.still > C.BAL_STAND_T and not R.standing then
          R.standing = true
          log(string.format('ragdoll %s: caught himself - standing after %d step(s), %.2f s', tostring(R.id), b.steps, R.t))
        end
      else
        b.still = 0.0
      end
    end

    ---------------------------------------------------------------------------
    -- the muscles, each update
    ---------------------------------------------------------------------------
    function R.muscles(tgt, msg, h)
      local P = ptsNow()
      local x = (P.LeftUpLeg - P.RightUpLeg) + (P.LeftArm - P.RightArm)
      x = x / max(1e-6, vlen(x))
      local u = P.Spine2 - P.Hips; u = u - x * vdot(u, x); u = u / max(1e-6, vlen(u))
      local y = vcross(u, x)
      local function Wf(v) return x * v[1] + y * v[2] + u * v[3] end
      if R.mode ~= 'fall' then
        R.balance(P, x, y, u, Wf, h, msg)
        if R.mode ~= 'fall' then return end
      end
      R.assistK = max(0.0, R.assistK - h / 0.3)
      if R.assistK > 0 then R.assist(P, u, R.assistK, 0.0) end
      local st = msg.str or { 1, 1, 1, 1 }
      R.airTgtNow = msg.airTgt
      if R.fallBehaviour(P, x, y, u, Wf, h, msg, tgt) then return end
      if R.useAirTgt and msg.airTgt and next(msg.airTgt) ~= nil then tgt = msg.airTgt; if msg.airStr then st = msg.airStr end end
      if not tgt or next(tgt) == nil then return end
      local k_ = (R.strScale or 1.0) * (R.slowT > C.REST_RELAX_T and C.REST_RELAX or 1.0)
      st = { st[1] * k_, st[2] * k_, st[3] * k_, st[4] * k_ }
      for _, Lb in ipairs(LIMBS) do
        local a, mid, e, up, lo, par, kind = Lb[1], Lb[2], Lb[3], Lb[4], Lb[5], Lb[6], Lb[7]
        local dd = tgt[a]
        if dd then
          local s = kind == 'arm' and st[3] or st[4]
          local uw, lw = vnz(Wf({ dd[1], dd[2], dd[3] })), vnz(Wf({ dd[4], dd[5], dd[6] }))
          local skip = false
          if kind == 'arm' then
            local sd_ = a:sub(1, 4) == 'Left' and 'l' or 'r'
            if R.woundArm == sd_ then skip = true
            else
              local g = R.give[sd_]
              local gk = g < C.GIVE_T and (C.GIVE_K + (1 - C.GIVE_K) * (g / C.GIVE_T)) or 1.0
              s = s * gk
            end
          end
          if not skip then
            local cu = vnz(P[mid] - P[a]); local cl = vnz(P[e] - P[mid])
            drive(body(up), body(par), cu, uw, inert[up], s, C.MUSC_TMAX[kind], cu)
            local c = vdot(uw, cu); local axv = vcross(uw, cu); local sn = vlen(axv)
            if sn > 1e-6 then
              axv = axv / sn; local th = atan2(sn, c)
              lw = lw * cos(th) + vcross(axv, lw) * sin(th) + axv * (vdot(axv, lw) * (1 - cos(th)))
            end
            drive(body(lo), body(up), cl, vnz(lw), inert[lo], s, C.MUSC_TMAX[kind == 'arm' and 'elbow' or 'knee'], cl)
          end
        end
      end
      R.clavHold(P, x, y, u, 1.0)
      local hd = tgt.head
      if hd then
        local hv = V(hd[1], hd[2], hd[3])
        local tti = msg.tti
        local w = 0.0
        if tti ~= nil and msg.fly and tti < C.TUCK_TTI then w = 1 - max(0.0, tti) / C.TUCK_TTI end
        if w > 0 then local th = C.TUCK_HEAD; hv = hv * (1 - w) + V(th[1], th[2], th[3]) * w end
        local ch = vnz(P.Head - P.Spine2)
        drive(body('head'), body('thorax'), ch, vnz(Wf(hv)), inert.head, st[1], C.MUSC_TMAX.neck, ch)
      end
    end

    ---------------------------------------------------------------------------
    -- the world each frame: ground, cars
    ---------------------------------------------------------------------------
    -- the sampler (W.sampleGround): for one shape end (k, its place w in his own frame - from R.O - its radius
    -- r) its own ground: straight down from a little above it, its lean from two more rays beside it (an edge
    -- between them: taken flat); and, moving along the ground's way, a wall ahead of it (three rays: its
    -- lean). Reused while the end's hardly moved
    C.LG_STEP_UP = 0.25                  -- the ground looked for from this far above the end (higher: a wall, not floor)
    C.LG_REUSE = 0.06                    -- the end moved less than this (m) and ...
    C.LG_AGE = 0.3                       -- ... its ground younger than this (s): kept
    C.LG_SIDE = 0.12                     -- the lean's rays this far beside it (m)
    C.LG_EDGE = 0.12                     -- ... one of them this much off the middle one's: an edge there - flat
    C.LG_SLOPE = 0.58                    -- no steeper than this (tan - 30 deg)
    C.LG_WALL_V = 0.2                    -- a wall looked for only moving faster than this along the ground (m/s)
    function R.makeSampler()
      local function ray(ox, oy, oz, dx, dy, dz, len)
        local okR, t = pcall(castRayStatic, vec3(ox, oy, oz), vec3(dx, dy, dz), len)
        if okR and type(t) == 'number' and t < len - 1e-3 then return t end
        return nil
      end
      return function(k, w, r, dt, e)
        local O = R.O
        local x, y, z = w[1] + O[1], w[2] + O[2], w[3] + O[3]
        e = e or { age = 9 }
        local vx, vy = 0, 0
        if e.lx and dt > 0 then vx, vy = (x - e.lx) / dt, (y - e.ly) / dt end
        e.lx, e.ly = x, y
        e.age = e.age + dt
        local mx, my = (e.sx or 1e9) - x, (e.sy or 1e9) - y
        if mx * mx + my * my > C.LG_REUSE * C.LG_REUSE or e.age > C.LG_AGE or (e.fzW and z < e.fzW - 0.02) then
          e.sx, e.sy, e.age = x, y, 0
          local top = z + C.LG_STEP_UP
          local t = ray(x, y, top, 0, 0, -1, 40)
          local fz = t and (top - t) or (z - 1e4)
          local nx, ny, nz = 0, 0, 1
          e.edge = false
          if t then
            local t1, t2 = ray(x + C.LG_SIDE, y, top, 0, 0, -1, 40), ray(x, y + C.LG_SIDE, top, 0, 0, -1, 40)
            local t3, t4 = ray(x - C.LG_SIDE, y, top, 0, 0, -1, 40), ray(x, y - C.LG_SIDE, top, 0, 0, -1, 40)
            -- (an edge right by it - a drop or a step on any side: its corner slippery, nothing to hang on by)
            local function off(tt) return (not tt) or abs(tt - t) >= C.LG_EDGE end
            e.edge = off(t1) or off(t2) or off(t3) or off(t4)
            if t1 and t2 and abs(t1 - t) < C.LG_EDGE and abs(t2 - t) < C.LG_EDGE then
              local a, b = (t - t1) / C.LG_SIDE, (t - t2) / C.LG_SIDE
              local sl = sqrt(a * a + b * b)
              if sl > C.LG_SLOPE then a, b = a * C.LG_SLOPE / sl, b * C.LG_SLOPE / sl end
              local l = sqrt(a * a + b * b + 1)
              nx, ny, nz = -a / l, -b / l, 1 / l
            end
          end
          e.fzW = fz
          e.fx, e.fy, e.fz, e.fnx, e.fny, e.fnz = x - O[1], y - O[2], fz - O[3], nx, ny, nz
        end
        -- a wall ahead, moving along the ground
        local h = sqrt(vx * vx + vy * vy)
        local found = false
        if h > C.LG_WALL_V then
          local dx, dy = vx / h, vy / h
          local len = r + h * dt * 2 + 0.05
          local t0 = ray(x, y, z, dx, dy, 0, len)
          if t0 then
            local px, py, pz = x + dx * t0, y + dy * t0, z
            local sx, sy = -dy * 0.08, dx * 0.08
            local t1 = ray(x + sx, y + sy, z, dx, dy, 0, len + 0.2)
            local t2 = ray(x, y, z + 0.08, dx, dy, 0, len + 0.2)
            local wnx, wny, wnz = -dx, -dy, 0
            if t1 and t2 then
              local ax, ay, az = sx + dx * (t1 - t0), sy + dy * (t1 - t0), 0
              local bx, by, bz = dx * (t2 - t0), dy * (t2 - t0), 0.08
              local cx, cy, cz = ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx
              local cl = sqrt(cx * cx + cy * cy + cz * cz)
              if cl > 1e-6 then
                cx, cy, cz = cx / cl, cy / cl, cz / cl
                if cx * dx + cy * dy > 0 then cx, cy, cz = -cx, -cy, -cz end
                wnx, wny, wnz = cx, cy, cz
              end
            end
            -- (leaning up more than this: that's ground - the floor's rule has it)
            if abs(wnz) < 0.6 then
              e.wx, e.wy, e.wz, e.wnx, e.wny, e.wnz, e.wAge = px - O[1], py - O[2], pz - O[3], wnx, wny, wnz, 0
              found = true
            end
          end
        end
        if not found and e.wx then
          e.wAge = (e.wAge or 0) + dt
          local dw = (x - O[1] - e.wx) * e.wnx + (y - O[2] - e.wy) * e.wny + (z - O[3] - e.wz) * e.wnz
          if e.wAge > 0.3 or dw > r + 0.3 then e.wx = nil end
        end
        return e
      end
    end

    function R.world(msg)
      local O = R.O
      local g = msg.ground
      if g then
        local nx, ny, nz = g[2] or 0, g[3] or 0, g[4] or 1
        local l = max(1e-6, sqrt(nx * nx + ny * ny + nz * nz))
        local rx, ry = W.bodyFrame(body('root'))
        W.setGround(g[1] - O[3], nx / l, ny / l, nz / l, rx, ry)
      end
      -- (only the cars that matter: near him, or coming at him within a second - the rest left out of the
      -- collision work entirely)
      local cars = R.carBuf or {}
      R.carBuf = cars
      local n = 0
      local rx, ry, rz = W.bodyFrame(body('root'))
      for _, c in ipairs(msg.cars or {}) do
        local px_, py_, pz_ = c.p[1] - O[1], c.p[2] - O[2], c.p[3] - O[3]
        local hmax = max(c.h[1], c.h[2], c.h[3])
        local dx, dy, dz = px_ - rx, py_ - ry, pz_ - rz
        local d = sqrt(dx * dx + dy * dy + dz * dz) - hmax
        local v = c.v or ZEROT
        local closing = -(dx * v[1] + dy * v[2] + dz * v[3]) / max(0.1, sqrt(dx * dx + dy * dy + dz * dz))
        if d < C.CAR_NEAR or (closing > 0 and d < C.CAR_NEAR + closing * 1.0) then
          n = n + 1
          local e = cars[n]
          if not e then e = { p = { 0, 0, 0 } }; cars[n] = e end
          e.p[1], e.p[2], e.p[3] = px_, py_, pz_
          e.q, e.h, e.v, e.id = c.q, c.h, v, c.id
        end
      end
      for k = #cars, n + 1, -1 do cars[k] = nil end
      W.setCars(cars)
      -- (each shape end's own ground under it - and a wall it's moving into - traced once a frame: msg.localGround)
      if msg.localGround and W.setGroundSampler then
        if not R.gsamp then R.gsamp = R.makeSampler(); W.setGroundSampler(R.gsamp) end
        W.sampleGround(clamp(tonumber(msg.dt) or 0.016, 0.001, 0.05))
      elseif R.gsamp then R.gsamp = nil; W.setGroundSampler(nil) end
      -- (water: its surface - the walker's nodes wet - he floats in it)
      R.waterZ = msg.water and (tonumber(msg.water) - O[3]) or nil
    end

    -- the joints' springs / damping for this frame (the server's settings)
    function R.springs(k, tgt)
      for i = 1, W.N do
        local j = W.J[i]
        if j then
          local nm = model.bodies[i].name
          local ks = k
          if R.mode ~= 'fall' then ks = 1.5 end
          j.kStiff = ks
          local off = ((tgt and next(tgt) ~= nil) or R.mode ~= 'fall') and DRIVEN[nm]
          if R.mode ~= 'fall' and DRIVEN_BAL[nm] then off = true end
          for n = 1, j.nax do j.axes[n].kOn = off and 0 or 1 end
          j.kDamp = 0.5 + k
        end
      end
    end

    ---------------------------------------------------------------------------
    -- start: put into the game's pose
    ---------------------------------------------------------------------------
    function R.start(msg)
      local pts = {}
      for nm, v in pairs(msg.pts) do pts[nm] = V(v[1], v[2], v[3]) end
      R.O = pts.Hips * 1
      R.gsamp = nil; if W.setGroundSampler then W.setGroundSampler(nil) end   -- (a new body: no ends' grounds from the last)
      local O = R.O
      R.id, R.k, R.t = msg.id, 0, 0.0
      R.give, R.touching, R.gaveLog = { l = 9.0, r = 9.0 }, { l = false, r = false }, 0
      R.braceLast, R.braceLog = 0.0, 0
      R.hitT = (msg.why == 'car' and not msg.prehit) and 0.0 or nil
      R.hitBody, R.airT, R.groundT, R.slowT, R.beh, R.behLog = nil, 0.0, 0.0, 0.0, '', {}
      R.predK, R.behT, R.plan, R.planAlt = 0, 0.0, nil, 0.0
      R.pred = false
      R.groundAnyT = 9.0
      R.strScale = 1.0
      R.muscK = tonumber(msg.muscK) or 1.0
      R.launchK = tonumber(msg.launchK) or 1.0
      R.tumbleK = tonumber(msg.tumbleK) or 1.0
      R.hurtJolt, R.prevV, R.hurtSpot = nil, nil, nil
      R.air, R.airTgtNow, R.coreK = nil, nil, 1.0
      R.flipDir, R.flipT, R.rollDir, R.rollT, R.calmUntil = nil, nil, nil, nil, nil  -- (a new ragdoll: the flips picked afresh, from how he turns)
      R.launchFrom = (tonumber(msg.launchFrom) or 18) * 0.44704
      R.launch, R.launchDone, R.joltN = nil, false, 0
      local why = msg.why or ''
      R.mode = why == 'flinch' and 'flinch' or ((why == 'stagger' or why == 'balance' or why == 'trip' or why == 'carpush') and 'balance' or 'fall')
      R.trip = why == 'trip'
      R.carPush = (why == 'carpush' and msg.carPush) and V(msg.carPush[1], msg.carPush[2], 0) or nil
      R.pushT = 0
      R.hurtOn = msg.hurtOn ~= false
      R.hurtSev, R.hurtSide, R.hurtT0, R.fallVz, R.hfPh, R.hfDir = 0, nil, nil, nil, 0, nil
      R.hurtSpot, R.hfFlip = nil, nil
      R.standing, R.assistK, R.balK, R.downLog = false, 0.0, 1.0, nil
      R.bal = { t = 0.0, swing = nil, steps = 0, cool = 0.0, still = 0.0, away = nil, g = nil }
      if R.mode == 'flinch' and msg.away then R.bal.away = V(msg.away[1], msg.away[2], 0) end
      -- standing (y up -> z up), turned to face as he does, his hips at the origin; then pulled on to his points
      local fwd = pts.LeftUpLeg - pts.RightUpLeg
      local yaw = atan2(fwd[2], fwd[1])
      local s45 = sqrt(0.5)
      local cyw, syw = cos(yaw * 0.5), sin(yaw * 0.5)
      local qw_, qx_, qy_, qz_ = W.qmul(cyw, 0, 0, syw, s45, s45, 0, 0)
      W.setRest(qw_, qx_, qy_, qz_, 0, 0, 0)
      -- (the model's root sits at its body origin: put that at the hips point)
      local rx, ry, rz = W.bodyFrame(body('root'))
      for i = 1, W.N do W.px[i], W.py[i], W.pz[i] = W.px[i] - rx, W.py[i] - ry, W.pz[i] - rz end
      local tg = {}
      for _, nm in ipairs(PTN) do if pts[nm] then tg[nm] = pts[nm] - O end end
      -- (till it stops moving - then a last few passes without the pull toward rest - not always all of them:
      -- the start is one frame, and a long one shows as a hitch)
      local lastN, prevD = nil, 9
      local fitN = msg.fitIters or C.FIT_ITERS                      -- (the warm-up's: a few - only to compile it)
      for it = 1, fitN do
        local dmax = 0
        for _, nm in ipairs(PTN) do
          local T = tg[nm]
          if T then
            local i, l = ptB[nm], ptL[nm]
            local r1x, r1y, r1z = W.qrot(W.qw[i], W.qx[i], W.qy[i], W.qz[i], l[1], l[2], l[3])
            local dx, dy, dz = W.px[i] + r1x - T[1], W.py[i] + r1y - T[2], W.pz[i] + r1z - T[3]
            local d = sqrt(dx * dx + dy * dy + dz * dz)
            if d > dmax then dmax = d end
            if d > 1e-7 then W.posCorr(i, r1x, r1y, r1z, 0, 0, 0, 0, dx / d, dy / d, dz / d, d, 1e-4, 1) end
          end
        end
        for i = 1, W.N do local j = W.J[i]; if j then W.solveJoint(j, 1, true) end end
        if not lastN and it > C.FIT_MIN_ITERS and abs(prevD - dmax) < C.FIT_SETTLED then lastN = it + 10 end
        prevD = dmax
        if lastN and it >= lastN then break end
        if not lastN and it < fitN - 10 then W.towardRest(C.FIT_REST_K) end
      end
      -- (then rebuilt from his joints' angles within their ranges: nothing left apart or past a limit -
      -- snapped back in the first step, that would be a kick)
      W.rebuild()
      local err = 0
      local P = ptsNow()
      for nm, T in pairs(tg) do err = max(err, vlen(P[nm] - T)) end
      -- moving as he was
      local vel = msg.vel or {}
      R.startV = V(0, 0, 0)
      if vel.Hips then
        local s, n = V(0, 0, 0), 0
        for _, v in pairs(vel) do s = s + V(v[1], v[2], v[3]); n = n + 1 end
        R.startV = s / n
      end
      for i = 1, W.N do
        W.vx[i], W.vy[i], W.vz[i], W.wx[i], W.wy[i], W.wz[i] = 0, 0, 0, 0, 0, 0
        if R.mode == 'fall' then W.vx[i], W.vy[i], W.vz[i] = R.startV[1], R.startV[2], R.startV[3] end
      end
      -- (going over the edge of something high / a dive with nowhere to land: he goes on turning the way he
      -- went off it - pitching over, a little rolled - nothing in the air turns him back upright)
      if R.mode == 'fall' and (why == 'fall' or why == 'dive fall') then
        local fw = vh(R.startV)
        local sp = vlen(fw)
        if sp < 0.3 then local Bm = msg.B or { 0, 1, 0 }; fw = V(-Bm[1], -Bm[2], 0); sp = 0 end
        fw = vnz(fw)
        -- (only off something high: a short drop he lands feet first)
        -- (the start's ground is the one under his feet - his height above it ~1 m - which left this at
        -- nothing: no pitching over, the flips' way then picked at random - the dive spun back. The real drop:)
        local gH = (tonumber(msg.dropH) and (tonumber(msg.dropH) + 1.0)) or (msg.ground and (O[3] - msg.ground[1])) or 10
        local hk = clamp((gH - C.HF_TUMBLE_H[1]) / (C.HF_TUMBLE_H[2] - C.HF_TUMBLE_H[1]), 0, 1)
        local tk = R.tumbleK or 1.0
        local rate = min(C.HF_TUMBLE[3], C.HF_TUMBLE[1] + C.HF_TUMBLE[2] * sp) * (why == 'dive fall' and 1.4 or 1) * hk * tk
        -- (stepping off backwards: tipping back - the way he went off it, his own speed against his facing)
        local Bm = msg.B or { 0, 1, 0 }
        local facing = V(-Bm[1], -Bm[2], 0)
        if sp > 0.3 and vdot(fw, facing) < -0.3 then rate = rate * 0.8 end
        local om = vcross(V(0, 0, 1), fw) * rate + fw * ((math.random() * 2 - 1) * C.HF_TUMBLE_ROLL * hk * tk)
        local rt = body('root')
        local cx, cy, cz = W.bodyFrame(rt)
        for i = 1, W.N do
          local r = V(W.px[i] - cx, W.py[i] - cy, W.pz[i] - cz)
          local v = vcross(om, r)
          W.vx[i], W.vy[i], W.vz[i] = W.vx[i] + v[1], W.vy[i] + v[2], W.vz[i] + v[3]
          W.wx[i], W.wy[i], W.wz[i] = W.wx[i] + om[1], W.wy[i] + om[2], W.wz[i] + om[3]
        end
      end
      -- (tripped: his feet stopped, the rest of him pitching on over them at his speed)
      if R.trip then
        local fw = vh(R.startV)
        local sp = vlen(fw)
        if sp > 0.1 then
          local feetZ = (msg.feet or (O[3] - 0.95)) - O[3]
          local hh = max(0.6, -feetZ)
          local om = vcross(V(0, 0, 1), fw / sp) * (sp / hh * C.TRIP_PITCH)
          for i = 1, W.N do
            local r = V(W.px[i], W.py[i], W.pz[i] - feetZ)
            local v = vcross(om, r)
            W.vx[i], W.vy[i], W.vz[i] = v[1], v[2], v[3]
            W.wx[i], W.wy[i], W.wz[i] = om[1], om[2], om[3]
          end
          -- (jogging: a stumble - his catch-steps slower than he was going, so he can get them under him;
          -- running: down he goes)
          R.startV = R.startV * C.TRIP_GHOST
          if sp < C.TRIP_FALL_V and vlen(R.startV) > C.TRIP_STUMBLE_V then R.startV = vnz(R.startV) * C.TRIP_STUMBLE_V end
        end
      end
      -- (pushed by a slow car: the stagger goes the way the car does)
      if R.carPush then R.startV = V(R.carPush[1], R.carPush[2], 0) end
      -- (his joints' springs hold the pose he went down in)
      for i = 1, W.N do
        local j = W.J[i]
        if j then
          W.jointAngles(j)
          for n = 1, j.nax do j.axes[n].rest = W.jointQ(j, n) end
        end
      end
      R.world(msg)
      P = ptsNow()
      local g0 = gz()
      R.hip0 = R.mode ~= 'fall' and clamp(P.Hips[3] - g0, 0.8, 1.05) or 0.98
      R.thighL = 0.5 * (vlen(P.LeftLeg - P.LeftUpLeg) + vlen(P.RightLeg - P.RightUpLeg))
      R.shinL = 0.5 * (vlen(P.LeftFoot - P.LeftLeg) + vlen(P.RightFoot - P.RightLeg))
      local u0 = P.Spine2 - P.Hips; R.up0 = u0 / max(1e-6, vlen(u0))
      local x0 = (P.LeftUpLeg - P.RightUpLeg) + (P.LeftArm - P.RightArm); R.x0 = vnz(V(x0[1], x0[2], 0))
      R.hipW = 0.5 * vlen(P.LeftUpLeg - P.RightUpLeg)
      R.uArmL = 0.5 * (vlen(P.LeftForeArm - P.LeftArm) + vlen(P.RightForeArm - P.RightArm))
      R.fArmL = 0.5 * (vlen(P.LeftHand - P.LeftForeArm) + vlen(P.RightHand - P.RightForeArm))
      local xs = vnz((P.LeftUpLeg - P.RightUpLeg) + (P.LeftArm - P.RightArm))
      local us = P.Spine2 - P.Hips; us = vnz(us - xs * vdot(us, xs)); local ys = vcross(us, xs)
      R.clavRest = {}
      for _, sa in ipairs({ { 'l', 'LeftArm' }, { 'r', 'RightArm' } }) do
        local c_ = vnz(P[sa[2]] - P.Spine2)
        R.clavRest[sa[1]] = { vdot(c_, xs), vdot(c_, ys), vdot(c_, us) }
      end
      local tf = P.LeftToeBase - P.LeftFoot
      R.footSlope = clamp(atan2(-tf[3], vlen(vh(tf))), 0.0, 0.8)
      R.ankleH = R.mode ~= 'fall' and clamp(0.5 * (P.LeftFoot[3] + P.RightFoot[3]) - g0, 0.06, 0.14) or 0.1
      R.hipDrop = max(0.0, P.Hips[3] - 0.5 * (P.LeftUpLeg[3] + P.RightUpLeg[3]))
      if vlen(R.up0 - V(0, 0, 1)) > 0.35 then R.up0 = vnz(R.up0 + V(0, 0, 2)) end
      -- the car / ground / softness
      W.FRIC_CAR = C.CAR_NEW and C.CAR_FRICTION or C.CAR_GRIP
      W.SOFT_CAR = C.CAR_NEW and C.CAR_SOFT_NEW or C.CAR_SOFT
      W.SOFT_GROUND, W.SOFT_SELF = C.SOFT_GROUND, C.SOFT_SELF
      W.VEL_ITERS, W.POS_ITERS = C.VEL_ITERS, C.POS_ITERS
      W.REST_CAR = C.CAR_NEW and 0 or C.CAR_BOUNCE
      W.SOFT_DAMP = C.SOFT_DAMP
      W.DEPEN_V = C.DEPEN_V
      W.SOFT_LIMIT = C.SOFT_LIMIT
      R.musEvery = max(1, floor(C.MUSC_EVERY_T / C.SUB_H + 0.5))
      R.subN = 0
      R.cpu = 0
      clearF()
      log(string.format('ragdoll %s: started - %s (pose fitted to %.3f m, moving %.1f m/s, %d cars) [Lua physics]', tostring(R.id), R.mode, err, vlen(R.startV), #(msg.cars or {})))
      R.fitErr = err
      return R.points()
    end

    -- where our points are on him now (world)
    -- (one table of points kept and refilled each step - read by the game side straight away)
    function R.points()
      local out = R.ptsBuf
      if not out then out = {}; R.ptsBuf = out end
      local O = R.O
      for _, nm in ipairs(PTN) do
        local l = ptL[nm]
        local x, y, z = W.wpt(ptB[nm], l[1], l[2], l[3])
        local e = out[nm]
        if not e then e = {}; out[nm] = e end
        e[1], e[2], e[3] = x + O[1], y + O[2], z + O[3]
      end
      return out
    end

    -- (each short step: the muscles worked out every few, held between)
    local curTgt, curMsg = nil, nil
    W.onSub = function(h)
      if R.subN % R.musEvery == 0 then
        clearF()
        if (curTgt and next(curTgt) ~= nil) or R.mode ~= 'fall' then
          R.catching(h * R.musEvery)
          R.muscles(curTgt or {}, curMsg, h * R.musEvery)
        end
      end
      R.subN = R.subN + 1
      -- (a car touching him this frame - for the jolt check)
      if #W.cars > 0 and not R.carNow then
        local CT, n = W.contacts()
        for k = 1, n do local c = CT[k]; if c.kind == 'car' and c.ln ~= 0 then R.carNow = true; break end end
      end
      -- thrown up by a car: once, as it first hits him hard enough
      if not R.launchDone then
        local CT, n = W.contacts()
        local best = 0
        for k = 1, n do
          local c = CT[k]
          if c.kind == 'car' and c.ln ~= 0 then
            local cs = sqrt(c.cvx * c.cvx + c.cvy * c.cvy)
            if cs > 0.5 then
              local ux, uy = c.cvx / cs, c.cvy / cs
              -- (how fast it came at him: against the speed he had before it touched him)
              local close = cs - (R.startV[1] * ux + R.startV[2] * uy)
              if close > best then best = close end
            end
          end
        end
        if best > 0 then
          R.launchDone = true
          local s_ = clamp((best - C.HURT_CAR[1]) / (C.HURT_CAR[2] - C.HURT_CAR[1]), 0, 1)
          if s_ > R.hurtSev then R.hurtSev = s_ end
          if R.launchK > 0 and best > R.launchFrom then
            local dv = min(C.LAUNCH_MAX, C.LAUNCH_PER * (best - R.launchFrom)) * R.launchK
            R.launch = { t = 0, dv = dv }
            log(string.format('ragdoll %s: hit at %.0f mph - thrown up %.1f m/s', tostring(R.id), best / 0.44704, dv))
          end
        end
      end
      if R.launch then
        -- (a moment after the hit - his legs swept clear of the bumper: the whole of him at once)
        R.launch.t = R.launch.t + h
        if R.launch.t >= C.LAUNCH_T then
          for i = 1, W.N do W.vz[i] = W.vz[i] + R.launch.dv end
          R.launchedNow = true
          R.launch = nil
        end
      end
      -- (in water: held up - a little more than his weight once he's under - and slowed by it)
      if R.waterZ then
        local wz = R.waterZ
        for i = 1, W.N do
          local d = wz - W.pz[i]
          if d > -0.1 then
            local m = W.mass[i]
            local sub = clamp((d + 0.1) / 0.25, 0, 1)
            local f = bf[i]
            f[3] = f[3] + m * 9.81 * C.WATER_BUOY * sub
            local dr = m * C.WATER_DRAG * sub
            f[1], f[2], f[3] = f[1] - W.vx[i] * dr, f[2] - W.vy[i] * dr, f[3] - W.vz[i] * dr
            local t = bt[i]
            local ar = m * C.WATER_ADRAG * sub
            t[1], t[2], t[3] = t[1] - W.wx[i] * ar, t[2] - W.wy[i] * ar, t[3] - W.wz[i] * ar
          end
        end
      end
      for i = 1, W.N do
        local f, t = bf[i], bt[i]
        W.fx[i], W.fy[i], W.fz[i] = W.fx[i] + f[1], W.fy[i] + f[2], W.fz[i] + f[3]
        W.tx[i], W.ty[i], W.tz[i] = W.tx[i] + t[1], W.ty[i] + t[2], W.tz[i] + t[3]
      end
    end

    -- his whole body's speed (its centre of mass)
    function R.comVel()
      local m, x, y, z = 0, 0, 0, 0
      for i = 1, W.N do
        local mi = W.mass[i]
        m, x, y, z = m + mi, x + W.vx[i] * mi, y + W.vy[i] * mi, z + W.vz[i] * mi
      end
      if m <= 0 then return 0, 0, 0 end
      return x / m, y / m, z / m
    end
    -- (a jolt from nowhere taken back off him: the gain over JOLT_DV - and upward over JOLT_UP - removed from
    -- every part alike, so the way his limbs move about him is kept)
    function R.jolt(cx0, cy0, cz0, dt)
      if R.carNow or R.launchedNow or R.waterZ then return end
      local cx, cy, cz = R.comVel()
      -- (only a gain in speed counts - a landing, stopped by the ground, is a big change too but slows him)
      local ez = cz0 - 9.81 * dt
      local s0 = sqrt(cx0 * cx0 + cy0 * cy0 + ez * ez)
      local s1 = sqrt(cx * cx + cy * cy + cz * cz)
      local rx, ry, rz = 0, 0, 0
      if s1 > s0 + C.JOLT_DV then
        local k = (s1 - s0 - C.JOLT_DV) / s1
        rx, ry, rz = cx * k, cy * k, cz * k
      end
      local upMax = max(cz0, 0) + C.JOLT_UP
      if cz - rz > upMax then rz = cz - upMax end
      if rx == 0 and ry == 0 and rz == 0 then return end
      for i = 1, W.N do W.vx[i], W.vy[i], W.vz[i] = W.vx[i] - rx, W.vy[i] - ry, W.vz[i] - rz end
      R.joltN = (R.joltN or 0) + 1
      if R.joltN <= 3 or R.joltN % 50 == 0 then
        log(string.format('ragdoll %s: a jolt from nowhere at %.1f s (caught on an edge?) - %.1f m/s taken off (%d so far)', tostring(R.id), R.t or 0, sqrt(rx * rx + ry * ry + rz * rz), R.joltN))
      end
    end

    function R.step(msg)
      local dt = clamp(tonumber(msg.dt) or 0.016, 0, 0.05)
      if dt < 1e-5 then      -- (paused: nothing moves)
        return { t = 'pose', id = R.id, k = R.k, pts = R.points(), standing = R.standing and true or false, mode = R.mode }
      end
      R.world(msg)
      -- (blows this frame - bullets, 35_health: {x, y, z, vx, vy, vz} world - a change of speed (m/s) for the body
      -- there: each body within KICK_R of the point given its share (the nearer, the more), at the point - so it
      -- turns as well; the same jolt whatever the part, hand or chest - the light little joint pieces don't take it all)
      if msg.kicks and W.impulse then
        local O = R.O
        local KICK_R = 0.24
        for _, kk in ipairs(msg.kicks) do
          local x, y, z = kk[1] - O[1], kk[2] - O[2], kk[3] - O[3]
          local near, sw, best, bd = {}, 0, nil, 1e9
          for i = 1, W.N do
            local dx, dy, dz = W.px[i] - x, W.py[i] - y, W.pz[i] - z
            local d = sqrt(dx * dx + dy * dy + dz * dz)
            if d < bd then best, bd = i, d end
            if d < KICK_R then local wt = 1 - d / KICK_R; near[#near + 1] = { i, wt }; sw = sw + wt end
          end
          if #near == 0 and best then near[1] = { best, 1 }; sw = 1 end
          for _, e in ipairs(near) do
            local i, wt = e[1], e[2] / max(sw, 1e-6) * min(#near, 3)
            local m = W.mass[i] * min(1, wt)
            W.impulse(i, x, y, z, kk[4] * m, kk[5] * m, kk[6] * m)
          end
        end
      end
      local k = tonumber(msg.musc) or 0.4
      if msg.muscK then R.muscK = tonumber(msg.muscK) or R.muscK end
      curTgt, curMsg = msg.tgt, msg
      R.springs(k, msg.tgt)
      -- (nearly still, nothing near: fewer passes - he's barely moving, there's little to get right)
      do
        local vmax2 = 0
        for i = 1, W.N do local a, b, c3 = W.vx[i], W.vy[i], W.vz[i]; local v2 = a * a + b * b + c3 * c3; if v2 > vmax2 then vmax2 = v2 end end
        W.VEL_ITERS = (vmax2 < C.SLOW_V * C.SLOW_V and #W.cars == 0) and C.VEL_ITERS_SLOW or C.VEL_ITERS
      end
      local cx0, cy0, cz0 = R.comVel()
      R.carNow, R.launchedNow = false, false
      W.step(dt)
      R.jolt(cx0, cy0, cz0, dt)
      R.t = R.t + dt
      R.k = R.k + 1
      for i = 1, W.N do
        if W.px[i] ~= W.px[i] or W.vx[i] ~= W.vx[i] then
          log(string.format('ragdoll %s: blew up - stopped', tostring(R.id)))
          return nil
        end
      end
      return { t = 'pose', id = R.id, k = R.k, pts = R.points(), standing = R.standing and true or false, mode = R.mode,
               hurt = R.hurtSev, hurtSide = R.hurtSide, air = R.air and R.air.clip or nil, airT = R.air and R.air.t or nil,
               airMode = R.air and R.air.mode or nil }
    end
    return R
  end

  -- the server's messages
  function H.handle(msg)
    local t = msg.t
    if t == 'ping' then return { t = 'pong', v = 3, kind = 'Lua' } end
    if t == 'start' then
      local R = H.rags[msg.id]
      if not R then
        -- (a body to reuse - or a new one)
        for id, r in pairs(H.rags) do if r.ended then H.rags[id] = nil; R = r; break end end
        R = R or newRag()
        H.rags[msg.id] = R
      end
      R.ended = false
      local okS, pts = pcall(R.start, msg)
      if not okS then log('ragdoll start failed: ' .. tostring(pts)); H.rags[msg.id] = nil; return nil end
      return { t = 'pose', id = msg.id, k = 0, pts = pts }
    end
    if t == 'step' then
      local R = H.rags[msg.id]
      if not R or R.ended then return nil end
      local okS, out = pcall(R.step, msg)
      if not okS then log('ragdoll step failed: ' .. tostring(out)); R.ended = true; return nil end
      if out == nil then R.ended = true end
      return out
    end
    if t == 'end' then
      local R = H.rags[msg.id]
      if R then R.ended = true end
      return nil
    end
    return nil
  end
  H.newRag = newRag
  return H
end
