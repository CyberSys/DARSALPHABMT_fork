-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-------------------------------------------------------------------------------
-- driverArms: the physics body (Ragdoll tab - "Physics body with muscles and reactions")
-- Knocked over, shoved or falling, his ragdoll's body is simulated as rigid parts with muscles
-- and reactions (luarag*.lua next to this file: the body, its physics, its behaviours - bracing, catching
-- his fall, stagger steps, rolling, the high fall, hurt on the ground...) and this part draws him where it
-- says. Each frame it's given the ground under him (a plane fitted to what's under his points) and the cars
-- near him (each as boxes following its profile - bumper, bonnet, roof - moving at its speed).
-- It can't load: his own ragdoll, as before.
-------------------------------------------------------------------------------
local abs, min, max, sqrt = math.abs, math.min, math.max, math.sqrt

MJ_PROFILE = 12                 -- each car's profile traced at this many points along its length
MJ_CAR_CLEAR = 0.14             -- (sloped planks: reaching down to this high off the ground, m)
MJ_MAX_CARS = 3
MJ_CAR_PLANKS = false           -- false: each car as a few upright boxes along its profile; true: sloped planks (bumper, bonnet, windscreen)
MJ_CAR_BOXES = 4                -- (the boxes: this many along its length, each as tall as its highest point)
MJ_LOG = false
-- the joints' own stiffness (1 = the model's): hit by a car - limp, then back a little; otherwise held loosely
MJ_MUSC_HIT = { 0.05, 0.3, 0.45 }   -- limp, from (s), back to
MJ_MUSC = 0.4
MJ_MUSCLES = true               -- his muscles aim for the ragdoll's target pose (false: plain joint springs)
MJ_STAGGER = true               -- a shove he can take: the body catches its balance - steps, arms out
MJ_STAGGER_V = { 0.35, 2.0 }    -- ... his stagger's speed: this share of the hit's, at most this (m/s)
-- TRIP: jogging / running, a foot catching on something low ahead (between these heights above his feet, m) -
-- he stumbles: catch-steps, or down on his hands
-- PUSHED BY A SLOW CAR: a car creeping into him (this slow, m/s) - hands on it, pushed back step by step
PHYS_PUSH_V = { 0.35, 2.0 }
-- LIMP: up again after a hard hit, he limps for a while - the harder, the longer (s) and the more
PHYS_LIMP_MIN = 0.15            -- (how hurt: 0 - 1; under this, no limp)
PHYS_LIMP_T = { 5, 10 }
PHYS_SLEEP_V = 0.3                       -- lying still: every part slower than this (m/s) ...
PHYS_SLEEP_T = 1.2                       -- ... this long (s): the body asleep (nil: never)

MJ = MJ or {}

local function mjLog(s) if MJ_LOG and not MJ.quiet then log('I', logTag, 'Physics body: ' .. s) end end

function mjOn() return cfg and cfg.walkMuJoCo == true end

-- the physics: its files loaded once, from next to this one
local function phys()
  if MJ.lua ~= nil then return MJ.lua or nil end
  MJ.lua = false
  local okL, res = pcall(function()
    local src = (debug and debug.getinfo) and debug.getinfo(1, 'S').source:gsub('^@', '') or ''
    local dir = src:match('^(.*[/\\])') or '/lua/ge/driverArms/'
    local function chunk(name)
      local path = dir .. name
      local text
      if readFile then local okR, t = pcall(readFile, path); if okR and type(t) == 'string' then text = t end end
      if not text then
        local f = io.open(path, 'r') or io.open(path:gsub('^/', ''), 'r')
        if f then text = f:read('*a'); f:close() end
      end
      if not text then error('missing ' .. path) end
      local fn, err = (loadstring or load)(text, '@' .. path)
      if not fn then error(err) end
      return fn()
    end
    local model = chunk('luarag_model.lua')
    local Phys = chunk('luarag_phys.lua')
    local LuaRag = chunk('luarag.lua')
    return LuaRag(model, Phys, function(s) mjLog(s) end)
  end)
  if okL and res then
    MJ.lua = res
    mjLog('ready')
  else
    mjLog('could not load: ' .. tostring(res))
  end
  return MJ.lua or nil
