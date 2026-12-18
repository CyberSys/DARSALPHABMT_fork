-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 2: pure math: arm IK, procedural arms, torso transform, the AC arm pose, leg math
-- Loaded by lua/ge/extensions/driverArms.lua; all parts share one environment, so a name
-- defined at the top level of one part is visible in all the others.
local abs, min, max, sin, cos, rad, sqrt, pi, floor = math.abs, math.min, math.max, math.sin, math.cos, math.rad, math.sqrt, math.pi, math.floor
local atan2 = math.atan2 or math.atan
local pairs, ipairs, type, tostring, tonumber, pcall, setmetatable, next, select = pairs, ipairs, type, tostring, tonumber, pcall, setmetatable, next, select
local math, table, string = math, table, string

-------------------------------------------------------------------------------
-- pure math (no engine calls, so it can be tested offline)
-------------------------------------------------------------------------------
function clampN(x, a, b) return x < a and a or (x > b and b or x) end
function smooth(t) t = clampN(t, 0, 1); return t * t * (3 - 2 * t) end

-- Two-bone IK. S = shoulder, T = target (wrist), a = upper arm, b = forearm,
-- pole = direction the elbow should bend toward. Returns elbow, wrist, reachable.
function solveIK(S, T, a, b, pole, alt)
  local d = T - S
  local dist = d:length()
  if dist < 1e-6 then d = pole; dist = 1e-3 end
  local dir = d * (1 / d:length())
  local reachable = true
  local maxReach, minReach = a + b - 1e-4, abs(a - b) + 1e-4
  if dist > maxReach then dist = maxReach; reachable = false end
  if dist < minReach then dist = minReach end
  local W = S + dir * dist
  local cosA = clampN((a * a + dist * dist - b * b) / (2 * a * dist), -1, 1)
  local sinA = sqrt(max(0, 1 - cosA * cosA))
  local p = pole - dir * pole:dot(dir)
  -- elbow direction almost along the arm: blend in the fallback so the elbow can't flip over
  local plen, pol = p:length(), pole:length()
  if pol > 1e-6 and plen < 0.3 * pol then
    local a2 = alt - dir * alt:dot(dir)
    local al = a2:length()
    if al > 1e-5 then
      local t = plen / (0.3 * pol)                                -- 1 = fine, 0 = useless
      p = p * t + a2 * ((1 - t) * 0.3 * pol / al)
    end
  end
  if p:length() < 1e-5 then p = alt - dir * alt:dot(dir) end
  p = p * (1 / p:length())
  local E = S + dir * (a * cosA) + p * (a * sinA)
  return E, W, reachable
end

-- shoulder protraction (lean toward the target) + IK. maxSlide = how far the root may slide
-- toward the target when it is out of reach (8 cm natural; larger keeps the hand/foot planted).
-- ok = false once it has to slide more than 2 cm (over-stretched: shown as a warning).
function solveArm(V, S, wrist, a, b, pole, side, maxSlide)
  local toW = wrist - S
  local excess = toW:length() - (a + b - 0.01)
  if excess > 0 then S = S + toW * (min(excess, maxSlide or 0.08) / toW:length()) end
  local E, W, ok = solveIK(S, wrist, a, b, pole, V(side, 0, 0))
  return S, E, W, ok and excess <= ((maxSlide or 0) > 1 and 0.02 or 0.08), max(excess, 0)
end
PLANT = 5.0   -- AC mode: hands never leave the wheel
LEG_PLANT = 0.02   -- (m: a leg short of its pedal pulls his hip this far toward it at most - then the foot comes off it)

-- the steering wheel in the car-local frame (x = car left, y = car rear, z = up)
function wheelFrame(V, camLocal, c)
  local t = rad(c.wheelTilt)
  return {
    wc = camLocal + V(c.wheelSide, -c.wheelFwd, -c.wheelDown),
    n = V(0, cos(t), sin(t)),     -- wheel axis, pointing at the driver
    u = V(0, -sin(t), cos(t)),    -- 12 o'clock
    l = V(1, 0, 0),               -- 9 o'clock
    R = c.wheelRadius,
  }
end

---------------------------------------------------------------- procedural mode
function newHand(home)
  return { home = home, grip = home, mode = 'grip', t = 0, fromA = home, toGrip = home, angle = home, lift = 0, settle = 0 }
end

function resetHands(hands, gripAngle)
  hands[1] = newHand(gripAngle)
  hands[2] = newHand(-gripAngle)
end

function startMove(h, fromA, targetWorld, steer, steerRate, c)
  h.mode, h.t, h.fromA, h.toGrip = 'move', 0, fromA, targetWorld - steer
  h.dur = clampN(min(c.regrabTime, 70 / max(abs(steerRate), 1)), 0.06, 1)
end

function updateHands(hands, steer, steerRate, dt, c)
  for i = 1, 2 do
    local h, o = hands[i], hands[3 - i]
    if h.mode == 'grip' then
      if not c.handOverHand then h.grip = h.home - steer end
      local a = steer + h.grip
      local off = a - h.home
      h.settle = (abs(steerRate) < 40) and (h.settle + dt) or 0
      if c.handOverHand then
        local otherHolding = o.mode == 'grip'
        if abs(off) > c.reachWindow and (otherHolding or abs(off) > c.reachWindow * 1.4) then
          local s = off > 0 and 1 or -1
          startMove(h, a, h.home - s * c.reachWindow * 0.35, steer, steerRate, c)
        elseif otherHolding and abs(off) > 35 and h.settle > 0.5 then
          startMove(h, a, h.home, steer, steerRate, c)
        end
      end
      h.angle, h.lift = a, 0
    else
      h.t = h.t + dt / (h.dur or max(c.regrabTime, 0.05))
      local target = steer + h.toGrip
      h.angle = h.fromA + (target - h.fromA) * smooth(h.t)
      h.lift = sin(pi * clampN(h.t, 0, 1))
      if h.t >= 1 then
        h.mode, h.grip, h.angle, h.lift, h.settle = 'grip', h.toGrip, target, 0, 0
      end
    end
  end
end

function buildPoseProcedural(V, camLocal, seat, hands, c, wfOverride)
  local wf = wfOverride or wheelFrame(V, camLocal, c)
  local out = { wf = wf, arms = {} }
  for i = 1, 2 do
    local side = (i == 1) and 1 or -1
    local h = hands[i]
    local a = rad(h.angle)
    local radial = wf.u * cos(a) + wf.l * sin(a)
    local tangent = wf.u * (-sin(a)) + wf.l * cos(a)
    local grip = wf.wc + radial * wf.R + wf.n * (h.lift * 0.08) + radial * (-h.lift * 0.03)
    local wrist = grip + radial * 0.045 + wf.n * 0.045
    local S0 = camLocal + seat + V(side * c.shoulderWidth * 0.5, c.shoulderBack, -c.shoulderDown)
    local S, E, W, ok = solveArm(V, S0, wrist, c.upperArm, c.forearm, V(side * c.elbowOut, 0.15, -1), side)
    out.arms[i] = { shoulder = S, elbow = E, wrist = W, grip = grip, tangent = tangent, reachable = ok }
  end
  return out
end

---------------------------------------------------------------- torso (rigid body: chest, shoulders, hips, head)
function v3(t) return vec3(t[1], t[2], t[3]) end

-- rotate vector v around unit axis k by angle a (radians)
function rotAround(v, k, a)
  if a == 0 then return v end
  local ca, sa = cos(a), sin(a)
  return v * ca + k:cross(v) * sa + k * (k:dot(v) * (1 - ca))
end

