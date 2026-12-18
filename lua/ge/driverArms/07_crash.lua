-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 7: crashes: thrown about, collisions with the cabin and his own body, rollovers
-- Loaded by lua/ge/extensions/driverArms.lua; all parts share one environment, so a name
-- defined at the top level of one part is visible in all the others.
local abs, min, max, sin, cos, rad, sqrt, pi, floor = math.abs, math.min, math.max, math.sin, math.cos, math.rad, math.sqrt, math.pi, math.floor
local atan2 = math.atan2 or math.atan
local pairs, ipairs, type, tostring, tonumber, pcall, setmetatable, next, select = pairs, ipairs, type, tostring, tonumber, pcall, setmetatable, next, select
local math, table, string = math, table, string

-------------------------------------------------------------------------------
-- Crashes. On a hard impact the hands let go: each hand is a weight on the end of the arm,
-- flung about by what the car does (g-forces, rollovers), kept inside the cabin. After a
-- moment he pulls his arms in and braces (arms crossed over the chest), feet off the
-- pedals, until you recover (key / button / throttle once stopped) or reset the car.
-------------------------------------------------------------------------------
-- The car's own physics shell near the driver (doors, roof, pillars, floor, firewall): the
-- triangles the game collides with, read live so a crushed roof / door pushes the arms too.
-- Normals are flipped once (undamaged car) to point into the cabin.
function crashShell(veh, ref, L, B, U, eye)
  local sh = state.crashShell
  if not sh then
    sh = { tris = {}, nodes = {} }
    state.crashShell = sh
    local vmd = core_vehicle_manager and core_vehicle_manager.getVehicleData(state.vid)
    local vd = vmd and vmd.vdata
    if not (vd and vd.triangles and vd.nodes) then return sh end
    local iRef = toV(veh:getInitialNodePosition(state.refId))
    local iL, iB, iU = basisFrom(iRef, toV(veh:getInitialNodePosition(state.leftId)), toV(veh:getInitialNodePosition(state.backId)))
    local function iloc(cid)
      local okI, p = pcall(function() return toV(veh:getInitialNodePosition(cid)) end)
      if not okI or not p then return nil end
      local d = p - iRef
      return vec3(d:dot(iL), d:dot(iB), d:dot(iU))
    end
    local cache = {}
    local function at(cid) if cache[cid] == nil then cache[cid] = iloc(cid) or false end return cache[cid] or nil end
    local centre = eye + vec3(0, 0.15, -0.35)                    -- middle of the driver's space
    for _, t in pairs(vd.triangles) do
      local i1, i2, i3 = t.id1 or t[1], t.id2 or t[2], t.id3 or t[3]
      if type(i1) == 'number' and type(i2) == 'number' and type(i3) == 'number' and i1 ~= i2 and i2 ~= i3 and i1 ~= i3 then
        local a, b, c = at(i1), at(i2), at(i3)
        if a and b and c then
          local m = (a + b + c) * (1 / 3)
          if (m - centre):length() < 1.15 then
            local n = (b - a):cross(c - a)
            if n:length() > 1e-6 then
              local flip = n:dot(centre - a) < 0
              local rad0 = max((a - m):length(), (b - m):length(), (c - m):length())
              sh.tris[#sh.tris + 1] = { i1, i2, i3, flip = flip, maxR = max(SHELL_MAXR, rad0 * 1.6) }
              sh.nodes[i1], sh.nodes[i2], sh.nodes[i3] = true, true, true
            end
          end
        end
      end
    end
    log('I', logTag, 'Crash collision: ' .. #sh.tris .. ' cabin shell triangles')
  end
  -- already updated this frame (the body and the arms both ask); once the car has come to
  -- rest after the crash nothing moves, so the shell is only re-read twice a second
  if sh.live and (sh.frameT == state.time or (state.crashSettled and state.time - sh.frameT < 0.5)) then return sh end
  sh.frameT = state.time
  -- live node positions, car-local (plain numbers: this runs over every shell node)
  local lx, ly, lz = sh.lx or {}, sh.ly or {}, sh.lz or {}
  sh.lx, sh.ly, sh.lz = lx, ly, lz
  local vx, vy, vz = veh:getPositionXYZ()
  local ox, oy, oz = vx - ref.x, vy - ref.y, vz - ref.z
  local Lx, Ly, Lz, Bx, By, Bz, Ux, Uy, Uz = L.x, L.y, L.z, B.x, B.y, B.z, U.x, U.y, U.z
  local getN = veh.getNodePositionXYZ
  local moved = 0
  for cid in pairs(sh.nodes) do
    local okP, x, y, z = pcall(getN, veh, cid)
    if okP and x then
      local dx, dy, dz = ox + x, oy + y, oz + z
      local nx, ny, nz = dx * Lx + dy * Ly + dz * Lz, dx * Bx + dy * By + dz * Bz, dx * Ux + dy * Uy + dz * Uz
      local px = lx[cid]
      if px then moved = max(moved, abs(nx - px) + abs(ny - ly[cid]) + abs(nz - lz[cid])) end
      lx[cid], ly[cid], lz[cid] = nx, ny, nz
    else
      lx[cid] = nil
    end
  end
  sh.live = true
  -- the cabin still being crushed (something landed on the car...): not at rest after all
  if moved > (state.crashSettled and 0.01 or 0.003) then state.crashSettled, state.crashStillT = false, 0 end
  -- per triangle, once a frame: middle, size, inward normal and the numbers the point test
  -- needs; and a coarse grid so each test only looks at the triangles near it
  -- (the grid's cells kept from the last time and emptied, not made anew: a frame's worth of new tables for
  -- the garbage collector each time otherwise)
  local grid = sh.grid or {}
  for _, cl in pairs(grid) do for i = #cl, 1, -1 do cl[i] = nil end end
  local CELL = SHELL_CELL
  -- a wrecked car: torn-off pieces (far away) and stretched-out triangles (a node ripped away)
  -- are not cabin walls any more, and a huge triangle would fill thousands of grid cells
  local cen = eye + vec3(0, 0.15, -0.35)
  local cx0, cy0, cz0 = cen.x, cen.y, cen.z
  local FAR2 = SHELL_FAR * SHELL_FAR
  for _, t in ipairs(sh.tris) do
    local i1, i2, i3 = t[1], t[2], t[3]
    local ax, bx, cx = lx[i1], lx[i2], lx[i3]
    t.ok = false
    if ax and bx and cx then
      local ay, az, by, bz, cy, cz = ly[i1], lz[i1], ly[i2], lz[i2], ly[i3], lz[i3]
      local e1x, e1y, e1z = bx - ax, by - ay, bz - az
      local e2x, e2y, e2z = cx - ax, cy - ay, cz - az
      local nx, ny, nz = e1y * e2z - e1z * e2y, e1z * e2x - e1x * e2z, e1x * e2y - e1y * e2x
      local nl = sqrt(nx * nx + ny * ny + nz * nz)
      if nl > 1e-6 then
        local d00 = e1x * e1x + e1y * e1y + e1z * e1z
        local d01 = e1x * e2x + e1y * e2y + e1z * e2z
        local d11 = e2x * e2x + e2y * e2y + e2z * e2z
        local den = d00 * d11 - d01 * d01
        if den > 1e-9 then
          local mx, my, mz = (ax + bx + cx) / 3, (ay + by + cy) / 3, (az + bz + cz) / 3
          local fx, fy, fz = mx - cx0, my - cy0, mz - cz0
          if fx * fx + fy * fy + fz * fz > FAR2 or d00 > 4 * t.maxR * t.maxR or d11 > 4 * t.maxR * t.maxR then den = -1 end
        end
        if den > 1e-9 then
          local mx, my, mz = (ax + bx + cx) / 3, (ay + by + cy) / 3, (az + bz + cz) / 3
          local f = (t.flip and -1 or 1) / nl
          t.ok = true
          t.mx, t.my, t.mz = mx, my, mz
          local ra = (ax - mx) * (ax - mx) + (ay - my) * (ay - my) + (az - mz) * (az - mz)
          local rb = (bx - mx) * (bx - mx) + (by - my) * (by - my) + (bz - mz) * (bz - mz)
          local rc = (cx - mx) * (cx - mx) + (cy - my) * (cy - my) + (cz - mz) * (cz - mz)
          t.rad = sqrt(max(ra, rb, rc))
          if t.rad > t.maxR then t.ok = false end            -- stretched out: torn
          t.ax, t.ay, t.az = ax, ay, az
          t.e1x, t.e1y, t.e1z, t.e2x, t.e2y, t.e2z = e1x, e1y, e1z, e2x, e2y, e2z
          t.nx, t.ny, t.nz = nx * f, ny * f, nz * f
          t.d00, t.d01, t.d11, t.den = d00, d01, d11, den
          t.tolB = min(0.08, 0.015 / max(sqrt(d00), sqrt(d11), 1e-3))     -- a little past its edges (1.5 cm)
          -- the cells its bounding box covers (a test looks in the cells around its ball)
          if t.ok then
          for ix = floor(min(ax, bx, cx) / CELL), floor(max(ax, bx, cx) / CELL) do
          for iy = floor(min(ay, by, cy) / CELL), floor(max(ay, by, cy) / CELL) do
          for iz = floor(min(az, bz, cz) / CELL), floor(max(az, bz, cz) / CELL) do
            local key = (ix + 512) * 1048576 + (iy + 512) * 1024 + (iz + 512)
            local cl = grid[key]
            if not cl then cl = {}; grid[key] = cl end
            cl[#cl + 1] = t
          end end end
          end
        end
      end
    end
  end
  sh.grid = grid
  return sh
end

-- push a ball (centre p, radius r) out of the shell, the steering wheel and body capsules;
-- returns the push vector
SHELL_CELL = 0.30                                               -- crash collision grid cell (m)
SHELL_FAR, SHELL_MAXR = 1.6, 0.6                                -- ignore shell triangles further than this / bigger than this (m)
ARM_R = 0.05                                              -- arm thickness + trim margin
-- CRASH_POLES, crashInputs: defined further on 
function crashPushOut(p, sh, wf, caps, r)
  r = r or ARM_R
  local push = vec3(0, 0, 0)
  if sh and sh.live then
    -- inside several surfaces at once (a box like the centre console): leave by the
    -- nearest one only (adding them all throws the hand across), the next pass does the rest
    local best, bestD = nil, math.huge
    local CELL = SHELL_CELL
    local grid = sh.grid or {}
    local w = r + 0.15                                          -- how far a surface can matter
    local px, py, pz = p.x, p.y, p.z
    local seen = sh.seen or {}; sh.seen = seen
    sh.stamp = (sh.stamp or 0) + 1
    local stamp = sh.stamp
    for ix = floor((px - w) / CELL), floor((px + w) / CELL) do
    for iy = floor((py - w) / CELL), floor((py + w) / CELL) do
    for iz = floor((pz - w) / CELL), floor((pz + w) / CELL) do
      local cl = grid[(ix + 512) * 1048576 + (iy + 512) * 1024 + (iz + 512)]
      if cl then
        for ci = 1, #cl do
          local t = cl[ci]
          if t.ok and seen[t] ~= stamp then
            seen[t] = stamp
            local dx, dy, dz = px - t.mx, py - t.my, pz - t.mz
            local lim = t.rad + w
            if dx * dx + dy * dy + dz * dz <= lim * lim then
              local qx, qy, qz = px - t.ax, py - t.ay, pz - t.az
              local dist = t.nx * qx + t.ny * qy + t.nz * qz           -- + = cabin side
              if dist < r and dist > -0.15 then
                local d20 = qx * t.e1x + qy * t.e1y + qz * t.e1z
                local d21 = qx * t.e2x + qy * t.e2y + qz * t.e2z
                local v = (t.d11 * d20 - t.d01 * d21) / t.den
                local u = (t.d00 * d21 - t.d01 * d20) / t.den
                local tb = t.tolB
                if v > -tb and u > -tb and v + u < 1 + tb and (r - dist) < bestD then best, bestD = t, r - dist end
              end
            end
          end
        end
      end
    end end end
    if best then push = vec3(best.nx * bestD, best.ny * bestD, best.nz * bestD) end
  end
  -- steering wheel: a solid disk
  if wf then
    local q = p + push
    local d = q - wf.wc
    local ax = d:dot(wf.n)
    local radial = d - wf.n * ax
    local th = max(r, 0.04)
    local rl = radial:length()
    if math.abs(ax) < th and rl < wf.R + r then
      -- out the shorter way: off the face, or out past the rim (no flicking between faces)
      local dFace, dRim = th - math.abs(ax), wf.R + r - rl
      if dRim < dFace and rl > 1e-4 then push = push + radial * (dRim / rl)
      else push = push + wf.n * (((ax >= 0) and th or -th) - ax) end
    end
  end
  -- the driver's own body: capsules { a, b, radius }
  for _, cp in ipairs(caps or {}) do
    local q = p + push
    local seg = cp[2] - cp[1]
    local tt = clampN((q - cp[1]):dot(seg) / max(seg:dot(seg), 1e-6), 0, 1)
    local cpt = cp[1] + seg * tt
    local d = q - cpt
    local dl = d:length()
    local rr = cp[3] + r * 0.5
    if dl < rr then
      local dir = dl > 1e-4 and d * (1 / dl) or (cp[4] or vec3(0, -1, 0))
      push = push + dir * (rr - dl)
    end
  end
  return push
end
M._crashPushOut = crashPushOut

-- the torso of this frame (after the crash lean): shoulders, chest, head and the body capsules
function crashBody(anim, lp)
  local wf = lp.wf
  local bodyOff = vec3(cfg.acBodySide, -cfg.acBodyFwd, cfg.acBodyUp) + state.seat
  local X = torsoXform(anim, wf.wc, bodyOff, cfg)
  local S1, S2 = X.P(lp.arms[1].shPre), X.P(lp.arms[2].shPre)
  local hip = X.PL(X.hc)
  local fwd, up, left = X.R(vec3(0, -1, 0)), X.R(vec3(0, 0, 1)), X.R(vec3(1, 0, 0))
  local mid = (S1 + S2) * 0.5
  local chest = mid - fwd * 0.07 - up * 0.08                    -- spine, a little behind / below the shoulders
  local caps = { { chest, hip + up * 0.05, 0.12, fwd } }        -- spine: chest + belly
  for j = 1, 2 do                                               -- the sides of the chest (it is wide)
    local Sj = (j == 1) and S1 or S2
    local sj = (j == 1) and 1 or -1
    caps[#caps + 1] = { Sj + (mid - Sj) * 0.45 - up * 0.07, hip + left * (sj * 0.09) + up * 0.08, 0.07, left * sj, own = j }
  end
  if lp.legs and lp.legs[1] and lp.legs[2] then
    for i = 1, 2 do caps[#caps + 1] = { lp.legs[i].hip, lp.legs[i].knee, 0.08, up, leg = true } end   -- thighs
  end
  local head
  if anim.head and anim.head.pivot then
    -- middle of the helmet: above the neck pivot, with the helmet position settings
    head = X.P(wf.wc + v3(anim.head.pivot) + bodyOff) + vec3(cfg.helmetSide or 0, -(cfg.helmetFwd or 0), cfg.helmetUp or 0)
  end
  return { X = X, S = { S1, S2 }, caps = caps, fwd = fwd, up = up, left = left, head = head, mid = mid }
end

-- the body (chest, shoulders, head / helmet) against the cabin and the wheel: lean less, or
-- get pushed (a crushed roof pushes him down) - applied to the crash lean in dynTorso.
-- Only what is MORE than when he sat normally counts (his seat position may already touch
-- the shell or sit close to the wheel), and the limits change smoothly (no shaking).
M._crashBody = function(...) return crashBody(...) end
HEAD_DROP_MAX, SLOUCH_MAX, FOLD_MAX = 0.12, 0.16, 9
CRASH_BISECT = 6                         -- (halvings in each search: 1/64 of the range - was 8)
function crashBodyCollide(veh, ref, L, B, U, anim, dt)
  local C = state.crash
  local lp = state.lastPose
  if not (C and lp and lp.arms and lp.arms[1] and lp.arms[1].shPre and lp.wf) then return end
  dt = clampN(dt or 0.016, 0, 0.1)
  local eye = state.camLocal + state.seat
  local sh = crashShell(veh, ref, L, B, U, eye)
  local r0, l0, x0, y0, z0 = dynTorso.recline, dynTorso.lean, dynTorso.dx or 0, dynTorso.dy or 0, dynTorso.dz or 0
  local z0in = z0
  local zero = vec3(0, 0, 0)
  -- body points for a pose: k = share of the lean allowed, slide = body shift, fold = extra
  -- forward bend at the hips (deg), drop = head pushed down into the shoulders (m)
  local function pushes(k, slide, fold, drop)
    dynTorso.recline, dynTorso.lean = r0 * k - (fold or 0), l0 * k
    dynTorso.dx, dynTorso.dy, dynTorso.dz = x0 + slide.x, y0 + slide.y, z0 + slide.z
    local bd = crashBody(anim, lp)
    dynTorso.recline, dynTorso.lean, dynTorso.dx, dynTorso.dy, dynTorso.dz = r0, l0, x0, y0, z0
    local pts = { { bd.S[1], 0.09 }, { bd.S[2], 0.09 }, { bd.mid + bd.fwd * 0.06 - bd.up * 0.15, 0.11 } }
    if bd.head then
      -- the helmet as it really is (from the helmet model): its dome, and the chin / visor part
      local ho = bd.head - bd.up * (drop or 0)
      pts[#pts + 1] = { ho + bd.up * 0.12 + bd.fwd * 0.03, 0.10 }
      pts[#pts + 1] = { ho - bd.up * 0.02 + bd.fwd * 0.06, 0.09 }
    end
    local out = {}
    for j, pr in ipairs(pts) do out[j] = crashPushOut(pr[1], sh, lp.wf, nil, pr[2]) end
    return out
  end
  if not C.bodyBase then
    -- sitting normally: what already touches
    local saved = { r0, l0, x0, y0, z0 }
    r0, l0, x0, y0, z0 = 0, 0, 0, 0, 0
    local base = pushes(0, zero)
    r0, l0, x0, y0, z0 = saved[1], saved[2], saved[3], saved[4], saved[5]
    C.bodyBase = {}
    for j, pu in ipairs(base) do C.bodyBase[j] = pu:length() end
    C.slide, C.fold, C.drop, C.slouch = zero, 0, 0, 0
  end
  local TOL = 0.02                                              -- a light touch is fine
  -- worst / total contact beyond the normal seated contact; per point too
  -- topOnly: only contact pushing DOWN (something above him: the roof, a roof pillar)
  local function extra(k, slide, fold, drop, topOnly)
    local worst, dir, total, per = 0, zero, 0, {}
    for j, pu in ipairs(pushes(k, slide, fold, drop)) do
      local pl = pu:length()
      local e = pl - (C.bodyBase[j] or 0) - TOL
      if topOnly and (pl < 1e-6 or pu.z / pl > -0.5) then e = min(e, 0) end
      per[j] = e
      if e > 0 then total = total + e end
      if e > worst then worst, dir = e, pu * (1 / max(pu:length(), 1e-6)) end
    end
    return worst, dir, total, per
  end
  -- how far the lean may go (wheel, dash, doors stop it)
  local cap = 1
  if extra(1, C.slide, C.fold, C.drop) > 0 then
    local lo, hi = 0, 1
    for _ = 1, CRASH_BISECT do local m = (lo + hi) * 0.5; if extra(m, C.slide, C.fold, C.drop) > 0 then hi = m else lo = m end end
    cap = lo
  end
  C.cap = (C.cap and cap > C.cap) and min(cap, C.cap + dt * 1.5) or cap
  local G = state.gf
  if G and C.cap < 1 then
    for i = 1, 2 do
      local lim = math.abs(G.x[i]) * C.cap
      local sgn = (G.x[i] >= 0) and 1 or -1
      G.x[i] = sgn * lim
      if G.v[i] * sgn > 0 then G.v[i] = 0 end                   -- stopped by it, no bounce
    end
  end
  -- Pressed from above (roof caving in / thrown up into it), in this order, each only as much
  -- as needed: 1) the head is squashed down into the shoulders, 2) he slouches down in the
  -- seat, 3) he folds forward at the hips - but never so far that his helmet or chest goes
  -- into the steering wheel or dash. Never pushed back into the seat.
  -- Only for contact from ABOVE: a hit from the side or front (door, pillar, wheel) never
  -- squashes the head. And being thrown UP into an intact roof isn't the roof caving in: the
  -- upward bounce is stopped at the roof first; only a roof lower than where his helmet sits
  -- normally squashes him.
  local down = vec3(0, 0, -1)
  local function e_(slouch, fold, drop) local e, _, t = extra(C.cap, down * slouch, fold, drop, true); return e, t end
  -- upside down / on its side: he hangs in the belt, lifted off the seat toward the roof (a few
  -- cm of belt slack), and is never pressed down into the seat (no slouch, no fold)
  local inverted = U.z < 0.2
  if U.z < 0 then z0 = max(z0, 0.07 * clampN(-U.z / 0.7, 0, 1)) end
  if z0 > 0 and e_(0, 0, 0) > 0 then
    local zUp = z0
    z0 = 0
    if e_(0, 0, 0) <= 0 then
      local lo, hi = 0, zUp
      for _ = 1, CRASH_BISECT do local m = (lo + hi) * 0.5; z0 = m; if e_(0, 0, 0) > 0 then hi = m else lo = m end end
      z0 = lo
    end
    if G and G.x[3] > z0 then G.x[3] = z0; if G.v[3] > 0 then G.v[3] = 0 end end   -- stopped by the roof, no bounce
  end
  local drop, slouch, fold = 0, 0, 0
  local e0, t0 = e_(0, 0, 0)
  if e0 > 0 then
    -- 1) head into the shoulders
    if e_(0, 0, HEAD_DROP_MAX) <= 0 then
      local lo, hi = 0, HEAD_DROP_MAX
      for _ = 1, CRASH_BISECT do local m = (lo + hi) * 0.5; if e_(0, 0, m) > 0 then lo = m else hi = m end end
      drop = hi
    else
      drop = HEAD_DROP_MAX
      -- 2) slouch
      if inverted then
        -- upside down: the head takes it all, nothing pushes him into the seat
      elseif e_(SLOUCH_MAX, 0, drop) <= 0 then
        local lo, hi = 0, SLOUCH_MAX
        for _ = 1, CRASH_BISECT do local m = (lo + hi) * 0.5; if e_(m, 0, drop) > 0 then lo = m else hi = m end end
        slouch = hi
      else
        slouch = SLOUCH_MAX
        -- 3) fold forward: as little as clears it, and only while nothing new is hit
        local _, _, _, per0 = extra(C.cap, down * slouch, 0, drop)             -- everything touching now
        local best, bestT = 0, select(2, e_(slouch, 0, drop))
        for f = 3, FOLD_MAX, 3 do   -- (a few degrees at most)
          local _, _, tot = extra(C.cap, down * slouch, f, drop, true)
          local _, _, _, per = extra(C.cap, down * slouch, f, drop)
          local newHit = false
          for j, v in pairs(per) do if v > 0 and (per0[j] or 0) <= 0 then newHit = true end end   -- e.g. helmet into the wheel
          if newHit then break end
          if tot < bestT - 0.002 then best, bestT = f, tot end
          if tot <= 0 then break end
        end
        fold = best
      end
    end
  end
  -- quick to give way, slow to come back (no flicking)
  local function ease(cur, want, back)
    if want > cur + 1e-4 then return want end
    return cur + (want - cur) * min(1, dt * back)
  end
  C.drop = ease(C.drop or 0, drop, 1.5)
  C.slouch = ease(C.slouch or 0, slouch, 1.5)
  if fold > (C.fold or 0) + 2 then C.fold = fold else C.fold = ease(C.fold or 0, min(fold, C.fold or 0), 1.0) end
  -- anything left (doors, pillars...): a small push, never backward into the seat
  local e1, d1 = extra(C.cap, down * C.slouch, C.fold, C.drop)
  local want = zero
  if e1 > 0 then
    want = d1 * min(e1 + 0.01, 0.12)
    want = vec3(want.x, 0, max(want.z, 0))                       -- sideways only: never forward / back, down is the slouch's job
  end
  if want:length() >= C.slide:length() then C.slide = want
  else C.slide = C.slide + (want - C.slide) * min(1, dt * 3) end
  dynTorso.recline, dynTorso.lean = r0 * C.cap - C.fold, l0 * C.cap
  dynTorso.dx, dynTorso.dy, dynTorso.dz = x0 + C.slide.x, y0 + C.slide.y, z0 + C.slide.z - C.slouch
  state.crashHeadDrop = C.drop
  C.zSet, C.zFrom = z0, z0in
end

-- frames in between when the car is at rest after a crash: same result as last time
function crashBodyReapply()
  local C = state.crash
  if not (C and C.cap and C.slide) then return end
  local z0 = (C.zSet and C.zFrom ~= nil) and C.zSet or (dynTorso.dz or 0)
  dynTorso.recline, dynTorso.lean = dynTorso.recline * C.cap - (C.fold or 0), dynTorso.lean * C.cap
  dynTorso.dx, dynTorso.dy = (dynTorso.dx or 0) + C.slide.x, (dynTorso.dy or 0) + C.slide.y
  dynTorso.dz = z0 + C.slide.z - (C.slouch or 0)
  state.crashHeadDrop = C.drop or 0
end

-- the driver's controls right now (pedals 0..1, handbrake 0..1, steering wheel angle deg)
crashInputs = function()
  local p = state.pedalIn[state.vid] or {}
  local hb = state.handbrakeIn and state.handbrakeIn[state.vid] or 0
  return { throttle = p.throttle or 0, brake = p.brake or 0, clutch = p.clutch or 0, hb = hb, steer = state.steer[state.vid] or 0 }
end
-- elbow directions to choose from in a crash (torso frame, x toward that arm's side)
CRASH_POLES = { { 0.7, 0.45, -0.55 }, { 1.0, 0.0, -0.25 }, { 0.7, -0.6, -0.4 }, { 0.25, -0.7, -0.65 }, { 0.6, 0.2, -0.8 } }
function updateCrash(veh, L, B, U, dt, anim, ref)
  local C = state.crash
  if not C then state.crashOut = nil; return nil end
  local lp = state.lastPose
  if not (lp and lp.arms and lp.arms[1] and lp.arms[2] and lp.arms[1].shPre and lp.wf and anim) then return nil end
  dt = clampN(dt or 0.016, 0, 0.1)
  C.since = C.since + dt
  -- what the body feels in the car's frame (m/s^2): gravity minus the car's acceleration
  local f = state.accW and state.accW[state.vid]
  local geff = f and vec3(-f:dot(L), -f:dot(B), -f:dot(U)) or vec3(0, 0, -9.81)
  if C.test then
    C.test.t = C.test.t - dt
    if C.test.t > 0 then geff = geff + C.test.a else C.test = nil end
  end
  local okS, spd = pcall(function() return vec3(veh:getVelocity()):length() end)
  spd = okS and spd or 0
  if spd < 2 and C.since > 0.5 then C.rested = true end
  -- rolling over: the arms float up toward the roof while the car tumbles
  local rolling = (state.rollRate or 0) > 0.8 or (state.camBasis and state.camBasis.U.z < cos(rad(cfg.crashRollAngle or 50)))
  C.lift = (C.lift or 0) + ((rolling and 1 or 0) - (C.lift or 0)) * min(1, dt * 4)
  if C.lift > 0.01 then geff = geff + vec3(0, 0, 2 * 9.81 * C.lift) end
  -- he stays like this until the driver is reset (Recover button / key, or resetting the car)
  if C.recover then
    C.w = C.w - dt / 0.5
    if C.w <= 0 then state.crash, state.crashOut = nil, nil; return nil end
  else
    C.w = min(1, C.w + dt / 0.06)
  end
  local lens = anim.armLength.L
  local la, lb = lens[1], lens[2]
  local armLen = la + lb
  local eye = state.camLocal + state.seat
  local wf = lp.wf
  if not C.hands then
    C.hands = { { p = lp.arms[1].wrist, v = vec3(0, 0, 0) }, { p = lp.arms[2].wrist, v = vec3(0, 0, 0) } }
    C.feet = { { o = vec3(0, 0, 0), v = vec3(0, 0, 0) }, { o = vec3(0, 0, 0), v = vec3(0, 0, 0) } }
  end
  local brace = 0
  local loose = clampN(cfg.crashLoose or 0.7, 0, 1)
  local c0 = 6 - 5 * loose                                      -- air drag on a loose arm
  if C.since > (cfg.crashThrowTime or 0.6) then c0 = c0 + 3 end   -- limp: settles a bit
  local wB = 2 * pi * 2.5
  local collide = cfg.crashCollide ~= false and not state.crashLite
  -- collision world: the cabin shell (live), the wheel, his own body (this frame's torso)
  local sh = nil
  if collide and ref then
    local okSh, r = pcall(crashShell, veh, ref, L, B, U, eye)
    if okSh then sh = r else log('W', logTag, 'Crash collision failed: ' .. tostring(r)); collide = false end
  end
  local bd = crashBody(anim, lp)
  local caps = collide and bd.caps or nil
  local n = max(1, math.ceil(dt / 0.008))
  local h = dt / n
  for i = 1, 2 do
    local H = C.hands[i]
    local S = bd.S[i]                                           -- shoulder, this frame
    local O = bd.S[3 - i]
    local side = (i == 1) and 1 or -1                            -- +x = car left
    H.poleIdx = H.poleIdx or 1
    local function poleLocal(k) local c = CRASH_POLES[k]; return vec3(c[1] * side, c[2], c[3]) end
    -- the elbow direction turns smoothly to the chosen one (no snapping = no flipping arm)
    local pw = poleLocal(H.poleIdx)
    H.poleCur = H.poleCur and (H.poleCur + (pw - H.poleCur) * min(1, dt * 5)) or pw
    local pole = bd.X.R(H.poleCur)                               -- where the elbow points (torso frame)
    local p0 = H.p
    -- brace: wrists up by the opposite shoulder, one arm over the other (torso frame)
    local tgt = (i == 1) and (O + bd.left * 0.03 + bd.fwd * 0.22 - bd.up * 0.10)
                          or (O - bd.left * 0.03 + bd.fwd * 0.18 - bd.up * 0.19)
    local budget = 0.06                                          -- collision may move the hand this much per frame
    for _ = 1, n do
      local acc = geff - H.v * c0
      if brace > 0 then acc = acc * (1 - brace) + ((tgt - H.p) * (wB * wB) - H.v * (2 * 0.8 * wB)) * brace end
      H.v = H.v + acc * h
      local sp = H.v:length()
      if sp > 7 then H.v = H.v * (7 / sp) end                   -- no whip-cracks
      local free = H.p + H.v * h
      local p = free
      -- shoulder joint (torso frame): within arm's length, never round behind the back,
      -- not across past the other side, not folded into the shoulder
      local rel = p - S
      local back = -rel:dot(bd.fwd)
      if back > 0.06 then rel = rel + bd.fwd * (back - 0.06) end
      -- across the body only in front of the chest (like a real shoulder): the further
      -- forward the hand is, the further across it may go - never through the socket / chest
      local across = -rel:dot(bd.left) * side
      local fwdOf = rel:dot(bd.fwd)
      local amax = min(0.50, 0.04 + max(0, fwdOf - 0.12) * 1.3)
      if across > amax then rel = rel + bd.left * (side * (across - amax)) end
      local len = rel:length()
      if len > armLen - 0.01 then rel = rel * ((armLen - 0.01) / len)
      elseif len < 0.2 then rel = rel * (0.2 / max(len, 1e-4)) end
      p = S + rel
      -- forearm and hand against the cabin, the wheel and his own body: points from the elbow
      -- to the fingertips; move the wrist so they come out
      if collide then
        for _ = 1, 3 do
          local E = solveIK(S, p, la, lb, pole, bd.up * -1)
          local fore = p - E
          local fl = fore:length()
          local fd = fl > 1e-4 and fore * (1 / fl) or bd.fwd
          local fix = vec3(0, 0, 0)
          for _, tt in ipairs({ 0.3, 0.65, 1.0, 1.45 }) do        -- along the forearm; 1.45 = fingertips
            local q = (tt <= 1) and (E + fore * tt) or (p + fd * (0.17 * (tt - 1) / 0.45))
            local pu = crashPushOut(q + fix, sh, wf, caps)
            if pu:length() > 1e-5 then fix = fix + pu * (0.6 / max(min(tt, 1), 0.6)) end
          end
          -- the whole arm line (shoulder -> hand) must pass outside his chest / belly / thighs
          if caps then
            local others = {}
            for _, cp in ipairs(caps) do if cp.own ~= i and not cp.leg then others[#others + 1] = cp end end   -- chest only (an arm hanging beside the thigh is fine)
            for _, tt in ipairs({ 0.5, 0.75 }) do
              local q = S + (p + fix - S) * tt
              local pu = crashPushOut(q, nil, nil, others, 0.03)
              if pu:length() > 1e-5 then fix = fix + pu * (0.8 / tt) end
            end
          end
          if fix:length() < 1e-5 then break end
          if fix:length() > 0.05 then fix = fix * (0.05 / fix:length()) end   -- out bit by bit, no jumps
          if fix:length() > budget then fix = fix * (budget / max(fix:length(), 1e-6)) end
          budget = budget - fix:length()
          p = p + fix
          if budget <= 1e-4 then break end
        end
      end
      -- what the constraints took away: stop moving that way (no bounce, no jitter)
      local corr = p - free
      local cl = corr:length()
      if cl > 1e-6 then
        local cn = corr * (1 / cl)
        local into = H.v:dot(cn)
        if into < 0 then H.v = H.v - cn * into end
        H.v = H.v * 0.9
      end
      H.p = p
    end
    -- the elbow / upper arm must not go into his chest: pick the elbow direction that keeps
    -- it out (down and out first; out to the side, forward...), stick with it while it works
    if caps then
      local function inBody(k)
        local E = solveIK(S, H.p, la, lb, bd.X.R(poleLocal(k)), bd.up * -1)
        local worst = 0
        for _, q in ipairs({ E, S + (E - S) * 0.6 }) do
          for _, cp in ipairs(caps) do
            if cp.own ~= i then
              local pu = crashPushOut(q, nil, nil, { cp }, 0)
              worst = max(worst, pu:length())
            end
          end
        end
        return worst
      end
      H.poleT = (H.poleT or 0) + dt
      local cur = inBody(H.poleIdx)
      if cur > 0.005 and H.poleT > 0.6 then                       -- don't switch back and forth
        local best, bestV = H.poleIdx, cur
        for k = 1, #CRASH_POLES do
          if k ~= H.poleIdx then
            local v = inBody(k)
            if v < bestV - 0.015 then best, bestV = k, v end
          end
        end
        if best ~= H.poleIdx then H.poleIdx, H.poleT = best, 0 end
      end
    end
    H.poleL = H.poleCur
    -- wedged (e.g. between the centre console and the seat / thigh): if the surfaces push it
    -- one way and then back the other way, let it settle instead of flicking
    local moved = H.p - p0
    if H.lastMove and moved:length() > 0.004 and H.lastMove:length() > 0.004 and moved:dot(H.lastMove) < 0 then
      H.wedged = (H.wedged or 0) + 1
    else
      H.wedged = max(0, (H.wedged or 0) - 1)
    end
    if (H.wedged or 0) >= 2 then
      H.p = p0 + moved * 0.25
      H.v = H.v * 0.2
      moved = moved * 0.25
    end
    H.lastMove = moved
  end
  -- feet: lifted off the pedals and jostled (gravity itself is carried by the floor); they
  -- bump into the floor / firewall too
  local fTgt = vec3(0, 0.06 + 0.06 * brace, 0.07 + 0.05 * brace)
  local wF = 2 * pi * 2.0
  local extra = geff - vec3(0, 0, -9.81)
  local prevW = (state.crashOut and state.crashOut.w) or 0
  for i = 1, 2 do
    local F = C.feet[i]
    if cfg.crashFeet == false then F.o, F.v = vec3(0, 0, 0), vec3(0, 0, 0)
    else
      -- where this foot would be on the pedal (last frame, minus its crash offset)
      local leg = lp.legs and lp.legs[i]
      local baseA = leg and leg.ankle and (leg.ankle - F.o * prevW)
      local baseB = leg and leg.ball and (leg.ball - F.o * prevW)
      for _ = 1, n do
        local acc = extra * 0.5 + (fTgt - F.o) * (wF * wF) - F.v * (2 * 0.6 * wF)
        F.v = F.v + acc * h
        local free = F.o + F.v * h
        local o = free
        local len = o:length()
        if len > 0.28 then o = o * (0.28 / len) end
        if o.z < -0.01 then o = vec3(o.x, o.y, -0.01) end
        if o.y < -0.05 then o = vec3(o.x, -0.05, o.z) end
        if collide and sh and baseA and baseB then
          local fix = crashPushOut(baseB + o, sh, nil, nil, 0.05)
          local fix2 = crashPushOut(baseA + o + fix, sh, nil, nil, 0.06)
          fix = fix + fix2
          if fix:length() > 0.1 then fix = fix * (0.1 / fix:length()) end
          o = o + fix
        end
        local corr = o - free
        if corr:length() > 1e-6 then
          local cn = corr * (1 / corr:length())
          local into = F.v:dot(cn)
          if into < 0 then F.v = F.v - cn * into end
        end
        F.o = o
      end
    end
  end
  local w = smooth(C.w)
  state.crashOut = { w = w, brace = brace, feet = { C.feet[1].o * w, C.feet[2].o * w } }
  -- what is shown follows the simulated hand closely but smoothly (no 1-2 cm shivers where a
  -- hand is wedged between surfaces)
  local k = min(1, dt / 0.035)
  for i = 1, 2 do
    local Hh = C.hands[i]
    Hh.show = Hh.show and (Hh.show + (Hh.p - Hh.show) * k) or Hh.p
  end
  return { w = w, brace = brace, wrist = { C.hands[1].show, C.hands[2].show }, pole = { C.hands[1].poleL, C.hands[2].poleL } }
end
M._updateCrash = updateCrash

-- how often the crash work is redone (the frames between keep the last result): every 2nd frame while the car
-- moves (the body's collision; the hands every frame), at rest every CRASH_REST_EVERY, still a while every
-- CRASH_STILL_EVERY - a wreck lying on its roof costs next to nothing
CRASH_REST_EVERY = 3
CRASH_STILL_EVERY = 6
CRASH_STILL_T = 2.0
function crashEvery()
  if not state.crashSettled then return 2 end
  if (state.crashStillT or 0) > CRASH_STILL_T then return CRASH_STILL_EVERY end
  return CRASH_REST_EVERY
end
function crashStart(gL, why)
  local C = state.crash
  if not C or C.recover then
    C = { since = 0, w = (C and C.w) or 0, peak = 0 }
    state.crash = C
    log('I', logTag, (why or string.format('Crash (%.1f g)', gL:length())) .. ': driver lets go of the wheel')
  end
  C.since, C.rested, C.recover = 0, false, false
  -- (another player's car: his driver as seen here thrown about without the cabin collision - the costly part,
  -- and his own game works it out properly for him)
  state.crashLite = (mpRemotePlayerCar and mpRemotePlayerCar(state.vid)) and true or false
  C.inMin = crashInputs()                                       -- inputs at the moment of the crash
  C.why = why
  C.peak = max(C.peak or 0, gL:length())
end