end

-- (a message to the physics: its answer)
local function ask(t)
  local L = phys()
  if not L then return nil end
  local okH, r = pcall(L.handle, t)
  if not okH then mjLog(tostring(r)); return nil end
  return r
end

function mjReady() return mjOn() and phys() ~= nil end
function mjTick() if mjOn() then phys() end end

-- the ground under him: a plane through what's under his points (least squares z = a x + b y + c)
-- (only the ground he's actually on / about to meet: a surface found ABOVE a point - a thin slab, an
-- overhang it's under - isn't ground for it; and with some of him over a ledge and some over a drop, the
-- plane is fitted to the near one alone - the nearest ground under any of him and what's level with it.
-- Fitted across both, the plane came out tilted through his body, pushing him out of it every step:
-- caught on the edge of a thin ledge, he was fired up into the air)
PHYS_GROUND_ABOVE = 0.1                  -- a point's ground more than this above it: not ground (m)
PHYS_GROUND_BAND = 0.25                  -- the ground under his points this close to the nearest one's: the same ground (m)
-- (0.4 took a kerb's top and the road beside it as one ground: a plane tilted through him at its edge)
PHYS_GROUND_SLOPE = 0.58                 -- the ground fitted no steeper than this (tan - 30 degrees)
local groundUse = {}
local function groundPlane(rg)
  local pts = rg.pts
  local pel = pts[rg.idx.Hips].p
  -- (the nearest ground under him: the smallest gap between a point and its ground)
  local ref, best = nil, 1e9
  for i, P in ipairs(pts) do
    groundUse[i] = false
    if P.floor and P.floor > -1e8 and P.floor - P.p.z <= PHYS_GROUND_ABOVE then
      local gap = P.p.z - P.floor
      if gap < best then best, ref = gap, P.floor end
    end
  end
  for i, P in ipairs(pts) do
    if ref and P.floor and P.floor > -1e8 and P.floor - P.p.z <= PHYS_GROUND_ABOVE and math.abs(P.floor - ref) <= PHYS_GROUND_BAND then groundUse[i] = true end
  end
  local sx, sy, sxx, syy, sxy, sz, sxz, syz, n = 0, 0, 0, 0, 0, 0, 0, 0, 0
  for i, P in ipairs(pts) do
    if groundUse[i] then
      local x, y, z = P.p.x - pel.x, P.p.y - pel.y, P.floor
      sx, sy, sxx, syy, sxy, sz, sxz, syz, n = sx + x, sy + y, sxx + x * x, syy + y * y, sxy + x * y, sz + z, sxz + x * z, syz + y * z, n + 1
    end
  end
  if n == 0 then return { pel.z - 50, 0, 0, 1 } end
  local a, b, c = 0, 0, sz / n
  if n >= 4 then
    -- (normal equations, Cramer)
    local m = { { sxx, sxy, sx }, { sxy, syy, sy }, { sx, sy, n } }
    local r = { sxz, syz, sz }
    local function det(M) return M[1][1] * (M[2][2] * M[3][3] - M[2][3] * M[3][2]) - M[1][2] * (M[2][1] * M[3][3] - M[2][3] * M[3][1]) + M[1][3] * (M[2][1] * M[3][2] - M[2][2] * M[3][1]) end
    local D = det(m)
    if abs(D) > 1e-6 then
      local function col(k) local M = { { m[1][1], m[1][2], m[1][3] }, { m[2][1], m[2][2], m[2][3] }, { m[3][1], m[3][2], m[3][3] } }; for i = 1, 3 do M[i][k] = r[i] end; return det(M) / D end
      a, b, c = col(1), col(2), col(3)
      -- (no steeper than PHYS_GROUND_SLOPE - a wall or a mesh edge under one point isn't the ground)
      local s = sqrt(a * a + b * b)
      if s > PHYS_GROUND_SLOPE then a, b = a * PHYS_GROUND_SLOPE / s, b * PHYS_GROUND_SLOPE / s end
    end
  end
  local l = sqrt(a * a + b * b + 1)
  return { c, -a / l, -b / l, 1 / l }
end

-- a rotation matrix (columns) as a quaternion w, x, y, z
local function quatCols(X, Y, Z)
  local m00, m01, m02 = X.x, Y.x, Z.x
  local m10, m11, m12 = X.y, Y.y, Z.y
  local m20, m21, m22 = X.z, Y.z, Z.z
  local tr = m00 + m11 + m22
  local w, x, y, z
  if tr > 0 then
    local s = sqrt(tr + 1) * 2
    w, x, y, z = 0.25 * s, (m21 - m12) / s, (m02 - m20) / s, (m10 - m01) / s
  elseif m00 > m11 and m00 > m22 then
    local s = sqrt(1 + m00 - m11 - m22) * 2
    w, x, y, z = (m21 - m12) / s, 0.25 * s, (m01 + m10) / s, (m02 + m20) / s
  elseif m11 > m22 then
    local s = sqrt(1 + m11 - m00 - m22) * 2
    w, x, y, z = (m02 - m20) / s, (m01 + m10) / s, 0.25 * s, (m12 + m21) / s
  else
    local s = sqrt(1 + m22 - m00 - m11) * 2
    w, x, y, z = (m10 - m01) / s, (m02 + m20) / s, (m12 + m21) / s, 0.25 * s
  end
  return { w, x, y, z }
end

-- a car's frame from its box: across, along (its length), up; half sizes the same way
local function carFrame(V)
  local ax, ex = V.ax, V.ex
  local ui, best = 1, -1
  for k = 1, 3 do if abs(ax[k].z) > best then ui, best = k, abs(ax[k].z) end end
  local o = {}
  for k = 1, 3 do if k ~= ui then o[#o + 1] = k end end
  local li, wi = o[1], o[2]
  if ex[o[2]] > ex[o[1]] then li, wi = o[2], o[1] end
  local U = ax[ui].z < 0 and ax[ui] * -1 or ax[ui]
  local Ln = ax[li]
  local X = Ln:cross(U)                                         -- (right-handed: across = along x up)
  return X, Ln, U, ex[wi], ex[li], ex[ui]
end

-- its profile, once a ragdoll: how high its top is along its length (car-local, from its bottom),
-- traced down on to its real collision mesh; no mesh - the box
local function carProfile(rg, V)
  rg.mjProf = rg.mjProf or {}
  local pr = rg.mjProf[V.id]
  if pr then return pr end
  local X, L, U, hw, hl, hh = carFrame(V)
  pr = {}
  local n = MJ_PROFILE
  for s = 1, n do
    local y = -hl + 0.03 + (s - 1) * ((2 * hl - 0.06) / (n - 1))
    local top = 2 * hh
    if vehMeshRay then
      local hi = 0
      for _, xo in ipairs({ 0, -0.45, 0.45 }) do
        local o = V.c + L * y + X * (hw * xo) + U * (hh + 0.3)
        local t = vehMeshRay(V.id, o, U * -1, 2 * hh + 0.3)
        if t then hi = max(hi, 2 * hh + 0.3 - t) end
      end
      if hi > 0.15 then top = min(2 * hh, hi) end
    end
    pr[s] = { y = y, top = top }
  end
  rg.mjProf[V.id] = pr
  return pr
end

-- the cars near him, as boxes for the physics
local function carsMsg(rg, vehs)
  local out = {}
  local pel = rg.pts[rg.idx.Hips].p
  table.sort(vehs, function(a, b) return (a.c - pel):length() < (b.c - pel):length() end)
  for i = 1, min(#vehs, MJ_MAX_CARS) do
    local V = vehs[i]
    if V.ax and V.ex then
      local okP, pr = pcall(carProfile, rg, V)
      local X, L, U, hw, hl, hh = carFrame(V)
      local bottom = V.c - U * hh
      local vel = { V.vel.x, V.vel.y, V.vel.z }
      if okP and pr and #pr >= 2 and not MJ_CAR_PLANKS then
        -- upright boxes, bottom to top, each over a stretch of the profile
        local nb = max(1, min(MJ_CAR_BOXES, #pr))
        local per = #pr / nb
        for k = 1, nb do
          local i0, i1 = math.floor((k - 1) * per) + 1, math.floor(k * per)
          local y0, y1, top = pr[i0].y, pr[i1].y, 0
          for j = i0, i1 do top = max(top, pr[j].top) end
          if k == 1 then y0 = -hl end
          if k == nb then y1 = hl end
          local mid = bottom + L * ((y0 + y1) * 0.5) + U * (top * 0.5)
          out[#out + 1] = { id = V.id, k = k, p = { mid.x, mid.y, mid.z }, q = quatCols(X, L, U),
                            h = { hw, max(0.05, (y1 - y0) * 0.5), top * 0.5 }, v = vel }
        end
      elseif okP and pr and #pr >= 2 then
        for k = 1, #pr - 1 do
          local a, b = pr[k], pr[k + 1]
          local dy, dz = b.y - a.y, b.top - a.top
          local len = sqrt(dy * dy + dz * dz)
          if len > 1e-3 then
            local ca, sa = dy / len, dz / len
            local along = L * ca + U * sa
            local nrm = U * ca - L * sa
            local deep = max(0.2, min(a.top, b.top) - MJ_CAR_CLEAR)
            local mid = bottom + L * ((a.y + b.y) * 0.5) + U * ((a.top + b.top) * 0.5) - nrm * (deep * 0.5)
            out[#out + 1] = { id = V.id, k = k, p = { mid.x, mid.y, mid.z }, q = quatCols(X, along, nrm),
                              h = { hw, len * 0.5 + 0.02, deep * 0.5 }, v = vel }
          end
        end
      else
        local c = V.c
        out[#out + 1] = { id = V.id, k = 1, p = { c.x, c.y, c.z }, q = quatCols(X, L, U), h = { hw, hl, hh }, v = vel }
      end
    end
  end
  return out
end

local function musc(rg)
  if rg.carId then
    local m0, t1, m1 = MJ_MUSC_HIT[1], MJ_MUSC_HIT[2], MJ_MUSC_HIT[3]
    if rg.t < t1 then return m0 end
    return min(m1, m0 + (m1 - m0) * (rg.t - t1) / 0.6)
  end
  return MJ_MUSC
end

-- the pose his muscles aim for this frame (the ragdoll's own target: flail / reach for the ground / lying /
-- rolling poses, the hit's animation blended in) and how strong each part is. Directions in the torso's
-- frame: x his left, y his back, z up his spine.
-- the air's clip pose (ragAirTarget), as the physics body takes a target
-- (the messages' tables: one set per ragdoll, refilled each frame - the physics reads them that frame)
local function fill6(t, a, b, c, d, e, f)
  t = t or {}
  t[1], t[2], t[3], t[4], t[5], t[6] = a, b, c, d, e, f
  return t
end
local function fill3(t, a, b, c)
  t = t or {}
  t[1], t[2], t[3] = a, b, c
  return t
end
local function nzV(v) local l = v:length(); return l > 1e-6 and v * (1 / l) or v end
local function airTargetMsg(rg)
  local req = rg.airReq
  if not (req and req.clip and ragAirTarget) then return nil end
  local okA, tg = pcall(ragAirTarget, rg, req)
  if not (okA and tg) then return nil end
  local out = rg.airMsgBuf
  if not out then out = {}; rg.airMsgBuf = out end
  for _, L in ipairs(rg.limbs or {}) do
    local nm = rg.pts[L[1]].name
    local d = tg.dirs[nm]
    if d then out[nm] = fill6(out[nm], d[1].x, d[1].y, d[1].z, d[2].x, d[2].y, d[2].z) else out[nm] = nil end
  end
  out.head = fill3(out.head, tg.head.x, tg.head.y, tg.head.z)
  return out, tg.str
end
local function targetMsg(rg)
  local tg = rg.target
  if not tg then return nil end
  -- (refilled in place: the old tables' numbers overwritten, not new ones made - their keys cleared below
  -- only by the limbs' own: the same set every frame)
  local out = rg.tgtMsgBuf
  if not out then out = {}; rg.tgtMsgBuf = out end
  local hd, hw = rg.hitDirs, rg.hitW or 0
  for _, L in ipairs(rg.limbs or {}) do
    local nm = rg.pts[L[1]].name
    local d = tg.dirs[nm]
    if d then
      local u, l = d[1], d[2]
      if hd and hw > 0 and hd[L] then u, l = nzV(u * (1 - hw) + hd[L][1] * hw), nzV(l * (1 - hw) + hd[L][2] * hw) end
      out[nm] = fill6(out[nm], u.x, u.y, u.z, l.x, l.y, l.z)
    else out[nm] = nil end
  end
  out.head = fill3(out.head, tg.head.x, tg.head.y, tg.head.z)
  local limpK = 1
  if rg.carId and RAG_HIT_LIMP_T then limpK = min(1, max(0, (rg.t - RAG_HIT_LIMP_T) / 0.3)) end
  if rg.landLimpT then limpK = limpK * min(1, max(0.1, (rg.t - rg.landLimpT - RAG_LAND_LIMP_T) / 0.4)) end
  local relax = rg.settle and 1 or (1 - 0.85 * min(1, max(0, ((rg.stillT or 0) - RAG_SETTLE_T) / 0.5)))
  local armK = (rg.flying and RAG_AIR_ARMS or 1) * limpK * relax
  local legK = (rg.flying and RAG_AIR_DRIVE or 1) * limpK * relax
  -- (settling: limp while letting go of what he was doing, then the muscles coming back over 0.4 s)
  if rg.settle then
    local st = rg.settle.t or 0
    local sk = st < 0 and 0.12 or (0.12 + 0.88 * smooth(clampN(st / 0.4, 0, 1)))
    armK, legK, relax = armK * sk, legK * sk, relax * sk
  end
  local hitK = (hd and hw > 0) and hw or 0                      -- (the hit's animation: at full strength)
  local str = rg.tgtStrBuf or {}
  rg.tgtStrBuf = str
  str[1], str[2], str[3], str[4] = tg.str[1] * armK, tg.str[2] * limpK * relax, tg.str[3] * armK, tg.str[4] * legK
  if hitK > 0 then for j = 1, 4 do str[j] = str[j] * (1 - hitK) + hitK end end
  return out, str
end

-- the ragdoll started: his pose and speed to the physics (called at the end of ragdollStart)
function mjRagStart(w, pushW, why)
  local rg = w.rag
  if not (rg and mjOn() and phys()) then return end
  MJ.n = (MJ.n or 0) + 1
  local id = MJ.n
  local pts, vel = {}, {}
  for _, P in ipairs(rg.pts) do pts[P.name] = { P.p.x, P.p.y, P.p.z } end
  -- (his speed: as he was moving - a car's hit is the car's own to give, in there)
  local v
  if (rg.carId or MJ.whyNext) and w.vWorld then v = w.vWorld
  else
    local h = 1 / (60 * RAG_SUBSTEPS)
    local s, n = vec3(0, 0, 0), 0
    for _, P in ipairs(rg.pts) do s = s + (P.p - P.pp) / h; n = n + 1 end
    v = s / max(1, n)
  end
  vel.Hips = { v.x, v.y, v.z }
  local okV, vehs = pcall(function() return ragNearVehicles and ragNearVehicles(w, rg.pts[rg.idx.Hips].p) or {} end)
  local feetZ = w.refPos.z + (w.ballStand or -0.66)
  local Lw, Bw = w.L or vec3(1, 0, 0), w.B or vec3(0, 1, 0)
  local push = (not rg.carId and pushW) and { pushW.x, pushW.y, pushW.z } or nil
  why = MJ.whyNext or why or (rg.carId and 'car') or rg.why
  MJ.whyNext = nil
  local r = ask({ t = 'start', id = id, pts = pts, vel = vel, ground = { feetZ, 0, 0, 1 }, cars = okV and carsMsg(rg, vehs) or {},
         L = { Lw.x, Lw.y, Lw.z }, B = { Bw.x, Bw.y, Bw.z }, feet = feetZ, push = push, why = why,
         dropH = w.hAbove,                                            -- (how far down the real ground is: the start's ground is under his feet)
         muscK = (w.dead and HEALTH_DEAD_MUSC) or (cfg and cfg.ragMuscle or 1), launchK = cfg and cfg.ragLaunch or 1, launchFrom = cfg and cfg.ragLaunchFrom or 18,
         tumbleK = cfg and cfg.ragTumble or 1,
         carPush = MJ.carPushNext, hurtOn = not (cfg and cfg.ragHurt == false), water = swimSurface and swimSurface(w, true) or nil })
  MJ.carPushNext = nil
  if not r then return end
  rg.mj = { id = id, sent = 0, last = nil, frames = 0, cpu = 0 }
  mjLog(string.format('started (%s)', rg.carId and ('hit by vehicle ' .. tostring(rg.carId)) or tostring(why or 'knocked over')))
end

-- each frame, after his own ragdoll's step (called from ragdollStep): the world in, the body's points out
function mjRagStep(w, rg, dt, vehs)
  local mj = rg.mj
  if not mj then return end
  -- (lying still a while: the body asleep - not simulated, held as it lies, nothing to work out each frame
  -- till something comes near (a car) - it cost the whole frame rate just lying there waiting for the jump key)
  if mj.asleep then
    local wake = false
    if rg.settle or rg.mjKicks then wake = true end                  -- (a bullet into him - 35_health)
    for _, V in ipairs(vehs or {}) do
      if V.vel and V.vel:length() > 0.3 then wake = true end
      if rg.vehTouch and rg.vehTouch[V.id] then wake = true end
    end
    if not wake and mj.last then
      for _, P in ipairs(rg.pts) do
        local q = mj.last[P.name]
        if q then P.p = q; P.pp = q end
      end
      return
    end
    mj.asleep = nil
    mj.stillT = 0
    mjLog(string.format('awake again at %.1f s', rg.t))
  end
  mj.sent = mj.sent + 1
  local okC, cars = pcall(carsMsg, rg, vehs or {})
  local okT, tgt, str = pcall(targetMsg, rg)
  if not okT then tgt, str = nil, nil end
  local okA, airTgt, airStr = pcall(airTargetMsg, rg)
  if not okA then airTgt, airStr = nil, nil end
  local c0 = os.clock()
  local r = ask({ t = 'step', id = mj.id, n = mj.sent, dt = dt, ground = groundPlane(rg), cars = okC and cars or {}, musc = musc(rg),
         tgt = MJ_MUSCLES and tgt or nil, str = str, tti = rg.tti, fly = rg.flying and true or false,
         muscK = (w.dead and HEALTH_DEAD_MUSC) or (cfg and cfg.ragMuscle or 1), water = (not w.bodyOnly) and swimSurface and swimSurface(w, true) or nil,
         airTgt = airTgt, airStr = airStr, settle = rg.settle and true or nil, settleWhole = rg.settle and rg.settle.whole or nil,
         localGround = (cfg == nil or cfg.ragLocalGround ~= false) or nil, kicks = rg.mjKicks })
  rg.mjKicks = nil
  mj.cpu = mj.cpu + (os.clock() - c0)
  if not (r and r.pts) then
    mjLog(string.format('stopped at %.1f s - his own ragdoll from here', rg.t))
    rg.mj = nil
    return
  end
  -- (a bad answer - not a number, or parts flung metres apart: never drawn - the mesh would vanish, the
  -- walker under him thrown off; his own ragdoll carries on from the last good pose)
  do
    local hp = r.pts.Hips
    local bad = not hp
    if hp then
      for k, q in pairs(r.pts) do
        local dx, dy, dz = q[1] - hp[1], q[2] - hp[2], q[3] - hp[3]
        local d2 = dx * dx + dy * dy + dz * dz
        if d2 ~= d2 or d2 > 4.0 or q[1] ~= q[1] or q[2] ~= q[2] or q[3] ~= q[3] or math.abs(q[3]) > 1e5 then bad = k; break end
      end
    end
    if bad then
      mjLog(string.format('bad pose at %.1f s (%s) - his own ragdoll from here', rg.t, tostring(bad)))
      rg.mj = nil
      return
    end
  end
  mj.frames = mj.frames + 1
  -- (his points where the body is; their speed - for the rest of the ragdoll's checks - from the body's
  -- move since the last frame)
  local h = rg.h or dt / RAG_SUBSTEPS
  local last = mj.last
  for _, P in ipairs(rg.pts) do
    local q = r.pts[P.name]
    if q then
      local p = vec3(q[1], q[2], q[3])
      local lp = last and last[P.name]
      local v = (lp and dt > 0) and (p - lp) / dt or (P.p - P.pp) / h
      P.p = p
      P.pp = p - v * h
    end
  end
  -- (how still he is: every point under PHYS_SLEEP_V for PHYS_SLEEP_T - asleep)
  local fastest = 0
  if last then
    for k, q in pairs(r.pts) do
      local lp = last[k]
      if lp and dt > 0 then
        local dx, dy, dz = q[1] - lp.x, q[2] - lp.y, q[3] - lp.z
        local s_ = sqrt(dx * dx + dy * dy + dz * dz) / dt
        if s_ > fastest then fastest = s_ end
      end
    end
  end
  -- (kept and refilled - its vectors set in place, not new ones every frame)
  local nl = mj.last or {}
  for k, q in pairs(r.pts) do
    local e = nl[k]
    if e then e.x, e.y, e.z = q[1], q[2], q[3] else nl[k] = vec3(q[1], q[2], q[3]) end
  end
  mj.last = nl
  if last and fastest < PHYS_SLEEP_V and rg.t > 1.5 and not r.standing then mj.stillT = (mj.stillT or 0) + dt else mj.stillT = 0 end
  if PHYS_SLEEP_T and mj.stillT > PHYS_SLEEP_T then
    mj.asleep = true
    mjLog(string.format('lying still at %.1f s - asleep till something comes near', rg.t))
  end
  -- (how hurt he is - for the limp once he's up again)
  if r.hurt then mj.hurt, mj.hurtSide = r.hurt, r.hurtSide end
  -- (the air pose it's on, if it's one from a clip: its target sent with the next step)
  if r.air then
    if not (rg.airReq and rg.airReq.clip == r.air and (r.airT or 0) >= (rg.airReq.t or 0)) then rg.airReqN = (rg.airReqN or 0) + 1 end
    rg.airReq = { clip = r.air, t = (r.airT or 0) + dt, n = rg.airReqN }
  else rg.airReq = nil end
  -- (the body back on its feet - it caught its balance: he walks on, no get-up)
  if r.standing and not mj.standing then
    mj.standing = true
    mjLog(string.format('back on his feet at %.1f s - walking on', rg.t))
    rg.standUp = true
  end
end

function mjRagEnd(rg, w)
  local mj = rg and rg.mj
  if not mj then return end
  ask({ t = 'end', id = mj.id })
  mjLog(string.format('ended after %.1f s - %d frames, %.2f ms a frame', rg.t or 0, mj.frames, mj.cpu * 1000 / max(1, mj.frames)))
  -- (hurt: he limps a while once he's up)
  if w and (mj.hurt or 0) >= PHYS_LIMP_MIN then
    w.limpPending = { k = min(1, mj.hurt), side = mj.hurtSide or 'r' }
  end
  rg.mj = nil
end

-- a shove he can take: the body staggers and catches itself (true: it's taken it; false: the mod's own
-- stagger animation, as before). dirW: the way he's pushed (world), hard: the hit's speed (m/s)
function mjStagger(w, dirW, hard)
  if not (MJ_STAGGER and mjReady() and ragdollStart) then return false end
  local d = vec3(dirW.x, dirW.y, 0)
  if d:length() < 1e-3 then return false end
  local v = min(MJ_STAGGER_V[2], hard * MJ_STAGGER_V[1])
  local pushW = d:normalized() * v
  if not ragdollStart(w, pushW, 'stagger') then return false end
  if not (w.rag and w.rag.mj) then
    w.rag = nil; botFreeze(w, false); if climbGhost then climbGhost(w, false) end
    return false
  end
  mjLog(string.format('staggered (%.1f m/s) - catching his balance', v))
  return true
end

-- PUSHED BY A SLOW CAR: hands on it, pushed back with it, staying up (true: the body has him)
function physCarPush(w, other)
  if not (mjReady() and ragdollStart and other and other.vel) then return false end
  local cv = vec3(other.vel.x, other.vel.y, 0)
  MJ.whyNext = 'carpush'
  MJ.carPushNext = { cv.x, cv.y }
  if not ragdollStart(w, cv, 'carpush') then MJ.whyNext, MJ.carPushNext = nil, nil; return false end
  MJ.whyNext = nil
  if not (w.rag and w.rag.mj) then
    w.rag = nil; botFreeze(w, false); if climbGhost then climbGhost(w, false) end
    return false
  end
  mjLog(string.format('pushed by a slow car (%.1f m/s) - hands on it', cv:length()))
  return true
end

-- (kept for the walker's per-frame check: nothing to do but have the physics loaded)
-- WARM-UP: once loaded, a few seconds of an unseen fall (far overhead, a few frames' worth each frame, no
-- log) - LuaJIT compiles the physics then, not on his first real ragdoll (that showed as a hitch)
PHYS_WARM_FRAMES = 90
PHYS_WARM_PER = 1                        -- (warming up: this many steps a frame - one, so no frame spikes; ~1.5 s in all)
local function physWarm(w)
  local wm = MJ.warm
  if wm == 'done' or w.rag or not (w.poseH and w.refPos and w.L and w.B) then return end
  local L = phys()
  if not L then return end
  local B = botData and botData()
  if not B then return end
  MJ.quiet = true
  pcall(function()
    if not wm then
      local up = w.U or vec3(0, 0, 1)
      local pts = {}
      for _, nm in ipairs({ 'Hips', 'Spine2', 'Head', 'LeftArm', 'LeftForeArm', 'LeftHand', 'RightArm', 'RightForeArm', 'RightHand',
                            'LeftUpLeg', 'LeftLeg', 'LeftFoot', 'LeftToeBase', 'RightUpLeg', 'RightLeg', 'RightFoot', 'RightToeBase' }) do
        local h = B.idx[nm] and w.poseH[B.idx[nm]]
        if not h then error('no ' .. nm) end
        pts[nm] = { h.x, h.y, h.z + 500 }
      end
      L.handle({ t = 'start', id = -1, pts = pts, vel = { Hips = { 1, 2, 0 } }, ground = { 0, 0, 0, 1 }, cars = {}, why = 'fall', feet = 499, L = { 1, 0, 0 }, B = { 0, 1, 0 }, fitIters = 24 })
      wm = { n = 0 }
      MJ.warm = wm
      return                                   -- (the start - its pose fitted - a frame of its own)
    end
    for k = 1, PHYS_WARM_PER do
      wm.n = wm.n + 1
      -- (the ground coming up under him for the last of it: landing, rolling, lying hurt compiled too)
      local gz = wm.n > PHYS_WARM_FRAMES * 0.5 and 497.5 or 0
      L.handle({ t = 'step', id = -1, dt = 1 / 60, ground = { gz, 0, 0, 1 }, cars = {}, musc = 0.4, tti = 1, fly = false })
      if wm.n >= PHYS_WARM_FRAMES then break end
    end
  end)
  if not MJ.warm or (MJ.warm ~= 'done' and MJ.warm.n >= PHYS_WARM_FRAMES) then
    pcall(L.handle, { t = 'end', id = -1 })
    MJ.warm = 'done'
  end
  MJ.quiet = nil
end

function mjFlinchCheck(w)
  if not mjOn() then return false end
  -- (the physics loaded - its scripts compiled - a frame of its own; then warmed up a step a frame)
  if MJ.lua == nil then
    local t0 = perfT and perfT()
    phys()
    if t0 then perfAdd('physics body: loading', t0) end
    return false
  end
  if MJ.warm ~= 'done' then
    local t0 = perfT and perfT()
    pcall(physWarm, w)
    if t0 then perfAdd('physics body: warming up', t0) end
  end
  return false
end
