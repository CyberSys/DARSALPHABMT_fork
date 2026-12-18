-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 16: motion matching for the walking character's locomotion
-- Loaded by lua/ge/extensions/driverArms.lua; all parts share one environment, so a name
-- defined at the top level of one part is visible in all the others.
--
-- Instead of a blend of walk / jog / run / strafe loops by speed and direction plus hand-made
-- start / stop / turn rules, every frame of the locomotion clips goes into a database with what it
-- looks like (where the feet are and how they move) and where it goes (the body's path and facing
-- over the next second). A few times a second the frame that best fits both his pose right now and
-- the path his keys, speed and camera say he'll take is searched for; if it's another clip (or far
-- on in this one) he goes over to it, eased by an offset that dies away (inertialization) - turns
-- on the spot, the running turn, the run-to-stop come up by themselves when the path asks for them.
-- Loops are played at the rate that keeps the feet planted; a turn clip's own turn is the body's,
-- stretched to end facing where he's heading. (Always on: the older speed / direction blend is gone.)
local abs, min, max, sqrt, floor = math.abs, math.min, math.max, math.sqrt, math.floor
local sin, cos = math.sin, math.cos
local atan2 = math.atan2 or math.atan
local ipairs, pairs, pcall, type = ipairs, pairs, pcall, type

MM_SEARCH_T = 0.1                        -- search this often (s)
MM_TRAJ = { 0.33, 0.67, 1.0 }            -- the path's points ahead (s)
MM_W_POS, MM_W_VEL, MM_W_FACE = 1.0, 1.6, 1.5    -- feature weights: path, speed now, facing
MM_W_FOOT, MM_W_FVEL = 0.6, 0.5          -- ... feet: where, how they move
MM_JOG_PREF = 3.0                        -- jogging forward: every clip but the jog costs this much more
MM_JOG_MIN = 1.8                         -- ... from this speed (m/s)
MM_BIAS = 0.3                            -- the clip playing now: its cost counts this much less (no flicking)
MM_SAME_T = 0.27                         -- a best frame this close on in the same clip: just carry on (s)
MM_COMMIT = 0.7                          -- a turn / stop started plays this share of the way at least ...
MM_MIN_HOLD = 0.25                       -- a clip just picked plays at least this long (s) ...
MM_COMMIT_DV = 1.5                       -- ... unless the wanted speed changes this much (m/s)
MM_TURN_MIN = 20                         -- a clip turns the body only with this much turn still to come (deg)
MM_TURN_K = { 0.75, 1.3 }                -- baked clips: their turn stretched this much at most to end facing the way he's heading
MM_RATE_MIN, MM_RATE_MAX = 0.85, 1.15     -- baked clips: played this much slower / faster at most to keep pace (the sample's
                                         -- Motion Matching node: PlayRate 0.85 - 1.15)
