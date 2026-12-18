-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 14: climbing on foot (the walking character)
-- Loaded by lua/ge/extensions/driverArms.lua; all parts share one environment, so a name
-- defined at the top level of one part is visible in all the others.
local abs, min, max, sin, cos, rad, sqrt, pi, floor = math.abs, math.min, math.max, math.sin, math.cos, math.rad, math.sqrt, math.pi, math.floor
local atan2 = math.atan2 or math.atan
local pairs, ipairs, type, tostring, pcall = pairs, ipairs, type, tostring, pcall

-------------------------------------------------------------------------------
-- Jump facing a ledge (a wall top, a container, a parked car / truck): he climbs it.
--   ~1.0 - 1.9 m   pulls himself straight up (the end of Climbing)
--   ~1.9 - 3.1 m   running: runs up the wall (Sprint To Wall Climb); else jumps up and hangs
--                  (Jumping To Hanging). Hanging: forward / jump climbs up (Climbing), back /
--                  crouch drops down (Braced Hang Drop), left / right shimmies along (Braced
--                  Hang Shimmy) while there's ledge.
-- The walker (its ball) is held still meanwhile; the body follows the clip's own motion from
-- the ledge edge, and once on top the walker is moved up there. The camera goes with the body.
-------------------------------------------------------------------------------
CLIMB_MIN, CLIMB_MAX = 0.6, 3.1          -- ledge heights above his feet (m)
CLIMB_FREE_BACK = 0.15                   -- hanging free: the body this much off the wall (its legs clear of it)
CLIMB_HOLD_ROT = false                    -- ... and kept turned as it was when he took hold (not turned with the camera)
CLIMB_HOLD_FORCE = true                  -- hanging: the walker put where it should be every frame (no sag, no catch-up)
CLIMB_FOLLOW_VEH = true                  -- climbs, vaults, letting go, the run-up, swimming: the walker led by its own script (false: put there every frame)
CLIMB_HOLD_TARGET = true                -- hanging: the walker eased to where it should be by its own script (false: moved back in jumps)
CLIMB_MOVE_MAX_V = 3.5                   -- climbing (not vaults / traversals / the jump down / swimming): the walker moved no faster than this (m/s)
CLIMB_FRAME_LOG = false                  -- the log: a line every frame at a climb's start and end (how far the walker's moved)
CLIMB_SHIMMY_RATE = 1.0                  -- the shimmy played this fast (1: as made - he moves along the ledge as its hands and feet step)
CLIMB_BRACED_BACK = 0.08                 -- braced hang: the body this much off the wall (toes against it, not in)
CLIMB_TOP_PROBE = 2.5                    -- climbing up on to a top: how far in it's looked at (m)
CLIMB_FROM_BRACED = 36                   -- Climbing's frame closest to the braced hang (feet on the wall, as high under the hips)
CLIMB_REACH_END = 13                     -- the reach up: Stand To Freehang up to here (before it jumps)
CLIMB_REACH = 1.2                        -- how far ahead a wall may be (m)
CLIMB_CATCH_F = 24                       -- Jumping To Hanging: from here the hands take the edge (a catch falling on to a lower ledge)

local UP = vec3(0, 0, 1)

local function hz(v) return vec3(v.x, v.y, 0) end
local function unit(v) local l = v:length(); return l > 1e-6 and v * (1 / l) or nil end

-- a ray against the static world: the distance to a hit, or nil
local function ray(o, d, len)
  local okR, t = pcall(castRayStatic, o, d, len)
  if okR and type(t) == 'number' and t < len - 1e-3 then return t end
  return nil
end

