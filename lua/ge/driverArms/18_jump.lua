-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 18: jumps and landings the Game Animation Sample's way
-- Loaded by lua/ge/extensions/driverArms.lua; all parts share one environment, so a name
-- defined at the top level of one part is visible in all the others.
--
-- The sample has no jump state machine: on the jump the character is launched at once, and its
-- motion matching searches the jump databases - the starts (standing, walking, running,
-- sprinting, off either foot), stepping off an edge, the falling loop - for the frame that fits his
-- pose and his speed; on touching down (JustLanded) the landing databases (light / heavy by how
-- fast he came down, at each speed, off either foot) the same way, for a moment, then back to
-- the locomotion. Here: the clip and the frame to go in at, picked by his speed and how his legs
-- are (which foot is forward / down - the pose search's feet), played by the jump in 13_bot.
-- The clips: jmp_* (tools/ue_jump_bake.sh). None baked: the old jumps as before.
local abs, min, max, sqrt, floor = math.abs, math.min, math.max, math.sqrt, math.floor
local sin, cos = math.sin, math.cos

JMP_ON = true                            -- false: the old jumps / landings
JMP_HEAVY_V = 7.0                        -- coming down faster than this (m/s): the heavy landings (else light)
JMP_ROLL_V = 9.0                         -- ... faster than this, running: the landing roll
JMP_STUMBLE_RUN = 1.0                    -- ... moving slower than the roll's but faster than this: a stumble on landing
JMP_ROLL_RUN = 3.5                       -- ... (running: this fast across the ground, m/s)
JMP_LAND_HOLD = 0.3                      -- the landing has him this long after touch-down (s; the sample's JustLanded) ...
JMP_LAND_HOLD_HEAVY = 0.55               -- ... a heavy one this long ...
JMP_LAND_HOLD_STILL = 1.2                -- ... standing still (no keys): this long - its recovery plays out
JMP_LAND_FADE = 0.35                     -- ... then back to walking / standing over this long (s)
JMP_GAIT_V = { walk = 0.5, run = 2.2 }   -- the start / landing clip's gait: walking from this fast (m/s), running from this
JMP_LOG = false
JMP_GAME_VZ = 4.3                        -- the game's own jump: about this fast up (m/s)

local function C_() return botClips and botClips() end
function jmpOn()
  local C = C_()
  return JMP_ON and C and C.jmp_jump_f_start_stand_lfoot and C.jmp_jump_loop_fall and true or false
end

-- his gait for the clips: stand / walk / run / sprint (sprint: the sprint key, running fast)
local function gaitOf(w, spd)
  if spd < JMP_GAIT_V.walk then return 'stand' end
  if spd < JMP_GAIT_V.run then return 'walk' end
  if (walkerTier and walkerTier[w.vid] or 0) >= 2 and spd > 3.5 then return 'sprint' end
  return 'run'
end

-- the feet as the pose search sees them: (left - right) forward along the body and up, both feet's
-- height (m) - from a clip frame, cached
local featCache = {}
local function clipFeet(clip, f)
  local key = clip.name .. ':' .. floor(f)
  local e = featCache[key]
  if e then return e end
  local B = botData()
  local okF, H = pcall(botClipFK, B, clip, min(clip.n - 1, max(0, floor(f))), false)
  if not (okF and H) then return nil end
  local L, R = H[B.idx.LeftFoot], H[B.idx.RightFoot]
  -- (the clip's body frame: forward is -y)
  e = { fwd = -(L.y - R.y), up = L.z - R.z }
  featCache[key] = e
  return e
end
-- his feet now (the pose he's in, turned into his body's frame)
local function nowFeet(w)
  local B = botData()
  if not (B and w.poseH) then return nil end
  local L, R = w.poseH[B.idx.LeftFoot], w.poseH[B.idx.RightFoot]
  if not (L and R) then return nil end
  local by = w.bodyYawOut or w.lagYaw or 0
  local fx, fy = sin(by), -cos(by)                                   -- (the body's forward, walker frame)
  local d = L - R
  return { fwd = d.x * fx + d.y * fy, up = d.z }
end
local function cost(a, b) return abs(a.fwd - b.fwd) + 1.5 * abs(a.up - b.up) end

-- the best clip / frame among the names, frames from..to of each (relative to its marker)
local function search(w, names, marker, from, to)
  local C = C_()
  local q = nowFeet(w)
  local best, bf, bc
  for _, nm in ipairs(names) do
    local c = C[nm]
    if c and c[marker] then
      for f = max(0, c[marker] + from), min(c.n - 1, c[marker] + to) do
        local e = clipFeet(c, f)
        local k = (q and e) and cost(q, e) or 0
        if not bc or k < bc then best, bf, bc = c, f, k end
      end
    end
  end
  return best, bf, bc
end

-- the jump: the start that fits (his gait; the foot he's on - and how far into its take-off: the
-- sample's search over its start database). Returns the clip and the frame to go in at
function jmpPickStart(w)
  if not jmpOn() then return nil end
  local spd = w.v and vec3(w.v.x, w.v.y, 0):length() or 0
  local g = gaitOf(w, spd)
  local names = { 'jmp_jump_f_start_' .. g .. '_lfoot', 'jmp_jump_f_start_' .. g .. '_rfoot' }
  -- (standing: from its wind-up; on the move: close to the take-off - he's launched at once)
  local from, to = -10, -3
  if g == 'stand' then from, to = -8, -4 end
  local c, f = search(w, names, 'takeoff', from, to)
  if c and JMP_LOG then log('I', logTag, string.format('Jump: %s from frame %d (take-off %d) at %.1f m/s', c.name, f, c.takeoff, spd)) end
  return c, f
end

-- the dive's own animation: the long dive vault (vault4 - Hand Plant Body Swing: reaching out,
-- the body swung out flat over it) played over the jump's flight. Its hips rise over the obstacle
-- in the clip (and come down 0.92 m lower - it was a dive off a top); the flight here is the
-- walker's own, so the clip's hips are held level instead
JMP_DIVE_CLIP = true                     -- false: the sample's cliff jump for the dive (its legs-first leap)
JMP_DIVE_END = 36                        -- the dive clip's flight up to this frame (its end: upside down on its hands)
JMP_DIVE_HIPS = 0.7                      -- in the air: the dive's hips this high over the walker's ground line (m - the jump clips' own)
local diveClip
function jmpDiveClip()
  if diveClip ~= nil then return diveClip or nil end
  diveClip = false
  local C = C_()
  local v = C and C.vault4
  if not (JMP_DIVE_CLIP and v and v.frames and v.takeoff and v.land) then return nil end
  local d = {}
  for k, x in pairs(v) do d[k] = x end
  d.name = 'dive_vault4'
  -- (its flight cut before he's upside down over the hands - it was a vault: the roll takes over
  -- from the pose nearest that one, JMP_DIVE_END)
  local t0, t1 = v.takeoff, min(v.land, JMP_DIVE_END)
  d.land = t1
  d.apex = floor((t0 + t1) / 2)
  local z0 = v.frames[t0 + 1][3]
  d.frames = {}
  for i, fr in ipairs(v.frames) do
    local f = i - 1
    local nf = {}
    for j = 1, #fr do nf[j] = fr[j] end
    if f > t0 then
      local u = math.min(1, (f - t0) / (t1 - t0))
      -- (the clip's whole rise and fall is its flight: flattened to the jump clips' height in the air)
      local k = math.min(1, u * 3)
      k = k * k * (3 - 2 * k)
      nf[3] = z0 + (JMP_DIVE_HIPS - z0) * k
    end
    d.frames[i] = nf
  end
  diveClip = d
  return d
end

-- a dive over something wide (the long dive vault's flight - else the long, low leap off a cliff,
-- Jump_F_Start_Cliff - its landing a roll)
function jmpPickDive(w)
  if not jmpOn() then return nil end
  local dc = jmpDiveClip()
  if dc then
    local f = max(0, dc.takeoff - 6)
    if JMP_LOG then log('I', logTag, string.format('Jump: a dive over it - the long dive vault from frame %d, landing in a roll', f)) end
    return dc, f
  end
  local C = C_()
  if not C.jmp_jump_f_start_cliff_lfoot then return nil end
  local c, f = search(w, { 'jmp_jump_f_start_cliff_lfoot', 'jmp_jump_f_start_cliff_rfoot' }, 'takeoff', -6, -2)
  if c and JMP_LOG then log('I', logTag, string.format('Jump: a dive over it - %s from frame %d, landing in a roll', c.name, f)) end
  return c, f
end

-- off an edge (no jump): stepping off it walking / running - the foot that's last on the ground
function jmpPickOff(w)
  if not jmpOn() then return nil end
  local spd = w.v and vec3(w.v.x, w.v.y, 0):length() or 0
  if spd < JMP_GAIT_V.walk then return nil end
  local g = (spd < JMP_GAIT_V.run) and 'walk' or 'run'
  local c, f = search(w, { 'jmp_jump_f_off_' .. g .. '_lfoot', 'jmp_jump_f_off_' .. g .. '_rfoot' }, 'takeoff', -2, 2)
  return c, f
end

-- the landing: light / heavy by how fast he comes down, the roll for a hard one running, the gait
-- by his speed across the ground, the foot by his legs as they are (nil: none - an old jump's own)
-- a dive's landing: the roll, from its frame most like the dive's pose now (head, hands, feet
-- against the hips) - not from its start, upright on its feet: blending the dive's head-down pose
-- into that turned the body through itself
local rollCache = {}
local function poseKey(B, clip, f)
  local okF, H = pcall(botClipFK, B, clip, min(clip.n - 1, max(0, floor(f))), false)
  if not (okF and H) then return nil end
  local hp = H[B.idx.Hips]
  local out = {}
  for _, nm in ipairs(DIVE_MATCH_BONES) do local p = H[B.idx[nm]]; out[#out + 1] = p - hp end
  return out
end
DIVE_MATCH_BONES = { 'Head', 'LeftHand', 'RightHand', 'LeftFoot', 'RightFoot' }
-- THE DIVE'S HAND-PLANT INTO THE ROLL: the dive's own clip played on through the touch-down - his hands
-- reaching the ground at its frame JMP_DIVE_END, the plant and the swing over them - his hips kept as high
-- over the ground as his lower hand is under them - then crossed into the roll (left foot) where the two
-- are most alike: one clip, its touch-down at its start
JMP_DIVE_PLANT = true
JMP_PLANT_SEAM = { 44, 41 }              -- the dive's frame / the roll's frame most alike (the pose search: 1.4 - 2.0)
JMP_PLANT_X = 4                          -- crossed over this many frames
local plantClip
local function qblend(a, b, oa, t)
  local w1, x1, y1, z1 = a[oa + 1], a[oa + 2], a[oa + 3], a[oa + 4]
  local w2, x2, y2, z2 = b[oa + 1], b[oa + 2], b[oa + 3], b[oa + 4]
  if w1 * w2 + x1 * x2 + y1 * y2 + z1 * z2 < 0 then w2, x2, y2, z2 = -w2, -x2, -y2, -z2 end
  local qw, qx, qy, qz = w1 + (w2 - w1) * t, x1 + (x2 - x1) * t, y1 + (y2 - y1) * t, z1 + (z2 - z1) * t
  local l = math.sqrt(qw * qw + qx * qx + qy * qy + qz * qz)
  return qw / l, qx / l, qy / l, qz / l
end
function jmpPlantClip()
  if plantClip ~= nil then return plantClip or nil end
  plantClip = false
  local C, B = C_(), botData()
  local v, r = C and C.vault4, C and C.jmp_jump_f_land_roll_lfoot
  if not (JMP_DIVE_PLANT and v and r and B and B.idx.LeftHand and B.idx.RightHand and botClipFK) then return nil end
  local v0, sv, sr, X = JMP_DIVE_END, JMP_PLANT_SEAM[1], JMP_PLANT_SEAM[2], JMP_PLANT_X
  if v0 >= sv or sv + X >= v.n or sr + X >= r.n then return nil end
  -- (the dive's frames: its hips as high over the ground as its lower hand is under them - not the
  -- vault's height over its box)
  local function vaultFrame(f)
    local src = v.frames[f + 1]
    local nf = {}
    for j = 1, #src do nf[j] = src[j] end
    local H = botClipFK(B, v, f, false)
    local lo = math.min(H[B.idx.LeftHand].z, H[B.idx.RightHand].z)
    nf[1], nf[2], nf[3] = 0, 0, math.max(0.2, -lo + 0.05)
    return nf
  end
  local frames, rmap = {}, {}
  for f = v0, sv do frames[#frames + 1] = vaultFrame(f); rmap[#frames] = sr end
  for k = 1, X do
    local a, b = vaultFrame(sv + k), r.frames[sr + k + 1]
    local t = k / (X + 1)
    local nf = { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t }
    for bi = 1, B.nAnim or B.n do
      local o = 3 + (bi - 1) * 4
      nf[o + 1], nf[o + 2], nf[o + 3], nf[o + 4] = qblend(a, b, o, t)
    end
    frames[#frames + 1] = nf; rmap[#frames] = sr + k
  end
  local shift = #frames - (sr + X)                      -- (the roll's frame i is ours i + shift)
  for f = sr + X + 1, r.n - 1 do frames[#frames + 1] = r.frames[f + 1]; rmap[#frames] = f end
  local d = {}
  for k, x in pairs(r) do d[k] = x end
  d.name, d.frames, d.n = 'jmp_jump_f_land_roll_dive', frames, #frames
  d.land, d.diveRoll, d.plant = 0, true, true
  d.settled = r.settled and (r.settled + shift) or nil
  -- (its per-frame lists: the roll's, the dive's part given the roll's at the seam)
  for _, key in ipairs({ 'rootP', 'yaw', 'rootV' }) do
    local src = r[key]
    if type(src) == 'table' and #src == r.n then
      local t = {}
      for i = 1, #frames do t[i] = src[rmap[i] + 1] end
      d[key] = t
    end
  end
  log('I', logTag, string.format('Jump: the dive hand-plant into the roll - %d frames (the dive %d-%d, crossed into the roll at its %d)', #frames, v0, sv, sr + 1))
  plantClip = d
  return d
end
function jmpDiveRoll(w, jw)
  if w then w.diveRollT = w.clock or 0 end                          -- (a dive's roll begun: a ragdoll now is still the dive's fall)
  -- (the dive's own: its hand-plant played on into the roll - its start where his hands meet the ground)
  if JMP_DIVE_PLANT and jw and ((jw.J and jw.J.name == 'dive_vault4') or jw.wallDive == 'dive') then
    local pc = jmpPlantClip()
    if pc then
      if JMP_LOG then log('I', logTag, 'Jump: the dive lands on its hands - into the roll') end
      return pc, 0
    end
  end
  local C, B = C_(), botData()
  if not (C and B and jw and jw.J and C.jmp_jump_f_land_roll_rfoot) then return nil end
  local q = poseKey(B, jw.J, jw.f or 0)
  if not q then return nil end
  local best, bf, bc
  for _, nm in ipairs({ 'jmp_jump_f_land_roll_lfoot', 'jmp_jump_f_land_roll_rfoot' }) do
    local c = C[nm]
    if c and c.land then
      for f = c.land, min(c.n - 20, c.land + 16) do
        local k = rollCache[nm .. ':' .. f]
        if not k then k = poseKey(B, c, f); rollCache[nm .. ':' .. f] = k end
        if k then
          local cst = 0
          for i = 1, #q do cst = cst + (q[i] - k[i]):length() end
          if not bc or cst < bc then best, bf, bc = c, f, cst end
        end
      end
    end
  end
  if not best then return nil end
  -- (the roll as a clip of its own, touching down at that frame)
  local key = best.name .. '@' .. bf
  local v = rollCache[key]
  if not v then
    v = {}
    for k2, x in pairs(best) do v[k2] = x end
    v.land, v.diveRoll = bf, true
    rollCache[key] = v
  end
  if JMP_LOG then log('I', logTag, string.format('Jump: the dive into its roll at %s frame %d (pose %.2f)', best.name, bf, bc)) end
  return v, bf
end
function jmpPickLand(w, jw, vimp)
  if not jmpOn() then return nil end
  if jw and jw.dive then
    local dr = jmpDiveRoll(w, jw)
    if dr then return dr, dr.land end
  end
  local hs = w.v and vec3(w.v.x, w.v.y, 0):length() or 0
  local C = C_()
  local names
  if ((jw and jw.roll) or (vimp > JMP_ROLL_V and hs > JMP_ROLL_RUN)) and C.jmp_jump_f_land_roll_lfoot then
    names = { 'jmp_jump_f_land_roll_lfoot', 'jmp_jump_f_land_roll_rfoot' }
  elseif vimp > JMP_ROLL_V and hs > JMP_STUMBLE_RUN and C.jmp_jump_f_land_stumble_lfoot then
    -- (a hard drop moving, not fast enough to roll out of it: stumbling forward, catching himself)
    names = { 'jmp_jump_f_land_stumble_lfoot', 'jmp_jump_f_land_stumble_rfoot' }
  else
    local weight = vimp > JMP_HEAVY_V and 'heavy' or 'light'
    local g = gaitOf(w, hs)
    names = { 'jmp_jump_f_land_' .. g .. '_' .. weight .. '_lfoot', 'jmp_jump_f_land_' .. g .. '_' .. weight .. '_rfoot' }
  end
  local c, f = search(w, names, 'land', -4, 0)
  if c and JMP_LOG then log('I', logTag, string.format('Jump: landing %s (%.1f m/s down, %.1f m/s across)', c.name, vimp, hs)) end
  w.sfxLandV, w.sfxLandVT = vimp, w.clock or os.clock()                -- (how hard: the landing's sound - 23_sfx)
  return c, f
end

-- how long the landing keeps him (after touch-down, s) before going back to the locomotion
function jmpLandHold(lc, w)
  local inp = walkerInput and walkerInput[w.vid] or {}
  local keys = abs(inp.x or 0) + abs(inp.y or 0) > 0.2
  if not keys then return JMP_LAND_HOLD_STILL end
  if lc.clip.name:find('_roll_') then return 1.0 end
  if lc.clip.name:find('_stumble_') then return 1.6 end
  if lc.clip.name:find('_heavy_') then return JMP_LAND_HOLD_HEAVY end
  return JMP_LAND_HOLD
end
