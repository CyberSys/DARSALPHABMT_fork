-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 15: the walking character as a physics ragdoll
-- Loaded by lua/ge/extensions/driverArms.lua; all parts share one environment, so a name
-- defined at the top level of one part is visible in all the others.
--
-- Knocked over by a vehicle, the character becomes a powered ragdoll, built the way the Game
-- Animation Sample's is (SandboxCharacter_Mover_Ragdoll + the Ragdoll state of its animation
-- Blueprint): 17 points (pelvis, chest, head, shoulders, elbows, wrists, hips, knees, ankles, toes)
-- held at their bone lengths, the torso held together, knees / elbows bending only the way they do,
-- hips / shoulders within their range - under gravity, landing on the ground and on cars. Its
-- joints are driven (parent space, like Unreal's Physics Control 'Ragdoll' profile: strength 10,
-- damping ratio 3) toward an animated pose, each part (head, arms, legs) at its own strength:
--   in the air       Flail blend space (arms / legs first, by where he's going to hit) - arms
--                    x1.5, legs x0.2; the ground under 0.5 s away: Reach blend space (reaching
--                    for where he'll land, 1.5x speed) - all x1
--   on the ground    OnGround poses (on his back / front / sides, by which way the ground is) -
--                    legs x0.2; rolling (steered, or down a slope): Rolling poses - arms x2
--   (time to impact under 0.3 s on entry, or under 0.2 s in the air: on the ground, crossfaded
--   over 1 s on the sample's Fall-to-Ground curve; back in the air: over 0.5 s, after 0.5 s down
--   and the next impact over 0.5 s away)
-- Where / when he'll hit: a projectile path from the chest at the chest's speed (0.2 m radius, 1 s
-- ahead, 10 steps a second), its direction against his body as yaw / pitch (the blend spaces'
-- inputs). Steering: the move keys (camera-relative) roll him over, and on a slope over 20-30
-- degrees he rolls down it by himself; falling faster than 25 m/s gravity stops adding (terminal
-- speed). He gets up once his chest is still (under 0.1 m/s) - the sample's get-up (on his back /
-- front) that best matches how he's lying. Off: cfg.walkRagdoll = false - the knock-down animations.
local abs, min, max, sqrt, floor = math.abs, math.min, math.max, math.sqrt, math.floor
local atan2 = math.atan2 or math.atan
local ipairs, pairs, pcall, type = ipairs, pairs, pcall, type

RAG_SUBSTEPS = 3                         -- physics steps per frame
RAG_ITER = 4                             -- constraint passes per step
RAG_GRAVITY = 9.81
RAG_DAMP = 0.9995                        -- velocity kept per step (air drag - was 0.996: 62 % of his speed and spin gone each second)
RAG_FRICTION = 0.75                      -- on the ground: sliding speed kept per frame
RAG_MAX_TIME = 8.0                       -- up again after this long whatever (s)
-- the joints' drive toward the pose (Physics Control 'Ragdoll' profile: angular strength 10,
-- damping ratio 3 - overdamped: it closes in at about this rate, 1/s, at strength x1)
RAG_DRIVE_RATE = 5.0                     -- (was 10.8: the limbs follow the pose looser - he reacts, not holds a pose)
RAG_DRIVE_DAMP = 2 * 1 * 2 * math.pi * 10 -- ... and its damping (damping ratio 3 at strength 10 Hz: 2 zeta omega, 1/s at x1): each
                                         -- bone's swing against its parent dies away this fast - no whipping limbs
