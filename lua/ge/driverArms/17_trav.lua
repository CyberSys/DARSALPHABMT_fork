-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- Traversal as Unreal's Game Animation Sample does it (AC_TraversalLogic, LevelBlock_Traversable,
-- CHT_TraversalMontages_Mover, PSS_Traversal_Chooser, SetWarpTargets, BP_NotifyState_MontageBlendOut):
-- the jump key (pressed, or held - every frame while it's held) looks for something to get over / on
-- to straight ahead; if there's room, the chooser picks the action (hurdle, vault, mantle) and then the
-- clip of it whose start best matches him (the ledge where it is from him, his feet, how he's moving),
-- which is played from that point, warped onto the real obstacle: its front ledge, back ledge and the
-- floor beyond. Unreal's level blocks carry their ledges with them; here the ledges are found where
-- the sweep hits (the static world, or a vehicle's real shape): the top edge of the face it hit, how far
-- it runs to either side, and the edge opposite it across the top.
local abs, min, max, sqrt, floor, rad, deg = math.abs, math.min, math.max, math.sqrt, math.floor, math.rad, math.deg
local atan2 = math.atan2 or math.atan
local pairs, ipairs, pcall, tostring = pairs, ipairs, pcall, tostring
local UP = vec3(0, 0, 1)

-- (all distances in m: Unreal's cm / 100)
TRAV_ON = true                           -- false: the old climbing / vaulting only
TRAV_CAPSULE_R = 0.30                    -- the character's capsule (the sample's: 30 cm radius ...)
TRAV_CAPSULE_HH = 0.86                   -- ... 86 cm half-height - its centre this far above the feet)
TRAV_MIN_LEDGE = 0.60                    -- a ledge at least this wide (LevelBlock_Traversable MinLedgeWidth)
TRAV_DEPTH_MAX = 3.0                     -- across a top this far at most looking for its far edge (m)
TRAV_TOP_MAX = 3.0                       -- a top this far above his feet at most
TRAV_LOG = false
TRAV_LOW_RAY = 0.06                      -- the sweep's lowest rays this far over the capsule's bottom (~0.32 m off the ground: low armcos)
TRAV_DEPTH_SLACK = 0.15                  -- the chooser takes an obstacle as this much less deep than measured (m)
TRAV_OLD_VAULT_CHANCE = 0.5              -- running over a waist-high one: this often one of the other vaults instead
TRAV_RANDOM_TOP = 3                      -- the montage: one of the best this many at random ...
TRAV_RANDOM_COST = 1.5                   -- ... that fit within this much of the best's cost (x)
TRAV_AUTO_SPRINT = true                  -- sprinting into an obstacle: the traversal on its own (no key)
TRAV_CLEAR = true                        -- vaults / hurdles: the legs kept clear of the top (lifted the shortfall)
TRAV_BALL_LEAD = 0.45                    -- the walker's ball starts up over the obstacle this far before its face (m)
TRAV_BALL_CLEAR = 0.2                    -- ... and goes over its top this far above it (m)
TRAV_CLEAR_MARGIN = 0.05                 -- ... this far over it (m; over the skin - knees, soles, toes, seat)
TRAV_HIP_RANDOM = true                   -- hip high: a vault / hurdle, a mantle or one of the mod's vaults, at random
TRAV_HIP_H = { 0.45, 1.3 }               -- ... this high (m)
TRAV_HIP_MANTLE_D = 0.35                 -- ... a mantle only on to a top at least this deep (m)
TRAV_DROP_LET_GO = 0.8                   -- vaulting over with the ground beyond this much lower than the clip lands (or none): let go of past the edge, falling
TRAV_SLOPE_CHECK = true                  -- slopes (banks, hills, ramps) never vaulted / mantled / climbed:
TRAV_FACE_MIN_ANG = 60                   -- ... the face under the edge at least this steep (deg from flat) ...
TRAV_TOP_MAX_ANG = 25                    -- ... and the top past it rising no more than this (deg)

local function hz(v) return vec3(v.x, v.y, 0) end
local function unit(v) local l = v:length(); return l > 1e-6 and v * (1 / l) or nil end
local function clamp(x, a, b) if x < a then return a elseif x > b then return b end return x end
local function wrap(a) while a > math.pi do a = a - 2 * math.pi end; while a < -math.pi do a = a + 2 * math.pi end; return a end

-------------------------------------------------------------------------------
-- the montages (trav.json: their warp windows, pose-search range, blend-outs - from the .uasset files)
-------------------------------------------------------------------------------
local metaCache
function travMeta()
  if metaCache ~= nil then return metaCache or nil end
  metaCache = false
  local okR, d = pcall(jsonReadFile, DATA_DIR .. 'walker/trav.json')
  if okR and type(d) == 'table' then metaCache = d end
  return metaCache or nil
end

-- the chooser (CHT_TraversalMontages_Mover): first the action (its root table, rows in order), then
-- that action's table - every row that passes goes to the pose search. Ranges in cm (cm/s), inclusive;
-- nil: any. Modes: 'G' on the ground, 'A' in the air (InAir / Traversing).
local ROOT = {
  { act = 'Hurdle', F = true, B = true, BF = true, depth = { 0, 59 }, blh = { 50, nil } },
  { act = 'Mantle', F = true, B = true, BF = true, depth = { 0, 59 }, blh = { 0, 10 } },
  { act = 'Vault', F = true, B = true, BF = false, depth = { 0, 59 } },
  { act = 'Mantle', F = true, depth = { 59, nil } },
}
local function R(name, depth, height, speed, mode) return { name = 'trav_' .. name, depth = depth, height = height, speed = speed, mode = mode } end
local INF = nil
local TABLES = {
  Hurdle = {
    R('hurdle_1_0_stand_f_v2_lfoot', { 0, 25 }, { 0, 125 }, { 0, 100 }, 'G'),
    R('hurdle_1_0_walk_f_lfoot', { 0, 25 }, { 0, 125 }, { 100, 250 }, 'G'),
    R('hurdle_1_0_walk_f_rfoot', { 0, 25 }, { 0, 125 }, { 100, 250 }, 'G'),
    R('hurdle_1_0_run_f_lfoot', { 0, 25 }, { 0, 125 }, { 250, INF }, 'G'),
    R('hurdle_1_0_run_f_rfoot', { 0, 25 }, { 0, 125 }, { 250, INF }, 'G'),
    R('hurdle_1_0_stand_f_v2_rfoot', { 25, 60 }, { 0, 125 }, { 0, 100 }, 'G'),
    R('hurdle_1_0_walk_f_v2_lfoot', { 25, 60 }, { 0, 125 }, { 100, 250 }, 'G'),
    R('hurdle_1_0_walk_f_v2_rfoot', { 25, 60 }, { 0, 125 }, { 100, 250 }, 'G'),
    R('hurdle_1_0_run_f_v2_lfoot', { 25, 60 }, { 0, 125 }, { 25, INF }, 'G'),
    R('hurdle_1_0_run_f_v2_rfoot', { 25, 60 }, { 0, 125 }, { 25, INF }, 'G'),
    R('catch_hurdle_low_stand', { 0, 60 }, { 0, 50 }, nil, 'A'),
    R('catch_hurdle_med_stand', { 0, 60 }, { 50, 100 }, nil, 'A'),
    R('catch_hurdle_high_stand', { 0, 60 }, { 100, 200 }, nil, 'A'),
  },
  Mantle = {
    R('mantle_1_0_stand_f_lfoot', nil, { 0, 150 }, { 0, 100 }, 'G'),
    R('mantle_1_0_stand_f_rfoot', nil, { 0, 150 }, { 0, 100 }, 'G'),
    R('mantle_1_0_walk_f_lfoot', nil, { 0, 150 }, { 100, 250 }, 'G'),
    R('mantle_1_0_walk_f_rfoot', nil, { 0, 150 }, { 100, 250 }, 'G'),
    R('mantle_1_0_run_f_lfoot', nil, { 0, 150 }, { 250, INF }, 'G'),
    R('mantle_1_0_run_f_rfoot', nil, { 0, 150 }, { 250, INF }, 'G'),
    R('climb_start_2_5_stand_f_lfoot', nil, { 150, 275 }, { 0, 100 }, 'G'),
    R('climb_start_2_5_stand_f_rfoot', nil, { 150, 275 }, { 0, 100 }, 'G'),
    R('climb_start_2_5_walk_f_lfoot', nil, { 150, 275 }, { 100, 250 }, 'G'),
    R('climb_start_2_5_walk_f_rfoot', nil, { 150, 275 }, { 100, 250 }, 'G'),
    R('climb_start_2_5_run_f_lfoot', nil, { 150, 275 }, { 250, INF }, 'G'),
    R('climb_start_2_5_run_f_rfoot', nil, { 150, 275 }, { 250, INF }, 'G'),
    R('catch_mantle_low_stand', nil, { 0, 50 }, nil, 'A'),
    R('catch_mantle_med_stand', nil, { 50, 100 }, nil, 'A'),
    R('catch_cliff_high_stand', nil, { 100, 200 }, nil, 'A'),
  },
  Vault = {
    R('vault_1_0_stand_f_lfoot', { 0, 60 }, { 0, 125 }, { 0, 100 }, 'G'),
    R('vault_1_0_walk_f_rfoot', { 0, 60 }, { 0, 125 }, { 100, 250 }, 'G'),
    R('vault_1_0_run_f_lfoot', { 0, 60 }, { 0, 125 }, { 250, INF }, 'G'),
    R('catch_vault_low', { 0, 60 }, { 0, 50 }, nil, 'A'),
    R('catch_vault_med', { 0, 60 }, { 50, 80 }, nil, 'A'),
    R('catch_vault_high', { 0, 60 }, { 80, 200 }, nil, 'A'),
  },
}
local function inRange(v, r) return r == nil or ((r[1] == nil or v >= r[1]) and (r[2] == nil or v <= r[2])) end
-- (the depth the chooser goes by: as measured less a little - real props' tops are rounded / bevelled
-- and measure deeper than the sample's level blocks, so a 60 cm barrier would only ever be mantled on to)
local function chDepth(res) return max(0, (res.depth or 0) - TRAV_DEPTH_SLACK) end
function travActionFor(res)
  for _, row in ipairs(ROOT) do
    local ok = row.F == res.hasFront
    if ok and row.B ~= nil then ok = row.B == res.hasBack end
    if ok and row.BF ~= nil then ok = row.BF == res.hasFloor end
    if ok then ok = inRange(chDepth(res) * 100, row.depth) end
    if ok and row.blh then ok = inRange(res.backLedgeH * 100, row.blh) end
    if ok then return row.act end
  end
  return nil
end
function travRows(act, res, speed, air)
  local out = {}
  for _, row in ipairs(TABLES[act] or {}) do
    if (row.mode == 'A') == (air == true) and inRange(chDepth(res) * 100, row.depth) and inRange(res.height * 100, row.height)
      and inRange(speed * 100, row.speed) then out[#out + 1] = row end
  end
  return out
end

-------------------------------------------------------------------------------
-- a clip's path (baked: rootP - the root from its first frame, x left / y back / z up; attW / attR -
-- the ledge marker from the start / from the root that frame; frames - the hips from the root)
-------------------------------------------------------------------------------
local function at(list, f)
  local n = #list
  local i0 = floor(f); local t = f - i0
  local a = list[min(n, max(1, i0 + 1))]; local b = list[min(n, max(1, i0 + 2))]
  return vec3(a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t)
end
local function hipsRel(clip, f)
  local fr = clip.frames
  local n = #fr
  local i0 = floor(f); local t = f - i0
  local a = fr[min(n, max(1, i0 + 1))]; local b = fr[min(n, max(1, i0 + 2))]
  return vec3(a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t)
end
-- a clip vector (x left, y back, z up) for a body facing F -> world
local function toW(F, r) return UP:cross(F) * r.x - F * r.y + UP * r.z end
local function toL(F, v) return vec3(v:dot(UP:cross(F)), -v:dot(F), v.z) end

-------------------------------------------------------------------------------
-- the pose search (PSS_Traversal_Chooser): the ledge from the root (weight 15), the left foot from the
-- right one - where (1) and how it moves (1), each foot's speed up / down (0.3 each), where the root was
-- 0.4 s back (0.5) and its speed (1); each kind of feature scaled by how much it varies (Normalize)
-------------------------------------------------------------------------------
local PS_W = { ledge = 15, fpos = 1, fvel = 1, fvz = 0.3, past = 0.5, vel = 1 }
local psDB
local function featOf(get)
  -- get(): ledge (vec3), lf, rf (feet, vec3), lfv, rfv (feet speeds), past (vec3), vel (vec3)
  local g = get()
  local d = g.lf - g.rf
  local dv = g.lfv - g.rfv
  return { ledge = { g.ledge.x, g.ledge.y, g.ledge.z }, fpos = { d.x, d.y, d.z }, fvel = { dv.x, dv.y, dv.z },
           fvz = { g.lfv.z, g.rfv.z }, past = { g.past.x, g.past.y }, vel = { g.vel.x, g.vel.y } }
end
local function clipFeet(B, clip, f)
  local H = botClipFK(B, clip, f, false)
  local h = hipsRel(clip, f)
  local iL, iR = B.idx.LeftFoot, B.idx.RightFoot
  return h + H[iL], h + H[iR]
end
local psCo
local function travPoseDBInner(yieldy)
  local C, B, M = botClips(), botData(), travMeta()
  if not (C and B and M) then return nil end
  local rows = {}
  for name, m in pairs(M) do
    local clip = C[name]
    if clip and clip.attR and clip.rootP then
      local fps = clip.fps
      local s0, s1 = 0, 0
      if m.sample then s0, s1 = m.sample[1], m.sample[2]
      else
        -- (no range of its own: up to its first warp)
        s1 = 1e9
        for _, wp in ipairs(m.warps or {}) do s1 = min(s1, wp.t0) end
        if s1 > 1e8 then s1 = 0.5 end
      end
      local times = {}
      local t = s0
      while t <= s1 + 1e-6 do times[#times + 1] = t; t = t + 1 / fps end
      if #times == 0 or times[#times] < s1 - 1e-3 then times[#times + 1] = s1 end
      for _, tt in ipairs(times) do
        local f = tt * fps
        local h = 1 / fps
        local feat = featOf(function()
          local lf, rf = clipFeet(B, clip, f)
          local lf2, rf2 = clipFeet(B, clip, f + 1)
          local r0, rp = at(clip.rootP, f), at(clip.rootP, max(0, f - 0.4 * fps))
          local past = rp - r0
          if f - 0.4 * fps < 0 then
            -- (before the clip starts: going on as it starts)
            local v0 = (at(clip.rootP, 1) - at(clip.rootP, 0)) * fps
            past = (at(clip.rootP, 0) - r0) - v0 * (0.4 - f / fps)
          end
          local vel = (at(clip.rootP, f + 1) - r0) * fps
          return { ledge = at(clip.attR, f), lf = lf, rf = rf, lfv = (lf2 - lf) * fps, rfv = (rf2 - rf) * fps, past = past, vel = vel }
        end)
        rows[#rows + 1] = { name = name, t = tt, feat = feat }
      end
      if yieldy and os.clock() - (botGroupSliceT or 0) > (BOT_GROUP_SLICE or 0.003) then coroutine.yield() end
    end
  end
  if #rows == 0 then psDB = false; return nil end
  -- (Normalize: each kind of feature over its own spread across all the rows)
  local scale = {}
  for k, _ in pairs(PS_W) do
    local nd = #rows[1].feat[k]
    local s, s2, cnt = 0, 0, 0
    for _, r in ipairs(rows) do for i = 1, nd do local v = r.feat[k][i]; s = s + v; s2 = s2 + v * v; cnt = cnt + 1 end end
    local mean = s / cnt
    local sd = sqrt(max(1e-6, s2 / cnt - mean * mean))
    scale[k] = PS_W[k] / max(0.02, sd)
  end
  psDB = { rows = rows, scale = scale }
  log('I', logTag, string.format('Traversal: %d pose-search frames from %d montages%s', #rows, (function() local c = 0; for _ in pairs(M) do c = c + 1 end; return c end)(), yieldy and ' (built ahead)' or ''))
  return psDB
end
function travPoseDB()
  if psCo then
    -- (being built ahead: finished now)
    while psCo and coroutine.status(psCo) ~= 'dead' do
      local ok, e = coroutine.resume(psCo)
      if not ok then log('W', logTag, 'Traversal pose search: ' .. tostring(e)); psDB = false; break end
    end
    psCo = nil
  end
  if psDB ~= nil then return psDB or nil end
  psDB = false
  local ok, r = pcall(travPoseDBInner, false)
  if not ok then log('W', logTag, 'Traversal pose search: ' .. tostring(r)); return nil end
  return r
end
-- (built ahead: a slice a frame - botGroupsPrewarm, once the clips are read)
function travPoseDBPrewarm()
  if psDB ~= nil then return true end
  if not psCo then psCo = coroutine.create(function() travPoseDBInner(true) end) end
  local ok, e = coroutine.resume(psCo)
  if not ok then log('W', logTag, 'Traversal pose search (ahead): ' .. tostring(e)); psCo = nil; psDB = false
  elseif coroutine.status(psCo) == 'dead' then psCo = nil; if psDB == nil then psDB = false end end
  return psDB ~= nil
end
local function poseCost(a, b, scale)
  local c = 0
  for k, sc in pairs(scale) do
    local x, y = a[k], b[k]
    for i = 1, #x do local d = (x[i] - y[i]) * sc; c = c + d * d end
  end
  return c
end

-------------------------------------------------------------------------------
-- sweeps (a capsule swept, as rays from points through it) against everything
-------------------------------------------------------------------------------
local function rayAll(o, d, len, selfId)
  if climbRayHit then return climbRayHit(o, d, len, selfId) end
  local okR, t = pcall(castRayStatic, o, d, len)
  if okR and type(t) == 'number' and t < len - 1e-3 then return t end
end
-- a capsule (centre A, radius r, half-height hh, upright) swept to B: the distance it gets (nil: all
-- the way), where it hit, what (a vehicle id or nil), and whether it started overlapping something
local function sweep(A, Bp, r, hh, selfId)
  local d = Bp - A
  local L = d:length()
  local dir = L > 1e-5 and d * (1 / L) or vec3(0, 0, -1)
  -- (sample points through it: up its axis, and to either side across the way it goes)
  local side = unit(dir:cross(UP)) or vec3(1, 0, 0)
  local rs = r * 0.85
  -- (a low row too, ~30 cm off the ground: a low armco's rail is all below the next one up)
  local zs = { -(hh - TRAV_LOW_RAY), -(hh - r * 0.7), -(hh - r) * 0.5, 0, (hh - r) * 0.5, hh - r * 0.7 }
  local best, hitP, hitV, overlap
  for _, z in ipairs(zs) do
    for _, s in ipairs({ -rs, 0, rs }) do
      local o = A + UP * z + side * s
      -- (from the centre out to the point: something there - it starts inside it)
      local off = o - A
      local ol = off:length()
      if ol > 0.02 and not overlap then
        local t0 = rayAll(A, off * (1 / ol), ol, selfId)
        if t0 then overlap = true end
      end
      -- (the point's lead: how far it sticks out ahead along the way)
      local lead = sqrt(max(0, r * r - s * s))
      if dir.z < -0.7 then lead = hh + z elseif dir.z > 0.7 then lead = hh - z end
      local t, v = rayAll(o, dir, L + lead, selfId)
      if t then
        local tt = t - lead
        if not best or tt < best then best, hitP, hitV = tt, o + dir * t, v end
      end
    end
  end
  if best then best = max(0, best) end
  return best, hitP, hitV, overlap
end

-------------------------------------------------------------------------------
-- the ledges where the sweep hit (GetLedgeTransforms, for a face found by rays): the top edge of the
-- face hit (its outward normal: toward him), how far it runs to either side (at least
-- TRAV_MIN_LEDGE, the front ledge kept half of that from either end), and the edge opposite it
-- across the top (the back ledge: the nearest point on it to the front one)
-------------------------------------------------------------------------------
local function topAt(p, zTop, selfId, tol)
  -- the top near zTop at p (a ray down from a little above): its height, or nil
  local o = vec3(p.x, p.y, zTop + (tol or 0.3))
  local t = rayAll(o, UP * -1, (tol or 0.3) * 2 + 0.2, selfId)
  if t then return o.z - t end
end
-- a slope rather than a ledge (nil: a ledge): the face just under the edge E (normal N, out toward
-- him) leaning back more than TRAV_FACE_MIN_ANG from flat, or the top past it rising more than
-- TRAV_TOP_MAX_ANG
function travSlopeWhy(E, N, zTop, feetZ, selfId)
  local In = N * -1
  local tanF = math.tan(math.rad(TRAV_FACE_MIN_ANG))
  -- (the face: just out in front of the edge the ground is well below it on a wall; on a slope it's
  -- hardly lower than the edge - a ray down there, 30 cm out)
  local need = min(zTop - feetZ, 0.3 * tanF) * 0.85
  if need > 0.08 then
    local o = vec3(E.x, E.y, zTop + 0.1) + N * 0.3
    local t = rayAll(o, UP * -1, zTop - feetZ + 0.6, selfId)
    local zf = t and (o.z - t) or (feetZ - 0.5)
    if zTop - zf < need then
      return string.format('a slope, not a ledge (its face %.0f deg)', math.deg(math.atan(max(0, zTop - zf) / 0.3)))
    end
  end
  -- (the top: still climbing past the edge)
  local tanT = math.tan(math.rad(TRAV_TOP_MAX_ANG))
  local zPrev, step = zTop, 0.3
  for i = 1, 2 do
    local z = topAt(E + In * (step * i), zPrev, selfId, 0.4)
    if not z then break end
    if z - zPrev > step * tanT + 0.03 then
      return string.format('a slope, not a ledge (its top rising %.0f deg)', math.deg(math.atan((z - zPrev) / step)))
    end
    zPrev = z
  end
  return nil
end
function travLedges(H, D, feetZ, selfId, onVeh)
  -- the face's normal: rays either side of the hit, along the sweep, at its height
  local side = unit(D:cross(UP)) or vec3(1, 0, 0)
  local N
  do
    local pts = {}
    for _, s in ipairs({ -0.15, 0.15 }) do
      local o = H - D * 0.4 + side * s
      local t = rayAll(o, D, 0.8, selfId)
      if t then pts[#pts + 1] = o + D * t end
    end
    if #pts == 2 then
      local T = unit(hz(pts[2] - pts[1]))
      if T then N = unit(T:cross(UP)); if N and N:dot(D) > 0 then N = N * -1 end end
    end
    N = N or (hz(D) * -1):normalized()
  end
  local In = N * -1                                                  -- (into it)
  -- the top above the hit: a ray down just inside the face, from no higher than he could get
  local x0 = H + In * 0.08
  local o = vec3(x0.x, x0.y, feetZ + TRAV_TOP_MAX + 0.2)
  local t = rayAll(o, UP * -1, o.z - H.z + 0.05, selfId)
  if not t then return nil end
  local zTop = o.z - t
  if zTop < H.z - 0.02 or zTop - feetZ > TRAV_TOP_MAX then return nil end
  -- the face's edge at the top: in from the front along the normal, just under the top
  local E
  do
    local o2 = vec3(H.x, H.y, zTop - 0.04) + N * 0.6
    local t2 = rayAll(o2, In, 1.2, selfId)
    E = t2 and (o2 + In * t2) or vec3(x0.x, x0.y, zTop)
    E = vec3(E.x, E.y, zTop)
  end
  -- how far the edge runs either way (the top there, the face under it)
  local T = UP:cross(N)
  local function runs(sign)
    local s, step = 0, 0.1
    while s < 1.0 do
      local p = E + T * (sign * (s + step))
      local z = topAt(p + In * 0.08, zTop, selfId, 0.12)
      if not z or abs(z - zTop) > 0.12 then break end
      local of = p + N * 0.35 + UP * (-0.08)
      local tf = rayAll(vec3(of.x, of.y, zTop - 0.08), In, 0.5, selfId)
      if not tf or abs(tf - 0.35) > 0.2 then break end
      s = s + step
    end
    return s
  end
  -- (not a slope: the ground rising - a bank, a hill, a ramp - is walked up, never vaulted / mantled.
  -- The face under the edge has to be steep, and the top past it near level)
  if TRAV_SLOPE_CHECK and not onVeh then
    local why = travSlopeWhy(E, N, zTop, feetZ, selfId)
    -- (and the ground from 1.5 m out up to just past the edge: rising with no step in it - a hill
    -- steepening near its top passed the face test)
    if not why and climbSmoothRise then
      local P = E + N * 1.5; P = vec3(P.x, P.y, feetZ)
      why = climbSmoothRise(P, In, 1.75)
    end
    if why then return { N = N, zTop = zTop, slope = why } end
  end
  local lft, rgt = runs(1), runs(-1)
  local res = { N = N, zTop = zTop }
  if lft + rgt < TRAV_MIN_LEDGE then res.width = lft + rgt; return res end
  -- the front ledge: the nearest point on it to the hit, half the minimum width in from either end
  local s = clamp((H - E):dot(T), -rgt + TRAV_MIN_LEDGE / 2, lft - TRAV_MIN_LEDGE / 2)
  res.front = E + T * s
  res.width = lft + rgt
  -- the far edge across the top (where the top ends, going in): the back ledge
  local last = 0
  local step = 0.1
  local s2 = step
  local endFound = false
  local zb = zTop
  while s2 <= TRAV_DEPTH_MAX do
    local p = res.front + In * s2
    local z = topAt(p, zb, selfId, 0.25)
    if not z or abs(z - zb) > 0.2 then endFound = true; break end
    zb = z; last = s2; s2 = s2 + step
  end
  if not endFound then last = TRAV_DEPTH_MAX end
  -- (refined: a ray back toward the front at the top's height finds the far face)
  local bp = res.front + In * (last + step)
  if endFound then
    local o3 = vec3(bp.x, bp.y, zb - 0.04) + In * 0.3
    local t3 = rayAll(o3, N, 0.3 + step + 0.05, selfId)
    if t3 then bp = o3 + N * t3 else bp = res.front + In * last end
  else bp = res.front + In * last end
  res.back = vec3(bp.x, bp.y, zb)
  res.backN = In
  return res
end

-------------------------------------------------------------------------------
-- TryTraversalAction
-------------------------------------------------------------------------------
-- (where he is: his feet, the way his body faces, his speed)
local function bodyF(w)
  local a = w.lagYaw or 0
  return unit(w.B * -math.cos(a) + w.L * math.sin(a)) or (w.B * -1)
end
local function feetOf(w)
  return w.refPos + (w.U or UP) * (w.onThing and (w.footOff or WALK_GROUND) or (w.groundZ or WALK_GROUND))
end
function travCanDo(w)
  if not TRAV_ON or not travMeta() then return false end
  return not (w.climb or w.rag or w.ko or w.slide or w.rest or w.landC)
end
-- the trace (GetTraversalCheckInputs): along his speed (over 0.5 m/s, else where he faces) 0.75 - 3 m
-- by his speed forward on the ground; in the air along the keys (else facing) 0.75 m, ending 0.5 m up
local function checkInputs(w, air)
  local F = bodyF(w)
  local v = w.vWorld and hz(w.vWorld) or vec3(0, 0, 0)
  if air then
    local inp = walkerInput[w.vid] or {}
    local mv = w.L * -(inp.x or 0) + w.B * -(inp.y or 0)
    local dir = (mv:length() > 0.1 and unit(hz(mv))) or F
    return { dir = dir, dist = 0.75, endOff = UP * 0.5, r = 0.30, hh = 0.86 }
  end
  local dir = v:length() > 0.5 and unit(v) or F
  local fwd = v:dot(F)
  local dist = 0.75 + (3.0 - 0.75) * clamp(fwd / 3.75, 0, 1)
  return { dir = dir, dist = dist, endOff = vec3(0, 0, 0), r = 0.30, hh = 0.60 }
end
-- why the last try failed (for the log)
local function fail(w, why, res)
  w.travWhy = why
  return false, why, res
end
local QUICK_Z = { -0.9, -0.55, 0, 0.55 }   -- (x the capsule's half-height: ~0.32, 0.53, 0.86, 1.19 m off the ground)
function travCheck(w, air, quick)
  local inp = checkInputs(w, air)
  local feet = feetOf(w)
  local actor = feet + UP * TRAV_CAPSULE_HH
  -- 2.1: the sweep ahead - what it hits
  local A = actor
  local Bp = actor + inp.dir * inp.dist + inp.endOff
  -- (the check on its own, sprinting - every other frame: three rays up the middle first; the whole
  -- capsule's sweep (~15 rays) only when one of them finds something ahead)
  if quick then
    local d = Bp - A
    local len = d:length() + inp.r
    if len > 1e-3 then
      local dir = d * (1 / d:length())
      local any = false
      for _, z in ipairs(QUICK_Z) do
        if rayAll(A + UP * (z * inp.hh), dir, len, w.vid) then any = true; break end
      end
      if not any then w.travNothing = true; return fail(w, 'nothing ahead') end
    end
  end
  local t, hitP, hitV = sweep(A, Bp, inp.r, inp.hh, w.vid)
  if not t then return fail(w, 'nothing ahead') end
  -- the ledges there
  local L = travLedges(hitP, inp.dir, feet.z, w.vid, hitV ~= nil)
  if not L then return fail(w, 'no top to it') end
  if L.slope then return fail(w, L.slope) end
  if not L.front then return fail(w, string.format('ledge too narrow (%.2f m)', L.width or 0)) end
  local res = { hasFront = true, front = L.front, frontN = L.N, vid = hitV, hit = hitP }
  res.height = L.front.z - feet.z
  -- 3.2: room to get up there (from where he is to just over the front ledge)
  local r, hh = TRAV_CAPSULE_R, TRAV_CAPSULE_HH
  local roomF = L.front + L.N * (r + 0.02) + UP * (hh + 0.02)
  local t1, _, _, ov1 = sweep(actor, roomF, r, hh, w.vid)
  if t1 or ov1 then return fail(w, ov1 and 'no room where he stands' or 'no room to get up to the ledge', res) end
  -- 3.4: room across the top to the far ledge
  res.hasBack = L.back ~= nil
  if L.back then
    res.back, res.backN = L.back, L.backN
    local roomB = L.back + L.backN * (r + 0.02) + UP * (hh + 0.02)
    local t2, hp2 = sweep(roomF, roomB, r, hh, w.vid)
    if t2 then
      -- (no room across: no back ledge - its depth as far as the room goes)
      res.hasBack = false
      res.depth = hz(hp2 - L.front):length()
    else
      res.depth = hz(L.front - L.back):length()
      -- 3.6: the floor beyond the far ledge (down from there, 50 cm below the ledge at most for the capsule's middle)
      local endB = L.back + L.backN * (r + 0.02) - UP * 0.5
      local t3, hp3 = sweep(roomB, endB, r, hh, w.vid)
      if t3 then
        local floorP = roomB + (endB - roomB):normalized() * t3 - UP * hh
        -- (the floor's height: a ray straight down there)
        local tf = rayAll(vec3(floorP.x, floorP.y, L.back.z), UP * -1, 3.0, w.vid)
        res.hasFloor = true
        res.floor = tf and vec3(floorP.x, floorP.y, L.back.z - tf) or floorP
        res.backLedgeH = abs(res.floor.z - L.back.z)
      else
        res.hasFloor = false
      end
    end
  else
    res.depth = TRAV_DEPTH_MAX
  end
  res.backLedgeH = res.backLedgeH or 0
  return true, nil, res
end

-- the pose search over the rows that passed: the clip and the time to start it from
local function travPick(w, rows, res, F, feet)
  local db = travPoseDB()
  if not db then return nil end
  local allowed = {}
  for _, r in ipairs(rows) do allowed[r.name] = true end
  -- (him now, in his body's frame)
  local B = botData()
  local q = featOf(function()
    local Hw = w.poseH
    local function bw(name)
      local bi = B.idx[name]
      local p = Hw and Hw[bi]
      if not p then return vec3(0, 0, 0) end
      local wp = w.refPos + w.L * p.x + w.B * p.y + (w.U or UP) * p.z
      return toL(F, wp - feet)
    end
    local lf, rf = bw('LeftFoot'), bw('RightFoot')
    local pl, pr = w.travPrevLF or lf, w.travPrevRF or rf
    local dtp = max(1e-3, w.dtLast or 0.016)
    local hist = w.travHist or {}
    local past = vec3(0, 0, 0)
    local now = w.clock or 0
    for i = #hist, 1, -1 do
      if now - hist[i].t >= 0.4 then past = toL(F, hist[i].p - feet); break end
      if i == 1 then past = toL(F, hist[1].p - feet) end
    end
    local v = w.vWorld and toL(F, hz(w.vWorld)) or vec3(0, 0, 0)
    return { ledge = toL(F, res.front - feet), lf = lf, rf = rf, lfv = (lf - pl) * (1 / dtp), rfv = (rf - pr) * (1 / dtp), past = past, vel = v }
  end)
  -- (each montage's best moment; then one of the few that fit near as well, at random - not the
  -- same one every time)
  local perClip = {}
  for _, r in ipairs(db.rows) do
    if allowed[r.name] then
      local c = poseCost(q, r.feat, db.scale)
      local e = perClip[r.name]
      if not e or c < e.c then perClip[r.name] = { r = r, c = c } end
    end
  end
  local list = {}
  for _, e in pairs(perClip) do list[#list + 1] = e end
  if #list == 0 then return nil end
  table.sort(list, function(a, b) return a.c < b.c end)
  local bc = list[1].c
  local pool = {}
  for i = 1, min(#list, TRAV_RANDOM_TOP) do
    if list[i].c <= bc * TRAV_RANDOM_COST + 0.5 then pool[#pool + 1] = list[i] end
  end
  local pick = pool[math.random(#pool)]
  return pick.r, pick.c
end

-- the jump key (pressed / held): a traversal - true if one started
function travTry(w, C, why)
  if not travCanDo(w) then return false end
  -- (diving: nothing takes him out of it - the sprint's own check caught the obstacle under him in
  -- the air and swapped the dive for a hurdle)
  if w.jump and w.jump.dive then return false end
  local air = (w.inAir or (w.air or 0) > 0.05 or (w.jump and w.jump.phase == 'air')) and true or false
  local ok, whyNot, res = travCheck(w, air, why == 'auto')
  if not ok then
    if TRAV_LOG and why == 'press' then log('I', logTag, 'Traversal: none - ' .. tostring(whyNot)) end
    return false, res
  end
  -- (in the air: only something worth hanging from - a real drop under its edge, as 14_climb's
  -- catch: not a low wall, an armco, a bollard)
  if air and climbHangable and res.front then
    if not climbHangable({ E = res.front, F = res.frontN * -1, top = res.front.z }, w.vid) then
      if TRAV_LOG and why == 'press' then log('I', logTag, 'Traversal: none in the air - nothing to hang from there') end
      return false, res
    end
  end
  local act = travActionFor(res)
  if not act then
    if TRAV_LOG and why == 'press' then log('I', logTag, string.format('Traversal: no action for it (%.2f m high, %.2f m deep, back ledge %s, floor beyond %s, %.2f m down)',
      res.height, res.depth or 0, tostring(res.hasBack), tostring(res.hasFloor), res.backLedgeH or 0)) end
    return false, res
  end
  local speed = w.vWorld and hz(w.vWorld):length() or 0
  -- (a wide one, hip high, running at it: the long dive vault over it - 14_climb - not a mantle on to it)
  if not air and why ~= 'press' and (w.clock or 0) - (w.divePending or -9) < 0.25 then return false, res end   -- (a dive over it is coming / looking up for one)
  -- (sprinting, looking up: the dive and roll has it, whatever it is)
  if not air and (why ~= 'auto' or not DIVE_ON_JUMP_ONLY) and botDiveLookUp and botDiveLookUp(w) and climbDiveLookAhead then
    local okL, VL = pcall(climbDiveLookAhead, w)
    if okL and VL then w.divePending = w.clock or 0; return false, res end
  end
  if not BOT_DIVE_LOOK_ONLY and act == 'Mantle' and not air and speed > 2.0 and (res.height or 9) <= (CLIMB_DIVE_MAX_H or 1.3) and climbDiveAhead then
    local okD, V = pcall(climbDiveAhead, w)
    if not (okD and V) and (res.depth or 0) >= 0.9 and (w.clock or 0) - (w.diveWhyT or -9) > 2 then
      w.diveWhyT = w.clock or 0
      log('I', logTag, string.format('Traversal: a wide one (%.2f m high, %.2f m deep) - no dive: %s', res.height or 0, res.depth or 0, okD and tostring(VAULT_WHY) or tostring(V)))
    end
    if okD and V then
      if TRAV_LOG and why == 'press' then log('I', logTag, string.format('Traversal: a wide one (%.2f m across) - a dive over it', V.depth)) end
      return false, res
    end
  end
  -- (variety: a vault / hurdle over a waist-high one, running - now and then one of the other vaults
  -- instead (14_climb's: Vault, Vault 3, Vault Over Box, Hand Plant), decided once per obstacle;
  -- left to them while they can still take it)
  -- (hip high - TRAV_HIP_H: one of the vaults / hurdles, a mantle up on to it, or one of the mod's
  -- own vaults, at random - picked once as he comes up to it, kept for that obstacle)
  local hipH = not air and (res.height or 0) >= TRAV_HIP_H[1] and (res.height or 9) <= TRAV_HIP_H[2]
  if hipH and TRAV_HIP_RANDOM then
    local now = w.clock or 0
    local hp = w.hipPick
    if not hp or now - hp.t > 1.5 or hz(hp.p - res.front):length() > 1.0 then
      local opts = { act }
      -- (on to it: only a top he can stand on)
      if act ~= 'Mantle' and (not res.hasBack or (res.depth or 0) >= TRAV_HIP_MANTLE_D) then opts[#opts + 1] = 'Mantle' end
      if speed > 2.0 and climbVaultTry then opts[#opts + 1] = 'old' end
      hp = { t = now, p = res.front, pick = opts[math.random(#opts)] }
      w.hipPick = hp
      if TRAV_LOG then log('I', logTag, string.format('Traversal: hip high (%.2f m) - %s, of %d ways', res.height, hp.pick == 'old' and 'one of the mod\'s vaults' or hp.pick, #opts)) end
    end
    hp.t = now
    if hp.pick == 'old' then
      w.vaultRoll = { t = now, old = true }
      return false, res
    elseif hp.pick == 'Mantle' then act = 'Mantle' end
  elseif (act == 'Vault' or act == 'Hurdle') and not air and speed > 2.0 and climbVaultTry and TRAV_OLD_VAULT_CHANCE > 0 then
    local now = w.clock or 0
    local vr = w.vaultRoll
    if not vr or now - vr.t > 1.5 then vr = { t = now, old = math.random() < TRAV_OLD_VAULT_CHANCE }; w.vaultRoll = vr end
    if vr.old and now - vr.t < 1.2 then return false, res end
  end
  local rows = travRows(act, res, speed, air)
  if #rows == 0 then
    if TRAV_LOG and why == 'press' then log('I', logTag, string.format('Traversal: %s - no montage for %.2f m high, %.2f m deep at %.1f m/s%s', act, res.height, res.depth or 0, speed, air and ' (in the air)' or '')) end
    return false, res
  end
  local F = bodyF(w)
  local feet = feetOf(w)
  local pick = travPick(w, rows, res, F, feet)
  if not pick then return false, res end
  local clip = C[pick.name]
  local M = travMeta()[pick.name]
  if not (clip and M) then return false, res end
  return travStart(w, C, clip, M, pick.t, act, res, F, feet), res
end

-------------------------------------------------------------------------------
-- PerformTraversalAction + SetWarpTargets: the montage from the picked time, its root's motion warped
-- in its windows onto the targets: FrontLedge (the ledge marker onto the front ledge, facing into it),
-- BackLedge (vault / hurdle: the root onto the back ledge), BackFloor (hurdle: the root down beyond it,
-- as far past the back ledge as the clip lands past its own)
-------------------------------------------------------------------------------
local function distFromLedge(clip, t)
  -- (the clip's Distance_From_Ledge: its root from the ledge marker, across the ground)
  local a = at(clip.attR, t * clip.fps)
  return sqrt(a.x * a.x + a.y * a.y)
end
local function windowEnd(M, name)
  local e
  for _, wp in ipairs(M.warps or {}) do if wp.name == name then e = max(e or 0, wp.t1) end end
  return e
end
function travStart(w, C, clip, M, t0, act, res, F, feet)
  local targets = {}
  targets.FrontLedge = { p = res.front + UP * 0.005, yaw = -res.frontN }
  if (act == 'Vault' or act == 'Hurdle') and res.hasBack and res.back then
    targets.BackLedge = { p = res.back }
  end
  if act == 'Hurdle' and res.hasFloor and res.floor and res.back then
    local eL, eF = windowEnd(M, 'BackLedge'), windowEnd(M, 'BackFloor')
    if eF then
      local dL = eL and distFromLedge(clip, eL) or nil
      local dF = distFromLedge(clip, eF)
      local off = dL and abs(dL - dF) or 0
      local p = res.back + res.backN * off
      targets.BackFloor = { p = vec3(p.x, p.y, res.floor.z) }
    end
  end
  local bOff, bR = walkerBall(w)
  local cl = { phase = 'trav', clip = clip, M = M, t = 0, mt = t0, act = act, res = res, targets = targets,
               P = feet, F = F, fast = 14.0, direct = true, gOff = climbBallOff(w, bOff), ballR = bR or 0.37,
               L = { E = res.front, F = res.frontN * -1, top = res.front.z, h = res.height, floor = feet.z, d = res.depth or 0, vid = res.vid },
               depth = res.depth or 0, spd = w.vWorld and hz(w.vWorld):length() or 0 }
  w.climb = cl
  climbHoldBall(w)
  w.jump, w.tc, w.landC, w.stopC, w.react = nil, nil, nil, nil, nil
  w.unfreezeAt = nil
  botFreeze(w, true)
  if res.vid then cl.ghost = true; climbGhost(w, true) end
  w.travLast = w.clock or 0
  log('I', logTag, string.format('Traversal: %s - %s from %.2f s (%.2f m high, %.2f m deep%s%s)%s', act, clip.name, t0, res.height, res.depth or 0,
    res.hasBack and ', back ledge' or '', res.hasFloor and string.format(', floor %.2f m below it', res.backLedgeH or 0) or '', res.vid and ' on a vehicle' or ''))
  return true
end

-- one frame of it (climbUpdate's 'trav' phase): the blend list, the body's turn against the walker
function travUpdate(C, w, cl, dt)
  local clip, M = cl.clip, cl.M
  local fps = clip.fps
  local t1 = cl.mt or cl.t
  local t2 = t1 + dt * (M.rate or 1)
  local endT = M['end'] or ((clip.n - 1) / fps)
  t2 = min(t2, endT)
  -- the root's own motion this step
  local r1, r2 = at(clip.rootP, t1 * fps), at(clip.rootP, t2 * fps)
  cl.P = cl.P + toW(cl.F, r2 - r1)
  -- the warps (each window: what's left of the error to its target, shared out over what's left of it)
  for _, wp in ipairs(M.warps or {}) do
    local tg = cl.targets[wp.name]
    if tg and t2 > wp.t0 and t1 < wp.t1 then
      local from = max(t1, wp.t0)
      local left = wp.t1 - from
      local frac = left > 1e-4 and clamp((min(t2, wp.t1) - from) / left, 0, 1) or 1
      -- (the turn first: facing into the ledge)
      if wp.rot and tg.yaw then
        local a = atan2(tg.yaw.y, tg.yaw.x) - atan2(cl.F.y, cl.F.x)
        local da = wrap(a) * frac
        local c, s = math.cos(da), math.sin(da)
        cl.F = vec3(cl.F.x * c - cl.F.y * s, cl.F.x * s + cl.F.y * c, 0)
      end
      local Wa = wp.bone and at(clip.attW, wp.t1 * fps) or at(clip.rootP, wp.t1 * fps)
      local pred = cl.P + toW(cl.F, Wa - r2)
      local err = tg.p - pred
      if wp.ignoreZ then err = vec3(err.x, err.y, 0) end
      cl.P = cl.P + err * frac
    end
  end
  -- down to the real floor beyond (a vault has no Back Floor window: its landing is where its run-up
  -- was - the floor beyond lower / higher, he'd be left in the air at its end): after its last warp
  -- window the root's height eased over to the floor under where it lands, by the landing
  if not cl.landFix then
    local tw = 0
    for _, wp in ipairs(M.warps or {}) do tw = max(tw, wp.t1) end
    cl.landFix = { tw = tw }
    if not cl.targets.BackFloor then
      -- (the landing: the clip's root back down to its ground after the last window)
      local tl
      for i = floor(tw * fps) + 1, clip.n - 1 do
        local r = clip.rootP[i + 1]
        if r and r[3] <= 0.03 then tl = i / fps; break end
      end
      -- (by its blend-out at the latest - he's out of it then)
      for _, bo in ipairs(M.blendOut or {}) do if tl and bo.t < tl then tl = bo.t end end
      if tl and tl > tw + 0.05 then cl.landFix.tl = tl end
    end
  end
  local lf = cl.landFix
  if lf.tl and t2 > lf.tw and t1 < lf.tl then
    if lf.dz == nil then
      -- (where it lands: the root then, and the floor under it)
      local land = cl.P + toW(cl.F, at(clip.rootP, lf.tl * fps) - r2)
      local o = vec3(land.x, land.y, cl.L.top + 0.5)
      local okR, t = pcall(castRayStatic, o, UP * -1, 6)
      local gz = (okR and type(t) == 'number' and t < 6) and (o.z - t) or nil
      lf.dz = gz and clamp(gz - land.z, -1.5, 0.6) or 0
      lf.done = 0
      -- (a real drop beyond - a building's edge, a wall with a long way down behind it: not lowered
      -- down its face with him (the walker dragged down the wall, spasming out); he goes over and is
      -- let go of past the far edge, falling on his own)
      if not gz or gz - land.z < -TRAV_DROP_LET_GO then lf.dz, lf.bigDrop = 0, true end
    end
    local u = clamp((t2 - lf.tw) / (lf.tl - lf.tw), 0, 1)
    local want = lf.dz * u * u
    cl.P = cl.P + UP * (want - lf.done)
    lf.done = want
  end
  cl.mt = t2
  local f = t2 * fps
  local out = { { clip, f, 1 } }
  if lf.bigDrop and t2 > lf.tw then
    local sOver = (cl.P - cl.L.E):dot(cl.L.F)
    if sOver > (cl.depth or 0) + (cl.ballR or 0.37) + 0.05 then
      log('I', logTag, string.format('Traversal: over the edge - a drop beyond it: let go of at %.2f s', t2))
      local inp0 = walkerInput[w.vid] or {}
      travEnd(C, w, cl, 0.3, true, f)
      return out, (w.L and w.B) and atan2(cl.F:dot(w.L), -cl.F:dot(w.B)) or 0
    end
  end
  local by = 0
  if w.L and w.B then by = atan2(cl.F:dot(w.L), -cl.F:dot(w.B)) end
  -- the blend-outs (BP_NotifyState_MontageBlendOut): always / with the move keys held / falling
  local inp = walkerInput[w.vid] or {}
  local moving = abs(inp.y or 0) > 0.3 or abs(inp.x or 0) > 0.3
  local stopAt
  for _, bo in ipairs(M.blendOut or {}) do
    if t2 >= bo.t and t2 <= bo.t1 then
      -- (falling: the floor well below where the clip has him - the walker is held up off the ground
      -- through the whole traversal, so its own in-the-air says nothing here)
      local falling = false
      if bo.cond == 2 then
        local o = cl.P + UP * 0.3
        local okR, t = pcall(castRayStatic, o, UP * -1, 1.0)
        falling = not (okR and type(t) == 'number' and t < 0.55)
      end
      if bo.cond == 0 or (bo.cond == 1 and moving) or (bo.cond == 2 and falling) then stopAt = bo; break end
    end
  end
  if stopAt or t2 >= endT - 1e-4 then
    travEnd(C, w, cl, stopAt and stopAt.time or 0.25, moving, f)
    return out, by
  end
  w.climbRoot = cl.P + toW(cl.F, hipsRel(clip, f))
  -- clearance (as the mod's own vaults have): over the top, his feet, toes and knees kept
  -- TRAV_CLEAR_MARGIN over it - the sample's clips are made for its blocks, a real top deeper / higher
  -- had the legs through it. The body lifted the shortfall, eased off again past it
  if TRAV_CLEAR and (cl.act == 'Hurdle' or cl.act == 'Vault') and cl.L and cl.L.top and not cl.ghost and climbLegShort then
    if cl.prof == nil then cl.prof = climbLegProfile and climbLegProfile(cl.L.E, cl.L.F, cl.depth or 0.5, cl.L.top, cl.L.floor, w.vid) or false end
    local need = climbLegShort(clip, f, w.climbRoot, cl.L.F, cl.L.E, cl.depth or 0.5, cl.L.top, TRAV_CLEAR_MARGIN, cl.prof or nil)
    local lift = climbLegLift(cl, need, dt)
    if lift > 0.001 then w.climbRoot = w.climbRoot + UP * lift end
  end
  -- the walker: under him, its ball kept clear of the obstacle (over its top while over it, back from
  -- its face till he's up); passing through a vehicle
  local gOff = cl.gOff or WALK_GROUND
  local r = cl.ballR or 0.37
  local want = cl.P - UP * gOff
  -- (lifted over the top whether or not it's passing through: a barrier prop it should pass through but
  -- doesn't, and the map's own, both cleared)
  do
    local L = cl.L
    local s = (want - L.E):dot(L.F)
    local bottom = w.refPos.z + gOff
    -- (up early - from TRAV_BALL_LEAD before the face - and well clear of the top: the walker's moved after
    -- the body, a frame or two behind it, and caught on the top's edge it stopped there while the body
    -- went on over)
    local overlap = s + r > -TRAV_BALL_LEAD and s - r < cl.depth + 0.02
    if overlap then
      want.z = max(want.z, L.top + TRAV_BALL_CLEAR - gOff)
      if bottom < L.top + 0.04 and not cl.ghost then
        local s0 = (w.refPos - L.E):dot(L.F)
        if s > s0 and s0 + r > -0.02 then want = want - L.F * (s - s0) end
        if s0 + r <= -0.02 and s + r > -0.02 then want = want - L.F * (s + r + 0.02) end
      end
    end
  end
  -- (never pushed down into the ground under it - a kerb, the floor beyond: the physics would shove
  -- it back out, shooting him up)
  do
    local o = vec3(want.x, want.y, want.z + gOff + 0.6)
    local okR, t = pcall(castRayStatic, o, UP * -1, 1.2)
    if okR and type(t) == 'number' and t < 1.2 then
      local gz = o.z - t
      if want.z + gOff < gz + 0.01 then want.z = gz + 0.01 - gOff end
    end
  end
  w.climbWant = climbEaseWant and climbEaseWant(cl, want, dt) or want
  -- the camera: not lifted with the walker's ball as it clears the obstacle - it follows a smooth
  -- line from the ground he starts on to the ground he ends on (the top, mantling)
  do
    local tEnd = endT
    for _, bo in ipairs(M.blendOut or {}) do tEnd = min(tEnd, bo.t) end
    cl.t0 = cl.t0 or t1
    local u = clamp((t2 - cl.t0) / max(0.1, tEnd - cl.t0), 0, 1)
    local z0 = cl.L.floor
    local z1 = z0
    if cl.act == 'Mantle' then z1 = cl.L.top
    elseif cl.targets.BackFloor then z1 = cl.targets.BackFloor.p.z
    elseif lf.dz then z1 = z0 + lf.dz end
    local gz = z0 + (z1 - z0) * u * u * (3 - 2 * u)
    w.travCamLift = max(0, (w.refPos.z + gOff) - gz)
  end
  return out, by
end

function travEnd(C, w, cl, blend, moving, f)
  -- (into walking: the run's stride picked up where the legs are)
  if moving and botMatchPhase and C.run then
    local okM, ph = pcall(botMatchPhase, C, cl.clip, f, false, C.run)
    if okM and ph then w.phase = ph end
  end
  w.exitBlend = blend or 0.25
  w.climb, w.climbWant, w.climbRoot, w.travCamLift = nil, nil, nil, nil
  if cl.ghost then climbGhost(w, false) end
  botFreeze(w, false)
  -- (going on at the clip's speed: its root's last move)
  local clip = cl.clip
  local fps = clip.fps
  local a, b = at(clip.rootP, max(0, f - 1)), at(clip.rootP, f)
  local v = toW(cl.F, (b - a) * fps)
  -- (still coming down - the floor under him lower: his fall goes on at the clip's speed, not
  -- from a standstill in mid-air)
  local o = cl.P + UP * 0.3
  local okR, t = pcall(castRayStatic, o, UP * -1, 1.0)
  local airborne = not (okR and type(t) == 'number' and t < 0.5)
  local vz = (airborne and v.z < 0) and v.z or 0
  local vh = vec3(v.x, v.y, 0)
  if (moving and vh:length() > 0.3) or vz < 0 then
    local sv = climbSafeVel and climbSafeVel(vec3(moving and vh.x or 0, moving and vh.y or 0, vz)) or vh
    if sv then pcall(function()
      local veh = scenetree.findObjectById(w.vid)
      walkerVelocity(w, veh, 0, sv.x, sv.y, sv.z or 0)
    end) end
  end
  w.travLast = w.clock or 0
  log('I', logTag, string.format('Traversal done (%s, out over %.2f s)', clip.name, blend or 0.25))
end

-- every frame (bot): where he's been (for the pose search's 0.4 s back), the feet's last place; the
-- jump key held: a traversal tried each frame (the sample's Triggered)
function travTick(w, C, dt)
  if not (w.refPos and w.L and w.B) then return end
  local now = w.clock or 0
  -- (the pose search's frames worked out once, early on - not as the first jump comes)
  if psDB == nil and now > 2 and C then pcall(travPoseDB) end
  -- sprinting and looking up (the dive on jump): nothing takes an obstacle by itself meanwhile - the
  -- sprint's own traversal, the auto wall run / climbs / vaults all hold off, so jump gets the dive
  if DIVE_ON_JUMP_ONLY and botDiveLookUp and not (w.jump or w.climb or w.rag or w.ko or w.inAir) and botDiveLookUp(w) then
    w.divePending = now
  end
  -- sprinting and looking up: the dive by itself (13_bot botDiveTry - over something, off an edge or on
  -- open ground); once per look up - looking back down below the angle re-arms it
  if not DIVE_ON_JUMP_ONLY and botDiveTry and botDiveLookUp and not (w.jump or w.climb or w.rag or w.ko or w.inAir) then
    if botDiveLookUp(w) then
      if w.diveArmed ~= false then
        local okD, dv = pcall(botDiveTry, w, false)
        if okD and dv then return end
      end
    else
      w.diveArmed = true
    end
  end
  if w.jumpHeld and C and travCanDo(w) and now - (w.travLast or -9) > 0.3 and not (w.jump and w.jump.dive) then
    pcall(travTry, w, C, 'hold')
  elseif TRAV_AUTO_SPRINT and C and (walkerTier and walkerTier[w.vid] or 0) >= 2 and not w.climb
     and now - (w.travLast or -9) > 0.3 then
    -- sprinting: the check on its own, every other frame - the way into an obstacle is just to run at it
    local inp = walkerInput[w.vid] or {}
    local spd = w.vWorld and hz(w.vWorld):length() or 0
    w.travAutoN = (w.travAutoN or 0) + 1
    -- (every other frame; every 3rd while the last look found nothing ahead)
    local every = w.travNothing and 3 or 2
    if w.travAutoN % every == 0 and spd > 2.5 and (abs(inp.y or 0) > 0.3 or abs(inp.x or 0) > 0.3) and travCanDo(w) then
      w.travNothing = nil
      pcall(travTry, w, C, 'auto')
    end
  end
  w.travHist = w.travHist or {}
  local h = w.travHist
  h[#h + 1] = { t = now, p = feetOf(w) }
  while #h > 2 and now - h[2].t > 0.5 do table.remove(h, 1) end
  local B = botData()
  if B and w.poseH then
    local F = bodyF(w)
    local feet = feetOf(w)
    local function bw(name)
      local p = w.poseH[B.idx[name]]
      if not p then return nil end
      return toL(F, (w.refPos + w.L * p.x + w.B * p.y + (w.U or UP) * p.z) - feet)
    end
    w.travPrevLF, w.travPrevRF = bw('LeftFoot'), bw('RightFoot')
  end
end
-- standing up (out of a crouch / a slide): the walker's crouch let go
function travStandUp(w)
  pcall(function()
    local v = scenetree.findObjectById(w.vid)
    v:queueLuaCommand('local p = controller and controller.getControllerSafe and controller.getControllerSafe("playerController"); if p and p.crouch then p.crouch(1) end')
  end)
end
