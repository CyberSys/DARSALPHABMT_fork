-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 12: the walking character - the driver on foot (walking mode)
-- Loaded by lua/ge/extensions/driverArms.lua; all parts share one environment, so a name
-- defined at the top level of one part is visible in all the others.
local abs, min, max, sin, cos, rad, sqrt, pi, floor = math.abs, math.min, math.max, math.sin, math.cos, math.rad, math.sqrt, math.pi, math.floor
local atan2 = math.atan2 or math.atan
local pairs, ipairs, type, tostring, pcall = pairs, ipairs, type, tostring, pcall

-------------------------------------------------------------------------------
-- Walking mode moves a small "unicycle" vehicle around (shown as a snowman). The driver pieces
-- are already props of every vehicle, the unicycle too, so here they're posed as a person on
-- foot: standing, walking and running (a stepping cycle matched to the speed, feet planted on
-- the ground), turning, jumping and landing. The seated driver's own body is reused: the torso
-- is stood upright around the hips, the legs are solved from the hips to the feet on the ground,
-- the arms swing from the shoulders.
--
-- It's used when the unicycle's "Visual Meshes" is "Driver (driverArms)", or (setting
-- "walkerReplace") instead of the snowman - the snowman's meshes are then just faded out.
--
-- Walker frame (jbeam): ball centre at (0,0,0), 0.3 m radius; ref node r1 at z 0.5; camera at
-- z 1.3; the body turns to face where the camera looks. Pose coordinates are the usual ones:
-- x = left, y = back, z = up, from the ref node.
-------------------------------------------------------------------------------
WALK_SLOPE_AIR_FIX = true   -- running up / down a steep slope: the gap the slope leaves under the ball's middle not taken as being in the air
WALK_SLOPE_PROBE = 0.3      -- (the slope traced this far either side of the ground ray, m)
WALK_AHEAD_D = 0.5          -- (the ground ahead looked at this far on, the way he's going, m)
WALK_STEP_MIN, WALK_STEP_MAX = 0.05, 0.45   -- the ground ahead this much higher than the slope he's on (m): a step up
WALK_GROUND_ON_BALL = true  -- on the ground: his ground no lower than his ball's bottom (stairs, slopes)
WALK_STEP_GRACE = 0.35      -- stepping up: off the ground this soon after a step was ahead isn't the air (s)
WALK_SLOPE_EDGE = 3.0       -- (one side rising / falling more than this per m: an edge or a wall there, not slope - 72 deg)
WALK_BALL_R = 0.36          -- (the walker's ball's radius, m)
WALK_SLOPE_UP_VZ = 7.0      -- rising this fast with the ball touching and its bottom on the slope: still running up it (was 4 - a sprint up 45 deg rises 4.1)
WALK_GROUND = -0.8          -- ground below the ref node (ball bottom), when not measured
WALK_BALL_AIR_CHECK = true  -- about to call him in the air (the ground far under the ref node): the ball's nodes checked first
WALK_HOP_AIR_T = 0.3       -- off the ground with no jump: the air pose only if he'll be up longer than this (s) ...
WALK_HOP_HOLD = 0.15       -- ... or has been up this long already (s)
WALK_HOP_AIR_T_UP = 0.45   -- ... kicked up off something with no jump: this long, both (s)
WALK_HOP_MAX_H = 0.6       -- ... or the ground's further down than this (m)
WALK_GROUND_CHK_T = 0.1     -- feet a little off the ground, standing: the ball's nodes checked this often (s)
WALK_EYE = vec3(0, 0, 0.8)  -- the walker's own first-person camera, from the ref node
walkers = {}                -- vid -> gait state
walkerCrouch = {}           -- vid -> crouching (reported by the walker's player controller)

-- the walker's crouch key (vehicle side: driverArmsSender wraps the player controller's crouch)
function M.onWalkerCrouch(vid, on) walkerCrouch[vid] = on == true end
walkerContact = {}          -- vid -> the walker's ball touching something (ground, a car, a prop)
function M.onWalkerContact(vid, on) walkerContact[vid] = on == true end
walkerInput = {}            -- vid -> {x (right), y (forward)}: the walking keys (reported by the walker)
-- (the keys you press; while DARS walks him to a car's door (19_car) the walk input is its own - your keys kept here)
walkerKeys = walkerKeys or {}
carAutoIn = carAutoIn or {}
function M.onWalkerInput(vid, x, y)
  local k = { x = tonumber(x) or 0, y = tonumber(y) or 0 }
  walkerKeys[vid] = k
  if not carAutoIn[vid] then walkerInput[vid] = k end
end

local function nz(v) local l = v:length(); return l > 1e-9 and v * (1 / l) or v end

-- is this the walking unicycle, and does it get the driver?
function walkerKind(veh)
  local okJ, jb = pcall(function() return veh:getJBeamFilename() end)
  if not okJ or tostring(jb):lower() ~= 'unicycle' then return nil end
  local part
  pcall(function()
    local vd = core_vehicle_manager.getVehicleData(veh:getId())
    local cfgP = vd and vd.config
    part = cfgP and cfgP.parts and cfgP.parts.unicycle_meshes
    if not part and cfgP and cfgP.partsTree and cfgP.partsTree.children and cfgP.partsTree.children.unicycle_meshes then
      part = cfgP.partsTree.children.unicycle_meshes.chosenPartName
    end
  end)
  -- (only with "Driver (driverArms)" as the walker's Visual Meshes part: any other - the beamling,
  -- the snowman, the debug meshes - is the game's own walker, untouched)
  if part == 'unicycle_driverArms' then return 'driver' end
  return 'snowman'
end

-- how far the AC seated torso leans back (deg): hips -> shoulders, mid steering frame
function walkerStandRecline(anim)
  if anim._standRecl then return anim._standRecl end
  local s = anim.steer[floor((anim.frames - 1) / 2) + 1]
  local shy, shz = (s.L.sh[2] + s.R.sh[2]) * 0.5, (s.L.sh[3] + s.R.sh[3]) * 0.5
  local hy, hz = (anim.legs.L.hip[2] + anim.legs.R.hip[2]) * 0.5, (anim.legs.L.hip[3] + anim.legs.R.hip[3]) * 0.5
  anim._standRecl = -math.deg(atan2(shy - hy, shz - hz))
  return anim._standRecl
end

-- a foot standing flat on the ground (ball of the foot at P), toes along fwd
local function footOnGround(Ld, P, fwd, pitch)
  local N = vec3(0, 0, 1)
  local f = footOnSurface(vec3, Ld, P, N, 0)
  -- turn it to face fwd (footOnSurface points the toes along -y)
  local yaw = atan2(-fwd.x, -fwd.y)                      -- 0 = straight ahead (-y)
  if abs(yaw) > 1e-4 then
    local function R(v) return rotAround(v, N, -yaw) end
    local A = P + R(f.ankle - P)
    f = { ankle = A, ball = P, fx = R(f.fx), fy = R(f.fy), fz = R(f.fz), N = N, d = R(f.d) }
  end
  if pitch and abs(pitch) > 1e-4 then
    -- toes down (+) / up (-), around the ball of the foot
    local ax = nz(f.fy)
    local function R(v) return rotAround(v, ax, pitch) end
    f = { ankle = P + R(f.ankle - P), ball = P, fx = R(f.fx), fy = R(f.fy), fz = R(f.fz), N = N, d = f.d }
  end
  return f
end

-- Builds the whole pose. g: gait / body state (see walkerFrame). Returns a pose for updateProps.
function walkerPose(anim, g)
  local legsD = anim.legs
  local hipMid = (v3(legsD.L.hip) + v3(legsD.R.hip)) * 0.5
  local H = g.hip                                          -- where the hip centre goes
  local wc = H - hipMid                                    -- (the baked body hangs off this point)
  local wf = { wc = wc, n = vec3(0, 0.966, 0.259), u = vec3(0, -0.259, 0.966), l = vec3(1, 0, 0), R = 0.19 }
  local c = g.cfg
  -- the torso: stood upright (+ lean forward), twisted and swayed with the steps
  dynTorso.recline = walkerStandRecline(anim) - (g.lean or 0)
  dynTorso.lean = g.sideLean or 0
  dynTorso.twist = g.twist or 0
  dynTorso.dx, dynTorso.dy, dynTorso.dz = 0, 0, 0
  local X = torsoXform(anim, wc, vec3(0, 0, 0), c)
  -- arms: hands wherever the swing puts them (the crash path: free hands, the hand turns with
  -- the forearm), elbows bending back
  local s = anim.steer[floor((anim.frames - 1) / 2) + 1]
  local wrists, poles = {}, {}
  for i, side in ipairs({ 'L', 'R' }) do
    local sgn = (i == 1) and 1 or -1
    local S = X.P(wc + v3(s[side].sh))
    local lens = anim.armLength[side]
    local reach = (lens[1] + lens[2])
    local sw = g.armSwing and g.armSwing[i] or 0              -- + = hand forward
    local bend = g.armBend or 0                               -- 0 hanging straight .. 1 elbow at 90 deg
    local down = reach * (0.96 - 0.38 * bend)
    local fwd = sw * (0.55 + 0.45 * bend) - 0.04 + 0.16 * bend
    local W = S + vec3(sgn * (0.035 + 0.03 * bend) - sgn * abs(sw) * 0.04, -fwd, -down)
    if g.armsUp and g.armsUp > 0 then                         -- in the air: arms out for balance
      W = W + (vec3(sgn * 0.18, -0.05, reach * 0.55) - (W - S)) * g.armsUp * 0.5
    end
    wrists[i] = W
    poles[i] = vec3(sgn * 0.35, 1, -0.15)                     -- elbows back and a little out
  end
  local crash = { w = 1, wrist = wrists, pole = poles }
  local pose = buildPoseAC(vec3, anim, H + vec3(0, 0, 0.6), vec3(0, 0, 0), 0, nil, false, c, wf, nil, nil, crash)
  -- legs: hips on the torso, feet where the steps put them
  pose.body = torsoFrames(X, wc, vec3(0, 0, 0))
  pose.legs = {}
  for i, side in ipairs({ 'L', 'R' }) do
    local Ld = legsD[side]
    local hp = X.PL(wc + v3(Ld.hip))
    local ft = g.feet[i]
    local pole = nz(vec3((i == 1) and 0.12 or -0.12, -1, 0.15))  -- knees forward (a touch out)
    local S2, K, A = solveArm(vec3, hp, ft.ankle, Ld.lens[1], Ld.lens[2], pole, (i == 1) and 1 or -1, 0.015)
    local d = A - ft.ankle
    pose.legs[i] = { hip = S2, knee = K, ankle = A, ball = ft.ball + d, fx = ft.fx, fy = ft.fy, fz = ft.fz, pole = pole }
  end
  -- head: level (the torso's stand-up turn taken back out), chin up a little - the seated
  -- driver's head looks down at the road
  if anim.head and anim.head.pivot then
    local yaw, pitch = rad(g.lookYaw or 0), rad(-12 + (g.lookPitch or 0))
    local cRec, cLean = rad(dynTorso.recline or 0), -rad(dynTorso.lean or 0)
    local function Hh(v)
      v = rotAround(rotAround(v, vec3(1, 0, 0), pitch), vec3(0, 0, 1), yaw)
      v = rotAround(rotAround(v, vec3(0, 1, 0), cLean), vec3(1, 0, 0), cRec)
      return X.R(v)
    end
    pose.head = { o = X.P(wc + v3(anim.head.pivot)), x = Hh(vec3(1, 0, 0)), y = Hh(vec3(0, 1, 0)), z = Hh(vec3(0, 0, 1)) }
  end
  return pose
end

-- standing height of the hips above the ground (leg straight, foot flat)
function walkerHipHeight(anim)
  if anim._hipH then return anim._hipH end
  local Ld = anim.legs.L
  local f = footOnGround(Ld, vec3(0, 0, 0), vec3(0, -1, 0))
  anim._ankleH = f.ankle.z
  anim._hipH = f.ankle.z + (Ld.lens[1] + Ld.lens[2]) * 0.985
  return anim._hipH
end

-- the gait state -> body / feet targets (w: phase, v, air time, landing, ground height, turn rate)
function walkerGait(anim, w, dt, air)
  local spd = w.v:length()
  -- gait: a stepping cycle whose stride matches the speed
  local run = smooth(clampN((spd - 2.6) / 1.4, 0, 1))
  local moving = clampN(spd / 0.35, 0, 1)
  local turning = clampN(abs(w.turn) / 1.5, 0, 1) * (1 - moving)
  local stepping = max(moving, turning)
  local freq = (0.9 + 0.13 * spd) * (1 - run) + (1.35 + 0.05 * spd) * run   -- cycles per second
  if stepping > 0.01 and not air and dt > 0 then w.phase = (w.phase + dt * freq) % 1 end
  local beta = 0.62 * (1 - run) + 0.38 * run                     -- share of the cycle a foot is down
  local dir = spd > 0.15 and nz(w.v) or vec3(0, -1, 0)
  local sweep = min(1.6, spd * beta / max(freq, 0.1))            -- how far a planted foot travels back
  local liftH = (0.09 + 0.09 * run) * stepping
  local hipH = walkerHipHeight(anim)
  local feet = {}
  local hipCentre = vec3(0, 0.03, 0)
  for i, side in ipairs({ 'L', 'R' }) do
    local Ld = anim.legs[side]
    local ph = (w.phase + ((i == 2) and 0.5 or 0)) % 1
    local s, lift, pitch = 0, 0, 0
    if ph < beta then
      s = 0.5 - ph / beta
      pitch = rad(-8) * (1 - ph / beta) * stepping + rad(10) * (ph / beta) * stepping   -- heel strike .. toe off
    else
      local u = (ph - beta) / (1 - beta)
      s = -0.5 + smooth(u)
      lift = sin(pi * u) * liftH
      pitch = rad(25) * sin(pi * u) * stepping
    end
    if turning > 0 and moving < 0.5 then lift = lift * (0.6 + 0.4 * moving) end
    local hipX = Ld.hip[1] * 1.15
    local rest = vec3(hipX, hipCentre.y - 0.07, w.groundZ)
    local P = rest + dir * (s * sweep * moving) + vec3(0, 0, lift)
    if air then                                                 -- tucked up under him in the air
      P = vec3(hipX, hipCentre.y - 0.12 - 0.08 * ((i == 1) and 1 or 0), WALK_GROUND + 0.28 + ((i == 1) and 0.06 or 0))
      pitch = rad(25)
    end
    feet[i] = footOnGround(Ld, P, (spd > 0.4 and dir.y < 0.2) and dir or vec3(0, -1, 0), pitch)
  end
  -- hips: standing height, bob with the steps, sag on landing / running
  local bob = (0.022 * (1 - run) + 0.035 * run) * moving
  local stepWave = cos(4 * pi * (w.phase - beta * 0.5))
  local hz = w.groundZ + hipH - 0.02 - bob * (run > 0.5 and (1 + stepWave) * 0.5 or (1 - stepWave) * 0.5) - 0.05 * run - 0.12 * w.land
  if air then hz = WALK_GROUND + hipH - 0.02 + 0.05 end
  local sway = 0.018 * moving * (1 - run) * sin(2 * pi * w.phase)
  local g = {
    cfg = walkerCfg(),
    hip = vec3(hipCentre.x + sway, hipCentre.y, hz),
    feet = feet,
    lean = -2.5 + 5 * moving + 9 * run + 6 * w.land,
    sideLean = -clampN(w.turn * spd * 1.2, -8, 8),
    twist = 6 * moving * sin(2 * pi * w.phase) * (1 - 0.3 * run),
    armSwing = { 0.22 * moving * (1 - run * 0.2) * sin(2 * pi * w.phase), -0.22 * moving * (1 - run * 0.2) * sin(2 * pi * w.phase) },
    armBend = 0.15 * moving + 0.75 * run,
    armsUp = air and 1 or 0,
    lookYaw = 0,
  }
  return g
end

-------------------------------------------------------------------------------
-- Motion clips: idle, walk, jog, run (loops) and a jump, baked from motion-capture files into
-- driverArms_data/clips/walk_clips.json (tools: see README). Each frame holds, in the walker's
-- axes and in leg / arm lengths: hip centre, pelvis and chest directions, the head's turn, and
-- per side the ankle and knee (from the hip joint), the ankle's height, the foot's turn, and the
-- wrist and elbow (from the shoulder). They're blended by speed, played at the rate that keeps
-- the planted foot still on the ground, and put onto the driver's own body: the pelvis and chest
-- turned to the clip's (the torso bends at the waist), legs and arms solved to the clip's feet
-- and hands.
-------------------------------------------------------------------------------
local CF = { {'h', 3}, {'p', 6}, {'c', 6}, {'hd', 6},
             {'aL', 3}, {'azL', 1}, {'bzL', 1}, {'kL', 3}, {'fL', 6}, {'wL', 3}, {'eL', 3},
             {'aR', 3}, {'azR', 1}, {'bzR', 1}, {'kR', 3}, {'fR', 6}, {'wR', 3}, {'eR', 3} }
local CO, CN = {}, 0
for _, f in ipairs(CF) do CO[f[1]] = CN; CN = CN + f[2] end
local clipsCache

function walkClips()
  if clipsCache ~= nil then return clipsCache or nil end
  clipsCache = false
  local okR, d = pcall(jsonReadFile, DATA_DIR .. 'clips/walk_clips.json')
  if not (okR and d and d.clips) then
    log('W', logTag, 'No walking clips (' .. DATA_DIR .. 'clips/walk_clips.json) - using the built-in steps')
    return nil
  end
  local out = {}
  for name, c in pairs(d.clips) do
    local fr = {}
    for i, f in ipairs(c.frames or {}) do
      local a = {}
      for _, fd in ipairs(CF) do
        local v, o = f[fd[1]], CO[fd[1]]
        if type(v) == 'number' then a[o + 1] = v
        else for k = 1, fd[2] do a[o + k] = (v and v[k]) or 0 end end
      end
      fr[i] = a
    end
    local mean = {}
    for k = 1, CN do mean[k] = 0 end
    for _, a in ipairs(fr) do for k = 1, CN do mean[k] = mean[k] + a[k] / #fr end end
    local fps = c.fps or 30
    out[name] = { n = #fr, fps = fps, loop = c.loop, frames = fr, mean = mean, speed = c.speed, strikeL = c.strikeL or 0,
                  stride = c.speed and (c.speed * #fr / fps), takeoff = c.takeoff, land = c.land, apex = c.apex,
                  settled = c.settled, down = c.down, up = c.up, yaw = c.yaw }
  end
  if not (out.idle and out.walk) then return nil end
  clipsCache = out
  return out
end
function walkClipsReset() clipsCache = nil end

-- groups of the sample for mirroring / turning (see clipXform)
local VEC = { 'h', 'aL', 'kL', 'wL', 'eL', 'aR', 'kR', 'wR', 'eR' }          -- positions / directions
local PAIRS = { { 'aL', 'aR' }, { 'kL', 'kR' }, { 'wL', 'wR' }, { 'eL', 'eR' }, { 'fL', 'fR' }, { 'azL', 'azR' }, { 'bzL', 'bzR' } }
local tmpS = {}
-- mirror (left <-> right) and / or turn (rad, about the vertical) a sampled frame in place
local function clipXform(T, mir, yaw)
  if mir then
    for _, pr in ipairs(PAIRS) do
      local oa, ob, nn = CO[pr[1]], CO[pr[2]], 0
      for _, fd in ipairs(CF) do if fd[1] == pr[1] then nn = fd[2] end end
      for k = 1, nn do T[oa + k], T[ob + k] = T[ob + k], T[oa + k] end
    end
    for _, nm in ipairs(VEC) do T[CO[nm] + 1] = -T[CO[nm] + 1] end
    for _, nm in ipairs({ 'p', 'c' }) do                         -- frame: up (mirrored), left (mirrored, flipped)
      local o = CO[nm]
      T[o + 1] = -T[o + 1]
      T[o + 5], T[o + 6] = -T[o + 5], -T[o + 6]
    end
    for _, nm in ipairs({ 'hd', 'fL', 'fR' }) do                 -- turn M D M: columns (-M c1, M c2)
      local o = CO[nm]
      T[o + 2], T[o + 3] = -T[o + 2], -T[o + 3]
      T[o + 4] = -T[o + 4]
    end
  end
  if yaw and yaw ~= 0 then
    local c, sn = cos(yaw), sin(yaw)
    local function rot(o)
      local x, y = T[o + 1], T[o + 2]
      T[o + 1], T[o + 2] = x * c - y * sn, x * sn + y * c
    end
    for _, nm in ipairs(VEC) do rot(CO[nm]) end
    for _, nm in ipairs({ 'p', 'c', 'hd', 'fL', 'fR' }) do rot(CO[nm]); rot(CO[nm] + 3) end
  end
end

-- adds weight w of clip at (fractional) frame f into acc; am: the ankle offsets' cycle mean;
-- mir / yaw: mirrored / turned (the turn clip)
local AL, AR = CO.aL, CO.aR
local function clipAdd(acc, am, clip, f, w, mir, yaw)
  if not clip or w <= 1e-4 then return end
  local n = clip.n
  local i0 = floor(f); local t = f - i0
  local a, b
  if clip.loop then
    i0 = i0 % n
    a, b = clip.frames[i0 + 1], clip.frames[(i0 + 1) % n + 1]
  else
    if i0 >= n - 1 then i0, t = n - 1, 0 elseif i0 < 0 then i0, t = 0, 0 end
    a, b = clip.frames[i0 + 1], clip.frames[min(i0 + 2, n)]
  end
  local T = tmpS
  for k = 1, CN do T[k] = a[k] + (b[k] - a[k]) * t end
  if mir or (yaw and yaw ~= 0) then clipXform(T, mir, yaw) end
  for k = 1, CN do acc[k] = acc[k] + T[k] * w end
  -- moving clips: steps turn toward the walking direction around the cycle's mean foot spot;
  -- standing / jumping / turning: no mean (the feet stay where they are)
  local m = (clip.loop and clip.speed) and clip.mean or nil
  for k = 1, 3 do
    am[k] = am[k] + (m and m[AL + k] or T[AL + k]) * w
    am[3 + k] = am[3 + k] + (m and m[AR + k] or T[AR + k]) * w
  end
end

local function vAt(S, o) return vec3(S[o + 1], S[o + 2], S[o + 3]) end
local function frameUL(u, l)
  u = nz(u); l = nz(l - u * l:dot(u))
  return { l = l, b = u:cross(l), u = u }
end
-- rotation taking bind frame B onto target frame T (columns: where x, y, z go)
local function frameRot(B, T)
  return { T.l * B.l.x + T.b * B.b.x + T.u * B.u.x, T.l * B.l.y + T.b * B.b.y + T.u * B.u.y, T.l * B.l.z + T.b * B.b.z + T.u * B.u.z }
end
local function matApply(Mx, v) return Mx[1] * v.x + Mx[2] * v.y + Mx[3] * v.z end
local function matT(Mx, v) return vec3(Mx[1]:dot(v), Mx[2]:dot(v), Mx[3]:dot(v)) end
local function colsRot(c1, c2)                     -- two stored columns -> a rotation
  c1 = nz(c1); c2 = nz(c2 - c1 * c2:dot(c1))
  return { c1, c2, (c1:cross(c2)) }
end

-- the driver's own body, measured once: segment frames (seated bind), limb lengths, flat feet
function walkerBind(anim)
  if anim._wb then return anim._wb end
  local legs = anim.legs
  local hl, hr = v3(legs.L.hip), v3(legs.R.hip)
  local hm = (hl + hr) * 0.5
  local wj = anim.waist and v3(anim.waist) or (hm + vec3(0, 0.2, 0.2))
  local s = anim.steer[floor((anim.frames - 1) / 2) + 1]
  local sl, sr = v3(s.L.sh), v3(s.R.sh)
  local nk = (anim.head and anim.head.neck) and v3(anim.head.neck) or (sl + sr) * 0.5
  local B = {
    L = frameUL(wj - hm, hl - hr), C = frameUL(nk - wj, sl - sr), hm = hm,
    leg = (legs.L.lens[1] + legs.L.lens[2] + legs.R.lens[1] + legs.R.lens[2]) * 0.5,
    arm = (anim.armLength.L[1] + anim.armLength.L[2] + anim.armLength.R[1] + anim.armLength.R[2]) * 0.5,
    foot = {},
  }
  for i, side in ipairs({ 'L', 'R' }) do
    local f = footOnGround(legs[side], vec3(0, 0, 0), vec3(0, -1, 0))
    B.foot[i] = { fx = f.fx, fy = f.fy, fz = f.fz, ball = f.ball - f.ankle, ankleH = f.ankle.z, ballH = f.ball.z }
  end
  B.ankleH = (B.foot[1].ankleH + B.foot[2].ankleH) * 0.5
  anim._wb = B
  return B
end

local function wrapPi(a)
  if a > pi then return a - 2 * pi elseif a < -pi then return a + 2 * pi end
  return a
end

-- Updates the clip timing (w: walker state) and returns the blend: list of {clip, frame, weight,
-- mirror, yaw}, whether it's an airborne pose, the step turn (rad) for the walking direction,
-- and whether the feet should hold still on the ground (turning on the spot).
function walkerClipBlend(C, B, w, dt, air, vz)
  local Lo = B.leg
  local spd = w.v:length()
  local vl = spd / Lo                                            -- legs per second
  -- direction: forwards, sideways (steps turned) or backwards (played in reverse)
  local back = false
  if spd > 0.25 then
    local a = atan2(w.v.x, -w.v.y)                               -- 0 = forwards (-y), + = to the left
    if abs(a) > rad(110) then back = true; a = wrapPi(a - pi) end
    w.ang = w.ang or 0
    w.ang = w.ang + wrapPi(a - w.ang) * min(1, dt * 8)
    w.back = back
  else
    w.ang = (w.ang or 0) * max(0, 1 - dt * 4)
    back = w.back and spd > 0.1 or false
  end
  -- locomotion: standing -> walk -> run by speed (turning on the spot: small steps)
  local ve = max(vl, (vl < 0.4) and min(abs(w.turn) * 0.3, 0.9) or 0)
  local wk, rn = C.walk, C.run or C.walk
  local list, stride = {}, 0
  local idleW = 0
  local function add(clip, wt)
    if wt > 1e-4 then list[#list + 1] = { clip, wt }; if clip.stride then stride = stride + clip.stride * wt end end
  end
  if ve < 0.04 then idleW = 1
  elseif ve <= wk.speed then
    local t = clampN(ve / (0.6 * wk.speed), 0, 1)
    idleW = 1 - t; add(wk, t)
  elseif ve <= rn.speed and rn ~= wk then
    local t = smooth(clampN((ve - wk.speed) / max(rn.speed - wk.speed, 1e-3), 0, 1))
    add(wk, 1 - t); add(rn, t)
  else add(rn, 1) end
  -- the step cycle: one shared phase (0 = left foot down), at the rate that keeps the planted
  -- foot still
  if stride > 1e-3 and not air and dt > 0 then
    local f = min(ve / stride, 2.6)
    w.phase = (w.phase + (back and -1 or 1) * f * dt) % 1
  end
  w.idleT = ((w.idleT or 0) + dt) % max(C.idle.n / C.idle.fps, 1)
  w.breathT = (w.breathT or 0) + dt
  local out = {}
  for _, e in ipairs(list) do
    local clip = e[1]
    out[#out + 1] = { clip, ((w.phase + clip.strikeL) % 1) * clip.n, e[2] }
  end
  if idleW > 0 then out[#out + 1] = { C.idle, w.idleT * C.idle.fps, idleW, idle = true } end
  local function over(clip, f, wt, mir, yaw)                    -- a clip on top of what's there
    if wt <= 1e-4 then return end
    for _, e in ipairs(out) do e[3] = e[3] * (1 - wt) end
    out[#out + 1] = { clip, f, wt, mir, yaw }
  end
  local hold = false

  -- crouch (the walker's crouch key): the crouch-to-stand clip, played back down / forward up;
  -- walking crouched mixes it with the steps
  local Cr = C.crouch
  if Cr then
    local up, n = Cr.up or (Cr.n - 1), Cr.n
    w.cf = w.cf or (n - 1)
    local target = w.crouch and (Cr.down or 0) or (n - 1)
    if w.cf > target then                                         -- going down: quick (the ball deflates at once)
      if w.cf > up then w.cf = up end
      w.cf = max(target, w.cf - dt * Cr.fps * 3)
    elseif w.cf < target then                                     -- standing up
      w.cf = min(target, w.cf + dt * Cr.fps * 1.6)
      if w.cf >= up then w.cf = n - 1 end
    end
    local wc = (w.cf >= n - 1) and 0 or 1
    if wc > 0 and not air then
      local moving = clampN(spd / 0.6, 0, 1)
      over(Cr, w.cf, wc * (1 - 0.45 * moving))
    end
  end

  -- turning: the body keeps facing where it was while the walker turns, and catches up
  -- (quickly - small turns just lag a little); whipping round (more than ~100 degrees) plays the
  -- 180 turn from the old facing to the new one instead (mirrored for turning the other way).
  -- bodyYaw: the body's turn against the walker (rad, + = to the left)
  local bodyYaw
  w.lagYaw = wrapPi((w.lagYaw or 0) + (w.dyaw or 0))
  local Tn = C.turn
  local tc = w.tc
  if tc then tc.delta = tc.delta + (w.dyaw or 0) end
  if Tn and Tn.yaw and not tc and abs(w.lagYaw) > rad(100) and spd < 2.6 and not air and not w.crouch then
    tc = { f = 0, delta = w.lagYaw }
    w.tc = tc
  end
  if tc then
    tc.f = tc.f + dt * Tn.fps * clampN(abs(tc.delta) / pi, 0.7, 1.15)
    if tc.f >= Tn.n - 1 or air then
      w.tc = nil; w.lagYaw = 0
    else
      -- the clip turns clockwise (yaw 0 -> -180); our yaw + is clockwise
      local mir = tc.delta < 0
      local yEnd = Tn.yaw[Tn.n] or -180
      local i0 = floor(tc.f); local t = tc.f - i0
      local yf = (Tn.yaw[i0 + 1] or 0) + ((Tn.yaw[min(i0 + 2, Tn.n)] or 0) - (Tn.yaw[i0 + 1] or 0)) * t
      local prog = clampN(yf / yEnd, 0, 1)
      bodyYaw = tc.delta * (1 - prog)
      w.lagYaw = bodyYaw
      local wt = 1 - smooth(clampN((tc.f - (Tn.n - 8)) / 7, 0, 1))
      over(Tn, tc.f, wt, mir)
      hold = true
    end
  end
  if not bodyYaw then
    local rate = 7 * dt
    if abs(w.lagYaw) <= rate then w.lagYaw = 0 else w.lagYaw = w.lagYaw - (w.lagYaw > 0 and rate or -rate) end
    bodyYaw = w.lagYaw
  end

  -- jump: take-off -> in the air (held while falling) -> landing (knees take it) -> back to walking
  local J = C.jump
  local airborne = false
  if J then
    local jw = w.jump
    if air and not jw then
      jw = { f = (vz or 0) > 0.8 and J.takeoff or (J.apex + 3), air = true }
      w.jump = jw
    end
    if jw then
      local holdF = J.land - 3
      if air then
        jw.air = true
        jw.airT = (jw.airT or 0) + dt
        jw.f = min(jw.f + dt * J.fps, holdF)
      else
        if jw.air then jw.air = false; jw.f = max(jw.f, J.land); jw.t0 = jw.f end
        jw.f = jw.f + dt * J.fps
      end
      local wj = 1
      if not jw.air then
        local len = (spd > 0.5) and 8 or min(24, (J.settled or (J.land + 24)) - J.land)   -- frames to settle back
        wj = 1 - smooth(clampN((jw.f - (jw.t0 or J.land)) / len, 0, 1))
        -- a small hop lands lightly; a long fall takes the full crouch
        wj = wj * clampN(0.25 + (jw.airT or 0) * 1.1, 0.25, 1)
        if wj <= 0.001 or jw.f >= J.n - 1 or jw.f - (jw.t0 or J.land) >= len then w.jump = nil; wj = 0 end
      end
      if wj > 0 then
        over(J, jw.f, wj)
        airborne = jw.air
      end
    end
  end
  return out, airborne, w.ang or 0, hold, bodyYaw
end

-- the pose from a blend (see walkerClipBlend). g: { groundZ, airborne, ang, lookYaw, lookPitch }
function walkerClipPose(anim, C, blend, g)
  local B = walkerBind(anim)
  local Lo, Ar = B.leg, B.arm
  local S, am = {}, { 0, 0, 0, 0, 0, 0 }
  for k = 1, CN do S[k] = 0 end
  local wsum = 0
  local idleW = 0
  for _, e in ipairs(blend) do
    clipAdd(S, am, e[1], e[2], e[3], e[4], e[5]); wsum = wsum + e[3]
    if e.idle then idleW = idleW + e[3] end
  end
  if wsum > 1e-6 and abs(wsum - 1) > 1e-6 then
    for k = 1, CN do S[k] = S[k] / wsum end
    for k = 1, 6 do am[k] = am[k] / wsum end
    idleW = idleW / wsum
  end
  -- the body's turn against the walker (lagging behind a turn / the 180 turn)
  if g.bodyYaw and abs(g.bodyYaw) > 1e-4 then
    clipXform(S, false, g.bodyYaw)
    local c0, s0 = cos(g.bodyYaw), sin(g.bodyYaw)
    for k = 0, 3, 3 do
      local x, y = am[k + 1], am[k + 2]
      am[k + 1], am[k + 2] = x * c0 - y * s0, x * s0 + y * c0
    end
  end
  -- standing still: breathing (the chest rises a little, the hips settle)
  if idleW > 0 and g.breath then
    local b = sin(2 * pi * g.breath / 4.2) * idleW
    S[CO.h + 3] = S[CO.h + 3] + 0.004 * b
    S[CO.c + 2] = S[CO.c + 2] + 0.012 * b
    S[CO.wL + 1] = S[CO.wL + 1] + 0.006 * b; S[CO.wR + 1] = S[CO.wR + 1] - 0.006 * b
  end
  local c = walkerCfg()
  local ang = g.ang or 0
  local ca, sa = cos(ang), sin(ang)
  local function turnH(v) return vec3(v.x * ca - v.y * sa, v.x * sa + v.y * ca, v.z) end
  local footYaw = clampN(ang * 0.35, -0.45, 0.45)
  local cy, sy = cos(footYaw), sin(footYaw)
  local function yawF(v) return vec3(v.x * cy - v.y * sy, v.x * sy + v.y * cy, v.z) end
  -- hips: from the clip (height above the ground); in the air: standing height under the walker
  local standH = C.idle.mean[CO.h + 3]
  local hx, hy = S[CO.h + 1] * Lo, S[CO.h + 2] * Lo
  local hz = g.airborne and (WALK_GROUND + B.ankleH + standH * Lo) or (g.groundZ + B.ankleH + S[CO.h + 3] * Lo)
  -- pelvis and chest: turned to the clip's (relative to the seated body's own segments)
  dynTorso.recline, dynTorso.lean, dynTorso.twist, dynTorso.dx, dynTorso.dy, dynTorso.dz = 0, 0, 0, 0, 0, 0
  local ML = frameRot(B.L, frameUL(vAt(S, CO.p), vAt(S, CO.p + 3)))
  local MC = frameRot(B.C, frameUL(vAt(S, CO.c), vAt(S, CO.c + 3)))
  dynTorso.M, dynChest.M = ML, MC
  local legsD = anim.legs
  -- feet: ankle offsets from the hip joints (steps turned to the walking direction), the
  -- planted foot on the ground
  local ankles = {}
  for i, side in ipairs({ 'L', 'R' }) do
    local a = vAt(S, CO['a' .. side])
    local mean = vec3(am[(i - 1) * 3 + 1], am[(i - 1) * 3 + 2], am[(i - 1) * 3 + 3])
    local d = a - mean
    ankles[i] = { off = (mean + turnH(d)) * Lo, z = S[CO['az' .. side] + 1] * Lo, bz = S[CO['bz' .. side] + 1] * Lo }
  end
  -- the feet's turn (from the clip) - needed for where the ball of the foot is
  for i, side in ipairs({ 'L', 'R' }) do
    local Rf = colsRot(vAt(S, CO['f' .. side]), vAt(S, CO['f' .. side] + 3))
    local F0 = B.foot[i]
    local bo = yawF(matApply(Rf, F0.ball))
    ankles[i].Rf = Rf
    ankles[i].ballOff = bo
  end
  local H, X, wc
  local locks = g.lock
  for pass = 1, 2 do
    H = vec3(hx, hy, hz)
    wc = H - B.hm
    X = torsoXform(anim, wc, vec3(0, 0, 0), c)
    -- legs too short for where the clip puts the feet (our proportions differ): lower the hips
    local drop = 0
    for i, side in ipairs({ 'L', 'R' }) do
      local J = X.PL(wc + v3(legsD[side].hip))
      local A = J + ankles[i].off
      -- on the ground: the ball of the foot as high as the clip's (his heel / ankle sits
      -- differently from the clip's, so the foot is placed by its ball; flat: same as standing)
      if not g.airborne then A = vec3(A.x, A.y, g.groundZ + B.foot[i].ballH + ankles[i].bz - ankles[i].ballOff.z) end
      -- foot lock: while the clip's foot is down, the ball of the foot stays put on the ground
      -- (carried back as the walker moves / turns), so it doesn't slide; the correction eases
      -- out over the step
      if locks and pass == 1 then
        local Lk = locks[i] or { off = vec3(0, 0, 0) }
        locks[i] = Lk
        local ball = A + ankles[i].ballOff
        local down = (not g.airborne) and (ball.z - g.groundZ) < 0.03 and (g.moving or 0) > 0.05
        if down then
          if not Lk.p then Lk.p = vec3(ball.x, ball.y, 0)
          else
            local mv = (g.v or vec3(0, 0, 0)) * (g.dt or 0)
            local a = (g.turn or 0) * (g.dt or 0)
            local px, py = Lk.p.x - mv.x, Lk.p.y - mv.y
            Lk.p = vec3(px * cos(a) - py * sin(a), px * sin(a) + py * cos(a), 0)
          end
          local d = vec3(Lk.p.x - ball.x, Lk.p.y - ball.y, 0)
          if d:length() > 0.22 then Lk.p = vec3(ball.x, ball.y, 0); d = vec3(0, 0, 0) end   -- too far: plant again here
          Lk.off = d
        else
          Lk.p = nil
          Lk.off = Lk.off * max(0, 1 - (g.dt or 0) * 9)
        end
        ankles[i].lockOff = Lk.off
      end
      A = A + (ankles[i].lockOff or vec3(0, 0, 0))
      ankles[i].A = A
      local Lmax = (legsD[side].lens[1] + legsD[side].lens[2]) * 0.975
      local need = (A - J):length()
      if need > Lmax then
        local horiz = sqrt(max(0, need * need - (J.z - A.z) ^ 2))
        local vz = sqrt(max(0, Lmax * Lmax - horiz * horiz))
        drop = max(drop, (J.z - A.z) - vz)
      end
    end
    if drop <= 1e-4 or pass == 2 then break end
    hz = hz - drop
  end
  -- arms: wrists and elbows where the clip has them, from the driver's shoulders
  local s = anim.steer[floor((anim.frames - 1) / 2) + 1]
  local wrists, poles = {}, {}
  for i, side in ipairs({ 'L', 'R' }) do
    local Sh = X.P(wc + v3(s[side].sh))
    local Wt = vAt(S, CO['w' .. side]) * Ar
    local Et = vAt(S, CO['e' .. side]) * Ar
    wrists[i] = Sh + Wt
    local dW = nz(Wt)
    local pole = Et - dW * Et:dot(dW)
    if pole:length() < 0.01 then pole = vec3((i == 1) and 0.3 or -0.3, 1, -0.2) end
    poles[i] = matT(MC, nz(pole))                                -- (in the chest's own frame)
  end
  local crash = { w = 1, wrist = wrists, pole = poles }
  local wf = { wc = wc, n = vec3(0, 0.966, 0.259), u = vec3(0, -0.259, 0.966), l = vec3(1, 0, 0), R = 0.19 }
  local pose = buildPoseAC(vec3, anim, H + vec3(0, 0, 0.6), vec3(0, 0, 0), 0, nil, false, c, wf, nil, nil, crash)
  pose.body = torsoFrames(X, wc, vec3(0, 0, 0))
  pose.legs = {}
  for i, side in ipairs({ 'L', 'R' }) do
    local Ld = legsD[side]
    local J = X.PL(wc + v3(Ld.hip))
    local A = ankles[i].A
    local Rf = ankles[i].Rf
    local F0 = B.foot[i]
    local fx, fy = yawF(matApply(Rf, F0.fx)), yawF(matApply(Rf, F0.fy))
    fy = nz(fy - fx * fy:dot(fx))
    local ball = A + ankles[i].ballOff
    local k = vAt(S, CO['k' .. side]) - vAt(S, CO['a' .. side]) * 0.5   -- knee, from the hip-ankle middle
    local pole = nz(yawF(k:length() > 1e-3 and k or vec3(0, -1, 0)))
    local S2, K, Aw = solveArm(vec3, J, A, Ld.lens[1], Ld.lens[2], pole, (i == 1) and 1 or -1, 0.015)
    local d = Aw - A
    pose.legs[i] = { hip = S2, knee = K, ankle = Aw, ball = ball + d, fx = fx, fy = fy, fz = fx:cross(fy), pole = pole }
  end
  -- head: the clip's head turn on the driver's level head (his seated head looks down a little)
  if anim.head and anim.head.pivot then
    local Rh = colsRot(vAt(S, CO.hd), vAt(S, CO.hd + 3))
    local lvl = rad(-12 + (g.lookPitch or 0))
    local function Hh(v) return matApply(Rh, rotAround(v, vec3(1, 0, 0), lvl)) end
    pose.head = { o = X.P(wc + v3(anim.head.pivot)), x = Hh(vec3(1, 0, 0)), y = Hh(vec3(0, 1, 0)), z = Hh(vec3(0, 0, 1)) }
  end
  dynTorso.M, dynChest.M = nil, nil
  return pose
end

-- one frame of the walking character (player context; veh = the unicycle; player = whose player view - multiseat)
function walkerFrame(dt, veh, firstPerson, player)
  local pl = tonumber(player) or darsWalkerPlayer(veh:getId()) or 0
  DARS_CUR_PLAYER = pl
  state.player = pl
  -- on foot you're the walking character (13_bot); without it, the driver walks (older steps)
  local Bd = botData and botData()
  local BC = Bd and botClips()
  local anim = (Bd and BC) and Bd.anim or getAnim(cfg.acAnim)
  if not (anim and anim.mesh and (anim.bot or anim.legs)) then return end
  local vid = veh:getId()
  if state.vid ~= vid or not state.walker then
    state.vid, state.ok, state.walker = vid, false, true
    state.model = 'unicycle'
    -- (this walker's owner: the player walking on it - a passenger riding it is not the owner; 45_seats)
    DARS_WALK_OWNER = DARS_WALK_OWNER or {}
    DARS_WALK_OWNER[vid] = pl
    -- (the walker's own config (model 'unicycle'): its seat list / carry places and on-foot settings)
    if loadConfigFor then
      local okC, cU, hasU, nameU = pcall(loadConfigFor, 'unicycle')
      if okC and type(cU) == 'table' then
        for k in pairs(cfg) do if cU[k] == nil then cfg[k] = nil end end
        for k, v in pairs(cU) do cfg[k] = v end
        state.hasConfig, state.configName = hasU, nameU
        state.cfgSaved = cfgCopy and cfgCopy() or nil
      end
    end
    local vmd = core_vehicle_manager and core_vehicle_manager.getVehicleData(vid)
    local rn = vmd and vmd.vdata and vmd.vdata.refNodes and vmd.vdata.refNodes[0]
    if not rn then return end
    state.refId, state.leftId, state.backId = rn.ref, rn.left, rn.back
    state.camLocal = WALK_EYE
    state.ok = true
    propsReset()
    requestSender(veh)
    walkers[vid] = nil
    log('I', logTag, 'Walking character on the walker (' .. tostring(vid) .. ')')
    if anim.bot and walkPaintsApply then pcall(walkPaintsApply, vid, 'first'); walkPaints.again = { vid = vid, t = 0, i = 1 } end
  end
  -- (back on foot - out of a car: the same walker, not set up again; the game's walking mode has painted it
  -- its own colour meanwhile - ours put back on, now and again a moment later)
  if anim.bot then
    local nowC = os.clock()
    if walkPaints.footC and nowC - walkPaints.footC > 0.5 and walkPaintsApply then
      pcall(walkPaintsApply, vid, true); walkPaints.again = { vid = vid, t = 0, i = 1 }
      log('I', logTag, 'Walker paints: back on foot - put on again')
    end
    walkPaints.footC = nowC
  end
  if anim.bot and walkPaintsCheck then pcall(walkPaintsCheck, vid, dt) end
  state.time = (state.time or 0) + dt
  -- (you on foot as the one skinned model - 30_skindrv: his cut pieces and gear then hidden)
  local skinOn = (anim.bot and skinWalkWanted and skinWalkWanted(vid, pl)) and true or false
  if state.skinOn ~= skinOn then state.skinOn = skinOn; if propsDirty then pcall(propsDirty) end end
  if not pcall(ensureProps, veh, anim) then return end
  if props.stage ~= 'ready' then return end

  -- the walker's frame and motion
  do local tP = perfT(); if climbPreFrame then pcall(climbPreFrame, walkers[vid], dt) end; perfAdd('moving the walker (climbs)', tP) end
  local vpos = vec3(veh:getPositionXYZ())
  local ref = vpos + vec3(veh:getNodePositionXYZ(state.refId))
  local left = vpos + vec3(veh:getNodePositionXYZ(state.leftId))
  local back = vpos + vec3(veh:getNodePositionXYZ(state.backId))
  local L, B, U = basisFrom(ref, left, back)
  local okV, vel = pcall(function() return vec3(veh:getVelocity()) end)
  vel = okV and vel or vec3(0, 0, 0)
  -- (a bad reading - a respawn / teleport spike, or the physics gone wrong - is not a speed: nothing
  -- built on it, a launch least of all)
  if vel.x ~= vel.x or vel.y ~= vel.y or vel.z ~= vel.z or vel:length() > 40 then vel = vec3(0, 0, 0) end
  local vl = vec3(vel:dot(L), vel:dot(B), 0)                     -- along the ground, walker frame
  local w = walkers[vid] or { phase = 0, v = vec3(0, 0, 0), air = 0, land = 0, groundZ = WALK_GROUND, prevYaw = nil, turn = 0 }
  w.player = pl
  walkers[vid] = w
  w.v = w.v + (vl - w.v) * min(1, dt * 8)
  if w.v.x ~= w.v.x or w.v.y ~= w.v.y or w.v:length() > 40 then w.v = vec3(0, 0, 0) end
  local spd = w.v:length()
  -- the ground under him
  local gz = WALK_GROUND
  local okR, hit = pcall(function() return castRayStatic(ref + U * 0.2, U * -1, 10) end)
  local vz = vel:dot(U)
  local air
  -- in the air: leaving the ground (ground dropping away / going up); back down only once the
  -- feet are really near the ground and not still rising (no flicking between the two at the
  -- top of a small hop)
  -- standing on something the ray doesn't see (a car, a container, a prop): the ball touches it
  -- (reported by the walker) or he's simply not falling - level for a moment
  if abs(vz) < 0.35 then w.levelT = (w.levelT or 0) + dt else w.levelT = 0 end
  local touch = walkerContact[vid] == true
  if touch then w.noTouchT = 0 else w.noTouchT = (w.noTouchT or 9) + dt end
  local onThing = (touch and vz < 1.0 and vz > -2.0 and (w.levelT or 0) > 0.03) or (w.levelT or 0) > 0.12
  -- (once on top of something it stays so through the ball's little bumps and lost touches -
  -- only a jump up, or no touch for a moment while dropping, takes him off it)
  if w.onThing and not onThing and vz < 1.2 and (w.noTouchT < 0.25 or vz > -1.0) then onThing = true end
  -- the bottom of the walker's ball below its ref node: as measured standing (else the default)
  local base = w.footOff or WALK_GROUND
  -- (nothing within 10 m: looked for further down once, in the air - a real drop measured, not guessed)
  w.hUnknown = nil
  if not (okR and hit and hit < 10) and w.inAir then
    local okF, far = pcall(castRayStatic, ref + U * 0.2, U * -1, 40)
    if okF and far and far < 40 then okR, hit = true, far else w.hUnknown = true end
  end
  if okR and hit and hit < 40 then
    gz = 0.2 - hit
    w.hAbove = base - gz
    -- (on a steep slope the ray straight down from the ball's middle meets the slope lower than the ball's
    -- bottom touches it - the ball rests on it uphill of that point: by r (1 / cos - 1), 0.15 m at 45 deg,
    -- 0.2 at 50 - and he read as in the air running up it. The slope under him traced beside the ray, that
    -- much taken off)
    if WALK_SLOPE_AIR_FIX and hit < 10 then
      -- (traced either side of him along x and y and taken across both: a step / stair's edge under one ray
      -- averaged out, not read as a steep slope - the old one-sided trace slowed him on stairs and small
      -- bumps. One side far off (a ledge's edge, a wall): that side left out)
      local o = ref + U * 0.2
      local d = WALK_SLOPE_PROBE
      local T = d * WALK_SLOPE_EDGE
      local z0 = -hit
      local function gz_(dx, dy)
        local okR_, t_ = pcall(castRayStatic, o + vec3(dx, dy, 0), U * -1, 10)
        if okR_ and type(t_) == 'number' and t_ < 9.99 then return -t_ end
        return nil
      end
      local function axis(zp, zm)
        local okP, okM = zp and abs(zp - z0) < T, zm and abs(z0 - zm) < T
        if okP and okM then return (zp - zm) / (2 * d) end
        if okP then return (zp - z0) / d end
        if okM then return (z0 - zm) / d end
        return 0
      end
      local gx = axis(gz_(d, 0), gz_(-d, 0))
      local gy = axis(gz_(0, d), gz_(0, -d))
      local sec = math.sqrt(1 + gx * gx + gy * gy)
      local corr = WALK_BALL_R * (sec - 1)
      w.slopeCorr = corr
      w.hAbove = w.hAbove - corr
      w.slopeG = vec3(gx, gy, 0)
      -- (and the ground a little way ahead the way he's going: lower than here - over a crest, down a step -
      -- he's kept on it; higher - a step, a kerb, a bump up - he isn't held down going up on to it)
      local hv = vec3(vel.x, vel.y, 0)
      local hl = hv:length()
      -- (stopped against a step: the way the keys want him to go instead)
      if hl <= 0.5 and moveWanted and w.L and w.B then
        local okM, mx, my = pcall(moveWanted, w)
        if okM and mx and (mx * mx + my * my) > 0.01 then hv = w.L * mx + w.B * my; hv = vec3(hv.x, hv.y, 0); hl = hv:length() end
      end
      w.groundAheadDrop = nil
      if hl > 0.05 then
        local dx_, dy_ = hv.x / hl, hv.y / hl
        local za = gz_(dx_ * WALK_AHEAD_D, dy_ * WALK_AHEAD_D)
        -- (against the slope he's on carried on: a step up above it / the ground falling away below it - not
        -- the slope itself, going up it no step, coming down it no crest)
        if za then w.groundAheadDrop = (z0 + (gx * dx_ + gy * dy_) * WALK_AHEAD_D) - za end
      end
    end
    if w.inAir then air = not (w.hAbove < 0.07 and vz < 0.4)
    elseif (w.sinceLand or 9) < 0.5 and not (w.jump and (w.jump.phase == 'charge' or w.jump.phase == 'push')) then
      -- (just landed: the walker's ball bouncing back up isn't a new hop - only a real one)
      air = w.hAbove > 0.35 and vz > 0.5
    -- (going up a steep slope he's rising fast with his feet on it - its ball touching: not in the air)
    else air = w.hAbove > 0.2 or (vz > 1.2 and w.hAbove > 0.03 and not (touch and w.hAbove < 0.12 and vz < WALK_SLOPE_UP_VZ)) end
    -- (going up stairs / a kerb / a short rise at speed: lifted up on to each step, the ball off the ground a
    -- moment and rising fast - not in the air: the air pose took his feet off the steps. While the ground just
    -- ahead is a step up, and he's no higher over the ground than a step)
    local dr = w.groundAheadDrop
    if dr and dr < -WALK_STEP_MIN and dr > -(WALK_STEP_MAX + 0.1) then w.stepUpT = w.clock or 0 end
    if air and not w.inAir and not w.jump and (w.clock or 0) - (w.stepUpT or -9) < WALK_STEP_GRACE and w.hAbove < WALK_STEP_MAX + 0.05 and vz < WALK_SLOPE_UP_VZ then
      air = false
    end
    -- (the ref node riding higher on the ball than it was measured - its suspension stretched after a
    -- landing / roll / wall run - looked like being in the air: a second landing a moment after the first,
    -- his feet floating meanwhile. The ball's own nodes checked first: its bottom on the ground - he's
    -- on the ground, measured again there and then)
    if air and not w.inAir and WALK_BALL_AIR_CHECK and walkerBall and not w.climb and vz < 1.2
       and not (w.jump and (w.jump.phase == 'charge' or w.jump.phase == 'push')) then
      local okB, bo = pcall(walkerBall, w)
      if okB and bo and abs(bo - gz) < 0.07 then
        if abs(gz - base) > 0.03 then log('I', logTag, string.format('walker ground re-measured: %.2f m below the ref node (was %.2f) - its ball on the ground, not in the air', gz, base)) end
        w.footOff, base = gz, gz
        w.hAbove = 0
        air = false
      end
    end
  else
    gz = w and w.groundZ or WALK_GROUND                              -- nothing static below (a long way down)
    w.hAbove = 10
    air = abs(vz) > 1.0                                             -- in the air only while actually going up / down
  end
  -- (how far below the walker's ref node the bottom of its ball really is: measured standing on
  -- the static ground - climbing places the walker by it)
  -- (fresh / respawned, the default guess off by more than a few cm: standing on the ground looked
  -- like standing on something - his feet held at the guess, off the ground, and never measured.
  -- The ball's own nodes settle it: its bottom on the ray's ground - he's on the ground)
  if okR and hit and hit < 10 and not w.climb and not w.jump and w.hAbove >= 0.04 and w.hAbove < 0.6 and abs(vz) < 0.5 and walkerBall and w.refPos then
    w.groundChkT = (w.groundChkT or 0) + dt
    if w.groundChkT > WALK_GROUND_CHK_T then
      w.groundChkT = 0
      local okB, bo = pcall(walkerBall, w)
      if okB and bo and abs(bo - gz) < 0.07 then
        log('I', logTag, string.format('walker ground re-measured: %.2f m below the ref node (was %.2f) - feet back on the ground', gz, base))
        w.footOff, base = gz, gz
        w.hAbove = 0
        air, onThing, w.onThing, w.inAir = false, false, nil, nil
      end
    end
  end
  if okR and hit and hit < 10 and not air and not w.climb and w.hAbove < 0.07 and abs(vz) < 0.5 then
    w.footOff = clampN((w.footOff or gz) + (gz - (w.footOff or gz)) * min(1, dt * 4), -1.2, -0.4)
    -- (and the ball measured from its own nodes the same way - climbs check theirs against it)
    w.ballT = (w.ballT or 0) + dt
    if w.ballT > 0.25 and walkerBall and walkerCrouch[vid] ~= true and abs(vz) < 0.2 then   -- (not crouched: that squashes the ball)
      w.ballT = 0
      local okB, bo = pcall(walkerBall, w)
      if okB and bo and bo < -0.45 and bo > -0.95 then w.ballStand = w.ballStand and (w.ballStand + (bo - w.ballStand) * 0.3) or bo end
    end
  end
  -- (the top of the walker's body frame above its ref node - rigid: measured now and then, not climbing)
  w.topT = (w.topT or 0) + dt
  if w.topT > 0.5 and walkerTop and w.refPos and not w.climb then
    w.topT = 0
    local okT, to = pcall(walkerTop, w)
    if okT and to and to > 0.3 and to < 2.0 then w.topStand = w.topStand and (w.topStand + (to - w.topStand) * 0.5) or to end
  end
  if onThing and w.hAbove > 0.07 then
    -- on top of something: the feet on what he stands on (the ball's bottom), not the ground below
    air = false; gz = base; w.hAbove = 0; w.onThing = true
  else w.onThing = nil end                                          -- (walked off its edge: the ray's height again)
  -- (on top of a vehicle / prop: its soft surface bounces the ball up - damped. Not his own jump / climb /
  -- vault / ragdoll / dive)
  if w.onThing and WALK_ON_BOUNCE_DAMP > 0 and vz > WALK_ON_BOUNCE_VZ and not w.jump and not w.climb and not w.rag
     and not w.ko and not w.sdive and not w.inAir then
    local dv = (vz - WALK_ON_BOUNCE_VZ) * WALK_ON_BOUNCE_DAMP
    pcall(function() veh:applyClusterVelocityScaleAdd(veh:getRefNodeId(), 1, -U.x * dv, -U.y * dv, -U.z * dv) end)
  end
  -- (the walker's own drive only pushes while its ball touches something - and the game reports no touch
  -- on a vehicle / prop (a container, a barrier, a hay bale): up there he couldn't walk at all. Told so)
  local sup = w.onThing == true
  if sup ~= (w.supportSent == true) then
    w.supportSent = sup
    pcall(function()
      local o = scenetree.findObjectById(vid)
      o:queueLuaCommand('local s = extensions.driverArmsSender; if s and s.setSupport then s.setSupport(' .. tostring(sup) .. ') end')
    end)
    log('I', logTag, sup and 'Walker: standing on top of something (a vehicle / prop) - walking on it' or 'Walker: off the top of it')
  end
  -- (moved a long way in one frame, not by the mod: the game's reset - R, or back home. Whatever he was
  -- doing is dropped - a ragdoll above all, else it pulled him back to where it lay, thrashing)
  if w.prevRef and (ref - w.prevRef):length() > WALK_TELEPORT_D and (w.clock or 0) - (w.modMoveT or -9) > 0.2
     and not (carPendingOf and carPendingOf(w.player or 0)) and not w.car and botOnReset then
    log('I', logTag, string.format('Walker: moved %.1f m in one frame by the game - a reset', (ref - w.prevRef):length()))
    pcall(botOnReset, w)
    w.resetAt = w.clock or 0
  end
  w.prevRef = ref
  -- (a sudden lift with no jump and no climb - the walker pushed out of something it was stuck
  -- in: logged, with what was pressed)
  if w.posZ and dt > 0 and not w.climb and not w.jump and not w.rag and (ref.z - w.posZ) / dt > 7 then
    local inp = walkerInput[vid] or {}
    local since = (w.clock or 0) - max(w.travLast or -99, w.climbEndT or -99)
    local lastV = w.vWorld and w.vWorld.z or 0
    -- (its ball shoved out of something it was pushed into - a kerb's edge, an obstacle's corner - by
    -- the physics: put back where it was, its speed up taken away, while the ground is there under
    -- it - he doesn't shoot up into the air)
    local undo = false
    -- (only a jump no roll over a kerb / prop could make - over WALK_POP_MIN in a frame - and only
    -- right after a vault / climb: rolling up over props it's the walker's own and is left be)
    -- (on top of a vehicle / prop: any time - its soft surface lets the ball sink in and shoves it back
    -- out. Not a lift as big as the game's own recover / reset moves him (that's left be))
    local onProp = w.onThing == true and ref.z - w.posZ < WALK_POP_PROP_MAX
    local resetNow = w.resetAt and w.resetAt == (w.clock or 0)
    if WALK_POP_UNDO and not resetNow and ref.z - w.posZ >= WALK_POP_MIN and ref.z - w.posZ < 20 and (since < 1.5 or onProp) and (w.popT or -9) < (w.clock or 0) - 0.5 then
      local og = vec3(ref.x, ref.y, w.posZ + 0.3)
      local okG, tg
      if onProp and climbRayHit then okG, tg = pcall(climbRayHit, og, vec3(0, 0, -1), 1.5, vid)
      else okG, tg = pcall(castRayStatic, og, vec3(0, 0, -1), 1.5) end
      if okG and type(tg) == 'number' and tg < 1.5 then
        undo = pcall(function()
          veh:setClusterPosRelRot(veh:getRefNodeId(), ref.x, ref.y, w.posZ + 0.03, 0, 0, 0, 1)
          w.modMoveT = w.clock or 0                        -- (moved by the mod: not a reset - botOnReset)
          veh:applyClusterVelocityScaleAdd(veh:getRefNodeId(), 1, 0, 0, -max(0, vel.z))
        end)
        if undo then w.popT = w.clock or 0; ref = vec3(ref.x, ref.y, w.posZ + 0.03) end
      end
    end
    log('W', logTag, string.format('walker lifted %.2f m in one frame with no jump or climb (touching %s, keys x %.1f y %.1f, on something %s, z %.2f, %.1f s after a vault / climb, it was going %.1f m/s up)%s',
      ref.z - w.posZ, tostring(touch), inp.x or 0, inp.y or 0, tostring(w.onThing), ref.z, since, lastV, undo and ' - put back' or ''))
  end
  w.posZ = ref.z
  w.refPos, w.U = ref, U
  -- (a curb, a bump at speed: the ball kicked up off its edge, or the ground dropping away down off it -
  -- off the ground only a moment. Not the air pose and a landing: he runs on over it, his feet reaching
  -- the new ground. Only if he'll be up a while - by how fast he's going up and how far down the ground
  -- is - or he has been for a moment already. A jump of his own: at once, as ever)
  if air and not w.inAir and WALK_HOP_AIR_T and not w.climb and not w.jump and not w.rag and not w.ko then
    local h = max(0, w.hAbove or 0)
    local vzz = vz or 0
    local tUp = (vzz + sqrt(max(0, vzz * vzz + 2 * 9.81 * h))) / 9.81
    w.hopT = (w.hopT or 0) + dt
    -- (kicked up off a curb's edge with no jump: allowed a little longer - it's still only a bump)
    local lim = (vzz > 0.5) and WALK_HOP_AIR_T_UP or WALK_HOP_AIR_T
    local hold = (vzz > 0.5) and WALK_HOP_AIR_T_UP or WALK_HOP_HOLD
    if tUp < lim and w.hopT < hold and h < WALK_HOP_MAX_H then
      air = false
      if not w.hopLogged then
        w.hopLogged = true
        log('I', logTag, string.format('Walker: a small hop (%.2f m off the ground, %.1f m/s up, down again in %.2f s) - ran on over it, not the air pose', h, vzz, tUp))
      end
    end
  elseif not air then w.hopT, w.hopLogged = 0, nil end
  if w.inAir and not air then w.sinceLand = 0 else w.sinceLand = (w.sinceLand or 9) + dt end
  -- (where his feet were last on something: a jump off it doesn't grab it again)
  if not air then w.lastFootZ, w.lastFootP = ref.z + gz, ref + U * gz
  elseif not w.inAir then w.takeoffZ, w.takeoffP = w.lastFootZ, w.lastFootP end
  w.inAir = air
  -- (on the ground with the ground ray lower than his ball's bottom - its middle over the lower stair while the
  -- ball rides the edge of the next, a slope's gap under it: what he stands on is where his ball is. Off the
  -- lower stair his body was drawn a step down - his feet into the steps)
  if WALK_GROUND_ON_BALL and not air and touch and not w.climb and not w.onThing then
    local bb = (w.footOff or WALK_GROUND)
    if gz < bb - 0.02 and gz > bb - WALK_STEP_MAX then gz = bb end
  end
  w.groundZ = w.groundZ + (gz - w.groundZ) * min(1, dt * 12)
  if air then w.air = w.air + dt else
    if w.air > 0.25 then w.land = 1 end                          -- just landed: knees take it
    w.air = 0
  end
  w.land = max(0, w.land - dt * 3.5)
  -- turning on the spot: the body yaw rate
  local yaw = atan2(B.x, B.y)
  w.dyaw = 0
  if w.prevYaw then
    local dy = yaw - w.prevYaw
    if dy > pi then dy = dy - 2 * pi elseif dy < -pi then dy = dy + 2 * pi end
    w.dyaw = dy
    w.turn = w.turn + (dy / max(dt, 1e-3) - w.turn) * min(1, dt * 6)
  end
  w.prevYaw = yaw

  local C = (not anim.bot and cfg.walkerClips ~= false) and walkClips() or nil
  local okP, pose
  if anim.bot then
    w.crouch = walkerCrouch[vid] == true and not (w.slideStandT and (w.clock or 0) - w.slideStandT < 0.8 and not w.crouchKeyHeld)   -- (just up out of a slide: not the lagging crouch)
    w.vid, w.L, w.B, w.bot, w.vWorld = vid, L, B, true, vel
    w.clock = (w.clock or 0) + dt
    if w.unfreezeAt and w.clock >= w.unfreezeAt then w.unfreezeAt = nil; if not (w.ko or w.climb) then botFreeze(w, false) end end
    if not w.jumpMode then                                          -- the game's jump key: a crouch first (driverArmsSender)
      w.jumpMode = true
      veh:queueLuaCommand('local s = extensions.driverArmsSender; if s and s.setJumpMode then s.setJumpMode(true) end')
      -- (and its suspension firmed up: the body no longer bobs on the ball - cfg.walkFirm = false: as shipped)
      veh:queueLuaCommand('local s = extensions.driverArmsSender; if s and s.setFirm then s.setFirm(' .. tostring(cfg.walkFirm ~= false) .. ') end')
    end
    -- Unreal-style movement (cfg.walkDrive): the walker's own script drives his ball (16_mmatch)
    local wantDrive = moveModelOn and moveModelOn() or false
    if w.driveSent ~= wantDrive then
      w.driveSent = wantDrive
      veh:queueLuaCommand('local s = extensions.driverArmsSender; if s and s.setDrive then s.setDrive(' .. tostring(wantDrive) .. ', ' .. (driveSettingsLua and driveSettingsLua() or 'nil') .. ') end')
    end
    -- no-roll walking (cfg.walkSkid): his ball held locked and slid along, the body moved by the drive
    local wantSkid = wantDrive and cfg.walkSkid ~= false
    if w.skidSent ~= wantSkid then
      w.skidSent = wantSkid
      veh:queueLuaCommand('local s = extensions.driverArmsSender; if s and s.setSkid then s.setSkid(' .. tostring(wantSkid) .. ') end')
    end
    -- (and the ground under him for it each frame: its lean, how far under the ball, jumping or in the air -
    -- too steep to run up, kept on the ground over a crest: driverArmsSender skid.ground)
    if wantSkid and w.slopeG then
      -- (his own jump / a climb / the ragdoll / the dive: not held to the ground. Merely off it over a crest is what it's for)
      local jumping = (w.jump ~= nil) or w.climb ~= nil or w.rag ~= nil or w.sdive ~= nil or w.slide ~= nil
      veh:queueLuaCommand(string.format('local s = extensions.driverArmsSender; if s and s.setGround then s.setGround(%.3f,%.3f,%.3f,%s,%.3f) end',
        w.slopeG.x, w.slopeG.y, w.hAbove or 9, tostring(jumping), w.groundAheadDrop or -1))
    end
    -- (just out of the car: standing on his feet from the first frame - the walker's ball settling on
    -- the ground isn't a drop / a landing, and nothing left from before is blended from)
    local nowC = os.clock()
    if w.lastUpd and nowC - w.lastUpd > 0.5 then w.spawnT = 0; w.supportSent = nil end      -- (not updated a while: back on foot again)
    w.lastUpd = nowC
    w.spawnT = (w.spawnT or 0) + dt
    if w.spawnT < WALK_SPAWN_SETTLE then
      air = false
      w.jump, w.landC, w.blendOff, w.xfade, w.xfadeNew, w.lastQ, w.lastH = nil, nil, nil, 0, nil, nil, nil
      w.lock = {}
    end
    local tB = perfT()
    local okB, blend, airborne, hold, bodyYaw, stepFree = pcall(botBlend, BC, w, dt, air, vel:dot(U))
    perfAdd('animation (all of it)', tB)
    if okB then
      w.lock = w.lock or {}
      local moving = clampN(max(spd / 0.4, abs(w.turn) / 1.0), 0, 1)
      if hold then moving = 1 end                                  -- turning round: feet stay planted
      local tPo = perfT()
      -- (standing still - no keys, not turning, nothing going on: the pose worked out every other
      -- frame, the last one shown between - the idle's breathing doesn't need 60 a second)
      local inpI = walkerInput[vid] or {}
      local idle = WALK_IDLE_HALF and spd < 0.05 and abs(w.turn or 0) < 0.02 and abs(inpI.x or 0) + abs(inpI.y or 0) < 0.1
        and not (w.climb or w.jump or w.rag or w.ko or w.sdive or w.react or w.landC or w.slide or airborne or w.blendOff or w.emote)   -- (an emote: every frame - pointing at half rate looked choppy)
      w.idleN = idle and (w.idleN or 0) + 1 or 0
      if idle and w.lastPoseOut and w.idleN % 2 == 0 then
        okP, pose = true, w.lastPoseOut
      else
        okP, pose = pcall(botPose, Bd, BC, blend, { groundZ = w.groundZ, airborne = airborne, bodyYaw = bodyYaw,
          lock = w.lock, dt = dt * ((idle and w.lastPoseOut) and 2 or 1), v = vl, turn = w.turn, dyaw = w.dyaw, moving = moving, hold = hold, stepFree = stepFree, w = w })
        w.lastPoseOut = okP and pose or nil
      end
      perfAdd('pose (IK, feet, hands)', tPo)
      if okP and not pose then okP, pose = false, 'nothing to show' end
    else okP, pose = false, blend end
  elseif C then
    w.crouch = walkerCrouch[vid] == true and not (w.slideStandT and (w.clock or 0) - w.slideStandT < 0.8 and not w.crouchKeyHeld)   -- (just up out of a slide: not the lagging crouch)
    local okB, blend, airborne, ang, hold, bodyYaw = pcall(walkerClipBlend, C, walkerBind(anim), w, dt, air, vel:dot(U))
    if okB then
      w.lock = w.lock or {}
      local moving = clampN(max(spd / 0.4, abs(w.turn) / 1.0), 0, 1)
      if hold then moving = 1 end                                  -- turning round: feet stay planted
      okP, pose = pcall(walkerClipPose, anim, C, blend, { groundZ = w.groundZ, airborne = airborne, ang = ang,
        lock = w.lock, dt = dt, v = vl, turn = w.turn, moving = moving, breath = w.breathT, bodyYaw = bodyYaw })
    else okP, pose = false, blend end
  else
    local g = walkerGait(anim, w, dt, air)
    okP, pose = pcall(walkerPose, anim, g)
  end
  dynTorso.M, dynChest.M = nil, nil                               -- (never left on for the cars)
  dynTorso.recline, dynTorso.lean, dynTorso.twist, dynTorso.dx, dynTorso.dy, dynTorso.dz = 0, 0, 0, 0, 0, 0
  if not okP then
    if not state.walkerErr then log('W', logTag, 'Walking pose failed: ' .. tostring(pose)); state.walkerErr = true end
    return
  end
  state.lastPose = pose
  if healthTick then pcall(healthTick, w, vid, dt, pose, ref, L, B, U) end   -- (health, his hit zones - 35_health)
  -- (his head as he's drawn, for the first-person camera: walkCamApply puts it at his eyes)
  do
    local F = pose.bot
    local Fh = F and F.Head
    local wv = walkers and walkers[vid]
    if wv and Fh and Fh.o then
      local function Wp(o) return ref + L * o.x + B * o.y + U * o.z end
      local Ft = F.HeadTop_End
      -- (and how fast his head is going - the ragdoll's head isn't where the walker is: carried on by its own speed)
      local hNew, tNew = Wp(Fh.o), os.clock()
      if wv.fpHead and wv.fpT and tNew - wv.fpT > 1e-4 and tNew - wv.fpT < 0.2 then
        local vh = (hNew - wv.fpHead) * (1 / (tNew - wv.fpT))
        if vh:length() < 60 then wv.fpHeadV = wv.fpHeadV and (wv.fpHeadV + (vh - wv.fpHeadV) * 0.5) or vh end
      else wv.fpHeadV = nil end
      wv.fpHead, wv.fpTop, wv.fpT = hNew, (Ft and Ft.o) and Wp(Ft.o) or nil, tNew
      if Fh.x and Fh.y and Fh.z then
        local function Wd_(v) return L * v.x + B * v.y + U * v.z end
        wv.fpRaw = { Wd_(Fh.x), Wd_(Fh.y), Wd_(Fh.z) }               -- (his head's own axes as drawn, his looking in them)
      end
      -- (and how his head is turned - its own axes, world: the camera goes round with it as he tumbles - LESS his
      -- looking where you look (13_bot: the upper body turned toward the view, round the upright w.twist, and tipped
      -- up / down w.pitch - each the whole of it at his head): followed with that in it, the view turned his head
      -- and his head turned the view further - at the neck's edge it ran away and turned over)
      if Fh.x and Fh.y and Fh.z then
        local function Wd(v) return L * v.x + B * v.y + U * v.z end
        local ax_ = { Wd(Fh.x), Wd(Fh.y), Wd(Fh.z) }
        local tw, pa = wv.twist or 0, wv.pitch or 0
        local h = (wv.bodyYawOut or 0) + tw
        local pAx = L * math.cos(h) + B * math.sin(h)
        local uAx = U
        if pAx:length() > 1e-6 and uAx:length() > 1e-6 then
          pAx, uAx = pAx:normalized(), uAx:normalized()
          for i = 1, 3 do
            local v = ax_[i]
            if math.abs(pa) > 1e-6 then v = rotAround(v, pAx, pa) end
            if math.abs(tw) > 1e-6 then v = rotAround(v, uAx, -tw) end
            ax_[i] = v
          end
        end
        wv.fpM = ax_
        -- (his head's up - from his head to the top of it - the same way, his looking taken out)
        if wv.fpTop then
          local hu = wv.fpTop - wv.fpHead
          if hu:length() > 1e-4 then
            hu = hu:normalized()
            if pAx:length() > 1e-6 and math.abs(pa) > 1e-6 then hu = rotAround(hu, pAx:normalized(), pa) end
            if uAx:length() > 1e-6 and math.abs(tw) > 1e-6 then hu = rotAround(hu, uAx:normalized(), -tw) end
            wv.fpUpN = hu
          end
        end
      end
    end
  end
  local tU = perfT()
  local okU = pcall(updateProps, veh, pose)
  perfAdd('moving the 47 pieces', tU)
  if state.skinOn and pose.bot then
    local tS = perfT()
    -- (first person: his head and what he wears on it hidden - the camera's in it; his neck shown, the camera in
    -- front of it at his eyes - hidden, you looked down through it into his chest)
    local gv = walkers[vid] and walkers[vid].gun and walkers[vid].gun.vis
    local okS, rS = pcall(skinPose, darsWalkKey(pl), pose.bot, ref, L, B, U, 1, { head = not firstPerson, neck = true, gearHead = not firstPerson,
      gun = gv and true or false, gunMag = gv and gv.mag, gunMag2 = gv and gv.mag2, gunMesh = gv and gv.mesh })
    if not okS then log('W', logTag, 'Skinned character (on foot): ' .. tostring(rS)) end
    if not (okS and rS) then state.skinOn = false; if propsDirty then pcall(propsDirty) end end
    perfAdd('the skinned character', tS)
  end
  -- (the pistol on his hand, the shot, the reload - 34_pistol)
  if pistolFrame and pose and pose.bot and walkers[vid] and walkers[vid].gun then
    local okG, eG = pcall(pistolFrame, walkers[vid], pose.bot, ref, L, B, U, dt)
    if not okG then log('W', logTag, 'Pistol: ' .. tostring(eG)) end
  end
  if okU then
    propsSendVisible(veh, true)
    propsSendHead(veh, not firstPerson)                          -- first person: no helmet in front of the camera
    -- (multiplayer: his pose to the other players - 24_mp)
    if anim.bot and mpPoseSend and mpOn and mpOn() then pcall(mpPoseSend, veh, pose, walkers[vid], dt) end
  end
end

-- a speed given to the walker (out of a climb, a vault, the water): the hold let go first, in the walker's
-- own script in the same breath - held, its first physics steps took the speed away again
-- THE WALKER LED BY ITS OWN SCRIPT (climbs, vaults, the wall run-up, letting go, swimming): sent where it
-- should be and how fast it's going there, every frame; its script moves it there by forces every physics
-- step (driverArmsSender setFollow) - not put there from here once a frame (a couple of cm jolt in one
-- step every frame: the jbeam and the body on it jittering). Far off (over WALK_FOLLOW_SNAP): put there.
WALK_FOLLOW_SNAP = 2.5
WALK_TELEPORT_D = 4.0                    -- moved further than this in one frame (m), not by the mod: the game's reset
WALK_FOLLOW_VSMOOTH = 0.02               -- (his speed, as worked out frame to frame, eased over this: s - more and it lags a hard hit)
WALK_FOLLOW_VONLY = true                 -- (only a speed sent - worked out here from where it really is)
WALK_FOLLOW_K = 6.0                      -- (closing the gap: 1/s)
WALK_FOLLOW_CMAX = 15.0                  -- (at most this much on top of his speed: m/s)
function walkerFollow(w, veh, p, dt, tag)
  if not (p and w.refPos) or p.x ~= p.x or p.y ~= p.y or p.z ~= p.z then return end
  if (p - w.refPos):length() > WALK_FOLLOW_SNAP then
    log('I', logTag, string.format('Walker follow (%s): %.2f m behind - put there', tostring(tag), (p - w.refPos):length()))
    pcall(function()
      local rid = veh:getRefNodeId()
      veh:setClusterPosRelRot(rid, p.x, p.y, p.z, 0, 0, 0, 1)
      w.modMoveT = w.clock or 0                        -- (moved by the mod: not a reset - botOnReset)
      veh:applyClusterVelocityScaleAdd(rid, 0, 0, 0, 0)
    end)
    w.folPrevP, w.folV = nil, nil
  end
  local fv = vec3(0, 0, 0)
  if w.folPrevP and (dt or 0) > 0 then fv = (p - w.folPrevP) / dt end
  w.folPrevP = p
  w.folV = w.folV and (w.folV + (fv - w.folV) * math.min(1, (dt or 0.016) / WALK_FOLLOW_VSMOOTH)) or fv
  local V = w.folV
  if V.x ~= V.x or V.y ~= V.y or V.z ~= V.z or V:length() > 60 then V = vec3(0, 0, 0); w.folV = nil end
  if WALK_FOLLOW_VONLY then
    -- (how fast: his own speed, plus closing the gap from where it really is now)
    local c = (p - w.refPos) * WALK_FOLLOW_K
    local cl = c:length()
    if cl > WALK_FOLLOW_CMAX then c = c * (WALK_FOLLOW_CMAX / cl) end
    local U = V + c
    veh:queueLuaCommand(string.format('local s = extensions.driverArmsSender; if s and s.setFollowV then s.setFollowV(%.3f,%.3f,%.3f) end', U.x, U.y, U.z))
  else
    veh:queueLuaCommand(string.format('local s = extensions.driverArmsSender; if s and s.setFollow then s.setFollow(%.4f,%.4f,%.4f,%.3f,%.3f,%.3f) end', p.x, p.y, p.z, V.x, V.y, V.z))
  end
  w.followSent = tag or true
end
function walkerFollowStop(w, veh)
  if not w.followSent then return end
  w.followSent, w.folPrevP, w.folV = nil, nil, nil
  pcall(function()
    veh = veh or scenetree.findObjectById(w.vid)
    veh:queueLuaCommand('local s = extensions.driverArmsSender; if s and s.setFollow then s.setFollow() end')
  end)
end
function walkerVelocity(w, veh, scale, vx, vy, vz)
  -- (led by its own script - held or followed: the speed given there, the leading stopped in the same breath -
  -- given from here, its script would pull it back for a moment)
  if w and (w.holdSent or w.followSent) then
    w.holdSent = false
    w.followSent, w.folPrevP, w.folV = nil, nil, nil
    veh:queueLuaCommand(string.format('local s = extensions.driverArmsSender; if s and s.kick then s.kick(%g,%.4f,%.4f,%.4f) end', scale, vx, vy, vz))
  else
    veh:applyClusterVelocityScaleAdd(veh:getRefNodeId(), scale, vx, vy, vz)
  end
end

-- the walker's settings: the body offsets of the car calibration don't apply on foot
local walkCfgCache
function walkerCfg()
  if walkCfgCache and walkCfgCache._base == cfg then return walkCfgCache end
  walkCfgCache = setmetatable({ _base = cfg, acBodySide = 0, acBodyFwd = 0, acBodyUp = 0, torsoRecline = 0, torsoLean = 0,
    torsoTwist = 0, acMatchRadius = false, shifterSide = 0, shifterFwd = 0, shifterUp = 0, autoShifter = false,
    helmetSide = 0, helmetFwd = 0, helmetUp = 0, helmetPitch = 0 }, { __index = cfg })
  return walkCfgCache
end

-- the snowman's own meshes faded out while the driver walks instead
-- the walker's own look hidden (the snowman, or whatever its config has - a BeamMP walker's
-- body...): every mesh of it that isn't one of the character's pieces, read from its parts
local walkerOwnMeshes = {}
walkerHideFrame, walkerHideN = {}, {}
function walkerHideSnowman(veh)
  pcall(function()
    local vid = veh:getId()
    local list = walkerOwnMeshes[vid]
    if not list then
      list = {}
      local seen = {}
      local vd = core_vehicle_manager.getVehicleData(vid)
      local function add(mesh)
        if type(mesh) == 'string' and mesh ~= '' and not seen[mesh] and not mesh:find('^da_') then seen[mesh] = true; list[#list + 1] = mesh end
      end
      for _, f in pairs(vd and vd.vdata and vd.vdata.flexbodies or {}) do add(f.mesh) end
      for _, p in pairs(vd and vd.vdata and vd.vdata.props or {}) do add(p.mesh) end
      -- (the walker's own meshes only if it has them - with "Driver (driverArms)" it has none: just
      -- the whole-vehicle alpha back on, each frame)
      walkerOwnMeshes[vid] = list
      log('I', logTag, 'Walker meshes hidden: ' .. table.concat(list, ', '))
    end
    -- (both calls a frame, as before: the game shows its walker again between them - skipping one
    -- made the body blink)
    veh:setMeshAlpha(1, '', false)
    for i = 1, #list do veh:setMeshAlpha(0, list[i], false) end
    -- (0.40: the game hides the whole walker from its own player's view in its walking camera - our
    -- character's pieces with it. Shown again: the head's kept out of a first-person view by our own)
    veh:renderViewMaskClear()
  end)
end
function walkerHideReset(vid) walkerOwnMeshes[vid] = nil; walkerHideN[vid] = nil end

-- is the camera at the walker's eyes (first person)?
function walkerFirstPerson(veh, player)
  -- (the camera put at his eyes by us - walkCamApply: first person, though it's moved off the walker's eye point)
  local okW, wv = pcall(function() return walkers[veh:getId()] end)
  if okW and wv and wv.fpCamT and os.clock() - wv.fpCamT < 0.3 then return true end
  local fp = false
  local pl = player or (okW and wv and wv.player) or DARS_CUR_PLAYER or 0
  pcall(function()
    local camPos = darsCamPos(pl)
    local driverNode = core_camera.getDriverDataById(veh:getId(), darsPlayerCtxId(pl))
    local dp = veh:getPosition() + veh:getNodePosition(driverNode or 0)
    fp = vec3(camPos.x, camPos.y, camPos.z):distance(vec3(dp.x, dp.y, dp.z)) < 0.35
  end)
  return fp
end


-------------------------------------------------------------------------------
-- Third-person camera on foot. The game's walking camera ("unicycle" camera mode) is first
-- person only, and changing camera is blocked while walking. Its update is wrapped (per
-- walker, while the mod is on): in third person the camera is pulled back behind the head,
-- along where you look (mouse look and walking direction work as before), and comes in
-- closer when a wall / the ground is in the way. Toggled from the app or with the normal
-- change-camera key while on foot; the choice is kept in settings/DARS/walker.json.
-------------------------------------------------------------------------------
walkCam = { third = true, dist = 2.6, side = 0.4, fovOn = false, fov = 80, crosshair = true, loaded = false }   -- (by default: third person, over the shoulder)
walkThird = walkThird or {}              -- player -> true (third person) / false (first person); player 0 kept in walkCam.third
local WALKCAM_FILE = SETTINGS_DIR .. 'walker.json'
local walkCamWrapped = {}                                         -- camera objects we wrapped

function walkCamLoad()
  if walkCam.loaded then return end
  walkCam.loaded = true
  local okR, d = pcall(jsonReadFile, WALKCAM_FILE)
  if okR and type(d) == 'table' then
    if d.third ~= nil then walkCam.third = d.third == true end
    if tonumber(d.dist) then walkCam.dist = clampN(tonumber(d.dist), 1.2, 6) end
    if tonumber(d.side) then walkCam.side = clampN(tonumber(d.side), -0.6, 0.6) end
    if d.fovOn ~= nil then walkCam.fovOn = d.fovOn == true end
    if tonumber(d.fov) then walkCam.fov = clampN(tonumber(d.fov), 40, 120) end
    if d.crosshair ~= nil then walkCam.crosshair = d.crosshair ~= false end
  end
end
local function walkCamSave()
  if jsonWriteFile then pcall(jsonWriteFile, WALKCAM_FILE, { third = walkCam.third, dist = walkCam.dist, side = walkCam.side, fovOn = walkCam.fovOn, fov = walkCam.fov, crosshair = walkCam.crosshair }, true) end
end

-- THE WALKER'S COLOURS: his paint - the game's own Vehicle Config > Paint, its three paints, on foot:
--   paint 1: head, neck, forearms, hands and fingers;  paint 2: chest, upper arms and feet;  paint 3: hips and legs.
-- Each group's pieces have their own material taking that paint (driverArms_walkerbot_c1..3_body: the vehicle's
-- colour palette, nullcolormaskR / G / B - as the game's cars take theirs); the joints stay as shipped. The paints
-- are the walker's own, so every player's walker shows his (multiplayer sends them with the vehicle). What you
-- pick is kept (settings/DARS/walkerPaints.json) and a new walker spawned with it.
WALK_PAINT_FILE = SETTINGS_DIR .. 'walkerPaints.json'
WALK_PAINT_DEFAULT = { baseColor = { 0.345, 0.682, 0.749, 1 }, metallic = 0, roughness = 0.55, clearcoat = 0, clearcoatRoughness = 0 }
-- (the three groups' shipped colours: head / forearms / hands, chest / upper arms / feet, hips / legs)
WALK_PAINT_DEFAULTS = {
  { baseColor = { 0.523, 0.514, 0.414, 1 }, metallic = 0, roughness = 1, clearcoat = 0, clearcoatRoughness = 0 },
  { baseColor = { 0.441, 0.167, 0.167, 1 }, metallic = 0, roughness = 1, clearcoat = 0, clearcoatRoughness = 0 },
  { baseColor = { 0.177, 0.231, 0.469, 1 }, metallic = 0, roughness = 1, clearcoat = 0, clearcoatRoughness = 0 },
}
WALK_PAINT_CHECK_T = 1.0                 -- the player's walker's paints looked at this often (s) - changed: kept
walkPaints = walkPaints or { loaded = false }
local function paintCopy(p)
  if type(p) ~= 'table' or type(p.baseColor) ~= 'table' then return nil end
  local b = p.baseColor
  return { baseColor = { tonumber(b[1]) or 1, tonumber(b[2]) or 1, tonumber(b[3]) or 1, tonumber(b[4]) or 1 },
           metallic = tonumber(p.metallic) or 0, roughness = tonumber(p.roughness) or 0.5,
           clearcoat = tonumber(p.clearcoat) or 0, clearcoatRoughness = tonumber(p.clearcoatRoughness) or 0 }
end
local function paintKey(list)
  local t = {}
  for i = 1, 3 do
    local p = list and list[i]
    if type(p) == 'table' and type(p.baseColor) == 'table' then
      local b = p.baseColor
      t[#t + 1] = string.format('%.3f,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f', b[1] or 0, b[2] or 0, b[3] or 0, b[4] or 0, p.metallic or 0, p.roughness or 0, p.clearcoat or 0, p.clearcoatRoughness or 0)
    else t[#t + 1] = '-' end
  end
  return table.concat(t, '|')
end
function walkPaintsLoad()
  if walkPaints.loaded then return end
  walkPaints.loaded = true
  local okR, d = pcall(jsonReadFile, WALK_PAINT_FILE)
  if okR and type(d) == 'table' and type(d.paints) == 'table' then
    local l = {}
    for i = 1, 3 do l[i] = paintCopy(d.paints[i]) end
    if l[1] and l[2] and l[3] then walkPaints.list = l end
  end
end
-- the paints a new walker gets: the kept ones, else the shipped colour on all three
function walkPaintsFor()
  walkPaintsLoad()
  local l = walkPaints.list
  local D = WALK_PAINT_DEFAULTS or {}
  return { paintCopy(l and l[1] or D[1] or WALK_PAINT_DEFAULT), paintCopy(l and l[2] or D[2] or WALK_PAINT_DEFAULT), paintCopy(l and l[3] or D[3] or WALK_PAINT_DEFAULT) }
end
-- a walker just set up / back on foot (the player's): given the kept paints. (Forced each time he's on foot
-- again: the game's walking mode paints its walker its own colour (the player's persona - grey) on the vehicle
-- itself, not in its config - the config still said ours, so it wasn't put back; then again a moment later)
WALK_PAINT_AGAIN = { 0.5, 1.5 }
function walkPaintsApply(vid, force)
  if gearColors then pcall(gearColors) end                         -- (his gear's colours too - 27_gear)
  local vd = core_vehicle_manager and core_vehicle_manager.getVehicleData(vid)
  local cur = vd and vd.config and vd.config.paints
  local want = walkPaintsFor()
  if not force and paintKey(cur) == paintKey(want) then walkPaints.seen = paintKey(want); return end
  local cvc = extensions and extensions.core_vehicle_colors
  if not (cvc and cvc.setVehiclePaint) then walkPaints.seen = paintKey(cur); return end
  for i = 1, 3 do pcall(cvc.setVehiclePaint, i, want[i], vid) end
  walkPaints.seen = paintKey(want)
  if not force or force == 'first' then log('I', logTag, 'Walker paints: put on the walker (' .. (walkPaints.list and 'the ones you picked' or 'the shipped colour') .. ')') end
end
-- the player's walker's paints looked at now and then: changed (Vehicle Config > Paint) - kept for the next one
function walkPaintsCheck(vid, dt)
  -- (put on again a moment after he's on foot - after the game's own colouring)
  local ag = walkPaints.again
  if ag and ag.vid == vid then
    ag.t = ag.t + dt
    if ag.i <= #WALK_PAINT_AGAIN and ag.t >= WALK_PAINT_AGAIN[ag.i] then ag.i = ag.i + 1; walkPaintsApply(vid, true) end
    if ag.i > #WALK_PAINT_AGAIN then walkPaints.again = nil end
  end
  walkPaints.t = (walkPaints.t or 0) + dt
  if walkPaints.t < WALK_PAINT_CHECK_T then return end
  walkPaints.t = 0
  local vd = core_vehicle_manager and core_vehicle_manager.getVehicleData(vid)
  local cur = vd and vd.config and vd.config.paints
  if type(cur) ~= 'table' then return end
  local k = paintKey(cur)
  if k == walkPaints.seen then return end
  walkPaints.seen = k
  local l = { paintCopy(cur[1]), paintCopy(cur[2]), paintCopy(cur[3]) }
  if not (l[1] and l[2] and l[3]) then return end
  walkPaints.list = l
  if jsonWriteFile then pcall(jsonWriteFile, WALK_PAINT_FILE, { paints = l }, true) end
  log('I', logTag, 'Walker paints: changed - kept for the next walker (' .. k .. ')')
  if carDriverColors then pcall(carDriverColors, 'the walker\'s paints changed') end
end

-- is the player on foot (the walker)?
function walkerOnFoot(player)
  local pl = tonumber(player) or 0
  local okV, v = pcall(darsPlayerVeh, pl)
  if not (okV and v) then return false end
  local okJ, jb = pcall(function() return v:getJBeamFilename() end)
  if not (okJ and tostring(jb):lower() == 'unicycle') then return false, v end
  -- (a rider carried on someone else's walker is a passenger, not the walker's owner on foot)
  if darsIsCarryRider and darsIsCarryRider(v:getId(), pl) then return false, v end
  return true, v
end
-- first / third person choice per player (multiseat: each his own); defaults to the kept setting
function walkCamThird(player)
  local p = tonumber(player) or 0
  if not walkCam.loaded then pcall(walkCamLoad) end
  local v = walkThird and walkThird[p]
  if v ~= nil then return v == true end
  return walkCam.third == true
end
function walkCamSet(what, value, player)
  local p = tonumber(player) or 0
  walkCamLoad()
  if what == 'toggle' or what == 'third' or what == 'first' then
    local now = walkCamThird(p)
    if what == 'toggle' then now = not now elseif what == 'third' then now = true else now = false end
    walkThird = walkThird or {}
    walkThird[p] = now
    if p == 0 then walkCam.third = now; walkCamSave() end
  elseif what == 'dist' then walkCam.dist = clampN(tonumber(value) or walkCam.dist, 1.2, 6); walkCamSave()
  elseif what == 'side' then walkCam.side = clampN(tonumber(value) or 0, -0.6, 0.6); walkCamSave()
  elseif what == 'fovOn' then walkCam.fovOn = value == true or value == 'true' or value == 1; walkCamSave()
  elseif what == 'fov' then walkCam.fov = clampN(tonumber(value) or walkCam.fov or 80, 40, 120); walkCamSave()
  elseif what == 'crosshair' then walkCam.crosshair = value == true or value == 'true' or value == 1; walkCamSave() end
  if what == 'fovOn' or what == 'fov' or what == 'crosshair' then return end                  -- (nothing to say on screen for these)
  if what == 'toggle' or what == 'third' or what == 'first' then
    pcall(function()
      guihooks.trigger('Message', { ttl = 2, category = 'driverArmsWalkCam', icon = 'videocam',
        msg = walkCamThird(p) and 'Walking camera: third person' or 'Walking camera: first person' })
    end)
  end
end

-- the third-person placement (called after the game's walking camera has set its first-person view)
WALK_IDLE_HALF = true                    -- standing still: the pose worked out every other frame (false: every frame)
WALK_POP_MIN = 0.6                       -- ... a lift this big in one frame at least (m)
WALK_POP_PROP_MAX = 2.0                  -- ... on top of a vehicle / prop: lifts up to this (m) put back at any time (bigger: the game's recover)
WALK_ON_BOUNCE_VZ = 0.4                  -- on top of a vehicle / prop, not jumping: going up faster than this (m/s) is its surface bouncing him ...
WALK_ON_BOUNCE_DAMP = 0.6                -- ... and this much of the extra taken off each frame (0: left be)
WALK_POP_UNDO = true                     -- the walker's ball shoved out of a kerb / an edge straight up: put back (false: left)
WALK_SPAWN_SETTLE = 0.6                  -- just out of the car: this long (s) standing, no landing / blending from before
WALKCAM_EASE_H, WALKCAM_EASE_V = 0.05, 0.08   -- the walking camera eased after the walker (s): across, up / down
WALKCAM_VEL_MIN = 2.0                    -- ... and only once it's over this (m/s): slower, not carried at all
WALKCAM_CLIMB_ROOT = true                -- climbing / hanging: the camera's height from where the climb puts the hips
WALKCAM_VEL_EASE = 0.12                  -- the camera's carried motion: the walker's own, averaged over about this long (s)
WALKCAM_BODY_MAX = 0.6                   -- a traversal's smooth camera line: never further below the shown body's eye than this (m)
WALKCAM_JUMP_MAX = 0.25                  -- the eye jumping this much (m) more than its motion says in one frame: eased in instead (false: off)
WALKCAM_JUMP_EASE = 0.15                 -- ... over about this long (s)
WALKCAM_SRC_T = 0.25                     -- the camera's height going from the walker's own to the shown body's (and back) eased over this (s; 0: at once)
WALKCAM_BODY_XY = { 0.3, 1.0 }           -- the shown body this far off the walker across (m): the camera goes across with it (eased in over the span)
WALK_FP_HEAD = true                      -- first person: the camera at his drawn head's eyes (false: the walker's own eye point)
WALK_FP_UP = 0.08                        -- (m) his eyes this far up from his head bone ...
WALK_FP_FWD = 0.10                       -- ... and this far ahead of it, the way you look
WALK_FP_DOWN_FWD = 0.08                  -- (m) ... and up to this much further ahead looking straight down
WALK_FP_EASE = 0.03                      -- (s) eased after his head this much
-- FIRST PERSON, GOING ROUND WITH HIS HEAD: the view tipped as his head is tipped from how he holds it on his feet
-- (his looking where you look taken out) - all of it while he tumbles (dives, rolls, landing, the ragdoll, knocked
-- down, climbing, in the air: WALK_FP_TILT_BUSY), a little of his sway on his feet (WALK_FP_TILT_WALK), eased between
-- over WALK_FP_TILT_BACK. A whole roll goes all the way round and comes back upright with him
WALK_FP_TILT = true
WALK_FP_TILT_BUSY = 1.0
WALK_FP_TILT_WALK = 0.3
WALK_FP_TILT_BACK = 0.4                  -- (s) from all of it to the little, on his feet, over about this long
local function m3Mul(Mn, Mp, v)          -- (Mn * Mp^T) v, each a list of 3 columns
  return Mn[1] * Mp[1]:dot(v) + Mn[2] * Mp[2]:dot(v) + Mn[3] * Mp[3]:dot(v)
end
local function rotVecOf(cx, cy, cz)       -- the turn a rotation's columns make, as axis * angle
  local tr = cx.x + cy.y + cz.z
  local c = math.max(-1, math.min(1, (tr - 1) * 0.5))
  local a = math.acos(c)
  if a < 1e-6 then return vec3(0, 0, 0) end
  local v = vec3(cy.z - cz.y, cz.x - cx.z, cx.y - cy.x)
  local l = v:length()
  if l < 1e-9 then return vec3(0, 0, 0) end
  return v * (a / l)
end
local function turnCols(T, rv)
  local a = rv:length()
  if a < 1e-9 then return T end
  local k = rv * (1 / a)
  return { rotAround(T[1], k, a), rotAround(T[2], k, a), rotAround(T[3], k, a) }
end
local function orthoCols(T)
  local x = T[1]:normalized()
  local y = (T[2] - x * x:dot(T[2])):normalized()
  return { x, y, x:cross(y) }
end
-- (tumbling, diving, landing - the landing roll after a dive is a landing clip - knocked down, climbing, in the air)
-- (a plain jump, or just in the air - falling off something: not tumbling - the camera's yours, free; a dive or
-- a roll in the air is)
function walkFpBusy(w)
  if w.climb or w.rag or w.ko or w.dive or w.sdive or w.sdPose or w.roll or w.wallDive or w.landC then return true end
  -- (an emote that has his whole body - a dance, the breakdance: the view goes with his head as he moves. Not
  -- one over his walking, nor the finger: those leave the view to you)
  local e = w.emote
  if e and (e.k or 0) > 0.3 then
    local def = e.def
    if not def and EMOTES then for _, d in ipairs(EMOTES) do if d.id == e.id then def = d; break end end end
    if def and def.clip and (def.still or (e.fullW or 0) > 0.5) then return true end
  end
  return false
end

-- FIRST PERSON, THE MOUSE: the view goes where you look - his body keeps up (13_bot: in first person he faces
-- where you look and turns quickly, never further behind it than WALK_FP_BODY_MAX). Only up / down is held: up to
-- WALK_NECK_UP, down to WALK_NECK_DOWN, slowing into the edge over its last WALK_NECK_SOFT (his neck and back bend
-- with it - 13_bot). Tumbling (rolls, dives, landing, the ragdoll, climbing - walkFpBusy): the view rides his head
-- and the mouse only nudges it, WALK_FP_NUDGE either way and WALK_FP_NUDGE_P up / down from where it was as it began
WALK_NECK = true
WALK_NECK_UP, WALK_NECK_DOWN = 70, 80     -- (deg)
WALK_NECK_SOFT = 12                       -- (deg)
WALK_FP_NUDGE, WALK_FP_NUDGE_P = 20, 15   -- (deg)
WALK_FP_BODY_MAX = 70                     -- (deg: 13_bot)
local function uniRot(rv)
  local q = quatFromEuler(0, math.rad(rv.z or 0), 0)
  q = quatFromEuler(0, 0, -math.rad(rv.x)) * q
  q = quatFromEuler(-math.rad(rv.y), 0, 0) * q
  return q
end
local function yawPitchOf(q)
  local f = q * vec3(0, 1, 0)
  return math.atan2(f.y, f.x), math.asin(math.max(-1, math.min(1, f.z / math.max(1e-6, f:length()))))
end
local function wrapA(a) while a > math.pi do a = a - 2 * math.pi end; while a < -math.pi do a = a + 2 * math.pi end; return a end
-- (a value pushed out toward either edge (lo / hi), slowing over the last soft part and stopped at the edge)
local function neckSoft(prev, now, lo, hi, soft)
  prev = math.max(lo, math.min(hi, prev))
  local inc = now - prev
  if inc > 0 and prev > hi - soft then inc = inc * math.max(0, 1 - (prev - (hi - soft)) / soft) end
  if inc < 0 and prev < lo + soft then inc = inc * math.max(0, 1 - ((lo + soft) - prev) / soft) end
  return math.max(lo, math.min(hi, prev + inc))
end
function walkFpNeck(cam, w, res, dt)
  if not (WALK_NECK and cam.rotVec and res.rot) then cam._daNeck, cam._daBusy = nil, nil; return end
  local cy, cp = yawPitchOf(res.rot)
  local N = cam._daNeck
  if not N or os.clock() - (N.t or 0) > 0.3 then N = { y = cy, p = cp } end      -- (back in first person: from where it is)
  local soft = math.rad(WALK_NECK_SOFT)
  local yN, pN = cy, nil
  if walkFpBusy(w) then
    -- (tumbling: a nudge round where the view was as it began)
    local Bz = cam._daBusy
    if not Bz then Bz = { y = N.y, p = N.p }; cam._daBusy = Bz end
    local nY, nP = math.rad(WALK_FP_NUDGE), math.rad(WALK_FP_NUDGE_P)
    local dPrev = wrapA(N.y - Bz.y)
    local dNow = dPrev + wrapA(cy - N.y)
    yN = Bz.y + neckSoft(dPrev, dNow, -nY, nY, math.min(soft, nY * 0.5))
    local lo, hi = math.max(-math.rad(WALK_NECK_DOWN), Bz.p - nP), math.min(math.rad(WALK_NECK_UP), Bz.p + nP)
    pN = neckSoft(N.p, cp, math.min(lo, hi), math.max(lo, hi), math.min(soft, nP * 0.5))
    cam._daNudge = { y = wrapA(yN - Bz.y), p = pN - Bz.p }        -- (round where his eyes look - walkFpTurn)
  else
    -- (just out of it: the mouse's view taken from where his eyes were looking - the view doesn't swing back to
    -- where you looked as it began, a breakdance later)
    local pWant = cp
    if cam._daBusy and cam._daLastView then yN, pWant = cam._daLastView.y, cam._daLastView.p; N.p = pWant end
    cam._daBusy = nil
    cam._daNudge = nil
    pN = neckSoft(N.p, pWant, -math.rad(WALK_NECK_DOWN), math.rad(WALK_NECK_UP), soft)
  end
  cam._daNeck = { y = yN, p = pN, t = os.clock() }
  local dYaw, dPitch = wrapA(yN - cy), pN - cp
  local relN, rel, bodyW = 0, 0, 0
  if math.abs(dYaw) < 1e-5 and math.abs(dPitch) < 1e-5 then return end
  -- (the game camera's own turn moved by as much - worked out with the camera's OWN turn (its getPosRot, from its
  -- rotVec), its turn per degree measured each way, so nothing of its sums is guessed here)
  local rv0 = cam.rotVec
  local function rotAt(x, y)
    cam.rotVec = vec3(x, y, rv0.z or 0)
    local okR, _, q = pcall(cam.getPosRot, cam)
    cam.rotVec = rv0
    return okR and q or nil
  end
  local q0 = rotAt(rv0.x, rv0.y)
  local qx = rotAt(rv0.x + 1, rv0.y)
  local qy = rotAt(rv0.x, rv0.y + 1)
  if not (q0 and qx and qy) then return end
  local y0, p0 = yawPitchOf(q0)
  local yx = yawPitchOf(qx)
  local _, py = yawPitchOf(qy)
  local sy, sp = wrapA(yx - y0), py - p0
  local nx, ny = rv0.x, rv0.y
  if math.abs(sy) > 1e-4 then nx = rv0.x + dYaw / sy end
  if math.abs(sp) > 1e-4 then ny = math.max(90.1, math.min(269.9, rv0.y + dPitch / sp)) end
  local qN = rotAt(nx, ny)
  if not qN then return end
  cam.rotVec = vec3(nx, ny, rv0.z or 0)
  res.rot = qN
  if WALK_NECK_LOG and os.clock() - (cam._daNeckLogT or 0) > 0.25 then
    cam._daNeckLogT = os.clock()
    local ya, pa = yawPitchOf(qN)
    log('I', logTag, string.format('Neck: body %.0f, view %.0f / %.0f -> held %.0f / %.0f (from the body %.0f -> %.0f) | its turn %.4f / %.4f a degree | now %.0f / %.0f | camera %.1f, %.1f -> %.1f, %.1f',
      math.deg(bodyW), math.deg(cy), math.deg(cp), math.deg(bodyW + relN), math.deg(pN), math.deg(rel), math.deg(relN), sy, sp,
      math.deg(ya), math.deg(pa), rv0.x, rv0.y, nx, ny))
  end
end
WALK_NECK_LOG = false

function walkFpTurn(cam, w, res, dt)
  -- HOW FAR HIS HEAD IS TIPPED FROM UPRIGHT, as it is now (not added up frame by frame: added up, a roll or the
  -- ragdoll left a twist behind - the turns don't undo in another order - and it stayed till he'd been on his feet
  -- a while): the view tipped the same way, all of it while he tumbles, a little of his sway on his feet (eased
  -- between the two). Round the upright it's left to the mouse
  local busy = walkFpBusy(w)
  -- (his head's up: to the top of his head if the model has that end; else the one of his head's own axes that
  -- points up while he's on his feet - picked then, and kept)
  local hu = w.fpUpN
  if not hu and w.fpM then
    if not cam._daUpAx and not busy then
      local bi, bz = 1, 0
      for i = 1, 3 do local z = w.fpM[i].z / math.max(1e-6, w.fpM[i]:length()); if math.abs(z) > math.abs(bz) then bi, bz = i, z end end
      if math.abs(bz) > 0.7 then cam._daUpAx = { i = bi, s = bz > 0 and 1 or -1 } end
    end
    local A = cam._daUpAx
    if A then hu = (w.fpM[A.i] * A.s):normalized() end
  end
  if not (WALK_FP_TILT and hu) then cam._daTiltK, cam._daTiltAx = nil, nil; return end
  local kT = busy and WALK_FP_TILT_BUSY or WALK_FP_TILT_WALK
  local k = cam._daTiltK or kT
  k = k + (kT - k) * math.min(1, dt / math.max(0.01, WALK_FP_TILT_BACK))
  cam._daTiltK = k
  -- (how he holds his head on his feet - leant a little forward, say: learnt in his body's own frame while he's on
  -- his feet, that's 'upright' for the view - so it doesn't tip the moment he jumps)
  local up = vec3(0, 0, 1)
  if w.bodyYawOut and w.L and w.B then
    local bf = w.B * -math.cos(w.bodyYawOut) + w.L * math.sin(w.bodyYawOut)
    bf = vec3(bf.x, bf.y, 0)
    if bf:length() > 1e-4 then
      bf = bf:normalized()
      local br = bf:cross(vec3(0, 0, 1))
      local loc = vec3(hu:dot(br), hu:dot(bf), hu.z)
      local R0 = cam._daUpRef or vec3(0, 0, 1)
      if not busy and dt > 0 then R0 = R0 + (loc - R0) * math.min(1, dt / 1.0) end
      cam._daUpRef = R0
      local rw = br * R0.x + bf * R0.y + vec3(0, 0, R0.z)
      if rw:length() > 1e-4 then up = rw:normalized() end
    end
  end
  local c = math.max(-1, math.min(1, up:dot(hu)))
  local ang = math.acos(c)
  local ax = up:cross(hu)
  -- (upside down the turn's axis is anyone's: the last one kept, so the view doesn't spin)
  if ax:length() < 0.05 and cam._daTiltAx then ax = cam._daTiltAx
  elseif ax:length() < 1e-6 then ax, ang = vec3(1, 0, 0), 0
  else ax = ax:normalized() end
  cam._daTiltAx = ax
  local a = ang * k
  local f, u = res.rot * vec3(0, 1, 0), res.rot * vec3(0, 0, 1)
  f, u = rotAround(f, ax, a), rotAround(u, ax, a)
  -- (tumbling, a dance: the view looks where his eyes do - his face's way (minus his head's y axis) and the top of
  -- his head (its z), his looking toward the view taken out - with the mouse's small nudge round that; blended in
  -- with cam._daHeadK, as the eyes' place is)
  local hk = cam._daHeadK or 0
  local M_ = w.fpM
  if hk > 1e-3 and M_ then
    local hf, hu = (M_[2] * -1):normalized(), M_[3]:normalized()
    local N_ = cam._daNudge
    if N_ then
      if math.abs(N_.y) > 1e-5 then hf = rotAround(hf, hu, N_.y) end
      if math.abs(N_.p) > 1e-5 then
        local rt = hf:cross(hu)
        if rt:length() > 1e-6 then rt = rt:normalized(); hf, hu = rotAround(hf, rt, N_.p), rotAround(hu, rt, N_.p) end
      end
    end
    f = (f * (1 - hk) + hf * hk)
    u = (u * (1 - hk) + hu * hk)
    if f:length() < 1e-4 or u:length() < 1e-4 then return end
    f, u = f:normalized(), u:normalized()
  end
  if quatFromDir then res.rot = quatFromDir(f, u) end
  local fz = math.max(-1, math.min(1, f.z))
  cam._daLastView = { y = math.atan2(f.y, f.x), p = math.asin(fz) }
end

local function walkCamApply(cam, data)
  if not walkCam.loaded then pcall(walkCamLoad) end           -- (your first / third person choice, from the start - not only once DARS was opened)
  local pl = (data and data.player) or 0
  local cfgP = (playerCtxs and playerCtxs[pl] and playerCtxs[pl].cfg) or cfg or {}
  local res = data.res
  if not (res and res.pos and res.rot) then return end
  local dt = data.dtReal or data.dtSim or 0.016
  -- climbing: the camera goes with the body (the walker stays put till he's up)
  local okW, w = pcall(function() return walkers[data.veh:getId()] end)
  if okW and w then
    local f = res.rot * vec3(0, 1, 0)
    if abs(f.x) + abs(f.y) > 1e-4 then w.camFwd = vec3(f.x, f.y, 0):normalized(); w.camT = w.clock or 0 end
    w.camPitch = math.asin(math.max(-1, math.min(1, f.z / math.max(1e-6, f:length()))))
  end
  if M._unloading or cfgP.enabled == false then cam._daDist, cam._daEye = nil, nil; return end
  -- (a rider carried on another player's walker: his eye at the carry place on the carrier's back / shoulders -
  -- the view turns with the mouse as the walker's camera does)
  if data and data.veh and darsIsCarryRider and darsIsCarryRider(data.veh:getId(), pl) then
    local vid = data.veh:getId()
    local eyeL = darsSeatEyeLocal and darsSeatEyeLocal(vid, PAX_CARRY_SEAT, pl)
    local vmd = core_vehicle_manager and core_vehicle_manager.getVehicleData(vid)
    local rn = vmd and vmd.vdata and vmd.vdata.refNodes and vmd.vdata.refNodes[0]
    if eyeL and rn then
      local vp = vec3(data.veh:getPositionXYZ())
      local ref = vp + vec3(data.veh:getNodePositionXYZ(rn.ref))
      local left = vp + vec3(data.veh:getNodePositionXYZ(rn.left))
      local back = vp + vec3(data.veh:getNodePositionXYZ(rn.back))
      local L, B, U = basisFrom(ref, left, back)
      res.pos = ref + L * eyeL.x + B * eyeL.y + U * eyeL.z
      cam._daDist, cam._daEye = nil, nil
      return
    end
  end
  -- (the pistol's kick - 34_pistol: each shot the view thrown up and a little aside, settling back - quick shots
  -- climb; aim on through it)
  if okW and w and pistolViewKick and quatFromDir then
    local okK, kp, ky = pcall(pistolViewKick, w)
    if okK and kp and (abs(kp) + abs(ky)) > 1e-5 then
      local f = res.rot * vec3(0, 1, 0)
      local upW = vec3(0, 0, 1)
      local rt = f:cross(upW)
      if rt:length() > 1e-4 then
        rt = rt:normalized()
        local uc = rt:cross(f):normalized()
        local f2 = (f * math.cos(kp) + uc * math.sin(kp)):normalized()
        local c, s_ = math.cos(ky), math.sin(ky)
        f2 = vec3(f2.x * c - f2.y * s_, f2.x * s_ + f2.y * c, f2.z)
        local rt2 = f2:cross(upW)
        if rt2:length() > 1e-4 then res.rot = quatFromDir(f2, rt2:normalized():cross(f2):normalized()) end
      end
    end
  end
  -- (the walker's position shakes a little frame to frame - its ball on the ground, moved along
  -- while climbing: the camera eased after it, ~0.06 s - a big jump (respawn, teleport) taken at once)
  local raw = vec3(res.pos)
  -- the camera goes with the body as it's shown, not the walker's ball: climbing, vaulting, jumping,
  -- falling, the ragdoll - and a moment after (the ball drops off a ledge / bounces while the body
  -- is still where the animation put it). Walking, it learns how far the eye is above the shown
  -- hips; a traversal keeps 17_trav's smooth ground line, but never further than WALKCAM_BODY_MAX
  -- from the body (a vault / mantle on to a drop: the camera used to go down the drop at once)
  if okW and w and w.refPos and w.hipsLocal and w.L and w.B then
    local up = w.U or vec3(0, 0, 1)
    local hw = w.refPos + w.L * w.hipsLocal.x + w.B * w.hipsLocal.y + up * w.hipsLocal.z
    local hz = hw.z
    -- (climbing / hanging: the hips where the climb puts them - steady - not as drawn last frame, its
    -- small shifts frame to frame shaking the whole view, the walker and the body with it)
    if WALKCAM_CLIMB_ROOT and w.climb and w.climbRoot then hz = w.climbRoot.z end
    local busy = w.climb or w.jump or w.rag or w.ko or (w.air or 0) > 0 or w.inAir
    local now = w.clock or 0
    if busy then w.camBodyT = now end
    -- (from the walker's own height to the body's and back eased over WALKCAM_SRC_T, not switched in one
    -- frame: lying after the dive and sliding off a ledge, landing, the ragdoll starting - each a pop of
    -- the camera up / down by the gap between the two)
    local useBody = false
    if not busy and (now - (w.camBodyT or -9)) > 0.7 then
      local off = raw.z - hz
      w.camEyeOff = w.camEyeOff and (w.camEyeOff + (off - w.camEyeOff) * math.min(1, dt * 4)) or off
    elseif w.camEyeOff then useBody = true end
    local k = w.camSrcK or 0
    k = k + ((useBody and 1 or 0) - k) * math.min(1, dt / WALKCAM_SRC_T)
    if not WALKCAM_SRC_T or WALKCAM_SRC_T <= 0 then k = useBody and 1 or 0 end
    w.camSrcK = k
    if w.camEyeOff and k > 1e-3 then
      local eye = hz + w.camEyeOff
      local zb
      if w.climb and w.climb.phase == 'trav' and w.travCamLift then
        local line = raw.z - w.travCamLift
        zb = math.max(eye - WALKCAM_BODY_MAX, math.min(eye + 0.3, line))
      else
        zb = eye
      end
      raw.z = raw.z + (zb - raw.z) * k
      -- (and across: the shown body far off the walker - a jump across that the walker didn't make with
      -- him, the ragdoll taking over before the walker's brought to it: the eye kept with the body, not
      -- left at the walker and then thrown the whole way in one frame when it's put there)
      local base = (WALKCAM_CLIMB_ROOT and w.climb and w.climbRoot) or hw
      local dx, dy = base.x - w.refPos.x, base.y - w.refPos.y
      local dd = math.sqrt(dx * dx + dy * dy)
      local kx = k * smooth((dd - WALKCAM_BODY_XY[1]) / (WALKCAM_BODY_XY[2] - WALKCAM_BODY_XY[1]))
      if kx > 1e-3 then raw.x, raw.y = raw.x + dx * kx, raw.y + dy * kx end
    end
  end
  -- (a sudden jump of the eye that the motion doesn't explain - the body / walker switched over in
  -- one frame: into the ragdoll, a fall, a climb's start or end - taken out and eased back in over
  -- WALKCAM_JUMP_EASE s instead of the camera popping there and back. Its motion so far kept:
  -- falling fast is no jump. A real teleport (respawn, > 6 m) is taken at once)
  if WALKCAM_JUMP_MAX and dt > 0 then
    local pr = cam._daRaw
    local jo = cam._daJump or vec3(0, 0, 0)
    if pr then
      local d = raw - pr
      local dv = cam._daRawD or d
      local odd = d - dv
      local ol = odd:length()
      if d:length() > 6 then jo = vec3(0, 0, 0)
      elseif ol > WALKCAM_JUMP_MAX and d:length() > dv:length() + WALKCAM_JUMP_MAX * 0.5 then   -- (moving on further than it was - not stopping: a landing's stop is real)
        jo = jo - odd
        if okW and w and (w.clock or 0) - (w.camJumpLogT or -9) > 2 then
          w.camJumpLogT = w.clock or 0
          log('I', logTag, string.format('Walking camera: a %.2f m jump of the eye smoothed out (%s)', ol,
            w.rag and 'ragdoll' or w.climb and ('climb ' .. tostring(w.climb.phase)) or w.jump and 'jump' or (w.inAir or (w.air or 0) > 0) and 'in the air' or 'on foot'))
        end
        d = dv
      end
      cam._daRawD = d
    end
    cam._daRaw = vec3(raw)
    local jl = jo:length()
    if jl > 1e-3 then jo = jo * math.exp(-dt / WALKCAM_JUMP_EASE); raw = raw + jo else jo = vec3(0, 0, 0) end
    cam._daJump = jo
  end
  local se = cam._daEye
  -- (its steady motion carried along - falling at 35 m/s the easing alone trailed metres behind, past the
  -- 1.5 m snap, and kept snapping on to him; only the shake about that motion is eased out)
  local pv = cam._daEyeRaw
  local vel = cam._daEyeVel or vec3(0, 0, 0)
  local cl_k = 0
  if pv and dt > 0 then
    local mv = (raw - pv) * (1 / dt)
    if mv:length() > 80 then mv = vel end                          -- (a teleport: not a speed)
    vel = vel + (mv - vel) * math.min(1, dt / WALKCAM_VEL_EASE)
    -- (only a real speed carried - falling, running: a shake of a few cm a frame is no speed - carried, it
    -- shook the view all the more)
    local vl_ = vel:length()
    if vl_ < WALKCAM_VEL_MIN then cl_k = 0 else cl_k = math.min(1, (vl_ - WALKCAM_VEL_MIN) / WALKCAM_VEL_MIN) end
  end
  cam._daEyeRaw = vec3(raw)
  cam._daEyeVel = vel
  if not se or (raw - se):length() > 1.5 or dt <= 0 then se = raw
  else
    se = se + vel * (dt * (cl_k or 1))
    local kh, kv = 1 - math.exp(-dt / WALKCAM_EASE_H), 1 - math.exp(-dt / WALKCAM_EASE_V)
    se = vec3(se.x + (raw.x - se.x) * kh, se.y + (raw.y - se.y) * kh, se.z + (raw.z - se.z) * kv)
  end
  cam._daEye = se
  res.pos = se
  if not walkCamThird(pl) then
    cam._daDist = nil
    -- FIRST PERSON: at his eyes, as his head is drawn - its bob, lean, crouch, turn - not the walker's own eye point
    -- (that sat in his neck: looking down you saw into his chest). In front of the head bone by WALK_FP_FWD (the
    -- way you look) and up its own line by WALK_FP_UP; eased only a touch (WALK_FP_EASE)
    if WALK_FP_HEAD and okW and w and w.fpHead and w.fpT and os.clock() - w.fpT < 0.25 then
      local up = (w.fpTop and (w.fpTop - w.fpHead):length() > 1e-3) and (w.fpTop - w.fpHead):normalized() or vec3(0, 0, 1)
      local f = res.rot * vec3(0, 1, 0)
      local fh = vec3(f.x, f.y, 0)
      fh = fh:length() > 1e-4 and fh:normalized() or vec3(0, 1, 0)
      -- (looking down: further ahead - from just in front of the head you looked down into his neck; and carried on
      -- by how far he's gone since his head was placed - running, a frame late it was ~10 cm behind him, in his neck)
      local down = math.max(0, -(f.z / math.max(1e-6, f:length())))
      local eye = w.fpHead + up * WALK_FP_UP + fh * (WALK_FP_FWD + WALK_FP_DOWN_FWD * down)
      -- (tumbling - the ragdoll, rolls: his face isn't where you look - the eyes put by his head's own axes, its up
      -- and the way his face points (learnt on his feet: which of its axes point up / ahead), eased in and out)
      local R_ = w.fpRaw
      -- (his face: the model stands facing -y, up +z, every bone's axes the model's own in that pose - so his face
      -- points along minus his head's y axis, the top of his head along its z)
      local hk = cam._daHeadK or 0
      hk = hk + (((walkFpBusy(w) and R_) and 1 or 0) - hk) * math.min(1, dt / 0.15)
      cam._daHeadK = hk
      if hk > 1e-3 and R_ then
        local hu_, hf_ = R_[3]:normalized(), (R_[2] * -1):normalized()
        local eyeH = w.fpHead + hu_ * WALK_FP_UP + hf_ * WALK_FP_FWD
        eye = eye + (eyeH - eye) * hk
      end
      -- (carried on by how far he's gone since his head was placed: his head's own speed - the walker's, on his feet)
      local age = math.min(0.1, math.max(0, os.clock() - w.fpT))
      local vel = w.fpHeadV or cam._daEyeVel
      if vel then eye = eye + vel * age end
      local cur = cam._daFp
      if not cur or (eye - cur):length() > 0.5 or dt <= 0 then cur = eye
      else cur = cur + (eye - cur) * math.min(1, dt / ((cam._daHeadK or 0) > 0.5 and 0.01 or WALK_FP_EASE)) end
      cam._daFp = cur
      res.pos = cur
      w.fpCamT = os.clock()
      pcall(walkFpNeck, cam, w, res, dt)
      pcall(walkFpTurn, cam, w, res, dt)
      if walkCam.fovOn and tonumber(walkCam.fov) then res.fov = math.max(40, math.min(120, tonumber(walkCam.fov))) end
      -- (aiming the pistol - 34_pistol: the view narrower)
      local ak = (pistolAimK and okW and w) and pistolAimK(w) or 0
      if ak > 0.001 then res.fov = (tonumber(res.fov) or 70) * (1 - (1 - (pistolFovAim and w and pistolFovAim(w) or PISTOL_FOV_AIM or 0.78)) * ak) end
      -- (aimed: the eye right behind the sights - where the gun puts it, the gun on his hands this frame)
      if ak > 0.001 and pistolAdsEye then
        local okE, eA = pcall(pistolAdsEye, w, vel, age)
        if okE and eA then res.pos = res.pos + (eA - res.pos) * ak end
      end
      -- (the way you're looking - mouse, kick and all - kept for the gun: the camera runs after the mod's pre-render,
      -- so his arms are posed next frame with this. Aimed, the view then goes the way the gun was posed THIS frame -
      -- the gun drawn and the view one, however fast you turn; your turn shows a frame later, not the gun sliding)
      local fWant = res.rot * vec3(0, 1, 0)
      w.camWantF, w.camWantT = fWant, os.clock()
      if ak > 0.001 and pistolAdsView then
        local okV, fG = pcall(pistolAdsView, w)
        if okV and fG then
          local f = (fWant + (fG - fWant) * ak):normalized()
          local u0 = res.rot * vec3(0, 0, 1)
          local u = u0 - f * u0:dot(f)
          if u:length() > 1e-4 and quatFromDir then res.rot = quatFromDir(f, u:normalized()) end
        end
      end
    else cam._daFp = nil end
    return
  end
  local eye = vec3(res.pos)
  local fwd = res.rot * vec3(0, 1, 0)
  local up = vec3(0, 0, 1)
  local right = fwd:cross(up)
  right = right:length() > 1e-4 and right:normalized() or vec3(1, 0, 0)
  local pivot = eye - vec3(0, 0, 0.1)                              -- about the top of the neck
  -- (aiming the pistol - 34_pistol: in closer over his right shoulder, the view a little narrower)
  local ak = (pistolAimK and okW and w) and pistolAimK(w) or 0
  local camD = walkCam.dist * (1 - 0.45 * ak)
  local camS = walkCam.side + (math.max(walkCam.side, 0.45) - walkCam.side) * ak
  if ak > 0.001 then res.fov = (tonumber(res.fov) or 70) * (1 - (1 - (pistolFovAim and w and pistolFovAim(w) or PISTOL_FOV_AIM or 0.78)) * 0.6 * ak) end
  local want = pivot - fwd * camD + up * 0.3 + right * camS
  local d = want - pivot
  local L = d:length()
  if L < 1e-3 then return end
  local dir = d * (1 / L)
  local reach = L
  local okR, hit = pcall(castRayStatic, pivot, dir, L + 0.25)
  if okR and hit and hit < L + 0.25 then reach = max(0.25, hit - 0.25) end
  -- in quickly when something's in the way, back out smoothly
  local cur = cam._daDist or reach
  if reach < cur then cur = reach else cur = cur + (reach - cur) * min(1, dt * 3) end
  cam._daDist = cur
  res.pos = pivot + dir * cur
end

-- a carried rider's camera shares the carrier's unicycle: its view still turns with his mouse, but it must NOT
-- send its camera direction to the unicycle's playerController (that would steer the carrier's walk wherever the
-- rider looks). A thin proxy around data.veh for the camera update drops only that one command.
local function carryVehProxy(veh)
  return setmetatable({}, { __index = function(_, k)
    if k == 'queueLuaCommand' then
      return function(_, cmd)
        if type(cmd) == 'string' and cmd:find('setCameraControlData', 1, true) then return end
        return veh:queueLuaCommand(cmd)
      end
    end
    if k == 'getId' then return function() return veh:getId() end end
    if k == 'getPositionXYZ' then return function() return veh:getPositionXYZ() end end
    if k == 'getNodePositionXYZ' then return function(_, n) return veh:getNodePositionXYZ(n) end end
    if k == 'getPosition' then return function() return veh:getPosition() end end
    if k == 'getVelocity' then return function() return veh:getVelocity() end end
    local v = veh[k]
    if type(v) == 'function' then return function(_, ...) return v(veh, ...) end end
    return function(_, ...) return veh[k](veh, ...) end
  end })
end

-- wraps the walker's camera (once per camera object - in multiseat each player's own context has its own)
function walkCamHook(veh, player)
  if M._unloading then return end
  local pl = tonumber(player) or DARS_CUR_PLAYER or 0
  local okC, cd = pcall(core_camera.getCameraDataById, veh:getId(), darsPlayerCtxId(pl))
  local cam = okC and cd and cd.unicycle
  if not cam or rawget(cam, '_daWrap') then return end
  local orig = cam.update
  if type(orig) ~= 'function' then return end
  cam._daWrap = true
  cam._daPlayer = pl
  cam.update = function(self, data)
    local dp = (data and data.player) or pl
    local darg = data
    if data and data.veh and darsIsCarryRider then
      local okI, vid = pcall(function() return data.veh:getId() end)
      if okI and vid and darsIsCarryRider(vid, dp) then
        local d2 = {}
        for k, v in pairs(data) do d2[k] = v end
        d2.veh = carryVehProxy(data.veh)
        darg = d2
      end
    end
    -- (the emote wheel open: the camera's turn becomes its pointer, the camera held still)
    local emSaved = (emoteCamPre and not M._unloading) and emoteCamPre(self, dp) or nil
    local r = orig(self, darg)
    if emSaved and emoteCamPost then pcall(emoteCamPost, self, darg, emSaved, dp) end
    if not M._unloading then
      local okA, eA = pcall(walkCamApply, self, darg)
      if not okA and not walkCamErr then walkCamErr = eA; log('W', logTag, 'Walking camera: ' .. tostring(eA)) end
    end
    return r
  end
  walkCamWrapped[#walkCamWrapped + 1] = cam
end

-- mod switched off: the walking cameras go back to the game's own
function walkCamUnhook()
  for _, cam in ipairs(walkCamWrapped) do
    pcall(function() cam.update = nil; cam._daWrap = nil; cam._daDist = nil end)
  end
  walkCamWrapped = {}
end

function M.walkCamToggle(player) walkCamSet('toggle', nil, tonumber(player) or 0) end

-- the normal change-camera key (C) while on foot switches first / third person
function darsWrapCameraSwitch()
  local cc = core_camera
  if not (cc and type(cc.setVehicleCameraByIndexOffset) == 'function') or cc._darsSwitchWrapped then return end
  local orig = cc.setVehicleCameraByIndexOffset
  cc.setVehicleCameraByIndexOffset = function(player, ...)
    DARS_LAST_CAM_PLAYER = tonumber(player) or 0
    return orig(player, ...)
  end
  cc._darsSwitchWrapped = true
end
M.trackCamMode = function()
  if M._unloading then return end
  pcall(darsWrapCameraSwitch)
  local p = DARS_LAST_CAM_PLAYER
  if p then
    if walkerOnFoot(p) then walkCamSet('toggle', nil, p) end
    return
  end
  for _, pl in ipairs(darsPlayers()) do if walkerOnFoot(pl) then walkCamSet('toggle', nil, pl); return end end
end

M._walkerPose = walkerPose