RAG_DRIVE_KICK = 0.0                     -- the share of the drive's move that turns into speed (0: none - fully damped)
-- each part's strength (head, torso, arms, legs) - the sample's Modify Curve values
RAG_STR = {
  flail = { 1, 1, 1.5, 0.2 },            -- in the air
  reach = { 1, 1, 1.4, 1.0 },            -- in the air, the ground coming up (arms: bracing for it - stronger than the sample's x1)
  ground = { 0.6, 0.3, 0.7, 0.2 },       -- lying (eased off: the lying poses levered him over on to his back / front)
  rolling = { 1, 1, 2, 1 },              -- rolling
  settle = { 0.5, 0.25, 0.6, 0.8 },      -- (settling: his arms and legs brought round gently - his torso left lying as it is)
  settleWhole = { 0.8, 1.0, 0.8, 1.0 },  -- (settling his whole body: his back straightened too - he rolls flat)
  air = { 1.4, 1.4, 4.5, 4.0 },          -- the poses in the air (the clip ones): held hard - panic, not sprawled
  -- (injured, on the ground - the sample's takedowns; a car's knock-down is 'None')
  Stunned = { 0.2, 1, 1, 1 }, Head_Face = { 1, 0.5, 1, 0.3 }, Head_Back = { 1, 0.5, 2, 0.1 },
  Body_Front = { 1, 1, 2, 0.2 }, Groin = { 2, 2, 2, 0.2 }, Limp = { 0.3, 0.3, 0.3, 0.3 },
}
-- the injured pose's time in M_ragdoll_poses_injured (s)
RAG_INJURED_T = { Stunned = 0.0, Head_Face = 0.08, Head_Back = 0.15, Body_Front = 0.21, Groin = 0.29, Limp = 0.36 }
RAG_TRACE_RADIUS = 0.2                   -- the impact prediction: a sphere this big (m) ...
RAG_TRACE_TIME = 1.0                     -- ... this far ahead (s) ...
RAG_TRACE_HZ = 10                        -- ... in steps this often (per s)
RAG_TERMINAL = 25                        -- falling faster than this (m/s): no more gravity
RAG_GETUP_SPEED = 0.1                    -- getting up: the chest slower than this (m/s) ...
RAG_GETUP_HOLD = 0.3                     -- ... for this long (s) - only with RAG_AUTO_GETUP
RAG_AUTO_GETUP = false                   -- the sample's player gets up with jump (on the ground); true: by himself once still (its NPCs)
RAG_ROLLING_GETUP_V = 1.5                -- getting up rolling along faster than this (m/s): a rolling get-up
-- joint ranges (rad), as a swing from the joint's middle: hips from straight down - forward (knee
-- up), back, out to the side, across the other leg; shoulders from straight out to the side - up,
-- down, forward (and across the chest), back
RAG_HIP_LIM = { 1.75, 0.45, 0.70, 0.25 }
RAG_SHO_LIM = { 1.45, 1.65, 1.90, 0.90 }
RAG_LIMIT_K = 1.0                        -- joint limits: share of the way back into range each step
RAG_STEP_UP = 0.25                       -- ground under a point: found from this far above it (higher - a wall, not a floor)
RAG_SETTLE_V = 0.1                       -- settled: his centre of mass moved less than this in the last second (m) ...
RAG_SETTLE_T = 0.3                       -- ... for this long (s): then his jitter is damped out ...
RAG_SETTLE_DAMP = 0.6                    -- ... keeping this much of each point's speed per frame (60 fps)
RAG_CAR_UPPER = 0.15                     -- hit by a car: the parts of him above its front get this share of its speed at once
RAG_CAR_FRICTION = 0.97                  -- sliding along a car's surface: speed against it kept per frame (60 fps) ...
RAG_CAR_MU = 0.45                        -- ... and its friction (Coulomb: slowed by at most this share of how hard he's pressed on to it)
RAG_CAR_LIFT = 0.40                      -- hit by a car: thrown up at this share of its speed (the legs swept, the body tipped up and over) ...
RAG_CAR_LIFT_MAX = 9.0                   -- ... at most this fast (m/s)
RAG_CAR_SPIN = 0.8                       -- ... the legs going up faster than the head by this share of it (he tumbles over the bonnet)
RAG_FALL_START_VZ = -1.5                 -- ... checked once he's falling this fast (m/s): off a roof he goes limp early, still turning the way he went off
RAG_FALL_IMPACT = 12.5                   -- falling toward the ground faster than this at the impact (m/s, ~8 m): limp in the air (nil: never)
RAG_STEP_OVER = 0.30                     -- a point running into a step this low (m): over it, not stopped by it
RAG_CAR_PUSH = 0.08                      -- a car pushing a point out of it: at most this far a frame (m)
RAG_GROUND_DAMP = 0.85                   -- lying on the ground: speed kept per frame (he settles)
RAG_AIR_DRIVE = 0.25                     -- in the air (nothing touching): the muscles this strong - his limbs go where his
RAG_AIR_DAMP = 0.1                       -- ... spin and the throw fling them, the pose only a hint - and their damping this much
RAG_LIMB_DAMP_AIR = 0.9995               -- ... and the limbs' swing against the torso kept this much a step (flung out)
RAG_LAND_LIMP_V = 2.5                    -- touching down faster than this (m/s): ...
RAG_LAND_LIMP_T = 0.3                    -- ... limp this long (s), the muscles back over the next 0.4 s
RAG_AIR_ARMS = 0.5                       -- ... the arms (and head) at this strength in the air (the flail / the reach - the sample's)
RAG_AIR_DAMP_ARMS = 0.6                  -- ... and their damping this much
RAG_KEEP_SPIN = true                     -- in the air: his spin and speed kept through his own muscles' pull
RAG_HIT_LIMP_T = 0.15                    -- hit by a car: fully limp this long (s), the muscles back over the next 0.5 s
RAG_LIMB_DAMP = 0.996                    -- each step the limbs keep this much of their swing against the torso (no flailing)
-- the hit itself: for its first moments his limbs follow Unreal's knocked-over animation (the Game
-- Animation Sample's shoves standing, tackles running) for the way he was pushed, then the ragdoll's
RAG_WATER_CALM_V, RAG_WATER_CALM_T = 0.8, 1.2   -- afloat in deep water, his chest slower than this (m/s) this long (s): treading water
RAG_POSE_FROM_CMD = false                 -- the ragdoll's pose drawn from where the walker's been moved to this frame (false: as read)
RAG_HIT_T = 0.75                         -- following it this long at most (s) ...
RAG_HIT_FADE = 0.25                      -- ... handing over to the rest over the last of it (s)
RAG_GROUND_MU = 0.7                      -- on the ground: friction (slowed only as hard as he's pressed on to it - he skids and tumbles on)
RAG_HIT_RUN = 2.5                        -- going faster than this (m/s): the tackled-running ones

local UPV = vec3(0, 0, 1)

-- the points: the bone whose head each one is, its radius (collisions) and its mass
RAG_WALKER_BELOW = 0.9                   -- in the air: the walker's ball bottom this far under his pelvis (m)
RAG_FLOOR_REUSE = 0.04                   -- a point's ground trace kept till it's moved this far across (m)
RAG_NO_SWEEP = { LeftArm = true, RightArm = true, LeftUpLeg = true, RightUpLeg = true, LeftToeBase = true, RightToeBase = true }
RAG_TOE_FOOT = { LeftToeBase = 'LeftFoot', RightToeBase = 'RightFoot' }   -- (no wall traces of their own)
RAG_PTS = {
  { 'Hips', 0.12, 3.0 }, { 'Spine2', 0.13, 3.0 }, { 'Head', 0.11, 1.5 },
  { 'LeftArm', 0.07, 0.8 }, { 'LeftForeArm', 0.05, 0.5 }, { 'LeftHand', 0.08, 0.3 },
  { 'RightArm', 0.07, 0.8 }, { 'RightForeArm', 0.05, 0.5 }, { 'RightHand', 0.08, 0.3 },
  { 'LeftUpLeg', 0.08, 2.0 }, { 'LeftLeg', 0.06, 1.0 }, { 'LeftFoot', 0.05, 0.6 }, { 'LeftToeBase', 0.04, 0.3 },
  { 'RightUpLeg', 0.08, 2.0 }, { 'RightLeg', 0.06, 1.0 }, { 'RightFoot', 0.05, 0.6 }, { 'RightToeBase', 0.04, 0.3 },
}
-- held at their length: the bones (stiff) and the torso's braces (a little give)
local RAG_LINKS = {
  { 'Hips', 'Spine2', 1 }, { 'Spine2', 'Head', 1 },
  { 'Spine2', 'LeftArm', 1 }, { 'LeftArm', 'LeftForeArm', 1 }, { 'LeftForeArm', 'LeftHand', 1 },
  { 'Spine2', 'RightArm', 1 }, { 'RightArm', 'RightForeArm', 1 }, { 'RightForeArm', 'RightHand', 1 },
  { 'Hips', 'LeftUpLeg', 1 }, { 'LeftUpLeg', 'LeftLeg', 1 }, { 'LeftLeg', 'LeftFoot', 1 }, { 'LeftFoot', 'LeftToeBase', 1 },
  { 'Hips', 'RightUpLeg', 1 }, { 'RightUpLeg', 'RightLeg', 1 }, { 'RightLeg', 'RightFoot', 1 }, { 'RightFoot', 'RightToeBase', 1 },
  { 'LeftArm', 'RightArm', 1 }, { 'LeftUpLeg', 'RightUpLeg', 1 },
  { 'LeftArm', 'LeftUpLeg', 0.9 }, { 'RightArm', 'RightUpLeg', 0.9 }, { 'LeftArm', 'RightUpLeg', 0.9 }, { 'RightArm', 'LeftUpLeg', 0.9 },
  { 'Spine2', 'LeftUpLeg', 0.9 }, { 'Spine2', 'RightUpLeg', 0.9 },
  { 'Head', 'LeftArm', 1 }, { 'Head', 'RightArm', 1 }, { 'Head', 'Hips', 0.6 },          -- (the neck: only a little give)
  { 'LeftLeg', 'LeftToeBase', 1 }, { 'RightLeg', 'RightToeBase', 1 },               -- (ankles firm)
}
-- never folded shut past this share of their length: knees, elbows
local RAG_MIN = {
  { 'LeftUpLeg', 'LeftFoot', 0.55 }, { 'RightUpLeg', 'RightFoot', 0.55 },
  { 'LeftArm', 'LeftHand', 0.3 }, { 'RightArm', 'RightHand', 0.3 },
}
-- never closer than this (m): knees / feet to the chest
local RAG_APART = {
  { 'LeftLeg', 'Spine2', 0.38 }, { 'RightLeg', 'Spine2', 0.38 }, { 'LeftFoot', 'Spine2', 0.5 }, { 'RightFoot', 'Spine2', 0.5 },
  { 'LeftLeg', 'Head', 0.45 }, { 'RightLeg', 'Head', 0.45 }, { 'LeftFoot', 'Head', 0.55 }, { 'RightFoot', 'Head', 0.55 },
}

function ragdollOn() return cfg and cfg.walkRagdoll ~= false end

local function ray(o, d, len)
  local okR, t = pcall(castRayStatic, o, d, len)
  if okR and type(t) == 'number' and t < len - 1e-3 then return t end
  return nil
end

-- the walker-local pose (heads) -> world
local function toW(w, h)
  local up = w.U or UPV
  return w.refPos + w.L * h.x + w.B * h.y + up * h.z
end

-- the torso's points (held as one block): the rest are limbs
RAG_CORE = { Hips = true, Spine2 = true, Head = true, LeftArm = true, RightArm = true, LeftUpLeg = true, RightUpLeg = true }
-- the torso's frame now: origin the pelvis, x to his left, z up his spine, y = z x x
function ragTorso(rg)
  local P, I = rg.pts, rg.idx
  local O = P[I.Hips].p
  local x = P[I.LeftUpLeg].p - P[I.RightUpLeg].p + (P[I.LeftArm].p - P[I.RightArm].p)
  x = x:length() > 1e-6 and x:normalized() or vec3(1, 0, 0)
  local u = P[I.Spine2].p - O
  u = u - x * u:dot(x)
  u = u:length() > 1e-6 and u:normalized() or vec3(0, 0, 1)
  return O, x, u:cross(x), u
end
-- his body as capsules (point index a -> b, radius), for the limbs not to pass through it:
-- the torso, the head, and each limb's bones
function ragCapsules()
  return {
    { 'Hips', 'Spine2', 0.11, 'torso' }, { 'Spine2', 'Head', 0.09, 'head' },
    { 'LeftUpLeg', 'LeftLeg', 0.065, 'Ll' }, { 'LeftLeg', 'LeftFoot', 0.05, 'Ll' },
    { 'RightUpLeg', 'RightLeg', 0.065, 'Rl' }, { 'RightLeg', 'RightFoot', 0.05, 'Rl' },
    { 'LeftArm', 'LeftForeArm', 0.045, 'La' }, { 'LeftForeArm', 'LeftHand', 0.04, 'La' },
    { 'RightArm', 'RightForeArm', 0.045, 'Ra' }, { 'RightForeArm', 'RightHand', 0.04, 'Ra' },
  }
end

-- knocked over: limp from the pose he's in, moving as he was plus the push (world, m/s)
function ragdollStart(w, pushW, why)
  if w then w.guPrefer = nil end                                   -- (a get-up settled toward last time: not this one's)
  if not ragdollOn() then return false end
  local B = botData()
  if not (B and w.poseH and w.refPos and w.L and w.B) then return false end
  local pts, idx = {}, {}
  local v0 = w.vWorld and vec3(w.vWorld.x, w.vWorld.y, w.vWorld.z) or vec3(0, 0, 0)
  if v0:length() > 30 then v0 = v0 * (30 / v0:length()) end
  pushW = pushW or vec3(0, 0, 0)
  if pushW:length() > 14 then pushW = pushW * (14 / pushW:length()) end
  local feetZ = w.refPos.z + (w.ballStand or -0.66)
  local hs = 1 / (60 * RAG_SUBSTEPS)
  -- hit by a car: the parts of him its front reaches (up to the top of it there - bumper, bonnet)
  -- go at its speed, the rest as he was - the car's real shape does the rest (its bonnet tips him
  -- up on to it, its speed throws him); no shove animation for that
  local car = w.hitByVeh
  local carTop
  if car then
    pcall(function()
      local feet = vec3(w.refPos.x, w.refPos.y, feetZ)
      local cv = vec3(car.vel.x, car.vel.y, 0)
      local toward = cv:length() > 0.5 and cv:normalized() * -0.35 or vec3(0, 0, 0)
      carTop = vehTopNear and vehTopNear(car.id, feet + toward, 0.45)
      if carTop and carTop - feetZ > 2.2 then carTop = feetZ + 2.2 end
    end)
    carTop = carTop or (feetZ + 0.75)
  end
  for i, e in ipairs(RAG_PTS) do
    local bi = B.idx[e[1]]
    if not bi or not w.poseH[bi] then return false end
    local p = toW(w, w.poseH[bi])
    local v
    if car then
      local reached = p.z < carTop + 0.05
      -- (thrown up: the legs swept up faster than the top - he tips up on to the bonnet and over)
      local s = vec3(car.vel.x, car.vel.y, 0):length()
      local lift = min(RAG_CAR_LIFT_MAX, s * RAG_CAR_LIFT)
      local hk = 1 - min(1, max(0, (p.z - feetZ) / 1.7))                -- (1 at the feet, 0 at the head)
      local up = UPV * (lift * (1 + RAG_CAR_SPIN * (hk - 0.5)))
      v = (reached and car.vel or (v0 + (car.vel - v0) * RAG_CAR_UPPER)) + up
    else
      -- (struck low - the legs go from under him, the top tips over: more push down low)
      local k = (p.z - feetZ < 0.9) and 1.0 or 0.8
      v = v0 + pushW * k + UPV * (pushW:length() > 4 and 0.6 or 0.2)
    end
    pts[i] = { p = p, pp = p - v * hs, r = e[2], im = 1 / e[3], name = e[1], bi = bi }
    idx[e[1]] = i
  end
  local function link(list, minMode)
    local out = {}
    for _, l in ipairs(list) do
      local a, b = idx[l[1]], idx[l[2]]
      if a and b then
        local len = (pts[a].p - pts[b].p):length()
        if minMode then
          -- (the most the joint can fold: a share of the two bones' length)
          local mid = idx[l[1] == 'LeftUpLeg' and 'LeftLeg' or l[1] == 'RightUpLeg' and 'RightLeg' or l[1] == 'LeftArm' and 'LeftForeArm' or 'RightForeArm']
          local full = (pts[a].p - pts[mid].p):length() + (pts[mid].p - pts[b].p):length()
          out[#out + 1] = { a, b, full * l[3] }
        else
          out[#out + 1] = { a, b, len, l[3] }
        end
      end
    end
    return out
  end
  w.rag = { pts = pts, idx = idx, links = link(RAG_LINKS), mins = link(RAG_MIN, true), t = 0, restT = 0, why = why,
            injury = 'None', anim = nil }
  w.rag.apart = {}
  for _, l in ipairs(RAG_APART) do
    if idx[l[1]] and idx[l[2]] then w.rag.apart[#w.rag.apart + 1] = { idx[l[1]], idx[l[2]], l[3] } end
  end
  -- (the limbs the muscles drive: root, middle joint, end, and the bones' lengths; side: +1 left)
  local function seg(a, b) return (pts[idx[a]].p - pts[idx[b]].p):length() end
  w.rag.limbs = {}
  for _, s in ipairs({ { 'Left', 1 }, { 'Right', -1 } }) do
    local n = s[1]
    w.rag.limbs[#w.rag.limbs + 1] = { idx[n .. 'Arm'], idx[n .. 'ForeArm'], idx[n .. 'Hand'], seg(n .. 'Arm', n .. 'ForeArm'), seg(n .. 'ForeArm', n .. 'Hand'), s[2], 'arm' }
    w.rag.limbs[#w.rag.limbs + 1] = { idx[n .. 'UpLeg'], idx[n .. 'Leg'], idx[n .. 'Foot'], seg(n .. 'UpLeg', n .. 'Leg'), seg(n .. 'Leg', n .. 'Foot'), s[2], 'leg', idx[n .. 'ToeBase'] }
  end
  w.rag.caps = ragCapsules()
  w.rag.neck = seg('Spine2', 'Head')
  -- (the hit's animation: the one whose push best matches his)
  pcall(function()
    local C = botClips and botClips()
    -- (not a trip or a slow car's push: the physics body has its own for those)
    if not C or pushW:length() < 0.5 or car or why == 'trip' or why == 'carpush' or w.bodyOnly then return end
    local px, py = pushW:dot(w.L), pushW:dot(w.B)
    local by = -(w.lagYaw or 0)
    px, py = px * math.cos(by) - py * math.sin(by), px * math.sin(by) + py * math.cos(by)
    local run = vec3(v0.x, v0.y, 0):length() > RAG_HIT_RUN
    local best, bd
    for _, nm in ipairs(run and { 'tackF', 'tackB', 'tackL', 'tackR' } or { 'hitF', 'hitB', 'hitL', 'hitR' }) do
      local c = C[nm]
      if c and c.push and c.hit then
        local d = c.push[1] * px + c.push[2] * py
        if not bd or d > bd then best, bd = c, d end
      end
    end
    if best then
      w.rag.hit = { clip = best, f0 = max(0, best.hit - 2), T = min(RAG_HIT_T, (best.n - 1 - best.hit) / best.fps) }
      log('I', logTag, 'Walker ragdoll: following ' .. tostring(best.name or '?'))
    end
  end)
  w.jump, w.tc, w.landC, w.stopC, w.react, w.slide, w.rest, w.ko = nil, nil, nil, nil, nil, nil, nil, nil
  -- (a body of its own - another player's character hit here, 24_mp: no walker of ours under it)
  if not w.bodyOnly then
    botFreeze(w, true)
    if climbGhost then climbGhost(w, true) end                       -- (the walker follows under him, through cars)
  end
  if car then
    w.rag.carId = car.id
    w.rag.carV = car.vel:length()                                    -- (how hard: the sounds' pain - 23_sfx)
    log('I', logTag, string.format('Walker ragdoll: hit by vehicle %s at %.1f m/s (its front %.2f m high there) - thrown up at %.1f m/s', tostring(car.id), car.vel:length(), carTop - feetZ,
      min(RAG_CAR_LIFT_MAX, vec3(car.vel.x, car.vel.y, 0):length() * RAG_CAR_LIFT)))
  else
    log('I', logTag, string.format('Walker ragdoll: knocked over (%s, pushed %.1f m/s)', tostring(why or 'hit'), pushW:length()))
  end
  if mjRagStart then pcall(mjRagStart, w, pushW, why) end                         -- (the physics body: his body simulated there - 20_physrag)
  return true
end

-- a direction d kept within a joint's range: its swing from the middle a0 (rad, split along e1 and
-- e2 - a0, e1, e2 square to each other) at most hi1 / lo1 either way along e1, hi2 / lo2 along e2.
-- nil: already within it
function ragSwingClamp(d, a0, e1, e2, lo1, hi1, lo2, hi2)
  local c = d:dot(a0)
  if c > 1 then c = 1 elseif c < -1 then c = -1 end
  local th = math.acos(c)
  local s1, s2 = d:dot(e1), d:dot(e2)
  local tl = sqrt(s1 * s1 + s2 * s2)
  if tl < 1e-6 then
    if c > 0 then return nil end
    s1, s2 = th, 0                                                   -- (straight the other way: round either side)
  else
    s1, s2 = th * s1 / tl, th * s2 / tl
  end
  local c1, c2 = min(hi1, max(-lo1, s1)), min(hi2, max(-lo2, s2))
  if c1 == s1 and c2 == s2 then return nil end
  local th2 = sqrt(c1 * c1 + c2 * c2)
  if th2 < 1e-6 then return a0 end
  return a0 * math.cos(th2) + (e1 * c1 + e2 * c2) * (math.sin(th2) / th2)
end
-------------------------------------------------------------------------------
-- The pose the joints are driven toward - the sample's animation Blueprint, Ragdoll state
-------------------------------------------------------------------------------
-- the blend spaces (yaw: -180..180 round his body from the front, + to his right; pitch: -90..90,
-- + toward his head), as grids of samples - each a clip (and a frame of it, for the pose sets)
local RAG_BS = {
  Flail = { yaw = { -180, -90, -67.5, 0, 67.5, 90, 180 }, pitch = { -90, 0, 90 },
    rows = { { 'L', 'L', 'L', 'L', 'L', 'L', 'L' }, { 'L', 'L', 'A', 'A', 'A', 'L', 'L' }, { 'D', 'D', 'A', 'A', 'A', 'D', 'D' } },
    clips = { A = 'rag_flail_armsfirst', L = 'rag_flail_legsfirst', D = 'rag_flail_armsdown' } },
  Reach = { yaw = { -180, -135, -90, 0, 90, 135, 180 }, pitch = { -90, 0, 45, 90 },
    rows = { { 'd', 'd', 'd', 'd', 'd', 'd', 'd' }, { 'b', 'b', 'l', 'f', 'r', 'b', 'b' },
             { 'ub', 'ub', 'ul', 'fu', 'ur', 'ub', 'ub' }, { 'u', 'u', 'u', 'u', 'u', 'u', 'u' } },
    clips = { d = 'rag_reach_down', b = 'rag_reach_back', l = 'rag_reach_left', f = 'rag_reach_forward', r = 'rag_reach_right',
              ub = 'rag_reach_up_back', ul = 'rag_reach_up_left', ur = 'rag_reach_up_right', u = 'rag_reach_up',
              fu = { 'rag_reach_forward', 'rag_reach_up' } } },          -- (no sample there: between its neighbours)
  -- (the pose sets: one frame each - Unreal's frame index, 30 fps; the clips are baked at 15)
  OnGround = { yaw = { -180, -135, -90, -67.5, -22.5, 0, 22.5, 67.5, 90, 135, 180 }, frames = { 0, 0, 2, 2, 4, 4, 4, 6, 6, 0, 0 },
               clip = 'rag_poses_onground' },
  Rolling = { yaw = { -180, -90, 0, 90, 180 }, frames = { 0, 2, 4, 6, 0 }, clip = 'rag_poses_rolling' },
}
-- the sample's Ragdoll_Fall_to_Ground_BlendCurve (0..1 in 0.05 steps)
local RAG_FALL_CURVE = { 0, 0, 0, 0, 0, 0.0112, 0.0430, 0.0923, 0.1562, 0.2319, 0.3164, 0.4067, 0.5, 0.5933, 0.6836,
                         0.7681, 0.8438, 0.9077, 0.9570, 0.9888, 1 }
local function fallCurve(u)
  u = min(1, max(0, u)) * 20
  local i = floor(u)
  if i >= 20 then return 1 end
  return RAG_FALL_CURVE[i + 1] + (RAG_FALL_CURVE[i + 2] - RAG_FALL_CURVE[i + 1]) * (u - i)
end

local function nz(v) local l = v:length(); return l > 1e-6 and v * (1 / l) or v end
-- v turned by the swing that takes direction a onto b
local function swingRot(a, b, v)
  local c = a:dot(b)
  local ax = a:cross(b)
  local s = ax:length()
  if s < 1e-6 then return v end
  ax = ax * (1 / s)
  local th = atan2(s, c)
  local cs, sn = math.cos(th), math.sin(th)
  return v * cs + ax:cross(v) * sn + ax * (ax:dot(v) * (1 - cs))
end

-- one clip frame (integer) as the ragdoll drives it: each limb's two bones and the neck, as
-- directions in the torso's frame (x his left, y his back, z up his spine) - cached
local RAG_LIMB_BONES = { LeftArm = { 'LeftForeArm', 'LeftHand' }, RightArm = { 'RightForeArm', 'RightHand' },
                         LeftUpLeg = { 'LeftLeg', 'LeftFoot' }, RightUpLeg = { 'RightLeg', 'RightFoot' } }
local function ragFrameDirs(B, clip, i, mir)
  i = min(clip.n - 1, max(0, i))
  local key = mir and 'ragDirsM' or 'ragDirs'
  clip[key] = clip[key] or {}
  local e = clip[key][i]
  if e then return e end
  local H = botClipFK(B, clip, i, mir and true or false)
  local function at(nm) return H[B.idx[nm]] end
  local x = nz(at('LeftUpLeg') - at('RightUpLeg') + at('LeftArm') - at('RightArm'))
  local u = at('Spine2') - at('Hips'); u = nz(u - x * u:dot(x))
  local y = u:cross(x)
  local function loc(v) return vec3(v:dot(x), v:dot(y), v:dot(u)) end
  e = { head = nz(loc(at('Head') - at('Spine2'))) }
  for root, bb in pairs(RAG_LIMB_BONES) do
    e[root] = { nz(loc(at(bb[1]) - at(root))), (nz(loc(at(bb[2]) - at(bb[1])))) }
  end
  clip[key][i] = e
  return e
end

-- a weighted sum of poses: acc.dirs[limb] = { upper, lower }, acc.head, acc.str (head, torso, arms, legs)
local function accOne(acc, e, ww)
  local h, eh = acc.head, e.head
  h.x, h.y, h.z = h.x + eh.x * ww, h.y + eh.y * ww, h.z + eh.z * ww
  for root in pairs(RAG_LIMB_BONES) do
    local a, er = acc.dirs[root], e[root]
    local a1, a2, e1, e2 = a[1], a[2], er[1], er[2]
    a1.x, a1.y, a1.z = a1.x + e1.x * ww, a1.y + e1.y * ww, a1.z + e1.z * ww
    a2.x, a2.y, a2.z = a2.x + e2.x * ww, a2.y + e2.y * ww, a2.z + e2.z * ww
  end
end
local function accPose(acc, B, clip, f, wt, str, mir)
  if not clip or wt <= 1e-4 then return end
  local i0 = floor(f); local t = f - i0
  -- (the two frames either side - added in place: no new vectors / tables a frame)
  if 1 - t > 1e-4 then accOne(acc, ragFrameDirs(B, clip, i0, mir), wt * (1 - t)) end
  if t > 1e-4 then accOne(acc, ragFrameDirs(B, clip, i0 + 1, mir), wt * t) end
  if str then for j = 1, 4 do acc.str[j] = acc.str[j] + str[j] * wt end end
  acc.w = acc.w + wt
end
-- (the accumulator: one per ragdoll, emptied each frame)
local function accReset(rg, key)
  key = key or 'accBuf'
  local acc = rg[key]
  if not acc then
    acc = { dirs = {}, head = vec3(0, 0, 0), str = { 0, 0, 0, 0 }, w = 0 }
    for root in pairs(RAG_LIMB_BONES) do acc.dirs[root] = { vec3(0, 0, 0), vec3(0, 0, 0) } end
    rg[key] = acc
  end
  acc.head.x, acc.head.y, acc.head.z = 0, 0, 0
  for root in pairs(RAG_LIMB_BONES) do
    local d = acc.dirs[root]
    d[1].x, d[1].y, d[1].z = 0, 0, 0
    d[2].x, d[2].y, d[2].z = 0, 0, 0
  end
  acc.str[1], acc.str[2], acc.str[3], acc.str[4] = 0, 0, 0, 0
  acc.w = 0
  return acc
end
-- (a vector normalised in place)
local function nzIn(v)
  local l = sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
  if l > 1e-6 then v.x, v.y, v.z = v.x / l, v.y / l, v.z / l end
  return v
end
local function accNorm(acc)
  nzIn(acc.head)
  for root in pairs(RAG_LIMB_BONES) do local d = acc.dirs[root]; nzIn(d[1]); nzIn(d[2]) end
end

-- a blend space at (yaw, pitch): its samples' weights (bilinear over the grid) - calls
-- add(clipName, frame or nil, weight)
local function bsSeg(arr, v)
  v = min(arr[#arr], max(arr[1], v))
  for j = 1, #arr - 1 do
    if v <= arr[j + 1] then return j, (v - arr[j]) / max(1e-6, arr[j + 1] - arr[j]) end
  end
  return #arr - 1, 1
end
local function bsCell(bs, add, row, col, w2)
  if w2 <= 1e-4 then return end
  local c = bs.clips[bs.rows[row][col]]
  if type(c) == 'table' then for _, nm in ipairs(c) do add(nm, nil, w2 / #c) end else add(c, nil, w2) end
end
local function bsSample(bs, yaw, pitch, add, wt)
  local j, ty = bsSeg(bs.yaw, yaw)
  if bs.frames then
    add(bs.clip, bs.frames[j] / 2, wt * (1 - ty)); add(bs.clip, bs.frames[j + 1] / 2, wt * ty)
    return
  end
  local r, tp = bsSeg(bs.pitch, pitch)
  bsCell(bs, add, r, j, wt * (1 - ty) * (1 - tp)); bsCell(bs, add, r, j + 1, wt * ty * (1 - tp))
  bsCell(bs, add, r + 1, j, wt * (1 - ty) * tp); bsCell(bs, add, r + 1, j + 1, wt * ty * tp)
end

-- this frame's target (rg.target): the Ragdoll state machine (In Air / On Ground) and its blends
function ragAnimUpdate(rg, dt)
  local C, B = botClips and botClips(), botData and botData()
  if not (C and B and C.rag_flail_armsfirst and C.rag_poses_onground) then rg.target = nil; return end
  if rg.settle and rg.settle.clip and C[rg.settle.clip] then
    local acc = accReset(rg)
    accPose(acc, B, C[rg.settle.clip], rg.settle.f or 0, 1, rg.settle.whole and RAG_STR.settleWhole or RAG_STR.settle, rg.settle.mir)
    accNorm(acc)
    rg.target = acc
    return
  end
  local tti, yaw, pitch = rg.tti or 1, rg.yaw or 0, rg.pitch or 0
  local a = rg.anim
  if not a then
    -- (entry, the conduit: injured or the ground near - on the ground; else in the air)
    local down = rg.injury ~= 'None' or (tti <= 0.3 and not rg.carId)       -- (thrown by a car: in the air from the start)
    a = { st = down and 'ground' or 'air', g = down and 1 or 0, stT = 0, reach = tti <= 0.5 and 1 or 0, reachOn = tti <= 0.5,
          reachT = 0, flailT = 0, roll = 0 }
    rg.anim = a
  end
  a.stT = a.stT + dt
  if a.st == 'air' and tti <= 0.2 then
    a.st, a.stT = 'ground', 0
    a.xf = { from = a.g, to = 1, t = 0, dur = 1.0, curve = true }        -- (In Air -> On Ground: 1 s, the fall-to-ground curve)
  elseif a.st == 'ground' and (a.stT > 0.5 or (rg.flying and a.stT > 0.15)) and tti > 0.5 then
    a.st, a.stT = 'air', 0
    a.xf = { from = a.g, to = 0, t = 0, dur = 0.5 }                     -- (On Ground -> In Air: 0.5 s)
  end
  if a.xf then
    local x = a.xf
    x.t = x.t + dt
    local u = min(1, x.t / x.dur)
    if x.curve then u = fallCurve(u) end
    a.g = x.from + (x.to - x.from) * u
    if x.t >= x.dur then a.xf = nil end
  end
  -- in the air: reaching for the ground once it's 0.5 s away (blend in 0.2 s, out 0.75 s; the
  -- reach starts over each time it comes on)
  local want = tti <= 0.5
  if want and not a.reachOn then a.reachT = 0 end
  a.reachOn = want
  if want then a.reach = min(1, a.reach + dt / 0.2) else a.reach = max(0, a.reach - dt / 0.75) end
  a.reachT, a.flailT = a.reachT + dt, a.flailT + dt
  -- on the ground: rolling, by how hard he's rolling (alpha eased in at 5/s, out at 1/s)
  local rt = min(1, rg.rollAmt or 0)
  a.roll = a.roll + (rt - a.roll) * min(1, dt * (rt > a.roll and 5 or 1))

  local acc = accReset(rg)
  local wAir, wGround = 1 - a.g, a.g
  -- in the air: Flail (looping) / Reach (1.5x, held at its end)
  if wAir > 1e-3 then
    local function flail(nm, _, w2) local c = C[nm]; if c then accPose(acc, B, c, (a.flailT * c.fps) % max(1, c.n - 1), w2, RAG_STR.flail) end end
    local function reach(nm, _, w2) local c = C[nm]; if c then accPose(acc, B, c, min(c.n - 1, a.reachT * c.fps * 1.5), w2, RAG_STR.reach) end end
    bsSample(RAG_BS.Flail, yaw, pitch, flail, wAir * (1 - a.reach))
    bsSample(RAG_BS.Reach, yaw, pitch, reach, wAir * a.reach)
  end
  -- on the ground: the lying poses (or an injured one) and the rolling ones
  if wGround > 1e-3 then
    local function pose(str) return function(nm, f, w2) accPose(acc, B, C[nm], f or 0, w2, str) end end
    local wLie = wGround * (1 - a.roll)
    if rg.injury ~= 'None' and C.rag_poses_injured and RAG_INJURED_T[rg.injury] then
      accPose(acc, B, C.rag_poses_injured, RAG_INJURED_T[rg.injury] * C.rag_poses_injured.fps, wLie, RAG_STR[rg.injury])
    else
      bsSample(RAG_BS.OnGround, yaw, pitch, pose(RAG_STR.ground), wLie)
    end
    if C.rag_poses_rolling then bsSample(RAG_BS.Rolling, yaw, pitch, pose(RAG_STR.rolling), wGround * a.roll) end
  end
  if acc.w < 1e-4 then rg.target = nil; return end
  for j = 1, 4 do acc.str[j] = acc.str[j] / acc.w end
  accNorm(acc)
  rg.target = acc
end

-- SETTLING BEFORE GETTING UP: which get-up's first pose to bring him to, by how he's lying - on his back,
-- front, or either side (the side ones: whichever of the two lies on that side, worked out from the clip)
RAG_SETTLE_ON = true
RAG_AIR_LOOP_RATE = 2.0                  -- the fall loops in the air played this much faster (panic)
RAG_SETTLE_POSE_T = 0.8                  -- settling this long (s)
RAG_SETTLE_RELEASE_T = 0.3               -- settling: first letting go of what he was doing (holding a leg...) this long (s)
RAG_SETTLE_LIMB_V = 1.0                  -- not settled / got up while any part of him moves faster than this (m/s) ...
RAG_SETTLE_LIMB_WAIT = 2.0               -- ... for this long past still at most (s)
RAG_SETTLE_WHOLE_T = 1.2                 -- settling his whole body (lying unlike any get-up's start): this long (s)
RAG_SETTLE_SKIP = 0.6                    -- the get-up chosen first: its start this like how he lies (pose match) - no settling, straight up
local settleSide = nil
function ragSettleClip(fwd, lr)
  local fl = fwd:length(); if fl < 1e-6 then return 'rag_getup_stand_b' end
  local fz = fwd.z / fl
  if fz > 0.55 then return 'rag_getup_stand_b' end
  if fz < -0.55 then return 'rag_getup_stand_f' end
  local leftDown = lr.z < 0
  if not settleSide then
    settleSide = {}
    local C, B = botClips and botClips(), botData and botData()
    for _, nm in ipairs({ 'rag_getup_stand_l', 'rag_getup_stand_r' }) do
      local c = C and C[nm]
      if c and B and botClipFK then
        local okF, H = pcall(botClipFK, B, c, 0, false)
        if okF and H then
          local zl, zr = H[B.idx.LeftUpLeg], H[B.idx.RightUpLeg]
          if zl and zr then settleSide[nm] = (zl.z < zr.z) end      -- (true: lying on his left side)
        end
      end
    end
  end
  for nm, ld in pairs(settleSide) do if ld == leftDown then return nm end end
  return leftDown and 'rag_getup_stand_l' or 'rag_getup_stand_r'
end

-- THE AIR'S CLIP POSES (asked for by the physics body - luarag's R.airAct - by name and how long it's held it):
-- the pose to drive toward, from the animation: falling calmly (the jump's fall loops), the start (a hit
-- victim's frames), flailing (the free library's fall loops), grabbing at the air (the reaches, toward
-- where he fell from) - returned as a target (dirs, head, str) like ragAnimUpdate's
local AIR_CLIPS = { calm = { 'rag_jump_loop_fall', 'rag_m_relaxed_jump_loop_fall' },
                    fallloop = { 'rag_fallloop_01_l', 'rag_fallloop_02_l' },
                    flail = { 'rag_flail_armsfirst', 'rag_flail_armsdown', 'rag_flail_legsfirst' } }
RAG_AIR_FLAIL_RATE = 1.8                 -- the flail clips in a long fall played this much faster (thrashing), back and forth
function ragAirTarget(rg, req)
  local C, B = botClips and botClips(), botData and botData()
  if not (C and B and req and req.clip) then return nil end
  local acc = accReset(rg, 'airAccBuf')
  local t = req.t or 0
  -- (where he came off: taken at the first air pose asked for - just off the edge)
  if not rg.airFrom and rg.pts and rg.idx then rg.airFrom = rg.pts[rg.idx.Hips].p + vec3(0, 0, 1.2) end
  if req.clip == 'grab' then
    -- (toward where he came off: yaw round his body from his front, + to his right; pitch + toward his head)
    local O, X, Y, Z = ragTorso(rg)
    local hp = rg.pts[rg.idx.Hips].p
    rg.airFrom = rg.airFrom or (hp + vec3(0, 0, 1.0))
    local d = rg.airFrom - hp
    local l = d:length()
    if l < 0.3 then d = Z; l = 1 end
    d = d * (1 / l)
    local yaw = math.deg(atan2(d:dot(X * -1), d:dot(Y * -1)))
    local pitch = math.deg(math.asin(clampN(d:dot(Z), -1, 1)))
    local function reach(nm, _, w2) local c = C[nm]; if c then accPose(acc, B, c, min(c.n - 1, t * c.fps * 1.5), w2, RAG_STR.air) end end
    bsSample(RAG_BS.Reach, yaw, pitch, reach, 1)
  else
    local set = AIR_CLIPS[req.clip]
    if not set then return nil end
    -- (one of the set, kept for the whole of this pose)
    if rg.airPickFor ~= req.n then rg.airPickFor, rg.airPick, rg.airMir = req.n, set[math.random(#set)], math.random() < 0.5 end
    local c = C[rg.airPick] or C[set[1]]
    if not c then return nil end
    local f
    -- (panicking: the loops played fast)
    if req.clip == 'calm' then f = (t * c.fps) % max(1, c.n - 1)
    elseif req.clip == 'flail' then
      -- (thrashing: played fast, forward then back - no jump at the loop's end - either way round)
      local L = max(1, c.n - 1)
      local u = (t * c.fps * RAG_AIR_FLAIL_RATE) % (2 * L)
      f = u <= L and u or 2 * L - u
    else f = (t * c.fps * RAG_AIR_LOOP_RATE) % max(1, c.n - 1) end           -- (looped)
    accPose(acc, B, c, f, 1, RAG_STR.air, req.clip == 'flail' and rg.airMir or nil)
  end
  if acc.w < 1e-4 then return nil end
  for j = 1, 4 do acc.str[j] = acc.str[j] / acc.w end
  accNorm(acc)
  return acc
end

-- his body holding together like a person's: the joints driven toward the pose (rg.target), limbs not
-- flailing loose against the torso, joints within their range (hips, shoulders), and
-- arms / legs never through his own body or each other
function ragBody(rg, h, selfCol)
  local P, I = rg.pts, rg.idx
  local O, X, Y, Z = ragTorso(rg)
  local fwd = Y * -1                                               -- (y is his back: the front is -y)
  -- the torso's own motion (the limbs swing against it)
  local vt, nt = vec3(0, 0, 0), 0
  for nm in pairs(RAG_CORE) do local q = P[I[nm]]; vt = vt + (q.p - q.pp); nt = nt + 1 end
  vt = vt * (1 / nt)
  for _, q in ipairs(P) do
    if not RAG_CORE[q.name] then
      local v = q.p - q.pp
      q.pp = q.p - (vt + (v - vt) * (rg.flying and RAG_LIMB_DAMP_AIR or RAG_LIMB_DAMP))
    end
  end
  -- the drive: each limb's upper bone turned toward its direction in the pose (against the torso),
  -- the lower bone toward its own against the upper bone as it really is (parent space), the neck
  -- likewise - each at its part's strength (pairs pulled together: the body as a whole is never
  -- pushed along by its own drive). The hit's animation, while it lasts: its pose, at full strength.
  local tg, hd, hw = rg.target, rg.hitDirs, rg.hitW or 0
  local function W(v) return X * v.x + Y * v.y + Z * v.z end
  -- (overdamped, like the profile's damping ratio 3: the bones are turned without being flung -
  -- RAG_DRIVE_KICK of the move becomes speed)
  local function drive(A, Bq, dir, len, s)
    -- (plain numbers: no vector temporaries)
    local ap, bp = A.p, Bq.p
    local dx, dy, dz = ap.x + dir.x * len - bp.x, ap.y + dir.y * len - bp.y, ap.z + dir.z * len - bp.z
    local k = s / (A.im + Bq.im)
    local kb, ka = k * Bq.im, -k * A.im
    local keep = 1 - RAG_DRIVE_KICK
    Bq.p = vec3(bp.x + dx * kb, bp.y + dy * kb, bp.z + dz * kb); A.p = vec3(ap.x + dx * ka, ap.y + dy * ka, ap.z + dz * ka)
    local bq, aq = Bq.pp, A.pp
    kb, ka = kb * keep, ka * keep
    Bq.pp = vec3(bq.x + dx * kb, bq.y + dy * kb, bq.z + dz * kb); A.pp = vec3(aq.x + dx * ka, aq.y + dy * ka, aq.z + dz * ka)
  end
  local kd = 1
  local function damp(A, Bq)
    -- (between the pair, shared by mass: the body's own momentum kept)
    local ap, aq, bp, bq = A.p, A.pp, Bq.p, Bq.pp
    local f = 1 - kd
    local dx = ((bp.x - bq.x) - (ap.x - aq.x)) * f
    local dy = ((bp.y - bq.y) - (ap.y - aq.y)) * f
    local dz = ((bp.z - bq.z) - (ap.z - aq.z)) * f
    local wsum = A.im + Bq.im
    local fb, fa = Bq.im / wsum, A.im / wsum
    Bq.pp = vec3(bq.x + dx * fb, bq.y + dy * fb, bq.z + dz * fb)
    A.pp = vec3(aq.x - dx * fa, aq.y - dy * fa, aq.z - dz * fa)
  end
  -- (settled against something: the muscles ease off - a limb held into a kerb / wall by its pose
  -- target would otherwise shake there for ever)
  local relax = 1 - 0.85 * min(1, max(0, ((rg.stillT or 0) - RAG_SETTLE_T) / 0.5))
  -- (flying: the muscles mostly let go - his own momentum moves him; just hit by a car: limp)
  -- (flying: the legs and torso let go - the throw and his spin move them; the arms keep their
  -- strength - the flail and the reach for the ground are theirs, as the sample's. Just hit by a car:
  -- limp a moment, the muscles back over the next 0.3 s)
  local limpK = 1
  if rg.carId and RAG_HIT_LIMP_T then limpK = min(1, max(0, (rg.t - RAG_HIT_LIMP_T) / 0.3)) end
  if rg.landLimpT then limpK = limpK * min(1, max(0.1, (rg.t - rg.landLimpT - RAG_LAND_LIMP_T) / 0.4)) end
  local legK = (rg.flying and RAG_AIR_DRIVE or 1) * limpK
  local armK = (rg.flying and RAG_AIR_ARMS or 1) * limpK
  local dampLeg = rg.flying and RAG_AIR_DAMP or 1
  local dampArm = rg.flying and RAG_AIR_DAMP_ARMS or 1
  if rg.carId and RAG_HIT_LIMP_T and rg.t < RAG_HIT_LIMP_T + 0.3 then dampLeg, dampArm = dampLeg * 0.2, dampArm * 0.2 end
  local dampK = dampLeg
  local function share(m) return 1 - math.exp(-RAG_DRIVE_RATE * relax * max(0, m) * h) end
  if tg or (hd and hw > 0) then
    for _, L in ipairs(rg.limbs) do
      local S, M, E = P[L[1]], P[L[2]], P[L[3]]
      local d = tg and tg.dirs[S.name]
      local u, l, m
      if d then u, l = W(d[1]), W(d[2]); m = (L[7] == 'arm') and tg.str[3] * armK or tg.str[4] * legK end
      local dampK = (L[7] == 'arm') and dampArm or dampLeg
      if hd and hw > 0 and hd[L] then
        local ua, la = nz(W(hd[L][1])), nz(W(hd[L][2]))
        if u then u, l = nz(u * (1 - hw) + ua * hw), nz(l * (1 - hw) + la * hw); m = m * (1 - hw) + hw
        else u, l, m = ua, la, hw end
      end
      -- (the damping: the elbow / knee's speed against the shoulder / hip, the hand / foot's against
      -- the elbow / knee, dying away at the part's strength - as the profile's damping ratio does)
      if m then
        kd = math.exp(-RAG_DRIVE_DAMP * dampK * max(0, m) * h)
        damp(S, M); damp(M, E)
        if L[8] then damp(E, P[L[8]]) end
      end
      if u then
        -- (never asked past the hip's / shoulder's range: the drive and the limit would fight)
        local out = X * L[6]
        local nd
        if L[7] == 'leg' then nd = ragSwingClamp(u, Z * -1, fwd, out, RAG_HIP_LIM[2], RAG_HIP_LIM[1], RAG_HIP_LIM[4], RAG_HIP_LIM[3])
        else nd = ragSwingClamp(u, out, Z, fwd, RAG_SHO_LIM[2], RAG_SHO_LIM[1], RAG_SHO_LIM[4], RAG_SHO_LIM[3]) end
        if nd then u = nz(nd) end
        local s = share(m)
        drive(S, M, u, L[4], s)
        local ua = nz(M.p - S.p)
        l = swingRot(u, ua, l)                                          -- (parent space: with the upper bone as it is)
        -- (knees only bend forward, elbows back: a pose a little past straight is held straight -
        -- the hinge rule below would fight it)
        local lp = l - ua * l:dot(ua)
        local c = lp:dot(fwd) * (L[7] == 'leg' and 1 or -1)
        if c > 0 then l = nz(l - fwd * (c * (L[7] == 'leg' and 1 or -1))) end
        drive(M, E, l, L[5], s)
      end
    end
    if tg and rg.neck then
      local C2, Hd = P[I.Spine2], P[I.Head]
      local kd = math.exp(-RAG_DRIVE_DAMP * dampK * max(0, tg.str[1]) * h)
      local dv = ((Hd.p - Hd.pp) - (C2.p - C2.pp)) * (1 - kd)
      local wsum = C2.im + Hd.im
      Hd.pp = Hd.pp + dv * (Hd.im / wsum)
      C2.pp = C2.pp - dv * (C2.im / wsum)
      drive(C2, Hd, nz(W(tg.head)), rg.neck, share(tg.str[1] * armK))
    end
  end
  -- joint ranges: the thigh / upper arm turned back within its range about the hip / shoulder (the
  -- rest of the limb carried along; its speed on into the limit stopped - no kick back out)
  for _, L in ipairs(rg.limbs) do
    local S, E = P[L[1]], P[L[2]]
    local rel = E.p - S.p
    local len = rel:length()
    if len > 1e-4 then
      local dir = rel * (1 / len)
      local out = X * L[6]
      local nd
      if L[7] == 'leg' then
        local lim = RAG_HIP_LIM
        nd = ragSwingClamp(dir, Z * -1, fwd, out, lim[2], lim[1], lim[4], lim[3])
      else
        local lim = RAG_SHO_LIM
        nd = ragSwingClamp(dir, out, Z, fwd, lim[2], lim[1], lim[4], lim[3])
      end
      if nd then
        local d = (S.p + nd * len - E.p) * RAG_LIMIT_K
        local dl = d:length()
        if dl > 1e-6 then
          local n = d * (1 / dl)
          for _, ii in ipairs({ L[2], L[3], L[8] }) do
            local q = P[ii]
            q.p = q.p + d; q.pp = q.pp + d
            local vn = (q.p - q.pp):dot(n) - (S.p - S.pp):dot(n)
            if vn < 0 then q.pp = q.pp + n * vn end
          end
        end
      end
    end
  end
  -- self-collision: points along each limb against the torso, the head and the other limbs
  if not selfCol then return end
  local caps = rg.caps
  for ci, A in ipairs(caps) do
    if A[4] ~= 'torso' and A[4] ~= 'head' then
      local a, b = P[I[A[1]]], P[I[A[2]]]
      local rootLimb = (A[1] == 'LeftArm' or A[1] == 'RightArm' or A[1] == 'LeftUpLeg' or A[1] == 'RightUpLeg')
      for ti = 1, 2 do
        local t = SELF_T[ti]
        -- (scalar maths - this runs ~150 times a step; vectors only made on a contact)
        local ap, bp = a.p, b.p
        local qx, qy, qz = ap.x + (bp.x - ap.x) * t, ap.y + (bp.y - ap.y) * t, ap.z + (bp.z - ap.z) * t
        for cj, Bc in ipairs(caps) do
          -- (not its own limb; an upper arm is fine against the chest it hangs from)
          if cj ~= ci and Bc[4] ~= A[4] and not (Bc[4] == 'torso' and rootLimb and t < 1) then
            local c1, c2 = P[I[Bc[1]]], P[I[Bc[2]]]
            local p1, p2 = c1.p, c2.p
            local ex, ey, ez = p2.x - p1.x, p2.y - p1.y, p2.z - p1.z
            local tt = ((qx - p1.x) * ex + (qy - p1.y) * ey + (qz - p1.z) * ez) / max(ex * ex + ey * ey + ez * ez, 1e-9)
            tt = min(1, max(0, tt))
            local dx, dy, dz = qx - (p1.x + ex * tt), qy - (p1.y + ey * tt), qz - (p1.z + ez * tt)
            local rr = Bc[3] + A[3]
            local d2 = dx * dx + dy * dy + dz * dz
            if d2 < rr * rr then
              local dl = sqrt(d2)
              local nrm = dl > 1e-5 and vec3(dx / dl, dy / dl, dz / dl) or fwd
              local pen = rr - dl
              -- (shared by mass: the limb moved out, the other part a little the other way)
              local wl = a.im * (1 - t) + b.im * t
              local wo = c1.im * (1 - tt) + c2.im * tt
              local k = pen / max(wl + wo, 1e-6)
              local da, db = nrm * (k * a.im * (1 - t)), nrm * (k * b.im * t)
              local e1, e2 = nrm * (-k * c1.im * (1 - tt)), nrm * (-k * c2.im * tt)
              a.p, a.pp = a.p + da, a.pp + da
              b.p, b.pp = b.p + db, b.pp + db
              c1.p, c1.pp = c1.p + e1, c1.pp + e1
              c2.p, c2.pp = c2.p + e2, c2.pp + e2
              qx, qy, qz = a.p.x + (b.p.x - a.p.x) * t, a.p.y + (b.p.y - a.p.y) * t, a.p.z + (b.p.z - a.p.z) * t
            end
          end
        end
      end
    end
  end
end

SELF_T = { 0.5, 1.0 }
RAG_HINGES = { { 'LeftUpLeg', 'LeftLeg', 'LeftFoot', 1 }, { 'RightUpLeg', 'RightLeg', 'RightFoot', 1 },
  { 'LeftArm', 'LeftForeArm', 'LeftHand', -1 }, { 'RightArm', 'RightForeArm', 'RightHand', -1 } }

-- his momentum (Verlet: each point's speed its move this step): centre of mass, linear, angular
-- (about the centre of mass) - for keeping them through his own muscles' pull in the air
function ragMomentum(rg, h)
  -- (scalar maths: no vectors made per point)
  local pts = rg.pts
  local cx, cy, cz, ms = 0, 0, 0, 0
  for i = 1, #pts do local q = pts[i]; local m = 1 / q.im; local p = q.p; cx, cy, cz = cx + p.x * m, cy + p.y * m, cz + p.z * m; ms = ms + m end
  cx, cy, cz = cx / ms, cy / ms, cz / ms
  local Px, Py, Pz, Lx, Ly, Lz = 0, 0, 0, 0, 0, 0
  local ih = 1 / h
  for i = 1, #pts do
    local q = pts[i]
    local m = 1 / q.im
    local p, pp = q.p, q.pp
    local vx, vy, vz = (p.x - pp.x) * ih, (p.y - pp.y) * ih, (p.z - pp.z) * ih
    local rx, ry, rz = p.x - cx, p.y - cy, p.z - cz
    Px, Py, Pz = Px + vx * m, Py + vy * m, Pz + vz * m
    Lx, Ly, Lz = Lx + (ry * vz - rz * vy) * m, Ly + (rz * vx - rx * vz) * m, Lz + (rx * vy - ry * vx) * m
  end
  return { cx = cx, cy = cy, cz = cz, Px = Px, Py = Py, Pz = Pz, Lx = Lx, Ly = Ly, Lz = Lz, m = ms,
    c = vec3(cx, cy, cz), P = vec3(Px, Py, Pz), L = vec3(Lx, Ly, Lz) }
end
function ragRestoreMomentum(rg, h, m0)
  local m1 = ragMomentum(rg, h)
  local pts = rg.pts
  -- (the linear: everyone's speed shifted back by the difference)
  local dvx, dvy, dvz = (m0.Px - m1.Px) / m1.m, (m0.Py - m1.Py) / m1.m, (m0.Pz - m1.Pz) / m1.m
  -- (the angular: a spin about the centre of mass making up the difference - I^-1 dL)
  local cx, cy, cz = m1.cx, m1.cy, m1.cz
  local Ixx, Iyy, Izz, Ixy, Ixz, Iyz = 0, 0, 0, 0, 0, 0
  for i = 1, #pts do
    local q = pts[i]
    local m = 1 / q.im
    local p = q.p
    local rx, ry, rz = p.x - cx, p.y - cy, p.z - cz
    Ixx = Ixx + m * (ry * ry + rz * rz); Iyy = Iyy + m * (rx * rx + rz * rz); Izz = Izz + m * (rx * rx + ry * ry)
    Ixy = Ixy - m * rx * ry; Ixz = Ixz - m * rx * rz; Iyz = Iyz - m * ry * rz
  end
  local Lx, Ly, Lz = m0.Lx - m1.Lx, m0.Ly - m1.Ly, m0.Lz - m1.Lz
  -- (3x3 solve - Cramer)
  local a, b, c_, d, e, f, g, hh, i = Ixx, Ixy, Ixz, Ixy, Iyy, Iyz, Ixz, Iyz, Izz
  local det = a * (e * i - f * hh) - b * (d * i - f * g) + c_ * (d * hh - e * g)
  local ox, oy, oz = 0, 0, 0
  if abs(det) > 1e-9 then
    ox = (Lx * (e * i - f * hh) - b * (Ly * i - f * Lz) + c_ * (Ly * hh - e * Lz)) / det
    oy = (a * (Ly * i - f * Lz) - Lx * (d * i - f * g) + c_ * (d * Lz - Ly * g)) / det
    oz = (a * (e * Lz - Ly * hh) - b * (d * Lz - Ly * g) + Lx * (d * hh - e * g)) / det
    local ol = sqrt(ox * ox + oy * oy + oz * oz)
    if ol > 20 then ox, oy, oz = ox * 20 / ol, oy * 20 / ol, oz * 20 / ol end
  end
  for k = 1, #pts do
    local q = pts[k]
    local p, pp = q.p, q.pp
    local rx, ry, rz = p.x - cx, p.y - cy, p.z - cz
    local ax = dvx + (oy * rz - oz * ry)
    local ay = dvy + (oz * rx - ox * rz)
    local az = dvz + (ox * ry - oy * rx)
    q.pp = vec3(pp.x - ax * h, pp.y - ay * h, pp.z - az * h)
  end
end

-- a vehicle without triangles to go by: its box (lying on its top, shoved by its sides)
function ragCarBox(rg, V, n, h, dt)
  local pts = rg.pts
  local iu, bu = 3, 0
  for k = 1, 3 do if abs(V.ax[k].z) > bu then iu, bu = k, abs(V.ax[k].z) end end
  for i = 1, n do
    local P = pts[i]
    local rel = P.p - V.c
    local inside = true
    local pl = {}
    for k = 1, 3 do
      pl[k] = rel:dot(V.ax[k])
      if abs(pl[k]) > V.ex[k] + P.r then inside = false; break end
    end
    if inside then
      rg.vehIn = rg.vehIn + 1
      local top = vehTopNear and vehTopNear(V.id, P.p, 0.35)
      local vVeh = V.vel
      -- (only a little below its top: up on to it; deeper - a step up to the windscreen, its
      -- front - it's a face: pushed along by it, not thrown up on to it)
      if top and P.p.z > top - 0.15 then
        -- on its top: rests on it, carried along by it
        if P.p.z < top + P.r then
          local v = (P.p - P.pp) / h                                   -- (its speed before it's moved out)
          P.p = vec3(P.p.x, P.p.y, top + P.r)
          local vt = vec3(v.x, v.y, 0) + (vec3(vVeh.x, vVeh.y, 0) - vec3(v.x, v.y, 0)) * 0.5
          P.pp = P.p - vec3(vt.x, vt.y, max(v.z, vVeh.z)) * h
        end
      else
        -- its side: a car moving into him shoves him the way it's going (at its speed - never
        -- jumping out through whichever face is nearest, which flips about); one standing
        -- still: out through its nearest side, a little at a time
        local hv = vec3(vVeh.x, vVeh.y, 0)
        local nrm, pen
        if hv:length() > 1.0 then
          nrm = hv:normalized()
          pen = min(RAG_CAR_PUSH, hv:length() * dt)
        else
          local bestK, bestPen
          for k = 1, 3 do
            if k ~= iu then
              local pk = V.ex[k] + P.r - abs(pl[k])
              if not bestPen or pk < bestPen then bestK, bestPen = k, pk end
            end
          end
          if bestK then
            nrm = V.ax[bestK] * (pl[bestK] >= 0 and 1 or -1)
            nrm = vec3(nrm.x, nrm.y, 0)
            nrm = nrm:length() > 1e-4 and nrm:normalized() or nil
            pen = min(RAG_CAR_PUSH, bestPen)
          end
        end
        if nrm then
          local v = (P.p - P.pp) / h                                   -- (its speed before it's moved)
          P.p = P.p + nrm * pen
          local vn, vvn = v:dot(nrm), vVeh:dot(nrm)
          if vn < vvn then v = v + nrm * (vvn - vn) end
          P.pp = P.p - v * h
        end
      end
    end
  end
end

-- vehicles near him this frame: box, velocity
local function nearVehicles(w, c)
  local list = {}
  pcall(function()
    for _, v in ipairs(getAllVehicles and getAllVehicles() or {}) do
      local id = v:getId()
      -- (far ones skipped cheaply first - working out every car's box each frame was costly with traffic)
      local okP, vp = pcall(function() return vec3(v:getPosition()) end)
      if id ~= w.vid and (not okP or (vp - c):length() < 14) then
        local ctr, axs, ex = vehBoxNow(id, v)                        -- (its box where it is now)
        if ctr and (ctr - c):length() < 10 then
          list[#list + 1] = { id = id, c = ctr, ax = axs, ex = ex, vel = vec3(v:getVelocity()) }
        end
      end
    end
  end)
  return list
end
ragNearVehicles = nearVehicles

-- the sample's Ragdoll_UpdateBehaviors, once a frame: velocities, where / when he'll hit, the roll
-- (steering, slopes) and gravity
function ragBehaviors(w, rg, dt, h)
  local P, I = rg.pts, rg.idx
  -- velocities: the centre of mass (against last frame), the chest's own (its last step)
  local com, msum = vec3(0, 0, 0), 0
  for _, q in ipairs(P) do local m = 1 / q.im; com = com + q.p * m; msum = msum + m end
  com = com * (1 / msum)
  rg.comV = rg.com and (com - rg.com) * (1 / max(dt, 1e-3)) or vec3(0, 0, 0)
  rg.com = com
  local ch = P[I.Spine2]
  rg.spineV = (ch.p - ch.pp) * (1 / max(rg.h or h, 1e-4))
  rg.speed = rg.spineV:length()
  local touch = 0
  for _, q in ipairs(P) do if q.p.z < q.floor + q.r + 0.03 then touch = touch + 1 end end
  -- (coming down on to the ground fast: limp a moment - the muscles' pull against the ground as
  -- he lands turned him round on to whichever side the pose wanted, like being spun to land a way)
  if touch > 0 and (rg.prevTouch or 0) == 0 and rg.comV:length() > RAG_LAND_LIMP_V then rg.landLimpT = rg.t end
  rg.prevTouch = touch
  rg.touch = touch

  -- where / when he'll hit (Ragdoll_UpdateImpactDirection): a projectile path from the sample's
  -- RagdollTrace socket (spine_03, 20 cm on up the spine: the chest point) at the chest's speed, a
  -- 0.2 m sphere, 1 s ahead in 0.1 s steps; the direction to where it hits, against his body (yaw
  -- round from his front, + right; pitch + toward his head)
  local O = P[I.Spine2].p
  local v = rg.spineV
  local gz = -RAG_GRAVITY * (rg.gravK or 1)
  local hitP, tHit
  local under = ray(O + UPV * 0.3, UPV * -1, 0.3 + RAG_TRACE_RADIUS)
  if under then hitP, tHit = O + UPV * (0.3 - under), 0 end                -- (on the ground: right under him)
  local dtS, steps = 1 / RAG_TRACE_HZ, floor(RAG_TRACE_TIME * RAG_TRACE_HZ + 0.5)
  if not hitP then
    -- the static world
    local prev = O
    for i = 1, steps do
      local t = i * dtS
      local p = O + v * t + UPV * (0.5 * gz * t * t)
      local d = p - prev
      local l = d:length()
      if l > 1e-4 then
        local dir = d * (1 / l)
        local th = ray(prev, dir, l + RAG_TRACE_RADIUS)
        if th then hitP = prev + dir * th; tHit = t - dtS + dtS * min(1, max(0, th - RAG_TRACE_RADIUS) / l); break end
      end
      local gd = ray(p + UPV * 0.5, UPV * -1, 0.5 + RAG_TRACE_RADIUS)
      if gd then hitP = p - UPV * (gd - 0.5); tHit = t; break end
      prev = p
    end
    if not hitP then hitP, tHit = prev, RAG_TRACE_TIME end
  end
  -- vehicles: his path against each one (as if it stood still - he moves at his speed less its):
  -- a car carrying him along, or the one that's just hit him, is only hit if he comes down on to it
  if tHit > 0 then
    for _, V in ipairs(rg.vehs or {}) do
      local rv = v - V.vel
      if V.id == rg.carId and rg.t < 0.6 and rv.z > -1 then goto nextV end
      local prev = O
      for i = 1, steps do
        local t = i * dtS
        if t >= tHit + 1e-6 then break end
        local p = O + rv * t + UPV * (0.5 * gz * t * t)
        local d = p - prev
        local l = d:length()
        if l > 1e-4 then
          local dir = d * (1 / l)
          local th = vehMeshRay and vehMeshRay(V.id, prev, dir, l + RAG_TRACE_RADIUS)
          if th == false then
            -- (no triangles: its box)
            local rel, inside = p - V.c, true
            for k = 1, 3 do if abs(rel:dot(V.ax[k])) > V.ex[k] + RAG_TRACE_RADIUS then inside = false; break end end
            if inside then th = l end
          end
          if th then
            local tt = t - dtS + dtS * min(1, max(0, th - RAG_TRACE_RADIUS) / l)
            if tt < tHit then hitP, tHit = O + (prev + dir * th - O), tt end
            break
          end
        end
        prev = p
      end
      ::nextV::
    end
  end
  rg.tti = tHit
  local _, X, Y, Z = ragTorso(rg)
  local dvec = hitP - O
  if dvec:length() < 1e-3 then dvec = UPV * -1 end
  local fw, rt, up = dvec:dot(Y * -1), dvec:dot(X * -1), dvec:dot(Z)
  rg.yaw = math.deg(atan2(rt, fw))
  rg.pitch = math.deg(atan2(up, sqrt(fw * fw + rt * rt)))

  -- gravity (Ragdoll_UpdateGravity): off once falling faster than terminal speed
  rg.gravK = (rg.comV.z <= -RAG_TERMINAL) and 0 or 1
end

-- one frame of the ragdoll; true once he's come to rest (then up he gets)
RAG_FOLLOW_VEH = true                    -- the walker led under him by its own script (false: put there every frame)
RAG_FOLLOW_SNAP = 2.5                    -- (further off than this: put there)
function ragdollStep(w, dt)
  local rg = w.rag
  if not rg then return true end
  dt = min(0.05, max(0.001, dt or 0.016))
  rg.t = rg.t + dt
  local c0 = os.clock()
  local pts, links, mins = rg.pts, rg.links, rg.mins
  local n = #pts
  local h = dt / RAG_SUBSTEPS
  rg.frameN = (rg.frameN or 0) + 1
  -- (the physics body asleep - lying still: nothing worked out at all, every point held exactly where it
  -- lies - running the rest round it each frame and setting him back made him shake in place - till the
  -- jump key gets him up or a moving car comes near)
  local mjS = rg.mj
  if mjS and mjS.asleep then
    local wake = (rg.wantUp or rg.mjKicks) and true or false        -- (or a bullet into him - 35_health)
    if not wake then
      local pel = pts[rg.idx.Hips].p
      local okV, vehs = pcall(function() return ragNearVehicles and ragNearVehicles(w, pel) or {} end)
      for _, V in ipairs(okV and vehs or {}) do
        if V.vel and V.vel:length() > 0.3 then wake = true end
      end
    end
    if not wake then
      for i = 1, n do local P = pts[i]; P.pp = P.p; P.p0 = P.p end
      rg.cpu, rg.frames = (rg.cpu or 0) + (os.clock() - c0), (rg.frames or 0) + 1
      return false
    end
    mjS.asleep, mjS.stillT = nil, 0
    if mjS.last then for i = 1, n do local q = mjS.last[pts[i].name]; if q then pts[i].p, pts[i].pp = q, q end end end
    log('I', logTag, string.format('Physics body: awake again at %.1f s', rg.t))
  end
  -- the ground under each point (the static world), once a frame
  -- (a point that's hardly moved across since its last trace keeps what it found: lying, sliding
  -- slowly - no rays; a toe follows its foot's ground - its own ray only when well apart)
  for i = 1, n do
    local P = pts[i]
    local fa = P.floorAt
    local dx, dy = fa and (P.p.x - fa.x) or 1, fa and (P.p.y - fa.y) or 1
    -- (well up in the air - over a metre above what's below: traced only every 4th frame, the
    -- points taking turns)
    local high = fa and P.p.z - P.floor > 1.0 and (rg.frameN or 0) % 4 ~= i % 4
    -- (a toe: its foot's ground - no ray of its own)
    local footOf = RAG_TOE_FOOT[P.name]
    local foot = footOf and pts[rg.idx[footOf]]
    if foot and foot.floor then P.floor = foot.floor; P.floorAt = P.floorAt or vec3(P.p.x, P.p.y, P.p.z); high = true end
    if not high and (not fa or dx * dx + dy * dy > RAG_FLOOR_REUSE * RAG_FLOOR_REUSE or P.p.z < P.floor - 0.02) then
      local t = ray(P.p + UPV * RAG_STEP_UP, UPV * -1, 4.0)
      P.floor = t and (P.p.z + RAG_STEP_UP - t) or -1e9
      P.floorAt = vec3(P.p.x, P.p.y, P.p.z)
    end
    P.p0 = P.p
  end
  ragBehaviors(w, rg, dt, h)
  rg.h = h
  -- (in the air: nothing under any point within a few cm, no car touching last frame)
  rg.flying = (rg.touch or 0) == 0 and (rg.vehIn or 0) == 0
  -- (his spin: the torso's turn since last frame; the tuck - chosen once - on while he's thrown
  -- about after the first moment, off once he's nearly still)
  do
    local _, X, _, Z = ragTorso(rg)
    if rg.lastX then
      local a1 = math.acos(clampN(Z:dot(rg.lastZ), -1, 1))
      local a2 = math.acos(clampN(X:dot(rg.lastX), -1, 1))
      local om = max(a1, a2) / max(dt, 1e-3)
      rg.spin = (rg.spin or om) + (om - (rg.spin or om)) * min(1, dt * 10)
    end
    rg.lastX, rg.lastZ = X, Z
    -- (after the first impact - thrown, he flails and reaches for the ground first)
    if not rg.hitOnce and ((rg.touch or 0) >= 2 or ((rg.vehIn or 0) > 0 and rg.t > 0.4)) and rg.t > 0.2 then rg.hitOnce = true end
    if rg.flying and rg.anim and (rg.anim.reach or 0) > 0.5 and not rg.logBrace then rg.logBrace = true; log('I', logTag, string.format('Walker ragdoll: bracing for the impact at %.1f s (in %.2f s)', rg.t, rg.tti or -1)) end
  end
  local g = UPV * (-RAG_GRAVITY * (rg.gravK or 1) * h * h)
  -- the hit's animation this frame: each limb's two bones as directions in its torso's frame
  rg.hitW, rg.hitDirs = 0, nil
  local hit = rg.hit
  if hit and rg.t < hit.T then
    local B = botData()
    local okF, H = pcall(botClipFK, B, hit.clip, min(hit.clip.n - 1, hit.f0 + rg.t * hit.clip.fps), false)
    if okF and H then
      local function at(nm) return H[B.idx[nm]] end
      local x = at('LeftUpLeg') - at('RightUpLeg') + at('LeftArm') - at('RightArm')
      x = nz(x)
      local u = at('Spine2') - at('Hips'); u = nz(u - x * u:dot(x))
      local y = u:cross(x)
      local function loc(v) return vec3(v:dot(x), v:dot(y), v:dot(u)) end
      rg.hitDirs = {}
      for _, L in ipairs(rg.limbs) do
        local a, m_, e = pts[L[1]].name, pts[L[2]].name, pts[L[3]].name
        rg.hitDirs[L] = { loc(at(m_) - at(a)), (loc(at(e) - at(m_))) }
      end
      rg.hitW = min(1, (hit.T - rg.t) / RAG_HIT_FADE, rg.t / 0.1)             -- (eased in over the first 0.1 s)
    end
  end
  -- the pose the joints are driven toward this frame (the animation Blueprint's Ragdoll state)
  ragAnimUpdate(rg, dt)
  -- (plain numbers, one new vector per point moved - these passes run ~500 times a frame and the
  -- vector arithmetic's temporaries were most of the ragdoll's time)
  local function pull(A, Bp, rest, k, onlyShort)
    local ap, bp = A.p, Bp.p
    local dx, dy, dz = bp.x - ap.x, bp.y - ap.y, bp.z - ap.z
    local len = sqrt(dx * dx + dy * dy + dz * dz)
    if len <= 1e-6 or (onlyShort and len >= rest) then return end
    local f = (len - rest) / len / (A.im + Bp.im) * k
    local fa, fb = f * A.im, f * Bp.im
    A.p = vec3(ap.x + dx * fa, ap.y + dy * fa, ap.z + dz * fa)
    Bp.p = vec3(bp.x - dx * fb, bp.y - dy * fb, bp.z - dz * fb)
  end
  for sub = 1, RAG_SUBSTEPS do
    local gx, gy, gz = g.x, g.y, g.z
    for i = 1, n do
      local P = pts[i]
      local p, pp = P.p, P.pp
      P.pp = p
      P.p = vec3(p.x + (p.x - pp.x) * RAG_DAMP + gx, p.y + (p.y - pp.y) * RAG_DAMP + gy, p.z + (p.z - pp.z) * RAG_DAMP + gz)
    end
    for it = 1, RAG_ITER do
      for _, l in ipairs(links) do pull(pts[l[1]], pts[l[2]], l[3], l[4], false) end
      for _, l in ipairs(mins) do pull(pts[l[1]], pts[l[2]], l[3], 1, true) end
      for _, l in ipairs(rg.apart) do pull(pts[l[1]], pts[l[2]], l[3], 1, true) end
      -- the ground: never below it, sliding to a stop on it
      for i = 1, n do
        local P = pts[i]
        if P.p.z < P.floor + P.r + 0.004 then
          -- (touching: on it, and sliding slows - every step it's down there, not only landing;
          -- its fall stopped, and being put back up on it never turned into a leap upward)
          local vz = P.p.z - P.pp.z
          local pen = 0
          if P.p.z < P.floor + P.r then pen = P.floor + P.r - P.p.z; P.p = vec3(P.p.x, P.p.y, P.floor + P.r) end
          local fx, fy = P.p.x - P.pp.x, P.p.y - P.pp.y
          local k
          if RAG_GROUND_MU then
            -- (Coulomb: the slide slowed by friction times how hard it's pressed in - its fall stopped
            -- here; resting, gravity's own push - a little rolling resistance besides)
            -- (once a step - the joints pushing it back in on the later passes aren't it pressing on
            -- the ground: that made him stick)
            if it == 1 then
              local press = max(0, -vz) + RAG_GRAVITY * rg.h * rg.h
              local fl = sqrt(fx * fx + fy * fy)
              local cut = RAG_GROUND_MU * press
              k = fl > 1e-9 and max(0, 1 - cut / fl) * 0.9995 or 0
            else k = 1 end
          else k = RAG_FRICTION ^ (1 / (RAG_SUBSTEPS * RAG_ITER)) end
          P.pp = vec3(P.p.x - fx * k, P.p.y - fy * k, P.p.z - max(0, vz))
        end
      end
    end
    -- (in the air nothing outside him can turn him: his spin - and his speed - kept through what his
    -- own muscles do. Their drive pulls a limb and the torso toward each other off the line between
    -- them, which turned him back: the throw's tumble died away half way round)
    local mom0 = (rg.flying and RAG_KEEP_SPIN) and ragMomentum(rg, h) or nil
    ragBody(rg, h, sub % 2 == 0)
    if mom0 then ragRestoreMomentum(rg, h, mom0) end
    -- knees bend forward, elbows back - never the other way
    local I = rg.idx
    local hipL, hipR, chest = pts[I.LeftUpLeg].p, pts[I.RightUpLeg].p, pts[I.Spine2].p
    local side = hipL - hipR
    local fwd = side:cross(chest - (hipL + hipR) * 0.5)
    if fwd:length() > 1e-6 then
      fwd = fwd:normalized()                                          -- (left x up: his front)
      for _, j in ipairs(RAG_HINGES) do
        local a, m, b = pts[I[j[1]]], pts[I[j[2]]], pts[I[j[3]]]
        local mid = (a.p + b.p) * 0.5
        local off = (m.p - mid):dot(fwd) * j[4]
        if off < 0 then local d = fwd * (off * j[4]); m.p = m.p - d; m.pp = m.pp - d end
      end
    end
  end
  -- the static world in his way (walls, kerbs): each point's move this frame swept (lying / tumbling -
  -- his spine well over from upright: a low step is ridden over; upright, his feet trip on it)
  local _, _, _, tZ = ragTorso(rg)
  local lying = tZ.z < 0.6
  for i = 1, n do
    local P = pts[i]
    local d = P.p - P.p0
    local l = d:length()
    -- (the shoulders and the tops of the legs don't trace the walls themselves: held between the
    -- chest, the hips and the elbows / knees that do)
    if l > 0.004 and not RAG_NO_SWEEP[P.name] then
      local dir = d * (1 / l)
      local t = ray(P.p0, dir, l + P.r)
      -- (what it hits is just the floor under it, coming down / sliding on it: the ground's own rule
      -- above has it - friction, not a wall eating its speed)
      if t and dir.z < 0 and (P.p0 + dir * t).z < P.floor + 0.03 then
        if P.p.z < P.floor + P.r then P.p = vec3(P.p.x, P.p.y, P.floor + P.r) end
        t = nil
      end
      if t then
        -- (a low step - a kerb, a box's edge: the point rides up over it with most of its speed, as
        -- a body tumbling over it does; a wall: stopped, most of its speed gone into it)
        local stepTop
        local hd = vec3(dir.x, dir.y, 0)
        if RAG_STEP_OVER and lying and hd:length() > 0.3 then
          hd = hd:normalized()
          local ahead = P.p0 + dir * t + hd * 0.03
          local tt = ray(ahead + UPV * (RAG_STEP_OVER + P.r), UPV * -1, RAG_STEP_OVER + P.r + 0.05)
          if tt then
            local top = ahead.z + RAG_STEP_OVER + P.r - tt
            if top - (P.p0.z - P.r) < RAG_STEP_OVER and not ray(vec3(P.p0.x, P.p0.y, top + P.r + 0.02), hd, l + P.r) then stepTop = top end
          end
        end
        if stepTop then
          local v = P.p - P.pp
          P.p = vec3(P.p.x, P.p.y, max(P.p.z, stepTop + P.r + 0.005))
          P.pp = P.p - vec3(v.x * 0.85, v.y * 0.85, max(v.z, 0))      -- (lifted on to it: no leap from that, its fall stopped)
          P.floor = max(P.floor, stepTop)
        else
          P.p = P.p0 + dir * max(0, t - P.r)
          P.pp = P.p - (P.p - P.pp) * 0.2                              -- (most of its speed gone into the wall)
        end
      end
    end
  end
  -- vehicles: their real shape (collision triangles where their nodes are now) as a moving
  -- surface. Each point's move this frame against the car (its start carried along with the car)
  -- is swept onto it: stopped on its surface, given the car's speed into it (no bounce), sliding
  -- along it with friction. One rule for every part of the car: the bumper takes his legs at its
  -- own speed, the bonnet's slope tips him up on to it, the roof carries him. (A vehicle without
  -- triangles: its box, as before.)
  local pel = pts[rg.idx.Hips].p
  local vehs = nearVehicles(w, pel)
  rg.vehs = vehs
  rg.vehIn = 0
  rg.vehTouch = {}
  local kf = RAG_CAR_FRICTION ^ (dt * 60)
  for _, V in ipairs(vehs) do
    local carry = V.vel * dt
    local reach = carry:length() + 0.6
    local useMesh = vehMeshRay ~= nil
    for i = 1, n do
      local P = pts[i]
      local rel = P.p - V.c
      local near = true
      for k = 1, 3 do if abs(rel:dot(V.ax[k])) > V.ex[k] + P.r + reach then near = false; break end end
      if near and useMesh then
        local A = P.p0 + carry                                           -- (where it started, against the car)
        local d = P.p - A
        local l = d:length()
        local dir = l > 1e-5 and d * (1 / l) or vec3(0, 0, -1)
        local back = 0.03                                                -- (from a little behind: a point resting right on it)
        local t = vehMeshRay(V.id, A - dir * back, dir, l + P.r + back)
        if t == false then useMesh = false
        elseif t then
          local nrm = vehMeshRayN or (dir * -1)
          local hit = A + dir * (t - back)
          local np = hit + nrm * P.r
          -- (only ever moved out of it - never pulled further in along its face)
          if (np - P.p):dot(nrm) > 0 then
            local v = (P.p - P.pp) / h
            -- (moved out at most as far as the car came this frame and a bit: a point found deep
            -- inside - pulled in by the rest of him - eases out, never jumps, which the joints
            -- would turn into a fling)
            local corr = np - P.p
            local cl, cmax = corr:length(), RAG_CAR_PUSH + carry:length()
            if cl > cmax then np = P.p + corr * (cmax / cl) end
            P.p = np
            local vr = v - V.vel
            local vn = vr:dot(nrm)
            local vt = vr - nrm * vn
            -- (friction: the slide slowed by how hard he's pressed on to it - he slides off a roof
            -- going from under him, he isn't glued to it)
            local vtl = vt:length()
            local fr = vtl > 1e-4 and max(0, 1 - RAG_CAR_MU * max(0, -vn) / vtl) or 1
            vr = vt * (kf * fr) + nrm * max(0, vn)
            P.pp = P.p - (V.vel + vr) * h
          end
          rg.vehIn = rg.vehIn + 1
          rg.vehTouch[V.id] = true
        end
      end
    end
    if not useMesh then ragCarBox(rg, V, n, h, dt) end
  end
  -- (the physics body: his points from there instead)
  if rg.mj and mjRagStep then
    local okM, e = pcall(mjRagStep, w, rg, dt, vehs)
    if not okM then log('W', logTag, 'Physics body: ' .. tostring(e)); rg.mj = nil end
    -- (its body caught its balance and stands: he walks on from there - no lying down, no get-up)
    if rg.standUp and not w.bodyOnly then
      if mjRagEnd then pcall(mjRagEnd, rg, w) end
      w.rag = nil
      botFreeze(w, false)
      return true
    end
  end
  -- (in deep water and calmed down: afloat - treading water from there, no lying down, no get-up)
  if SWIM_ON and swimSurface and swimStart and rg.t > 0.8 and not w.bodyOnly then
    local surf = swimSurface(w, true)
    local pel = rg.pts[rg.idx.Hips].p
    rg.waterSurf = surf
    if surf and pel.z < surf + 0.5 then
      local ch = rg.pts[rg.idx.Spine2]
      local cs_ = (ch.p - ch.p0):length() / max(dt, 1e-3)
      -- (calm: slow - a moment's splash doesn't start it over, it only holds it back)
      if cs_ < RAG_WATER_CALM_V then rg.waterT = (rg.waterT or 0) + dt else rg.waterT = max(0, (rg.waterT or 0) - dt * 0.5) end
      -- (or jump: out of the ragdoll into treading water now)
      if rg.wantUp or rg.waterT > RAG_WATER_CALM_T then
        local okF, fl = pcall(function()
          local o = vec3(pel.x, pel.y, surf + 0.3)
          local t = castRayStatic(o, vec3(0, 0, -1), 40)
          return (type(t) == 'number' and t < 40) and o.z - t or surf - 40
        end)
        if okF and surf - fl >= (SWIM_DEPTH or 1.35) then
          log('I', logTag, string.format('Walker ragdoll: afloat in the water after %.1f s - treading water', rg.t))
          if rg.mj and mjRagEnd then pcall(mjRagEnd, rg, w) end
          w.rag = nil
          botFreeze(w, false)
          swimStart(w, nil, surf, fl)
          return true
        end
      end
    else rg.waterT = 0 end
  end
  -- (lying on the ground - most of him touching it: he settles, no slow rolling about on his side)
  local touching = 0
  for i = 1, n do local P = pts[i]; if P.p.z < P.floor + P.r + 0.03 then touching = touching + 1 end end
  if touching >= 7 and (rg.rollAmt or 0) < 0.1 and (rg.comV and rg.comV:length() or 0) < 0.8 then
    local k = RAG_GROUND_DAMP ^ (dt * 60)
    for i = 1, n do local P = pts[i]; P.pp = P.p - (P.p - P.pp) * k end
  end
  -- settling: his net movement over the last second (the centre of mass, not one point's jitter -
  -- the sample's get-up check: under 0.1 m/s). Lying still on only a few contacts (against a kerb,
  -- a wall, on a car standing still) he settles too: the drive pushing a limb into something no
  -- longer keeps him shaking
  rg.netH = rg.netH or {}
  rg.netT = (rg.netT or 0) + dt
  if rg.com and rg.netT >= 0.25 then
    rg.netT = 0
    table.insert(rg.netH, 1, vec3(rg.com.x, rg.com.y, rg.com.z))
    if #rg.netH > 5 then rg.netH[6] = nil end
  end
  rg.netV = (#rg.netH >= 5 and rg.com) and (rg.com - rg.netH[5]):length() or 9
  local carMoving = false
  for _, V in ipairs(vehs) do if rg.vehTouch[V.id] and V.vel:length() > 0.5 then carMoving = true end end
  local supported = (rg.touch or 0) + (rg.vehIn or 0) >= 2
  if rg.netV < RAG_SETTLE_V and supported and not carMoving and rg.t > 1.5 and (rg.rollAmt or 0) < 0.1 then
    rg.stillT = (rg.stillT or 0) + dt
  else rg.stillT = 0 end
  if rg.stillT > RAG_SETTLE_T then
    local k = RAG_SETTLE_DAMP ^ (dt * 60)
    for i = 1, n do local P = pts[i]; P.pp = P.p - (P.p - P.pp) * k end
  end
  -- (never faster than a hard throw - or the car that's hitting him: a bad contact mustn't fling him)
  local capV = 16
  for _, V in ipairs(vehs) do if rg.vehTouch[V.id] then capV = max(capV, V.vel:length() + 3) end end
  for i = 1, n do
    local P = pts[i]
    local v = (P.p - P.pp) / h
    local sp = v:length()
    if sp > capV then P.pp = P.p - v * (capV / sp * h) end
  end
  -- the walker kept under his pelvis, on the ground (passing through vehicles meanwhile)
  if not w.bodyOnly then pcall(function()
    -- (the pelvis hardly moved across since the last trace: the ground found then kept - lying still,
    -- no rays at all)
    local fp = rg.footPrint
    local reuse = fp and (pel.x - fp.x) ^ 2 + (pel.y - fp.y) ^ 2 < 0.0016 and abs(pel.z - fp.z) < 0.3
    local floorT = (not reuse) and ray(pel + UPV * 0.5, UPV * -1, 40) or nil
    -- (nothing within 40 m below - falling off something high: no floor to hold it up, it goes down with him)
    local fz = reuse and fp.fz or (floorT and (pel.z + 0.5 - floorT) or -1e9)
    -- (its footprint: on the highest ground under the whole ball - a kerb / box edge under one side
    -- of it otherwise knocks it about each frame, and him with it; a wall beside it ignored)
    if reuse then floorT = nil end
    if floorT then
      local R = 0.36
      for _, o in ipairs({ vec3(R, 0, 0), vec3(-R, 0, 0), vec3(0, R, 0), (vec3(0, -R, 0)) }) do
        local q = pel + o
        local t2 = ray(q + UPV * 0.5, UPV * -1, 40)
        if t2 then
          local z2 = q.z + 0.5 - t2
          if z2 > fz and z2 - fz < 0.45 then fz = z2 end
        end
      end
      -- (and it only comes down gently: off an edge it doesn't drop a step and bounce)
      rg.footPrint = { x = pel.x, y = pel.y, z = pel.z, fz = fz }
      -- (only while he's down on it, sliding off a kerb: in the air - off a roof - the walker drops with him,
      -- never left behind above him (the body drawn far below it vanished))
      if rg.ballFz and fz < rg.ballFz and (rg.touch or 0) > 0 and pel.z - fz < 1.5 then fz = max(fz, rg.ballFz - 8 * dt) end
      rg.ballFz = fz
    end
    -- (in the air - thrown, falling off something high: the walker goes down with him, its ball
    -- just under his pelvis - not left on the ground below, the body drawn metres from it; the
    -- camera, which rides on the walker, with him)
    local bottom = max(fz, pel.z - RAG_WALKER_BELOW)
    local want = vec3(pel.x, pel.y, bottom - (w.ballStand or -0.66) + 0.02)
    local cmd = rg.cmd or w.refPos
    -- (eased only over the last few cm: further off - falling fast - it's put right there, never
    -- trailing behind and snapped back)
    local gap = (want - cmd):length()
    if gap > 0.15 then cmd = want else cmd = cmd + (want - cmd) * min(1, dt / 0.05) end
    if cmd.x ~= cmd.x or cmd.y ~= cmd.y or cmd.z ~= cmd.z then return end      -- (never a walker sent to not-a-number)
    rg.cmd = cmd
    local veh = scenetree.findObjectById(w.vid)
    local rid = veh:getRefNodeId()
    local dMove = cmd - w.refPos
    -- (driven there smoothly - not put there once a frame and moved off it by the physics in between: jitter)
    -- (its own script leads it there every physics step - nothing put or pushed from here each frame, which
    -- jolted it a couple of cm in one step every frame: the jitter); far off - a fast fall - put there
    local far = (cmd - w.refPos):length() > RAG_FOLLOW_SNAP
    if far or not RAG_FOLLOW_VEH then
      veh:setClusterPosRelRot(rid, cmd.x, cmd.y, cmd.z, 0, 0, 0, 1)
      w.modMoveT = w.clock or 0                        -- (moved by the mod: not a reset - botOnReset)
      veh:applyClusterVelocityScaleAdd(rid, 0, 0, 0, 0)
    end
    if RAG_FOLLOW_VEH and walkerFollow then walkerFollow(w, veh, cmd, dt, 'rag') end
  end) end
  -- up again (the sample's get-up check): his chest still - under 0.1 m/s - on the ground
  local chest = pts[rg.idx.Spine2]
  local cs = (chest.p - chest.p0):length() / dt
  if cs < RAG_GETUP_SPEED and rg.t > 1.0 and (rg.touch or 0) >= 4 then rg.restT = rg.restT + dt else rg.restT = 0 end
  -- (his limbs too: still writhing / kicking - the get-up not chosen yet, nor the settle begun - for a
  -- while at most, then anyway)
  local limbV = 0
  for i = 1, n do local s_ = (pts[i].p - pts[i].p0):length() / dt; if s_ > limbV then limbV = s_ end end
  if rg.restT > 0 and limbV > RAG_SETTLE_LIMB_V and rg.restT < RAG_GETUP_HOLD + RAG_SETTLE_LIMB_WAIT and not rg.settle then
    rg.limbWait = true
  else rg.limbWait = nil end
  -- (the settle, once begun, runs its time out - whether or not he's still meanwhile: its timer only ran
  -- while he lay still, and settling moves him - it went on for seconds, pushing him about)
  local settleDone = false
  if rg.settle and not rg.settled then
    rg.settle.t = rg.settle.t + dt
    settleDone = rg.settle.t >= (rg.settle.T or RAG_SETTLE_POSE_T)
  end
  -- (the sample's way, for the player: jump gets him up - on the ground (HasFloor); still rolling
  -- along over 1.5 m/s, a rolling get-up. RAG_AUTO_GETUP: up by himself once still, as its NPCs)
  local hasFloor = (rg.touch or 0) + (rg.vehIn or 0) >= 3                 -- (the ground, or lying on a car)
  if rg.wantUp and not hasFloor and not rg.waterSurf then rg.wantUp = nil end
  local upNow = rg.wantUp and hasFloor and rg.t > 0.5
  if not RAG_AUTO_GETUP then rg.restT = upNow and RAG_GETUP_HOLD or 0 end
  rg.cpu, rg.frames = (rg.cpu or 0) + (os.clock() - c0), (rg.frames or 0) + 1
  -- (still not settled after a while: what's moving - logged once a second, to find twitching)
  if rg.t > 3 and (rg.stillT or 0) == 0 then
    rg.diagT = (rg.diagT or 0) + dt
    if rg.diagT >= 1 then
      rg.diagT = 0
      local top, ts = '?', 0
      for i = 1, n do local s_ = (pts[i].p - pts[i].p0):length() / dt; if s_ > ts then top, ts = pts[i].name, s_ end end
      local turn = 0
      if w.L and rg.lastL then turn = math.deg(math.acos(min(1, max(-1, w.L:dot(rg.lastL))))) / dt end
      local ww = walkerWater and walkerWater[w.vid]
      log('I', logTag, string.format('Walker ragdoll: not settled at %.1f s - moved %.2f m in the last second, chest %.2f m/s, fastest %s %.2f m/s, %d points down, %d on a vehicle, state %s (ground %.2f, impact in %.2f s, yaw %.0f), walker turning %.0f deg/s%s',
        rg.t, rg.netV or -1, cs, top, ts, rg.touch or 0, rg.vehIn or 0, rg.anim and rg.anim.st or '-', rg.anim and rg.anim.g or 0, rg.tti or -1, rg.yaw or 0, turn,
        ww and string.format(' | water: surface %s, hips %.2f, %d/%d nodes wet, calm %.1f s, %d reports (%d dry)', rg.waterSurf and string.format('%.2f', rg.waterSurf) or 'none', rg.pts[rg.idx.Hips].p.z, ww.wet or 0, ww.n or 0, rg.waterT or 0, ww.reports or 0, ww.dry or 0) or ''))
    end
  end
  rg.lastL = w.L and vec3(w.L.x, w.L.y, w.L.z)
  if w.bodyOnly then return false end                                -- (a body of its own: no getting up here - 24_mp hands him back)
  if w.dead then return false end                                    -- (down - 35_health: no getting up till a reset)
  if (upNow or (rg.restT >= RAG_GETUP_HOLD and not rg.limbWait) or settleDone or (RAG_AUTO_GETUP and rg.t >= RAG_MAX_TIME)) and not (rg.settle and not rg.settled and not settleDone) then
    -- lying how: on his back or front (the chest's facing), which way his head points (walker frame)
    local I = rg.idx
    local hipL, hipR, chest, hips, head = pts[I.LeftUpLeg].p, pts[I.RightUpLeg].p, pts[I.Spine2].p, pts[I.Hips].p, pts[I.Head].p
    local fwd = (hipL - hipR):cross(chest - (hipL + hipR) * 0.5)        -- (his front)
    -- (first settled into how he's lying - back, front, either side - his limbs brought to that get-up's
    -- first pose, by the physics: the get-up then starts from a pose that matches, not dragged across to it)
    local cvS = rg.comV and vec3(rg.comV.x, rg.comV.y, 0):length() or 0
    if RAG_SETTLE_ON and not rg.settled and cvS <= RAG_ROLLING_GETUP_V then
      if not rg.settle then
        -- (the get-up chosen first - the one that starts most like he lies - and settled toward that one's
        -- start, its frame, either way round; already like it: no settling at all)
        local m = botGetUpChoose and select(1, botGetUpChoose(w, ragdollLocal(w), nil))
        if m and m.cost < RAG_SETTLE_SKIP then
          log('I', logTag, string.format('Walker ragdoll: no settling - lying like %s frame %d%s already (pose match %.2f)', m.up.name or '?', m.f, m.mir and ', mirrored' or '', m.cost))
          rg.settle = { t = RAG_SETTLE_POSE_T, clip = nil }
        elseif m then
          -- (first letting go of whatever he was doing - holding where it hurts, curled up: his muscles
          -- eased off a moment - then brought round; lying unlike any get-up's start: his whole body, his
          -- back straightened and rolled flat with it, for longer)
          rg.settle = { t = -RAG_SETTLE_RELEASE_T, clip = m.up.name, f = m.f, mir = m.mir, whole = m.poor or nil,
                        T = m.poor and RAG_SETTLE_WHOLE_T or RAG_SETTLE_POSE_T }
          w.guPrefer = { clip = m.up.name, mir = m.mir }
          log('I', logTag, string.format('Walker ragdoll: settling %stoward %s frame %d%s before getting up (pose match %.2f)', m.poor and 'his whole body ' or '', m.up.name or '?', m.f, m.mir and ', mirrored' or '', m.cost))
        else
          local nm = ragSettleClip(fwd, hipL - hipR)
          rg.settle = { t = 0, clip = nm }
          log('I', logTag, string.format('Walker ragdoll: settling (%s) before getting up', nm or '?'))
        end
      end
      if rg.settle.clip and rg.settle.t < (rg.settle.T or RAG_SETTLE_POSE_T) then return false end
      rg.settled, rg.settle = true, nil
    end
    local faceUp = fwd.z > 0
    local hd = head - hips
    local headA = atan2(hd:dot(w.B), hd:dot(w.L))
    local Lp = ragdollLocal(w)
    log('I', logTag, string.format('Walker ragdoll: at rest after %.1f s (%s) - getting up | physics %.2f ms a frame', rg.t,
      faceUp and 'on his back' or 'on his front', (rg.cpu or 0) * 1000 / max(1, rg.frames or 1)))
    if rg.mj and mjRagEnd then pcall(mjRagEnd, rg, w) end
    w.rag = nil
    local cv = rg.comV and vec3(rg.comV.x, rg.comV.y, 0) or vec3(0, 0, 0)
    local rollDir = (cv:length() > RAG_ROLLING_GETUP_V) and cv:normalized() or nil
    if botRagGetUp then botRagGetUp(w, faceUp, headA, Lp, rollDir) else botFreeze(w, false) end
    return true
  end
  return false
end

-- the points, walker-local (for the pose)
function ragdollLocal(w)
  local rg = w.rag
  if not (rg and w.refPos and w.L and w.B) then return nil end
  local up = w.U or UPV
  local out = {}
  -- (from where the walker's been sent this frame, not where it was read at the start of it: the pose
  -- is drawn on the walker once it's there - from the read, the body shook by each frame's move)
  local base = w.refPos
  if RAG_POSE_FROM_CMD and rg.cmd and (rg.cmd - w.refPos):length() < 2 then base = rg.cmd end
  for _, P in ipairs(rg.pts) do
    local d = P.p - base
    out[P.name] = vec3(d:dot(w.L), d:dot(w.B), d:dot(up))
  end
  return out
end