-- The torso moves as ONE rigid body: offset (acBody*, + seat) then recline / lean / twist
-- around the hip centre. X.P(p) maps an AC point (already offset by bodyOff) into place,
-- X.R(v) rotates a direction. Hands and feet are NOT part of it (they stay on the wheel and
-- pedals); arms and legs are re-solved between the torso and them.
-- AX, AY, AZ: defined further on 
dynTorso = { recline = 0, lean = 0, twist = 0, dz = 0, dx = 0, dy = 0 }   -- extra lean while reaching for a far cabin control (deg)
function torsoXform(anim, wc, bodyOff, c)
  AX, AY, AZ = AX or vec3(1, 0, 0), AY or vec3(0, 1, 0), AZ or vec3(0, 0, 1)
  local hc
  if anim and anim.legs and anim.legs.L and anim.legs.R then
    hc = wc + (v3(anim.legs.L.hip) + v3(anim.legs.R.hip)) * 0.5 + bodyOff
  else
    hc = wc + bodyOff
  end
  local recl = -rad((c.torsoRecline or 0) + dynTorso.recline)
  local lean, twist = rad((c.torsoLean or 0) + dynTorso.lean), rad((c.torsoTwist or 0) + (dynTorso.twist or 0))
  local function RL(v) return rotAround(rotAround(rotAround(v, AX, recl), AY, lean), AZ, twist) end
  local Mt = dynTorso.M                      -- a whole rotation instead (walking: columns x, y, z)
  if Mt then RL = function(v) return Mt[1] * v.x + Mt[2] * v.y + Mt[3] * v.z end end
  local dz = vec3(dynTorso.dx or 0, dynTorso.dy or 0, dynTorso.dz or 0)
  local function PL(p) return hc + RL(p - hc) + dz end
  local Mc = dynChest.M                      -- the chest's whole rotation (world, walking)
  if Mc and anim and anim.waist then
    local wa = wc + v3(anim.waist) + bodyOff
    local W = PL(wa)
    local function R(v) return Mc[1] * v.x + Mc[2] * v.y + Mc[3] * v.z end
    return { hc = hc, R = R, P = function(p) return W + R(p - wa) end, RL = RL, PL = PL, W = W }
  end
  -- the upper body (chest, shoulders, head) can bend on its own at the waist (dynChest, deg,
  -- in the torso's own axes); with no bend it's the same as the lower body
  local cr, cl, ct = dynChest.recline or 0, dynChest.lean or 0, dynChest.twist or 0
  local wj = anim and anim.waist
  if (cr == 0 and cl == 0 and ct == 0) or not wj then
    local W = wj and PL(wc + v3(wj) + bodyOff) or nil
    return { hc = hc, R = RL, P = PL, RL = RL, PL = PL, W = W }
  end
  local wa = wc + v3(wj) + bodyOff
  local cR, cL, cT = -rad(cr), rad(cl), rad(ct)
  local function RC(v) return rotAround(rotAround(rotAround(v, AX, cR), AY, cL), AZ, cT) end
  local function R(v) return RL(RC(v)) end
  local W = PL(wa)
  return { hc = hc, R = R, P = function(p) return W + RL(RC(p - wa)) end, RL = RL, PL = PL, W = W }
end
dynChest = { recline = 0, lean = 0, twist = 0 }   -- extra bend of the upper body at the waist (deg; walking)

-- the torso piece frames from a torsoXform: lower body ('body'), chest, and the waist joint
function torsoFrames(X, wc, bodyOff)
  local body = { o = X.PL(wc + bodyOff), x = X.RL(vec3(1, 0, 0)), y = X.RL(vec3(0, 1, 0)), z = X.RL(vec3(0, 0, 1)) }
  body.chest = { o = X.P(wc + bodyOff), x = X.R(vec3(1, 0, 0)), y = X.R(vec3(0, 1, 0)), z = X.R(vec3(0, 0, 1)) }
  body.W = X.W or body.o
  return body
end

---------------------------------------------------------------- AC animation mode
-- hand joint layout in the baked data: 1 wrist, then thumb/index/middle/ring/pinkie x (j1, j2, j3, tip)
NJ = 21

function lerpArr(a, b, t, out)
  for k = 1, #a do out[k] = a[k] + (b[k] - a[k]) * t end
  return out
end

-- steering angle (deg, + = left) -> fractional frame of the baked steer animation
function steerFrame(anim, s)
  local lock = anim.lock
  if anim.periodic then
    s = ((s + lock) % (2 * lock)) - lock
  else
    s = clampN(s, -lock, lock)
  end
  return clampN((s / lock * 0.5 + 0.5) * (anim.frames - 1), 0, anim.frames - 1)
end

-- Shift timeline (AC driver3d.ini timings): blend in, play forward, hold, play back, blend out.
-- Returns blend weight and fractional frame, or nil when finished.
function shiftSample(timing, nframes, t)
  local tb, tp, ts, tn = max(timing.blend, 1e-3), max(timing.positive, 1e-3), timing.static, max(timing.negative, 1e-3)
  local last = nframes - 1
  if t < tb then return t / tb, 0 end
  t = t - tb
  if t < tp then return 1, t / tp * last end
  t = t - tp
  if t < ts then return 1, last end
  t = t - ts
  if t < tn then return 1, (1 - t / tn) * last end
  t = t - tn
  if t < tb then return 1 - t / tb, 0 end
  return nil
end

-- Builds both arms from the AC animation. steer in degrees (+ = left).
-- shift = {w = weight, frame = fractional frame} or nil. mirror = right-hand drive.
scratch = { a = {}, b = {}, h = {}, hs = {}, r = {}, rs = {} }
FIST = {2, 6, 10, 14, 18, 7, 11, 15}
-- THE PALM ON A HANDBRAKE: the middle of the palm (the wrist and the four knuckles), moved out from the bones to the
-- palm's side by HB_PALM_OFF - that's the point put on the lever's handle (not the curled fingers' middle: the hand
-- sat over the handle, the palm off it). get(j): the hand's point j (1 the wrist, 6 / 10 / 14 / 18 the knuckles, 13
-- the middle finger's tip - the fingers curl to the palm's side)
PALM_PTS = {1, 6, 10, 14, 18}
HB_PALM_OFF = 0.035                      -- (m: the palm's skin and the handle's thickness, from the hand's bones)
function palmGrip(get)
  local w, i, m, r, p = get(1), get(6), get(10), get(14), get(18)
  local c = (w + i + m + r + p) * 0.2
  local n = (m - w):cross(i - p)
  local l = n:length()
  if l < 1e-9 then return c, nil end
  n = n * (1 / l)
  if (get(13) - m):dot(n) < 0 then n = n * -1 end
  return c + n * HB_PALM_OFF, n
end

-- The AC animation holds the wheel slightly crooked with the wheel straight (left hand a bit
-- above 9 o'clock, right hand at 3). Turn each hand around the wheel centre so both sit level
-- at 9 and 3; the same small turn is kept through the whole steering range.
function levelRot(anim)
  local lr = anim._levelRot
  if lr then return lr end
  lr = { L = 0, R = 0 }
  local okL = pcall(function()
    local f = steerFrame(anim, 0)
    local i0 = floor(f); local i1 = min(i0 + 1, anim.frames - 1); local t = f - i0
    local F0, F1 = anim.steer[i0 + 1], anim.steer[i1 + 1]
    local function g(side, k) return F0[side].grip[k] + (F1[side].grip[k] - F0[side].grip[k]) * t end
    local eL = atan2(g('L', 2), g('L', 1))            -- height above 9 o'clock
    local eR = atan2(g('R', 2), -g('R', 1))           -- height above 3 o'clock
    if math.abs(eL) < rad(25) and math.abs(eR) < rad(25) then lr.L, lr.R = -eL, eR end
  end)
  anim._levelRot = lr
  return lr
end
-- THE HANDS LOCKED TO THE RIM: the steering animation's hands, on the rim, turn 0.6-1.3x as far as the wheel
-- does - the wheel slipped through them. Worked out once from the animation, per frame and hand: how far round
-- the rim to turn the hand so that while it holds the rim it goes round exactly with the wheel; when that
-- would carry it more than GRIP_REGRIP away from where the animation has it, a quick re-grip (the hand lifted
-- GRIP_LIFT off the rim, put back where the animation wants it). Off the rim (the crossovers): as animated
GRIP_REGRIP = math.rad(25)
GRIP_LIFT = 0.025                        -- (m, toward the driver)
GRIP_ON = 0.03                           -- on the rim: the grip this near the rim's radius (m)
GRIP_TAPER = 2                           -- frames before letting go of the rim: the correction eased off
function gripLock(anim)
  local gl = anim._gripLock
  if gl ~= nil then return gl or nil end
  anim._gripLock = false
  local n, lock, R = anim.frames, anim.lock, anim.wheel and anim.wheel.radius
  if not (n and lock and R and anim.steer and #anim.steer >= n) then return nil end
  local out = {}
  for _, side in ipairs({ 'L', 'R' }) do
    local th, on, sdeg = {}, {}, {}
    local prev
    for f = 0, n - 1 do
      local g = anim.steer[f + 1][side].grip
      local a = atan2(g[2], g[1])
      if prev then while a - prev > pi do a = a - 2 * pi end; while a - prev < -pi do a = a + 2 * pi end end
      prev = a
      th[f], on[f] = a, abs(sqrt(g[1] * g[1] + g[2] * g[2]) - R) < GRIP_ON
      sdeg[f] = (f / (n - 1) * 2 - 1) * lock
    end
    -- (which way the hands go round as the wheel turns: the animation's own, from its gripping frames)
    local sum = 0
    for f = 1, n - 1 do if on[f] and on[f - 1] then sum = sum + (th[f] - th[f - 1]) / rad(sdeg[f] - sdeg[f - 1]) end end
    local k = sum < 0 and -1 or 1
    local d, lift = {}, {}
    for f = 0, n - 1 do d[f], lift[f] = 0, 0 end
    -- (locked from a frame on, one way through the grip: ref the hand's angle there)
    local function lockRun(fs, fe, step)
      local f0, ref = fs, th[fs]
      for g = fs, fe, step do
        local ideal = ref + k * rad(sdeg[g] - sdeg[f0])
        local dd = ideal - th[g]
        if abs(dd) > GRIP_REGRIP then
          -- (re-grip: from here on, back where the animation has it - lifted through the change)
          ref = th[g] - k * rad(sdeg[g] - sdeg[f0]); dd = 0
          lift[g] = GRIP_LIFT; if g ~= fs then lift[g - step] = GRIP_LIFT end
        end
        d[g] = dd
      end
    end
    local mid = floor((n - 1) / 2)                                   -- (the wheel straight: frames mid, mid + 1)
    local f = 0
    while f < n do
      if on[f] then
        local f0 = f
        local e = f
        while e + 1 < n and on[e + 1] do e = e + 1 end
        local centre = f0 <= mid and e >= mid + 1
        if centre then
          -- (the grip the wheel straight is in: locked out from the middle both ways, so with the wheel straight both
          -- hands are exactly where the animation has them - mirror images - and eased off toward either end)
          lockRun(mid, f0, -1); lockRun(mid + 1, e, 1)
          for t = 0, GRIP_TAPER - 1 do
            local g = f0 + t
            if g < mid then d[g] = d[g] * (t + 1) / (GRIP_TAPER + 1) end
          end
        else
          lockRun(f0, e, 1)
        end
        for t = 0, GRIP_TAPER - 1 do
          local g = e - t
          if g >= f0 and (not centre or g > mid + 1) then d[g] = d[g] * (t + 1) / (GRIP_TAPER + 1) end
        end
        f = e + 1
      else f = f + 1 end
    end
    out[side] = { d = d, lift = lift, k = k }
  end
  anim._gripLock = out
  return out
end

-- GRIP: a hand opened or closed from its pose. a: +1 closes it to a fist (each finger joint bent on by
-- GRIP_CURL deg, the thumb by GRIP_THUMB), -1 opens it to a flat palm (each joint straightened by all of its
-- bend), between in proportion. Each finger turns about its own bend axis (the way it already curls), round
-- its knuckle, middle and end joints in turn. pts: the hand's 21 points (1 wrist, 2-5 thumb, 6-9 index, 10-13
-- middle, 14-17 ring, 18-21 pinkie) - changed in place
GRIP_CURL = { 35, 45, 30 }
GRIP_THUMB = { 20, 30, 25 }
local function bendAngle(a, b)
  local la, lb = a:length(), b:length()
  if la < 1e-6 or lb < 1e-6 then return 0 end
  local cs = a:dot(b) / (la * lb)
  return math.acos(math.max(-1, math.min(1, cs)))
end
function curlHand(pts, a)
  if not a or math.abs(a) < 1e-3 or not (pts and pts[21]) then return end
  if a > 1 then a = 1 elseif a < -1 then a = -1 end
  local px = pts[10] - pts[1]
  local pl = px:length()
  if pl < 1e-6 then return end
  px = px * (1 / pl)
  -- (a finger held straight has no bend of its own to follow: the middle finger's axis, else across the palm)
  local fallback
  for _, f in ipairs({ 2, 1, 3, 4, 0 }) do
    local j = 2 + 4 * f
    local b = pts[j + 1] - pts[j]
    local t = pts[j + 3] - pts[j]
    local bl = b:length()
    if bl > 1e-6 then
      local bu = b * (1 / bl)
      local dev = t - bu * t:dot(bu)
      if dev:length() > 0.004 then local ax = bu:cross(dev); fallback = ax * (1 / ax:length()); break end
    end
  end
  if not fallback then return end
  for f = 0, 4 do
    local j = 2 + 4 * f
    local b = pts[j + 1] - pts[j]
    local t = pts[j + 3] - pts[j]
    local bl = b:length()
    local ax = fallback
    if bl > 1e-6 then
      local bu = b * (1 / bl)
      local dev = t - bu * t:dot(bu)
      if dev:length() > 0.004 then local x = bu:cross(dev); ax = x * (1 / x:length()) end
    end
    local amt = (f == 0) and GRIP_THUMB or GRIP_CURL
    for k = 1, 3 do
      local piv = pts[j + k - 1]
      local ang
      if a > 0 then ang = math.rad(amt[k]) * a
      else
        -- (opened: straightened by this much of its bend - its knuckle against the palm's line, the others
        -- against the piece before)
        local prev = (k == 1) and ((f == 0) and (pts[j] - pts[1]) or px) or (pts[j + k - 1] - pts[j + k - 2])
        ang = bendAngle(prev, pts[j + k] - piv) * a * ((f == 0) and 0.6 or 1)
      end
      if ang ~= 0 then
        for q = j + k, j + 3 do pts[q] = piv + rotAround(pts[q] - piv, ax, ang) end
      end
    end
  end
end
-- this hand's grip now (cfg): on the shift knob / handbrake lever while it holds it (by how far it's there),
-- else on the wheel; none while it reaches for a control
GRIP_CENTRE_ON = false                   -- (off: the hands as the steering animation has them, its own grip all the way round)
GRIP_CENTRE = 0.8                        -- the grip on the wheel near straight ahead (0 = the AC hand, 1 = a fist)
GRIP_CENTRE_IN, GRIP_CENTRE_OUT = 20, 60  -- deg of steering: all of it up to here, none from here
local function gripAmount(c, outIdx, holdW, holdKey, reachW)
  local wheel = (outIdx == 1) and (c.gripWheelL or 0) or (c.gripWheelR or 0)
  local g = wheel
  if holdKey and holdW > 0 then g = wheel + ((c[holdKey] or 0) - wheel) * holdW end
  return g * (1 - (reachW or 0))
end

-- A SQUARE / FORMULA WHEEL (a yoke - its two side grips, nothing round the top and bottom): both hands stay on its grips
-- and turn with it, never hand over hand - the steering clip held where it is with the wheel straight, and the hands
-- turned round the column by the wheel's own angle. Found from the rim's measure (32_wheelmeasure rows: a round rim
-- the same radius all the way round; a yoke's falls away top and bottom) - or set on for the car (yokeOn), or the
-- finding switched off (yokeAuto)
YOKE_ROW_K = 0.7                          -- (a rim this much smaller than its middle radius ...)
YOKE_ROWS_MIN = 4                         -- (... in at least this many of its 36 places round, side by side: a yoke)
YOKE_ELBOW = { 0.6, 0.2, -0.75 }           -- a yoke's elbows with the wheel straight: out (to his side), back, down
YOKE_ELBOW_TURN = 0.45                    -- ... turned round the column with the hand by this share of its turn
YOKE_ELBOW_DOWN = 0.15                    -- ... and always at least this much down (never up over the hand)
local yokeCache = setmetatable({}, { __mode = 'k' })
function yokeOf(wf)
  local rows = wf and wf.rows
  if type(rows) ~= 'table' or #rows < 8 then return false end
  local v = yokeCache[rows]
  if v ~= nil then return v end
  local s = {}
  for i, r in ipairs(rows) do s[i] = r end
  table.sort(s)
  local med = s[math.floor(#s / 2) + 1]
  -- (the longest run of them side by side, round the rim: a yoke's open top / bottom - a few odd low ones dotted
  -- round a low-detail round rim aren't)
  local N, best, run = #rows, 0, 0
  for i = 1, 2 * N do
    if rows[((i - 1) % N) + 1] < med * YOKE_ROW_K then run = run + 1; if run > best then best = run end else run = 0 end
  end
  v = math.min(best, N) >= YOKE_ROWS_MIN
  yokeCache[rows] = v
  return v
end
function yokeWanted(c, wf)
  if c and c.yokeOn == true then return true end
  if c and c.yokeAuto == false then return false end
  return yokeOf(wf)
end
function buildPoseAC(V, anim, camLocal, seat, steer, shift, mirror, c, wfOverride, knob, reach, crash, paddle)
  -- reach: one hand's {out = 1 | 2, ...}, or a list of them (both hands, e.g. hands up)
  local reachBy = {}
  if reach then
    if reach.out then reachBy[reach.out] = reach else for _, r in ipairs(reach) do if r.out then reachBy[r.out] = r end end end
  end
  local wf = wfOverride or wheelFrame(V, camLocal, c)
  local wc, l, u, n = wf.wc, wf.l, wf.u, wf.n
  local s = mirror and -steer or steer
  local yoke = (not c._base) and yokeWanted(c, wf)
  -- (a yoke on the main clip: the clip held straight, the hands turned below. On the formula car's own clip
  -- (03_vehicle activeAnim): played as it is, past its end the hands turned on with the wheel)
  local handYoke = yoke and not anim.formula
  local f = handYoke and steerFrame(anim, 0) or steerFrame(anim, s)
  local i0 = floor(f); local i1 = min(i0 + 1, anim.frames - 1); local t = f - i0
  local F0, F1 = anim.steer[i0 + 1], anim.steer[i1 + 1]
  local onRim = not c._base                                         -- (the hands held on to this rim's guide circle - on foot, the walker's own: not)
  local shiftSide = (anim.shiftTiming and anim.shiftTiming.invertHands) and 'L' or 'R'
  local mx = mirror and -1 or 1
  local bodyOff = V(c.acBodySide, -c.acBodyFwd, c.acBodyUp) + seat
  local fS, fF, fU = c.shifterSide or 0, c.shifterFwd or 0, c.shifterUp or 0
  if shifterFit and knob and not (shift and shift.hb) then fS, fF, fU = shifterFit(c) end   -- (the measured knob: 03_vehicle)
  -- (a knob found from its model: the hand that bit higher on it - the knob's top in his palm, not through his knuckles)
  if knob and not (shift and shift.hb) and not c._base and state.knobFrom == 'model' then fU = fU + KNOB_GRIP_UP end
  local shifterOff = V(fS * mx, -fF, fU)

  local out = { wf = wf, arms = {}, steerAt = { i0 = i0, i1 = i1, t = t, mirror = mirror }, yoke = yoke or nil, formula = (yoke and anim.formula) or nil }   -- (where in the clip: 26_cardrv's exact steering)
  for _, side in ipairs({'L', 'R'}) do
    local A, B = F0[side], F1[side]
    local padH0, padHk                                             -- (a paddle flick's hand points: frame 0 / now)
    local sh = lerpArr(A.sh, B.sh, t, scratch.a)
    local S = wc + V(sh[1], sh[2], sh[3])
    local shC = anim.steer[(anim.bindFrame or floor(anim.frames / 2)) + 1][side].sh
    local S0 = wc + V(shC[1], shC[2], shC[3])                          -- (the shoulder with the wheel straight: his steering motion from there)
    local po = lerpArr(A.pole, B.pole, t, scratch.b)
    local pole = V(po[1], po[2], po[3])
    local g1 = A.grip[1] + (B.grip[1] - A.grip[1]) * t
    local g2 = A.grip[2] + (B.grip[2] - A.grip[2]) * t
    local radial = l * g1 + u * g2
    local rl = radial:length()
    radial = rl > 1e-6 and radial * (1 / rl) or u
    -- (the fist's middle exactly on the rim circle - the radius set - and in the rim's plane: the hand fixed to the
    -- guide, wherever the clip's own grip sat)
    -- (this wheel's own grip radius where the hand is round it - 32_wheelmeasure: a flat-bottomed or oval rim
    -- held where it really is)
    local Rhere = (onRim and wf.rows and wheelRadiusAt) and wheelRadiusAt(wf, radial) or wf.R
    local radDelta = onRim and (Rhere - rl) or 0
    local hw = lerpArr(A.hand, B.hand, t, scratch.h)
    local rot
    if A.rot and B.rot then rot = lerpArr(A.rot, B.rot, t, {}) end
    -- a paddle flick (anim.paddle - AC's shift_up / shift_dw): how far the clip's hand has moved from its rest,
    -- in the wheel's frame, turned with the hand round the wheel (the paddles ride it) and added on
    if paddle and anim.paddle and paddle.side == side and not yoke then   -- (a yoke: two fingers pull the paddle - 08_frame)
      local PC = anim.paddle[paddle.key]
      local fr = PC and PC.frames
      if fr and fr[1] then
        local nf = #fr
        local k0 = floor(paddle.frame); local k1 = min(k0 + 1, nf - 1); local kt = paddle.frame - k0
        local Pa, Pb, P0 = fr[k0 + 1], fr[k1 + 1], fr[1]
        local th = atan2(g2, g1) - atan2(P0.grip[2], P0.grip[1])
        local ct, st = cos(th), sin(th)
        local ha, hb, h0 = Pa.hand, Pb.hand, P0.hand
        do                                                        -- (the exact steering: only its fingers - 26_cardrv)
          local hk = {}
          for i = 1, NJ * 3 do hk[i] = ha[i] + (hb[i] - ha[i]) * kt end
          padH0, padHk = h0, hk
        end
        for j = 0, NJ - 1 do
          local i = j * 3
          local dx = ha[i + 1] + (hb[i + 1] - ha[i + 1]) * kt - h0[i + 1]
          local dy = ha[i + 2] + (hb[i + 2] - ha[i + 2]) * kt - h0[i + 2]
          local dz = ha[i + 3] + (hb[i + 3] - ha[i + 3]) * kt - h0[i + 3]
          hw[i + 1] = hw[i + 1] + dx * ct - dy * st
          hw[i + 2] = hw[i + 2] + dx * st + dy * ct
          hw[i + 3] = hw[i + 3] + dz
        end
        if rot and Pa.rot and Pb.rot and P0.rot then
          for k = 1, #rot do rot[k] = rot[k] + Pa.rot[k] + (Pb.rot[k] - Pa.rot[k]) * kt - P0.rot[k] end
        end
        -- (this car's paddles closer / further than the clip's: the flicking hand moved along the column, eased in and
        -- out with the flick)
        local pf = tonumber(c.paddleFwd) or 0
        if pf ~= 0 then
          local pu = clampN(paddle.frame / max(nf - 1, 1), 0, 1)
          local pw = smooth(pu / 0.2) * smooth((1 - pu) / 0.2)
          for j = 0, NJ - 1 do hw[j * 3 + 3] = hw[j * 3 + 3] + pf * pw end
        end
      end
    end
    local pts = {}
    local shiftOff = wc + radial * radDelta
    local lv = levelRot(anim)[side]
    -- (locked to the rim: turned round it with the wheel, lifted at a re-grip - gripLock)
    local liftN = 0
    local exGrip, exLift = 0, 0
    if handYoke then
      -- (a yoke: the hands on its grips turned round the column with the wheel, the whole way - no re-grips)
      local GL = gripLock(anim)
      local gs = GL and GL[side]
      local turn = ((gs and gs.k) or 1) * rad(s)
      lv = lv + turn
      exGrip = turn
      -- (the elbow on a yoke: out to his side and down, behind the hand - turned round the column with the hand by
      -- YOKE_ELBOW_TURN of its turn, and never above the hand: the hand going up over the top, its elbow comes out
      -- level at most; the one going down, its elbow down under it)
      local sgn = (side == 'L') and 1 or -1
      local pb = V(sgn * YOKE_ELBOW[1], YOKE_ELBOW[2], YOKE_ELBOW[3])
      local ax = l:cross(u)
      if rotAround and ax:length() > 1e-6 then pb = rotAround(pb, ax * (1 / ax:length()), turn * YOKE_ELBOW_TURN) end
      -- (past the arms crossing - the hand gone over the top and on - the elbow's let come up: the arm crosses over)
      local over = clampN((math.deg(abs(turn)) - 80) / 40, 0, 1)
      if pb.z > -YOKE_ELBOW_DOWN * (1 - over) then pb = V(pb.x, pb.y, -YOKE_ELBOW_DOWN * (1 - over)) end
      if pb.x * sgn < 0 then pb = V(0, pb.y, pb.z) end                -- (the lower hand's elbow under it, not in across him)
      pole = pb
    else
      if c.gripLock ~= false then
        local GL = gripLock(anim)
        local gs = GL and GL[side]
        if gs then
          lv = lv + gs.d[i0] + (gs.d[i1] - gs.d[i0]) * t
          liftN = gs.lift[i0] + (gs.lift[i1] - gs.lift[i0]) * t
        end
      end
      -- (the exact steering's grip lock - always on there, whatever the setting: 26_cardrv turns its hand by it)
      do
        local GL = gripLock(anim)
        local gs = GL and GL[side]
        if gs then
          exGrip = gs.d[i0] + (gs.d[i1] - gs.d[i0]) * t
          exLift = gs.lift[i0] + (gs.lift[i1] - gs.lift[i0]) * t
        end
      end
      -- (the formula clip turned past its end - the wheel turns further than it does: the hands on round with it)
      if anim.formula and not anim.periodic then
        local over = s - clampN(s, -anim.lock, anim.lock)
        local GL = gripLock(anim)
        local gs = GL and GL[side]
        if over ~= 0 and gs then
          local turn = gs.k * rad(over)
          lv = lv + turn
          exGrip = exGrip + turn
        end
      end
    end
    -- (hands up / down: both hands moved round the rim toward twelve o'clock (+) or six (-), mirror images of each other)
    local hu = rad(tonumber(c.handsUp) or 0) * ((side == 'L') and 1 or -1)
    lv = lv + hu
    exGrip = exGrip + hu
    local lc, ls = cos(lv), sin(lv)
    local axial = 0
    if onRim then
      for _, j in ipairs(FIST) do axial = axial + hw[(j - 1) * 3 + 3] end
      axial = axial / #FIST
    end
    for j = 0, NJ - 1 do
      local a, b, cc = hw[j * 3 + 1], hw[j * 3 + 2], hw[j * 3 + 3] - axial + liftN
      local p = shiftOff + l * a + u * b + n * cc
      if lv ~= 0 then
        local d = p - wc
        local x, y = d:dot(l), d:dot(u)
        p = p + l * (x * lc - y * ls - x) + u * (x * ls + y * lc - y)
      end
      pts[j + 1] = p
    end

    -- blend the shifting arm toward the shift animation
    if shift and anim.shift and side == shiftSide and shift.w > 0 then
      local nf = #anim.shift
      local k0 = floor(shift.frame); local k1 = min(k0 + 1, nf - 1); local kt = shift.frame - k0
      local SA, SB = anim.shift[k0 + 1][side], anim.shift[k1 + 1][side]
      local w = shift.w
      local ssh = lerpArr(SA.sh, SB.sh, kt, scratch.a)
      S = S + (wc + V(ssh[1], ssh[2], ssh[3]) - S) * w
      local sp = lerpArr(SA.pole, SB.pole, kt, scratch.b)
      pole = pole + (V(sp[1], sp[2], sp[3]) - pole) * w
      local hs = lerpArr(SA.hand, SB.hand, kt, scratch.hs)
      -- move the AC hand onto this car's shift knob: ramps in while the hand reaches
      -- for the lever, then the fist follows the live knob (through the gate)
      local knobOff = V(0, 0, 0)
      if knob and c.autoShifter then
        local kd = mirror and V(2 * wc.x - knob.x, knob.y, knob.z) or knob
        local fx, fy, fz = 0, 0, 0
        for _, j in ipairs(FIST) do
          fx = fx + hs[(j - 1) * 3 + 1]; fy = fy + hs[(j - 1) * 3 + 2]; fz = fz + hs[(j - 1) * 3 + 3]
        end
        local fist = wc + V(fx, fy, fz) * (1 / #FIST)
        -- (the handbrake: the palm on the handle)
        if shift.hb then
          local okP, pg = pcall(palmGrip, function(j) return V(hs[(j - 1) * 3 + 1], hs[(j - 1) * 3 + 2], hs[(j - 1) * 3 + 3]) end)
          if okP and pg then fist = wc + pg end
        end
        local ramp = shift.hb and 1 or smooth(shift.frame / max(c.shiftGrabFrame or 45, 1))
        knobOff = (kd - fist) * ramp
      end
      if rot and SA.rot and SB.rot then
        local rs = lerpArr(SA.rot, SB.rot, kt, scratch.rs)
        for k = 1, #rot do rot[k] = rot[k] + (rs[k] - rot[k]) * w end
      end
      local sOff = shift.hb and V(0, 0, 0) or shifterOff
      for j = 0, NJ - 1 do
        local q = wc + sOff + knobOff + V(hs[j * 3 + 1], hs[j * 3 + 2], hs[j * 3 + 3])
        pts[j + 1] = pts[j + 1] + (q - pts[j + 1]) * w
      end
    end

    -- mirror for right-hand drive: reflect across the wheel's vertical plane, swap hands
    local outIdx = (side == 'L') and 1 or 2
    if mirror then
      local cx2 = 2 * wc.x
      S = V(cx2 - S.x, S.y, S.z)
      S0 = V(cx2 - S0.x, S0.y, S0.z)
      pole = V(-pole.x, pole.y, pole.z)
      for j = 1, NJ do local p = pts[j]; pts[j] = V(cx2 - p.x, p.y, p.z) end
      if rot then for k = 3, #rot, 3 do rot[k] = -rot[k] end end   -- D*C*D with D = diag(1,1,-1)
      outIdx = 3 - outIdx
    end
    local reach = reachBy[outIdx]
    -- handbrake: turn the hand around the grip point (upright levers are held from the side)
    if shift and shift.hb and side == shiftSide and shift.w > 0 and knob then
      local w, ms = shift.w, mirror and -1 or 1
      -- (the lever posed pulled - hbPullSet: the wrist eased from the rest pose's to the pulled one's as it's pulled)
      local hr, hp_, hy = c.hbWristRoll or 0, c.hbWristPitch or 0, c.hbWristYaw or 0
      if c.hbPullSet then
        local t = state.hbT or 0
        hr = hr + ((c.hbPullWristRoll or hr) - hr) * t
        hp_ = hp_ + ((c.hbPullWristPitch or hp_) - hp_) * t
        hy = hy + ((c.hbPullWristYaw or hy) - hy) * t
      end
      local roll = hr + ((shift.hbType == 'drift') and (c.hbDriftRoll or 0) or 0)
      local rl, pt, yw = rad(roll) * w * ms, rad(hp_) * w, rad(hy) * w * ms
      if rl ~= 0 or pt ~= 0 or yw ~= 0 then
        local function nz(v) return v * (1 / max(v:length(), 1e-9)) end
        local a = nz(knob - (S + bodyOff))                       -- roughly along the forearm
        local pa = a:cross(V(0, 0, 1)); if pa:length() < 1e-4 then pa = V(1, 0, 0) end; pa = nz(pa)
        local ya = nz(pa:cross(a))
        for j = 1, NJ do
          local d = pts[j] - knob
          d = rotAround(d, ya, yw); d = rotAround(d, pa, pt); d = rotAround(d, a, rl)
          pts[j] = knob + d
        end
      end
    end
    -- cabin control: this hand leaves the wheel and works the control the way it's used:
    --   point (buttons/switches, + stalk up/down), fist push (horn), grab + pull (door handles,
    --   push-pull knobs, hood release), grab + down/up (sun visors), pinch + twist (ignition key)
    if reach and reach.out == outIdx and reach.w > 0 and anim.shift and reach.target then
      local function nz(v) return v * (1 / max(v:length(), 1e-9)) end
      local g = reach.gesture or 'point'
      local point = (g == 'point' or g == 'stalkUp' or g == 'stalkDown')
      local press = reach.press or 0
      local gf = min(c.shiftGrabFrame or 45, #anim.shift - 1)
      local fr = anim.shift[gf + 1][side]
      local hp = {}
      for j = 0, NJ - 1 do
        local p = wc + V(fr.hand[j * 3 + 1], fr.hand[j * 3 + 2], fr.hand[j * 3 + 3])
        if mirror then p = V(2 * wc.x - p.x, p.y, p.z) end
        hp[j + 1] = p
      end
      -- which side of the hand is the palm: the fist's fingers curl toward it
      local palmSgn
      do
        local px0 = nz(hp[10] - hp[1])
        local pn0 = nz(px0:cross(hp[6] - hp[18]))
        palmSgn = ((hp[17] - hp[14]):dot(pn0) < 0) and -1 or 1
      end
      local open = reach.open
      if open then
        -- open hand (hands up, "what the hell"): the steering grip's open fingers
        for j = 1, NJ do hp[j] = pts[j] end
      end
      if point then
        -- straighten the index finger (joints 6-9) along the palm
        local dIdx = nz(hp[10] - hp[1])
        local segL = { (hp[7] - hp[6]):length(), (hp[8] - hp[7]):length(), ((hp[9] - hp[8]):length()) }
        for j = 7, 9 do hp[j] = hp[j - 1] + dIdx * segL[j - 6] end
      end
      local flip = (g == 'flip')
      if flip then
        -- the finger: a tight fist with the middle finger (joints 10-13) straight up out of it
        local px = nz(hp[10] - hp[1])
        local pn = nz(px:cross(hp[6] - hp[18]))
        if (hp[17] - hp[14]):dot(pn) < 0 then pn = pn * -1 end            -- fingers curl to the palm side
        local function seg(j0) return { (hp[j0 + 1] - hp[j0]):length(), (hp[j0 + 2] - hp[j0 + 1]):length(), ((hp[j0 + 3] - hp[j0 + 2]):length()) } end
        -- middle finger straight up; its end pieces lean back a touch (the mesh itself is cut
        -- from a curled finger, so a dead-straight chain still looks hooked forward)
        local sm = seg(10)
        local BACK = { rad(-4), rad(-10), (rad(-18)) }
        for k = 1, 3 do hp[10 + k] = hp[9 + k] + (px * cos(BACK[k]) + pn * sin(BACK[k])) * sm[k] end
        -- ring and pinkie stay curled as in the AC fist; the index (half open in that fist)
        -- takes the ring finger's curl, so it's tucked in as tight (its pieces then also take
        -- the ring finger's bone roll below, which keeps the meshes the right way round)
        local si, sr = seg(6), seg(14)
        for k = 1, 3 do
          local d = hp[14 + k] - hp[13 + k]
          hp[6 + k] = hp[5 + k] + d * (si[k] / max(sr[k], 1e-6))
        end
      end
      local function fistC(H) local f = V(0, 0, 0); for _, j in ipairs(FIST) do f = f + H[j] end; return f * (1 / #FIST) end
      -- aim the hand at the control from the shoulder side
      local Sb = S + bodyOff
      local tgt = reach.target + V(c.reachSide or 0, -(c.reachFwd or 0), c.reachUp or 0)
      local want = nz(tgt - Sb)
      local orient = reach.orient
      if flip and not orient then orient = { X = V(0, -0.10, 1), P = V(0, 1, 0) } end
      if orient then
        -- turn the whole hand: fingers along orient.X, palm facing orient.P (the flip-off:
        -- finger up, knuckles to the car ahead, palm toward the driver)
        local px = nz(hp[10] - hp[1])
        local pn = nz(px:cross(hp[6] - hp[18])) * palmSgn
        local pz = px:cross(pn)
        local X = nz(orient.X)
        local Pn = nz(orient.P - X * orient.P:dot(X))
        local Z = X:cross(Pn)
        for j = 2, NJ do
          local d = hp[j] - hp[1]
          hp[j] = hp[1] + X * d:dot(px) + Pn * d:dot(pn) + Z * d:dot(pz)
        end
      else
      local cur = point and nz(hp[9] - hp[1]) or nz(hp[10] - hp[1])
      local ax = cur:cross(want)
      local ang = atan2(ax:length(), cur:dot(want))
      if ax:length() > 1e-6 then
        ax = nz(ax)
        for j = 1, NJ do hp[j] = hp[1] + rotAround(hp[j] - hp[1], ax, ang) end
      end
      end
      if (c.reachRoll or 0) ~= 0 and not orient then
        local r = rad(c.reachRoll) * (mirror and -1 or 1)
        for j = 1, NJ do hp[j] = hp[1] + rotAround(hp[j] - hp[1], want, r) end
      end
      -- (this control's own wrist turn - pose mode, 38_controls: round the arm's line, up / down, in / out)
      local rw = reach.wrist
      if rw then
        local pa = want:cross(V(0, 0, 1)); if pa:length() < 1e-4 then pa = V(1, 0, 0) end; pa = nz(pa)
        local ya = nz(pa:cross(want))
        local yw, pt, rl = rad(rw.yaw or 0), rad(rw.pitch or 0), rad(rw.roll or 0)
        for j = 2, NJ do
          local d = hp[j] - hp[1]
          if yw ~= 0 then d = rotAround(d, ya, yw) end
          if pt ~= 0 then d = rotAround(d, pa, pt) end
          if rl ~= 0 then d = rotAround(d, want, rl) end
          hp[j] = hp[1] + d
        end
      end
      local anchor, goal
      if point then
        anchor = hp[9]
        local gap = c.reachGap or 0.012
        if g == 'point' then gap = gap - press * (c.pressDepth or 0.025) end
        goal = tgt - want * gap
        if g == 'stalkUp' then goal = goal + V(0, 0, press * (c.stalkDist or 0.03)) end
        if g == 'stalkDown' then goal = goal - V(0, 0, press * (c.stalkDist or 0.03)) end
      elseif open then
        anchor = (hp[1] + hp[6] + hp[10] + hp[14]) * 0.25                 -- middle of the open hand
        goal = tgt
      elseif g == 'key' then
        anchor = (hp[5] + hp[8]) * 0.5                                 -- thumb tip + index: the pinch
        local turn = rad(c.keyTurn or 40) * press * (mirror and -1 or 1)
        if turn ~= 0 then for j = 1, NJ do hp[j] = anchor + rotAround(hp[j] - anchor, want, turn) end end
        goal = tgt
      else
        anchor = fistC(hp)
        -- (the handbrake, with the other hand: the palm on the handle as the shift hand has it)
        if reach.ctx == 'hb' then
          local okP, pg = pcall(palmGrip, function(j) return hp[j] end)
          if okP and pg then anchor = pg end
        end
        goal = tgt
        if g == 'palm' then goal = tgt - want * ((c.reachGap or 0.012) + 0.02 - press * (c.pressDepth or 0.025)) end
        if g == 'pull' then goal = tgt - want * (press * (c.pullDist or 0.045)) end
        if g == 'visorDown' then goal = tgt - V(0, 0, press * (c.visorDist or 0.07)) end
        if g == 'visorUp' then goal = tgt + V(0, 0, press * (c.visorDist or 0.07)) end
      end
      local shiftBy = goal - anchor
      -- (which of the hand's points are its contact with the control, and where they're put: for his skinned hand -
      -- 26_cardrv puts the same points of HIS hand there, his hand not the animation's shape / size)
      state.reachAnchor = { out = outIdx, idx = point and { 9 } or (open and { 1, 6, 10, 14 }) or ((g == 'key') and { 5, 8 }) or ((reach.ctx == 'hb') and PALM_PTS) or FIST, goal = goal }
      local w = reach.w
      for j = 1, NJ do pts[j] = pts[j] + (hp[j] + shiftBy - pts[j]) * w end
      -- per-piece twist: blend toward the grab pose (index finger straight when pointing)
      if rot and fr.rot and not open then
        local order = anim.chunkOrder or {}
        for i, name in ipairs(order) do
          local b = (i - 1) * 6
          for k = 1, 6 do
            local tv = fr.rot[b + k]
            if tv then
              if mirror and (k == 3 or k == 6) then tv = -tv end
              if point and (name == 'f1_1' or name == 'f1_2' or name == 'f1_3') then tv = (k == 1 or k == 5) and 1 or 0 end
              if flip and (name == 'f2_1' or name == 'f2_2' or name == 'f2_3') then tv = rot[b + k] end   -- keeps the open-hand roll (steering grip)
              if flip and (name == 'f1_1' or name == 'f1_2' or name == 'f1_3') then
                local ri = nil                                        -- the ring finger's piece
                for i2, n2 in ipairs(order) do if n2 == 'f3_' .. name:sub(4) then ri = i2 end end
                local tr = ri and fr.rot[(ri - 1) * 6 + k]
                if tr then tv = tr; if mirror and (k == 3 or k == 6) then tv = -tv end end
              end
              rot[b + k] = rot[b + k] + (tv - rot[b + k]) * w
            end
          end
        end
      end
    end
    if reach and reach.out == outIdx and (reach.close or 0) > 0 then
      local sgnOut = (outIdx == 1) and 1 or -1
      local want = V(sgnOut * 0.8, 0.25, -0.6)
      local cc = reach.close
      pole = pole * (1 - cc) + want * cc
    end
    -- crash: the hand is off the wheel, where the crash simulation put the wrist
    local crashFore
    if crash and crash.w > 0 and crash.wrist and crash.wrist[outIdx] then
      -- forearm direction the hand had on the wheel (to turn the hand with the forearm below)
      local Xw = torsoXform(anim, wc, bodyOff, c)
      local Sw = Xw.P(S + bodyOff)
      local lensW = anim.armLength[side]
      local Ew = solveIK(Sw, pts[1], lensW[1], lensW[2], Xw.R(pole), V(0, 0, -1))
      crashFore = pts[1] - Ew
      local d = (crash.wrist[outIdx] - pts[1]) * crash.w
      for j = 1, NJ do pts[j] = pts[j] + d end
      local want = (crash.pole and crash.pole[outIdx]) or V((outIdx == 1) and 0.7 or -0.7, 0.45, -0.55)   -- elbows (torso frame: turned below)
      pole = pole + (want - pole) * crash.w
    end
    -- (no setting moves the hands off the rim: only the wheel - where it is, its radius, closer / further)
    -- shoulder rides on the torso; the hand stays where the animation put it (on the wheel)
    local X = torsoXform(anim, wc, bodyOff, c)
    local shPre = S + bodyOff
    S = X.P(shPre)
    S0 = X.P(S0 + bodyOff)
    pole = X.R(pole)

    local lens = anim.armLength[side]
    local sideSign = (outIdx == 1) and 1 or -1
    local S2, E, W, ok, over = solveArm(V, S, pts[1], lens[1], lens[2], pole, sideSign, PLANT)
    local d = W - pts[1]
    if d:length() > 1e-5 then for j = 1, NJ do pts[j] = pts[j] + d end end
    if crashFore and crashFore:length() > 1e-4 then
      -- the hand turns with the forearm (instead of keeping its steering-wheel angle)
      local nf = W - E
      if nf:length() > 1e-4 then
        local a0, a1 = crashFore * (1 / crashFore:length()), nf * (1 / nf:length())
        local ax = a0:cross(a1)
        local ang = atan2(ax:length(), a0:dot(a1)) * crash.w
        if ax:length() > 1e-6 and math.abs(ang) > 1e-4 then
          ax = ax * (1 / ax:length())
          for j = 2, NJ do pts[j] = W + rotAround(pts[j] - W, ax, ang) end
        end
      end
    end
    -- (the grip opened / closed as set - after the hand's placed, round its own joints)
    do
      local holdKey, holdW = nil, 0
      if shift and shift.w > 0 and side == shiftSide and anim.shift then holdKey, holdW = shift.hb and 'gripHb' or 'gripShift', shift.w end
      local rw = (reach and reach.out == outIdx) and (reach.w or 0) or 0
      if crash and crash.w then rw = max(rw, crash.w) end
      local g = gripAmount(c, outIdx, holdW, holdKey, rw)
      -- (holding the wheel near straight ahead: a firmer grip, GRIP_CENTRE - eased out as the wheel turns, by
      -- GRIP_CENTRE_OUT the AC animation's own hand again; and out while the hand lifts to re-grip, shifts or reaches)
      if onRim and GRIP_CENTRE_ON then
        local as = abs(s)
        local k = (as <= GRIP_CENTRE_IN and 1) or (as >= GRIP_CENTRE_OUT and 0) or smooth(1 - (as - GRIP_CENTRE_IN) / (GRIP_CENTRE_OUT - GRIP_CENTRE_IN))
        k = k * (1 - clampN(abs(liftN) / 0.01, 0, 1)) * (1 - max(holdW, rw))
        if k > 0 then g = g + (GRIP_CENTRE - g) * k end
      end
      -- (this wheel's rim thicker than the clip's, ~2.2 cm: the fingers closed less far round it, thinner: further)
      if onRim and GRIP_CENTRE_ON and wf.tube and wf.tube > 0.005 and g > 0 then g = g * clampN(0.022 / wf.tube, 0.6, 1.15) end
      if g ~= 0 then curlHand(pts, g) end
    end
    -- (how much of this arm is plain steering - the exact steering's share: not while it shifts, reaches or a crash has it)
    local exW = 1
    if shift and shift.w and side == shiftSide and anim.shift then exW = min(exW, 1 - shift.w) end
    if reach and reach.out == outIdx then exW = min(exW, 1 - (reach.w or 0)) end
    if crash and crash.w then exW = min(exW, 1 - crash.w) end
    out.arms[outIdx] = { shoulder = S2, sh0 = S, shAC0 = S0, shPre = shPre, elbow = E, wrist = pts[1], hand = pts, pole = pole, rot = rot, order = anim.chunkOrder, reachable = ok, over = over, len = lens[1] + lens[2],
                         exactW = max(0, exW), srcSide = side, exGrip = exGrip, exLift = exLift, padH0 = padH0, padHk = padHk }
  end
  return out
end

-- Rigid frames for each mesh piece. MUST match chunk_frames() in tools/ac_bake.py.
-- hand: 1 wrist, 2-5 thumb, 6-9 index, 10-13 middle, 14-17 ring, 18-21 pinkie.
function perpTo(ref, x, fb)
  local y = ref - x * ref:dot(x)
  if y:length() < 1e-6 then y = fb - x * fb:dot(x) end
  return y * (1 / max(y:length(), 1e-9))
end
function unit(v) return v * (1 / max(v:length(), 1e-9)) end
function chunkFrames(arm)
  local H, S, E, pole = arm.hand, arm.shoulder, arm.elbow, arm.pole
  local Wr = H[1]
  local px = unit(H[10] - H[1]); local py = perpTo(H[6] - H[18], px, pole); local pz = px:cross(py)
  local F = {}
  local function mk(name, o, x, yref, fb)
    x = unit(x); local y = perpTo(yref, x, fb)
    F[name] = { o = o, x = x, y = y, z = x:cross(y) }
  end
  mk('upper', S, E - S, pole, py)
  mk('fore', E, Wr - E, pole, py)
  mk('twist', E, Wr - E, py, pole)
  F.palm = { o = H[1], x = px, y = py, z = pz }
  for f = 0, 4 do
    for k = 1, 3 do
      local j = 2 + 4 * f + (k - 1)
      mk('f' .. f .. '_' .. k, H[j], H[j + 1] - H[j], pz, py)
    end
  end
  -- per-piece rotation corrections baked from AC's bone rotations (twist/roll)
  local rot, order = arm.rot, arm.order
  if rot and order then
    for i, name in ipairs(order) do
      local f = F[name]
      local b = (i - 1) * 6
      if f and rot[b + 6] then
        local nx = f.x * rot[b + 1] + f.y * rot[b + 2] + f.z * rot[b + 3]
        local ny = f.x * rot[b + 4] + f.y * rot[b + 5] + f.z * rot[b + 6]
        nx = unit(nx); ny = perpTo(ny, nx, f.y)
        f.x, f.y, f.z = nx, ny, nx:cross(ny)
      end
    end
  end
  F._joints = { E = E, W = H[1] }
  return F
end

-- joint blend band frame between two piece frames (matches ac_bake.py)
function blendFrame(F, a, b, t, jo)
  local A, Bf = F[a], F[b]
  if not (A and Bf) then return nil end
  local x = unit(A.x * (1 - t) + Bf.x * t)
  local y = perpTo(A.y * (1 - t) + Bf.y * t, x, A.y)
  return { o = F._joints[jo], x = x, y = y, z = x:cross(y) }
end

---------------------------------------------------------------- legs & torso
-- foot placed flat on a surface: ball point Pt, surface normal N (toward the driver),
-- toes pointing "up" the surface. roll (deg) rolls the foot about its toe direction.

function footOnSurface(V, L, Pt, N, gap, roll, rollSign, adj)
  local up = V(0, 0, 1)
  local d = up - N * up:dot(N)
  if d:length() < 1e-4 then d = V(0, -1, 0) - N * N.y end
  d = unit(d)
  local m = N * -1                                  -- sole normal points into the surface
  local lat = (m:cross(d)) * L.hand
  if roll and roll ~= 0 then
    local a = rad(roll) * (rollSign or 1)
    m = rotAround(m, d, a); lat = rotAround(lat, d, a)
  end
  local slide = V(0, 0, 0)
  if adj then
    -- slide the contact point along the pedal face, then pivot the foot around it
    local side = V(1, 0, 0) - N * N.x
    side = side:length() > 1e-4 and unit(side) or lat
    slide = d * (adj.slideUp or 0) + side * (adj.slideSide or 0)
    local yaw, pitch, rl = rad(adj.yaw or 0), rad(adj.pitch or 0), rad(adj.roll or 0)
    if yaw ~= 0 then d = rotAround(d, N, yaw); lat = rotAround(lat, N, yaw) end           -- toes in / out
    if pitch ~= 0 then local ax = unit(lat); d = rotAround(d, ax, pitch); m = rotAround(m, ax, pitch) end  -- toes up / down
    if rl ~= 0 then m = rotAround(m, d, rl); lat = rotAround(lat, d, rl) end                -- roll
  end
  Pt = Pt + slide
  local sf, lt, sm = v3(L.sf), v3(L.lat), v3(L.sm)
  local function R(v) return d * sf:dot(v) + lat * lt:dot(v) + m * sm:dot(v) end
  local ball = Pt + N * gap
  local ankleOff = R(v3(L.ball) - v3(L.ankle))
  local A = ball - ankleOff
  local fx = unit(R(v3(L.fx))); local fy = perpTo(R(v3(L.fy)), fx, lat)
  return { ankle = A, ball = ball, fx = fx, fy = fy, fz = fx:cross(fy), N = N, d = d }
end

function lerpFoot(a, b, t, liftN, lift)
  local fx = unit(a.fx + (b.fx - a.fx) * t)
  local fy = perpTo(a.fy + (b.fy - a.fy) * t, fx, a.fy)
  local A = a.ankle + (b.ankle - a.ankle) * t + liftN * lift
  local ball = a.ball + (b.ball - a.ball) * t + liftN * lift
  return { ankle = A, ball = ball, fx = fx, fy = fy, fz = fx:cross(fy), N = a.N, d = a.d }
end

-- full leg from hip + foot pose (two-bone IK, AC knee direction)
function solveLeg(V, H, foot, L, sideSign, kneeOut, kneeBend)
  local pole = v3(L.pole)
  if kneeBend and kneeBend ~= 0 then
    -- bend the knee by a set angle: keep the foot, slide this leg's hip along the hip-ankle line
    local a, b = L.lens[1], L.lens[2]
    local toH = H - foot.ankle
    local d = clampN(toH:length(), abs(a - b) + 1e-3, a + b - 1e-3)
    local inner = math.acos(clampN((a * a + b * b - d * d) / (2 * a * b), -1, 1))
    local inner2 = clampN(inner - rad(kneeBend), 0.35, pi - 0.02)
    local d2 = sqrt(a * a + b * b - 2 * a * b * cos(inner2))
    H = foot.ankle + unit(toH) * d2
  end
  if kneeOut and kneeOut ~= 0 then
    -- swing the knee around the hip-ankle line; + = away from the car's centre line
    local k = unit(foot.ankle - H)
    local s = ((k:cross(pole)):dot(V(sideSign, 0, 0)) >= 0) and 1 or -1
    pole = rotAround(pole, k, rad(kneeOut) * s)
  end
  -- (his hips stay where they're put: a leg too short for its pedal straightens and its foot comes back off it - the
  -- hips aren't dragged forward to it, which stopped them going back)
  local S2, K, Wa, ok, over = solveArm(V, H, foot.ankle, L.lens[1], L.lens[2], pole, sideSign, LEG_PLANT)
  local delta = Wa - foot.ankle
  return { hip = S2, knee = K, ankle = Wa, ball = foot.ball + delta, fx = foot.fx, fy = foot.fy, fz = foot.fz,
           pole = pole, reachable = ok, over = over, len = L.lens[1] + L.lens[2] }
end

function legFrames(leg, bodyF)
  local F = {}
  local left = vec3(1, 0, 0)
  local function mk(name, o, x, yref, fb)
    x = unit(x); local y = perpTo(yref, x, fb)
    F[name] = { o = o, x = x, y = y, z = x:cross(y) }
  end
  mk('thigh', leg.hip, leg.knee - leg.hip, leg.pole, left)
  mk('shin', leg.knee, leg.ankle - leg.knee, leg.pole, left)
  F.foot = { o = leg.ankle, x = leg.fx, y = leg.fy, z = leg.fz }
  F.toe = F.foot
  F.body = bodyF
  F._joints = { K = leg.knee, A = leg.ankle, H = leg.hip }
  return F
end

M._math = { chunkFrames = chunkFrames, blendFrame = blendFrame, footOnSurface = footOnSurface, solveLeg = solveLeg, legFrames = legFrames, solveIK = solveIK, updateHands = updateHands, resetHands = resetHands,
            buildPoseProcedural = buildPoseProcedural, buildPoseAC = buildPoseAC,
            steerFrame = steerFrame, shiftSample = shiftSample }