MM_REPLAY_T = 0.6                        -- a one-off clip played out: not picked again for this long (s)
MM_TAIL_T = 0.27                         -- a one-off clip isn't started in its last this long (s)
MM_BLEND = 0.5                           -- going over to another clip: eased over this long (s; the sample's MM blend time on the ground)
MM_VEL_TAU = 0.25                        -- the walker's speed comes round this fast (s): the path ahead
MM_FACE_TAU_MM = 0.15                    -- ... the baked clips' root turns faster (the body follows it within the clip)
MM_FACE_TAU = 0.45                       -- the body's facing comes round this fast (s)
MM_MOVE_TURN = math.rad(110)             -- on the move: a turn clip only for an about-turn of this much or more
MM_ROW_STEP = 2                          -- baked clips: every n-th frame in the database (they're 15 fps)
MM_ACC_LOOK = 0.5                        -- speeding up: the speed wanted taken this far on (s)
MM_STAND_TURN = math.rad(50)             -- standing: a turn up to this much is the upper body's (no turn clip - the sample's ShouldTurnInPlace: 50 deg)

-- extra clips baked in as mm_* (motion-matching sets - starts, stops, pivots ...): their own root motion

function mmEnabled() return true end

local function fwdOf(a) return sin(a), -cos(a) end                -- the body's forward after turning a (rad)
local function rot(x, y, a) local c, s = cos(a), sin(a); return x * c - y * s, x * s + y * c end

-- a clip's root (the body on the ground) at each frame: turn so far (rad), velocity (body frame of
-- that frame's facing, m/s) - from its yaw / speed tracks, or its kind
local function rootTrack(clip, kind, dx, dy, spd, mir)
  local n = clip.n
  local yaw, vel = {}, {}
  local sg = mir and -1 or 1
  for f = 0, n - 1 do
    local y = clip.yaw and math.rad(clip.yaw[f + 1] or 0) * sg or 0
    yaw[f] = y
    local vx, vy
    if clip.rootV then
      vx, vy = clip.rootV[f + 1][1] * sg, clip.rootV[f + 1][2]   -- (baked root motion, body frame)
    elseif clip.hs then
      vx, vy = 0, -(clip.hs[f + 1] or 0)
    else
      vx, vy = dx * spd * sg, dy * spd
    end
    vel[f] = { vx, vy }
  end
  return yaw, vel
end

-- what a clip is for (the chooser's sets - as Unreal's sample splits its databases): idle, a turn
-- on the spot, a loop, a start, a stop, a pivot, a turn / arc on the move, a gait transition
function mmCatOf(name)
  if name == 'jog' then return 'loop' end
  if name:find('stand_idle') then return 'idle' end
  if name:find('stand_turn') then return 'idleturn' end
  if name:find('_loop') then return 'loop' end
  if name:find('_start') then return 'start' end
  if name:find('_stop') then return 'stop' end
  if name:find('_pivot') then return 'pivot' end
  if name:find('transition') then return 'trans' end
  if name:find('_turn_') or name:find('_arc_') then return 'turn' end
  return 'other'
end

-- the chooser: which sets may be searched now (Unreal-style clips only). Standing: idle / turning
-- on the spot (a stop playing out finishes); let go on the move: the stops; a key the other way
-- on the move: the pivots; setting off: the starts (and loops); going: the loops - the turns /
-- arcs when the camera swings him round, the gait transitions just after a gait change. A one-off
-- clip under way may carry on in its own set.
MM_PIVOT_ANG = math.rad(110)             -- the keys this far round from where he's going (on the move): a pivot
MM_TURN_OFF = math.rad(40)               -- the camera this far round from the body on the move: the turns / arcs too
MM_TRANS_T = 1.0                         -- a gait change: the transitions for this long (s)
MM_CARRY_T = { start = 0.7, pivot = 0.9, turn = 1.0, trans = 0.8 }   -- a one-off carries on in its own set this long at most (s)
-- the sample's rules (SandboxCharacter_Mover_ABP): moving - his speed or the one coming over 0.1 m/s;
-- starting - the speed half a second on at least 1 m/s over now, from under 1 m/s; turning in place
-- - the facing to come 50 deg or more round, standing (under 0.5 m/s); a spin - 130 deg or more round
-- at 1.5 m/s or more
MM_MOVING_V = 0.1
MM_START_DV, MM_START_V = 1.0, 1.0
MM_TIP_ANG, MM_TIP_V = math.rad(50), 0.5
MM_SPIN_ANG, MM_SPIN_V = math.rad(130), 1.5
-- his speed a moment on (the movement model, 0.45 s - the sample's FutureVelocity, 0.4 - 0.5 s)
local function futureSpeed(w)
  if not (moveModelOn() and w.moveV and w.v) then return nil end
  local dx, dy, _, g = moveWanted(w)
  local vx, vy = w.moveV[1], w.moveV[2]
  for _ = 1, 9 do vx, vy = moveStep(vx, vy, dx, dy, 0.05, g) end
  return sqrt(vx * vx + vy * vy)
end
function mmAllowed(w, spd, st, rawOff)
  local inp = walkerInput[w.vid] or {}
  local ix, iy = inp.x or 0, inp.y or 0
  local keys = ix * ix + iy * iy > 0.15 * 0.15
  local now = w.clock or 0
  local g = walkerTier and walkerTier[w.vid] or 1
  if w.mmGaitPrev ~= g then w.mmGaitPrev, w.mmGaitT = g, now end
  local A = {}
  local going = st and not st.ended
  local fut = futureSpeed(w) or (keys and DRIVE_SPEED[g] or 0)
  local moving = spd > MM_MOVING_V or (keys and fut > MM_MOVING_V)
  if not keys then
    if spd < 0.3 then
      -- (standing: the idles; the turns in place only for a real turn to come)
      A.idle = true
      if abs(rawOff or 0) >= MM_TIP_ANG and spd < MM_TIP_V then A.idleturn = true end
      if going and (st.cat == 'stop' or st.cat == 'idleturn') then A[st.cat] = true end
    else
      A.stop = true
      if spd < 0.6 then A.idle = true end
    end
    return A
  end
  local dx, dy = moveWanted(w)
  local vx, vy = w.v and w.v.x or 0, w.v and w.v.y or 0
  local ang = 0
  if spd > 0.3 and (dx * dx + dy * dy) > 0.01 then ang = abs(atan2(vx * dy - vy * dx, vx * dx + vy * dy)) end
  if spd > 1.0 and ang > MM_PIVOT_ANG then
    A.pivot = true
  elseif spd <= MM_START_V and fut >= spd + MM_START_DV and (not st or st.cat == 'idle' or st.cat == 'idleturn' or st.cat == 'start' or st.cat == 'stop') then
    A.start, A.loop = true, true
  elseif not moving then
    A.idle = true
    if abs(rawOff or 0) >= MM_TIP_ANG then A.idleturn = true end
  else
    A.loop = true
    if abs(rawOff or 0) > MM_TURN_OFF then A.turn = true end
    -- (a spin: about-turn at speed - the turn set's big ones)
    if abs(rawOff or 0) >= MM_SPIN_ANG and spd >= MM_SPIN_V then A.turn = true end
    if w.mmGaitT and now - w.mmGaitT < MM_TRANS_T then A.trans = true end
  end
  -- (a one-off under way carries on in its own set a while - its main part, not its long tail)
  if going and (st.cat == 'pivot' or st.cat == 'start' or st.cat == 'turn' or st.cat == 'trans') and now - (st.t0 or now) < (MM_CARRY_T[st.cat] or 0.8) then A[st.cat] = true end
  return A
end

-- the database (built once, the first time it's wanted)
mmDB = nil
-- THE SEARCH DATA BUILT AHEAD: while he drives (the clips already loaded), a few ms of it a frame - so the
-- F key (out of the car) finds it ready, no ~0.3 s hitch. Asked for before it's done: finished there and then
MM_SLICE = 0.003                         -- (s of building a frame)
local mmCo, mmSliceT = nil, 0
local function mmYield(yieldy)
  if yieldy and os.clock() - mmSliceT > MM_SLICE then coroutine.yield(); mmSliceT = os.clock() end
end
local mmBuildInner
function mmPrewarm()
  if mmDB ~= nil then return end
  if not mmCo then
    if not (botClipsLoaded and botClipsLoaded()) then return end
    local B, C = botData(), botClips()
    if not (B and C) then return end
    mmCo = coroutine.create(function() mmBuildInner(B, C, true) end)
  end
  mmSliceT = os.clock()
  local ok, e = coroutine.resume(mmCo)
  if not ok then log('W', logTag, 'Motion matching (built ahead): ' .. tostring(e)); mmCo = nil; mmDB = false
  elseif coroutine.status(mmCo) == 'dead' then mmCo = nil end
end
function mmBuild(B, C)
  if mmCo then
    -- (being built ahead: finished now)
    while mmCo do
      local ok, e = coroutine.resume(mmCo)
      if not ok then log('W', logTag, 'Motion matching: ' .. tostring(e)); mmCo = nil; mmDB = false
      elseif coroutine.status(mmCo) == 'dead' then mmCo = nil end
    end
  end
  if mmDB ~= nil then return mmDB or nil end
  return mmBuildInner(B, C, false)
end
mmBuildInner = function(B, C, yieldy)
  if mmDB ~= nil then return mmDB or nil end
  if not yieldy then mmDB = false end
  local iL, iR = B.idx.LeftFoot, B.idx.RightFoot
  if not (iL and iR) then return nil end
  local roles = {}
  -- (motion-matching clips baked in - mm_*, e.g. the Game Animation Sample's: those alone, one style)
  local hasMM = false
  for name, c in pairs(C) do if type(name) == 'string' and name:sub(1, 3) == 'mm_' and type(c) == 'table' and c.rootV then hasMM = true; break end end
  -- (with them: the jog is still the Mixamo one - its speed as the sample's jog for the search,
  -- played at the rate that keeps its feet planted at the walker's own speed)
  if hasMM and C.jog then roles[#roles + 1] = { 'jog', 'loop', 0, -1, mmSpeedMap(2.6), false, MM_ROW_STEP } end
  for name, c in pairs(C) do
    if type(name) == 'string' and name:sub(1, 3) == 'mm_' and type(c) == 'table' and c.rootV then
      roles[#roles + 1] = { name, c.loop and 'loop' or 'clip', 0, 0, 0, false, MM_ROW_STEP }    -- (left / right versions are their own clips)
    end
  end
  local E, rows = {}, {}
  local t0 = os.clock()
  for _, r in ipairs(roles) do
    local clip = C[r[1]]
    if clip and clip.frames and clip.n and clip.n > 2 then
      local kind, spd = r[2], r[5]
      local mirs = r[6] and { false, true } or { false }
      for _, mir in ipairs(mirs) do
        local yaw, vel = rootTrack(clip, kind, r[3], r[4], spd, mir)
        local n, fps = clip.n, clip.fps or 30
        -- loops play at the rate that keeps the feet planted at the speed they stand for
        local rate = (kind == 'loop' and clip.speed and clip.speed > 0.05 and spd > 0) and (spd / clip.speed) or 1
        -- feet, root frame of each frame
        local feet = {}
        for f = 0, n - 1 do
          if f % 16 == 0 then mmYield(yieldy) end
          local H = botClipFK(B, clip, f, mir)
          local fr = clip.frames[f + 1]
          local hx, hy = (mir and -fr[1] or fr[1]), fr[2]
          feet[f] = { hx + H[iL].x, hy + H[iL].y, H[iL].z, hx + H[iR].x, hy + H[iR].y, H[iR].z }
        end
        local loop = clip.loop
        -- (a one-off clip's settled end - he's stopped moving and turning: not a place to go into it;
        -- standing still, the idle is)
        local settleF = n - 1
        if not loop and clip.rootV then
          settleF = 0
          for f = 0, n - 1 do
            local v = vel[f]
            local turning = f > 0 and abs(yaw[f] - yaw[f - 1]) > 0.004
            if sqrt(v[1] * v[1] + v[2] * v[2]) > 0.08 or turning then settleF = f end
          end
          settleF = min(n - 1, settleF + 2)
        end
        local function fr(f) if loop then return f % n end return min(n - 1, max(0, f)) end
        for f = 0, n - 1, r[7] do
          if f % 32 == 0 then mmYield(yieldy) end
          -- the path ahead: walked through the clip's own frames (on past its end: as it ends)
          local yaw0 = yaw[f]
          local px, py = 0, 0
          local feat = {}
          local cur, k = f, 1
          local dtf = 1 / (fps * rate)
          local tAcc = 0
          for _, T in ipairs(MM_TRAJ) do
            while tAcc < T - 1e-6 do
              local ff = fr(cur)
              local v = vel[ff]
              local a = (yaw[ff] - yaw0)
              local vx, vy = rot(v[1], v[2], a)
              local step = min(dtf, T - tAcc)
              px, py = px + vx * step, py + vy * step
              tAcc = tAcc + step
              cur = cur + 1
            end
            local ff = fr(cur)
            local fx, fy = fwdOf(yaw[ff] - yaw0)
            feat[#feat + 1] = px; feat[#feat + 1] = py
            feat[#feat + 1] = fx; feat[#feat + 1] = fy
          end
          local v0 = vel[f]
          feat[#feat + 1] = v0[1]; feat[#feat + 1] = v0[2]
          -- feet: where (x, y), how they move (x, y, z; at the rate it'll play)
          local a, b, c2 = feet[f], feet[fr(f - 1)], feet[fr(f + 1)]
          local span = ((loop or (f > 0 and f < n - 1)) and 2 or 1) / (fps * rate)
          if not loop and (f == 0) then b = a elseif not loop and f == n - 1 then c2 = a end
          for _, o in ipairs({ 0, 3 }) do
            feat[#feat + 1] = a[o + 1]; feat[#feat + 1] = a[o + 2]
            for d = 1, 3 do feat[#feat + 1] = (c2[o + d] - b[o + d]) / span end
          end
          -- (a one-off clip's last few frames aren't a place to start it: it'd be over at once)
          local tail = ((not loop) and ((n - 1 - f) < MM_TAIL_T * fps or f > settleF)) or (r[8] and f > (clip.turnStart or 0) + r[8])
          rows[#rows + 1] = { clip = clip, name = r[1], f = f, mir = mir, kind = kind, rate = rate, spd = spd, feat = feat, tail = tail, cat = mmCatOf(r[1]) }
        end
      end
    end
  end
  if #rows == 0 then mmDB = false; return nil end
  -- (each feature scaled by how much it varies across the database: comparable units)
  local D = #rows[1].feat
  local mean, sd = {}, {}
  for d = 1, D do
    local s, s2 = 0, 0
    for _, r in ipairs(rows) do s = s + r.feat[d]; s2 = s2 + r.feat[d] * r.feat[d] end
    mean[d] = s / #rows
    sd[d] = sqrt(max(1e-6, s2 / #rows - mean[d] * mean[d]))
  end
  -- (groups share one scale - x and y of a point alike - so directions aren't bent)
  -- (and then weighted: how much each counts)
  local g = #MM_TRAJ * 4 + 2
  local groups = {}
  for i = 1, #MM_TRAJ do groups[#groups + 1] = { MM_W_POS, (i - 1) * 4 + 1, (i - 1) * 4 + 2 }; groups[#groups + 1] = { MM_W_FACE, (i - 1) * 4 + 3, (i - 1) * 4 + 4 } end
  groups[#groups + 1] = { MM_W_VEL, g - 1, g }
  for _, o in ipairs({ g, g + 5 }) do groups[#groups + 1] = { MM_W_FOOT, o + 1, o + 2 }; groups[#groups + 1] = { MM_W_FVEL, o + 3, o + 4, o + 5 } end
  local scale = {}
  for _, gr in ipairs(groups) do
    local s = 0
    for i = 2, #gr do s = s + sd[gr[i]] end
    s = max(0.05, s / (#gr - 1))
    for i = 2, #gr do scale[gr[i]] = gr[1] / s end
  end
  for d = 1, D do scale[d] = scale[d] or 1 end
  for _, r in ipairs(rows) do for d = 1, D do r.feat[d] = r.feat[d] * scale[d] end end
  -- (indexed by set and by clip: a search only goes through the sets it may pick from, finding the
  -- playing clip's row only through its own clip's frames - the whole database each time was most of
  -- the mod's time on foot)
  local byCat, byClip = {}, {}
  for _, r in ipairs(rows) do
    local cc = r.cat or '-'
    byCat[cc] = byCat[cc] or {}; byCat[cc][#byCat[cc] + 1] = r
    byClip[r.clip] = byClip[r.clip] or {}; byClip[r.clip][#byClip[r.clip] + 1] = r
  end
  mmDB = { rows = rows, D = D, scale = scale, iL = iL, iR = iR, hasMM = hasMM, byCat = byCat, byClip = byClip }
  log('I', logTag, string.format('Motion matching: %d frames from the locomotion clips (%.0f ms%s)', #rows, (os.clock() - t0) * 1000, yieldy and ', built ahead a few ms a frame' or ''))
  return mmDB
end

-- the walker's speed -> the baked clips' (walk, jog, run as they were captured)
MM_SPEED_MAP = { { 0, 0 }, { 1.35, 1.65 }, { 2.6, 3.75 }, { 3.9, 5.85 }, { 6.0, 7.5 } }
function mmSpeedMap(v)
  local t = MM_SPEED_MAP
  for i = 1, #t - 1 do
    local a, b = t[i], t[i + 1]
    if v <= b[1] then return a[2] + (b[2] - a[2]) * (v - a[1]) / (b[1] - a[1]) end
  end
  return t[#t][2] + (v - t[#t][1])
end

-- where he's going (body frame): the path ahead from the keys, his speed and the camera
local function mmQuery(db, w, dt, spd, curRow)
  local h = w.lagYaw or 0
  local inp = walkerInput[w.vid] or {}
  local ix, iy = inp.x or 0, inp.y or 0
  local keys = abs(ix) > 0.2 or abs(iy) > 0.2
  -- (the speed he's going at when he goes: what he last cruised at, a walk at least)
  if keys and spd > 0.8 then w.mmGait = max(1.35, (w.mmGait or spd) + (spd - (w.mmGait or spd)) * min(1, dt * 2)) end
  if not keys then w.mmIdleT = (w.mmIdleT or 0) + dt; if w.mmIdleT > 2 then w.mmGait = nil end else w.mmIdleT = 0 end
  -- (speeding up: where that's heading - his speed a moment on, not just now)
  w.mmAcc = (w.mmAcc or 0) + (((spd - (w.mmSpdPrev or spd)) / max(dt, 1e-3)) - (w.mmAcc or 0)) * min(1, dt * 6)
  w.mmSpdPrev = spd
  local want = keys and max(spd + ((spd > 1.5) and max(0, w.mmAcc) * MM_ACC_LOOK or 0), w.mmGait or 1.35) or 0
  local dx, dy = 0, 0
  if keys then local l = sqrt(ix * ix + iy * iy); dx, dy = -ix / l * want, -iy / l * want end
  w.mmWant = { dx, dy }
  -- walker frame -> body frame
  local vx, vy = rot(w.v.x, w.v.y, -h)
  local wx, wy = rot(dx, dy, -h)
  -- (baked clips go at their own pace - the sample's walk ~2.0 m/s, run ~5: the walker's speeds
  -- mapped on to theirs for the search; played at the rate that keeps the feet planted)
  if db.hasMM and not moveModelOn() then
    local function mapV(x, y)
      local l = sqrt(x * x + y * y)
      if l < 1e-4 then return x, y end
      local m = mmSpeedMap(l) / l
      return x * m, y * m
    end
    vx, vy = mapV(vx, vy); wx, wy = mapV(wx, wy)
  end
  -- facing: where the camera looks (standing: a small turn stays the upper body's)
  local tgt = moveFacing and moveFacing(w, spd) or h
  if not tgt then tgt = h end
  local off = wrapPi(tgt - h)
  local rawOff = off
  if spd < 0.6 and not keys and abs(off) <= MM_STAND_TURN and (w.camRest or 0) < 0.45 then off = 0 end
  -- (on the move the body steers round by itself - only a real about-turn asks for a turn clip;
  -- facing the way he goes, the path itself says how he'll turn)
  local moveFaceOn = not walkStrafing(w)                        -- (orient to movement: the body faces his path; strafing: the camera)
  if not moveFaceOn and max(spd, want) > 0.6 and abs(off) < MM_MOVE_TURN then off = 0 end
  local q = {}
  local px, py = 0, 0
  local T0 = 0
  local useModel = moveModelOn() and w.moveV ~= nil
  local mx, my = vx, vy
  if useModel then
    -- (the movement model's own velocity and wanted velocity, body frame: its path exactly as it'll go)
    mx, my = rot(w.moveV[1], w.moveV[2], -h)
    local ddx, ddy, _, gg = moveWanted(w)
    wx, wy = rot(ddx, ddy, -h)
    w.mmGaitNow = gg
    vx, vy = mx, my
  end
  for _, T in ipairs(MM_TRAJ) do
    if useModel then
      local st_ = 1 / 30
      local t_ = T0
      while t_ < T - 1e-6 do
        local h_ = min(st_, T - t_)
        mx, my = moveStep(mx, my, wx, wy, h_, w.mmGaitNow)
        px, py = px + mx * h_, py + my * h_
        t_ = t_ + h_
      end
    else
      -- (the speed comes round from now to wanted: its exact path over the stretch)
      local e0, e1 = math.exp(-T0 / MM_VEL_TAU), math.exp(-T / MM_VEL_TAU)
      local k = MM_VEL_TAU * (e0 - e1)
      px = px + wx * (T - T0) + (vx - wx) * k
      py = py + wy * (T - T0) + (vy - wy) * k
    end
    T0 = T
    local a = off * (1 - math.exp(-T / (db.hasMM and MM_FACE_TAU_MM or MM_FACE_TAU)))
    -- (facing the way he goes: he'll face along his path there)
    if useModel and moveFaceOn and (mx * mx + my * my) > 0.25 then a = atan2(mx, -my) end
    local fx, fy = fwdOf(a)
    q[#q + 1] = px; q[#q + 1] = py
    q[#q + 1] = fx; q[#q + 1] = fy
  end
  q[#q + 1] = vx; q[#q + 1] = vy
  -- the feet as they are now (his last pose, body frame) and how they've been moving
  local B = botData()
  local H = w.poseH
  local yb = w.bodyYawOut or h
  local cur = {}
  if H and H[db.iL] and H[db.iR] then
    for i, bi in ipairs({ db.iL, db.iR }) do
      local x, y = rot(H[bi].x, H[bi].y, -yb)
      cur[i] = { x, y, H[bi].z }
    end
  end
  local prev = w.mmFeet
  w.mmFeet = cur[1] and cur or nil
  for i = 1, 2 do
    local c = cur[i]
    if c then
      local p = prev and prev[i] or c
      q[#q + 1] = c[1]; q[#q + 1] = c[2]
      local idt = 1 / max(dt, 1e-3)
      for d = 1, 3 do q[#q + 1] = (c[d] - p[d]) * idt end
    end
  end
  -- (playing a clip: its frame's feet - what the animation itself is doing, not the finished pose
  -- with its foot locking and easing)
  if curRow then
    local d0 = #MM_TRAJ * 4 + 2
    for d = d0 + 1, db.D do q[d] = curRow.feat[d] / db.scale[d] end
  end
  if #q < db.D then
    -- (no pose yet: the path alone - the feet dims left out of the search)
    for d = #q + 1, db.D do q[d] = false end
  end
  for d = 1, db.D do if q[d] then q[d] = q[d] * db.scale[d] end end
  return q, off, rawOff
end

local function cost(q, feat, D, bound)
  local s = 0
  for d = 1, D do
    local a = q[d]
    if a then
      local e = a - feat[d]; s = s + e * e
      if bound and s > bound then return s end                    -- (already worse than the best: no need to finish)
    end
  end
  return s
end

-- the row for a clip / frame / mirror (nearest frame in the database)
local function rowOf(db, st)
  local best, bd
  for _, r in ipairs((db.byClip and db.byClip[st.clip]) or db.rows) do
    if r.clip == st.clip and r.mir == st.mir then
      local d = abs(r.f - st.f)
      if st.clip.loop then d = min(d, st.clip.n - d) end
      if not bd or d < bd then best, bd = r, d end
    end
  end
  return best
end

-- one frame: the locomotion pose to play {clip, frame, 1, mirror}, or nil (no database - the old blend)
function mmStep(C, w, dt, air, spd)
  local B = botData()
  if not (B and C) then return nil end
  local db = mmBuild(B, C)
  if not db then return nil end
  local st = w.mm
  -- playing on: loops at the rate that keeps the feet still, the rest at their own pace
  if st then
    local clip = st.clip
    local rate = 1
    if clip.rootV then
      -- (its own root speed here: played faster / slower to keep pace with the walker - rate warping)
      local v = clip.rootV[min(clip.n, floor(st.f) + 1)]
      local sp = v and sqrt(v[1] * v[1] + v[2] * v[2]) or 0
      if (sp > 0.05 or spd > 0.1) and st.kind ~= 'idle' then rate = clampN(spd / max(sp, 0.1), MM_RATE_MIN, MM_RATE_MAX) end
    elseif st.kind == 'loop' and clip.speed and clip.speed > 0.05 then rate = max(spd, st.spd * 0.35) / clip.speed end
    if st.kind == 'turn' and clip.hs then rate = 1.2 end
    local f0 = st.f
    st.rate = rate
    st.f = st.f + dt * (clip.fps or 30) * rate
    if clip.loop then st.f = st.f % clip.n elseif st.f > clip.n - 1 then st.f = clip.n - 1; st.ended = true end
    -- a turn clip: its turn is the body's - stretched so it ends facing where he's heading
    if st.turning and clip.yaw and not clip.loop then
      local sg = st.mir and -1 or 1
      local function yawAt(f) local i = floor(f); local t = f - i; local y = clip.yaw; return math.rad((y[min(i + 1, clip.n)] or 0) + ((y[min(i + 2, clip.n)] or 0) - (y[min(i + 1, clip.n)] or 0)) * t) * sg end
      local d = yawAt(st.f) - yawAt(f0)
      local left = yawAt(clip.n - 1) - yawAt(st.f)
      local want = st.off or 0
      local k = 1
      local kLo, kHi = 0, 1.8
      if clip.rootV then kLo, kHi = MM_TURN_K[1], MM_TURN_K[2] end   -- (baked clips: the feet are planted through the turn - not stretched far)
      if abs(left + d) > 0.05 then k = clampN(want / (left + d), kLo, kHi) elseif abs(want) < 0.05 then k = kLo end
      w.lagYaw = wrapPi((w.lagYaw or 0) + d * k)
      st.off = want - d * k
    end
  end
  if st and st.shaping then
    if st.ended or st.name ~= 'rturn' then
      st.shaping = nil; if botWalkDamp then botWalkDamp(w, 1) end
    else
      local hs = st.clip.hs
      local i = min(#hs, max(1, floor(st.f) + 1))
      local target = hs[i] * 1.2 * st.vk
      if botWalkDamp then botWalkDamp(w, clampN(target / st.v0, 0.1, 1)) end
      local hv = w.vWorld and sqrt(w.vWorld.x * w.vWorld.x + w.vWorld.y * w.vWorld.y) or spd
      if botScaleSpeed and hv > target + 0.15 then botScaleSpeed(w, max(0.6, (target + 0.15) / hv)) end
    end
  end
  -- searching: now and then, or the clip's run out
  w.mmT = (w.mmT or 0) - dt
  if not air and (not st or st.ended or w.mmT <= 0) then
    w.mmT = MM_SEARCH_T
    local curRow = st and rowOf(db, st)                              -- (just ended: its last frame's feet)
    local q, off, rawOff = mmQuery(db, w, dt, spd, curRow)
    if st and st.ended then curRow = nil end
    local best, bc
    -- (never back into a one-off clip it's in - nor straight back into one just played out)
    local now = w.clock or 0
    w.mmBlock = w.mmBlock or {}
    if st and st.ended and not st.clip.loop then w.mmBlock[st.clip] = now + MM_REPLAY_T end
    -- the chooser (like the sample's chooser tables): an about-turn on the move - the running turn
    -- running, the walking one walking - searched for on its own; the running turn only so
    local pace = max(spd, w.spdPeak or 0)
    local only
    -- (the jog key, going forward at a jog: the Mixamo jog loop is it - the sample's clips'
    -- run-up tails don't take over)
    local inpJ = walkerInput and walkerInput[w.vid] or {}
    local jogPref = db.hasMM and C.jog and walkerTier and walkerTier[w.vid] == 1 and spd > MM_JOG_MIN
      and (inpJ.y or 0) > 0.3 and abs(inpJ.x or 0) < (inpJ.y or 0)
    local function pen(r) return (jogPref and r.name ~= 'jog') and MM_JOG_PREF or 0 end
    local allowSet = db.hasMM and mmAllowed(w, spd, st, rawOff) or nil
    -- (only the sets it may pick from: their rows - not the whole database)
    local lists = { db.rows }
    if allowSet and db.byCat and not only then
      lists = {}
      for cat in pairs(allowSet) do if db.byCat[cat] then lists[#lists + 1] = db.byCat[cat] end end
    end
    for _, rl in ipairs(lists) do
    for _, r in ipairs(rl) do
      local skip = r.tail or (only and r.name ~= only) or (allowSet and not allowSet[r.cat]) or (not only and r.name == 'rturn') or (w.mmBlock[r.clip] and w.mmBlock[r.clip] > now and r.f >= r.clip.n * 0.5)
      if not skip and st and not st.clip.loop and r.clip == st.clip and r.mir == st.mir and r.f <= st.f then skip = true end
      if not skip then
        local p_ = pen(r)
        local c = cost(q, r.feat, db.D, bc and (bc - p_)) + p_
        if not bc or c < bc then best, bc = r, c end
      end
    end
    end
    w.mmLastQ = q
    local cc = curRow and (cost(q, curRow.feat, db.D) - MM_BIAS + pen(curRow)) or 1e9
    -- (a turn / stop under way plays on - most of it - unless where he's going really changes:
    -- a fresh one always looks a little better than one half done)
    if curRow and st.commitF and st.f < st.commitF then
      local vx0, vy0 = st.want and st.want[1] or 0, st.want and st.want[2] or 0
      if abs((w.mmWant and w.mmWant[1] or 0) - vx0) + abs((w.mmWant and w.mmWant[2] or 0) - vy0) < MM_COMMIT_DV then cc = -1e9 end
    end
    -- (a clip just gone over to is kept a moment - keys tapped fast no longer flick it from clip to
    -- clip, each switch's blend laid on the last one's and the feet skating between them)
    if st and not st.ended and now - (st.t0 or -9) < MM_MIN_HOLD then cc = -1e9 end
    if allowSet and curRow and not allowSet[curRow.cat] then cc = 1e9 end      -- (its set's over: on to the new one)
    if best and bc < cc then
      local same = st and not st.ended and best.clip == st.clip and best.mir == st.mir
      if same then
        local d = abs(best.f - st.f)
        if st.clip.loop then d = min(d, st.clip.n - d) end
        same = d < MM_SAME_T * (st.clip.fps or 30)
      end
      if not same then
        if st and st.shaping and botWalkDamp then botWalkDamp(w, 1) end
        w.mm = { clip = best.clip, name = best.name, f = best.f, mir = best.mir, kind = best.kind, spd = best.spd, off = rawOff, cat = best.cat, t0 = now,
                 want = w.mmWant and { w.mmWant[1], w.mmWant[2] } }
        st = w.mm
        local yawLeft = 0
        if best.clip.yaw and not best.clip.loop then yawLeft = abs((best.clip.yaw[best.clip.n] or 0) - (best.clip.yaw[best.f + 1] or 0)) end
        st.turning = (best.kind == 'turn') or yawLeft > MM_TURN_MIN
        -- (the running turn: his speed through it follows the clip's - slowing to the plant, off the
        -- new way after - so he covers the ground it does)
        if best.name == 'rturn' and best.clip.hs then
          st.v0 = max(pace, 1.0)
          st.vk = clampN(st.v0 / max(0.5, best.clip.hs[best.f + 1] * 1.2), 0.6, 1.4)
          st.shaping = true
        end
        local turnLeft = 0
        if best.clip.yaw then turnLeft = abs((best.clip.yaw[best.clip.n] or 0) - (best.clip.yaw[best.f + 1] or 0)) end
        if not best.clip.loop and best.kind ~= 'idle' and (not db.hasMM or turnLeft > 30) then
          local last = best.clip.n - 1 - MM_TAIL_T * (best.clip.fps or 30)
          st.commitF = best.f + (last - best.f) * MM_COMMIT
        end
        w.xfade, w.xfadeTau, w.xfadeTotal, w.xfadeNew = MM_BLEND, nil, MM_BLEND, true
        w.mmSwitches = (w.mmSwitches or 0) + 1
      end
    end
    if st and st.turning then st.off = rawOff end
  end
  st = w.mm
  if not st then return nil end
  mmWarpUpdate(w, st, dt, air, spd)
  return { { st.clip, st.f, 1, st.mir } }, st.kind == 'turn' and not (st.clip.hs or st.spd > 0)
end

-- warping, as the sample's animation Blueprint does on top of motion matching (13_bot applies it):
--   orientation warping - the legs (and hips) turned from the way the clip's root goes to the way
--     he really goes, the upper body kept facing where it was (strafing at in-between angles)
--   stride warping - the strides lengthened / shortened along the way he goes by what the play
--     rate (0.75 - 1.25) couldn't make up of the speed difference
-- (on in the loops, starts and stops - the sample's Enable_Warping curves; eased in / out)
MM_ORIENT_MAX = math.rad(135)            -- the legs turned for a difference up to this (more: none - LocomotionAngleDeltaThreshold)
MM_STRIDE_MIN, MM_STRIDE_MAX = 0.7, 1.4  -- strides scaled this much at most
MM_WARP_TAU = 1 / 8                      -- eased in / out over about this long (s; RotationInterpSpeed 8)
MM_STRIDE_ON = false                     -- stride warping: the sample's motion-matching path has none (its state-machine path does)
function mmWarpUpdate(w, st, dt, air, spd)
  local ang, sk, on = 0, 1, false
  local clip = st.clip
  if not air and clip.rootV and (st.cat == 'loop' or st.cat == 'start' or st.cat == 'stop') and w.v then
    local v = clip.rootV[min(clip.n, floor(st.f) + 1)]
    if v then
      local cx, cy = v[1] * (st.mir and -1 or 1), v[2]
      local cs = sqrt(cx * cx + cy * cy)
      local h = w.lagYaw or 0
      local vx, vy = rot(w.v.x, w.v.y, -h)                          -- (walker frame -> body frame)
      if cs > 0.3 and spd > 0.3 then
        on = true
        ang = atan2(cx * vy - cy * vx, cx * vx + cy * vy)
        if abs(ang) > MM_ORIENT_MAX then ang = 0 end
        sk = MM_STRIDE_ON and clampN(spd / max(0.1, cs * (st.rate or 1)), MM_STRIDE_MIN, MM_STRIDE_MAX) or 1
      end
    end
  end
  local mw = w.mmWarp or { ang = 0, stride = 1, a = 0 }
  local k = 1 - math.exp(-dt / MM_WARP_TAU)
  mw.a = mw.a + ((on and 1 or 0) - mw.a) * k
  if on then
    mw.ang = mw.ang + wrapPi(ang - mw.ang) * k
    mw.stride = mw.stride + (sk - mw.stride) * k
  end
  w.mmWarp = mw
end

-- the walker's motion-matching state dropped (he's been climbing, knocked over...): a fresh search
function mmReset(w) w.mm, w.mmT, w.mmFeet, w.mmWarp = nil, 0, nil, nil end

-- (testing: the best few rows for the last search, each with its cost split by feature group)
function mmExplain(w, nTop)
  local db, q = mmDB, w.mmLastQ
  if not (db and q) then return {} end
  local list = {}
  for _, r in ipairs(db.rows) do
    if not r.tail then list[#list + 1] = { r = r, c = cost(q, r.feat, db.D) } end
  end
  table.sort(list, function(a, b) return a.c < b.c end)
  local out = {}
  for i = 1, min(nTop or 5, #list) do
    local r = list[i].r
    local parts = {}
    local G = { { 1, 12, 'path' }, { 13, 14, 'vel' }, { 15, 24, 'feet' } }
    for _, g in ipairs(G) do
      local s = 0
      for d = g[1], g[2] do if q[d] then local e = q[d] - r.feat[d]; s = s + e * e end end
      parts[#parts + 1] = string.format('%s %.2f', g[3], s)
    end
    out[i] = string.format('%s%s f%d: %.2f (%s)', r.name, r.mir and '~' or '', r.f, list[i].c, table.concat(parts, ', '))
  end
  return out
end

-------------------------------------------------------------------------------
-- The walker's movement (cfg.walkDrive, "Unreal-style movement"): the mod drives the walker's
-- ball itself (driverArmsSender, every physics step) the way Unreal's character movement moves a
-- character: toward where the keys point at the gait's speed (walk / jog / run - Unreal's walk and
-- run, the jog between), its velocity turned toward the keys by friction (so the turning circle
-- grows with speed: speed / DRIVE_FRICTION), speeding up at the gait's acceleration and braking to a
-- stop when let go (deceleration + braking friction). The game's own controller still keeps him
-- upright and facing the camera. Here (the game side) the same model predicts his path for the
-- motion-matching search.
-------------------------------------------------------------------------------
-- (the sample's numbers - BP_MovementMode_Walking, its SmoothWalkingMode defaults: walk / run /
-- sprint 165 / 375 / 585 cm/s, our walk / jog / run)
DRIVE_SPEED = { [0] = 1.65, 3.75, 5.85 } -- walk / jog / run (m/s): the sample's walk, run, sprint
DRIVE_ACCEL = { [0] = 5.0, 8.0, 8.0 }    -- speeding up (m/s2) per gait (WalkAcceleration / RunAcceleration)
DRIVE_SPRINT_ACCEL = 3.0                 -- running (sprint), over the jog's speed: speeding up only this (SprintAcceleration)
DRIVE_TURN = { [0] = 8.0, 8.0, 4.0 }     -- the velocity turned toward the keys at this rate (1/s; Walk/RunTurnStrength, SprintTurnStrength)
DRIVE_FRICTION = 8.0                     -- (the same, for settings without the per-gait one)
DRIVE_BRAKE = 10.0                       -- let go: slowing down at this (m/s2; StoppingDeceleration) ...
DRIVE_BRAKE_FRICTION = 0.0               -- ... plus this much of his speed (1/s)
DRIVE_GAIT_DECEL = 3.0                   -- over the gait's speed (a slower gait picked): slowing at this (m/s2; GaitChangeDeceleration)
DRIVE_CROUCH = 1.65                      -- crouched (m/s; CrouchSpeed)
DRIVE_KP = 450                           -- the ball's torque per m/s the walker is off the model (Nm)
DRIVE_TMAX = 800                         -- at most (Nm)
DRIVE_SLIP = 1.0                         -- the walker this far off the model (blocked, pushed): the model gives way (m/s)
MOVE_SPEED = DRIVE_SPEED
-- (his speeds as set here, and any number of named multipliers on them - RLS's stamina
-- - each { [0] = walk, jog, run, crouch = } or one number for all; nil clears it. The walker's own script told again)
DRIVE_SPEED_BASE = { [0] = DRIVE_SPEED[0], DRIVE_SPEED[1], DRIVE_SPEED[2] }
walkSpeedMuls = walkSpeedMuls or {}
function walkSpeedMul(name, k)
  if DRIVE_CROUCH_BASE == nil then DRIVE_CROUCH_BASE = DRIVE_CROUCH end
  walkSpeedMuls[name] = k
  local mc = 1
  for g = 0, 2 do
    local m = 1
    for _, v in pairs(walkSpeedMuls) do m = m * (type(v) == 'table' and (v[g] or 1) or v) end
    DRIVE_SPEED[g] = DRIVE_SPEED_BASE[g] * m
  end
  for _, v in pairs(walkSpeedMuls) do mc = mc * (type(v) == 'table' and (v.crouch or v[0] or 1) or v) end
  if DRIVE_CROUCH_BASE then DRIVE_CROUCH = DRIVE_CROUCH_BASE * mc end
  for _, w in pairs(walkers or {}) do w.driveSent = nil end
end

function moveModelOn() return cfg and cfg.walkDrive ~= false end
-- (the settings the walker's own script drives him with - sent when walking starts)
function driveSettingsLua()
  return string.format('{ speed = { [0] = %.3f, %.3f, %.3f }, accel = { [0] = %.3f, %.3f, %.3f }, turn = { [0] = %.3f, %.3f, %.3f }, sprintAccel = %.3f, gaitDecel = %.3f, friction = %.3f, brake = %.3f, brakeFriction = %.3f, crouch = %.3f, kp = %.1f, tmax = %.1f, slip = %.3f }',
    DRIVE_SPEED[0], DRIVE_SPEED[1], DRIVE_SPEED[2], DRIVE_ACCEL[0], DRIVE_ACCEL[1], DRIVE_ACCEL[2], DRIVE_TURN[0], DRIVE_TURN[1], DRIVE_TURN[2],
    DRIVE_SPRINT_ACCEL, DRIVE_GAIT_DECEL, DRIVE_FRICTION, DRIVE_BRAKE, DRIVE_BRAKE_FRICTION, DRIVE_CROUCH, DRIVE_KP, DRIVE_TMAX, DRIVE_SLIP)
end

-- the velocity the keys ask for (walker frame: x left, y back), and the gait
function moveWanted(w)
  local inp = walkerInput[w.vid] or {}
  local ix, iy = inp.x or 0, inp.y or 0
  local m = sqrt(ix * ix + iy * iy)
  local g = walkerTier and walkerTier[w.vid] or 1
  if m < 0.15 then return 0, 0, 0, g end
  local sp = (w.crouch and DRIVE_CROUCH or (DRIVE_SPEED[g] or DRIVE_SPEED[1])) * min(1, m)
  return -ix / m * sp, -iy / m * sp, sp, g
end

-- one step of the model (Unreal's CalcVelocity) from velocity (vx, vy) toward (dx, dy) - with the
-- sample's walking mode's numbers: per-gait turning and acceleration (running speeds up slowly past
-- the jog's speed), slowing to a slower gait gently, stopping hard
function moveStep(vx, vy, dx, dy, dt, g)
  local sv, sd = sqrt(vx * vx + vy * vy), sqrt(dx * dx + dy * dy)
  g = g or 1
  if sd > 0.05 then
    local ix, iy = dx / sd, dy / sd
    -- (turned toward the keys, keeping its speed - then sped up along them)
    local k = min(1, dt * (DRIVE_TURN[g] or DRIVE_FRICTION))
    vx, vy = vx - (vx - ix * sv) * k, vy - (vy - iy * sv) * k
    local a = DRIVE_ACCEL[g] or DRIVE_ACCEL[1]
    if g == 2 and sv >= DRIVE_SPEED[1] then a = DRIVE_SPRINT_ACCEL end
    vx, vy = vx + ix * a * dt, vy + iy * a * dt
    local ns = sqrt(vx * vx + vy * vy)
    local allowed = max(sd, sv - DRIVE_GAIT_DECEL * dt)              -- (over the gait's speed: eased down to it)
    if ns > allowed and ns > 1e-6 then vx, vy = vx * allowed / ns, vy * allowed / ns end
    return vx, vy
  end
  if sv < 1e-4 then return 0, 0 end
  local ns = max(0, sv - (DRIVE_BRAKE + DRIVE_BRAKE_FRICTION * sv) * dt)
  return vx * ns / sv, vy * ns / sv
end

-- each frame: the prediction starts from how he's really moving (on the ground, free to walk)
function moveUpdate(w, dt, air)
  if not moveModelOn() then w.moveV = nil; return end
  local free = not air and not w.climb and not w.rag and not w.ko and not w.rest and not w.slide
    and not (w.jump and w.jump.phase ~= 'land') and not w.landC and not (w.unfreezeAt and (w.clock or 0) < w.unfreezeAt)
  if not free then w.moveV = nil; return end
  local vl = w.vWorld and vec3(w.vWorld:dot(w.L), w.vWorld:dot(w.B), 0) or vec3(0, 0, 0)
  w.moveV = { vl.x, vl.y }
end

-- the sample's rotation modes: orient to movement (the default - the body turns to face the way
-- he goes, the camera free to look round him) or strafe (the body faces where the camera looks; the
-- strafe key toggles it, aiming holds it)
WALK_STRAFE_DEFAULT = false              -- true: strafing unless toggled off
FP_TURN_RATE = math.rad(400)             -- first person: his body turns toward where you look this fast at most (rad/s)
FP_STAND_TURN = 45                       -- first person, standing: he starts turning once the view is this far round (deg)
MOVE_FACE_RATE = math.rad(500)           -- orient to movement: the body turns this fast at most (rad/s)
walkerStrafe = walkerStrafe or {}        -- vid -> true / false (toggled)
walkerAim = walkerAim or {}              -- vid -> true while aiming
function walkStrafing(w, noFp)
  if not w then return false end
  if walkerAim[w.vid] then return true end
  -- (first person, or the pistol out: his body faces where you look - 13_bot - so the steps are picked for that:
  -- backwards is the walk backwards, not a turn round / a sidestep the way his path goes)
  if not noFp and w.fpCamT and os.clock() - w.fpCamT < 0.3 then return true end
  if pistolDrawn and pistolDrawn(w) then return true end
  local s = walkerStrafe[w.vid]
  if s == nil then s = WALK_STRAFE_DEFAULT end
  return s and true or false
end
-- where his body faces (walker frame, rad): strafing - where the camera looks; orient to movement -
-- the way the keys send him (his speed's way, coasting), standing - where he was (nil)
function moveFacing(w, spd)
  local cam
  if w.camFwd and w.L and w.B and (w.clock or 0) - (w.camT or -1) < 0.5 then cam = atan2(w.camFwd:dot(w.L), -w.camFwd:dot(w.B)) end
  if walkStrafing(w) then return cam or 0 end
  local inp = walkerInput[w.vid] or {}
  local ix, iy = inp.x or 0, inp.y or 0
  if ix * ix + iy * iy > 0.04 then return atan2(-ix, iy) end
  if (spd or 0) > 0.5 and w.vWorld and w.L and w.B then
    local vx, vy = w.vWorld:dot(w.L), w.vWorld:dot(w.B)
    if vx * vx + vy * vy > 0.25 then return atan2(vx, -vy) end
  end
  return w.lagYaw
end

-------------------------------------------------------------------------------
-- the aim offset layer (the sample's AimOffset: BS_Neutral_AO_Stand / _Crouch, Apply Mesh Space
-- Additive): where the camera looks against where his body faces - yaw -135..+135, pitch -90..+90 -
-- picks a blend of its poses; each bone turned (mesh space) by how far that blend is from the
-- straight-ahead pose. On while strafing / aiming and the look within 115 deg of his front; eased
-- in over 0.75 s, out over 1.5 s (its Enable_AO blend times)
-------------------------------------------------------------------------------
AO_ON = false                            -- (no strafing / aiming on foot: the body always faces the way he goes)
AO_MAX_YAW = 115                         -- the camera further round than this (deg): off
AO_IN_T, AO_OUT_T = 0.75, 1.5            -- eased in / out over (s)
local AO_X = { -135, -90, -45, 0, 45, 90, 135 }
local AO_Y = { -90, 0, 90 }
local function qm(a, b)
  return { a[1] * b[1] - a[2] * b[2] - a[3] * b[3] - a[4] * b[4], a[1] * b[2] + a[2] * b[1] + a[3] * b[4] - a[4] * b[3],
           a[1] * b[3] - a[2] * b[4] + a[3] * b[1] + a[4] * b[2], a[1] * b[4] + a[2] * b[3] - a[3] * b[2] + a[4] * b[1] }
end
local function qinv(a) return { a[1], -a[2], -a[3], -a[4] } end
local function qnorm(a) local l = sqrt(a[1] * a[1] + a[2] * a[2] + a[3] * a[3] + a[4] * a[4]); if l < 1e-9 then return { 1, 0, 0, 0 } end; return { a[1] / l, a[2] / l, a[3] / l, a[4] / l } end
local aoDelta = {}
-- each pose's turn from the straight-ahead one, per bone (cached)
local function aoDeltas(C, B, set, x, y)
  local key = set .. x .. '_' .. y
  if aoDelta[key] ~= nil then return aoDelta[key] or nil end
  local function nm(xx, yy) return string.format('ao_ao_%s_x%s_y%s', set, xx > 0 and ('+' .. xx) or tostring(xx), yy > 0 and ('+' .. yy) or tostring(yy)) end
  local c, c0 = C[nm(x, y)], C[nm(0, 0)]
  if not (c and c0) then aoDelta[key] = false; return nil end
  local d = {}
  local f, f0 = c.frames[1], c0.frames[1]
  for bi = 1, B.nAnim or B.n do
    local o = 3 + (bi - 1) * 4
    local q, q0 = { f[o + 1], f[o + 2], f[o + 3], f[o + 4] }, { f0[o + 1], f0[o + 2], f0[o + 3], f0[o + 4] }
    d[bi] = qnorm(qm(q, qinv(q0)))
  end
  aoDelta[key] = d
  return d
end
local function seg(arr, v)
  v = min(arr[#arr], max(arr[1], v))
  for j = 1, #arr - 1 do if v <= arr[j + 1] then return j, (v - arr[j]) / (arr[j + 1] - arr[j]) end end
  return #arr - 1, 1
end
-- this frame's look against the body (deg) and whether the layer's on - eased weight in w.aoW
function aoUpdate(w, bodyYaw, dt)
  local on = false
  local X, Y = 0, 0
  if AO_ON and w.camFwd and w.L and w.B and (w.clock or 0) - (w.camT or -1) < 0.5 then
    local cam = atan2(w.camFwd:dot(w.L), -w.camFwd:dot(w.B))
    local d = cam - (bodyYaw or 0)
    while d > math.pi do d = d - 2 * math.pi end
    while d < -math.pi do d = d + 2 * math.pi end
    X = -math.deg(d)                                               -- (Unreal's yaw: + to his right; ours: + to his left)
    Y = math.deg(math.asin(max(-1, min(1, w.camFwd:dot(w.U or vec3(0, 0, 1))))))
    on = walkStrafing and walkStrafing(w, true) and abs(X) <= AO_MAX_YAW   -- (not for first person alone: his look is the camera's there)
      and not (w.rag or w.ko or w.climb or w.slide or w.rest) and true or false
  end
  local a = w.aoW or 0
  if on then a = min(1, a + dt / AO_IN_T) else a = max(0, a - dt / AO_OUT_T) end
  w.aoW = a
  -- (the look itself eased a little - the camera's jitter not in his neck)
  local k = 1 - math.exp(-dt / 0.08)
  w.aoX = (w.aoX or X) + (X - (w.aoX or X)) * k
  w.aoY = (w.aoY or Y) + (Y - (w.aoY or Y)) * k
  return a
end
-- the layer on the pose: Q[bone] = { w, x, y, z } in the walker's frame, the body turned by bodyYaw
function aoApply(C, B, w, Q, bodyYaw)
  local a = w.aoW or 0
  if a <= 1e-3 or not C.ao_ao_stand_x0_y0 then return end
  local set = (w.crouch and C.ao_ao_crouch_x0_y0) and 'crouch' or 'stand'
  local i, tx = seg(AO_X, w.aoX or 0)
  local j, ty = seg(AO_Y, w.aoY or 0)
  local cells = { { AO_X[i], AO_Y[j], (1 - tx) * (1 - ty) }, { AO_X[i + 1], AO_Y[j], tx * (1 - ty) },
                  { AO_X[i], AO_Y[j + 1], (1 - tx) * ty }, { AO_X[i + 1], AO_Y[j + 1], tx * ty } }
  local ds = {}
  for _, c in ipairs(cells) do
    if c[3] > 1e-4 then
      local d = aoDeltas(C, B, set, c[1], c[2])
      if d then ds[#ds + 1] = { d, c[3] } end
    end
  end
  if #ds == 0 then return end
  -- (the body frame -> the walker's: turned by the body's yaw about the vertical)
  local hz = (bodyYaw or 0) * 0.5
  local r, ri = { cos(hz), 0, 0, (sin(hz)) }, { cos(hz), 0, 0, -sin(hz) }
  for bi = 1, B.nAnim or B.n do
    local acc = { 0, 0, 0, 0 }
    for _, e in ipairs(ds) do
      local q = e[1][bi]
      local s = (acc[1] * q[1] + acc[2] * q[2] + acc[3] * q[3] + acc[4] * q[4]) < 0 and -1 or 1
      for k = 1, 4 do acc[k] = acc[k] + q[k] * e[2] * s end
    end
    local d = qnorm(acc)
    -- (part of the way: its weight)
    if d[1] < 0 then d = { -d[1], -d[2], -d[3], -d[4] } end
    d = qnorm({ 1 + (d[1] - 1) * a, d[2] * a, d[3] * a, d[4] * a })
    if abs(d[1]) < 0.99999 then
      local dw = qm(qm(r, d), ri)
      Q[bi] = qm(dw, Q[bi])
    end
  end
end

-- the level loaded (behind its loading screen): the walking character's clips read then, not when F is
-- pressed - its motion matching then built ahead while he drives (mmPrewarm)
local prevPostStart = M.onClientPostStartMission
M.onClientPostStartMission = function(...)
  if prevPostStart then pcall(prevPostStart, ...) end
  if botClips and botData and botData() then pcall(botClips) end
end
