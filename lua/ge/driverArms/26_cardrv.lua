-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part: THE DRIVER IN THE CAR IS THE WALKING CHARACTER (Mixamo), with a full-face helmet.
-- Everything that works out where the driver's hands, feet and body go stays as it was (the steering, the
-- pedals, shifting, the handbrake, reaching for controls, gestures, crashes, AI drivers): those solve a pose
-- (02_math buildPoseAC - shoulders, elbows, the 21 points of each hand, hips, knees, ankles, the balls of the
-- feet, the head's turn). That pose is put on to the walking character's bones here - its own lengths: each
-- arm and leg solved again from his own shoulders / hips to where the hand / foot is to be - and his pieces
-- (vehicles/common/driverArms/walker_drv: the walking character's pieces under their own names, his head
-- replaced by the helmet) placed from them. The old driver's pieces aren't put in the cars any more.
-- His colours: the walker's three paints (Vehicle Config > Paint on foot - 12_walker), set on his materials.
local M = M
local abs, min, max, sqrt, cos, sin, acos = math.abs, math.min, math.max, math.sqrt, math.cos, math.sin, math.acos
local atan2 = math.atan2 or math.atan

CAR_MIXAMO = true                        -- false: the old driver's pieces (not shipped any more - none shown)
CD_DIR = 'vehicles/common/driverArms/walker_drv/'
CD_PELVIS_UP = 0.5                       -- the pelvis tilted back this share of the way the spine is (the seat)
CD_SCALE = 0.9                           -- his size in the car (his pieces in walker_drv are made this much smaller too)
CD_PELVIS_BACK = 10                      -- the pelvis rolled back more (deg): slumped in the seat
CD_HUNCH = 24                            -- the upper back rounded forward (deg, shared by the two upper spine bones)
CD_NECK_FWD = -12                        -- the neck against the rounded upper back (deg; - = back up: the head over the shoulders, as standing)
CD_HEAD_DOWN = 8                         -- the head / helmet pitched down (deg)
CD_TOE_UP = 25                           -- the feet pitched up more than the pedal has them (deg; about the ball)
CD_ELBOW = { side = 0.45, back = 0.25, down = 1 }   -- where the elbows hang (out to the side, back, down)
CD_CLAV_FOLLOW = 0.25                    -- the collarbone turned this share of the way the arm is (0..1)
CD_ROLL_SHARE = 0.5                      -- (no forearm twist bone in the model: the forearm bone takes this share of the hand's roll)
CD_TWIST_ELBOW, CD_TWIST_WRIST = 0.15, 0.9   -- with the twist bones: this share of the hand's roll at the elbow / wrist end of the forearm
CD_FOREARM_TWIST_MAX = 150               -- the forearm's turn at the wrist at most (deg - pronation / supination)
CD_TWIST_WRAP = 200                      -- the hand's turn kept going round past half a turn up to this (deg), then the short way
CD_WRIST_TWIST_MAX = 40
CD_YOKE_TWIST_WRIST, CD_YOKE_TWIST_ELBOW = 0.85, 0.3
CD_YOKE_TWIST_MAX = 160                  -- (deg: a forearm turns about this far at most, wrist end)
CD_YOKE_SH_UP, CD_YOKE_SH_DOWN, CD_YOKE_SH_FWD = 0.035, 0.015, 0.06   -- (m: a yoke's shoulder blade - up / down with the hand, forward reaching across)
CD_YOKE_SWIVEL = { range = 90, step = 10, rate = 8, keep = 0.02, hold = 0.05, crossUp = 0.12 }   -- (the elbow swung for a natural wrist)   -- (a yoke: this share of the hand's turn at the wrist / elbow end of the forearm)
CD_YOKE_ELBOW_BELOW = 0.04                -- (m: a yoke's elbow at least this far under its hand)
CD_SWIVEL = { range = 70, step = 10, rate = 6, flexOk = 45, devOk = 12, keep = 0.12 }   -- the elbow swung to keep the wrist straight
cdArmMem = cdArmMem or {}                -- per driver / side: the last elbow swing and forearm turn (no jumps)
CD_AC_SHOULDER = 1                       -- the AC animation's shoulder motion: this much of it
CD_LOG = false

---------------------------------------------------------------- quaternions (w, x, y, z tables)
local function qmul(a, b)
  return { a[1] * b[1] - a[2] * b[2] - a[3] * b[3] - a[4] * b[4], a[1] * b[2] + a[2] * b[1] + a[3] * b[4] - a[4] * b[3],
           a[1] * b[3] - a[2] * b[4] + a[3] * b[1] + a[4] * b[2], a[1] * b[4] + a[2] * b[3] - a[3] * b[2] + a[4] * b[1] }
end
local function qrot(q, v)
  local w, x, y, z = q[1], q[2], q[3], q[4]
  local vx, vy, vz = v.x, v.y, v.z
  local tx, ty, tz = 2 * (y * vz - z * vy), 2 * (z * vx - x * vz), 2 * (x * vy - y * vx)
  return vec3(vx + w * tx + (y * tz - z * ty), vy + w * ty + (z * tx - x * tz), vz + w * tz + (x * ty - y * tx))
end
local function qnorm(q)
  local l = sqrt(q[1] * q[1] + q[2] * q[2] + q[3] * q[3] + q[4] * q[4])
  if l < 1e-12 then return { 1, 0, 0, 0 } end
  return { q[1] / l, q[2] / l, q[3] / l, q[4] / l }
end
-- the rotation taking the basis columns (identity) to x, y, z (orthonormal)
local function qBasis(x, y, z)
  local m00, m01, m02 = x.x, y.x, z.x
  local m10, m11, m12 = x.y, y.y, z.y
  local m20, m21, m22 = x.z, y.z, z.z
  local tr = m00 + m11 + m22
  local w, qx, qy, qz
  if tr > 0 then
    local s = sqrt(tr + 1) * 2
    w, qx, qy, qz = 0.25 * s, (m21 - m12) / s, (m02 - m20) / s, (m10 - m01) / s
  elseif m00 > m11 and m00 > m22 then
    local s = sqrt(1 + m00 - m11 - m22) * 2
    w, qx, qy, qz = (m21 - m12) / s, 0.25 * s, (m01 + m10) / s, (m02 + m20) / s
  elseif m11 > m22 then
    local s = sqrt(1 + m11 - m00 - m22) * 2
    w, qx, qy, qz = (m02 - m20) / s, (m01 + m10) / s, 0.25 * s, (m12 + m21) / s
  else
    local s = sqrt(1 + m22 - m00 - m11) * 2
    w, qx, qy, qz = (m10 - m01) / s, (m02 + m20) / s, (m12 + m21) / s, 0.25 * s
  end
  return qnorm({ w, qx, qy, qz })
end
local function un(v) local l = v:length(); return l > 1e-9 and v * (1 / l) or nil end
local function perp(v, a) return un(v - a * v:dot(a)) end
-- a frame from a main direction and a second one (made square to it)
local function frameOf(a, b)
  a = un(a); if not a then return nil end
  local c = perp(b, a)
  if not c then
    c = perp(vec3(0, 0, 1), a) or perp(vec3(0, 1, 0), a)
  end
  return a, c, a:cross(c)
end
-- the rotation taking direction a0 (with b0 beside it) on to a1 (with b1 beside it)
local function qAlign(a0, b0, a1, b1)
  local x0, y0, z0 = frameOf(a0, b0)
  local x1, y1, z1 = frameOf(a1, b1)
  if not (x0 and x1) then return { 1, 0, 0, 0 } end
  local R0 = qBasis(x0, y0, z0)
  local R1 = qBasis(x1, y1, z1)
  return qnorm(qmul(R1, { R0[1], -R0[2], -R0[3], -R0[4] }))
end
-- the shortest turn taking direction a to b
local function qBetween(a, b)
  a, b = un(a), un(b)
  if not (a and b) then return { 1, 0, 0, 0 } end
  local c = a:cross(b)
  local w = 1 + a:dot(b)
  if w < 1e-6 then
    local ax = perp(vec3(0, 0, 1), a) or perp(vec3(1, 0, 0), a)
    return { 0, ax.x, ax.y, ax.z }
  end
  return qnorm({ w, c.x, c.y, c.z })
end
local function qAxis(ax, deg)
  local h = math.rad(deg) * 0.5
  local s_ = sin(h)
  return { cos(h), ax.x * s_, ax.y * s_, ax.z * s_ }
end
local function turn(q, ax, deg) return qnorm(qmul(qAxis(ax, deg), q)) end
local function qSlerp(a, b, t)
  local d = a[1] * b[1] + a[2] * b[2] + a[3] * b[3] + a[4] * b[4]
  local bb = b
  if d < 0 then d = -d; bb = { -b[1], -b[2], -b[3], -b[4] } end
  if d > 0.9995 then
    return qnorm({ a[1] + (bb[1] - a[1]) * t, a[2] + (bb[2] - a[2]) * t, a[3] + (bb[3] - a[3]) * t, a[4] + (bb[4] - a[4]) * t })
  end
  local th = acos(d)
  local s0, s1 = sin((1 - t) * th) / sin(th), sin(t * th) / sin(th)
  return { a[1] * s0 + bb[1] * s1, a[2] * s0 + bb[2] * s1, a[3] * s0 + bb[3] * s1, a[4] * s0 + bb[4] * s1 }
end

---------------------------------------------------------------- the pieces
local drvAnim
function carDriverAnim()
  if not CAR_MIXAMO then return nil end
  if drvAnim then return drvAnim end
  local B = botData and botData()
  if not (B and B.anim and B.anim.mesh and B.anim.mesh.botChunks) then return nil end   -- (not cached: the walker's data not read yet)
  local chunks = {}
  for _, ch in ipairs(B.anim.mesh.botChunks) do
    -- (his head: the AI drivers' - yours wears the helmet instead; both hidden in the driver camera)
    local isHead = ch.frame == 'Head'
    chunks[#chunks + 1] = { file = (tostring(ch.file):gsub('walker_bot/', 'walker_drv/')), mesh = (tostring(ch.mesh):gsub('^da_walkerbot_', 'da_walkerdrv_')),
                            frame = ch.frame, a = ch.a, b = ch.b, t = ch.t, o = ch.o, head = ch.head or isHead or ch.frame == 'Neck' or nil,   -- (his neck hidden with the helmet in the driver camera)
                            aiHead = isHead or nil }
  end
  chunks[#chunks + 1] = { file = CD_DIR .. 'helmet.dae', mesh = 'da_walkerdrv_helmet_mesh', frame = 'Head', head = true, helmet = true }
  drvAnim = { source = 'walkerdrv', drv = true, mesh = { chunks = {}, drvChunks = chunks, materials = '/' .. CD_DIR .. 'main.materials.json' } }
  return drvAnim
end

---------------------------------------------------------------- the rest pose's measures (cached)
local R, Rd
local FINGERS = { { 'Thumb', 2 }, { 'Index', 6 }, { 'Middle', 10 }, { 'Ring', 14 }, { 'Pinky', 18 } }
-- (the driving model's own rest - his arms the steering animation's proportions: walker/skin_drv.json, tools/exact_bake.py)
local drvRestD
local function drvRest()
  if drvRestD == nil then
    drvRestD = false
    local okR, d = pcall(jsonReadFile, DATA_DIR .. 'walker/skin_drv.json')
    if okR and type(d) == 'table' and type(d.bones) == 'table' then
      drvRestD = {}
      for _, b in ipairs(d.bones) do drvRestD[b.name] = vec3(b.rest[1], b.rest[2], b.rest[3]) end
    end
  end
  return drvRestD or nil
end
local function rest(B, drv)
  local X = drv and Rd or R
  if X and X.B == B and X.scale == CD_SCALE then return X end
  X = { B = B, pos = {}, off = {} }
  local DR = drv and drvRest() or nil
  for bi = 1, B.n do
    local p = B.parent[bi]
    local o = B.off[bi]
    if DR and p > 0 then
      local a, b = DR[B.names[bi]], DR[B.names[p]]
      if a and b then o = a - b end
    end
    X.off[bi] = o * CD_SCALE
    X.pos[bi] = (p == 0) and vec3(0, 0, 0) or (X.pos[p] + o)
  end
  local I = B.idx
  local function P(n) return X.pos[I[n]] end
  for _, sd in ipairs({ 'Left', 'Right' }) do
    local h = {}
    h.px = un(P(sd .. 'HandMiddle1') - P(sd .. 'Hand'))
    h.py = perp(P(sd .. 'HandIndex1') - P(sd .. 'HandPinky1'), h.px)
    h.pz = h.px:cross(h.py)
    h.q = qBasis(h.px, h.py, h.pz)
    X[sd] = h
  end
  X.scale = CD_SCALE
  if drv then Rd = X else R = X end
  return X
end

---------------------------------------------------------------- the exact steering (tools/exact_bake.py)
-- The steering animation copied bone for bone: every arm, hand and finger bone turned exactly as the animation's
-- driver's (driverArms_data/steering_exact.json - per frame, in the wheel's frame), his arms its proportions while he
-- drives (his driving model, walker_skin/skin_drv.dae - 30_skindrv). Fitted to this car's wheel only as far as it
-- has to be: the hands moved out / in to this rim (its measured radius + your fine fit) and along the column (your
-- closer / further), his shoulder joint on the animation's (his collarbone turned to it, at most CD_EXACT_SH_MAX
-- away), the elbow bent only as much as the new reach needs, in the animation's own bend.
CD_EXACT_SH_MAX = 0.08
CD_EXACT_SH_REACH = 0.15                 -- (m: an arm too short for the rim - his shoulder reaches this far on toward it, at most)
local exactD
local exactF
function carExactData(formula)
  -- (the formula car's own, with its clip - 03_vehicle activeAnim)
  if formula then
    if exactF == nil then
      local okF, d = pcall(jsonReadFile, DATA_DIR .. 'steering_exact_formula.json')
      exactF = (okF and type(d) == 'table' and type(d.steer) == 'table' and d.steer[1]) and d or false
    end
    if exactF then return exactF end
  end
  if exactD == nil then
    local okR, d = pcall(jsonReadFile, DATA_DIR .. 'steering_exact.json')
    exactD = (okR and type(d) == 'table' and type(d.steer) == 'table' and d.steer[1]) and d or false
    if CD_LOG then
      log(exactD and 'I' or 'W', logTag, exactD and string.format('Exact steering: %d frames, rim %.1f cm', #exactD.steer, (exactD.radius or 0) * 100)
        or 'Exact steering: no steering_exact.json - his arms solved as before')
    end
  end
  return exactD or nil
end
-- (on: the setting, the data and his driving model's rest all there)
function carExactOn(c)
  c = c or cfg
  return (c and c.exactSteer ~= false) and carExactData() ~= nil and drvRest() ~= nil
end

---------------------------------------------------------------- the AC pose on to his bones
local pool = setmetatable({}, { __mode = 'k' })
CD_COL_AGAIN = nil                       -- (clock times the colours go on again)
function carDriverColorsSoon(why)
  pcall(carDriverColors, why)
  local c = os.clock()
  CD_COL_AGAIN = { c + 0.5, c + 2.0, c + 5.0 }
end
-- HIS HAND ON A CONTROL (reaching): his own points (as solved) that match the pose's hand points 1..21 - the wrist,
-- each finger's joints and tip - their middle against the pose's, what's left over added to what moves his hand
cdReachFix = cdReachFix or {}
CD_REACH_FIX_K = 0.5                     -- (that much of what's left over added each frame)
CD_REACH_FIX_MAX = 0.15                  -- (m: never moved more than this)
CD_REACH_LOG = false
function cdReachMeasure(key, sd, si, rw, P, H, Q, off, I, iW, Wt, W)
  local id = (key or 'car') .. sd
  local M = cdReachFix[id]
  if not M then M = {}; cdReachFix[id] = M end
  local RA = state and state.reachAnchor
  if rw <= 0.05 or not (RA and RA.out == si and P and H[iW]) then
    if rw <= 0 then M.v, M.logged = nil, nil end
    return
  end
  -- (only while his arm reaches where it's put: an arm at full stretch would only add up what it can't reach)
  if W and Wt and (W - Wt):length() > 0.01 then return end
  local function pt(j)
    if j == 1 then return H[iW] end
    for _, f in ipairs(FINGERS) do
      local k = j - f[2] + 1
      if k >= 1 and k <= 4 then
        if k <= 3 then return H[I[sd .. 'Hand' .. f[1] .. k]] end
        local b3, b4 = I[sd .. 'Hand' .. f[1] .. '3'], I[sd .. 'Hand' .. f[1] .. '4']
        if b3 and b4 and H[b3] and Q[b3] then return H[b3] + qrot(Q[b3], off[b4]) end
        return nil
      end
    end
  end
  local mine, theirs, n = vec3(0, 0, 0), vec3(0, 0, 0), 0
  for _, j in ipairs(RA.idx) do
    local a, b = pt(j), P[j]
    if a and b then mine, theirs, n = mine + a, theirs + b, n + 1 end
  end
  if n == 0 then return end
  local err = (theirs - mine) * (1 / n)
  state.reachMine = mine * (1 / n)
  local v = (M.v or vec3(0, 0, 0)) + err * (CD_REACH_FIX_K * min(1, rw))
  local l = v:length()
  if l > CD_REACH_FIX_MAX then v = v * (CD_REACH_FIX_MAX / l) end
  M.v = v
  if CD_REACH_LOG and rw > 0.95 then
    M.n = (M.n or 0) + 1
    if not M.logged and M.n > 20 then
      M.logged = true
      local goal = RA.goal
      log('I', logTag, string.format('Reach (%s hand, %s): his hand moved %.1f cm (side %.1f, back %.1f, up %.1f) to put it on the control - left over %.1f cm%s',
        sd, tostring(state.reach and state.reach.gesture or '?'), v:length() * 100, v.x * 100, v.y * 100, v.z * 100, err:length() * 100,
        goal and string.format(', the pose\'s hand %.1f cm from it', (theirs * (1 / n) - goal):length() * 100) or ''))
    end
  else M.n = 0 end
end

function carDriverFrames(pose, key, exact)
  local ag = CD_COL_AGAIN
  if ag and os.clock() >= ag[1] then
    table.remove(ag, 1)
    pcall(carDriverColors, #ag == 0 and 'again, after the car loaded' or nil)
    if #ag == 0 then CD_COL_AGAIN = nil end
  end
  local B = botData and botData()
  if not (B and pose and pose.arms and pose.arms[1] and pose.arms[2]) then return nil end
  local Rs = rest(B, exact)
  local I = B.idx
  local off = Rs.off
  local Q, H = {}, {}
  local A1, A2 = pose.arms[1], pose.arms[2]
  local lsh, rsh = A1.sh0 or A1.shoulder, A2.sh0 or A2.shoulder
  local legs = pose.legs
  local lhip, rhip
  if legs and legs[1] and legs[2] and legs[1].hip and legs[2].hip then lhip, rhip = legs[1].hip, legs[2].hip
  else
    -- (no legs: hips under the shoulders, a seat's height below)
    local sm0 = (lsh + rsh) * 0.5
    lhip, rhip = sm0 + vec3(0.09, -0.12, -0.44), sm0 + vec3(-0.09, -0.12, -0.44)
  end
  local hm, sm = (lhip + rhip) * 0.5, (lsh + rsh) * 0.5
  local up = un(sm - hm) or vec3(0, 0, 1)
  -- chest: up the spine, across the shoulders; pelvis: across the hips, part way up
  local cx = perp(lsh - rsh, up) or vec3(1, 0, 0)
  local Qc = qBasis(cx, up:cross(cx), up)
  local pz0 = un(up * CD_PELVIS_UP + vec3(0, 0, 1) * (1 - CD_PELVIS_UP)) or up
  local px = perp(lhip - rhip, pz0) or cx
  local pz = perp(pz0, px) or pz0
  local Qp = qBasis(px, pz:cross(px), pz)
  -- head: the pose's own (looking about, level), else straight ahead
  local Qh
  local hd = pose.head
  if hd and hd.x and hd.y and hd.z then Qh = qBasis(hd.x, hd.y, hd.z)
  else
    local hx = perp(cx, vec3(0, 0, 1)) or vec3(1, 0, 0)
    Qh = qBasis(hx, vec3(0, 0, 1):cross(hx), vec3(0, 0, 1))
  end
  local function set(n, q) local i = I[n]; if i then Q[i] = q end end
  -- (a driver's posture: slumped back on the pelvis, the upper back rounded forward, the neck leaning on
  -- forward, the head a little down - rotations about his own left / right axis; + = forward)
  local hunch = (cfg and tonumber(cfg.drvHunch)) or CD_HUNCH
  Qp = turn(Qp, px, -((cfg and tonumber(cfg.drvSlump)) or CD_PELVIS_BACK))
  local Qc2 = turn(Qc, cx, hunch)
  -- (pose mode's back and head: the lower back bent / leant / turned - all above it with it; the chest leant /
  -- turned on its bend - the shoulders, neck and head with it; the head turned / tilted on its nod)
  local function cn(k) return (cfg and tonumber(cfg[k])) or 0 end
  local fwdA = un(up:cross(cx)) or vec3(0, -1, 0)
  local lowB, lowL, lowT, chL, chT = cn('drvLowBend'), cn('drvLowLean'), cn('drvLowTwist'), cn('chestLean'), cn('chestTwist')
  local function low(q)
    if lowB ~= 0 then q = turn(q, cx, lowB) end
    if lowL ~= 0 then q = turn(q, fwdA, lowL) end
    if lowT ~= 0 then q = turn(q, up, lowT) end
    return q
  end
  local function chest(q)
    if chL ~= 0 then q = turn(q, fwdA, chL) end
    if chT ~= 0 then q = turn(q, up, chT) end
    return low(q)
  end
  set('Hips', Qp)
  set('Spine', qSlerp(Qp, Qc, 0.33)); set('Spine1', low(turn(qSlerp(Qp, Qc, 0.67), cx, hunch * 0.45))); set('Spine2', chest(Qc2))
  set('LeftShoulder', chest(Qc2)); set('RightShoulder', chest(Qc2))
  local hl = qrot(Qh, vec3(1, 0, 0))
  local Qh2 = turn(Qh, hl, (cfg and tonumber(cfg.drvHeadDown)) or CD_HEAD_DOWN)
  local hY, hR = cn('headYaw'), cn('headRoll')
  if hY ~= 0 then Qh2 = turn(Qh2, qrot(Qh, vec3(0, 0, 1)), hY) end
  if hR ~= 0 then Qh2 = turn(Qh2, qrot(Qh, vec3(0, 1, 0)), hR) end
  set('Neck', chest(turn(Qc2, cx, (cfg and tonumber(cfg.drvNeck)) or CD_NECK_FWD))); set('Head', chest(Qh2))
  -- (the hips placed so his hip joints are where the pose has them)
  local hipOff = (off[I.LeftUpLeg] + off[I.RightUpLeg]) * 0.5
  H[I.Hips] = hm - qrot(Qp, hipOff)
  local function fk(n)
    local i = I[n]; local p = B.parent[i]
    H[i] = H[p] + qrot(Q[p], off[i])
  end
  for _, n in ipairs({ 'Spine', 'Spine1', 'Spine2', 'Neck', 'Head', 'LeftShoulder', 'RightShoulder', 'LeftArm', 'RightArm', 'LeftUpLeg', 'RightUpLeg' }) do fk(n) end
  -- (his shoulders move as the AC animation's do while steering - reaching across, rolling forward: its shoulder's
  -- motion from where it is with the wheel straight, put on to his - his collarbone turned to carry it)
  for si, sd in ipairs({ 'Left', 'Right' }) do
    local a = pose.arms[si]
    local iC, iS = I[sd .. 'Shoulder'], I[sd .. 'Arm']
    if a and a.sh0 and a.shAC0 and iC and iS and H[iC] and Q[iC] then
      local d = (a.sh0 - a.shAC0) * (CD_AC_SHOULDER or 1)
      if d:length() > 1e-5 then
        local tgt = H[iS] + d
        local cur = qrot(Q[iC], off[iS])
        Q[iC] = qnorm(qmul(qBetween(cur, tgt - H[iC]), Q[iC]))
        H[iS] = H[iC] + qrot(Q[iC], off[iS])
      end
    end
  end
  -- (pose mode's shoulders: moved - the arms then reach from there)
  for _, sd in ipairs({ { 'Left', 'L' }, { 'Right', 'R' } }) do
    local i = I[sd[1] .. 'Arm']
    local o = vec3(cn('shSide' .. sd[2]), -cn('shFwd' .. sd[2]), cn('shUp' .. sd[2]))
    if i and H[i] and (o.x ~= 0 or o.y ~= 0 or o.z ~= 0) then H[i] = H[i] + o end
  end
  local excessMax = 0
  local twistQ = {}                        -- per side: the forearm twist bone's turn (the wrist end of the forearm)
  -- ARMS: the hand turned and placed as the pose has it (its middle knuckle on the pose's), the arm solved
  -- with his own lengths from his own shoulder to it
  for si, sd in ipairs({ 'Left', 'Right' }) do
    local a = pose.arms[si]
    local P = a.hand
    local iS, iE, iW = I[sd .. 'Arm'], I[sd .. 'ForeArm'], I[sd .. 'Hand']
    local S = H[iS]
    local Qhand
    if P and P[1] and P[10] and P[6] and P[18] then
      local ax = un(P[10] - P[1]); local ay = ax and perp(P[6] - P[18], ax)
      if ax and ay then
        local r = Rs[sd].q
        Qhand = qnorm(qmul(qBasis(ax, ay, ax:cross(ay)), { r[1], -r[2], -r[3], -r[4] }))
      end
    end
    local l1, l2 = off[iE]:length(), off[iW]:length()
    local Wt = a.wrist
    if Qhand and P[10] then Wt = P[10] - qrot(Qhand, off[I[sd .. 'HandMiddle1']]) end
    -- (REACHING FOR A CONTROL: the points of his hand that touch it - the fingertip pressing a button, the fist on a
    -- handle, the pinch on a key - on the control. The pose puts the animation's hand there; his hand is another
    -- shape and size, so its own points were off the control - to the side and low. What's left over last frame
    -- (his points, as solved below, against where the pose put the animation's) moves his hand: carried from frame
    -- to frame and added to - it settles on it in a few frames - eased in with the reach)
    local Rr = state and state.reach
    local rw = (Rr and Rr.out == si) and (Rr.w or 0) or 0
    local fixM = cdReachFix[(key or 'car') .. sd]
    if rw > 0 and fixM and fixM.v then Wt = Wt + fixM.v * min(1, rw) end
    -- (his collarbone follows his arm part of the way - reaching forward / up it comes forward / up too, as a real
    -- shoulder does: the turn shared between the collarbone and the upper arm, so the shirt and skin at the
    -- armpit aren't folded by the arm turning it all on its own)
    local iC = I[sd .. 'Shoulder']
    if (CD_CLAV_FOLLOW or 0) > 0 and iC and Q[iC] and H[iC] then
      local restDir = un(qrot(Q[iC], off[iE]))
      local want = un(Wt - S)
      if restDir and want then
        local qk = qSlerp({ 1, 0, 0, 0 }, qBetween(restDir, want), CD_CLAV_FOLLOW)
        Q[iC] = qnorm(qmul(qk, Q[iC]))
        H[iS] = H[iC] + qrot(Q[iC], off[iS]); S = H[iS]
      end
    end
    local sg = (si == 1) and 1 or -1
    -- (the elbow: where the AC animation's points, else hanging out and down)
    local ePole = (a.pole and a.pole:length() > 1e-4) and a.pole or vec3(sg * CD_ELBOW.side, CD_ELBOW.back, -CD_ELBOW.down)
    -- (pose mode: the elbow swung round the shoulder - wrist line)
    local sw = cn('elbowSwing' .. (si == 1 and 'L' or 'R'))
    -- (the hand never leaves the rim: his arm at full stretch and still short, the shoulder goes to it instead -
    -- the frame's g-force lean is held back by that next frame, 08_frame: his arms are what stop his body)
    local reachL = (l1 + l2) * 0.999
    local toW = Wt - S
    local ex = toW:length() - reachL
    if ex > 0 then
      excessMax = max(excessMax, ex)
      S = S + toW * (ex / toW:length())
      H[iS] = S
    end
    -- (the elbow swung round the shoulder - wrist line to where the wrist bends least - a real arm does this: the
    -- hand is held, the elbow goes where the wrist is comfortable. His hand is the AC animation's, on his own
    -- shorter forearm the AC elbow left the wrist bent sideways. Searched round the AC elbow, kept near it, and
    -- eased from frame to frame so it can't jump; pose mode's elbow swing goes on top of it)
    local mem = cdArmMem[(key or 'car') .. sd]
    if not mem then mem = { swiv = 0, tw = nil }; cdArmMem[(key or 'car') .. sd] = mem end
    local axw = un(Wt - S)
    local hA, hC, hN
    if P and P[1] and P[10] and P[6] and P[18] then
      hA = un(P[10] - P[1]); hC = hA and perp(P[6] - P[18], hA); hN = hC and hA:cross(hC)
    end
    local CS = CD_SWIVEL
    local function cost(phi)
      local pl = (phi ~= 0 and axw) and rotAround(ePole, axw, math.rad(phi)) or ePole
      local E_ = solveIK(S, Wt, l1, l2, pl, vec3(0, 0, -1))
      if not E_ then return 1e9 end
      local f = un(Wt - E_)
      if not f then return 1e9 end
      local fa = max(1e-3, f:dot(hA))
      local dev = math.deg(atan2(abs(f:dot(hC)), fa))
      local flex = math.deg(atan2(abs(f:dot(hN)), fa))
      local c = max(0, dev - CS.devOk) ^ 2 + max(0, flex - CS.flexOk) ^ 2 + CS.keep * phi * phi + 0.05 * (phi - mem.swiv) ^ 2
      if E_.z > S.z + 0.02 then c = c + ((E_.z - S.z) * 400) ^ 2 end         -- (no elbow up over the shoulder)
      -- (a yoke: the elbow kept under the hand - turned over the top, it comes out to his side, never up past it)
      if pose.yoke and not pose.formula and E_.z > Wt.z - CD_YOKE_ELBOW_BELOW then c = c + ((E_.z - Wt.z + CD_YOKE_ELBOW_BELOW) * 400) ^ 2 end
      return c
    end
    local best = 0
    if hN and axw then
      local bc = cost(0)
      for phi = -CS.range, CS.range, CS.step do local c = cost(phi); if c < bc then best, bc = phi, c end end
      for phi = best - CS.step * 0.5, best + CS.step * 0.5, CS.step * 0.25 do local c = cost(phi); if c < bc then best, bc = phi, c end end
    end
    mem.swiv = mem.swiv + max(-CS.rate, min(CS.rate, best - mem.swiv))
    if mem.swiv ~= 0 and axw then ePole = rotAround(ePole, axw, math.rad(mem.swiv)) end
    if sw ~= 0 and axw then ePole = rotAround(ePole, axw, math.rad(sw)) end
    local E, W = solveIK(S, Wt, l1, l2, ePole, vec3(0, 0, -1))
    -- (the elbow posed for what this hand's doing - pose mode's elbow joint, 37_fingers: swung toward where it's put)
    if elbowPoleFor then
      local okEP, pl = pcall(elbowPoleFor, si, S, Wt, E)
      if okEP and pl and pl:length() > 1e-4 then ePole = pl; E, W = solveIK(S, Wt, l1, l2, ePole, vec3(0, 0, -1)) end
    end
    E, W = E or a.elbow, W or Wt
    local du = E - S
    local fold = perp(W - E, un(du) or vec3(1, 0, 0)) or perp(a.pole or vec3(0, 0, -1), un(du) or vec3(1, 0, 0))
    local Qu = qAlign(un(off[iE]), vec3(0, -1, 0), du, fold or vec3(0, -1, 0))
    Q[iS] = Qu
    local Qf = qnorm(qmul(qBetween(qrot(Qu, off[iW]), W - E), Qu))
    Q[iE] = Qf
    H[iE] = S + qrot(Qu, off[iE])
    H[iW] = H[iE] + qrot(Qf, off[iW])
    Q[iW] = Qhand or Qf
    -- (the hand's roll shared with the forearm - CD_ROLL_SHARE of it: his rig has no forearm twist bone, so all of
    -- it at the wrist pinched the skin there; spread, the forearm turns with it and the wrist only bends)
    if Qhand and (CD_ROLL_SHARE or 0) > 0 then
      local rel = qmul({ Qf[1], -Qf[2], -Qf[3], -Qf[4] }, Qhand)
      local ax = un(off[iW])
      if ax then
        -- (the hand's turn round the forearm, as an angle - carried on from last frame's, so a hand turning on past
        -- half a turn doesn't flip the forearm the other way round, but never more than CD_TWIST_WRAP either way: past
        -- that it's the short way round again - a hand can't really be turned further)
        local d = rel[2] * ax.x + rel[3] * ax.y + rel[4] * ax.z
        local th = 2 * atan2(d, rel[1])
        while th > math.pi do th = th - 2 * math.pi end
        while th < -math.pi do th = th + 2 * math.pi end
        if mem.tw then
          local alt = th + ((th < mem.tw) and 2 or -2) * math.pi
          if abs(alt - mem.tw) < abs(th - mem.tw) and abs(alt) <= math.rad(CD_TWIST_WRAP) then th = alt end
        end
        mem.tw = th
        -- spread up the forearm as a real one turns: CD_TWIST_ELBOW of it at the elbow end (the forearm bone),
        -- CD_TWIST_WRIST at the wrist end (his twist bone there - 30_skindrv; the skin between blended), the hand
        -- the rest; the forearm turning CD_FOREARM_TWIST_MAX at most
        local thd = math.deg(th)
        local foreW = max(-CD_FOREARM_TWIST_MAX, min(CD_FOREARM_TWIST_MAX, thd * CD_TWIST_WRIST))
        local foreE = foreW * (CD_TWIST_ELBOW / CD_TWIST_WRIST)
        local function tq(deg) local h = math.rad(deg) * 0.5; return { math.cos(h), ax.x * math.sin(h), ax.y * math.sin(h), ax.z * math.sin(h) } end
        Q[iE] = qnorm(qmul(Qf, tq(foreE)))
        twistQ[si] = qnorm(qmul(Qf, tq(foreW)))
      end
    end
    -- fingers: each joint pointed as the pose's
    for _, f in ipairs(FINGERS) do
      local prevQ, prevI = Q[iW], iW
      for k = 1, 3 do
        local bi = I[sd .. 'Hand' .. f[1] .. k]
        if not bi then break end
        H[bi] = H[prevI] + qrot(Q[prevI], off[bi])
        local nxt = I[sd .. 'Hand' .. f[1] .. (k + 1)]
        local rdir = nxt and off[nxt] or off[bi]
        local j0, j1 = f[2] + k - 1, f[2] + k
        local q = prevQ
        if P and P[j0] and P[j1] then q = qnorm(qmul(qBetween(qrot(prevQ, rdir), P[j1] - P[j0]), prevQ)) end
        Q[bi] = q
        prevQ, prevI = q, bi
      end
    end
    -- (the reach: his contact points against the pose's - what's left over, for next frame - above)
    pcall(cdReachMeasure, key, sd, si, rw, P, H, Q, off, I, iW, Wt, W)
  end
  -- EXACT STEERING: the animation's own arm, hand and finger bones (its share of each arm: all of it while the hand
  -- only steers; eased out as it shifts, reaches or a crash takes it)
  local EX = exact and carExactData(pose.formula)
  local sa, wf = pose.steerAt, pose.wf
  if EX and sa and wf and EX.steer[sa.i0 + 1] and EX.steer[sa.i1 + 1] then
    local l, u, n = wf.l, wf.u, wf.n
    local qF = qBasis(l, n, u)                                     -- (the data's axes: l, n, u)
    local mir, t = sa.mirror, sa.t or 0
    local fr0, fr1 = EX.steer[sa.i0 + 1], EX.steer[sa.i1 + 1]
    local function P3(a, b)
      local x, y, z = a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t
      if mir then x = -x end
      return wf.wc + l * x + n * y + u * z
    end
    local function Q4(a, b)
      local q = qSlerp(a, b, t)
      if mir then q = { q[1], q[2], -q[3], -q[4] } end              -- (mirrored across the wheel's upright)
      return qnorm(qmul(qF, q))
    end
    local R0 = EX.radius or 0.16
    for si, sd in ipairs({ 'Left', 'Right' }) do
      local a = pose.arms[si]
      local w = a and a.exactW or 0
      local src = a and (a.srcSide or (si == 1 and 'L' or 'R'))
      local d0, d1 = fr0[src], fr1[src]
      local iS, iE, iW, iC = I[sd .. 'Arm'], I[sd .. 'ForeArm'], I[sd .. 'Hand'], I[sd .. 'Shoulder']
      if w > 0 and d0 and d1 and iS and iE and iW and iC and Q[iC] and H[iC] then
        local q0, q1 = d0.q, d1.q
        local q0g
        local Ab, Eb, Wb = P3(d0.A, d1.A), P3(d0.E, d1.E), P3(d0.W, d1.W)
        local QH = Q4(q0.Hand, q1.Hand)
        -- (the animation's own wrist: its forearm's way in its hand's frame - a held wrist's natural angle - and its
        -- hand's turn on its forearm twist bone)
        local QHa = QH
        local QHinv = { QH[1], -QH[2], -QH[3], -QH[4] }
        local restF = un(Wb - Eb) and qrot(QHinv, un(Wb - Eb)) or nil
        local QTa = Q4(q0.ForeArmTwist, q1.ForeArmTwist)
        local relTH = qmul({ QTa[1], -QTa[2], -QTa[3], -QTa[4] }, QHa)
        -- the grip lock (always, in the exact steering): while the hand holds the rim it goes round exactly with the
        -- wheel - the hand turned round the wheel's middle by what the animation's hand slipped behind it (02_math
        -- gripLock: quick re-grips when that gets too far), lifted off the rim at a re-grip. Its turn on the rim the
        -- animation's own
        local gr = a.exGrip or 0
        if gr ~= 0 then
          local deg = math.deg(mir and gr or -gr)                     -- (round the column toward him: nine to twelve o'clock is -)
          local qg = qAxis(n, deg)
          Wb = wf.wc + qrot(qg, Wb - wf.wc)
          QH = qnorm(qmul(qg, QH))
          q0g = qg
        end
        if (a.exLift or 0) ~= 0 then Wb = Wb + n * a.exLift end
        -- the hand on to this rim: out / in by this rim's radius where the hand is round it, against the animation's
        local K = Wb + qrot(QH, off[I[sd .. 'HandMiddle1']])
        local rd = K - wf.wc; rd = rd - n * rd:dot(n)
        local rl = rd:length()
        local rh = rl > 1e-6 and rd * (1 / rl) or u
        local Rhere = (wf.rows and wheelRadiusAt) and wheelRadiusAt(wf, rh) or wf.R or R0
        local dR = rh * (Rhere - R0)
        local Wt = Wb + dR
        -- the wrists rolled out round the rim (the hand turned about the rim's own line where it holds it - still
        -- wrapped round it, its wrist further out), only while it holds the rim
        local QHt = QH
        local roll = tonumber(cfg and cfg.exactWristRoll) or 0
        if roll ~= 0 then
          local gp = wf.wc + rh * Rhere
          local near = min(1, max(0, 1 - (((K + dR) - gp):length() - 0.04) / 0.04))
          local tg = un(n:cross(rh))
          if near > 0 and tg then
            local ang = roll * near
            local v = Wt - gp
            local v1 = rotAround(v, tg, math.rad(ang))
            if (v1 - v):dot(rh) < 0 then ang = -ang; v1 = rotAround(v, tg, math.rad(ang)) end
            Wt = gp + v1
            QHt = qnorm(qmul(qAxis(tg, ang), QH))
          end
        end
        -- (the hand as posed for the steering wheel - pose mode's hand joint, 37_fingers)
        if handAdjExact then
          local okHA, w2, q2 = pcall(handAdjExact, si, Wt, QHt, off[I[sd .. 'HandMiddle1']], qmul, qrot)
          if okHA and w2 and q2 then Wt, QHt = w2, q2 end
        end
        -- his shoulder joint on the animation's (pose mode's shoulder moves on top), his collarbone turned to it
        local sL = (si == 1) and 'L' or 'R'
        -- (his shoulder rides on his own body - the seat, hips, recline all move it - with the animation's own
        -- shoulder motion as it steers on top: how far its shoulder has moved from where it is with the wheel straight)
        local Sj = H[iC] + qrot(Q[iC], off[iS])
        local mid = EX.steer[math.floor(#EX.steer / 2) + 1]
        local dm = mid and mid[src]
        local Ab0 = dm and P3(dm.A, dm.A) or Ab
        local mv = Ab - Ab0
        if mv:length() > CD_EXACT_SH_MAX then mv = mv * (CD_EXACT_SH_MAX / mv:length()) end
        local At = Sj + mv + vec3(cn('shSide' .. sL), -cn('shFwd' .. sL), cn('shUp' .. sL))
        -- (the hand never leaves the rim: his arm at full stretch and still short, the shoulder reaches on toward it -
        -- at most CD_EXACT_SH_REACH)
        do
          local la, lb = off[iE]:length(), off[iW]:length()
          local toW = Wt - At
          local ex = toW:length() - (la + lb) * 0.999
          if ex > 0 then
            excessMax = max(excessMax, ex)
            At = At + toW * (min(ex, CD_EXACT_SH_REACH) / toW:length())
          end
        end
        -- (a yoke - his shoulder blade goes with the hand, as a real one does: up as the hand goes up over the top,
        -- forward toward it as it reaches across past the middle, a little down as it goes under)
        local yCross, yUp = 0, 0
        if pose.yoke and not pose.formula then
          local R_ = wf.R or R0
          local rel = Wt - wf.wc
          local sg = (si == 1) and 1 or -1
          yUp = max(-1, min(1, rel:dot(u) / R_))
          yCross = max(0, min(1, -sg * rel:dot(l) / R_))
          local toW = un(Wt - At)
          At = At + u * (CD_YOKE_SH_UP * max(0, yUp) - CD_YOKE_SH_DOWN * max(0, -yUp))
          if toW then At = At + toW * (CD_YOKE_SH_FWD * yCross) end
        end
        local QC = qnorm(qmul(qBetween(qrot(Q[iC], off[iS]), At - H[iC]), Q[iC]))
        -- the elbow: the animation's bend, only as much more / less as this reach needs
        local l1, l2 = off[iE]:length(), off[iW]:length()
        local pole = Eb - (Ab + Wb) * 0.5
        -- (a yoke: the clip's held straight, its hands turned round the column - the elbow from 02_math's yoke elbow,
        -- out and down, turned part way with the hand)
        if pose.yoke and not pose.formula and a.pole and a.pole:length() > 1e-4 then pole = a.pole end
        local sw = cn('elbowSwing' .. sL)
        local axw = un(Wt - At)
        -- (a yoke: the upper arm turned in its socket - the elbow swung round the shoulder - wrist line to where the
        -- forearm meets the hand at the animation's own wrist angle: the wrist kept natural, the arm doing the turning.
        -- The elbow kept under the shoulder unless the hand's reached across past the middle - then it comes up and
        -- the arm crosses over, as a real one does. Eased frame to frame)
        if pose.yoke and not pose.formula and axw and restF then
          local fN = un(qrot(QHt, restF))
          local mem = cdArmMem['yk' .. (key or 'car') .. sd]
          if not mem then mem = { swiv = 0 }; cdArmMem['yk' .. (key or 'car') .. sd] = mem end
          local CY = CD_YOKE_SWIVEL
          local function cost(phi)
            local pl = (phi ~= 0) and rotAround(pole, axw, math.rad(phi)) or pole
            local E_ = solveIK(At, Wt, l1, l2, pl, vec3(0, 0, -1))
            if not E_ then return 1e9 end
            local f = un(Wt - E_)
            if not (f and fN) then return 1e9 end
            local bend = math.deg(math.acos(max(-1, min(1, f:dot(fN)))))
            local c = bend * bend + CY.keep * phi * phi + CY.hold * (phi - mem.swiv) ^ 2
            local up = E_.z - (At.z + 0.02 + CY.crossUp * yCross)
            if up > 0 then c = c + (up * 400) ^ 2 end
            return c
          end
          local best, bc = 0, cost(0)
          for phi = -CY.range, CY.range, CY.step do local c = cost(phi); if c < bc then best, bc = phi, c end end
          for phi = best - CY.step * 0.5, best + CY.step * 0.5, CY.step * 0.25 do local c = cost(phi); if c < bc then best, bc = phi, c end end
          mem.swiv = mem.swiv + max(-CY.rate, min(CY.rate, best - mem.swiv))
          if mem.swiv ~= 0 then pole = rotAround(pole, axw, math.rad(mem.swiv)) end
        end
        if sw ~= 0 and axw then pole = rotAround(pole, axw, math.rad(sw)) end
        local E, W2 = solveIK(At, Wt, l1, l2, pole, vec3(0, 0, -1))
        if elbowPoleFor then
          local okEP, pl = pcall(elbowPoleFor, si, At, Wt, E)
          if okEP and pl and pl:length() > 1e-4 then pole = pl; E, W2 = solveIK(At, Wt, l1, l2, pole, vec3(0, 0, -1)) end
        end
        E, W2 = E or Eb, W2 or Wt
        local qu = qBetween(Eb - Ab, E - At)
        local qf = qBetween(Wb - Eb, W2 - E)
        local QA = qnorm(qmul(qu, Q4(q0.Arm, q1.Arm)))
        local QFo = qnorm(qmul(qf, Q4(q0.ForeArm, q1.ForeArm)))
        local QT = qnorm(qmul(qf, Q4(q0.ForeArmTwist, q1.ForeArmTwist)))
        -- (a yoke: the hand turned round the column with the grip - the forearm turns with it about its own length,
        -- most of it at the wrist end, a little at the elbow, as a real one does: the wrist kept straight, not wrung)
        if pose.yoke then
          -- (how far the hand is rolled on the forearm past the animation's own: the twist part of it about the
          -- forearm's length - the forearm takes it, CD_YOKE_TWIST_WRIST at the wrist end, _ELBOW at the elbow end)
          local fa = un(W2 - E)
          if fa then
            local want = qmul(QT, relTH)                                  -- (the hand the animation's way on this forearm)
            local dq = qmul(QHt, { want[1], -want[2], -want[3], -want[4] })
            if dq[1] < 0 then dq = { -dq[1], -dq[2], -dq[3], -dq[4] } end
            local pj = dq[2] * fa.x + dq[3] * fa.y + dq[4] * fa.z
            local deg = math.deg(2 * atan2(pj, dq[1]))
            local mem = cdArmMem['yt' .. (key or 'car') .. sd]
            if not mem then mem = { tw = deg }; cdArmMem['yt' .. (key or 'car') .. sd] = mem end
            if deg - mem.tw > 180 then deg = deg - 360 elseif deg - mem.tw < -180 then deg = deg + 360 end
            mem.tw = deg
            deg = max(-CD_YOKE_TWIST_MAX, min(CD_YOKE_TWIST_MAX, deg))
            QT = qnorm(qmul(qAxis(fa, deg * CD_YOKE_TWIST_WRIST), QT))
            QFo = qnorm(qmul(qAxis(fa, deg * CD_YOKE_TWIST_ELBOW), QFo))
          end
        end
        -- a paddle flick: the hand stays where it holds the wheel, only its fingers move - each finger bone turned, in the
        -- hand's own frame, as the paddle clip's finger turns from its first frame (the clip's hand points, mirrored with
        -- the steering)
        local padD
        if a.padH0 and a.padHk then
          local function pt(arr, j)
            local x, y, z = arr[(j - 1) * 3 + 1], arr[(j - 1) * 3 + 2], arr[(j - 1) * 3 + 3]
            if mir then x = -x end
            return vec3(x, y, z)
          end
          local function hframe(arr)
            local ax = un(pt(arr, 10) - pt(arr, 1)); local ay = ax and perp(pt(arr, 6) - pt(arr, 18), ax)
            return ax and ay and qBasis(ax, ay, ax:cross(ay)) or nil
          end
          local H0, Hk = hframe(a.padH0), hframe(a.padHk)
          if H0 and Hk then
            local i0, ik = { H0[1], -H0[2], -H0[3], -H0[4] }, { Hk[1], -Hk[2], -Hk[3], -Hk[4] }
            padD = {}
            for _, f in ipairs(FINGERS) do
              for k = 1, 3 do
                local j0, j1 = f[2] + k - 1, f[2] + k
                local d0 = qrot(i0, pt(a.padH0, j1) - pt(a.padH0, j0))
                local dk = qrot(ik, pt(a.padHk, j1) - pt(a.padHk, j0))
                padD['Hand' .. f[1] .. k] = qBetween(d0, dk)
              end
            end
          end
        end
        local qr = qmul(QHt, { QH[1], -QH[2], -QH[3], -QH[4] })      -- (the wrists' roll: the fingers with the hand)
        if q0g then qr = qmul(qr, q0g) end                            -- (and the grip lock's turn)
        local function put(i, q, h)
          Q[i] = (w >= 1) and q or qSlerp(Q[i] or q, q, w)
          if h then H[i] = (w >= 1 or not H[i]) and h or (H[i] + (h - H[i]) * w) end
        end
        put(iC, QC); put(iS, QA, At); put(iE, QFo, E); put(iW, QHt, W2)
        twistQ[si] = (w >= 1 or not twistQ[si]) and QT or qSlerp(twistQ[si], QT, w)
        for _, f in ipairs(FINGERS) do
          local prevI = iW
          for k = 1, 3 do
            local nm = 'Hand' .. f[1] .. k
            local bi = I[sd .. nm]
            if not bi or not (q0[nm] and q1[nm]) then break end
            local qf = qnorm(qmul(qr, Q4(q0[nm], q1[nm])))
            if padD and padD[nm] then
              local Fw = qnorm(qmul(QHt, Rs[sd].q))                       -- (his hand's own frame: fingers, index to pinky)
              qf = qnorm(qmul(qmul(qmul(Fw, padD[nm]), { Fw[1], -Fw[2], -Fw[3], -Fw[4] }), qf))
            end
            put(bi, qf)
            H[bi] = H[prevI] + qrot(Q[prevI], off[bi])
            prevI = bi
          end
        end
      end
    end
  end
  -- (each finger as posed for what the hand's doing - pose mode's hand joint, 37_fingers: last, on top of the hand)
  if fingersAdjust and not (state and state.isAI) then
    local okFA, eFA = pcall(fingersAdjust, H, Q, I, off)
    if not okFA and (CD_FG_ERR or 0) < os.clock() - 5 then CD_FG_ERR = os.clock(); log('W', logTag, 'Fingers: ' .. tostring(eFA)) end
  end
  -- LEGS: the foot turned and placed as the pose has it (his toe joint on the ball of the pose's foot), the
  -- leg solved with his own lengths from his own hip to it
  for si, sd in ipairs({ 'Left', 'Right' }) do
    local lg = legs and legs[si]
    local iH, iK, iA, iT = I[sd .. 'UpLeg'], I[sd .. 'Leg'], I[sd .. 'Foot'], I[sd .. 'ToeBase']
    local hipJ = H[iH]
    local l1, l2 = off[iK]:length(), off[iA]:length()
    local Qfoot, At, pole
    if lg and lg.ankle and lg.ball then
      -- (his sole along the pose's sole - its toes way, its up - then the toes up a little more)
      local t1 = lg.fx or (lg.ball - lg.ankle)
      local u1 = lg.fz or vec3(0, 0, 1)
      Qfoot = qAlign(vec3(0, -1, 0), vec3(0, 0, 1), t1, u1)
      local lat = un(t1:cross(u1)) or vec3(1, 0, 0)
      Qfoot = turn(Qfoot, lat, CD_TOE_UP)                          -- (lat: his right - toes up)
      At = lg.ball - qrot(Qfoot, off[iT])
      pole = lg.pole or vec3(0, -1, 0)
    else
      -- (no legs from the pose: sitting, feet forward on the floor)
      At = hipJ + vec3(0, -0.45, -0.35)
      Qfoot = qAlign(off[iT], vec3(0, 0, 1), vec3(0, -1, -0.2), vec3(0, 0, 1))
      pole = vec3(0, -1, 0.5)
    end
    local K, A = solveIK(hipJ, At, l1, l2, pole, vec3(0, -1, 0))
    K, A = K or (lg and lg.knee) or hipJ, A or At
    local d = un(A - hipJ) or vec3(0, 0, -1)
    local kf = perp(K - hipJ, d) or perp(pole, d) or vec3(0, -1, 0)
    local Qt = qAlign(off[iK], vec3(0, -1, 0), K - hipJ, kf)
    Q[iH] = Qt
    H[iK] = hipJ + qrot(Qt, off[iK])
    local Qs = qnorm(qmul(qBetween(qrot(Qt, off[iA]), A - H[iK]), Qt))
    Q[iK] = Qs
    H[iA] = H[iK] + qrot(Qs, off[iA])
    Q[iA] = Qfoot
    H[iT] = H[iA] + qrot(Qfoot, off[iT])
    Q[iT] = Qfoot
  end
  -- (anything not set: as its parent)
  for bi = 1, B.n do
    if not Q[bi] then Q[bi] = Q[B.parent[bi]] or { 1, 0, 0, 0 } end
    if not H[bi] then local p = B.parent[bi]; H[bi] = H[p] + qrot(Q[p], off[bi]) end
  end
  -- the frames (one per bone, as botFrames - kept and refilled per car)
  key = key or 'car'
  local Pl = pool[key]
  if not Pl then Pl = { F = { _joints = {} }, cols = {} }; pool[key] = Pl end
  local F, cols = Pl.F, Pl.cols
  for bi = 1, B.n do
    local q = Q[bi]
    local w, x, y, z = q[1], q[2], q[3], q[4]
    local c = cols[bi]
    if not c then c = { vec3(0, 0, 0), vec3(0, 0, 0), vec3(0, 0, 0), {} }; cols[bi] = c end
    local fx, fy, fz = c[1], c[2], c[3]
    fx.x, fx.y, fx.z = 1 - 2 * (y * y + z * z), 2 * (x * y + w * z), 2 * (x * z - w * y)
    fy.x, fy.y, fy.z = 2 * (x * y - w * z), 1 - 2 * (x * x + z * z), 2 * (y * z + w * x)
    fz.x, fz.y, fz.z = 2 * (x * z + w * y), 2 * (y * z - w * x), 1 - 2 * (x * x + y * y)
    local fr = c[4]
    fr.o, fr.x, fr.y, fr.z = H[bi], fx, fy, fz
    F[B.names[bi]] = fr
    F._joints[B.names[bi]] = H[bi]
  end
  -- the helmet's own bone (the model's DarsHelmet, on the head): moved forward / back along where the head faces and
  -- moved up / down along the head, pitched round the head's own side axis (+ chin down) - pose mode's helmet joint (cfg.helmetSkinFwd / Up / Pitch)
  do
    local hd = F.Head
    local hf = Pl.helm
    if not hf then hf = {}; Pl.helm = hf end
    if hd then
      local cfg = (state and state.isAI and playerCtx and playerCtx.cfg) or cfg   -- (an AI driver's helmet: as you fitted yours)
      local a = math.rad(tonumber(cfg and cfg.helmetSkinPitch) or 0)
      local c, s = cos(a), sin(a)
      hf.x = hd.x
      hf.y = hd.y * c + hd.z * s
      hf.z = hd.z * c - hd.y * s
      hf.o = hd.o - hd.y * (tonumber(cfg and cfg.helmetSkinFwd) or 0) + hd.z * (tonumber(cfg and cfg.helmetSkinUp) or 0)
      F.DarsHelmet = hf
      F._joints.DarsHelmet = hf.o
    end
  end
  -- the forearms' twist bones (the model's Left / RightForeArmTwist, at the wrist): turned as the arms worked out
  for si, sd in ipairs({ 'Left', 'Right' }) do
    local q, iW = twistQ[si], I[sd .. 'Hand']
    local nm = sd .. 'ForeArmTwist'
    if q and iW and H[iW] then
      local w, x, y, z = q[1], q[2], q[3], q[4]
      local fr = Pl[nm] or { x = vec3(0, 0, 0), y = vec3(0, 0, 0), z = vec3(0, 0, 0) }
      Pl[nm] = fr
      fr.x.x, fr.x.y, fr.x.z = 1 - 2 * (y * y + z * z), 2 * (x * y + w * z), 2 * (x * z - w * y)
      fr.y.x, fr.y.y, fr.y.z = 2 * (x * y - w * z), 1 - 2 * (x * x + z * z), 2 * (y * z + w * x)
      fr.z.x, fr.z.y, fr.z.z = 2 * (x * z + w * y), 2 * (y * z - w * x), 1 - 2 * (x * x + y * y)
      fr.o = H[iW]
      F[nm] = fr
    else
      F[nm] = nil
    end
  end
  cdExcess = excessMax                     -- (how far his arms were short this frame - 08_frame holds the lean back)
  return F, H
end

---------------------------------------------------------------- his colours: the walker's paints
-- (the paint's own numbers as the material's colour: converted from sRGB to linear first, as for a texture,
-- they came out far darker in the game than the walker's paint - his red near black, all of him dark grey)
CD_COL_LINEARIZE = false
local function lin(c)
  c = clampN(tonumber(c) or 1, 0, 1)
  if not CD_COL_LINEARIZE then return c end
  return c <= 0.04045 and c / 12.92 or ((c + 0.055) / 1.055) ^ 2.4
end
local cdColNow = {}                      -- (material -> { id, what it was given }: reloaded only when that changes -
                                         -- a reload is ~40 ms, and every car's driver loading asked for four)
function carDriverColors(why)
  if not (walkPaintsFor and scenetree and scenetree.findObject) then return end
  local okP, l = pcall(walkPaintsFor)
  if not (okP and l) then return end
  local n = 0
  for g = 1, 3 do
    local p = l[g]
    local mat = scenetree.findObject('driverArms_walkerdrv_c' .. g .. '_body')
    if mat and p and p.baseColor then
      local b = p.baseColor
      local bc = string.format('%.5f %.5f %.5f 1', lin(b[1]), lin(b[2]), lin(b[3]))
      local rf, mf = string.format('%.3f', clampN(p.roughness or 0.5, 0.03, 1)), string.format('%.3f', clampN(p.metallic or 0, 0, 1))
      local nm = 'driverArms_walkerdrv_c' .. g .. '_body'
      local id = mat.getId and mat:getId() or 0
      local sig = bc .. rf .. mf
      local was = cdColNow[nm]
      if not (was and was.id == id and was.sig == sig) then pcall(function()
        mat:setField('baseColorFactor', 0, bc)
        mat:setField('roughnessFactor', 0, rf)
        mat:setField('metallicFactor', 0, mf)
        mat:reload()
        cdColNow[nm] = { id = id, sig = sig }
        n = n + 1
        if why and CD_LOG then log('I', logTag, 'Driver in the car: material ' .. g .. ' now ' .. tostring(mat:getField('baseColorFactor', 0))) end
      end) end
    end
  end
  if why and CD_LOG then log('I', logTag, string.format('Driver in the car: the walker\'s paints on him (%s) - %d of 3 materials', why, n)) end
  if gearColors then pcall(gearColors, why) end
end