-- the walker's ball, measured from its own nodes (tagged 'ball'): how far its bottom is below
-- the ref node (negative) and how wide it is (radius) - or nil
local ballCids = {}
function walkerBall(w)
  local okB, off, r = pcall(function()
    local veh = scenetree.findObjectById(w.vid)
    local cids = ballCids[w.vid]
    if not cids then
      cids = {}
      local vd = core_vehicle_manager.getVehicleData(w.vid)
      for _, n in pairs(vd.vdata.nodes) do if n.tag == 'ball' and n.cid then cids[#cids + 1] = n.cid end end
      ballCids[w.vid] = cids
    end
    if #cids == 0 then return nil end
    local vp = vec3(veh:getPositionXYZ())
    local rz = w.refPos.z
    local minz, c, pts = 1e9, vec3(0, 0, 0), {}
    for _, cid in ipairs(cids) do
      local p = vp + vec3(veh:getNodePositionXYZ(cid))
      minz = min(minz, p.z); c = c + p; pts[#pts + 1] = p
    end
    c = c * (1 / #pts)
    local rr = 0
    for _, p in ipairs(pts) do rr = max(rr, hz(p - c):length()) end
    return minz - rz, rr
  end)
  if okB and off then return off, r end
  return nil
end

-- the top of the walker's body (its jbeam: the upper ring of its frame nodes, b2 b4 .. b16), measured
-- from its nodes: how far above the ref node - or nil
local topCids = {}
-- (respawned - a part changed, the same id: its nodes looked up afresh)
function walkerNodeCacheReset(vid) ballCids[vid], topCids[vid] = nil, nil end
function walkerTop(w)
  local okT, off = pcall(function()
    local veh = scenetree.findObjectById(w.vid)
    local cids = topCids[w.vid]
    if not cids then
      cids = {}
      local vd = core_vehicle_manager.getVehicleData(w.vid)
      for _, n in pairs(vd.vdata.nodes) do
        if n.cid and type(n.name) == 'string' and n.name:match('^b%d+$') then cids[#cids + 1] = n.cid end
      end
      topCids[w.vid] = cids
    end
    if #cids < 4 then return nil end
    local zs = {}
    for _, cid in ipairs(cids) do local _, _, z = veh:getNodePositionXYZ(cid); zs[#zs + 1] = z end
    table.sort(zs, function(a, b) return a > b end)
    local n, sum = math.floor(#zs / 2), 0
    for i = 1, n do sum = sum + zs[i] end
    local _, _, vz = veh:getPositionXYZ()
    return vz + sum / n - w.refPos.z
  end)
  if okT then return off end
  return nil
end

-- the walker's feet (world) and facing (horizontal, where the camera / walker faces)
local function feetAndFacing(w)
  if not (w.refPos and w.B) then return nil end
  local up = w.U or UP
  local feet = w.refPos + up * (w.groundZ or WALK_GROUND)
  local F = unit(hz(w.B * -1))
  return feet, F
end

-- a ledge of the static world straight ahead
-- SLOPES ARE WALKED UP, NEVER VAULTED (TRAV_SLOPE_CHECK). The map's ground from his feet out ahead (dist m),
-- every CLIMB_SLOPE_STEP: rising more than CLIMB_SLOPE_RISE with no step in it bigger than CLIMB_SLOPE_JUMP
-- - a hill / bank, however it steepens near the top - gives why (a string), else nil. (Only the map's
-- ground: a vehicle / prop ahead leaves it flat - not a slope)
CLIMB_SLOPE_STEP = 0.25
CLIMB_SLOPE_RISE = 0.3
CLIMB_SLOPE_JUMP = 0.2
CLIMB_SLOPE_AUTO = 15                    -- running up ground steeper than this (deg): no automatic vault / climb / dive
local function groundZ(p, z0)
  local o = vec3(p.x, p.y, z0 + 3)
  local t = ray(o, UP * -1, 6)
  return t and (o.z - t) or nil
end
function climbSmoothRise(feet, F, dist)
  if not (TRAV_SLOPE_CHECK and feet and F) then return nil end
  dist = min(dist or 1.5, 3.5)
  local zPrev = groundZ(feet, feet.z)
  if not zPrev then return nil end
  local z0, bigStep = zPrev, 0
  local s = CLIMB_SLOPE_STEP
  while s <= dist + 1e-3 do
    local z = groundZ(feet + F * s, feet.z)
    if not z then return nil end
    bigStep = max(bigStep, z - zPrev)
    zPrev = z
    s = s + CLIMB_SLOPE_STEP
  end
  if zPrev - z0 > CLIMB_SLOPE_RISE and bigStep < CLIMB_SLOPE_JUMP then
    return string.format('a slope, not something to vault / climb (the ground rising %.2f m over %.1f m, no step)', zPrev - z0, dist)
  end
  return nil
end
-- how steep the map's ground under him is the way he runs (deg, up +)
function climbGroundSlope(feet, F)
  if not (feet and F) then return 0 end
  local a, b = groundZ(feet + F * 0.4, feet.z), groundZ(feet - F * 0.4, feet.z)
  if not (a and b) then return 0 end
  return math.deg(math.atan((a - b) / 0.8))
end
local function slopeLog(w, why)
  if w and (w.clock or 0) - (w.slopeLogT or -9) > 2 then w.slopeLogT = w.clock or 0; log('I', logTag, 'No vault / climb: ' .. why) end
end
function climbOnSlope(w, feet, F)
  if not TRAV_SLOPE_CHECK then return false end
  local a = climbGroundSlope(feet, F)
  if a > CLIMB_SLOPE_AUTO then slopeLog(w, string.format('running up a %.0f deg slope', a)); return true end
  return false
end
local function probeStatic(feet, F, reach, hmin, hmax)
  hmin, hmax = hmin or CLIMB_MIN, hmax or CLIMB_MAX
  local d, dh
  for _, h in ipairs({ 0.15, 0.35, 0.7, 0.95 }) do                 -- (the face below the lowest ledge we'd take)
    local t = h <= hmin - 0.05 and ray(feet + UP * h, F, reach)
    if t and (not d or t < d) then d, dh = t, h end
  end
  if not d then return nil end
  -- the top, a little in from the face (two spots: a real flat top, not a slope / pole)
  local tops = {}
  for i, depth in ipairs({ 0.25, 0.5 }) do
    local o = feet + F * (d + depth) + UP * (hmax + 0.6)
    local t = ray(o, UP * -1, hmax + 0.6)
    if not t or t < 0.05 then return nil end
    tops[i] = o.z - t
  end
  if abs(tops[1] - tops[2]) > ((TRAV_SLOPE_CHECK and 0.15) or 0.2) then return nil end
  local top = tops[1]
  local h = top - feet.z
  if h < hmin or h > hmax then return nil end
  if climbSmoothRise(feet, F, d + 0.5) then return nil end
  -- room up there (standing) and nothing in front of the edge above it
  if ray(feet + F * (d + 0.45) + UP * (h + 0.05), UP, 1.6) then return nil end
  if ray(feet + UP * (h + 0.25), F, d + 0.5) then return nil end
  -- the edge itself: the face just under the top
  local deR = ray(feet + UP * (h - 0.12), F, d + 0.6)
  -- (not a slope - a bank, a hill: the face under the edge as steep as a wall, straight above where
  -- it starts; the ground just rising is walked up)
  if TRAV_SLOPE_CHECK then
    local rise = (h - 0.12) - dh
    if rise > 0.1 and (not deR or deR - d > rise / math.tan(math.rad(TRAV_FACE_MIN_ANG or 60)) + 0.08) then return nil end
  end
  local de = deR or d
  local E = feet + F * de; E.z = top
  return { E = E, F = F, top = top, h = h, d = de, floor = feet.z }
end

-- the real top of a vehicle / prop around a spot (its highest node within r, horizontally) - its
-- box is only its outline: a car's box top is its roof, also over the bonnet
local vehNodes = {}
function vehTopNear(vid, p, r)
  local okT, top = pcall(function()
    local v = scenetree.findObjectById(vid)
    local c = vehNodes[vid]
    if not c then
      c = {}
      local vd = core_vehicle_manager.getVehicleData(vid)
      for _, n in pairs(vd.vdata.nodes) do if n.cid and n.collision ~= false then c[#c + 1] = n.cid end end
      vehNodes[vid] = c
    end
    local vx, vy, vz = v:getPositionXYZ()
    local px, py, r2 = p.x - vx, p.y - vy, r * r
    local best
    for i = 1, #c do
      local x, y, z = v:getNodePositionXYZ(c[i])
      local dx, dy = x - px, y - py
      if dx * dx + dy * dy < r2 and (not best or z > best) then best = z end
    end
    return best and (best + vz) or nil
  end)
  return okT and top or nil
end

-- a ledge on a vehicle / vehicle prop straight ahead: its box (standing still, upright)
local function probeVehicles(feet, F, selfId, reach, hmin, hmax)
  hmin, hmax = hmin or CLIMB_MIN, hmax or CLIMB_MAX
  local okV, vehs = pcall(function() return getAllVehicles and getAllVehicles() or {} end)
  if not okV then return nil end
  local best
  for _, v in ipairs(vehs or {}) do
    local okI, id = pcall(function() return v:getId() end)
    if okI and id ~= selfId and climbVehOk(v) then
      local okB, c, ax, ex = pcall(function()
        local bb = vehOOBB(v)
        local e = vec3(bb:getHalfExtents())
        return vec3(bb:getCenter()), { vec3(bb:getAxis(0)), vec3(bb:getAxis(1)), (vec3(bb:getAxis(2))) }, { e.x, e.y, e.z }
      end)
      local okS, sp = pcall(function() return vec3(v:getVelocity()):length() end)
      if okB and c and hz(c - feet):length() < 12 and (not okS or sp < 0.5) then
        local iu, best_ = 1, 0
        for i = 1, 3 do if abs(ax[i].z) > best_ then iu, best_ = i, abs(ax[i].z) end end
        if best_ > 0.9 then
          local top = c.z + ex[iu] * abs(ax[iu].z)
          local h = top - feet.z
          if h >= hmin and h <= hmax then
            -- the ray along the ground into the box's footprint (two horizontal axes)
            local t0, t1 = -1e9, 1e9
            local ok = true
            for i = 1, 3 do
              if i ~= iu then
                local a = unit(hz(ax[i]))
                if a then
                  local p, q = (hz(feet) - hz(c)):dot(a), F:dot(a)
                  if abs(q) < 1e-6 then
                    if abs(p) > ex[i] then ok = false end
                  else
                    local ta, tb = (-ex[i] - p) / q, (ex[i] - p) / q
                    if ta > tb then ta, tb = tb, ta end
                    t0, t1 = max(t0, ta), min(t1, tb)
                  end
                end
              end
            end
            if ok and t0 >= 0 and t0 <= reach + 0.6 and t1 - t0 > 0.3 and vehMeshRay then
              -- (its real face - its triangles - not the box's: a bumper sticks out, a cab sits back)
              local tm
              for _, hh in ipairs({ max(0.3, h * 0.5), (max(0.35, h - 0.25)) }) do
                local t = vehMeshRay(id, feet + UP * hh, F, reach + 0.8)
                if t == false then tm = nil; break end
                if t and (not tm or t < tm) then tm = t end
              end
              if tm then t0 = max(t0, tm) end
            end
            if ok and t0 >= 0 and t0 <= reach and t1 - t0 > 0.3 and (not best or t0 < best.d) then
              -- (the real top just in from the edge: its nodes there, not the box's top)
              local nt = vehTopNear(id, feet + F * (t0 + min(0.5, (t1 - t0) * 0.5)), 0.35)
              if nt and nt < top + 0.05 and top - nt > 0.08 then top = nt; h = top - feet.z end
              if h >= hmin and h <= hmax then
                local E = feet + F * t0; E.z = top
                best = { E = E, F = F, top = top, h = h, d = t0, floor = feet.z, vid = id }
              end
            end
          end
        end
      end
    end
  end
  return best
end

CLIMB_AIM_HMAX = 2.6                     -- in the air, aiming at a ledge (jump pressed): caught up to this high above his feet (m)
CLIMB_RUNUP_MAX = 4.3                    -- running at a wall: up to this high with the second jump (m)
function climbProbe(w, air, hmaxRun)
  local feet, F = feetAndFacing(w)
  if not feet or not F then return nil end
  local reach, hmin, hmax = CLIMB_REACH + min(1.0, 0.4 * (w.v and w.v:length() or 0)), CLIMB_MIN, hmaxRun or CLIMB_MAX
  if air then
    -- in the air: from the bottom of the walker's ball, close by, within the hands' reach
    feet = w.refPos + (w.U or UP) * (w.footOff or WALK_GROUND)
    reach, hmin, hmax = 0.9, 0.7, 2.3
    if w.aimGrab and w.camFwd then
      -- (jump pressed in the air: the ledge the camera looks at, a bit further, and lower too -
      -- coming down on to its edge he still takes it)
      F = unit(hz(w.camFwd)) or F
      reach, hmin, hmax = 1.5, 0.3, CLIMB_AIM_HMAX
    end
  end
  local a = probeStatic(feet, F, reach, hmin, hmax)
  local b = probeVehicles(feet, F, w.vid, reach, hmin, hmax)
  local L = a or b
  if a and b then L = (a.d <= b.d) and a or b end
  if L and climbAlignLedge then climbAlignLedge(L, w.vid) end
  return L
end

-- the ledge still there a little along (shimmying): the top within 0.15 m of where it was
local function ledgeAt(L, E)
  if L.vid then
    local okO, inside = pcall(function()
      local v = scenetree.findObjectById(L.vid)
      local bb = vehOOBB(v)
      return bb:isContained(E + L.F * 0.15 + UP * -0.05)
    end)
    return okO and inside
  end
  local o = E + L.F * 0.2 + UP * 0.6
  local t = ray(o, UP * -1, 1.2)
  return t and abs((o.z - t) - L.top) < 0.15
end

-------------------------------------------------------------------------------
-- clip motion -> the world
-------------------------------------------------------------------------------
local function rootAt(clip, f)
  local r = clip.root
  local n = #r
  local i0 = floor(f); local t = f - i0
  local a = r[min(n, max(1, i0 + 1))]; local b = r[min(n, max(1, i0 + 2))]
  if clip.loop and i0 + 2 > n then b = r[1] end
  return vec3(a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t)
end
-- THE SHIMMY'S OWN TRAVEL: its root goes along the ledge as the hands and feet step (in bursts, not evenly).
-- How far along at frame f (its x, carried on over the loop), the whole loop's travel, and the frames
-- where it rests between steps (his hands and feet both still): where he stops
local function shimInfo(S)
  if S._shim then return S._shim end
  local r = S.root
  local n = #r
  local avg = n > 1 and (r[n][1] - r[1][1]) / (n - 1) or 0
  local T = (r[n][1] - r[1][1]) + avg
  local moves = abs(T) > 0.05
  -- (a loop baked in place: its travel even, at its speed, its root the rest of the way)
  local even = moves and 0 or (S.speed or 0.45) / (S.fps or 30)
  local rests = { 0 }
  -- (the stillest frame through the middle of it: the second rest, between the two steps)
  local best, bi = nil, nil
  for i = math.max(2, floor(n * 0.3)), math.min(n - 1, floor(n * 0.8)) do
    local v = abs((r[i + 1][1] - r[i - 1][1]) * 0.5 + even)
    if not best or v < best then best, bi = v, i - 1 end
  end
  if bi then rests[2] = bi end
  rests[#rests + 1] = n
  S._shim = { T = T, n = n, rests = rests, moves = moves }
  return S._shim
end
local function shimAlong(S, f)
  local r, si = S.root, shimInfo(S)
  local n = si.n
  local i0 = floor(f); local t = f - i0
  local a = r[min(n, max(1, i0 + 1))][1]
  local b
  if i0 + 2 > n then b = r[1][1] + si.T else b = r[min(n, i0 + 2)][1] end
  return a + (b - a) * t
end
-- (its root with the travel taken out: the ledge point moves instead)
local function shimRoot(S, f)
  local v = rootAt(S, f)
  if shimInfo(S).moves then v.x = 0 end
  return v
end
-- on along it from sf by df frames: the new frame and how far it went (clip x)
local function shimStep(S, sf, df)
  local si = shimInfo(S)
  local f1 = sf + df
  local d = shimAlong(S, f1 % si.n) - shimAlong(S, sf)
  if f1 >= si.n then d = d + si.T end
  if not si.moves then d = (S.speed or 0.45) * df / (S.fps or 30) end
  return f1 % si.n, d
end

-- a clip vector (x left, y back, z up) facing F -> world
local function toWorld(L, r, mir)
  local Lw = UP:cross(L.F)
  return Lw * (mir and -r.x or r.x) - L.F * r.y + UP * r.z
end
local function smooth01(x) x = min(1, max(0, x)); return x * x * (3 - 2 * x) end

-------------------------------------------------------------------------------
-- start / update
-------------------------------------------------------------------------------
-- the hips where he's shown now (world)
local function hipsNow(w)
  local hl = w.hipsLocal
  if not (hl and w.refPos and w.L and w.B) then return nil end
  local up = w.U or UP
  return w.refPos + w.L * hl.x + w.B * hl.y + up * hl.z
end

-- the clip frame (between f0 and f1) from which its hips are no further back from the edge than
-- his (starting nearer the wall: the run-up / jump already done - no legs through the wall)
function fromDistance(clip, back, f0, f1)
  for i = f0, f1 do if clip.root[i + 1][2] <= back then return i end end
  return f1
end

-- climbing a vehicle / vehicle prop: the walker passes through it with the body (the game's own
-- 'ghost' - no collision with other vehicles, as it uses after teleporting a vehicle), back to
-- solid once he's standing on top
function climbGhost(w, on)
  w.ghost = on and true or nil
  pcall(function()
    local v = scenetree.findObjectById(w.vid)
    v:queueLuaCommand('if obj.setGhostEnabled then obj:setGhostEnabled(' .. (on and 'true' or 'false') .. ') end')
  end)
end

-- the jump key went to a climb: the walker's own jump it was holding back (it would do it after
-- a second without an answer) is dropped
-- the walker's suspension held at its standing length all through a climb (not let go for a
-- jump just before - the ball then springs about mid-climb)
function climbHoldBall(w)
  pcall(function()
    local v = scenetree.findObjectById(w.vid)
    v:queueLuaCommand('local s = extensions.driverArmsSender; if s and s.firmHold then s.firmHold() end')
  end)
end
function climbCancelGameJump(w)
  pcall(function()
    local v = scenetree.findObjectById(w.vid)
    v:queueLuaCommand('local s = extensions.driverArmsSender; if s and s.cancelJump then s.cancelJump() end')
  end)
end

-- the walker's ball bottom below its ref node to climb by: as measured now, unless that's well off
-- what he stands on normally (the ball squashed / bouncing just then)
function climbBallOff(w, bOff)
  local f = w.ballStand or -0.66             -- (the ball measured the same way, standing still on the ground)
  if bOff and abs(bOff - f) > 0.15 then return f end
  return bOff or w.ballStand or w.footOff or WALK_GROUND
end
-- the ground straight below him (the static world; else where he last stood)
function climbFloorBelow(w)
  local o = w.refPos + UP * 0.2
  local t = ray(o, UP * -1, 30)
  if t then return o.z - t end
  return w.lastFootZ
end

-- jump key facing a ledge (or, in the air, a ledge within reach): climb (true), else false
-- something worth hanging from in the air: a real drop under its edge (CLIMB_HANG_MIN_DROP - not a
-- low wall, an armco, a bollard he'd stand next to) and wide enough to hold (CLIMB_HANG_MIN_W -
-- not a post)
CLIMB_HANG_MIN_DROP = 1.6
CLIMB_HANG_MIN_W = 0.5
function climbHangable(L, selfId)
  if not (L and L.E and L.F and L.top) then return false end
  local below = climbFloorAt(L.E - L.F * 0.35 + UP * 0.2, selfId)
  if below and L.top - below < CLIMB_HANG_MIN_DROP then return false end
  local Lw = UP:cross(L.F)
  for _, s in ipairs(HANG_SIDES) do
    local p = L.E + Lw * (s * CLIMB_HANG_MIN_W * 0.5) + L.F * 0.15
    -- (its top either side: a vehicle / prop's own nodes there, else a ray that sees props too - the
    -- map-only ray never found a container's top, and every grab of one in the air was refused)
    local z
    if L.vid and vehTopNear then z = vehTopNear(L.vid, p, 0.25) end
    if not z then
      local o = vec3(p.x, p.y, L.top + 0.3)
      local t = climbRayHit and climbRayHit(o, UP * -1, 0.6, selfId) or ray(o, UP * -1, 0.6)
      z = t and (o.z - t) or nil
    end
    if not z or abs(z - L.top) > 0.15 then return false end
  end
  return true
end
HANG_SIDES = { -1, 1 }
function climbTry(w, C, air, auto)
  if not (C and C.climb and C.climb.root) or w.climb or w.ko then return false end
  if not air and (w.jump or (w.air or 0) > 0 or w.inAir) then return false end
  if air and (w.noCatchT or 0) > 0 then return false end
  if cfg and cfg.walkClimb == false then return false end
  local pace0 = max(w.v and w.v:length() or 0, w.spdPeak or 0)
  local L = climbProbe(w, air, (not air and (auto or pace0 >= 2.4)) and CLIMB_RUNUP_MAX or nil)
  if not L then
    -- (jump running at a wall with no ledge in reach: the run up it anyway)
    if not air and pace0 >= 2.4 and climbWallUpTry then return climbWallUpTry(w, C, hipsNow(w), pace0, true) end
    return false
  end
  -- (in the air: not the top he jumped off - jumping off a container isn't a grab of it)
  -- (jumped off the wall: not that ledge again)
  if air and w.leftLedge and L.F:dot(w.leftLedge.F) > 0.3 and hz(L.E - w.leftLedge.E):length() < 1.5 then return false end
  -- (container to container: the same height is fine - only that one, near where he left it)
  if air and w.takeoffZ and abs(L.top - w.takeoffZ) < 0.45 and (not w.takeoffP or hz(L.E - w.takeoffP):length() < 1.2) then return false end
  -- (in the air: only jumping at it - moving toward it. A jump on the spot beside a car / wall is
  -- just a jump; the jump key facing it from close by already chose its climb)
  if air then
    local hv = w.vWorld and hz(w.vWorld) or vec3(0, 0, 0)
    local toward = hv:dot(L.F)
    if not w.aimGrab and (toward < 0.25 or toward < hv:length() * 0.5) then return false end
    if not climbHangable(L, w.vid) then return false end
  end
  local start = hipsNow(w)
  if not start then return false end
  local cl = { L = L, t = 0, start = start }
  local back = (start - L.E):dot(L.F * -1)                         -- his hips this far back from the edge
  local pace = max(w.v and w.v:length() or 0, w.spdPeak or 0)
  -- (caught in the air: to the hang - unless the top's already about at his hips: on to it)
  -- (caught in the air: always into the braced hang - never pulled straight on up)
  local lowH = air and -1 or 2.2
  if not air and (auto or pace >= 2.4) and L.h > 2.9 and climbWallUpTry then
    -- (higher than the run up it reaches: a real kick up the wall - the edge caught when it's in
    -- reach, a second jump for more)
    return climbWallUpTry(w, C, start, pace, true)
  elseif auto and C.climbR and C.climbR.root and L.h <= 2.9 then
    -- (running / jogging straight at it: Sprint To Wall Climb - up the wall on the run)
    local R = C.climbR
    local fs = fromDistance(R, back, max(0, (R.takeoff or 12) - 6), (R.grip or 18) - 6)
    cl.phase, cl.clip, cl.f, cl.fs, cl.wEnd, cl.rate = 'up', R, fs, fs, R.grip or (fs + 8), 1.0
  elseif not air and L.h < 1.3 and C.hclimb and C.hclimb.root then
    -- about hip high: hands on it, a knee up and on to it (from wherever he's come in) - running at
    -- it: the running mantle (Unreal's), on up on to it in stride
    local Hc = C.hclimb
    if pace >= 2.0 and C.hclimbR and C.hclimbR.root then Hc = C.hclimbR end
    local fs = fromDistance(Hc, back, 0, max(0, (Hc.grip or 20) - 6))
    cl.phase, cl.clip, cl.f, cl.fs, cl.wEnd, cl.rate = 'up', Hc, fs, fs, Hc.grip or (fs + 10), 1.15
  elseif not air and L.h >= 1.55 and L.h < lowH and C.sfh and C.sfh.root then
    -- about head high: first a reach up for it (the start of Stand To Freehang - knees bend,
    -- arms up), then the pull up from there
    cl.phase, cl.reachClip, cl.f, cl.rate = 'reach', C.sfh, 0, 1.15
    cl.clip = C.sfh
  elseif L.h < lowH then
    -- pull straight up: the part of Climbing from where the hips are at his standing height
    local want = (C.standH or 0.95) - L.h
    local fs = C.climb.n - 1
    for i = 1, C.climb.n do if C.climb.root[i][3] >= want then fs = i - 1; break end end
    cl.phase, cl.clip, cl.f, cl.fs, cl.wEnd, cl.rate = 'up', C.climb, fs, fs, fs + 10, 1.5
  elseif not air and pace >= 2.4 and C.climbR and C.climbR.root and L.h <= 2.9 then
    local R = C.climbR
    local fs = fromDistance(R, back, max(0, (R.takeoff or 12) - 6), (R.grip or 18) - 6)
    cl.phase, cl.clip, cl.f, cl.fs, cl.wEnd, cl.rate = 'up', R, fs, fs, R.grip or (fs + 8), 1.0
  elseif not air and pace < 0.6 and C.sfh and C.sfh.root then
    -- standing still beside it: Stand To Freehang (the jump up from the spot, hanging free)
    cl.phase, cl.clip, cl.f, cl.fs, cl.wEnd, cl.rate = 'grab', C.sfh, 0, 0, 20, 1.0
  elseif C.jhang and C.jhang.root then
    -- (in the air already: the jump part done - from where the hands reach for the edge)
    local fs = air and fromDistance(C.jhang, back, 10, 16) or fromDistance(C.jhang, back, 0, 9)
    cl.phase, cl.clip, cl.f, cl.fs, cl.wEnd, cl.rate = 'grab', C.jhang, fs, fs, air and (fs + 5) or 14, 1.2
    -- (the keys held while jumping don't count: forward / jump again to climb up from the hang)
    if air then cl.fromDrop = true end
  else return false end
  local bOff, bR = walkerBall(w)
  cl.gOff = climbBallOff(w, bOff)
  cl.back = max(CLIMB_BACK, (bR or 0.3) + 0.35)
  cl.ballR = bR
  if air then
    -- (caught in the air: the floor is the ground below him, not his feet up there - dropping
    -- down from the hang goes all the way down)
    local fl = climbFloorBelow(w)
    if fl and fl < L.floor then L.floor, L.h = fl, L.top - fl end
    -- (how hard: his speed down as his hands meet it)
    local vdown = max(0, -((w.vWorld and w.vWorld.z) or 0))
    if w.ledgeDrop then vdown = max(vdown, (w.ledgeDrop.impact or 0) * 0.9) end
    w.ledgeDrop = nil
    if vdown >= 4.0 then log('I', logTag, string.format('Caught it coming down at %.1f m/s', vdown)) end
  end
  w.climb = cl
  climbCancelGameJump(w)
  climbHoldBall(w)
  if L.vid then cl.ghost = true; climbGhost(w, true) end
  log('I', logTag, string.format('climb start: %s ledge %.2f m high, top z %.2f, %.2f m ahead | feet z %.2f | ball bottom %.2f m below the ref node (%s), ball radius %s | walker z %.2f',
    L.vid and ('vehicle ' .. tostring(L.vid)) or 'static', L.h, L.top, L.d, (w.refPos + (w.U or UP) * (w.groundZ or WALK_GROUND)).z, -cl.gOff,
    bOff and 'from its nodes' or (w.footOff and 'from the ground ray' or 'assumed'), bR and string.format('%.2f', bR) or '?', w.refPos.z))
  w.jump, w.tc, w.landC, w.stopC, w.react = nil, nil, nil, nil, nil
  w.unfreezeAt = nil
  botFreeze(w, true)
  log('I', logTag, string.format('Climbing a %.1f m ledge (%s%s)', L.h, cl.clip.name, air and ', caught in the air' or ''))
  return true
end

-- (a vehicle's position within r of p - cheap, before its box is worked out)
function vehNear(v, p, r)
  local okP, x, y, z = pcall(function() return v:getPositionXYZ() end)
  if not okP or not x then return true end
  local dx, dy = x - p.x, y - p.y
  return dx * dx + dy * dy < r * r
end
-- what he'd land on below a spot (p: from just above it down): the static ground, or the top of a
-- vehicle / prop there (a container beside the one he's on, a car) if that's higher - or nil
function climbFloorAt(p, selfId)
  local o = p + UP * 0.5
  local t = ray(o, UP * -1, 1000)                                   -- (however far down: a tall building too)
  local best = t and (o.z - t) or nil
  local okV, vehs = pcall(function() return getAllVehicles and getAllVehicles() or {} end)
  for _, v in ipairs(okV and vehs or {}) do
    local okB, id, inside, boxTop = false
    if vehNear(v, p, 12) then okB, id, inside, boxTop = pcall(function()
      local bb = vehOOBB(v)
      local c = vec3(bb:getCenter())
      local e = vec3(bb:getHalfExtents())
      local zTop = c.z + max(abs(bb:getAxis(0).z) * e.x, abs(bb:getAxis(1).z) * e.y, abs(bb:getAxis(2).z) * e.z)
      return v:getId(), bb:isContained(vec3(p.x, p.y, c.z)), zTop
    end) end
    if okB and id ~= selfId and inside and boxTop < o.z and (not best or boxTop > best) then
      local nt = vehTopNear(id, p, 0.4)
      local top = (nt and nt <= boxTop + 0.05) and nt or boxTop
      if top < o.z and (not best or top > best) then best = top end
    end
  end
  return best
end

-- standing at an edge (along F, within ~0.8 m) with a drop below: where, how far down, the
-- ground below - or nil. On a vehicle / prop top: where its box's top ends along F.
local function edgeAt(w, F)
  local base = w.footOff or WALK_GROUND
  local feet = w.refPos + (w.U or UP) * (w.onThing and base or (w.groundZ or base))
  -- (what's below - the ground, or a vehicle / prop top there: a prop beside makes the drop less)
  local function groundAt(x) return climbFloorAt(feet + F * x, w.vid) end
  if w.onThing then
    local okV, vehs = pcall(function() return getAllVehicles and getAllVehicles() or {} end)
    for _, v in ipairs(okV and vehs or {}) do
      local okB, c, ax, ex, id = false
      if vehNear(v, feet, 12) then okB, c, ax, ex, id = pcall(function()
        local bb = vehOOBB(v); local e = vec3(bb:getHalfExtents())
        return vec3(bb:getCenter()), { vec3(bb:getAxis(0)), vec3(bb:getAxis(1)), (vec3(bb:getAxis(2))) }, { e.x, e.y, e.z }, v:getId()
      end) end
      if okB and c and id ~= w.vid then
        local iu, bu = 1, 0
        for i = 1, 3 do if abs(ax[i].z) > bu then iu, bu = i, abs(ax[i].z) end end
        local top = c.z + ex[iu] * abs(ax[iu].z)
        -- (standing on it: its top no lower than his feet - a car's bonnet is well below its roof)
        if bu > 0.9 and top - feet.z > -0.4 and top - feet.z < 2.5 then
          local t1, inside = 1e9, true
          for i = 1, 3 do
            if i ~= iu then
              local a = unit(hz(ax[i]))
              if a then
                local p, q = (hz(feet) - hz(c)):dot(a), F:dot(a)
                if abs(p) > ex[i] then inside = false end
                if abs(q) > 1e-6 then t1 = min(t1, ((q > 0 and ex[i] or -ex[i]) - p) / q) end
              end
            end
          end
          if inside and t1 < 1e8 and top - feet.z >= 0.4 then
            -- (its box is well above his feet: the real top where he stands, from its nodes)
            local nt = vehTopNear(id, feet, 0.4)
            if nt and abs(nt - feet.z) < 0.4 then top = nt else inside = false end
          end
          if inside and t1 < 1e8 then
            local nt = vehTopNear(id, feet + F * max(0, t1 - 0.25), 0.35)
            if nt and abs(nt - feet.z) < 0.4 then top = nt end            -- (its real top at the edge, not the box's)
            if abs(top - feet.z) >= 0.4 then inside = false end
          end
          if inside and t1 < 1e8 then
            -- (nothing found below at all: a sheer drop, however high)
            local fl = groundAt(t1 + 0.6) or (top - 500)
            return { d = t1, top = top, floor = fl, vid = id }
          end
        end
      end
    end
    return nil
  end
  -- (two rays first - the ground there at 0.5 and 0.85 m ahead, level with him: no edge, done. The
  -- full walk out along it only when one of them finds a drop)
  local ga, gb = groundAt(0.5), groundAt(0.85)
  if ga and gb and abs(ga - feet.z) <= 0.3 and abs(gb - feet.z) <= 0.3 then return nil end
  local g0 = groundAt(0.1)
  if not g0 or abs(g0 - feet.z) > 0.3 then return nil end
  for x = 0.25, 0.85, 0.15 do
    local g = groundAt(x)
    if not g or feet.z - g > 1.0 then
      -- (the floor out past the edge - or, nothing below at all, a sheer drop however high)
      local fl = groundAt(x + 0.6) or g or (feet.z - 500)
      return { d = x - 0.07, top = feet.z, floor = fl }
    elseif abs(g - feet.z) > 0.3 then return nil end
  end
  return nil
end

-- walking off an edge looking down at it, a drop of ~1.8 m or more below: Drop To Freehang - he turns round,
-- lowers himself over and hangs from it (then as hanging: up, down, along)
DFH_CATCH = 30                           -- Drop To Freehang: its frame where the hands are on the edge (hips at it)
function climbDropTry(w, C, F, e, fromSlide)
  local D = C and C.dfh
  if not (D and D.root) or w.climb or w.ko or w.jump or w.inAir or (w.air or 0) > 0 then return false end
  if cfg and cfg.walkClimb == false then return false end
  e = e or edgeAt(w, F)
  if not e or e.d > 1.0 or e.top - e.floor < 1.8 then return false end
  local start = hipsNow(w)
  if not start then return false end
  local feet = w.refPos + (w.U or UP) * (w.onThing and (w.footOff or WALK_GROUND) or (w.groundZ or WALK_GROUND))
  local E = feet + F * e.d; E.z = e.top
  local L = { E = E, F = F * -1, top = e.top, h = e.top - e.floor, floor = e.floor, d = e.d, vid = e.vid }
  if climbAlignLedge then climbAlignLedge(L, w.vid) end
  local cl = { L = L, t = 0, start = start, phase = 'grab', clip = D, f = 0, fs = 0, wEnd = 14, rate = 1.0, fromDrop = true }
  if fromSlide then
    -- (sliding off it: no lowering himself over - the arm out catches the edge as he goes over,
    -- straight into the hang from there)
    local fs = min(D.n - 1, DFH_CATCH)
    cl.f, cl.fs, cl.wEnd, cl.rate = fs, fs, fs + 8, 1.15
  end
  local bOff, bR = walkerBall(w)
  cl.gOff = climbBallOff(w, bOff)
  cl.ballR = bR
  cl.back = max(CLIMB_BACK, (bR or 0.3) + 0.35)
  w.climb = cl
  climbHoldBall(w)
  w.jump, w.tc, w.landC, w.stopC = nil, nil, nil, nil
  w.unfreezeAt = nil
  botFreeze(w, true)
  if L.vid then cl.ghost = true; climbGhost(w, true) end
  log('I', logTag, string.format('%s to hang from a %.1f m edge%s', fromSlide and 'Sliding off' or 'Dropping', L.h, L.vid and ' (vehicle)' or ''))
  return true
end

-- walking backwards to an edge: down over it into the braced hang (Climbing, backwards)
function climbDownTry(w, C, Fb, e)
  local Cc = C.climb
  local start = hipsNow(w)
  if not start then return false end
  local feet = w.refPos + (w.U or UP) * (w.onThing and (w.footOff or WALK_GROUND) or (w.groundZ or WALK_GROUND))
  local E = feet + Fb * e.d; E.z = e.top
  local L = { E = E, F = Fb * -1, top = e.top, h = e.top - e.floor, floor = e.floor, d = e.d, vid = e.vid }
  if climbAlignLedge then climbAlignLedge(L, w.vid) end
  local fs = Cc.n - 1
  local cl = { L = L, t = 0, start = start, phase = 'down', clip = Cc, f = fs, fs = fs, wEnd = fs - 16,
               fEnd = min(fs, Cc.braced or CLIMB_FROM_BRACED), rate = 1.4, fromDrop = true }
  local bOff, bR = walkerBall(w)
  cl.gOff = climbBallOff(w, bOff)
  cl.ballR = bR
  cl.back = max(CLIMB_BACK, (bR or 0.3) + 0.35)
  w.climb = cl
  climbHoldBall(w)
  w.jump, w.tc, w.landC, w.stopC = nil, nil, nil, nil
  w.unfreezeAt = nil
  botFreeze(w, true)
  if L.vid then cl.ghost = true; climbGhost(w, true) end
  log('I', logTag, string.format('Climbing down backwards off a %.1f m edge%s', L.h, L.vid and ' (vehicle)' or ''))
  return true
end

-- walking on to an edge (not running, going forwards): looking down at it (camera 50 deg or
-- more down) with ~1.8 m or more below - down to hang from it; not looking down, more than
-- 1 m below - he stops at it, slipping and catching himself (Edge Slip). Steps and curbs as ever.
function climbEdgeCheck(w, C, spd)
  if w.climb or w.ko or w.jump or w.inAir or (w.air or 0) > 0 or w.react then return false end
  if (w.clock or 0) - (w.divePending or -9) < 0.25 then return false end
  if cfg and cfg.walkClimb == false then return false end
  w.slipCool = max(0, (w.slipCool or 0) - (w.dtLast or 0.016))
  if w.slide then
    -- (sliding (running + crouch) at an edge with ~1.8 m or more below: the slide carries him
    -- over it into Drop To Freehang - he catches the edge and hangs from it. Checked every frame:
    -- he's quick)
    local F = unit(hz(w.L * w.v.x + w.B * w.v.y))
    if not F then return false end
    local e = edgeAt(w, F)
    if e and e.top - e.floor >= 1.8 and e.d <= 0.3 + spd * 0.06 then
      w.slide = nil
      return climbDropTry(w, C, F, e, true)
    end
    return false
  end
  -- (at any walking speed - walk, jog or run; or pressing forward against the edge, standing)
  local inp = walkerInput[w.vid] or {}
  local pushing = (inp.y or 0) > 0.5
  if (inp.y or 0) < -0.5 and abs(inp.x or 0) < 0.5 and spd < 2.4 and C.climb and C.climb.root and w.B then
    -- (walking backwards on to an edge with a drop behind: he climbs down it, facing the wall)
    w.edgeT = (w.edgeT or 0) + 1
    if w.edgeT % 2 == 0 then
      local Fb = unit(hz(w.B))
      local e = Fb and edgeAt(w, Fb)
      if e and e.top - e.floor >= 1.8 and e.d <= 0.45 then return climbDownTry(w, C, Fb, e) end
    end
    return false
  end
  if (spd < 0.3 and not pushing) or abs(w.dirA or 0) > rad(60) then return false end
  local fast = spd > 2.4
  w.edgeT = (w.edgeT or 0) + 1
  if not fast and w.edgeT % 3 ~= 0 then return false end              -- (quick: every frame)
  local F = unit(hz(w.L * w.v.x + w.B * w.v.y))
  if spd < 0.3 or not F then F = w.B and unit(hz(w.B * -1)) end         -- (standing, pushing: where he faces)
  if not F then return false end
  local e = edgeAt(w, F)
  if not e then return false end
  local drop = e.top - e.floor
  local down = (w.camPitch or 0) < -rad(50) and (w.clock or 0) - (w.camT or -1) < 0.5
  if down then
    if drop >= 1.8 and e.d <= 0.6 + max(0, spd - 2.4) * 0.1 then return climbDropTry(w, C, F, e) end
    return false
  end
  if fast then
    -- (running off a drop without looking down: off it in a vault - the spinning one off a
    -- low height, the long dive off a high one (a roof), landing as the animation does)
    if drop >= 1.2 and e.d <= 0.35 + spd * 0.06 and botEdgeDive then return botEdgeDive(w, C, drop) end
    return false
  end
  -- (walking / jogging off it: a small hop down - no stopping at it)
  if drop > 1.0 and JDOWN_ON and C.jdown and C.jdown.root and e.d <= JDOWN_AT + spd * 0.12 then
    return climbJumpDownTry(w, C, F, e, spd)
  end
  if drop > 1.0 and e.d <= 0.35 and w.slipCool <= 0 and C.eslip and not JDOWN_ON then
    local start = hipsNow(w)
    if not start then return false end
    local feet = w.refPos + (w.U or UP) * (w.onThing and (w.footOff or WALK_GROUND) or (w.groundZ or WALK_GROUND))
    local E = feet + F * e.d; E.z = e.top
    local cl = { L = { E = E, F = F, top = e.top, h = drop, floor = e.floor, d = e.d }, t = 0, start = start,
                 phase = 'slip', clip = C.eslip, f = 0, rate = 1.2, slipF = F, direct = true }
    local bOff = walkerBall(w)
    cl.gOff = climbBallOff(w, bOff)
    w.climb = cl
    w.jump, w.tc, w.landC, w.stopC = nil, nil, nil, nil
    w.unfreezeAt = nil
    botFreeze(w, true)
    log('I', logTag, string.format('Edge slip at a %.1f m drop', drop))
    return true
  end
  return false
end

-- JUMPING DOWN off an edge (walking / jogging on to it, not looking down): Jumping Down from where he's set
-- off in it - no stop at the edge - lined up on the real edge, its drop stretched to the real one (the fall
-- longer, as long as it would take), landing and walking on; a high one (over JDOWN_MAX): off it the same,
-- then falling on his own (the landing / the ragdoll as ever)
JDOWN_ON = true                          -- false: stopping at the edge (Edge Slip) as before
JDOWN_AT = 0.3                           -- set off this far from the edge (m) - more the quicker he's going
JDOWN_FROM = 22                          -- the clip from this frame (stepping off already; before it he stands still)
JDOWN_MAX = 2.6                          -- drops higher than this: off it, then a fall of his own (m)
JDOWN_AIR_K = 1.25                       -- its time in the air this much longer again (the clip's hop is quick for a real drop)
JDOWN_EXIT = 6                           -- moving: out of it this many frames after landing
function climbJumpDownTry(w, C, F, e, spd)
  local R = C.jdown
  local start = hipsNow(w)
  if not start then return false end
  local feet = w.refPos + (w.U or UP) * (w.onThing and (w.footOff or WALK_GROUND) or (w.groundZ or WALK_GROUND))
  local E = feet + F * e.d; E.z = e.top
  local drop = e.top - e.floor
  local fs = min(R.n - 1, JDOWN_FROM)
  local rate = clampN((spd or 1.2) / 1.2, 0.9, 1.6)
  local leave, land = R.leave or 38, R.land or 45
  local cD = R.drop or 0.85
  -- (its time in the air: as long as falling that far takes, not the clip's)
  local Dh = min(drop, JDOWN_MAX)
  local airK = math.sqrt(max(cD, Dh) / max(0.3, cD))
  local cl = { phase = 'jdown', clip = R, f = fs, fs = fs, wEnd = fs + 8, rate = rate, rateAir = 1 / (airK * JDOWN_AIR_K), t = 0, start = start,
               L = { E = E, F = F, top = e.top, h = drop, floor = e.floor, d = e.d },
               W0 = E - F * (R.edge or 0.27), D = drop, extra = Dh - cD, leave = leave, land = land,
               high = drop > JDOWN_MAX, direct = true, fast = 14.0, spd = spd or 1.2 }
  local bOff, bR = walkerBall(w)
  cl.gOff = climbBallOff(w, bOff)
  cl.ballR = bR or 0.37
  w.climb = cl
  climbHoldBall(w)
  w.jump, w.tc, w.landC, w.stopC = nil, nil, nil, nil
  w.unfreezeAt = nil
  botFreeze(w, true)
  log('I', logTag, string.format('Jumping down a %.1f m drop%s', drop, cl.high and ' (high: then falling)' or ''))
  return true
end

function climbJumpDownUpdate(C, w, cl, dt)
  local R, L = cl.clip, cl.L
  local inAir = cl.f >= cl.leave and cl.f < cl.land
  cl.f = min(R.n - 1, cl.f + dt * R.fps * (inAir and cl.rateAir or cl.rate))
  local f = cl.f
  local r = rootAt(R, f)
  local P = cl.W0 + toWorld(L, r, false)
  -- (the drop stretched: lower and lower through the fall - as falling goes, slow then fast)
  local u = clampN((f - cl.leave) / max(1, cl.land - cl.leave), 0, 1)
  P = P - UP * (cl.extra * u * u)
  -- (from where he was: eased on to the clip's line over its first frames)
  if f < cl.wEnd then
    local gs = cl.start + toWorld(L, r - rootAt(R, cl.fs), false)
    P = gs + (P - gs) * smooth01((f - cl.fs) / max(1, cl.wEnd - cl.fs))
  end
  local out = { { R, f, 1 } }
  local by = 0
  if w.L and w.B then by = atan2(L.F:dot(w.L), -L.F:dot(w.B)) end
  local inp = walkerInput[w.vid] or {}
  local moving = abs(inp.y or 0) > 0.3 or abs(inp.x or 0) > 0.3
  local function finish(v)
    w.climb, w.climbWant, w.climbRoot = nil, nil, nil
    botFreeze(w, false)
    v = climbSafeVel(v)
    if v then pcall(function()
      local veh = scenetree.findObjectById(w.vid)
      walkerVelocity(w, veh, 0, v.x, v.y, v.z)
    end) end
  end
  -- (a high one: off the edge, then his own fall)
  if cl.high and f >= cl.leave + 2 then
    log('I', logTag, 'Jumping down: off the edge - falling')
    finish(L.F * max(1.2, cl.spd) + UP * -1.5)
    return out, by
  end
  if f >= R.n - 1 or (moving and f >= cl.land + JDOWN_EXIT) then
    if moving and botMatchPhase and C.walk then
      local okM, ph = pcall(botMatchPhase, C, R, f, false, C.walk)
      if okM and ph then w.phase = ph end
      w.exitBlend = 0.4
    end
    finish(moving and L.F * min(cl.spd, 3) or nil)
    log('I', logTag, 'Jumping down: landed')
    return out, by
  end
  w.climbRoot = P
  local gOff = cl.gOff or WALK_GROUND
  local want = P + UP * (-(C.standH or 0.95) - gOff)
  -- (never below the ground he lands on; up on the edge till he's off it)
  if want.z + gOff < L.floor then want.z = L.floor - gOff end
  if f < cl.leave and want.z + gOff < L.top then want.z = L.top - gOff end
  w.climbWant = climbEaseWant(cl, want, dt)
  return out, by
end

-- the walker's own position moved by d - as the game's "drop player at camera (no reset)" does:
-- the whole walker shifted, nothing reset (a reset would rebuild it: the body blinks out)
-- a velocity the mod gives the walker: never not-a-number, never more than a hard jump (a bad one
-- blows the walker's physics up)
CLIMB_MAX_LAUNCH = 12
function climbSafeVel(v)
  if not v or v.x ~= v.x or v.y ~= v.y or v.z ~= v.z then return nil end
  local l = v:length()
  if l > CLIMB_MAX_LAUNCH then v = v * (CLIMB_MAX_LAUNCH / l) end
  return v
end
local function moveWalker(w, d)
  -- (a bad step - not a number, or metres in one frame - is never made)
  if d.x ~= d.x or d.y ~= d.y or d.z ~= d.z or d:length() > 2 then return false end
  local okT, err = pcall(function()
    local veh = scenetree.findObjectById(w.vid)
    local rid = veh:getRefNodeId()
    local p = w.refPos + d
    veh:setClusterPosRelRot(rid, p.x, p.y, p.z, 0, 0, 0, 1)
    w.modMoveT = w.clock or 0                        -- (moved by the mod: not a reset - botOnReset)
    pcall(function() veh:applyClusterVelocityScaleAdd(rid, 0, 0, 0, 0) end)
  end)
  if not okT then
    log('W', logTag, 'Climb: moving the walker (no reset) failed: ' .. tostring(err) .. ' - using a reset move')
    okT, err = pcall(function()
      local veh = scenetree.findObjectById(w.vid)
      local p = vec3(veh:getPosition()) + d
      local rot = quatFromDir(vec3(veh:getDirectionVector()) * -1, vec3(veh:getDirectionVectorUp()))
      veh:setPositionRotation(p.x, p.y, p.z, rot.x, rot.y, rot.z, rot.w)
      w.modMoveT = w.clock or 0                        -- (moved by the mod: not a reset - botOnReset)
    end)
    if not okT then log('W', logTag, 'Climb: could not move the walker: ' .. tostring(err)) end
  end
  return okT
end

-- start of the walker's frame (before its position is read): the walker moved a little toward
-- where the climb wants it (under the body, clear of the wall) - every frame, a few cm at a time,
-- so the camera rides up with him and nothing jumps
CLIMB_EXIT_STAND = 0.8                   -- up on the top with a move key held: out of the climb once his hips are this much of standing height up
CLIMB_HOLD_STILL = true                  -- hanging: the walker's own speed taken away every physics step (no bob between frames)
CLIMB_SPEED = 6.0                        -- the fastest the walker is moved along (m/s)
CLIMB_TRAV_DIRECT = true                 -- vaults / traversals: the walker moved right under the body each frame (false: eased after it)
CLIMB_CLEAR = 0.15                       -- the walker's ball this far above the top going over (m)
CLIMB_BACK = 0.65                        -- and this far back from the face till then (m)
CLIMB_HOLD_SLOP = 0.06                   -- hanging still: the walker only moved back once it's this far from where it should be (m) - it rests a few cm under where it was put (its ball hangs on its suspension): moved back each frame it shook
function climbPreFrame(w, dt)
  -- (hanging still - the hang, round a corner: the walker held still between frames too)
  local wantHold = w and w.climb and (w.climb.phase == 'hang' or w.climb.phase == 'corner' or w.climb.phase == 'f2b') and CLIMB_HOLD_STILL or false
  -- (and held - no speed of its own, its fall under gravity given back, its ball with it - all the time
  -- the animation moves it (any climb, vault, the jump down, swimming; the ragdoll): moved between frames by
  -- its springs and gravity it bounced about under the body - the body jittering with it)
  local holdAny = wantHold or false
  if w and (w.holdSent or false) ~= holdAny then
    w.holdSent = holdAny
    if botWalkerCmd then botWalkerCmd(w, 'local s = extensions.driverArmsSender; if s and s.setHold then s.setHold(' .. tostring(holdAny) .. ') end') end
  end
  -- (hanging still: the walker held where it should be by its own script - eased there every physics step,
  -- a few mm at a time - instead of left to sag and put back in jumps (the jbeam dropping, then teleported back))
  if wantHold and w.followSent == 'climb' and walkerFollowStop then walkerFollowStop(w) end
  if wantHold and CLIMB_HOLD_TARGET and w.climbWant and w.refPos and (w.climbWant - w.refPos):length() < 0.3 then
    local tg = w.climbWant
    local last = w.holdTgtSent
    if not last or (tg - last):length() > 0.002 then
      w.holdTgtSent = tg
      if botWalkerCmd then botWalkerCmd(w, string.format('local s = extensions.driverArmsSender; if s and s.setHold then s.setHold(true,%.4f,%.4f,%.4f) end', tg.x, tg.y, tg.z)) end
    end
    w.climbCmd = w.refPos
    return
  end
  if w then w.holdTgtSent = nil end
  if w and not wantHold then w.holdRot, w.holdRotPrev = nil, nil end
  -- (hanging still - forced: the walker put right where it should be every frame, its speed taken away and
  -- the coming frame's fall under gravity given back up front - it can't sag between frames and be put back)
  if wantHold and CLIMB_HOLD_FORCE and w.climbWant and w.refPos then
    local want = w.climbWant
    local d = want - w.refPos
    if d:length() < 1.5 then
      pcall(function()
        local veh = scenetree.findObjectById(w.vid)
        local rid = veh:getRefNodeId()
        local p = want
        -- (and turned back to how it was when he took hold: the walking controller turns the walker with the
        -- camera - pinned in place it twisted against that, the body drawn on it shaking as it did)
        local rx, ry, rz, rw = 0, 0, 0, 1
        if quat and veh.getClusterRotationSlow then
          local okQ, cur = pcall(function() return quat(veh:getClusterRotationSlow(rid)) end)
          if okQ and cur then
            if not w.holdRot then w.holdRot = cur end
            if CLIMB_HOLD_ROT then
              local okD, dq = pcall(function() return cur:inversed() * w.holdRot end)
              if okD and dq then rx, ry, rz, rw = dq.x, dq.y, dq.z, dq.w end
            end
            -- (how much it had turned since last frame: in the log)
            if w.holdRotPrev then
              local okA, a = pcall(function() local q = w.holdRotPrev:inversed() * cur; return 2 * math.acos(math.min(1, math.abs(q.w))) end)
              if okA and a then w.holdTurnMax = math.max(w.holdTurnMax or 0, math.deg(a)) end
            end
            w.holdRotPrev = cur
          end
        end
        -- (driven there - its fall under gravity given back every physics step by its own script: no put, no jump)
        w.holdDriven = false
        if not w.holdDriven then
          veh:setClusterPosRelRot(rid, p.x, p.y, p.z, rx, ry, rz, rw)
          w.modMoveT = w.clock or 0                        -- (moved by the mod: not a reset - botOnReset)
          veh:applyClusterVelocityScaleAdd(rid, 0, 0, 0, 9.81 * (dt or 0.016) * 0.5)
        end
      end)
      if not w.holdDriven and w.lastH and w.L and w.B then
        local up = w.U or UP
        w.lastH = { w.lastH[1] - d:dot(w.L), w.lastH[2] - d:dot(w.B), w.lastH[3] - d:dot(up) }
      end
      w.climbCmd = want
      return
    end
  end
  if not (w and w.climb and w.climbWant and w.refPos) then
    if w and w.followSent == 'climb' and walkerFollowStop then walkerFollowStop(w) end
    w.climbCmd = nil; return
  end
  -- (eased along a path of its own: each frame on from where it was last SENT, not from where
  -- it was last read - the read lags the move a frame, and chasing it made the walker shake back
  -- and forth against the body. Re-taken from the read only if they've come well apart)
  dt = dt or 0.016
  local fast = w.climb.fast
  local cmd = w.climbCmd
  if not cmd or (cmd - w.refPos):length() > 0.35 then cmd = w.refPos end
  local step = (w.climbWant - cmd) * min(1, dt / (fast and 0.03 or 0.04))
  -- (vaults / traversals: right there each frame - eased, the walker trailed the body and caught the top)
  if CLIMB_TRAV_DIRECT and (w.climb.phase == 'vault' or w.climb.phase == 'trav' or w.climb.phase == 'jdown' or w.climb.phase == 'swim') then step = w.climbWant - cmd end
  -- (climbing up / standing up on the top: right under him every frame - no trailing behind the body)
  local ph = w.climb.phase
  local quick = ph == 'vault' or ph == 'trav' or ph == 'jdown' or ph == 'swim'
  if ph == 'up' or ph == 'settle' then step = w.climbWant - cmd; fast = max(fast or 0, 14) end
  local sl = step:length()
  local cap = min(fast and 0.5 or 0.25, (fast or CLIMB_SPEED) * dt)   -- (the same speed whatever the frame rate)
  -- (never more than CLIMB_MOVE_MAX_V: caught up in jumps - 13-16 cm in a frame at a climb's start and
  -- end - the body drawn on it jerked with each)
  if not quick and CLIMB_MOVE_MAX_V then cap = min(cap, CLIMB_MOVE_MAX_V * dt) end
  if sl > cap then step = step * (cap / sl) end
  local d = (cmd + step) - w.refPos
  local l = d:length()
  -- (the move itself - from where it really is - no bigger either: the walker left behind (held back by
  -- the ledge's edge) isn't snapped on to where it should be in one go)
  if not quick and CLIMB_MOVE_MAX_V and l > CLIMB_MOVE_MAX_V * dt * 1.5 then
    d = d * (CLIMB_MOVE_MAX_V * dt * 1.5 / l); l = d:length()
    cmd = w.refPos; step = d
  end
  -- (the per-frame log: the first half second of a climb and its last part - up on to the top - every frame)
  if CLIMB_FRAME_LOG then
    local cl = w.climb
    cl.flogN = (cl.flogN or 0) + 1
    cl.flogLines = cl.flogLines or 0
    if (cl.flogN <= 30 or ph == 'up' or ph == 'settle') and cl.flogLines < 150 then
      cl.flogLines = cl.flogLines + 1
      local bo = walkerBall and walkerBall(w)
      log('I', logTag, string.format('climb frame %s f%.0f: walker moved %.3f m (it was %.3f m from where it should be; the body wants %.3f m this frame)%s',
        ph, cl.f or 0, l, (w.climbWant - w.refPos):length(), cl.lastWantD or 0, bo and string.format(', ball bottom %.2f', w.refPos.z + bo) or ''))
    end
    cl.lastWantD = cl.prevWant and (w.climbWant - cl.prevWant):length() or 0
    cl.prevWant = w.climbWant
  end
  if l < 0.002 and not CLIMB_FOLLOW_VEH then w.climbCmd = cmd + step; return end
  -- (hanging still: the walker is held on its side (setHold) - left where it is unless it's come
  -- CLIMB_HOLD_SLOP away. Moved to the want every frame, the move landed a frame after the read it
  -- was worked out from: ~1 cm back and forth each frame, the body and hands shaking with it)
  if wantHold and l < CLIMB_HOLD_SLOP then
    local wPrev = w.climbWantPrev
    w.climbWantPrev = w.climbWant
    if wPrev and (w.climbWant - wPrev):length() < 0.002 then w.climbCmd = w.refPos; return end
  else w.climbWantPrev = w.climbWant end
  -- (getting on to the top: up past the edge first, then in - never through the corner)
  local L = w.climb.L
  local gOff = w.climb.gOff or WALK_GROUND
  -- (a few cm clear of the top is enough to go in over it - not waiting on the last of the 15 cm)
  local inside = L and (w.refPos - L.E):dot(L.F) > (w.climb.ballR or 0.37) + 0.05
  if L and not w.climb.ghost and not w.climb.direct and not inside and (w.refPos.z + gOff) < L.top + 0.02 then
    local p = w.refPos + d
    local back = (p - L.E):dot(L.F * -1)
    local back0 = (w.refPos - L.E):dot(L.F * -1)
    local cb = w.climb.back or CLIMB_BACK
    if back < cb and back < back0 then
      local push = min(back0, cb) - back
      if push > 0 then d = d - L.F * push end
    end
    -- (going down off the top: out past the edge first, then down)
    local bNow = w.refPos.z + gOff
    if back < cb and bNow > L.top - 0.05 and d.z < 0 then d = vec3(d.x, d.y, max(d.z, (L.top + 0.02) - bNow)) end
  end
  w.climbCmd = w.refPos + d
  if CLIMB_FOLLOW_VEH and walkerFollow then
    local okF = pcall(function() walkerFollow(w, scenetree.findObjectById(w.vid), w.refPos + d, dt, 'climb') end)
    if okF then w.sentPos = w.refPos + d; return end
  end
  if moveWalker(w, d) then
    w.sentPos = w.refPos + d
    if w.lastH and w.L and w.B then
      local up = w.U or UP
      w.lastH = { w.lastH[1] - d:dot(w.L), w.lastH[2] - d:dot(w.B), w.lastH[3] - d:dot(up) }
    end
  end
end


-- the climb over: the walker his again (standing, not in the air, no ledge grab for a moment)
function climbFinish(C, w, cl, out, blend)
  local L = cl.L
  local topZ = cl.standTop or L.top
  w.climb, w.climbWant, w.climbRoot, w.climbTilt = nil, nil, nil, nil
  w.jump, w.inAir, w.air, w.noCatchT = nil, false, 0, 1.0
  if cl.ghost then climbGhost(w, false) end
  w.climbEndT = w.clock or 0
  if blend then w.exitBlend = blend end
  log('I', logTag, string.format('climb end: walker z %.2f, its ball bottom z %.2f, ledge top z %.2f (gap %.2f m)', w.refPos.z, w.refPos.z + (cl.gOff or WALK_GROUND), topZ, w.refPos.z + (cl.gOff or WALK_GROUND) - topZ))
  botFreeze(w, false)
  return out, (w.L and w.B) and atan2(L.F:dot(w.L), -L.F:dot(w.B)) or 0
end

-- hanging over a drop of more than this (ledge to what's below, m): letting go is a real fall
CLIMB_FALL_H = 4.2
function climbLetGo(w, cl, out)
  w.climb, w.climbWant, w.climbRoot, w.climbTilt = nil, nil, nil, nil
  w.noCatchT = 1.0
  if cl.ghost then climbGhost(w, false) end
  botFreeze(w, false)
  log('I', logTag, string.format('Let go of the ledge: falling %.1f m', cl.L.h))
  local by = 0
  if w.L and w.B then by = atan2(cl.L.F:dot(w.L), -cl.L.F:dot(w.B)) end
  return out, by
end

HANG_LOOK_CLIMB_ANG = 45                 -- hanging, jump: the camera within this of the wall (deg) - or looking up - climbs up ...
HANG_LOOK_UP = 35                        -- ... (up: pitched up this much)
HANG_LOOK_RANGE = 5.0                    -- ... further round: a ledge where it looks, within this (m), is jumped to
HANG_REACH_ANG = 70                      -- hanging: the camera this far round from the wall (deg): an arm reaches out that way
-- DROPPING TO A LOWER LEDGE (looking back / down from a hang, jump): a ledge where you look up to
-- HANG_DROP_MAX below, within HANG_DROP_RANGE - the jump aimed to bring his hands to its edge
GRAB_TO_HANG_T = 0.8                     -- caught a ledge: the catch eased over into the braced hang over this long (s)
HANG_DROP_MAX = 8.0                      -- a ledge this far below at most (m)
HANG_DROP_MIN = 0.8                      -- ... lower than this: aimed at (higher: the ordinary jump to it)
HANG_DROP_RANGE = 10.0                   -- ... along where you look, this far at most (m)
HANG_DROP_VMAX = 7.0                     -- ... the kick off the wall no faster than this across (m/s)
-- a ledge where the camera looks from the hang (not the wall he's on): along the camera's line from
-- his head, the first thing it meets within HANG_LOOK_RANGE with a top to stand / hang on - about
-- as high as this one (2.5 m up / down at most)
function climbLedgeInView(w, L, origin)
  if not (w.camFwd and L) then return false end
  local cfh = unit(hz(w.camFwd))
  if not cfh then return false end
  local p = w.camPitch or 0
  local d = cfh * cos(p) + UP * sin(p)
  local o = origin and (origin - L.F * 0.35) or (L.E - L.F * 0.35 + UP * 0.1)
  local range = max(HANG_LOOK_RANGE, HANG_DROP_RANGE or 0)
  local t, vid = climbRayHit(o, d, range, w.vid)
  -- (looking a little low / high of it: the line nudged up and down a bit)
  if not t then
    for _, dz in ipairs({ 0.15, -0.15, 0.3 }) do
      local d2 = unit(d + UP * dz)
      t, vid = climbRayHit(o, d2, range, w.vid)
      if t then d = d2; break end
    end
  end
  if not t then return false end
  local hp = o + d * t
  -- (the wall he hangs on itself: no)
  if abs((hp - L.E):dot(L.F)) < 0.35 and hz(hp - L.E):length() < 1.0 then return false end
  local top = climbFloorAt(hp + cfh * 0.2 + UP * 1.2, w.vid)
  if not top or top < hp.z - 0.3 or top > hp.z + 1.3 then return false end
  if top - L.top > 2.5 or top - L.top < -(HANG_DROP_MAX or 2.5) then return false end
  if t > HANG_LOOK_RANGE and top - L.top > -(HANG_DROP_MIN or 0.8) then return false end   -- (the long look: only for a drop)
  log('I', logTag, string.format('Hang: a ledge where you look, %.1f m off, %+.2f m up - jumping to it', t, top - L.top))
  return true, { hp = hp, top = top, dir = cfh, dist = t }
end
-- the camera looking back over his shoulder from the wall (more than ~110 deg off facing it)
function climbLookingAway(w, L)
  return w.camFwd ~= nil and hz(w.camFwd):dot(L.F) < -0.35
end
-- off the wall: the walker launched toward where the camera looks, the rest of the clip played in
-- the air (the body's turn in it), and the ledge he's looking at grabbed when it comes in reach
CLIMB_WJ_SPEED, CLIMB_WJ_UP = 4.0, 3.4
function climbWallJump(C, w, cl, out)
  local L = cl.L
  local d = cl.wjDir or (L.F * -1)
  w.climb, w.climbWant, w.climbRoot, w.climbTilt = nil, nil, nil, nil
  if cl.ghost then climbGhost(w, false) end
  botFreeze(w, false)
  -- (aimed at a lower ledge: the kick worked out to bring him to its edge - in front of its face, his
  -- hands at its top - a ballistic arc; how fast he's coming down there decides the catch)
  local aim = cl.dropTo and climbDropAim(w, L, cl.dropTo)
  w.ledgeDrop = aim
  pcall(function()
    local v = scenetree.findObjectById(w.vid)
    local lv = aim and aim.v or vec3(d.x * CLIMB_WJ_SPEED, d.y * CLIMB_WJ_SPEED, CLIMB_WJ_UP)
    lv = climbSafeVel(lv)
    if lv then walkerVelocity(w, v, 0, lv.x, lv.y, lv.z) end
  end)
  if aim then
    log('I', logTag, string.format('Hang: dropping to a ledge %.1f m lower, %.1f m across - %.2f s in the air, coming down at %.1f m/s', L.top - aim.top, aim.D, aim.T, aim.impact))
  end
  local J = C.jump
  w.jump = { phase = 'air', f = J and J.takeoff or 0, t = 0, airT = 0 }
  w.inAir, w.air = true, max(w.air or 0, 0.01)
  w.aimGrab = { t = 0 }
  w.leftLedge = { E = L.E, F = L.F, t = 0 }
  w.takeoffZ, w.takeoffP = nil, nil
  w.noCatchT = 0.12
  w.wallAir = { f = cl.f, F = L.F }
  log('I', logTag, 'Jumped off the wall')
  local by = 0
  if w.L and w.B then by = atan2(L.F:dot(w.L), -L.F:dot(w.B)) end
  return out, by
end

-- the kick off the wall to a lower ledge (info: climbLedgeInView's): where the walker should be as his
-- hands reach its edge - in front of its face, as far below its top as it's below this one's now - and the
-- launch that gets it there: flight time from the distance across, a little hop up at least
function climbDropAim(w, L, info)
  if not (w.refPos and info and info.hp) then return nil end
  local off = w.refPos.z - L.top                                    -- (the walker below the hands, hanging)
  local back = info.dir * -0.45                                     -- (in front of its face)
  local Cp = vec3(info.hp.x, info.hp.y, info.top + off) + back
  local dP = Cp - w.refPos
  local D = hz(dP):length()
  local dz = dP.z
  local g = 9.81
  local T = max(0.45, D / 5.0)
  local vz = (dz + 0.5 * g * T * T) / T
  if vz < 0.8 then
    -- (at least a small hop off the wall: the flight that takes)
    T = (0.8 + sqrt(max(0, 0.64 - 2 * g * dz))) / g
    vz = 0.8
  end
  local vh = D / T
  if vh > HANG_DROP_VMAX then return nil end
  local hd = D > 1e-3 and hz(dP) * (1 / D) or info.dir
  local impact = -(vz - g * T)
  return { v = vec3(hd.x * vh, hd.y * vh, vz), T = T, t = 0, D = D, top = info.top, catchZ = Cp.z, impact = impact, hp = info.hp }
end

-- one frame: the blend list (out), the body's turn against the walker; sets w.climbRoot (hips, world)
function climbUpdate(C, w, dt)
  local cl = w.climb
  local L = cl.L
  cl.t = cl.t + dt
  cl.tilt = 0
  -- (the walker's ball measured as it goes - where it really is under the ref node, hanging in
  -- the air or standing - so it's put over the top by its real bottom, not a guess)
  if dt > 0 then
    local bo = walkerBall(w)
    -- (followed however far it moves: a ball squashed up at the start springs back down mid-climb)
    if bo then cl.gOff = (cl.gOff or bo) + (bo - (cl.gOff or bo)) * min(1, dt / 0.1) end
  end
  local out = {}
  local mir = false
  local P
  local inp = walkerInput[w.vid] or { x = 0, y = 0 }
  local crouch = walkerCrouch[w.vid] == true
  local jumpKey = cl.jumpKey; cl.jumpKey = nil
  local function anchored(clip, f) return L.E + toWorld(L, rootAt(clip, f), mir) end
  if cl.phase == 'slip' then
    -- slipping at the edge: in place, eased a little way back from it, feet on the top
    local Sc = cl.clip
    cl.f = min(Sc.n - 1, cl.f + dt * Sc.fps * cl.rate)
    local fr = Sc.frames[min(Sc.n, floor(cl.f) + 1)]
    local back = 0.3 * smooth01(cl.f / (Sc.n * 0.5))
    P = vec3(cl.start.x, cl.start.y, L.top + fr[3]) - cl.slipF * back
    out[1] = { Sc, cl.f, 1 }
    local by = 0
    if w.L and w.B then by = atan2(cl.slipF:dot(w.L), -cl.slipF:dot(w.B)) end
    if cl.f >= Sc.n - 1 then
      w.climb, w.climbWant, w.climbRoot = nil, nil, nil
      w.slipCool = 1.0
      botFreeze(w, false)
      return out, by
    end
    w.climbRoot = P
    w.climbWant = vec3(P.x, P.y, L.top - (cl.gOff or WALK_GROUND))
    return out, by
  end
  if cl.phase == 'wrun' then return climbWallRunUpdate(C, w, cl, dt, jumpKey) end
  if cl.phase == 'vault' then return climbVaultUpdate(C, w, cl, dt) end
  if cl.phase == 'jdown' then return climbJumpDownUpdate(C, w, cl, dt) end
  if cl.phase == 'swim' and swimUpdate then return swimUpdate(C, w, cl, dt, jumpKey) end
  if cl.phase == 'trav' then return travUpdate(C, w, cl, dt) end
  if cl.phase == 'car' then return carUpdate(C, w, cl, dt) end
  if cl.phase == 'wallup' or cl.phase == 'wallup2' then return climbWallUpUpdate(C, w, cl, dt, jumpKey) end
  if cl.phase == 'reach' then
    -- reaching up (in place, from where he stands), then on to the pull up at his height
    local R = cl.reachClip
    cl.f = min(CLIMB_REACH_END, cl.f + dt * R.fps * cl.rate)
    P = cl.start + toWorld(L, rootAt(R, cl.f) - rootAt(R, 0), false)
    out[1] = { R, cl.f, 1 }
    if cl.f >= CLIMB_REACH_END then
      local want = (C.standH or 0.95) - L.h
      local fs = C.climb.n - 1
      for i = 1, C.climb.n do if C.climb.root[i][3] >= want then fs = i - 1; break end end
      cl.start = P
      cl.phase, cl.clip, cl.f, cl.fs, cl.wEnd, cl.rate = 'up', C.climb, fs, fs, fs + 12, 1.5
    end
  end
  if cl.phase == 'up' or cl.phase == 'grab' or cl.phase == 'drop' then
    local clip = cl.clip
    cl.f = min(clip.n - 1, cl.f + dt * clip.fps * cl.rate)
    local f = cl.f
    if cl.phase == 'drop' and cl.lower and f >= (clip.release or 15) - 2 then
      -- (let go: down to the lower ledge - caught with the end of Jumping To Hanging, from its top,
      -- falling)
      local low, J = cl.lower, C.jhang
      local Pn = anchored(clip, f) - L.F * (CLIMB_BRACED_BACK * (1 - smooth01(f / max(1, clip.release or 15))))
      low.floor = low.floor or L.floor
      low.h = low.top - (low.floor or (low.top - 2))
      cl.L, cl.lower = low, nil
      if low.vid and not cl.ghost then cl.ghost = true; climbGhost(w, true) end
      -- (from where its hands come on to the edge - the hips out from it, the hang to come)
      local ap = min(J.n - 8, CLIMB_CATCH_F)
      local dz = max(0.3, (L.top - low.top))
      local tFall = sqrt(2 * dz / 9.8)
      cl.phase, cl.clip, cl.f, cl.fs, cl.wEnd = 'grab', J, ap, ap, J.n - 1
      cl.rate = clampN(((J.n - 1 - ap) / J.fps) / tFall, 0.7, 1.8)
      cl.fallCatch, cl.start, cl.fromDrop = true, Pn, true
      cl.upArm, cl.dnArm, cl.crArm = nil, nil, nil
      return climbUpdate(C, w, 0)
    end
    if cl.phase == 'drop' and L.h > CLIMB_FALL_H and f >= (clip.release or 15) then
      -- (a long way down below him: he lets go and really falls - the falling loop, then the
      -- landing / roll for the height - not lowered all the way by the animation)
      out[1] = { clip, f, 1 }
      return climbLetGo(w, cl, out)
    end
    P = anchored(clip, f)
    if clip == C.jhang then P = P - L.F * (CLIMB_BRACED_BACK * smooth01((f - clip.n * 0.6) / (clip.n * 0.4))) end
    if cl.phase == 'drop' then P = P - L.F * (CLIMB_BRACED_BACK * (1 - smooth01(f / max(1, clip.release or 15)))) end
    if clip == C.sfh or clip == C.dfh then
      -- (ending in a free hang: off the wall a little, eased in as he gets there; and as the legs
      -- swing in under him, the body tipped back about the hands so they swing clear of it)
      P = P - L.F * (CLIMB_FREE_BACK * smooth01((f - clip.n * 0.5) / (clip.n * 0.4)))
      local n = clip.n
      local swing = max(0, 1 - abs(f - n * 0.62) / (n * 0.3))
      local deg = 8 * smooth01((f - n * 0.35) / (n * 0.2)) + 14 * smooth01(min(1, swing * 1.6))
      cl.tilt = rad(deg)
    end
    if cl.phase ~= 'drop' and f < cl.wEnd then
      -- from where he stood into the clip's place at the ledge
      local g = cl.start + toWorld(L, rootAt(clip, f) - rootAt(clip, cl.fs), mir)
      local u = clampN((f - cl.fs) / max(1, cl.wEnd - cl.fs), 0, 1)
      if cl.fallCatch then
        -- (falling: across eased, down as gravity does it - slow, then quicker; no sideways sway)
        local sx = rootAt(clip, f).x - rootAt(clip, clip.n - 1).x
        P = P - UP:cross(L.F) * sx
        g = g - UP:cross(L.F) * (sx - (rootAt(clip, cl.fs).x - rootAt(clip, clip.n - 1).x))
        local kh = smooth01(u)
        P = vec3(g.x + (P.x - g.x) * kh, g.y + (P.y - g.y) * kh, g.z + (P.z - g.z) * u * u)
      else
        P = g + (P - g) * smooth01(u)
      end
    elseif cl.phase == 'drop' then
      -- down to the real ground: the clip's ground is (its ledge height) below the top
      local g = P + UP * ((clip.top or L.h) - L.h)
      P = P + (g - P) * smooth01((f - (clip.release or 0)) / max(1, (clip.land or clip.n - 1) - (clip.release or 0)))
    end
    if cl.phase == 'up' then
      -- (up on to it: never further in than the top really goes - the clip runs on as if it were
      -- deep; a box / ledge ends sooner: held short of its far edge)
      if cl.topDepth == nil then
        cl.topDepth = CLIMB_TOP_PROBE
        if climbFloorAt then
          for x = 0.15, CLIMB_TOP_PROBE, 0.15 do
            local g = climbFloorAt(L.E + L.F * x + UP * 0.6, w.vid)
            if not g or g < L.top - 0.3 then cl.topDepth = x - 0.15; break end
          end
        end
      end
      local fwd = (P - L.E):dot(L.F)
      local maxF = max(0.3, cl.topDepth - 0.3)
      if fwd > maxF then P = P - L.F * (fwd - maxF) end
    end
    out[1] = { clip, f, 1 }
    -- (up on the top and near enough standing, a move key held: off he goes now - the sample's
    -- montage blend-out with movement input - not through the rest of the clip's standing up first)
    if cl.phase == 'up' and f < clip.n - 1 and (abs(inp.x or 0) > 0.3 or abs(inp.y or 0) > 0.3) and P.z > L.top
       and P.z - L.top >= (C.standH or 0.95) * CLIMB_EXIT_STAND and (P - L.E):dot(L.F) > 0.25
       and (w.refPos - L.E):dot(L.F) > 0.05 and (w.refPos.z + (cl.gOff or WALK_GROUND)) > L.top - 0.05 then
      cl.endP = P
      return climbFinish(C, w, cl, out, 0.35)
    end
    if f >= clip.n - 1 then
      if cl.phase == 'grab' then
        -- (the catch's last pose eased over into the hang - GRAB_TO_HANG_T - not switched in a few frames)
        cl.fromGrab = { clip = clip, f = clip.n - 1, P = P, t = 0, mir = out[1] and out[1][4] or false }
        cl.phase, cl.f = 'hang', 0
        if (clip == C.sfh or clip == C.dfh) and C.fhb and C.fhb.root then
          -- hanging free: then the feet up on the wall (Free Hang To Braced), into the braced hang
          cl.phase, cl.clip, cl.f, cl.rate = 'f2b', C.fhb, 0, 1.0
        end
      else
        -- up (or down): the walker is already under him (it came along) - ease into standing; up
        -- on the top with the walker's ball already in over it: his straight away (no wait for
        -- the walker - the clip ends standing, the walking blends in from it)
        cl.endP = P
        cl.phase, cl.st = 'settle', 0
        local inside = (w.refPos - L.E):dot(L.F) > 0.05
        if cl.endP.z > L.top and inside and (w.refPos.z + (cl.gOff or WALK_GROUND)) > L.top - 0.05 then
          return climbFinish(C, w, cl, out, 0.3)
        end
      end
    end
  end
  if cl.phase == 'f2b' then
    local Fb = cl.clip
    cl.f = min(Fb.n - 1, cl.f + dt * Fb.fps * cl.rate)
    local q = smooth01(cl.f / (Fb.n - 1))
    P = anchored(Fb, cl.f) - L.F * (CLIMB_FREE_BACK * (1 - q) + CLIMB_BRACED_BACK * q)
    cl.tilt = rad(8) * (1 - q)
    out[1] = { Fb, cl.f, 1 }
    if jumpKey and climbLookingAway(w, L) then cl.pendWall = true      -- (jump looking away: off the wall once braced)
    elseif jumpKey and abs(inp.x) > 0.5 then cl.pendUp = true       -- (jump with a side key: a hop, once braced - if there's one)
    elseif jumpKey or (inp.y > 0.5 and (not cl.fromDrop or cl.upArm)) then cl.pendUp = true end   -- (asked to climb meanwhile: as soon as he's braced)
    if inp.y <= 0.5 then cl.upArm = true end                          -- (forward held from before the grab doesn't count)
    if cl.f >= Fb.n - 1 then cl.phase, cl.f, cl.sf = 'hang', 0, 0 end
  end
  if cl.phase == 'hang' then
    local S = C.shimmy
    local dir = (inp.x > 0.5 and -1) or (inp.x < -0.5 and 1) or 0      -- (+x: right -> along -left)
    cl.cornerCool = max(0, (cl.cornerCool or 0) - dt)
    if not crouch then cl.crArm = true end
    if inp.y <= 0.5 then cl.upArm = true end
    if inp.y >= -0.5 then cl.dnArm = true end
    if cl.fromDrop then
      if not cl.crArm then crouch = false end
      if not cl.upArm and inp.y > 0.5 then inp = { x = inp.x, y = 0 } end
      if not cl.dnArm and inp.y < -0.5 then inp = { x = inp.x, y = 0 } end
    end
    if cl.pendUp then jumpKey, cl.pendUp = true, nil end
    -- looking round from the hang: the arm on the side he looks to lets go and reaches out that way
    -- (the camera's way); jump then kicks him off the wall in that direction
    local rw, rside, rdir = 0, nil, nil
    if w.camFwd and dir == 0 then
      local cf = unit(hz(w.camFwd))
      if cf then
        local Lw = UP:cross(L.F)
        local a = atan2(cf:dot(Lw), cf:dot(L.F))                       -- (0: at the wall, + to his left)
        rw = clampN((abs(a) - rad(HANG_REACH_ANG)) / rad(40), 0, 1)
        rside = a > 0 and 'Left' or 'Right'
        local pit = clampN(math.asin(clampN(w.camFwd:dot(UP), -1, 1)), rad(-20), rad(45))
        rdir = cf * cos(pit) + UP * sin(pit)
      end
    end
    local hr = cl.reach or { w = 0 }
    -- (eased both ways over ~0.4 s, and once it's out it stays out till the camera's 10 deg back
    -- inside the angle: no flicker in and out with the camera right at it)
    if hr.w > 0.05 and rw <= 0 and w.camFwd then
      local cf = unit(hz(w.camFwd))
      if cf then
        local a2 = abs(atan2(cf:dot(UP:cross(L.F)), cf:dot(L.F)))
        if a2 > rad(HANG_REACH_ANG - 10) then rw = 0.05 end
      end
    end
    hr.w = hr.w + clampN(rw - hr.w, -dt / 0.4, dt / 0.4)
    if rside and rw > 0 then hr.side, hr.dir = rside, rdir end
    cl.reach = hr
    -- jump, looking off to another ledge (not at the wall above him, not up): along this wall - the
    -- hang hop to it; anywhere else in view - off the wall toward it, grabbing it in the air. Looking
    -- at the wall / up, or no ledge where he looks: he climbs up
    local lookHop, reachJump = nil, nil
    if jumpKey and dir == 0 and not cl.pendWall and w.camFwd then
      local cfh = unit(hz(w.camFwd))
      if cfh then
        local into = clampN(cfh:dot(L.F), -1, 1)
        local side = cfh:dot(UP:cross(L.F))
        local off = math.deg(math.acos(into))
        if off > HANG_LOOK_CLIMB_ANG and (w.camPitch or 0) < rad(HANG_LOOK_UP) then
          if abs(side) > 0.5 and into > -0.35 and C.hop and C.hop.root and climbHopFind then lookHop = climbHopFind(w, L, side > 0 and 1 or -1); cl.lookHopDir = side > 0 and 1 or -1 end
          if not lookHop then
            local okV, info = climbLedgeInView(w, L)
            if okV then
              reachJump = cfh
              if info and info.top < L.top - HANG_DROP_MIN then cl.dropTo = info end
            end
          end
          if not lookHop and not reachJump then log('I', logTag, 'Hang: jump - no ledge where you look: climbing up') end
        end
      end
    end
    local wallJump = cl.pendWall or (jumpKey and climbLookingAway(w, L)) or reachJump
    cl.pendWall = nil
    local hopTo = (not wallJump) and jumpKey and dir ~= 0 and C.hop and C.hop.root and climbHopFind and climbHopFind(w, L, dir)
    if not hopTo and lookHop then hopTo, dir = lookHop, cl.lookHopDir end
    if hopTo then
      -- (jump with left / right: across to the next ledge that way - Braced Hang Hop, mirrored for
      -- the left, stretched / shortened to the gap)
      cl.phase, cl.clip, cl.f, cl.rate = 'hop', C.hop, 0, 1.15
      cl.hop = { E0 = L.E, F0 = L.F, top0 = L.top, L1 = hopTo, mir = dir > 0,
                 k = clampN((hopTo.E - L.E):dot(UP:cross(L.F) * dir) / max(0.3, abs(C.hop.dx or 1.256)), 0.5, 1.6) }
      log('I', logTag, string.format('Hang hop %s, %.2f m across, %+.2f m up', dir > 0 and 'left' or 'right', (hopTo.E - L.E):length(), hopTo.top - L.top))
      return climbUpdate(C, w, 0)
    elseif wallJump and C.wjump and C.wjump.root then
      -- (jump, looking back over his shoulder: Jump From Wall - he kicks off and turns, off toward
      -- where you look; in the air he grabs the ledge you're looking at)
      cl.phase, cl.clip, cl.f, cl.rate = 'wjump', C.wjump, 0, 1.1
      cl.wjDir = unit(hz(w.camFwd)) or (L.F * -1)
      if reachJump then cl.wjDir = reachJump end
      cl.reach = nil
      return climbUpdate(C, w, 0)
    elseif jumpKey or inp.y > 0.5 then
      -- (from the braced hang, feet on the wall: Climbing from where its feet are up on the wall
      -- too - not its start, legs hanging free)
      local fs = min(C.climb.n - 1, C.climb.braced or CLIMB_FROM_BRACED)
      cl.phase, cl.clip, cl.f, cl.fs, cl.wEnd, cl.rate = 'up', C.climb, fs, fs, fs, 1.5
      cl.fromHang = true
      cl.start = hipsNow(w) or cl.start
      cl.b0 = nil
      return climbUpdate(C, w, 0)
    elseif crouch or inp.y < -0.5 then
      -- (a ledge lower down on the wall below him: let go and catch that one)
      local low = C.hdrop and C.hdrop.root and C.jhang and C.jhang.root and climbLowerLedge and climbLowerLedge(w, L)
      if low then
        cl.phase, cl.clip, cl.f, cl.rate, cl.lower = 'drop', C.hdrop, 0, 1.2, low
        log('I', logTag, string.format('Dropping to a ledge %.2f m lower', L.top - low.top))
        return climbUpdate(C, w, 0)
      end
      if C.hdrop and C.hdrop.root then
        cl.phase, cl.clip, cl.f, cl.rate = 'drop', C.hdrop, 0, 1.0
        return climbUpdate(C, w, 0)
      end
    end
    cl.sf = cl.sf or 0
    -- (let go of the key mid-step: the step finished - on to its next rest - before he stops)
    local finishing = false
    if dir == 0 and S and S.root and cl.shimDir then
      local si = shimInfo(S)
      local nextRest
      for _, rf in ipairs(si.rests) do if rf > cl.sf + 1e-3 then nextRest = rf; break end end
      local atRest = false
      for _, rf in ipairs(si.rests) do if abs(cl.sf - rf % si.n) < 1e-3 then atRest = true end end
      if nextRest and not atRest then dir, finishing = cl.shimDir, nextRest end
    end
    if dir ~= 0 and S and S.root then
      local Lw = UP:cross(L.F)
      local df = dt * S.fps * (CLIMB_SHIMMY_RATE or 1)
      if finishing and cl.sf + df >= finishing then df = finishing - cl.sf end
      local sf2, adv = shimStep(S, cl.sf, df)
      local E2 = L.E + Lw * (dir * adv)
      -- (at a corner - a wall across the way (inside), or the ledge turning round the end (outside):
      -- round it, on the ledge's other side)
      local cn = (cl.cornerCool or 0) <= 0 and climbCornerFind and climbCornerFind(w, L, dir, not ledgeAt(L, Lw * (dir * 0.12) + L.E))
      if cn then
        cl.phase, cl.cn = 'corner', { E0 = L.E, F0 = L.F, E1 = cn.E, F1 = cn.F, top1 = cn.top, t = 0, T = cn.inside and 0.45 or 0.6, dir = dir }
        log('I', logTag, string.format('Hang: round an %s corner', cn.inside and 'inside' or 'outside'))
        return climbUpdate(C, w, 0)
      end
      if ledgeAt(L, E2) and hz(E2 - w.refPos):length() < 3.0 then
        L.E = E2
        cl.sf = sf2
        if not finishing then cl.shimDir = dir end
        if finishing and abs(cl.sf - finishing % shimInfo(S).n) < 1e-3 then cl.shimDir = nil end
      elseif finishing then
        cl.shimDir = nil                                              -- (the ledge ends: stopped where he is)
      end
      mir = dir < 0
      cl.mir = mir
    else
      cl.shimDir = nil
      mir = cl.mir or false
    end
    P = L.E + toWorld(L, shimRoot(S, cl.sf), mir) - L.F * CLIMB_BRACED_BACK
    out[1] = { S, cl.sf, 1, mir }
    -- (setting off the other way - the clip mirrored: eased over from the way it was, no pop of the feet)
    if cl.mirPrev ~= nil and cl.mirPrev ~= mir then cl.mirFade = 1 end
    cl.mirPrev = mir
    if (cl.mirFade or 0) > 0 then
      cl.mirFade = max(0, cl.mirFade - dt / 0.3)
      local k = smooth01(cl.mirFade)
      out[1] = { S, cl.sf, 1 - k, mir }
      out[2] = { S, cl.sf, k, not mir }
      local Pm = L.E + toWorld(L, shimRoot(S, cl.sf), not mir) - L.F * CLIMB_BRACED_BACK
      P = P + (Pm - P) * k
    end
    local Fc = cl.freeClip
    if Fc then
      -- hanging free (as he came in): held so; moving along, eased over into the braced hang
      -- (feet on the wall) - and back to hanging free when still
      local wantFree = (dir ~= 0) and 0 or 1
      cl.freeW = cl.freeW + clampN(wantFree - cl.freeW, -dt / 0.6, dt / 0.8)
      local k = smooth01(cl.freeW)
      if k > 0.001 then
        local mir0 = mir
        mir = false
        local Pf = anchored(Fc, Fc.n - 1) - L.F * CLIMB_FREE_BACK
        mir = mir0
        P = P + (Pf - P) * k
        out[1] = { S, cl.sf, 1 - k, mir }
        out[2] = { Fc, Fc.n - 1, k }
        cl.tilt = rad(8) * k
      end
    end
  end
  if cl.phase == 'corner' then
    -- round a corner: the hold on the ledge turned with it, shimmying on
    local cn, S = cl.cn, C.shimmy
    cn.t = cn.t + dt
    local k = smooth01(cn.t / cn.T)
    L.F = unit(cn.F0 * (1 - k) + cn.F1 * k) or cn.F1
    L.E = cn.E0 + (cn.E1 - cn.E0) * k
    L.E.z = cn.E0.z + (cn.top1 - cn.E0.z) * k
    cl.sf = (cl.sf + dt * S.fps) % S.n
    mir = cn.dir < 0
    cl.mir = mir
    P = L.E + toWorld(L, shimRoot(S, cl.sf), mir) - L.F * CLIMB_BRACED_BACK
    out[1] = { S, cl.sf, 1, mir }
    if cn.t >= cn.T then
      L.E, L.F, L.top = cn.E1, cn.F1, cn.top1
      L.h = L.top - (L.floor or (L.top - 2))
      cl.phase, cl.cn, cl.cornerCool = 'hang', nil, 0.5
      return climbUpdate(C, w, 0)
    end
  end
  if cl.phase == 'hop' then
    -- hop across: from the old hold, its sideways stretched to the gap, up / down to the new one
    local Hc, hp = cl.clip, cl.hop
    cl.f = min(Hc.n - 1, cl.f + dt * Hc.fps * cl.rate)
    local q = smooth01(cl.f / (Hc.n - 1))
    local r0, r = rootAt(Hc, 0), rootAt(Hc, cl.f)
    r = vec3(r0.x + (r.x - r0.x) * hp.k, r.y, r.z)
    local L0 = { E = hp.E0, F = hp.F0 }
    P = hp.E0 + toWorld(L0, r, hp.mir) + UP * ((hp.L1.top - hp.top0) * q) - hp.F0 * CLIMB_BRACED_BACK
    out[1] = { Hc, cl.f, 1, hp.mir }
    -- (in the air: the new ledge is his - the hands go to it)
    if cl.f >= Hc.n * 0.5 and cl.L ~= hp.L1 then
      hp.L1.floor = hp.L1.floor or L.floor
      cl.L = hp.L1; L = cl.L
      if L.vid and not cl.ghost then cl.ghost = true; climbGhost(w, true) end
    end
    if cl.f >= Hc.n - 1 then
      cl.L = hp.L1; L = cl.L
      cl.phase, cl.clip, cl.hop, cl.f, cl.sf, cl.mir = 'hang', nil, nil, 0, 0, hp.mir
      cl.upArm, cl.dnArm, cl.crArm = nil, nil, nil
      cl.fromDrop = true
      return climbUpdate(C, w, 0)
    end
  end
  if cl.phase == 'down' then
    -- climbing down off the top, walking backwards: Climbing played backwards, into the braced hang
    local Cc = cl.clip
    cl.f = max(cl.fEnd, cl.f - dt * Cc.fps * cl.rate)
    P = anchored(Cc, cl.f)
    if cl.f > cl.wEnd then
      local g = cl.start + toWorld(L, rootAt(Cc, cl.f) - rootAt(Cc, cl.fs), false)
      P = g + (P - g) * smooth01((cl.fs - cl.f) / max(1, cl.fs - cl.wEnd))
    end
    P = P - L.F * (CLIMB_BRACED_BACK * smooth01((cl.fs - cl.f) / max(1, cl.fs - cl.fEnd)))
    out[1] = { Cc, cl.f, 1 }
    if cl.f <= cl.fEnd then
      cl.phase, cl.f, cl.sf, cl.clip = 'hang', 0, 0, nil
      cl.upArm, cl.dnArm, cl.crArm = nil, nil, nil
      cl.fromDrop = true
      return climbUpdate(C, w, 0)
    end
  end
  if cl.phase == 'wjump' then
    -- kicking off the wall: in place at the ledge till the hands let go, then really off
    local Wc = cl.clip
    cl.f = min(Wc.n - 1, cl.f + dt * Wc.fps * cl.rate)
    P = anchored(Wc, cl.f) - L.F * CLIMB_BRACED_BACK
    out[1] = { Wc, cl.f, 1 }
    if cl.f >= (Wc.release or 14) then return climbWallJump(C, w, cl, out) end
  end
  if cl.phase == 'settle' then
    -- standing up where he is, the walker under him; then the walker's his again
    cl.st = cl.st + dt
    local up = w.U or UP
    -- (standing on the top - or the ground, dropped down: the ground ray doesn't see vehicles)
    local onTop = cl.endP.z > L.top
    -- (up on top: a short step in from the edge, so the walker stands well on it)
    local inn = 0
    if onTop then inn = max(0, 0.75 - (cl.endP - L.E):dot(L.F)) end
    if onTop and cl.topDepth then inn = min(inn, max(0, cl.topDepth - 0.3 - (cl.endP - L.E):dot(L.F))) end   -- (not off a short top's far side)
    if onTop and not cl.standTop then
      -- (a vehicle / prop: its real top where he'll stand - not quite the edge's height everywhere)
      cl.standTop = L.top
      if L.vid then
        local nt = vehTopNear(L.vid, cl.endP + L.F * inn, 0.3)
        if nt and abs(nt - L.top) < 0.4 then cl.standTop = nt end
      end
    end
    local topZ = cl.standTop or L.top
    local stand = vec3(0, 0, (onTop and topZ or (L.floor or (w.refPos.z + (cl.gOff or WALK_GROUND)))) + (C.standH or 0.95))
    local s = smooth01(cl.st / 0.3)
    stand = vec3(cl.endP.x, cl.endP.y, stand.z) + L.F * inn
    P = cl.endP + (stand - cl.endP) * s
    out[1] = { cl.clip, cl.clip.n - 1, 1 - s }
    out[2] = { C.idle, (w.idleT or 0) * C.idle.fps, s }
    local near = w.climbWant and (w.refPos - w.climbWant):length() < 0.12
    -- (clear of it, not a few cm in: the ball's real bottom, as measured)
    if onTop and near then near = (w.refPos.z + (cl.gOff or WALK_GROUND)) >= topZ + 0.01 end
    -- (done once he's standing - the walker brought the rest of the way by its own pace, not waited on)
    if s >= 1 and (near or cl.st > 0.6 or onTop) then return climbFinish(C, w, cl, out) end
  end
  L = cl.L
  local fg = cl.fromGrab
  if fg and fg.P and (cl.phase == 'hang' or cl.phase == 'f2b') then
    fg.t = fg.t + dt
    local k = smooth01(fg.t / GRAB_TO_HANG_T)
    if k >= 1 then cl.fromGrab = nil
    else
      for _, e in ipairs(out) do e[3] = e[3] * k end
      out[#out + 1] = { fg.clip, fg.f, 1 - k, fg.mir }
      P = fg.P + (P - fg.P) * k
    end
  elseif fg and cl.phase ~= 'grab' then cl.fromGrab = nil end
  w.climbRoot = P
  -- (the body tipped back about the hands at the edge: the pose code turns it; swinging on one hand:
  -- side to side about that hand too)
  local tilts = nil
  if abs(cl.tilt or 0) > 1e-3 then tilts = { { angle = cl.tilt, axis = UP:cross(L.F), pivot = L.E - UP * 0.12 } } end
  w.climbTilt = tilts and { angle = tilts[1].angle, axis = tilts[1].axis, pivot = tilts[1].pivot, list = tilts } or nil
  -- where the walker should be: under his hips (feet below them); while its ball is below the
  -- ledge top, held back from the face (never into the wall / ledge); never below the ground
  -- (from the hips with their bob smoothed out - the camera rides on the walker: hanging and
  -- shimmying it holds still, climbing it rises evenly)
  local Pw = P
  if (cl.phase == 'hang' or cl.phase == 'corner') and C.shimmy then Pw = L.E + toWorld(L, shimRoot(C.shimmy, 0), false) end
  cl.Ps = cl.Ps or Pw
  -- (only a little: the camera has its own easing; more here and the walker trails the body)
  local kv = min(1, dt / (cl.ghost and 0.06 or 0.1))
  local kh = min(1, dt / (cl.ghost and 0.04 or 0.06))
  if cl.phase == 'up' or cl.phase == 'settle' then kv, kh = 1, 1 end
  cl.Ps = vec3(cl.Ps.x + (Pw.x - cl.Ps.x) * kh, cl.Ps.y + (Pw.y - cl.Ps.y) * kh, cl.Ps.z + (Pw.z - cl.Ps.z) * kv)
  local gOff = cl.gOff or WALK_GROUND                                 -- (ref node -> bottom of the ball, as measured)
  local want = cl.Ps + UP * (-(C.standH or 0.95) - gOff)
  local over = (P - L.E):dot(L.F) > 0.1 and P.z > L.top                -- (his hips over the top: crouched up there)
  local topZ = cl.standTop or L.top
  if cl.ghost then
    -- through the vehicle with the body; standing on its top at the end
    if over then want.z = max(want.z, topZ + 0.05 - gOff) end
    -- (below the top - hanging, dropping, back down on the ground: the ball kept out of its side,
    -- so it's never left inside it when it's solid again)
    local goingUp = cl.phase == 'up' or (cl.phase == 'settle' and cl.endP and cl.endP.z > L.top)
    if not over and not goingUp then
      local need = (cl.ballR or 0.37) + 0.08
      local back = (want - L.E):dot(L.F * -1)
      if back < need then want = want - L.F * (need - back) end
    end
    if L.floor and want.z + gOff < L.floor then want.z = L.floor - gOff end
    w.climbWant = want
    local by = 0
    if w.L and w.B then by = atan2(L.F:dot(w.L), -L.F:dot(w.B)) end
    return out, by
  end
  -- (in over the top, the ball well inside the edge: set down just above it - not dropped 15 cm)
  local clearZ = CLIMB_CLEAR
  -- (its centre 0.2 m in past the edge, it clears the corner sitting just above the top)
  if (cl.phase == 'settle' or cl.phase == 'up') and (w.refPos - L.E):dot(L.F) > 0.2 then clearZ = 0.03 end
  if over then want.z = max(want.z, topZ + clearZ - gOff) end
  -- climbing up: the walker's ball goes up ahead of the body, evenly, to clear the top by the
  -- time he gets there (it's then only moved over)
  if cl.phase == 'up' or (cl.phase == 'settle' and cl.endP and cl.endP.z > L.top) then
    cl.b0 = cl.b0 or (w.refPos.z + gOff)
    local q = 1
    if cl.phase == 'up' then q = clampN((cl.f - cl.fs) / max(1, (cl.clip.n - 1 - cl.fs) * 0.7), 0, 1) end
    local b = cl.b0 + (L.top + clearZ - cl.b0) * smooth01(q)
    want.z = max(want.z, b - gOff)
  end
  if cl.phase == 'down' then
    -- (going down backwards: the ball out over the edge first, along the top, then down)
    local need = (cl.ballR or 0.37) + 0.05
    if (w.refPos - L.E):dot(L.F * -1) < need then
      want.z = max(want.z, L.top + CLIMB_CLEAR - gOff)
      local back = (want - L.E):dot(L.F * -1)
      if back < need + 0.15 then want = want - L.F * (need + 0.15 - back) end
    end
  end
  if not over and want.z + gOff < L.top + CLIMB_CLEAR then
    local back = (want - L.E):dot(L.F * -1)
    if back < (cl.back or CLIMB_BACK) then want = want - L.F * ((cl.back or CLIMB_BACK) - back) end
  end
  if L.floor and want.z + gOff < L.floor then want.z = L.floor - gOff end
  w.climbWant = want
  -- the body faces the wall
  local by = 0
  if w.L and w.B then by = atan2(L.F:dot(w.L), -L.F:dot(w.B)) end
  return out, by
end


-------------------------------------------------------------------------------
-- Sprint to wall (automatic) and the wall run
-------------------------------------------------------------------------------
-- a ray against the static world and the vehicles / props (their boxes): the distance to the
-- nearest hit, or nil
-- a ray against a vehicle's / prop's real shape: its collision triangles where its nodes are now
-- (the distance to the first hit, nil for a miss - or false: no triangles to go by, use its box)
local vehTris, vehPos = {}, {}
-- (how many vehicles' are kept - read in the 'piled up' line - and dropped with the vehicle)
function climbCacheCounts()
  local a, b, c = 0, 0, 0
  for k in pairs(vehNodes) do a = a + 1 end
  for k in pairs(vehTris) do if k > 0 then b = b + 1 end end
  for k in pairs(vehPos) do c = c + 1 end
  return string.format('cars\' nodes kept for %d, their triangles for %d, their node positions for %d', a, b, c)
end
function climbCacheForget(vid)
  vehNodes[vid], vehTris[vid], vehTris[-vid], vehPos[vid] = nil, nil, nil, nil
end
MESHRAY_GRID = true                      -- (false: every triangle tested, as before)
MESHRAY_CELL = 0.4                       -- a vehicle's triangles sorted into cells this big (m): a ray only tests the cells it passes
-- the triangles of a vehicle, sorted into a grid in its own frame (built once): the rest
-- positions of its nodes, its ref / left / back nodes to find that frame again where it is now
local function meshGrid(vid, vd, tris)
  local nodes = vd.vdata.nodes
  local rn = vd.vdata.refNodes and vd.vdata.refNodes[0]
  if not (nodes and rn and rn.ref and rn.left and rn.back) then return nil end
  local function rest(id) local n = nodes[id]; local p = n and n.pos; if p then return vec3(p.x, p.y, p.z) end end
  local r0, l0, b0 = rest(rn.ref), rest(rn.left), rest(rn.back)
  if not (r0 and l0 and b0) then return nil end
  local L0, B0, U0 = basisFrom(r0, l0, b0)
  if not (L0 and B0 and U0) then return nil end
  local lx, ly, lz = {}, {}, {}
  local mnx, mny, mnz, mxx, mxy, mxz = 1e9, 1e9, 1e9, -1e9, -1e9, -1e9
  for i = 1, #tris do
    local id = tris[i]
    if not lx[id] then
      local p = rest(id)
      if not p then return nil end
      local q = p - r0
      lx[id], ly[id], lz[id] = q:dot(L0), q:dot(B0), q:dot(U0)
      mnx, mny, mnz = min(mnx, lx[id]), min(mny, ly[id]), min(mnz, lz[id])
      mxx, mxy, mxz = max(mxx, lx[id]), max(mxy, ly[id]), max(mxz, lz[id])
    end
  end
  local C, pad = MESHRAY_CELL, 0.1                                -- (a little room: bodywork that's bent a bit)
  mnx, mny, mnz, mxx, mxy, mxz = mnx - pad, mny - pad, mnz - pad, mxx + pad, mxy + pad, mxz + pad
  local nx, ny, nz = max(1, math.ceil((mxx - mnx) / C)), max(1, math.ceil((mxy - mny) / C)), max(1, math.ceil((mxz - mnz) / C))
  local cells = {}
  for i = 1, #tris, 3 do
    local a, b, c = tris[i], tris[i + 1], tris[i + 2]
    local x0 = floor((min(lx[a], lx[b], lx[c]) - pad - mnx) / C)
    local x1 = floor((max(lx[a], lx[b], lx[c]) + pad - mnx) / C)
    local y0 = floor((min(ly[a], ly[b], ly[c]) - pad - mny) / C)
    local y1 = floor((max(ly[a], ly[b], ly[c]) + pad - mny) / C)
    local z0 = floor((min(lz[a], lz[b], lz[c]) - pad - mnz) / C)
    local z1 = floor((max(lz[a], lz[b], lz[c]) + pad - mnz) / C)
    for ix = max(0, x0), min(nx - 1, x1) do
      for iy = max(0, y0), min(ny - 1, y1) do
        for iz = max(0, z0), min(nz - 1, z1) do
          local k = ix + nx * (iy + ny * iz)
          local cl = cells[k]
          if not cl then cl = {}; cells[k] = cl end
          cl[#cl + 1] = i
        end
      end
    end
  end
  return { ref = rn.ref, left = rn.left, back = rn.back, mn = { mnx, mny, mnz }, n = { nx, ny, nz }, cells = cells, seen = {}, stamp = 0 }
end
function vehMeshRay(vid, o, d, len)
  local okM, res = pcall(function()
    local tris = vehTris[vid]
    -- (rebuilt if it's become another vehicle under the same id)
    local v0 = scenetree.findObjectById(vid)
    local stamp = v0 and v0.getJBeamFilename and v0:getJBeamFilename() or ''
    if tris ~= nil and vehTris[-vid] ~= stamp then tris = nil end
    vehTris[-vid] = stamp
    if tris == nil then
      tris = {}
      local vd = core_vehicle_manager.getVehicleData(vid)
      for _, t in pairs(vd and vd.vdata and vd.vdata.triangles or {}) do
        if t.id1 and t.id2 and t.id3 and t.id1 ~= t.id2 and t.id1 ~= t.id3 and t.id2 ~= t.id3 and t.triangleType ~= 2 then
          tris[#tris + 1] = t.id1; tris[#tris + 1] = t.id2; tris[#tris + 1] = t.id3
        end
      end
      if #tris < 12 then tris = false
      else
        local okG, g = pcall(meshGrid, vid, vd, tris)
        tris.grid = okG and g or nil
      end
      vehTris[vid] = tris
    end
    if not tris then return false end
    local v = scenetree.findObjectById(vid)
    if not v then return false end
    -- (its nodes where they are this frame - read once, however many rays)
    local now = os.clock()
    local pc = vehPos[vid]
    if not pc or now - pc.t > 0.01 then pc = { t = now, x = {}, y = {}, z = {} }; vehPos[vid] = pc end
    local vx, vy, vz = v:getPositionXYZ()
    local PX, PY, PZ = pc.x, pc.y, pc.z
    local ox, oy, oz = o.x - vx, o.y - vy, o.z - vz
    local dx, dy, dz = d.x, d.y, d.z
    local best
    local bnx, bny, bnz = 0, 0, 1
    local bta, btb, btc
    local function node(a) if not PX[a] then PX[a], PY[a], PZ[a] = v:getNodePositionXYZ(a) end end
    local function test(i)
      local a, b, c = tris[i], tris[i + 1], tris[i + 2]
      node(a); node(b); node(c)
      -- (Moller-Trumbore, either side)
      local e1x, e1y, e1z = PX[b] - PX[a], PY[b] - PY[a], PZ[b] - PZ[a]
      local e2x, e2y, e2z = PX[c] - PX[a], PY[c] - PY[a], PZ[c] - PZ[a]
      local px, py, pz = dy * e2z - dz * e2y, dz * e2x - dx * e2z, dx * e2y - dy * e2x
      local det = e1x * px + e1y * py + e1z * pz
      if det > 1e-9 or det < -1e-9 then
        local inv = 1 / det
        local tx, ty, tz = ox - PX[a], oy - PY[a], oz - PZ[a]
        local u = (tx * px + ty * py + tz * pz) * inv
        if u >= 0 and u <= 1 then
          local qx, qy, qz = ty * e1z - tz * e1y, tz * e1x - tx * e1z, tx * e1y - ty * e1x
          local vv = (dx * qx + dy * qy + dz * qz) * inv
          if vv >= 0 and u + vv <= 1 then
            local t = (e2x * qx + e2y * qy + e2z * qz) * inv
            if t > 1e-3 and t <= len and (not best or t < best) then
              best = t
              bta, btb, btc = a, b, c
              -- (the face's normal, turned against the ray: vehMeshRayN after the call)
              local nx, ny, nz = e1y * e2z - e1z * e2y, e1z * e2x - e1x * e2z, e1x * e2y - e1y * e2x
              if nx * dx + ny * dy + nz * dz > 0 then nx, ny, nz = -nx, -ny, -nz end
              local nl = math.sqrt(nx * nx + ny * ny + nz * nz)
              if nl > 1e-12 then bnx, bny, bnz = nx / nl, ny / nl, nz / nl end
            end
          end
        end
      end
    end
    local g = MESHRAY_GRID ~= false and tris.grid
    local function done() vehMeshRayN = vec3(bnx, bny, bnz); vehMeshRayTri = bta and { bta, btb, btc } or nil; return best end
    if not g then
      for i = 1, #tris, 3 do test(i) end
      return done()
    end
    -- the ray in the vehicle's own frame (where its ref / left / back nodes are now), then cell by
    -- cell along it (3D DDA): only the triangles in the cells it passes, nearest first
    node(g.ref); node(g.left); node(g.back)
    local r = vec3(PX[g.ref], PY[g.ref], PZ[g.ref])
    local L, B, U = basisFrom(r, vec3(PX[g.left], PY[g.left], PZ[g.left]), vec3(PX[g.back], PY[g.back], PZ[g.back]))
    if not (L and B and U) then for i = 1, #tris, 3 do test(i) end; return done() end
    local q = vec3(ox, oy, oz) - r
    local C = MESHRAY_CELL
    local P0 = { q:dot(L) - g.mn[1], q:dot(B) - g.mn[2], q:dot(U) - g.mn[3] }
    local D = { d:dot(L), d:dot(B), (d:dot(U)) }
    -- (clipped to the grid's box)
    local t0, t1 = 0, len
    for k = 1, 3 do
      local ext = g.n[k] * C
      if abs(D[k]) < 1e-9 then
        if P0[k] < 0 or P0[k] > ext then return nil end
      else
        local a, b = (0 - P0[k]) / D[k], (ext - P0[k]) / D[k]
        if a > b then a, b = b, a end
        t0, t1 = max(t0, a), min(t1, b)
        if t0 > t1 then return nil end
      end
    end
    local cellI, step, tMax, tDelta = {}, {}, {}, {}
    for k = 1, 3 do
      local p = P0[k] + D[k] * (t0 + 1e-6)
      cellI[k] = min(g.n[k] - 1, max(0, floor(p / C)))
      if D[k] > 1e-9 then step[k] = 1; tMax[k] = t0 + ((cellI[k] + 1) * C - p) / D[k]; tDelta[k] = C / D[k]
      elseif D[k] < -1e-9 then step[k] = -1; tMax[k] = t0 + (cellI[k] * C - p) / D[k]; tDelta[k] = -C / D[k]
      else step[k] = 0; tMax[k] = 1e18; tDelta[k] = 1e18 end
    end
    g.stamp = g.stamp + 1
    local seen, st = g.seen, g.stamp
    local nx, ny = g.n[1], g.n[2]
    local tCell = t0
    for _ = 1, g.n[1] + g.n[2] + g.n[3] + 3 do
      local cl = g.cells[cellI[1] + nx * (cellI[2] + ny * cellI[3])]
      if cl then
        for j = 1, #cl do
          local i = cl[j]
          if seen[i] ~= st then seen[i] = st; test(i) end
        end
      end
      -- (the next cell)
      local k = (tMax[1] < tMax[2]) and ((tMax[1] < tMax[3]) and 1 or 3) or ((tMax[2] < tMax[3]) and 2 or 3)
      tCell = tMax[k]
      if best and best <= tCell then break end                        -- (a hit before this cell ends: nothing nearer further on)
      if tCell > t1 then break end
      cellI[k] = cellI[k] + step[k]
      if cellI[k] < 0 or cellI[k] >= g.n[k] then break end
      tMax[k] = tMax[k] + tDelta[k]
    end
    return done()
  end)
  if not okM then return false end
  return res
end

-- every vehicle's box this frame, worked out once however many rays are cast
local boxCache = { f = -1, list = {} }
-- cars, trucks, trailers are never climbed, vaulted, mantled or grabbed - props
-- (barriers, armco, walls, crates, containers...) are. By the model's own type (its info.json)
local climbableCache = {}
function climbVehOk(v)
  local okI, id = pcall(function() return v:getId() end)
  if not okI then return false end
  local c = climbableCache[id]
  if c ~= nil then return c end
  c = false
  pcall(function()
    local jb = v:getJBeamFilename()
    local m = core_vehicles and core_vehicles.getModel and core_vehicles.getModel(jb)
    local ty = m and m.model and (m.model.Type or m.model.type)
    c = (ty == 'Prop' or ty == 'prop')
  end)
  climbableCache[id] = c
  return c
end
function climbVehForget(id) climbableCache[id] = nil end
CLIMB_BOX_RANGE = 15                     -- vehicles / props further than this from the walker aren't looked at (m)
local function vehBoxes()
  local fr = frameNo or -2
  if fr == boxCache.f and fr >= 0 then return boxCache.list end
  local list = {}
  local okV, vehs = pcall(function() return getAllVehicles and getAllVehicles() or {} end)
  -- (near the player's walker only - every vehicle's box every frame was a cost with traffic about)
  local me = {}
  pcall(function()
    for _, pl in ipairs(darsPlayers()) do
      local pv = darsPlayerVeh(pl)
      if pv then local ok, p = pcall(function() return vec3(pv:getPosition()) end); if ok and p then me[#me + 1] = p end end
    end
  end)
  for _, v in ipairs(okV and vehs or {}) do
    local near = true
    if #me > 0 then
      near = false
      pcall(function()
        local x, y, z = v:getPositionXYZ()
        for i = 1, #me do
          local dx, dy, dz = x - me[i].x, y - me[i].y, z - me[i].z
          if dx * dx + dy * dy + dz * dz < CLIMB_BOX_RANGE * CLIMB_BOX_RANGE then near = true; break end
        end
      end)
    end
    local okB, id, c, ax, ex = false
    if near and climbVehOk(v) then okB, id, c, ax, ex = pcall(function()
      local bb = vehOOBB(v); local e = vec3(bb:getHalfExtents())
      return v:getId(), vec3(bb:getCenter()), { vec3(bb:getAxis(0)), vec3(bb:getAxis(1)), (vec3(bb:getAxis(2))) }, { e.x, e.y, e.z }
    end) end
    if okB and id then list[#list + 1] = { id = id, c = c, ax = ax, ex = ex, r = ex[1] + ex[2] + ex[3] } end
  end
  boxCache.f, boxCache.list = fr, list
  return list
end

local rayBoxVid                          -- (the vehicle the last rayBox hit, nil: the static world)
local function rayBox(o, d, len, selfId)
  local best = ray(o, d, len)
  rayBoxVid = nil
  for _, bx in ipairs(vehBoxes()) do
    local id, c, ax, ex = bx.id, bx.c, bx.ax, bx.ex
    if id ~= selfId and (c - o):length() < len + bx.r then
      local t0, t1, ok = 0, len, true
      for i = 1, 3 do
        local p, q = (o - c):dot(ax[i]), d:dot(ax[i])
        if abs(q) < 1e-9 then
          if abs(p) > ex[i] then ok = false; break end
        else
          local a, b = (-ex[i] - p) / q, (ex[i] - p) / q
          if a > b then a, b = b, a end
          t0, t1 = max(t0, a), min(t1, b)
          if t0 > t1 then ok = false; break end
        end
      end
      if ok and t1 >= max(t0, 0) then
        -- (through its box: its real shape - a car's bonnet lower than its roof, under it, round it)
        local tm = vehMeshRay(id, o, d, len)
        if tm == false then
          if t0 > 1e-3 and (not best or t0 < best) then best = t0; rayBoxVid = id end
        elseif tm and (not best or tm < best) then best = tm; rayBoxVid = id end
      end
    end
  end
  return best
end

-- sprinting straight at a wall, forward only (no side key), looking up at it (camera pitched up
-- ~15 deg or more), its ledge up to ~2.3 m: he runs up it on his own (Sprint To Wall Climb)
CLIMB_AUTO_SPEED = 3.0                   -- sprinting (the walker's run is ~3.4, its sprint ~5)
CLIMB_AUTO_PITCH = -90                   -- camera pitched up at least this (deg) - (-90: anywhere - running straight at a wall is enough)
function climbAutoTry(w, C, spd)
  if w.climb or w.ko or w.jump or w.inAir or (w.air or 0) > 0 or w.react or w.slide or w.tc then return false end
  if (w.clock or 0) - (w.divePending or -9) < 0.25 then return false end         -- (a dive over it is coming)
  if cfg and cfg.walkClimb == false then return false end
  if spd < CLIMB_AUTO_SPEED or abs(w.dirA or 0) > rad(35) then return false end
  local inp = walkerInput[w.vid]
  if not inp or inp.y < 0.5 or abs(inp.x) > 0.3 then return false end
  if (w.camPitch or 0) < rad(CLIMB_AUTO_PITCH) or (w.clock or 0) - (w.camT or -1) > 0.5 then return false end
  w.autoT = (w.autoT or 0) + 1
  if w.autoT % 2 ~= 0 then return false end
  local feet, F = feetAndFacing(w)
  if not feet or not F then return false end
  if climbOnSlope(w, feet, F) then return false end
  local L = climbProbe(w, false, CLIMB_RUNUP_MAX)
  -- (its real height: the ground the game's ray finds is ~0.2 m above where the ball touches)
  local bias = (w.footOff and w.ballStand) and clampN(w.footOff - w.ballStand, 0, 0.35) or 0
  if L and L.h + bias < 1.3 then return false end
  if not L then
    -- (no ledge in reach - too high, or none: he runs up the wall all the same; jump near its
    -- top for the second kick, and he grabs whatever edge is in reach then)
    local hips = hipsNow(w)
    return climbWallUpTry(w, C, hips, spd)
  end
  -- (head on: the face square to where he runs, within ~35 deg - two rays either side)
  local Lw = UP:cross(F)
  local t1 = rayBox(feet + UP * 0.35 + Lw * 0.3, F, L.d + 1.0, w.vid)
  local t2 = rayBox(feet + UP * 0.35 - Lw * 0.3, F, L.d + 1.0, w.vid)
  if not (t1 and t2) or abs(t1 - t2) > 0.6 * math.tan(rad(35)) then return false end
  local hips = hipsNow(w)
  local back = hips and (hips - L.E):dot(L.F * -1) or L.d
  if back > 1.4 + spd * 0.08 then return false end
  return climbTry(w, C, false, true)
end

-- a wall alongside (left or right) as he runs, near parallel: { side (+1 left), T (along it, his
-- way), N (out of it, toward him), dist (hips to it), W (a point on it), vid } - or nil
local function sideWall(w, feet, F, onlySide, maxAng, maxDist, hiZ)
  local Lw = UP:cross(F)
  local best
  for _, s in ipairs(onlySide and { onlySide } or { 1, -1 }) do
    local dir = Lw * s
    local o0, o1 = feet + UP * 1.0, feet + UP * 1.0 + F * 0.9
    local a = rayBox(o0, dir, 1.6, w.vid)
    local b = rayBox(o1, dir, 1.6, w.vid)
    -- (the wall carries on ahead, and it's high enough to run on)
    local c = rayBox(feet + UP * 1.0 + F * 1.8, dir, 2.2, w.vid)
    local hi = rayBox(feet + UP * (hiZ or 1.9) + F * 0.9, dir, 2.0, w.vid)
    if a and b and c and hi then
      local p0, p1 = o0 + dir * a, o1 + dir * b
      local T = unit(hz(p1 - p0))
      if T and T:dot(F) > math.cos(rad(maxAng or 35)) then
        local N = unit(hz(UP:cross(T)))
        if N:dot(dir) > 0 then N = N * -1 end
        local dist = (feet + UP * 1.0 - p0):dot(N)
        if dist > 0.15 and dist < (maxDist or 1.4) and (not best or dist < best.dist) then
          best = { side = s, T = T, N = N, dist = dist, W = p0 }
        end
      end
    end
  end
  return best
end

-- jump key running (or sprinting) along a wall: the wall run - up and along it a few steps, and off
CLIMB_WR_MIN_SPEED = 2.6
CLIMB_WR_FACING_MAX = 45                 -- in the air: a wall the camera looks into within this (deg) is grabbed, never chained into a wall run
CLIMB_WR_KICK_AIM = 0.6                  -- jumping off a wall run: how far the kick's way turns toward the camera (0 - 1)
CLIMB_WR_LIFT = 1.6                      -- the wall run goes this many times as high as the clip (~1.1 m up)
function climbWallRunTry(w, C, opt)
  local R = C and C.wrun
  opt = opt or {}
  if not (R and R.root) or w.climb or w.ko then return false end
  if not opt.air and (w.jump or w.inAir or (w.air or 0) > 0) then return false end
  if cfg and cfg.walkClimb == false then return false end
  local spd = max(w.v and w.v:length() or 0, w.spdPeak or 0)
  if spd ~= spd then return false end
  spd = min(spd, 7)                                                  -- (a sprint at most)
  if spd < (opt.minSpd or CLIMB_WR_MIN_SPEED) then return false end
  local feet = w.refPos + (w.U or UP) * ((w.onThing or opt.air) and (w.footOff or WALK_GROUND) or (w.groundZ or WALK_GROUND))
  local F = opt.F or unit(hz(w.L * w.v.x + w.B * w.v.y))
  if not F then return false end
  local wl = sideWall(w, feet, F, opt.side, opt.maxAng, opt.maxDist, opt.air and 1.05 or nil)
  if not wl then return false end
  -- (in the air, back to back: not the same wall straight after leaving it)
  local lw = w.leftWall
  if opt.air and lw and (w.clock or 0) - lw.t < 0.8 and wl.N:dot(lw.N) > 0.9 and abs(wl.W:dot(lw.N) - lw.d) < 0.4 then return false end
  -- (in the air, looking into it: a ledge in reach on it - its top within grabbing - is to be grabbed, not
  -- run along (its face at an angle to the way he flies looked like a wall alongside). A wall with no top
  -- in reach: wall run to wall run, as ever)
  if opt.air and w.camFwd then
    local cf = unit(hz(w.camFwd))
    if cf and cf:dot(wl.N * -1) > math.cos(rad(CLIMB_WR_FACING_MAX)) then
      local saved = w.aimGrab
      w.aimGrab = w.aimGrab or { t = 0 }
      local okL, L = pcall(climbProbe, w, true)
      w.aimGrab = saved
      if okL and L and climbHangable(L, w.vid) then return false end
    end
  end
  local start = hipsNow(w)
  if not start then return false end
  local S = vec3(start.x, start.y, feet.z)
  local cl = { phase = 'wrun', clip = R, f = 0, rate = 1.0, t = 0, start = start, direct = true, fast = 9.0,
               wr = { S = S, T = wl.T, N = wl.N, W = wl.W, d0 = (start - wl.W):dot(wl.N), mir = wl.side ~= (R.side or 1), spd = spd },
               L = { E = S, F = wl.T, top = feet.z, h = 0, floor = feet.z } }
  local bOff, bR = walkerBall(w)
  cl.gOff = climbBallOff(w, bOff)
  cl.ballR = bR
  w.climb = cl
  climbCancelGameJump(w)
  climbHoldBall(w)
  w.jump, w.tc, w.landC, w.stopC, w.slide = nil, nil, nil, nil, nil
  w.unfreezeAt = nil
  botFreeze(w, true)
  log('I', logTag, string.format('Wall run (wall %.2f m to his %s, %.1f m/s)', wl.dist, wl.side > 0 and 'left' or 'right', spd))
  return true
end

-- the hips during the run: along the wall at his speed, out to / off the wall as the clip goes
local function wallRunHips(cl, f)
  local R, wr = cl.clip, cl.wr
  local r = rootAt(R, f)
  local k = clampN(wr.spd / ((-R.root[#R.root][2]) / ((R.n - 1) / (R.fps * cl.rate))), 1.0, 1.7)
  local toward = r.x * (R.side or 1)                                -- (toward the wall, in the clip)
  -- (eased over the first steps from where he is to as far from it as the clip has it)
  local shift = (wr.d0 - (R.wallX or 0.7)) * smooth01(f / ((R.takeoff or 1) + 6))
  -- (up the wall higher than the clip: its rise above where he starts scaled up)
  local z0 = R.root[1][3]
  -- (wr.a0: how far along the clip had him when this stretch of wall began - a corner taken starts a new one)
  return wr.S + wr.T * (-r.y * k - (wr.a0 or 0)) - wr.N * (toward + shift) + UP * (z0 + (r.z - z0) * CLIMB_WR_LIFT)
end

-- RUNNING ROUND A CORNER (the wall run): a wall ahead across his way (an inside corner) - he turns with it on
-- to that wall, running on along it (the same side); the wall he's on bending away / curving - he follows it;
-- the wall ending, or something ahead he can't turn on to (a pillar, a wall turning back) - off the wall there,
-- not through it. Each turn: a new stretch of wall from where he is, eased across over CLIMB_WR_TURN_T
CLIMB_WR_CORNER = true
CLIMB_WR_TURN_MIN = 12                   -- a bend smaller than this (deg): not turned for
CLIMB_WR_TURN_MAX = 110                  -- a turn bigger than this (deg): off the wall instead
CLIMB_WR_TURN_T = 0.18                   -- the turn eased across over (s)
CLIMB_WR_LOOK = 0.25                     -- the wall ahead looked for this far past where he'd turn (+ his speed x 0.1 s)
-- the face of a wall hit by two rays along D, from o and from o + side (its run: from the first hit to the second)
local function faceAlong(o, D, side, len, vid)
  local t1 = rayBox(o, D, len, vid)
  local t2 = rayBox(o + side, D, len + 0.8, vid)
  if not (t1 and t2) then return nil end
  local p1, p2 = o + D * t1, o + side + D * t2
  local T = unit(hz(p2 - p1))
  if not T then return nil end
  return { t = t1, p = p1, T = T }
end
-- a new stretch of wall from the hips' place now (P): same distance out, along T2, out of it N2
local function wallRunTurn(cl, P, f, T2, N2, W2, why)
  local wr = cl.wr
  local R = cl.clip
  local r = rootAt(R, f)
  local k = clampN(wr.spd / ((-R.root[#R.root][2]) / ((R.n - 1) / (R.fps * cl.rate))), 1.0, 1.7)
  local toward = r.x * (R.side or 1)
  local shift = (wr.d0 - (R.wallX or 0.7)) * smooth01(f / ((R.takeoff or 1) + 6))
  local z0 = R.root[1][3]
  local zt = z0 + (r.z - z0) * CLIMB_WR_LIFT
  local ang = math.deg(math.acos(clampN(wr.T:dot(T2), -1, 1)))
  cl.turn = { from = { S = wr.S, T = wr.T, N = wr.N, a0 = wr.a0 }, t = 0 }
  wr.a0 = -r.y * k
  wr.S = P - UP * zt + N2 * (toward + shift)
  wr.T, wr.N, wr.W = T2, N2, W2
  cl.turns = (cl.turns or 0) + 1
  log('I', logTag, string.format('Wall run: %s - turned %.0f deg on to it', why, ang))
end

-- jumping off a wall run: a ledge where the camera looks (within CLIMB_WR_KICK_RANGE, its top no more than
-- ~3 m above his feet) - the kick turned toward it. Nothing there (the next wall to run on, open ground):
-- the kick as ever, out along the wall - wall run to wall run
CLIMB_WR_KICK_RANGE = 6.0
function wallRunLedgeAhead(w, P, cf)
  if not (climbRayHit and climbFloorAt) then return false end
  local p = w.camPitch or 0
  local d = cf * cos(p) + UP * sin(p)
  local t
  for _, dz in ipairs({ 0, 0.15, -0.15, 0.3 }) do
    local d2 = dz == 0 and d or unit(d + UP * dz)
    if d2 then t = climbRayHit(P, d2, CLIMB_WR_KICK_RANGE, w.vid) end
    if t then d = d2; break end
  end
  if not t then return false end
  local hp = P + d * t
  local top = climbFloorAt(hp + cf * 0.2 + UP * 1.2, w.vid)
  if not top or top < hp.z - 0.3 or top > hp.z + 1.3 then return false end
  local feetZ = P.z - 1.0
  if top - feetZ > 3.0 or top - feetZ < -1.5 then return false end
  log('I', logTag, string.format('Wall run: a ledge where you look, %.1f m off, %+.2f m up - kicking toward it', t, top - feetZ))
  return true
end
function climbWallRunUpdate(C, w, cl, dt, jumpKey)
  local R, wr = cl.clip, cl.wr
  local f0 = cl.f
  cl.f = min(R.n - 1, cl.f + dt * R.fps * cl.rate)
  local P = wallRunHips(cl, cl.f)
  local blocked
  if CLIMB_WR_CORNER and cl.f > 1 then
    -- (where he is against the wall now; how far out from it he runs)
    local dW = max(0.3, (P - wr.W):dot(wr.N))
    -- a wall ahead across his way: an inside corner
    local look = dW + CLIMB_WR_LOOK + wr.spd * 0.1
    local A = faceAlong(P, wr.T, wr.N * 0.35, look, w.vid)
    if A and A.t <= dW + wr.spd * 0.06 then
      -- (its run away from the wall he's on - the way he'd go on along it; out of it toward him)
      local T2 = A.T
      if T2:dot(wr.N) < 0 then T2 = T2 * -1 end
      local N2 = unit(hz(UP:cross(T2)))
      if N2 and N2:dot(wr.T) > 0 then N2 = N2 * -1 end
      local ang = math.deg(math.acos(clampN(wr.T:dot(T2), -1, 1)))
      -- (high enough to run on: hit at his head's height too)
      local hi = rayBox(P + UP * 0.7, wr.T, look + 0.3, w.vid)
      if N2 and hi and ang >= CLIMB_WR_TURN_MIN and ang <= CLIMB_WR_TURN_MAX then
        wallRunTurn(cl, P, cl.f, T2, N2, A.p, 'a corner')
      elseif ang > CLIMB_WR_TURN_MIN then
        blocked = string.format('a wall ahead he can\'t turn on to (%.0f deg)', ang)
      end
    elseif not A then
      local t1 = rayBox(P, wr.T, dW + wr.spd * 0.06, w.vid)
      if t1 then blocked = 'something ahead (too narrow to run on)' end
    end
    -- the wall he's on, a little ahead: bending away / curving - followed; gone - off the wall
    if not blocked and not (cl.turn and cl.turn.t < CLIMB_WR_TURN_T) then
      cl.sideN = (cl.sideN or 0) + 1
      if cl.sideN % 2 == 0 then
        local ahead = 0.35 + wr.spd * 0.06
        local o = P + wr.T * ahead
        local S2 = faceAlong(o, wr.N * -1, wr.T * 0.3, dW + 0.7, w.vid)
        if S2 then
          cl.wallGone = 0
          local T2 = S2.T
          if T2:dot(wr.T) < 0 then T2 = T2 * -1 end
          local ang = math.deg(math.acos(clampN(wr.T:dot(T2), -1, 1)))
          if ang >= CLIMB_WR_TURN_MIN and ang <= 60 then
            local N2 = unit(hz(UP:cross(T2)))
            if N2 and N2:dot(wr.N) < 0 then N2 = N2 * -1 end
            if N2 then wallRunTurn(cl, P, cl.f, T2, N2, S2.p, 'the wall bending') end
          end
        elseif rayBox(P + wr.T * 0.15, wr.N * -1, dW + 0.7, w.vid) then
          cl.wallGone = 0                                         -- (still there beside him - ahead it ends / bends sharply)
        else
          cl.wallGone = (cl.wallGone or 0) + 1
          if cl.wallGone >= 2 and cl.f > (R.takeoff or 1) + 3 then blocked, cl.gone = 'the wall ends', true end
        end
      end
    end
    P = wallRunHips(cl, cl.f)
    -- (a turn just taken: eased across from the old stretch's path to the new one)
    local tn = cl.turn
    if tn then
      tn.t = tn.t + dt
      local u = smooth01(tn.t / CLIMB_WR_TURN_T)
      if u < 1 then
        local cur = { S = wr.S, T = wr.T, N = wr.N, a0 = wr.a0 }
        wr.S, wr.T, wr.N, wr.a0 = tn.from.S, tn.from.T, tn.from.N, tn.from.a0
        local Pold = wallRunHips(cl, cl.f)
        wr.S, wr.T, wr.N, wr.a0 = cur.S, cur.T, cur.N, cur.a0
        P = Pold + (P - Pold) * u
        tn.dir = unit(hz(tn.from.T + (wr.T - tn.from.T) * u))
      else cl.turn = nil end
    end
  end
  local out = { { R, cl.f, 1, wr.mir } }
  local by = 0
  local faceT = (cl.turn and cl.turn.dir) or wr.T
  if w.L and w.B then by = atan2(faceT:dot(w.L), -faceT:dot(w.B)) end
  local off = jumpKey and cl.f > (R.takeoff or 1) + 3
  if blocked then
    -- (off the wall here: not on through what's ahead)
    log('I', logTag, 'Wall run: ' .. blocked .. ' - off the wall')
    w.climb, w.climbWant, w.climbRoot, w.climbTilt = nil, nil, nil, nil
    w.leftWall = { N = wr.N, d = wr.W:dot(wr.N), t = w.clock or 0 }
    botFreeze(w, false)
    pcall(function()
      local veh = scenetree.findObjectById(w.vid)
      -- (the wall ended: on the way he was running, off it a little; something in the way: away from it)
      local lv = climbSafeVel(cl.gone and (wr.T * (wr.spd * 0.8) + wr.N * 0.6 + UP * 1.5) or (wr.N * 1.2 + UP * 0.5))
      if lv then walkerVelocity(w, veh, 0, lv.x, lv.y, lv.z) end
    end)
    local J = C.jump
    w.jump = { phase = 'air', f = J and (J.apex or J.takeoff) or 0, t = 0, airT = 0 }
    w.inAir, w.air = true, max(w.air or 0, 0.01)
    return out, by
  end
  if cl.f >= R.n - 1 or off then
    -- off the wall: on with the speed the clip has him going, or (jump pressed) a kick off it
    local Pp = wallRunHips(cl, max(0, cl.f - 1))
    local v = (P - Pp) * (R.fps * cl.rate)
    if off then
      v = wr.T * (wr.spd * 0.8) + wr.N * 3.0 + UP * 3.2
      -- (the kick off it turned toward where the camera looks - a ledge he's aiming at - as long as
      -- that's away from the wall; always clear of it)
      local cf = w.camFwd and unit(hz(w.camFwd))
      if cf and cf:dot(wr.N) > 0.1 and wallRunLedgeAhead(w, P, cf) then
        local hv = hz(v)
        local sp = hv:length()
        local d0 = unit(hv)
        local d = d0 and unit(d0 + (cf - d0) * CLIMB_WR_KICK_AIM)
        if d then
          if d:dot(wr.N) < 0.3 then d = unit(d + wr.N * (0.3 - d:dot(wr.N))) or d end
          v = d * sp + UP * v.z
        end
      end
    end
    w.climb, w.climbWant, w.climbRoot, w.climbTilt = nil, nil, nil, nil
    w.leftWall = { N = wr.N, d = wr.W:dot(wr.N), t = w.clock or 0 }
    w.wrChain = true                                                -- (in the air: the next wall's run starts by itself)
    if off and C.wjump then
      -- the kick-off pose: Jump From Wall's push-off legs (facing the way he flies)
      local D = unit(hz(v)) or wr.T
      w.wallAir = { f = C.wjump.release or 14, D = D, mir = wr.mir }
    end
    botFreeze(w, false)
    pcall(function()
      local veh = scenetree.findObjectById(w.vid)
      local lv = climbSafeVel(v)
      if lv then walkerVelocity(w, veh, 0, lv.x, lv.y, lv.z) end
    end)
    local J = C.jump
    w.jump = { phase = 'air', f = J and (J.apex or J.takeoff) or 0, t = 0, airT = 0, wallKick = off and {} or nil }
    w.inAir, w.air = true, max(w.air or 0, 0.01)
    if off then w.aimGrab = { t = 0 } end
    log('I', logTag, off and 'Wall run: jumped off the wall' or 'Wall run: off the wall')
    return out, by
  end
  w.climbRoot = P
  -- (the walker under him, kept clear of the wall - its ball doesn't drag on it)
  local want = P + UP * (-(C.standH or 0.95) - (cl.gOff or WALK_GROUND))
  local clear = (want - wr.W):dot(wr.N) - (cl.ballR or 0.37) - 0.08
  if clear < 0 then want = want - wr.N * clear end
  w.climbWant = want
  return out, by
end

-- running with forward and a side key held (W+A / W+D) into a wall or prop on that side: the wall
-- run starts by itself (no jump needed - jump during it to kick off)
function climbWallRunAuto(w, C, spd)
  if w.climb or w.ko or w.jump or w.inAir or (w.air or 0) > 0 or w.slide or w.tc then return false end
  if (w.clock or 0) - (w.divePending or -9) < 0.25 then return false end
  local inp = walkerInput[w.vid]
  if not inp or inp.y < 0.5 or abs(inp.x) < 0.5 then return false end
  if max(spd, w.spdPeak or 0) < 2.4 then return false end
  w.wrT = (w.wrT or 0) + 1
  if w.wrT % 3 ~= 0 then return false end
  local F = w.B and unit(hz(w.B * -1))
  if not F then return false end
  return climbWallRunTry(w, C, { F = F, side = inp.x > 0 and -1 or 1, maxAng = 50, maxDist = 1.0, minSpd = 2.4 })
end


-------------------------------------------------------------------------------
-- Vaults: running (jogging or faster) at a hip-high obstacle with the ground going on beyond it -
-- over it with one of the vault animations, picked at random each time
-------------------------------------------------------------------------------
CLIMB_VAULT_MIN, CLIMB_VAULT_MAX = 0.45, 1.3   -- obstacle heights (m above his feet)
VAULT_EXIT_AFTER = 3                     -- running on: out of the vault this many frames after it lands
CLIMB_VAULT_DEPTH = 4.0                         -- at most this deep (m) - the long dive vault / the dive over it
CLIMB_DIVE_MAX_H = 1.6                          -- the dive over a wide one: up to this high (m)
CLIMB_VAULT_SHORT = 1.1                         -- up to this deep: the regular vaults; deeper: the long dive vault
local VAULTS = { 'vault1', 'vault2', 'vault3', 'vault5' }   -- (vault4 - the long dive - for long ones; vault1 also off heights)

-- a hip-high obstacle straight ahead (along F): { E (near edge, top), F, top, h, d, depth, floor, vid } - or nil
local function vaultProbe(w, feet, F, maxH, opts)
  maxH = maxH or CLIMB_VAULT_MAX
  -- the face: rays at shin / knee height
  local d
  for _, hh in ipairs({ 0.2, 0.35, 0.5 }) do                    -- (0.5: an armco's rail, open under it)
    local t = rayBox(feet + UP * hh, F, 3.2, w.vid)
    if t and (not d or t < d) then d = t end
  end
  if not d or d < 0.2 then VAULT_WHY = 'no face ahead'; return nil end
  -- the top just past the face
  local fl0 = climbFloorAt(feet + F * (d + 0.12) + UP * (maxH + 0.2), w.vid)
  if not fl0 then VAULT_WHY = 'no top found'; return nil end
  local h = fl0 - feet.z
  if h < CLIMB_VAULT_MIN or h > maxH then VAULT_WHY = string.format('not the right height (%.2f m: 0.45 - %.1f)', h, maxH); return nil end
  do local why = climbSmoothRise(feet, F, d + 0.5); if why then VAULT_WHY = why; return nil end end
  -- (not a slope: its face as steep as a wall up to the top)
  if TRAV_SLOPE_CHECK then
    local rise = h - 0.1 - 0.2
    if rise > 0.1 then
      local de = rayBox(feet + UP * (h - 0.1), F, d + 0.8, w.vid)
      if not de or de - d > rise / math.tan(math.rad(TRAV_FACE_MIN_ANG or 60)) + 0.08 then VAULT_WHY = 'a slope, not something to vault'; return nil end
    end
  end
  -- where it ends (back down to his ground), and the ground beyond: about level, not a drop
  local depth
  for x = 0.25, CLIMB_VAULT_DEPTH + 0.01, 0.15 do
    local g = climbFloorAt(feet + F * (d + x) + UP * (h + 0.3), w.vid)
    if not g or g < feet.z + 0.3 then depth = x; break end
    if g > fl0 + 0.25 then VAULT_WHY = 'it goes on up (a ledge, not a box)'; return nil end                         -- (it goes on up: a ledge, not a vault)
  end
  if not depth then VAULT_WHY = 'no far side within reach'; return nil end
  local land = climbFloorAt(feet + F * (d + depth + 1.2) + UP * 0.8, w.vid)
  if not (opts and opts.allowDrop) and (not land or abs(land - feet.z) > 0.5) then VAULT_WHY = 'no level ground beyond it'; return nil end
  -- room above it for the body going over
  if rayBox(feet + UP * (h + 1.0), F, d + depth + 1.2, w.vid) then VAULT_WHY = 'no room over it'; return nil end
  local E = feet + F * d; E.z = fl0
  local vid
  pcall(function()
    for _, v in ipairs(getAllVehicles and getAllVehicles() or {}) do
      local id = v:getId()
      if id ~= w.vid and vehOOBB(v):isContained(E + F * 0.1 + UP * -0.1) then vid = id end
    end
  end)
  return { E = E, F = F, top = fl0, h = h, d = d, depth = depth, floor = feet.z, vid = vid }
end

-------------------------------------------------------------------------------
-- Vault warping, the way Unreal's traversal does it (motion warping to the Front Ledge, Back
-- Ledge and Back Floor points), with a clearance warp on top:
--   * the clip is placed along the obstacle - the hands-on ones with their hand plant at the near
--     edge; the hands-free jumps (vault1 / vault2) with the top of their jump over the middle
--   * the take-off foot kept short of the face (the clip moved back if it would be in it)
--   * Back Floor: the flight stretched so both feet come down past the back edge, at the height
--     of the ground there
--   * clearance: the flight raised (or for the jumps, lowered a little) so the legs - knees, feet,
--     toes, seat - pass the top with a few cm to spare
-------------------------------------------------------------------------------
VAULT_CLEAR = 0.08                       -- the legs pass this far (m) over the top
VAULT_RUN_CLEAR = 0.05                   -- as it plays: any leg point less than this over the top lifts the body (false: off)
VAULT_MAX_STRETCH = 1.4                  -- at most this much longer (m) a jump vault's flight is made
VAULT_MAX_LIFT = 0.9                     -- at most this much higher (m) its flight is raised
local VAULT_JUMP = { vault1 = true, vault2 = true }   -- (the hands-free ones)

local function qrot4(q, v)
  local w, x, y, z = q[1], q[2], q[3], q[4]
  local vx, vy, vz = v.x, v.y, v.z
  local tx, ty, tz = 2 * (y * vz - z * vy), 2 * (z * vx - x * vz), 2 * (x * vy - y * vx)
  return vec3(vx + w * tx + (y * tz - z * ty), vy + w * ty + (z * tx - x * tz), vz + w * tz + (x * ty - y * tx))
end

-- per clip, once: each frame's leg points against the hips - { s (along the way he goes), z
-- (up, at the skin's underside), foot }. Knees, ankles (the sole), the balls of the feet, the
-- toe tips, and the seat.
local VAULT_LEG = { { 'LeftLeg', 0.06 }, { 'RightLeg', 0.06 }, { 'LeftFoot', 0.08, true }, { 'RightFoot', 0.08, true },
                    { 'LeftToeBase', 0.035, true }, { 'RightToeBase', 0.035, true }, { 'Hips', 0.12 } }
local function vaultLegPts(clip)
  if clip.legPts ~= nil then return clip.legPts or nil end
  clip.legPts = false
  local B = botData and botData()
  if not (B and botClipFK) then return nil end
  local out = {}
  local ok = pcall(function()
    for i = 0, clip.n - 1 do
      local H, Q = botClipFK(B, clip, i, false)
      local pts = {}
      for _, e in ipairs(VAULT_LEG) do
        local bi = B.idx[e[1]]
        if bi then pts[#pts + 1] = { -H[bi].y, H[bi].z - e[2], e[3] } end
      end
      for _, nm in ipairs({ 'LeftToeBase', 'RightToeBase' }) do
        local bi = B.idx[nm]
        if bi then
          local p = H[bi] + qrot4(Q[bi], vec3(0, -0.08, 0))
          pts[#pts + 1] = { -p.y, p.z - 0.025, true }
        end
      end
      out[i + 1] = pts
    end
  end)
  if not ok then return nil end
  clip.legPts = out
  return out
end

-- the obstacle's real shape along the way over it, once as it starts (straight down every
-- LEG_PROF_STEP from just before its face to past its back): the top's not always flat, nor the
-- back where the top ends - a barrier wider at its foot, a rounded / sloped one, a lip at the back
LEG_PROF_STEP = 0.08
function climbLegProfile(E, F, depth, top, floor, selfId)
  local s0 = 0.02                                   -- (from just past the face: legs against the face - climbing it, a catch - are no matter)
  local n = floor and math.floor((depth + 0.9 - s0) / LEG_PROF_STEP) + 1 or 0
  if n < 2 then return nil end
  local z = {}
  local o0 = top + 0.6
  local len = o0 - floor + 0.2
  for i = 1, n do
    local p = E + F * (s0 + (i - 1) * LEG_PROF_STEP)
    local o = vec3(p.x, p.y, o0)
    local okR, t = pcall(ray, o, UP * -1, len)
    z[i] = (okR and t and t < len) and (o0 - t) or floor
  end
  return { s0 = s0, z = z, n = n, floor = floor }
end
-- at run time, frame f of a clip with its hips at world P, facing F, over a top at height top
-- running from E (its near edge) depth on: how far (m) the lowest leg point over it is short of
-- `margin` over it (0: clear) - the vaults' / hurdles' last guard, whatever the plan / warps made of
-- it. With the profile (above): against the obstacle's real shape there (its higher of the two
-- samples either side), wherever it stands 12 cm or more off the ground
function climbLegShort(clip, f, P, F, E, depth, top, margin, prof)
  local LP = vaultLegPts(clip)
  if not LP then return 0 end
  local n = #LP
  local i0 = floor(f)
  local a, b = LP[min(n, max(1, i0 + 1))], LP[min(n, max(1, i0 + 2))]
  local t = f - i0
  local s0 = (P - E):dot(F)
  local need = 0
  for k = 1, #a do
    local pa, pb = a[k], b[k] or a[k]
    local s = s0 + pa[1] + (pb[1] - pa[1]) * t
    local h
    if prof then
      local u = (s - prof.s0) / LEG_PROF_STEP
      local j = floor(u) + 1
      if j >= 1 and j < prof.n then
        h = max(prof.z[j], prof.z[j + 1])
        if h < prof.floor + 0.12 then h = nil end
      end
    elseif s > -0.04 and s < depth + 0.04 then
      h = top
    end
    if h then
      local z = P.z + pa[2] + (pb[2] - pa[2]) * t
      local sh = h + margin - z
      if sh > need then need = sh end
    end
  end
  return need
end
-- eased: up quick (30 ms), down slow
LEG_LIFT_MAX = 0.35                      -- the guard lifts the body at most this much (m) - more than that is the clip's own way over, not a miss
function climbLegLift(cl, need, dt)
  need = min(need, LEG_LIFT_MAX)
  local cur = cl.clearLift or 0
  if need > cur then cur = cur + (need - cur) * min(1, dt / 0.03)
  else cur = max(need, cur - dt * 1.2) end
  cl.clearLift = cur
  if need > 0.03 and not cl.clearLogged then
    cl.clearLogged = true
    log('I', logTag, string.format('Vault clearance: his legs %.2f m short of clearing the top (%s) - the body lifted over it', need, cl.clip and cl.clip.name or '?'))
  end
  return cur
end

-- the warp of one vault clip over one obstacle (V: E front face top, F, top, floor, depth, landZ):
-- { a (the clip's origin, m past the face), ex (the flight stretched), K (the flight raised), f1, f2
-- (the frames over the top), dzL (the landing ground against his), jump } - or nil (can't be done)
function climbVaultPlan(clip, V)
  local P = vaultLegPts(clip)
  if not (P and clip.root) then return nil end
  local R, n = clip.root, clip.n
  local tk, ld = clip.takeoff or 8, min(clip.n - 1, clip.land or (clip.n - 1))
  if ld <= tk + 2 then return nil end
  local jump = VAULT_JUMP[clip.name] and true or false
  local depth, top = V.depth, V.top - V.floor
  local base = clip.top or 0.9
  local function rs(i) return -R[min(n, max(1, i + 1))][2] end
  local function rz(i) return base + R[min(n, max(1, i + 1))][3] end
  -- Front Ledge: where the clip goes along it
  local a = 0.15                                          -- (the hands-on ones: hands just past the near edge)
  if jump then
    -- (the jumps: the top of the jump - where the legs are highest - over the middle)
    local best, bs = -1e9, 0
    for i = tk, ld do
      local lo, ls = 1e9, 0
      for _, p in ipairs(P[i + 1]) do if p[2] < lo then lo, ls = p[2], p[1] end end
      lo = lo + rz(i)
      if lo > best then best, bs = lo, rs(i) + ls end
    end
    a = depth * 0.5 - bs
    -- (the take-off foot short of the face: the last foot on the ground before the flight)
    local tf = -1e9
    for i = max(0, tk - 4), tk do
      for _, p in ipairs(P[i + 1]) do
        if p[3] and rz(i) + p[2] < 0.06 then tf = max(tf, rs(i) + p[1]) end
      end
    end
    if tf > -1e8 and a + tf > -0.1 then a = -0.1 - tf end
  end
  -- Back Floor: the first foot down past the back edge
  local lf = 1e9
  for i = ld, min(n - 1, ld + 4) do
    for _, p in ipairs(P[i + 1]) do
      if p[3] and rz(i) + p[2] < 0.08 then lf = min(lf, rs(i) + p[1]) end
    end
  end
  if lf > 1e8 then lf = rs(ld) end
  local ex = max(0, depth + 0.12 - (a + lf))
  if ex > (jump and VAULT_MAX_STRETCH or 0.6) then return nil end
  local dzL = (V.landZ or V.floor) - V.floor
  local plan = { a = a, ex = ex, K = 0, f1 = tk, f2 = ld, tk = tk, ld = ld, jump = jump, dzL = dzL, top = top, base = base }
  -- each leg point over the top (with the edges' few cm) through the flight: fn(frame, height
  -- over the top) - with the warps as they are in the plan (withK: the lift too)
  local function overTop(withK, fn)
    for i = tk, ld do
      local s0 = a + rs(i) + plan.ex * smooth01((i - tk) / (ld - tk))
      local z0 = rz(i) + climbVaultZ(plan, clip, i, withK)
      for _, p in ipairs(P[i + 1]) do
        local s = s0 + p[1]
        if s > -0.05 and s < depth + 0.05 then fn(i, z0 + p[2] - top) end
      end
    end
  end
  -- clearance: the flight raised so the lowest leg point over the top passes VAULT_CLEAR over it -
  -- eased in from the take-off and out to the landing (at least 3 frames each way); where the
  -- easing out still catches a heel on the back edge, the flight is stretched a bit more and
  -- it's tried again
  local maxEx = jump and VAULT_MAX_STRETCH or 0.6
  for _ = 1, 12 do
    local m, f1, f2 = 1e9, nil, nil
    plan.K = 0
    overTop(false, function(i, c) if c < m then m = c end; if c < VAULT_CLEAR + 0.25 then f1 = f1 or i; f2 = i end end)
    if not f1 then return plan end
    if VAULT_CLEAR - m > VAULT_MAX_LIFT then return nil end
    local K = VAULT_CLEAR - m
    if jump then K = clampN(K, -0.3, VAULT_MAX_LIFT) else K = max(0, K) end
    plan.K, plan.f1, plan.f2 = K, max(f1, tk + 1), min(f2, ld - 3)
    -- (lowered: only with room either side to ease it in and out)
    if K < 0 and (f1 - tk < 3 or ld - f2 < 3) then plan.K = 0 end
    local worst = 1e9
    overTop(true, function(i, c) if c < worst then worst = c end end)
    if worst >= VAULT_CLEAR - 0.04 then return plan end
    if plan.ex + 0.1 > maxEx then return worst > 0 and plan or nil end
    plan.ex = plan.ex + 0.1
  end
  return nil
end

-- the vertical warp at frame f (m): the hand plant onto the real top (hands-on vaults), the
-- landing ground's height, and (withK) the clearance lift
function climbVaultZ(plan, clip, f, withK)
  local tk, ld = plan.tk, plan.ld
  local z = plan.dzL * smooth01((f - tk) / (ld - tk))
  if not plan.jump then
    -- (the real obstacle higher / lower than the clip's: the body raised / lowered by the
    -- difference around the hand plant, so the hand lands on it)
    local g = clip.grip or tk
    local bump = smooth01((f - tk) / max(1, g - tk)) * (1 - smooth01((f - g) / max(1, ld - g)))
    z = z + (plan.top - plan.base) * bump
  end
  if withK and plan.K ~= 0 then
    local up = smooth01((f - tk) / max(1, plan.f1 - tk))
    local dn = 1 - smooth01((f - plan.f2) / max(1, ld - plan.f2))
    z = z + plan.K * min(up, dn)
  end
  return z
end

-- a wide hip-high obstacle ahead (deeper than the regular vaults take) the long dive vault goes over -
-- the sample's traversal leaves those to it (it would only mantle on to them)
-- looking up, sprinting (DIVE_LOOK_UP): a dive over what's ahead - two rays ahead, one at his hips,
-- one at his shoulders: the hips' finds it; the shoulders' hitting it as close is a wall (too tall to
-- dive). Then its top (a ray down just past its face) and how far it goes on (one more down ray)
DIVE_RAY_HIP, DIVE_RAY_SHOULDER, DIVE_RAY_LEN = 0.9, 1.45, 3.5
function climbDiveLookAhead(w)
  if not (w.refPos and w.v and w.L and w.B) then return nil end
  -- (once a frame - the traversal and the dive both ask)
  if w.diveProbeT == w.clock and w.clock then VAULT_WHY = w.diveProbeWhy; return w.diveProbe end
  local V = diveLookProbe(w)
  w.diveProbeT, w.diveProbe, w.diveProbeWhy = w.clock, V, VAULT_WHY
  return V
end
function diveLookProbe(w)
  local feet = w.refPos + (w.U or UP) * (w.onThing and (w.footOff or WALK_GROUND) or (w.groundZ or WALK_GROUND))
  local F = unit(hz(w.L * w.v.x + w.B * w.v.y))
  if not F then return nil end
  local d = rayBox(feet + UP * DIVE_RAY_HIP, F, DIVE_RAY_LEN, w.vid)
  if not d then VAULT_WHY = 'nothing at hip height ahead'; return nil end
  local ds = rayBox(feet + UP * DIVE_RAY_SHOULDER, F, d + 0.6, w.vid)
  if ds then VAULT_WHY = 'a wall (up to his shoulders)'; return nil end
  local fl0 = climbFloorAt(feet + F * (d + 0.15) + UP * (DIVE_RAY_SHOULDER + 0.1), w.vid)
  if not fl0 then VAULT_WHY = 'no top found'; return nil end
  local h = fl0 - feet.z
  if h < 0.3 or h > CLIMB_DIVE_MAX_H then VAULT_WHY = string.format('not the right height (%.2f m)', h); return nil end
  do local why = climbSmoothRise(feet, F, d + 0.5); if why then VAULT_WHY = why; return nil end end
  -- (how far it goes on: the top still there 1.2 m in - a wide one; else a narrow one, ~0.5 m)
  local far = climbFloorAt(feet + F * (d + 1.2) + UP * (h + 0.3), w.vid)
  local depth = (far and far > feet.z + h - 0.3) and 1.5 or 0.5
  local E = feet + F * d; E.z = fl0
  return { E = E, F = F, top = fl0, h = h, d = d, depth = depth, floor = feet.z }
end
-- an edge with a drop ahead, running (where, how far down): { d, top, floor } or nil
function climbEdgeAhead(w)
  if not (w.refPos and w.v and w.L and w.B) then return nil end
  local F = unit(hz(w.L * w.v.x + w.B * w.v.y))
  if not F then return nil end
  return edgeAt(w, F)
end
function climbDiveAhead(w)
  if not (w.refPos and w.v and w.L and w.B) then return nil end
  local feet = w.refPos + (w.U or UP) * (w.onThing and (w.footOff or WALK_GROUND) or (w.groundZ or WALK_GROUND))
  local F = unit(hz(w.L * w.v.x + w.B * w.v.y))
  if not F then return nil end
  if climbOnSlope(w, feet, F) then VAULT_WHY = 'running up a slope'; return nil end
  local V = vaultProbe(w, feet, F, CLIMB_DIVE_MAX_H)
  if V and V.depth > CLIMB_VAULT_SHORT then return V end
  if V then VAULT_WHY = string.format('not wide enough for a dive (%.2f m)', V.depth) end
  return nil
end
function climbVaultTry(w, C, spd, diveOnly)
  w.vaultNo = nil                                                   -- (set: none of these can take it - not 'not yet')
  if (w.clock or 0) - (w.divePending or -9) < 0.25 then return false end   -- (the look-up dive has it)
  if w.climb or w.ko or w.jump or w.inAir or (w.air or 0) > 0 or w.react or w.slide or w.tc then return false end
  if cfg and cfg.walkClimb == false then return false end
  if spd < 2.0 or abs(w.dirA or 0) > rad(30) then return false end
  w.vaultT = (w.vaultT or 0) + 1
  if w.vaultT % 2 ~= 0 then return false end
  local feet = w.refPos + (w.U or UP) * (w.onThing and (w.footOff or WALK_GROUND) or (w.groundZ or WALK_GROUND))
  local F = unit(hz(w.L * w.v.x + w.B * w.v.y))
  if not F then return false end
  if not diveOnly and climbOnSlope(w, feet, F) then return false end
  local V = vaultProbe(w, feet, F)
  if not V then w.vaultNo = true; return false end
  if diveOnly and V.depth <= CLIMB_VAULT_SHORT then return false end
  -- (a regular vault over a short one; a long one: the long dive vault)
  local avail = {}
  if V.depth > CLIMB_VAULT_SHORT then
    -- (the long dive vault: only the look-up dive now - BOT_DIVE_LOOK_ONLY)
    if C.vault4 and C.vault4.root and not BOT_DIVE_LOOK_ONLY then avail[1] = C.vault4 end
  else
    for _, nm in ipairs(VAULTS) do if C[nm] and C[nm].root then avail[#avail + 1] = C[nm] end end
  end
  if #avail == 0 then w.vaultNo = true; return false end
  local start = hipsNow(w)
  if not start then return false end
  -- (the hands plant a little past the near edge; he starts the clip from where it's as far back)
  local A = V.E + F * 0.15
  local back = (start - A):dot(F * -1)
  -- (picked once as he comes up to it, then kept: picking afresh each check, the one with the
  -- longest run-in always came up first)
  if not VAULT_SEEDED then VAULT_SEEDED = true; pcall(function() math.randomseed(os.time() + floor((os.clock() % 1) * 1e6)); math.random(); math.random() end) end
  local now = w.clock or 0
  local pk = w.vaultPick
  local inPool = false
  if pk then for _, c in ipairs(avail) do if c == pk.clip then inPool = true end end end
  if not pk or not inPool or now - pk.t > 1.0 then pk = { clip = avail[math.random(#avail)] }; w.vaultPick = pk end
  pk.t = now
  local clip = pk.clip
  local tk = clip.takeoff or 8
  -- (warped onto this obstacle - see climbVaultPlan; can't be: another one next time)
  local plan = climbVaultPlan(clip, V)
  if not plan then w.vaultPick = nil; w.vaultNo = true; return false end
  -- (Back Floor: the ground where the feet come down - his level, give or take)
  do
    local sL = plan.a + (-clip.root[min(clip.n, plan.ld + 1)][2]) + plan.ex
    local gp = V.E + F * sL
    local lz = climbFloorAt(vec3(gp.x, gp.y, V.top + 0.3), w.vid)
    if not lz or lz > V.top - 0.3 or abs(lz - V.floor) > 0.5 then w.vaultPick = nil; w.vaultNo = true; return false end
    V.landZ = lz
    plan = climbVaultPlan(clip, V)
    if not plan then w.vaultPick = nil; w.vaultNo = true; return false end
    -- (room for the body all the way to there)
    if rayBox(feet + UP * (V.h + 1.0 + max(0, plan.K)), F, V.d + sL + 0.5, w.vid) then w.vaultPick = nil; w.vaultNo = true; return false end
  end
  A = V.E + F * plan.a
  back = (start - A):dot(F * -1)
  if back > clip.root[1][2] + 0.12 then return false end             -- (not near enough yet: it's checked every other frame)
  if back < clip.root[min(#clip.root, tk + 1)][2] - 0.2 then w.vaultPick = nil; return false end   -- (too close for this one: past its take-off - another one next check)
  local fs = fromDistance(clip, back, 0, max(0, tk - 1))
  -- (its run-in speed against his: played faster when he's quicker)
  local g = clip.grip or tk
  local clipSpd = max(1.0, (clip.root[1][2] - clip.root[g + 1][2]) / max(0.1, g / clip.fps))
  -- (sideways: the clip's hips where his are now - no sliding across at the start)
  local Lw = UP:cross(F)
  A = A + Lw * clampN((start - A):dot(Lw) - clip.root[fs + 1][1], -0.4, 0.4)
  w.vaultPick = nil
  local Lv = { E = vec3(A.x, A.y, V.floor + (clip.top or 0.9)), F = F, top = V.top, h = V.h, floor = V.floor, d = V.d, vid = V.vid }
  local cl = { phase = 'vault', clip = clip, f = fs, fs = fs, wEnd = max(fs + 4, min(g - 2, fs + 12, tk)), rate = clampN(spd / clipSpd, 0.85, 1.6), t = 0,
               start = start, L = Lv, V = V, plan = plan, direct = true, fast = 9.0, spd = spd }
  local bOff, bR = walkerBall(w)
  cl.gOff = climbBallOff(w, bOff)
  cl.ballR = bR or 0.37
  w.climb = cl
  climbHoldBall(w)
  w.jump, w.tc, w.landC, w.stopC = nil, nil, nil, nil
  w.unfreezeAt = nil
  botFreeze(w, true)
  if V.vid then cl.ghost = true; climbGhost(w, true) end
  log('I', logTag, string.format('Vault (%s) over a %.2f m obstacle, %.2f m deep (warp: +%.2f m flight, %+.2f m lift, %+.2f m landing)',
    clip.name, V.h, V.depth, plan.ex, plan.K, plan.dzL))
  return true
end

function climbVaultUpdate(C, w, cl, dt)
  local R, L, V = cl.clip, cl.L, cl.V
  cl.f = min(R.n - 1, cl.f + dt * R.fps * cl.rate)
  local f = cl.f
  local function at(ff) return L.E + toWorld(L, rootAt(R, ff), false) end
  local P = at(f)
  local tk, ld = R.takeoff or 8, R.land or (R.n - 1)
  -- the warps (see climbVaultPlan): the flight stretched to past the back edge, the hand plant onto
  -- the top, the legs over it, down to the ground beyond
  local pl = cl.plan
  if pl then
    P = P + L.F * (pl.ex * smooth01((f - pl.tk) / (pl.ld - pl.tk))) + UP * climbVaultZ(pl, R, f, true)
  end
  if f < cl.wEnd then
    local gs = cl.start + toWorld(L, rootAt(R, f) - rootAt(R, cl.fs), false)
    P = gs + (P - gs) * smooth01((f - cl.fs) / max(1, cl.wEnd - cl.fs))
  end
  local out = { { R, f, 1 } }
  local by = 0
  if w.L and w.B then by = atan2(L.F:dot(w.L), -L.F:dot(w.B)) end
  -- done: landed and a few steps on - running on (keys held) or the end of it
  local inp = walkerInput[w.vid] or {}
  local moving = abs(inp.y or 0) > 0.3 or abs(inp.x or 0) > 0.3
  if f >= R.n - 1 or (moving and f >= ld + VAULT_EXIT_AFTER) then
    -- (running on: out of it a few frames after landing - not through its own slow-down /
    -- recovery - the run's stride picked up where its legs are, eased over a little longer)
    if moving and botMatchPhase and C.run then
      local okM, ph = pcall(botMatchPhase, C, R, f, false, C.run)
      if okM and ph then w.phase = ph end
      w.exitBlend = 0.4
    end
    w.climb, w.climbWant, w.climbRoot = nil, nil, nil
    if cl.ghost then climbGhost(w, false) end
    botFreeze(w, false)
    if moving then
      local v = climbSafeVel(L.F * min(cl.spd or 3, 6))
      if v then pcall(function()
        local veh = scenetree.findObjectById(w.vid)
        walkerVelocity(w, veh, 0, v.x, v.y, 0)
      end) end
    end
    log('I', logTag, 'Vault done')
    return out, by
  end
  -- (the last guard: any leg point still short of clearing the top - the body lifted the difference)
  if VAULT_RUN_CLEAR and f >= tk - 2 and f <= ld + 2 then
    if cl.prof == nil then cl.prof = climbLegProfile(V.E, L.F, V.depth or V.d or 0.5, V.top, V.floor, w.vid) or false end
    local need = climbLegShort(R, f, P, L.F, V.E, V.depth or V.d or 0.5, V.top, VAULT_RUN_CLEAR, cl.prof or nil)
    local lift = climbLegLift(cl, need, dt)
    if lift > 0.001 then P = P + UP * lift end
  elseif cl.clearLift and cl.clearLift > 0 then
    local lift = climbLegLift(cl, 0, dt)
    if lift > 0.001 then P = P + UP * lift end
  end
  w.climbRoot = P
  -- the walker: under him, its ball kept clear of the obstacle - over its top while over it, and
  -- held back from its face until it's up
  local gOff = cl.gOff or WALK_GROUND
  local r = cl.ballR or 0.37
  local want = P + UP * (-(C.standH or 0.95) - gOff)
  do
    local s = (want - V.E):dot(L.F)
    local bottom = w.refPos.z + gOff
    local overlap = s + r > -(TRAV_BALL_LEAD or 0.02) and s - r < V.depth + 0.02
    if overlap then
      want.z = max(want.z, V.top + max(0.1, TRAV_BALL_CLEAR or 0) - gOff)
      if bottom < V.top + 0.04 and not cl.ghost then
        -- (not up yet: no further in toward the face)
        local s0 = (w.refPos - V.E):dot(L.F)
        if s > s0 and s0 + r > -0.02 then want = want - L.F * (s - s0) end
        if s0 + r <= -0.02 and s + r > -0.02 then want = want - L.F * (s + r + 0.02) end
      end
    end
  end
  local flo = min(V.floor, V.landZ or V.floor)
  if want.z + gOff < flo - 0.05 then want.z = flo - gOff end
  w.climbWant = climbEaseWant(cl, want, dt)
  return out, by
end


-------------------------------------------------------------------------------
-- Hanging: hops across, corners, a lower ledge
-------------------------------------------------------------------------------
-- the vehicle / prop a point is in (its id) - or nil
local function vidAt(p, selfId)
  local id
  pcall(function()
    for _, v in ipairs(getAllVehicles and getAllVehicles() or {}) do
      local i = v:getId()
      if i ~= selfId and vehOOBB(v):isContained(p) then id = i end
    end
  end)
  return id
end

-- the top of a ledge at E (edge point, the face toward -F), near height z0 - or nil
local function ledgeTop(w, E, F, z0, tol)
  local p = E + F * 0.15; p.z = z0 + tol + 0.3
  local t = climbFloorAt(p, w.vid)
  if t and abs(t - z0) <= tol then return t end
  return nil
end

-- a wall below an edge (the hang's feet on it): something along F just under it
local function wallBelow(w, E, F)
  return rayBox(E - F * 0.45 - UP * 0.45, F, 0.75, w.vid) ~= nil
end

-- hop: the next ledge that way (dir: +1 his left, -1 his right) 0.7 - 2.0 m along - past a gap
-- if there is one - its top within 0.7 m of this one's: { E, F, top, vid } - or nil
function climbHopFind(w, L, dir)
  local s = UP:cross(L.F) * dir
  local gap, firstAt = false, nil
  for x = 0.2, 2.01, 0.1 do
    local E2 = L.E + s * x
    local t = ledgeTop(w, E2, L.F, L.top, x >= 0.65 and 0.7 or 0.15)
    if not t or not wallBelow(w, vec3(E2.x, E2.y, t), L.F) then
      if x < 0.65 then gap = true end
      if x >= 0.65 then gap = true end
    elseif x >= 0.65 then
      if gap then
        -- (a little in from the gap's end: the hands well on it)
        local E3 = L.E + s * min(2.0, x + 0.15)
        local t3 = ledgeTop(w, E3, L.F, t, 0.15)
        if t3 then E2, t = E3, t3 end
        E2.z = t
        return { E = E2, F = L.F, top = t, vid = vidAt(E2 + L.F * 0.15 - UP * 0.05, w.vid) }
      end
      firstAt = firstAt or x
    end
  end
  -- (no gap: one along it the hop's own length - quicker than shimmying)
  local x = abs((L.dxHop or 1.256))
  local E2 = L.E + s * x
  local t = ledgeTop(w, E2, L.F, L.top, 0.15)
  if t and firstAt then E2.z = t; return { E = E2, F = L.F, top = t, vid = vidAt(E2 + L.F * 0.15 - UP * 0.05, w.vid) } end
  return nil
end

-- shimmying that way (dir) to a corner: inside (a wall across the way) or, the ledge ending
-- (atEnd), outside (round the end on to its side): { E, F, top, inside } - or nil
function climbCornerFind(w, L, dir, atEnd)
  local s = UP:cross(L.F) * dir
  -- inside: a wall across the way, just ahead of the hands
  local o = L.E - L.F * 0.3 - UP * 0.35
  local t = rayBox(o, s, 0.42, w.vid)
  if t then
    local H = o + s * t
    local E1 = H - L.F * 0.0; E1 = vec3(E1.x, E1.y, L.top)
    -- (on the new wall, as far out from the old one as he hangs)
    E1 = E1 - L.F * 0.05
    local top = ledgeTop(w, E1, s, L.top, 0.25)
    if top and wallBelow(w, vec3(E1.x, E1.y, top), s) then
      E1.z = top
      return { E = E1, F = s, top = top, inside = true }
    end
    return nil
  end
  if not atEnd then return nil end
  -- outside: past the end, back along its side
  local o2 = L.E + s * 0.5 + L.F * 0.3 - UP * 0.3
  local t2 = rayBox(o2, s * -1, 0.7, w.vid)
  if not t2 then return nil end
  local H = o2 - s * t2
  local E1 = vec3(H.x, H.y, L.top)
  local top = ledgeTop(w, E1, s * -1, L.top, 0.25)
  if top and wallBelow(w, vec3(E1.x, E1.y, top), s * -1) then
    E1.z = top
    return { E = E1, F = s * -1, top = top, inside = false }
  end
  return nil
end

-- a ledge 1 - 3 m lower on the wall below the hang (a sill, a lower roof's edge sticking out):
-- { E, F, top, vid } - or nil
function climbLowerLedge(w, L)
  local best
  for _, sOut in ipairs({ 0.08, 0.2, 0.35 }) do
    local o = L.E - L.F * sOut - UP * 0.6
    local t = rayBox(o, UP * -1, 2.6, w.vid)
    if t then
      local z = o.z - t
      local dz = L.top - z
      if dz >= 1.0 and dz <= 3.0 and (not best or z > best) then best = z end
    end
  end
  if not best then return nil end
  -- its outer edge (out from the wall), and below that a real drop (not the ground)
  local xEdge
  for x = 0.1, 1.21, 0.1 do
    local p = L.E - L.F * x; p.z = best + 0.3
    local t = rayBox(p, UP * -1, 0.6, w.vid)
    if not t then xEdge = x - 0.05; break end
  end
  if not xEdge or xEdge < 0.05 then return nil end
  local p = L.E - L.F * (xEdge + 0.6); p.z = best
  local g = climbFloorAt(p, w.vid)
  if g and g > best - 1.0 then return nil end
  local E2 = L.E - L.F * xEdge; E2.z = best
  return { E = E2, F = L.F, top = best, vid = vidAt(E2 + L.F * 0.1 - UP * 0.05, w.vid) }
end


-- what's there along d from o within len (resting against it: a wall, a car): the distance and
-- whether it's a vehicle / prop - or nil
-- a ray against everything (the static world, vehicles' real shape): the distance and the vehicle hit
-- (nil: the static world)
function climbRayHit(o, d, len, selfId)
  local t = rayBox(o, d, len, selfId)
  return t, t and rayBoxVid or nil
end
function climbRayAny(o, d, len, selfId)
  local t = rayBox(o, d, len, selfId)
  if not t then return nil end
  local ts = ray(o, d, len)
  return t, not (ts and ts <= t + 0.01)
end


-- running at a wall with no ledge in reach (none, or higher than the run up it): Wall Run - he
-- runs at it and up it, his feet pushing off the face, to the reach (both hands up); jump any time
-- on the way for a second push on up (~1.4 m more). An edge that comes within his hands is caught
-- (hanging free a moment, then braced); none, and he drops back off the wall.
WUP_FACE = 2.9                           -- Wall Run: the wall this far ahead of its start (where its feet push off)
WUP_REACH = 24                           -- its reach up, both hands high (the top of the run up)
WUP_HANDS = 0.63                         -- the hands this high above the hips there (m)
WUP_DJ_RISE = 1.4                        -- the second push up the wall (m)
-- (an Unreal run-up clip says its own: the wall's face where its root is from, its reach frame, the
-- hands' height over the hips there)
-- Unreal's run-up is made for a 2.5 m edge: warped up the wall (as the sample warps its traversals)
-- so its reach is as high as a real run up a wall gets - its rise from the take-off to the reach
-- stretched, the hands WUP_REACH_H up at the top of it
WUP_REACH_H = 3.15                       -- the hands this high above the ground at the reach (m; Unreal's clip)
local function wupReach(R) return R.reach or WUP_REACH end
local function wupRoot(R, f)
  local r = rootAt(R, f)
  local z = r.z
  if R.face and R.hands and R.takeoff then
    local rc = wupReach(R)
    local extra = max(0, WUP_REACH_H - ((R.top or 0) + rootAt(R, rc).z + R.hands))
    z = z + extra * smooth01((f - R.takeoff) / max(1, rc - R.takeoff))
  end
  return vec3(r.x, r.y + (R.face or WUP_FACE), z)
end
function climbWallUpTry(w, C, hips, spd, jumpKey)
  local R = C and C.wup
  if not (R and R.root and hips) or w.climb or w.ko then return false end
  if cfg and cfg.walkClimb == false then return false end
  if (w.clock or 0) - (w.wallUpEnd or -9) < 0.8 then return false end   -- (just came back down: not straight up again)
  local feet, F = feetAndFacing(w)
  if not feet or not F then return false end
  -- (a wall head on - square to where he runs - and it goes on up, not a low thing)
  local Lw = UP:cross(F)
  local t1 = rayBox(feet + UP * 0.6 + Lw * 0.25, F, 3.2, w.vid)
  local t2 = rayBox(feet + UP * 0.6 - Lw * 0.25, F, 3.2, w.vid)
  if not (t1 and t2) or abs(t1 - t2) > 0.5 * math.tan(rad(40)) then return false end
  local d = min(t1, t2)
  if not rayBox(feet + UP * 2.0, F, d + 0.6, w.vid) then return false end
  -- (the face square on: its own normal from the two hits)
  local Fw = unit(hz((feet + Lw * 0.25 + F * t1) - (feet - Lw * 0.25 + F * t2)):cross(UP)) or F
  if Fw:dot(F) < 0 then Fw = Fw * -1 end
  local E = feet + F * d; E.z = feet.z + (R.top or 0.98)
  local back = (hips - E):dot(Fw * -1)
  -- (from where in its run-in he is: no later than its feet reaching the wall)
  local r0 = wupRoot(R, 0).y
  if back > r0 + 0.15 then return false end                          -- (not near enough yet)
  local fs = 10
  for i = 0, 10 do if wupRoot(R, i).y <= back then fs = i; break end end
  -- (the edge up there, if there is one, within anything he could reach)
  -- (straight down on to the wall's top just in from its face - however high)
  local realL
  local top = climbFloorAt(feet + Fw * (d + 0.25) + UP * 7.5, w.vid)
  if top and top - feet.z > 1.3 and top - feet.z < 7.5 and not ray(feet + UP * (top - feet.z - 0.15), Fw, d + 0.4) == false then
    local Et = feet + Fw * d; Et.z = top
    -- (the face just under the top: where the edge really is)
    local de = rayBox(feet + UP * (top - feet.z - 0.15), Fw, d + 0.6, w.vid)
    if de then Et = feet + Fw * de; Et.z = top end
    realL = { E = Et, F = Fw, top = top, h = top - feet.z, d = de or d, floor = feet.z, vid = vidAt(Et + Fw * 0.15 - UP * 0.05, w.vid) }
  end
  local L = { E = E, F = Fw, top = E.z, h = E.z - feet.z, d = d, floor = feet.z, vid = vidAt(feet + F * (d + 0.1) + UP * 0.8, w.vid) }
  local cl = { L = L, t = 0, start = hips, phase = 'wallup', clip = R, f = fs, fs = fs, wEnd = min(wupReach(R) - 2, fs + 8),
               rate = clampN((spd or 4) / 4.7, 0.85, 1.3), realL = realL, dj = false, fast = 9.0, direct = true }
  local bOff, bR = walkerBall(w)
  cl.gOff = climbBallOff(w, bOff)
  cl.ballR = bR or 0.37
  w.climb = cl
  climbCancelGameJump(w)
  climbHoldBall(w)
  if L.vid then cl.ghost = true; climbGhost(w, true) end
  w.jump, w.tc, w.landC, w.stopC, w.react = nil, nil, nil, nil, nil
  w.unfreezeAt = nil
  botFreeze(w, true)
  log('I', logTag, string.format('Wall run-up (Wall Run, the wall %.1f m ahead%s) - jump on the way up for a second push',
    d, realL and string.format('; an edge %.1f m up', realL.h) or '; no edge found'))
  return true
end

WUP_DJ_WINDOW = 0.12                     -- (no longer used: the second push can be jumped for all through the hold at the top)
WUP_TOP_HOLD = 0.6                       -- at the top of the run up and of the second push: held against the wall this long (s) - to look back and jump
WUP_DJ_LETGO = 0.32                      -- the second push: let go of this far into it, still rising (s)
WUP_TOP_VZ = 2.0                         -- the run up's speed up at its top (m/s)
WUP_LOOK_AWAY = 70                       -- running up a wall: the camera this far round from the wall (deg) - an arm reaches that way, jump kicks off toward it
function climbWallUpUpdate(C, w, cl, dt, jumpKey)
  local R, L = cl.clip, cl.L
  -- looking back / round, off the wall: the arm on that side reaches out the camera's way (as
  -- hanging), and jump kicks off the wall toward it - the ledge in view caught in the air
  local away, cfh = false, nil
  if w.camFwd and (w.clock or 0) - (w.camT or -1) < 0.5 then
    cfh = unit(hz(w.camFwd))
    if cfh then
      local Lw = UP:cross(L.F)
      local a = atan2(cfh:dot(Lw), cfh:dot(L.F))
      away = abs(a) > rad(WUP_LOOK_AWAY)
      local hr = cl.reach or { w = 0 }
      local rw = clampN((abs(a) - rad(WUP_LOOK_AWAY - 20)) / rad(40), 0, 1)
      hr.w = hr.w + clampN(rw - hr.w, -dt / 0.3, dt / 0.25)
      if rw > 0 then
        local pit = clampN(math.asin(clampN(w.camFwd:dot(UP), -1, 1)), rad(-20), rad(45))
        hr.side, hr.dir = a > 0 and 'Left' or 'Right', cfh * cos(pit) + UP * sin(pit)
      end
      cl.reach = hr
    end
  end
  if jumpKey and away and cfh and C.wjump then
    cl.wjDir = cfh
    log('I', logTag, 'Wall run-up: kicked off toward where you look' .. (climbLedgeInView(w, L, w.climbRoot) and ' - a ledge in view' or ''))
    cl.reach = nil
    return climbWallJump(C, w, cl, { { R, cl.f, 1 } })
  end
  if jumpKey then cl.dj = true end
  local P
  if cl.phase == 'wallup' then
    cl.f = min(wupReach(R), cl.f + dt * R.fps * cl.rate)
    P = L.E + toWorld(L, wupRoot(R, cl.f), false)
    if cl.f < cl.wEnd then
      local g = cl.start + toWorld(L, wupRoot(R, cl.f) - wupRoot(R, cl.fs), false)
      P = g + (P - g) * smooth01((cl.f - cl.fs) / max(1, cl.wEnd - cl.fs))
    end
    if cl.f >= wupReach(R) then
      cl.top = P
      if cl.dj then cl.phase, cl.t2 = 'wallup2', 0
      else cl.phase, cl.t2, cl.hold = 'wallup2', 0, true end
    end
  end
  if cl.phase == 'wallup2' then
    -- the second push on up, or - none - carried on up a little by his own speed; then held there
    -- against the wall WUP_TOP_HOLD s (the run up's end and the second push's), time to look back
    -- and jump off toward a ledge (or, the first time, to jump for the second push), then let go of
    cl.t2 = cl.t2 + dt
    if cl.hold and cl.dj and not cl.djDone then cl.hold, cl.t2, cl.top, cl.holdLog = nil, 0, cl.holdP or cl.top, nil end   -- (jumped up there: the second push from where he is)
    local vzUp, rise
    if cl.hold then
      -- (the run up's own speed at its top, slowing under gravity to a stop - and held there)
      cl.vz0 = cl.vz0 or WUP_TOP_VZ
      rise = cl.vz0 / 9.81
      local t = min(cl.t2, rise)
      P = cl.top + UP * max(0, cl.vz0 * t - 4.9 * t * t)
      vzUp = max(0, cl.vz0 - 9.81 * cl.t2)
      cl.holdP = P
    else
      -- (the push: the legs of Jump From Wall's kick off the face - bent, then driving him up)
      -- (straight into it - no wait with the legs bent: that was a stop at the top)
      cl.djDone = true
      rise = WUP_DJ_LETGO
      local u = clampN(cl.t2 / 0.4, 0, 1)
      P = cl.top + UP * (WUP_DJ_RISE * (1 - (1 - u) ^ 2))
      vzUp = WUP_DJ_RISE * 2 * (1 - u) / 0.4
      if cl.t2 > rise then
        -- (held where the push got him to, the rest of it given up)
        local uh = clampN(rise / 0.4, 0, 1)
        P = cl.top + UP * (WUP_DJ_RISE * (1 - (1 - uh) ^ 2))
        vzUp = 0
      end
    end
    if WUP_TOP_HOLD and WUP_TOP_HOLD > 0 and cl.t2 >= rise and not cl.holdLog then
      cl.holdLog = true
      log('I', logTag, string.format('Wall run-up: holding at the top %.1f s (%s) - look back and jump to kick off', WUP_TOP_HOLD, cl.hold and 'the run up' or 'the second push'))
    end
    cl.f = wupReach(R)
    if cl.t2 >= rise + (WUP_TOP_HOLD or 0) then
      -- nothing caught: off the wall, on up and back down by itself
      local out = { { R, cl.f, 1 } }
      w.wallUpEnd = w.clock or 0
      local r1, r2 = climbLetGo(w, cl, out)
      w.noCatchT = 0.3
      pcall(function()
        local v = scenetree.findObjectById(w.vid)
        local d = climbSafeVel(L.F * -1.4 + UP * max(0, vzUp or 0))
        if d then walkerVelocity(w, v, 0, d.x, d.y, d.z) end
      end)
      return r1, r2
    end
  end
  local out = { { R, cl.f, 1 } }
  local Wj = C.wjump
  if cl.phase == 'wallup2' and not cl.hold and Wj and botMask then
    -- (second push: the reach up top, Jump From Wall's legs below - its own turn taken out, he
    -- stays facing the wall)
    local B = botData()
    local fj = min((Wj.release or 14) + 2, 6 + cl.t2 * Wj.fps * 0.9)
    local cy = Wj.yaw and Wj.yaw[min(#Wj.yaw, max(1, floor(fj) + 1))] or 0
    out = { { R, cl.f, 1, false, nil, (botMask(B, false)) }, { Wj, fj, 1, false, -rad(cy), (botMask(B, true)) } }
  end
  local by = 0
  if w.L and w.B then by = atan2(L.F:dot(w.L), -L.F:dot(w.B)) end
  -- an edge within his hands: caught - hanging free a moment, then braced
  local rl = cl.realL
  if rl and cl.f >= 12 and P.z + (R.hands or WUP_HANDS) >= rl.top - 0.05 and C.sfh and C.sfh.root then
    local fsH = max(0, C.sfh.n - 14)
    cl.L = rl
    cl.phase, cl.clip, cl.f, cl.fs, cl.wEnd, cl.rate = 'grab', C.sfh, fsH, fsH, C.sfh.n - 1, 1.0
    cl.start, cl.fromDrop, cl.fast, cl.direct = P, true, nil, nil
    cl.back = max(CLIMB_BACK, cl.ballR + 0.35)
    if rl.vid and not cl.ghost then cl.ghost = true; climbGhost(w, true) end
    log('I', logTag, string.format('Wall run-up: caught the %.1f m edge', rl.h))
    return climbUpdate(C, w, 0)
  end
  w.climbRoot = P
  -- the walker under him, kept off the face
  local gOff = cl.gOff or WALK_GROUND
  local want = P + UP * (-(C.standH or 0.95) - gOff)
  local need = (cl.ballR or 0.37) + 0.06
  local bk = (want - L.E):dot(L.F * -1)
  if bk < need then want = want - L.F * (need - bk) end
  if want.z + gOff < L.floor then want.z = L.floor - gOff end
  w.climbWant = climbEaseWant(cl, want, dt)
  return out, by
end


-- a ledge squared up to the real face under its edge: the way it faces (its normal, from two rays
-- either side just under the top) and the edge where the face really is - not the way he came at
-- it. The hands go along the real edge and the body stays out of it, whatever the angle.
function climbAlignLedge(L, selfId)
  if not (L and L.E and L.F) then return L end
  local F = L.F
  local Lw = UP:cross(F)
  local best
  for _, dz in ipairs({ 0.12, 0.3 }) do
    local o = L.E - F * 0.7 - UP * dz
    local t1 = rayBox(o + Lw * 0.22, F, 1.4, selfId)
    local t2 = rayBox(o - Lw * 0.22, F, 1.4, selfId)
    if t1 and t2 then best = { o = o, t1 = t1, t2 = t2 }; break end
  end
  if not best then return L end
  local p1 = best.o + Lw * 0.22 + F * best.t1
  local p2 = best.o - Lw * 0.22 + F * best.t2
  local along = unit(hz(p1 - p2))
  if not along then return L end
  local n = along:cross(UP)
  if n:dot(F) < 0 then n = n * -1 end
  if n:dot(F) < cos(rad(60)) then return L end                        -- (a corner / something odd: as found)
  local mid = (p1 + p2) * 0.5
  local E = vec3(mid.x, mid.y, L.E.z)
  -- (the edge moved along the new face to where he'd have reached it)
  if (E - L.E):length() > 0.6 then return L end
  L.F, L.E = n, E
  return L
end


-- where the walker should be, its bob smoothed out (the camera rides on it): eased, ~0.06 s across
-- and ~0.1 s up / down
function climbEaseWant(cl, want, dt)
  -- (no lag: the walker kept right under the body - the camera does its own easing now)
  if not CLIMB_EASE_WANT then return want end
  local p = cl.wantS
  if not p or (want - p):length() > 1.5 then p = want
  elseif dt and dt > 0 then
    local kh, kv = 1 - math.exp(-dt / 0.06), 1 - math.exp(-dt / 0.1)
    p = vec3(p.x + (want.x - p.x) * kh, p.y + (want.y - p.y) * kh, p.z + (want.z - p.z) * kv)
  end
  cl.wantS = p
  return p
end
