-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part: THE CAMERA DIVE (on foot). The jump key tapped twice: the first tap's jump turned
-- into a dive the way the movement keys point, against the camera (forward, back, left, right and in
-- between; no key: forward). His body keeps facing where the camera looks the whole time - so a dive to
-- the side has him flying out flat on his side, chest to the camera; one backwards, falling flat on his
-- back, looking out over his feet - his head leading the way he dives, both arms reaching out toward
-- where the camera looks. Down on the ground he stays down, lying the way the camera has him: looking
-- toward his feet he's on his back, round to one side on that side, toward his head on his front - the
-- camera taken round, he rolls with it. The jump key gets him up (the ragdoll's get-ups - the one that
-- starts most like he lies; a walking key held: up and off walking / running).
-- All animation - no physics body - the walker's ball carries him: thrown the way he dives, frozen
-- once he's down. A car hitting him, a big drop: the ragdoll as ever.
-- His body: the shoot-dodge's own poses (clips sdAir* / sdLie* / sdUp*, tools/sd_pose_bake.py) - in the air diving
-- forward (face down, head first), back (face up, aiming past his feet), to his left / right (on that shoulder);
-- down on his front / back / either side - each made facing the way he looks, blended by where the dive's way is
-- against his look (the camera round while he's down: from one to the next - he rolls with it). Up: sitting up (off
-- his back or side) or straight up on to a knee (off his front), then standing.
local M = M
local abs, min, max, sin, cos, rad, sqrt, pi = math.abs, math.min, math.max, math.sin, math.cos, math.rad, math.sqrt, math.pi
local atan2 = math.atan2 or math.atan

SD_ON = false                            -- (off: the double tap of jump no longer dives - the sprint look-up dive, 13_bot, is separate)
SD_POSES = true                          -- the shoot-dodge's poses (false: the older one - his standing pose turned over)
SD_KNEE_R = 0.06                         -- (on the ground: the knee's joint this far up off it ...
SD_ANKLE_R = 0.08                        -- ... the ankle's ...
SD_TOE_R = 0.03                          -- ... the ball of the foot's)
SD_UP_SIT_T = 0.30                       -- getting up: to sitting up (off his back / side) by this (s) ...
SD_UP_KNEEL_T = 0.62                     -- ... on to a knee by this ...
SD_UP_STAND_T = 0.95                     -- ... standing by this - and on his own again
SD_TAP_T = 0.35                          -- the second press within this of the first's jump (s): the dive
SD_SPEED = 5.5                           -- thrown this fast the way he dives (m/s, along the ground) ...
SD_VZ = 3.0                              -- ... and this fast up (m/s; already in the air: at least this, less what he's falling)
SD_AIR_TILT = 78                         -- in the air his body this far over from upright (deg) ...
SD_TILT_T = 0.2                          -- ... reached over about this long (s)
SD_LIE_TILT = 90                         -- down: flat
SD_YAW_RATE = 600                        -- his body comes round after the camera at most this fast (deg/s) ...
SD_YAW_T = 0.06                          -- ... easing in over about this long (s)
SD_AIR_MIN_T = 0.15                      -- (not down again in the first moment: the ball still on the ground at the launch)
SD_MAX_AIR_T = 1.6                       -- in the air longer than this: the ragdoll takes the fall
SD_LAND_KEEP = 0.85                      -- down: this share of his speed along the ground kept ...
SD_SLIDE_DECEL = 2.5                     -- ... then sliding on along the ground, slowing this much (m/s per s - low friction)
SD_NO_BOUNCE_T = 0.6                     -- just down this long: any speed back up off the ground taken away (s)
SD_SLOPE_DECEL = 0.8                     -- on a slope (SD_SLOPE_FULL deg and over) the slide's slowing only this: gravity
SD_SLOPE_FULL = 8                        -- carries him on down it - downhill he speeds up, uphill he slows and slides back (deg)
SD_SLIDE_MAX = 12                        -- sliding down a slope no faster than this (m/s)
SD_SLOPE_T = 0.1                         -- the ground's slope under him traced this often (s)
SD_ROLL_V = 1.0                          -- down and still sliding at least this fast (m/s): the jump key rolls him up out of it
SD_UP_AFTER = 0.25                       -- down this long before the jump key gets him up (s)
SD_OFF_GROUND_T = 0.4                    -- down, then off the ground this long (pushed off an edge): the ragdoll
SD_AIM_DIST = 12                         -- his arms aim at the point this far along the camera's look (m)
SD_AIM_T = 0.18                          -- arms / head coming round to it over (s)
SD_HEAD_MAX = 70                         -- his head turned toward the look at most this far (deg)
SD_SKIN = 0.02                           -- lying: his lowest corner this far over the ground (m)
SD_LOG = false
SD_BOUNCE_DAMP = 0.5                     -- down: this share of his speed back up off the ground taken away each frame
SD_GUARD_T = 1.5                         -- after the dive (lying, getting up, rolling up): this long watched ...
SD_GUARD_OVER = 2.5                      -- ... for going this much faster along the ground than he should (m/s) ...
SD_GUARD_UP = 2.5                        -- ... or this fast up (m/s), not jumping: taken back
SD_LIE_AIR_T = 0.06                      -- lying, off the ground longer than this (off a ledge): his body drawn with the falling walker, not on the ground below
SD_LIE_ON_WALKER = true                  -- lying: his height taken off the walker's ball bottom, not the ground ray under it (13_bot botPose)
-- lying after the dive (cfg.diveLiePhys, on by default): the slide carried out by the walker's own script
-- every physics step (driverArmsSender setLieV) - only how fast he should slide is said from here; the ball's
-- grip low and its spin held while he lies. Off: as before - his speed set from here once a frame
function sdLiePhys() return cfg == nil or cfg.diveLiePhys ~= false end
local function sdCmd(w, cmd)
  pcall(function() local veh = scenetree.findObjectById(w.vid); if veh then veh:queueLuaCommand(cmd) end end)
end
local function sdLieOff(w)
  if w.sdive and w.sdive.liePhys then sdCmd(w, 'local s = extensions.driverArmsSender; if s and s.lieOff then s.lieOff() end') end
end

local function unitH(v)
  if not v then return nil end
  local l = sqrt(v.x * v.x + v.y * v.y)
  if l < 1e-6 then return nil end
  return vec3(v.x / l, v.y / l, 0)
end
local function wrap(a)
  while a > pi do a = a - 2 * pi end
  while a < -pi do a = a + 2 * pi end
  return a
end
local function qmul(aw, ax, ay, az, bw, bx, by, bz)
  return aw * bw - ax * bx - ay * by - az * bz, aw * bx + ax * bw + ay * bz - az * by,
         aw * by - ax * bz + ay * bw + az * bx, aw * bz + ax * by - ay * bx + az * bw
end
local function qrot(q, v)
  local w, x, y, z = q[1], q[2], q[3], q[4]
  local vx, vy, vz = v.x, v.y, v.z
  local tx, ty, tz = 2 * (y * vz - z * vy), 2 * (z * vx - x * vz), 2 * (x * vy - y * vx)
  return vec3(vx + w * tx + (y * tz - z * ty), vy + w * ty + (z * tx - x * tz), vz + w * tz + (x * ty - y * tx))
end
-- the shortest turn taking direction a to b, as an axis-angle scaled by k (0..1) and at most maxA (rad)
local function turnTo(a, b, k, maxA)
  a, b = a:normalized(), b:normalized()
  local c = a:cross(b)
  local s = c:length()
  local ang = atan2(s, a:dot(b))
  if s < 1e-6 or ang < 1e-5 then return 1, 0, 0, 0 end
  ang = min(ang, maxA or ang) * (k or 1)
  local h = ang * 0.5
  local sh = sin(h) / s
  return cos(h), c.x * sh, c.y * sh, c.z * sh
end
-- a world direction as a yaw in the walker's frame (0: its forward, + to the left)
local function yawOf(w, d)
  return atan2(d:dot(w.L), -d:dot(w.B))
end

-- can he dive now (the jump key's second press)
local function canDive(w)
  return not (w.rag or w.ko or w.climb or w.car or w.slide or w.swim or w.react or w.ledgeDrop or w.wallAir)
end

-- the jump key pressed: the dive's (true - nothing else gets it). Down: up again; diving: nothing;
-- just after the first press's plain jump: the dive
function sdiveKey(w)
  local sd = w.sdive
  if sd then
    if sd.phase == 'down' then
      -- (still sliding: rolled up out of it, carried on by the slide; stopped: the get-up)
      if (sd.slideSpd or 0) >= SD_ROLL_V and (sd.downT or 0) >= 0.05 then sdiveRollUp(w)
      elseif (sd.downT or 0) >= SD_UP_AFTER then
        if SD_POSES and sdPosesOk() then sdiveUpStart(w) else sdiveGetUp(w) end
      end
    end
    return true
  end
  if not SD_ON then return false end
  local t0 = w.sdTap
  if t0 and (w.clock or 0) - t0 <= SD_TAP_T and canDive(w) then
    w.sdTap = nil
    return sdiveStart(w)
  end
  return false
end
-- a plain jump begun by the jump key (13_bot botJumpKey): a second press soon after makes it the dive
function sdiveTap(w) w.sdTap = w.clock or 0 end

function sdiveStart(w)
  if not (w.L and w.B and w.vid) then return false end
  -- (the way he dives: the keys against the camera; none - forward)
  local cf = unitH(w.camFwd) or unitH(w.L * sin(w.lagYaw or 0) - w.B * cos(w.lagYaw or 0)) or vec3(0, 1, 0)
  local cr = vec3(cf.y, -cf.x, 0)
  local inp = walkerInput and walkerInput[w.vid] or {}
  local ix, iy = inp.x or 0, inp.y or 0
  local d = unitH(cf * iy + cr * ix)
  if not d or ix * ix + iy * iy < 0.04 then d = cf end
  local rel = math.deg(atan2(-(d:dot(cr)), d:dot(cf)))            -- (against the camera: 0 forward, + left)
  -- (thrown that way: along the ground at SD_SPEED - a run that way already counts toward it - and up)
  local vw = w.vWorld or vec3(0, 0, 0)
  local along = max(SD_SPEED, vw.x * d.x + vw.y * d.y)
  -- (up: SD_VZ - not more, even when the first tap's jump has already thrown him higher: that sent him
  -- up 4-5 m/s, a second in the air and down at 6-7 m/s, bouncing off the ground; falling already: a little lift)
  local vz = SD_VZ
  if w.inAir and (vw.z or 0) < 0 then vz = max(0.5, (vw.z or 0) + SD_VZ) end
  local vel = d * along + vec3(0, 0, vz)
  local okV = pcall(function()
    local veh = scenetree.findObjectById(w.vid)
    veh:applyClusterVelocityScaleAdd(veh:getRefNodeId(), 0, vel.x, vel.y, vel.z)
  end)
  if not okV then return false end
  -- (the first press's jump, its crouch / impulse to come, dropped - and the game's own)
  w.jump, w.landC, w.aimGrab = nil, nil, nil
  if climbCancelGameJump then climbCancelGameJump(w) end
  botFreeze(w, true)                                                -- (his ball locked: the keys don't steer / brake the dive)
  w.sdive = { phase = 'air', t = 0, vz0 = vz, dirW = d, rel = rel, tilt = 0, yaw = w.lagYaw or 0, yawV = 0, aimK = 0, lieK = 0 }
  if SD_LOG then log('I', logTag, string.format('Camera dive: %s (%.0f deg from the camera) - %.1f m/s along, %.1f up', sdiveDirName(rel), rel, along, vz)) end
  return true
end
function sdiveDirName(rel)
  local a = abs(rel)
  local lr = rel > 0 and 'left' or 'right'
  if a < 22.5 then return 'forward' elseif a > 157.5 then return 'backward'
  elseif a < 67.5 then return 'forward ' .. lr elseif a > 112.5 then return 'backward ' .. lr end
  return lr
end

-- lying after a dive, getting up, rolling up out of it: no burst of speed out of the ground (his ball pushed out
-- of it - a random way, 17 m/s). Faster along the ground than the slide / the roll / a run, or up when not jumping:
-- the extra taken back
function sdiveGuard(w, dt)
  local now = w.clock or os.clock()
  if not w.sdive and (not w.sdEndT or now - w.sdEndT > SD_GUARD_T) then return end
  if w.sdive and w.sdive.phase ~= 'down' then return end
  if w.sdive and sdLiePhys() then return end                         -- (the walker's script holds the slide's speed itself)
  if w.rag or w.climb or w.car then return end
  local v = w.vWorld
  if not v then return end
  local hs = sqrt(v.x * v.x + v.y * v.y)
  local ok = math.max((w.sdive and w.sdive.slideSpd) or 0, (DRIVE_SPEED and DRIVE_SPEED[2]) or 5.85) + SD_GUARD_OVER
  local dx, dy, dz = 0, 0, 0
  if hs > ok then local k = ok / hs; dx, dy = v.x * k - v.x, v.y * k - v.y end
  if v.z > SD_GUARD_UP and not w.jump then dz = SD_GUARD_UP - v.z end
  if dx ~= 0 or dy ~= 0 or dz ~= 0 then
    pcall(function()
      local veh = scenetree.findObjectById(w.vid)
      veh:applyClusterVelocityScaleAdd(veh:getRefNodeId(), 1, dx, dy, dz)
    end)
    if SD_LOG and now - (w.sdGuardLog or -9) > 1 then
      w.sdGuardLog = now
      log('W', logTag, string.format('Camera dive: a burst out of the ground taken back (%.1f m/s along, %.1f up -> at most %.1f / %.1f)', hs, v.z, ok, SD_GUARD_UP))
    end
  end
end

-- the dive over: back to the walker's own (frozen till the get-up lets him go - else let go now)
function sdiveEnd(w, keepFrozen)
  if not w.sdive then return end
  sdLieOff(w)
  w.sdive, w.sdPose = nil, nil
  w.sdEndT = w.clock or os.clock()      -- (just after: his landing / get-up still the dive's - no hit effect)
  if not keepFrozen and not (w.ko or w.rag or w.climb) then botFreeze(w, false) end
end

-- the shoot-dodge's poses there (the clips read)?
function sdPosesOk()
  local C = botClips and botClips()
  return C and C.sdAirF and C.sdLieF and C.sdUpKneel and true or false
end
-- (how much of each way he lies / dives: the dive's way against his look - ahead, behind, to his left, right)
local function sdWays(w, sd)
  local d = sd.dirW
  local hx, hy = d:dot(w.L), d:dot(w.B)
  local y = sd.yaw or 0
  local af = hx * sin(y) - hy * cos(y)                 -- (along his look: fwd = (sin y, -cos y))
  local al = hx * cos(y) + hy * sin(y)                 -- (to his left)
  local F, Bk, L, R = max(0, af), max(0, -af), max(0, al), max(0, -al)
  local s_ = F + Bk + L + R
  if s_ < 1e-6 then return 1, 0, 0, 0 end
  return F / s_, Bk / s_, L / s_, R / s_
end
-- up off the ground (the jump key, lying still): his own get-up - sitting up off his back / side, or straight on
-- to a knee off his front, then standing - facing where you look
function sdiveUpStart(w)
  local sd = w.sdive
  if not sd then return end
  local F, Bk, L, R = sdWays(w, sd)
  sd.phase, sd.upT = 'up', 0
  sd.upFrom = { F, Bk, L, R }
  sd.upSit = (Bk + L + R) > F                          -- (on his back / side: sitting up first)
  if SD_LOG then log('I', logTag, string.format('Camera dive: getting up (%s, %.1f s down)', sd.upSit and 'sitting up first' or 'on to a knee', sd.downT or 0)) end
end

-- up from lying: the ragdoll's get-up, chosen by how he lies now (his drawn bones)
function sdiveGetUp(w, rollDir)
  local B = botData()
  local H = w.poseH
  if not (B and H and botRagGetUp) then sdiveEnd(w); return end
  local Pts = {}
  for i, nm in ipairs(B.names) do if H[i] then Pts[nm] = H[i] end end
  local I = B.idx
  local hipL, hipR, chest, hips, head = H[I.LeftUpLeg], H[I.RightUpLeg], H[I.Spine2], H[I.Hips], H[I.Head]
  local faceUp, headA = false, 0
  if hipL and hipR and chest and hips and head then
    local fwd = (hipL - hipR):cross(chest - (hipL + hipR) * 0.5)
    faceUp = fwd.z > 0
    local hd = head - hips
    headA = atan2(hd.y, hd.x)
  end
  if SD_LOG then log('I', logTag, string.format('Camera dive: getting up (lying on his %s, %.1f s down)', faceUp and 'back' or 'front', w.sdive and w.sdive.downT or 0)) end
  sdLieOff(w)
  w.sdive, w.sdPose = nil, nil
  local okU, err = pcall(botRagGetUp, w, faceUp, headA, Pts, rollDir)
  if not okU then log('W', logTag, 'Camera dive get-up: ' .. tostring(err)); w.ko = nil; botFreeze(w, false) end
end

-- up out of a slide: lying on his front - the dive's own hand-plant into the forward roll, the slide's speed
-- carrying him through it (as a dive landing); on his back / side - the rolling get-up, carried along the
-- way he slides
function sdiveRollUp(w)
  local sd = w.sdive
  local B, H = botData(), w.poseH
  if not (sd and B and H) then sdiveGetUp(w); return end
  local I = B.idx
  local hipL, hipR, chest = H[I.LeftUpLeg], H[I.RightUpLeg], H[I.Spine2]
  local fwd = (hipL and hipR and chest) and (hipL - hipR):cross(chest - (hipL + hipR) * 0.5):normalized() or vec3(0, 0, 1)
  local spd, dir = sd.slideSpd or 0, sd.slideDir or sd.dirW
  local pc = (fwd.z < -0.5 and jmpPlantClip) and jmpPlantClip() or nil
  if pc then
    if SD_LOG then log('I', logTag, string.format('Camera dive: rolled up out of the slide - forward roll (%.1f m/s)', spd)) end
    sdLieOff(w)
    w.sdive, w.sdPose = nil, nil
    -- (facing the way he slides - head first; the ball let go, the slide's speed kept for the roll)
    w.lagYaw = yawOf(w, dir)
    botFreeze(w, false)
    pcall(function()
      local veh = scenetree.findObjectById(w.vid)
      local v = dir * max(spd, 2.5)
      local cur = w.vWorld or vec3(0, 0, 0)
      veh:applyClusterVelocityScaleAdd(veh:getRefNodeId(), 1, v.x - cur.x, v.y - cur.y, 0)
    end)
    w.diveRollT = w.clock or 0
    w.landC = { clip = pc, f = 0, gasp = true }
    return
  end
  if SD_LOG then log('I', logTag, string.format('Camera dive: rolled up out of the slide - rolling get-up (on his %s, %.1f m/s)', fwd.z > 0 and 'back' or 'side', spd)) end
  sdiveGetUp(w, dir)
end

-- the ground's slope under him lying there: its rise along x and along y (traced every SD_SLOPE_T; nil -
-- not found)
function sdiveSlope(w, dt)
  local sd = w.sdive
  sd.slopeT = (sd.slopeT or 0) - (dt or 0)
  if sd.slopeT > 0 then return sd.slope end
  sd.slopeT = SD_SLOPE_T
  local p = w.refPos
  if not p then sd.slope = nil; return nil end
  local function gz(x, y)
    local o = vec3(x, y, p.z + 0.3)
    local okR, t = pcall(castRayStatic, o, vec3(0, 0, -1), 2.5)
    if okR and type(t) == 'number' and t < 2.499 then return o.z - t end
    return nil
  end
  local d = 0.4
  local a, bx, by = gz(p.x - d, p.y - d), gz(p.x + d, p.y - d), gz(p.x - d, p.y + d)
  local c = gz(p.x + d, p.y + d)
  if not (a and bx and by) then sd.slope = nil; return nil end
  local gx, gy = (bx - a) / (2 * d), (by - a) / (2 * d)
  if c then gx, gy = (bx - a + c - by) / (4 * d), (by - a + c - bx) / (4 * d) end
  -- (a step, a kerb under one corner - not a slope: nothing)
  if abs(gx) > 1.2 or abs(gy) > 1.2 then sd.slope = nil; return nil end
  sd.slope = vec3(gx, gy, 0)
  return sd.slope
end

-- the dive's own animation (13_bot botBlend, before anything else on foot): nil when there's none
function sdiveBlend(C, w, dt, air, vz)
  local sd = w.sdive
  if not sd then return nil end
  if w.rag or w.ko or w.climb or w.car then sdiveEnd(w, true); return nil end
  sd.t = sd.t + dt
  -- (where the camera looks, the walker's frame: his body comes round to it)
  local camRel
  if w.camFwd and w.L and w.B and (w.clock or 0) - (w.camT or -1) < 0.5 then camRel = yawOf(w, w.camFwd) end
  -- (the walker's frame turning under him: his facing kept where it was in the world)
  sd.yaw = wrap(sd.yaw + (w.dyaw or 0))
  if camRel then
    local off = wrap(camRel - sd.yaw)
    local want = off / SD_YAW_T
    local cap = rad(SD_YAW_RATE)
    want = max(-cap, min(cap, want))
    sd.yawV = sd.yawV + (want - sd.yawV) * min(1, dt / SD_YAW_T)
    local step = sd.yawV * dt
    if abs(step) > abs(off) then step = off; sd.yawV = 0 end
    sd.yaw = wrap(sd.yaw + step)
  end
  w.lagYaw = sd.yaw
  if sd.phase == 'air' then
    -- (never going up faster than the dive threw him: the first tap's jump - the game's push still going
    -- on after the dive's speed was set - sent him up at 7 m/s)
    local vzNow = w.vWorld and w.vWorld.z or 0
    if sd.t < 0.6 and vzNow > (sd.vz0 or SD_VZ) + 0.2 then
      local cut = vzNow - (sd.vz0 or SD_VZ)
      pcall(function()
        local veh = scenetree.findObjectById(w.vid)
        veh:applyClusterVelocityScaleAdd(veh:getRefNodeId(), 1, 0, 0, -cut)
      end)
      if SD_LOG and not sd.cutLogged then sd.cutLogged = true; log('I', logTag, string.format('Camera dive: the jump\'s push still going - %.1f m/s up taken off', cut)) end
    end
    sd.tilt = sd.tilt + (rad(SD_AIR_TILT) - sd.tilt) * min(1, dt / SD_TILT_T)
    -- (a big drop under him, or too long in the air: the ragdoll takes the fall)
    local bigDrop = false
    if RAG_FALL_IMPACT and air and (vz or 0) < -0.5 and botPredictLanding then
      local okP, LP = pcall(botPredictLanding, w, 1.5)
      if okP and LP then bigDrop = -LP.vz > RAG_FALL_IMPACT
      elseif not w.hUnknown then bigDrop = sqrt((vz or 0) ^ 2 + 2 * 9.81 * (w.hAbove or 10)) > RAG_FALL_IMPACT end
    end
    if (bigDrop or sd.t > SD_MAX_AIR_T) and ragdollOn and ragdollOn() and ragdollStart then
      if SD_LOG then log('I', logTag, string.format('Camera dive: %s - ragdoll', bigDrop and 'a big drop under him' or string.format('in the air %.1f s', sd.t))) end
      if ragdollStart(w, vec3(0, 0, 0), 'dive fall') then sdiveEnd(w, true); return { { C.idle, 0, 1 } }, false, false, w.lagYaw, false end
    end
    if not air and sd.t > SD_AIR_MIN_T then
      sd.phase, sd.downT, sd.offT = 'down', 0, 0
      -- (touch-down: sliding on along the ground, most of his speed kept - slowed by SD_SLIDE_DECEL, not the
      -- locked ball's own grip)
      local hv = w.vWorld and vec3(w.vWorld.x, w.vWorld.y, 0) or vec3(0, 0, 0)
      local hs = hv:length()
      sd.slideDir = hs > 0.05 and hv * (1 / hs) or sd.dirW
      sd.slideSpd = hs * SD_LAND_KEEP
      sd.slideV = sd.slideDir * sd.slideSpd
      if SD_LOG then
        local hv = w.vWorld and sqrt(w.vWorld.x ^ 2 + w.vWorld.y ^ 2) or 0
        log('I', logTag, string.format('Camera dive: down after %.2f s in the air (%.1f m/s along, %.1f down)', sd.t, hv, -(vz or 0)))
      end
    end
  elseif sd.phase == 'up' then
    sd.upT = (sd.upT or 0) + dt
    if sd.upT >= SD_UP_STAND_T then
      if SD_LOG then log('I', logTag, 'Camera dive: up') end
      sdiveEnd(w)
      w.idleT = 0
      return { { C.idle, 0, 1 } }, false, false, w.lagYaw, false
    end
  else
    sd.downT = (sd.downT or 0) + dt
    -- (just down: no bounce back up off the ground - his ball's spring throwing him up again)
    local vzNow = w.vWorld and w.vWorld.z or 0
    -- (only damped, not taken away: taking all of it away every frame held his body down on its ball's spring,
    -- squeezed - the ball sank into the ground (0.05 -> 0.26 m) and, let go, it all came out at once: thrown off
    -- at 17 m/s. Damped, the spring eases back to its rest without the bounce)
    sd.liePhys = sdLiePhys()
    if sd.downT < SD_NO_BOUNCE_T and vzNow > 0.2 then
      if not sd.liePhys then
        pcall(function()
          local veh = scenetree.findObjectById(w.vid)
          veh:applyClusterVelocityScaleAdd(veh:getRefNodeId(), 1, 0, 0, -vzNow * SD_BOUNCE_DAMP)
        end)
      end
      sd.bounces = (sd.bounces or 0) + 1
    end
    if not sd.settleLogged and sd.downT >= SD_NO_BOUNCE_T then
      sd.settleLogged = true
      if SD_LOG then log('I', logTag, string.format('Camera dive: landed - %d frames of bouncing back up stopped, sliding %.1f m/s', sd.bounces or 0, sd.slideSpd or 0)) end
    end
    -- (sliding on: his speed along the ground - slowed by SD_SLIDE_DECEL on the flat; on a slope gravity
    -- along it, the slowing less (SD_SLOPE_DECEL) - down a slope he slides on and speeds up, up one he
    -- slows and slides back down; stopped on one, he starts sliding down it again)
    local g = sdiveSlope(w, dt)
    local sv = sd.slideV or vec3(0, 0, 0)
    local hv = w.vWorld and sqrt(w.vWorld.x ^ 2 + w.vWorld.y ^ 2) or 0
    -- (held back by something - a wall, a car: only as fast as he really goes)
    local svl = sv:length()
    if sd.downT > 0.1 and svl > 0.05 and hv < svl * 0.5 then sv = sv * (hv / svl) end
    local gl = g and sqrt(g.x * g.x + g.y * g.y) or 0
    local slopeDeg = math.deg(math.atan(gl))
    if gl > 0.02 then
      -- (gravity along the slope, the part of it along the ground: g sin cos, down the slope)
      local a = 9.81 * gl / (1 + gl * gl)
      sv = sv + vec3(-g.x / gl, -g.y / gl, 0) * (a * dt)
    end
    local dec = SD_SLIDE_DECEL + (SD_SLOPE_DECEL - SD_SLIDE_DECEL) * min(1, slopeDeg / SD_SLOPE_FULL)
    svl = sv:length()
    if svl > 1e-4 then
      local nl = max(0, svl - dec * dt)
      if nl > SD_SLIDE_MAX then nl = SD_SLIDE_MAX end
      sv = sv * (nl / svl)
    end
    sd.slideV = sv
    svl = sv:length()
    sd.slideSpd = svl
    if svl > 0.05 then sd.slideDir = sv * (1 / svl) end
    if sd.liePhys then
      -- (said to the walker's script every frame - it eases him to it every physics step; just down: it
      -- damps a bounce back up too)
      sdCmd(w, string.format('local s = extensions.driverArmsSender; if s and s.setLieV then s.setLieV(%.3f,%.3f,%s) end', sv.x, sv.y, tostring(sd.downT < SD_NO_BOUNCE_T)))
    elseif svl > 0.01 or gl > 0.02 then
      -- (only his speed along the ground set - the difference added; up / down left to the physics: setting
      -- that too kept pushing him down into the ground he'd landed on, till it threw him back up)
      local cur = w.vWorld or vec3(0, 0, 0)
      pcall(function()
        local veh = scenetree.findObjectById(w.vid)
        veh:applyClusterVelocityScaleAdd(veh:getRefNodeId(), 1, sv.x - cur.x, sv.y - cur.y, 0)
      end)
    end
    sd.tilt = sd.tilt + (rad(SD_LIE_TILT) - sd.tilt) * min(1, dt / (SD_TILT_T * 0.5))
    sd.lieK = min(1, (sd.lieK or 0) + dt / 0.12)
    -- (pushed off an edge lying there: the ragdoll)
    sd.offT = air and (sd.offT or 0) + dt or 0
    if sd.offT > SD_OFF_GROUND_T and ragdollOn and ragdollOn() and ragdollStart then
      if SD_LOG then log('I', logTag, 'Camera dive: off the ground lying there - ragdoll') end
      if ragdollStart(w, vec3(0, 0, 0), 'fall') then sdiveEnd(w, true); return { { C.idle, 0, 1 } }, false, false, w.lagYaw, false end
    end
  end
  sd.aimK = min(1, sd.aimK + dt / SD_AIM_T)
  -- (for the pose: the way his head leads - the dive's way, the walker's frame - how far over he is)
  local d = sd.dirW
  w.sdPose = { hd = vec3(d:dot(w.L), d:dot(w.B), 0), tilt = sd.tilt, lieK = sd.lieK or 0, aimK = smooth(sd.aimK) }
  local sig = 'sdive' .. sd.phase
  if w.sig ~= sig then
    local T = (sd.phase == 'air') and 0.2 or 0.15
    w.xfade, w.xfadeTau, w.xfadeTotal, w.xfadeNew = T, nil, T, true
    w.sig = sig
  end
  w.twistTarget = 0
  -- (the shoot-dodge's poses: the ones for the way he dives against his look - in the air, then lying, then up)
  if SD_POSES and C.sdAirF and C.sdLieF and C.sdUpKneel then
    w.sdPose.clips = true
    local airborne = (sd.phase == 'air' and air) or (sd.phase ~= 'air' and air and (sd.offT or 0) > SD_LIE_AIR_T)
    local F, Bk, L, R = sdWays(w, sd)
    local out = {}
    local function add(c, wt) if c and wt > 1e-4 then out[#out + 1] = { c, 0, wt } end end
    if sd.phase == 'up' then
      -- (from how he lay as he started up - to sitting (off his back / side) - to a knee - standing)
      local u = sd.upFrom or { F, Bk, L, R }
      local t = sd.upT or 0
      local ws, wk, wi, wl
      if sd.upSit then
        if t < SD_UP_SIT_T then local k = smooth(t / SD_UP_SIT_T); wl, ws, wk, wi = 1 - k, k, 0, 0
        elseif t < SD_UP_KNEEL_T then local k = smooth((t - SD_UP_SIT_T) / (SD_UP_KNEEL_T - SD_UP_SIT_T)); wl, ws, wk, wi = 0, 1 - k, k, 0
        else local k = smooth((t - SD_UP_KNEEL_T) / (SD_UP_STAND_T - SD_UP_KNEEL_T)); wl, ws, wk, wi = 0, 0, 1 - k, k end
      else
        if t < SD_UP_KNEEL_T then local k = smooth(t / SD_UP_KNEEL_T); wl, ws, wk, wi = 1 - k, 0, k, 0
        else local k = smooth((t - SD_UP_KNEEL_T) / (SD_UP_STAND_T - SD_UP_KNEEL_T)); wl, ws, wk, wi = 0, 0, 1 - k, k end
      end
      add(C.sdLieF, wl * u[1]); add(C.sdLieB, wl * u[2]); add(C.sdLieL, wl * u[3]); add(C.sdLieR, wl * u[4])
      add(C.sdUpSit, ws); add(C.sdUpKneel, wk); add(C.idle, wi)
      w.sdPose.fitK, w.sdPose.fitAll = 1 - wi, wl < 0.5          -- (on the ground till he stands: a knee / a foot down too)
    else
      local a = (sd.phase == 'air') and 1 or (1 - (sd.lieK or 0))
      add(C.sdAirF, F * a); add(C.sdAirB, Bk * a); add(C.sdAirL, L * a); add(C.sdAirR, R * a)
      add(C.sdLieF, F * (1 - a)); add(C.sdLieB, Bk * (1 - a)); add(C.sdLieL, L * (1 - a)); add(C.sdLieR, R * (1 - a))
      -- (as the older dive did: already in the air his body brought down round the walker's ball as far as he's turned
      -- over - the ball under his middle, not under his feet - so the ball touching down is his body touching down,
      -- nothing dropping on to the ground after it; lying: all the way)
      local over = clampN((sd.tilt or 0) / rad(SD_LIE_TILT), 0, 1)
      w.sdPose.fitK, w.sdPose.fitAll = max(over, 1 - a), false
    end
    if #out == 0 then out[1] = { C.sdLieF, 0, 1 } end
    return out, airborne, true, sd.yaw, false
  end
  -- (the body: standing straight - the idle's own breathing - turned over flat in botPose)
  w.idleT = ((w.idleT or 0) + dt) % (C.idle.n / C.idle.fps)
  -- (airborne: in the air of the dive - or, lying, gone off a ledge (off the ground a moment, not a bump):
  -- his body goes with the walker as it falls, not put on the ground far below it)
  local airborne = (sd.phase == 'air' and air) or (sd.phase ~= 'air' and air and (sd.offT or 0) > SD_LIE_AIR_T)
  return { { C.idle, w.idleT * C.idle.fps, 1 } }, airborne, true, sd.yaw, false
end

-- his whole body turned over (13_bot botPose, after the clips and the body's turn, before the bones are
-- placed): about the hips, his head toward the dive's way, his facing (the camera's) kept - and his hips
-- brought down to lying height as he goes over. Returns the hips' new place
function sdiveTilt(B, C, Q, w, hx, hy, hz)
  local sp = w.sdPose
  if not sp then return hx, hy, hz end
  if sp.clips then
    -- (the shoot-dodge's poses: over already. On the ground: his body put down on it - his lowest point (the bulky
    -- pieces' corners) at the ground, as he really is in the game, not as far up as the pose had his hips in its own
    -- scene. Lying: only his body, thighs and shins count - not his feet / toes / hands (the toes poking down, the
    -- gun held out, left him floating at the hips); getting up: all of him - a knee and a foot down)
    local k = sp.fitK or 0
    if k < 1e-3 then return hx, hy, hz end
    local P = {}
    for bi = 1, B.n do
      local p = B.parent[bi]
      if p == 0 then P[bi] = vec3(0, 0, 0) else P[bi] = P[p] + qrot(Q[p], B.off[bi]) end
    end
    local lowest = nil
    for _, pr in ipairs(B.probes or {}) do
      local nm = B.names[pr.bi] or ''
      local skip = not sp.fitAll and (nm:find('Foot') or nm:find('Toe') or nm:find('Hand') or nm:find('Arm') or nm:find('Shoulder'))
      if not skip then
        local hp, q = P[pr.bi], Q[pr.bi]
        for _, o in ipairs(pr.pts) do
          local z = hp.z + qrot(q, o).z
          if not lowest or z < lowest then lowest = z end
        end
      end
    end
    -- (the legs have no corners of their own: the knees, and - getting up - the ankles and toes, by their joints
    -- less how far out the body is round them there)
    local function joint(nm, r)
      local bi = B.idx[nm]
      if bi and P[bi] then local z = P[bi].z - r; if not lowest or z < lowest then lowest = z end end
    end
    joint('LeftLeg', SD_KNEE_R); joint('RightLeg', SD_KNEE_R)
    if sp.fitAll then
      joint('LeftFoot', SD_ANKLE_R); joint('RightFoot', SD_ANKLE_R); joint('LeftToeBase', SD_TOE_R); joint('RightToeBase', SD_TOE_R)
    end
    if not lowest then return hx, hy, hz end
    local lieH = -lowest + SD_SKIN
    -- (off the ground he's carried by - 13_bot botPose has his hips at standing height over the walker's ball, the
    -- ball's own place on the ground counted: from there down by as much as lying is lower than standing)
    return hx, hy, hz + (lieH - (C.standH or 0.95)) * k
  end
  local hd = unitH(sp.hd)
  if not hd then return hx, hy, hz end
  -- (axis: up x head-way - up turned on to the head-way)
  local ax, ay = -hd.y, hd.x
  local h = sp.tilt * 0.5
  local cw, sn = cos(h), sin(h)
  local rx, ry = ax * sn, ay * sn
  for bi = 1, B.n do
    local q = Q[bi]
    local a, b, c, d = qmul(cw, rx, ry, 0, q[1], q[2], q[3], q[4])
    Q[bi] = { a, b, c, d }
  end
  -- (lying height: his lowest corner - the bulky pieces' - on the ground, the hips at the origin)
  local P = {}
  local lowest = 0
  for bi = 1, B.n do
    local p = B.parent[bi]
    if p == 0 then P[bi] = vec3(0, 0, 0) else P[bi] = P[p] + qrot(Q[p], B.off[bi]) end
  end
  if #B.probes > 0 then
    for _, pr in ipairs(B.probes) do
      local hp, q = P[pr.bi], Q[pr.bi]
      for _, o in ipairs(pr.pts) do
        local z = hp.z + qrot(q, o).z
        if z < lowest then lowest = z end
      end
    end
  else
    for bi = 1, B.n do if P[bi].z < lowest then lowest = P[bi].z end end
    lowest = lowest - 0.1
  end
  local lieH = -lowest + SD_SKIN
  local standH = C.standH or 0.95
  -- (as far over as he is: in the air the ball's height above the ground on top, down: on it)
  local k = clampN(sp.tilt / rad(SD_LIE_TILT), 0, 1)
  k = max(k, sp.lieK or 0)
  return hx, hy, hz + (lieH - standH) * k
end

-- his arms reaching toward where the camera looks, his head turned to it (13_bot botPose, with its bone
-- helpers: after the clips' arms and the other reaches)
function sdiveAim(B, H, Q, w, g, fk, armTo, turnAll)
  local sp = w.sdPose
  if not (sp and w.refPos and w.L and w.B) then return end
  local k = sp.aimK or 0
  if k < 0.01 then return end
  local up = w.U or vec3(0, 0, 1)
  -- (the camera's look, the walker's frame - pitch and all)
  local cf = w.camFwd
  if not cf then return end
  local pitch = w.camPitch or 0
  local cw = vec3(cf.x, cf.y, 0)
  if cw:length() < 1e-4 then return end
  cw = cw:normalized()
  local lookW = cw * cos(pitch) + up * sin(pitch)
  local look = vec3(lookW:dot(w.L), lookW:dot(w.B), lookW:dot(up))
  local iC, iN, iHd = B.idx.Spine2, B.idx.Neck, B.idx.Head
  if not iC then return end
  local chestF = qrot(Q[iC], vec3(0, -1, 0))
  local chestL = qrot(Q[iC], vec3(1, 0, 0))
  local base = H[iC]
  local T = base + look * SD_AIM_DIST
  -- (the head first: turned toward the look, the neck taking some of it)
  if iN and iHd then
    local hf = qrot(Q[iHd], vec3(0, -1, 0))
    local a1, b1, c1, d1 = turnTo(hf, look, 0.4 * k, rad(SD_HEAD_MAX))
    turnAll(iN, a1, b1, c1, d1)
    hf = qrot(Q[iHd], vec3(0, -1, 0))
    local a2, b2, c2, d2 = turnTo(hf, look, 0.6 * k, rad(SD_HEAD_MAX * 0.6))
    turnAll(iHd, a2, b2, c2, d2)
  end
  -- (both arms, near straight, from each shoulder at the point - never round behind his chest; the shoot-dodge's
  -- poses have their own - both hands out together on the look)
  if sp.clips then return end
  for si, sd in ipairs({ 'Left', 'Right' }) do
    local iS, iE, iW = B.idx[sd .. 'Arm'], B.idx[sd .. 'ForeArm'], B.idx[sd .. 'Hand']
    if iS and iE and iW then
      local sg = si == 1 and 1 or -1
      local S = H[iS]
      local dd = T - S
      if dd:length() < 0.05 then dd = chestF end
      dd = dd:normalized()
      local ahead = dd:dot(chestF)
      if ahead < -0.1 then dd = (dd + chestF * (-0.1 - ahead)):normalized() end
      local reach = ((H[iE] - S):length() + (H[iW] - H[iE]):length()) * 0.94
      armTo(sd, S + dd * reach, k, chestL * (0.5 * sg) - up * 0.6)
      -- (the hand on along the forearm)
      local E, Wr = H[iE], H[iW]
      local fa = Wr - E
      if fa:length() > 1e-4 then
        local q = Q[iW]
        local fingers = qrot(q, vec3(sg, 0, 0))
        local a3, b3, c3, d3 = turnTo(fingers, fa, k * 0.8, rad(60))
        turnAll(iW, a3, b3, c3, d3)
      end
    end
  end
end

-- the pose with the dive on: the knocked-over rules (no feet on the ground, no leaning into the walk, no
-- arms floating up in the air) - botPose run as if he were down
SD_KO = { phase = 'sdive' }
local botPoseInner = botPose
function botPose(B, C, blend, g)
  local w = g and g.w
  if w and w.sdive and not w.ko then
    w.ko = SD_KO
    local okP, r = pcall(botPoseInner, B, C, blend, g)
    if w.ko == SD_KO then w.ko = nil end
    if not okP then error(r, 0) end
    return r
  end
  return botPoseInner(B, C, blend, g)
end

-- lying / sliding on a slope (the dive down on the ground, the running slide): his whole body tilted to lie
-- along the ground under him, not level with the world - level, going down a slope his head or feet sank
-- into it. The ground's lean traced around him (four rays, ~10 a second), eased in and out; his hips put at
-- the height that keeps him as far off the sloping ground as he'd be off flat ground.
SD_SLOPE_ALIGN = true
SD_SLOPE_ALIGN_MAX = 35                  -- tilted at most this far (deg)
SD_SLOPE_ALIGN_T = 0.12                  -- the lean eased toward the ground's over about this long (s)
local function sdGroundGrad(w)
  local p = w.refPos
  if not p then return nil end
  local function gz(x, y)
    local o = vec3(x, y, p.z + 0.3)
    local okR, t = pcall(castRayStatic, o, vec3(0, 0, -1), 2.5)
    if okR and type(t) == 'number' and t < 2.499 then return o.z - t end
    return nil
  end
  local d = 0.4
  local a, bx, by, c = gz(p.x - d, p.y - d), gz(p.x + d, p.y - d), gz(p.x - d, p.y + d), gz(p.x + d, p.y + d)
  if not (a and bx and by) then return nil end
  local gx, gy = (bx - a) / (2 * d), (by - a) / (2 * d)
  if c then gx, gy = (bx - a + c - by) / (4 * d), (by - a + c - bx) / (4 * d) end
  if abs(gx) > 1.2 or abs(gy) > 1.2 then return nil end            -- (a step / kerb under one corner: not a slope)
  return vec3(gx, gy, 0)
end
-- the lowest the body reaches along n from the hips (its bulky pieces' corners)
local function sdLowAlong(B, Q, n)
  local P = {}
  local lowest = 0
  for bi = 1, B.n do
    local p = B.parent[bi]
    if p == 0 then P[bi] = vec3(0, 0, 0) else P[bi] = P[p] + qrot(Q[p], B.off[bi]) end
  end
  if #B.probes > 0 then
    for _, pr in ipairs(B.probes) do
      local hp, q = P[pr.bi], Q[pr.bi]
      for _, o in ipairs(pr.pts) do
        local z = (hp + qrot(q, o)):dot(n)
        if z < lowest then lowest = z end
      end
    end
  else
    for bi = 1, B.n do local z = P[bi]:dot(n); if z < lowest then lowest = z end end
  end
  return lowest
end
function sdSlopeAlign(B, Q, w, hx, hy, hz, dt)
  if not (SD_SLOPE_ALIGN and w and w.L and w.B and B and B.n) then return hx, hy, hz end
  dt = dt or 0.016
  -- (on: lying after the dive, or in the running slide - on the ground)
  local sd = w.sdive
  local on = ((sd and sd.phase == 'down') or (w.slide and w.slide.g) or false) and not w.inAir   -- (off a ledge: eased back level)
  local st = w.sdAlign or { k = 0, n = vec3(0, 0, 1), t = 0 }
  w.sdAlign = st
  if not on and st.k <= 0 then st.k = 0; return hx, hy, hz end
  -- (the ground's lean, in the walker's frame (x along L, y along B), traced ~10 a second)
  st.t = st.t - dt
  if on and st.t <= 0 then
    st.t = 0.1
    local g = sdGroundGrad(w)
    if g then
      local gl, gb = g:dot(w.L), g:dot(w.B)
      st.tgt = vec3(-gl, -gb, 1):normalized()
    else st.tgt = vec3(0, 0, 1) end
  end
  local tgt = on and (st.tgt or vec3(0, 0, 1)) or vec3(0, 0, 1)
  local e = min(1, dt / SD_SLOPE_ALIGN_T)
  st.n = (st.n + (tgt - st.n) * e):normalized()
  st.k = clampN(st.k + (on and 1 or -1) * dt / SD_SLOPE_ALIGN_T, 0, 1)
  local n = st.n
  -- (turned so his up becomes the ground's: about up x n, as far as the ground leans - capped - eased by k)
  local ang = math.acos(clampN(n.z, -1, 1))
  if ang < rad(0.5) then return hx, hy, hz end
  ang = min(ang, rad(SD_SLOPE_ALIGN_MAX)) * st.k
  local al = sqrt(n.x * n.x + n.y * n.y)
  local ux, uy = -n.y / al, n.x / al
  local low0 = sdLowAlong(B, Q, vec3(0, 0, 1))
  local h = ang * 0.5
  local cw, sn = cos(h), sin(h)
  for bi = 1, B.n do
    local q = Q[bi]
    local a, b, c, d = qmul(cw, ux * sn, uy * sn, 0, q[1], q[2], q[3], q[4])
    Q[bi] = { a, b, c, d }
  end
  -- (the ground he's on, as far as he's turned)
  local nz = cos(ang)
  local nU = vec3(ux, uy, 0):cross(vec3(0, 0, 1))
  local nn = vec3(0, 0, nz) + nU * sin(ang)                        -- (Rodrigues: up turned about u)
  if nn.z < 0.5 then return hx, hy, hz end
  local low1 = sdLowAlong(B, Q, nn)
  -- (as far off the sloping ground along it as he was off flat ground: hips height H' = (H + low0 - low1) / n.z)
  return hx, hy, (hz + low0 - low1) / nn.z
end
