-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-------------------------------------------------------------------------------
-- driverArms add-on: the Lua ragdoll - its physics (no outside program)
-- His body as rigid parts (the CMU humanoid, as the MuJoCo server has it: luarag_model.lua) moved by
-- XPBD - the "small steps" rigid-body method (Mueller et al. 2020): each frame cut into many short
-- steps; in each, the parts move on at their speed, then are put back together - joints held, joints
-- kept within their range, nothing through the ground, the cars or himself - and their speeds taken
-- from how far that moved them. Friction, the joints' own springs and damping as the model's.
-- Returns a constructor: Phys(model) -> world. No globals.
-------------------------------------------------------------------------------
local sqrt, abs, min, max, sin, cos, atan2, asin = math.sqrt, math.abs, math.min, math.max, math.sin, math.cos, math.atan2, math.asin
local huge = math.huge

-- (small maths on plain numbers - several results each, nothing made: these run thousands of times a frame)
local function qmul(aw, ax, ay, az, bw, bx, by, bz)
  return aw * bw - ax * bx - ay * by - az * bz,
         aw * bx + ax * bw + ay * bz - az * by,
         aw * by - ax * bz + ay * bw + az * bx,
         aw * bz + ax * by - ay * bx + az * bw
end
local function qrot(w, x, y, z, vx, vy, vz)
  -- v + 2w (q x v) + 2 q x (q x v)
  local cx, cy, cz = y * vz - z * vy, z * vx - x * vz, x * vy - y * vx
  local ddx, ddy, ddz = y * cz - z * cy, z * cx - x * cz, x * cy - y * cx
  return vx + 2 * (w * cx + ddx), vy + 2 * (w * cy + ddy), vz + 2 * (w * cz + ddz)
end
local function qrotT(w, x, y, z, vx, vy, vz) return qrot(w, -x, -y, -z, vx, vy, vz) end
local function cross(ax, ay, az, bx, by, bz) return ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx end
local function qnorm(w, x, y, z)
  local l = sqrt(w * w + x * x + y * y + z * z)
  if l < 1e-12 then return 1, 0, 0, 0 end
  return w / l, x / l, y / l, z / l
end
-- a rotation matrix (rows) as a quaternion
local function m2q(m00, m01, m02, m10, m11, m12, m20, m21, m22)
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
  return qnorm(w, x, y, z)
end
local function q2m(w, x, y, z, m)
  m[1], m[2], m[3] = 1 - 2 * (y * y + z * z), 2 * (x * y - w * z), 2 * (x * z + w * y)
  m[4], m[5], m[6] = 2 * (x * y + w * z), 1 - 2 * (x * x + z * z), 2 * (y * z - w * x)
  m[7], m[8], m[9] = 2 * (x * z - w * y), 2 * (y * z + w * x), 1 - 2 * (x * x + y * y)
  return m
end
local function axq(k, a)          -- (a turn by a about coordinate axis k)
  local s, c = sin(a * 0.5), cos(a * 0.5)
  if k == 1 then return c, s, 0, 0 elseif k == 2 then return c, 0, s, 0 end
  return c, 0, 0, s
end
-- (a joint's angles: R = Ri(a) Rj(b) Rk(c), turning about its own axes in turn - i, j, k all different)
local PAR = { [1] = { [2] = 1, [3] = -1 }, [2] = { [3] = 1, [1] = -1 }, [3] = { [1] = 1, [2] = -1 } }
local function euler(m, i, j, k)
  local s = PAR[i][j]
  local function M(r, c) return m[(r - 1) * 3 + c] end
  local sb = s * M(i, k)
  if sb > 1 then sb = 1 elseif sb < -1 then sb = -1 end
  return atan2(-s * M(j, k), M(k, k)), asin(sb), atan2(-s * M(i, j), M(i, i))
end

-- (closest points between segments p1-q1 and p2-q2: the share along each)
local function segSeg(p1x, p1y, p1z, q1x, q1y, q1z, p2x, p2y, p2z, q2x, q2y, q2z)
  local d1x, d1y, d1z = q1x - p1x, q1y - p1y, q1z - p1z
  local d2x, d2y, d2z = q2x - p2x, q2y - p2y, q2z - p2z
  local rx, ry, rz = p1x - p2x, p1y - p2y, p1z - p2z
  local a = d1x * d1x + d1y * d1y + d1z * d1z
  local e = d2x * d2x + d2y * d2y + d2z * d2z
  local f = d2x * rx + d2y * ry + d2z * rz
  local s, t
  if a <= 1e-12 and e <= 1e-12 then return 0, 0 end
  if a <= 1e-12 then
    s, t = 0, min(1, max(0, f / e))
  else
    local c = d1x * rx + d1y * ry + d1z * rz
    if e <= 1e-12 then
      t, s = 0, min(1, max(0, -c / a))
    else
      local b = d1x * d2x + d1y * d2y + d1z * d2z
      local den = a * e - b * b
      s = den > 1e-12 and min(1, max(0, (b * f - c * e) / den)) or 0
      t = (b * s + f) / e
      if t < 0 then t, s = 0, min(1, max(0, -c / a))
      elseif t > 1 then t, s = 1, min(1, max(0, (b - c) / a)) end
    end
  end
  return s, t
end

return function(model, opt)
  opt = opt or {}
  local W = { opt = opt }
  local B = model.bodies
  local N = #B
  W.N = N
  -- body state (arrays by body index): centre of mass, turn (its principal frame), speeds; the step's start
  local px, py, pz, qw, qx, qy, qz = {}, {}, {}, {}, {}, {}, {}
  local vx, vy, vz, wx, wy, wz = {}, {}, {}, {}, {}, {}
  local ox, oy, oz, ow, oqx, oqy, oqz = {}, {}, {}, {}, {}, {}, {}
  local fx, fy, fz, tx, ty, tz = {}, {}, {}, {}, {}, {}
  local im, iIx, iIy, iIz, Ix, Iy, Iz, mass = {}, {}, {}, {}, {}, {}, {}, {}
  W.px, W.py, W.pz, W.qw, W.qx, W.qy, W.qz = px, py, pz, qw, qx, qy, qz
  W.vx, W.vy, W.vz, W.wx, W.wy, W.wz = vx, vy, vz, wx, wy, wz
  W.fx, W.fy, W.fz, W.tx, W.ty, W.tz = fx, fy, fz, tx, ty, tz
  W.mass = mass
  W.byName = {}
  local parent = {}
  W.parent = parent
  for i = 1, N do
    local b = B[i]
    W.byName[b.name] = i
    mass[i] = b.mass; im[i] = 1 / b.mass
    Ix[i], Iy[i], Iz[i] = b.I[1], b.I[2], b.I[3]
    iIx[i], iIy[i], iIz[i] = 1 / b.I[1], 1 / b.I[2], 1 / b.I[3]
    parent[i] = b.parent
    px[i], py[i], pz[i] = 0, 0, 0; qw[i], qx[i], qy[i], qz[i] = 1, 0, 0, 0
    vx[i], vy[i], vz[i], wx[i], wy[i], wz[i] = 0, 0, 0, 0, 0, 0
    fx[i], fy[i], fz[i], tx[i], ty[i], tz[i] = 0, 0, 0, 0, 0, 0
  end
  local totalMass = 0
  for i = 1, N do totalMass = totalMass + mass[i] end
  W.totalMass = totalMass

  -- the joints: each body to its parent
  W.MID_LIMIT = opt.midLimit or 1.45
  local J = {}
  for i = 1, N do
    local b = B[i]
    if b.parent > 0 then
      local jp = b.JP
      local jw, jx, jy, jz = m2q(jp[1], jp[2], jp[3], jp[4], jp[5], jp[6], jp[7], jp[8], jp[9])
      local br = b.bodyRot
      local bw, bx, by, bz = m2q(br[1], br[2], br[3], br[4], br[5], br[6], br[7], br[8], br[9])
      local ax = {}
      local seen = {}
      for n, a in ipairs(b.axes) do
        ax[n] = { k = a.k, sgn = a.sgn, lo = a.lo, hi = a.hi, stiff = a.stiff, damp = a.damp, name = a.jname, rest = 0 }
        seen[a.k] = true
      end
      -- (a three-axis joint's middle axis kept short of +-90 degrees - there its other two axes line up and
      -- their angles stop meaning anything: the upper arm's twist, +-90 in the model, is held to +-83)
      if #ax == 3 then
        ax[2].lo, ax[2].hi = max(ax[2].lo, -W.MID_LIMIT), min(ax[2].hi, W.MID_LIMIT)
      end
      local ord = {}
      for n = 1, #ax do ord[n] = ax[n].k end
      for k = 1, 3 do if not seen[k] then ord[#ord + 1] = k end end
      J[i] = { c = i, p = b.parent, aP = b.aP, aC = b.aC, jw = jw, jx = jx, jy = jy, jz = jz, bw = bw, bx = bx, by = by, bz = bz,
               axes = ax, nax = #ax, ord = ord, ang = { 0, 0, 0 }, kStiff = 1, kDamp = 1 }
    end
  end
  W.J = J
  -- (the body frame - MuJoCo's own - of each body, in its state frame)
  local bodyRot, bodyOff = {}, {}
  for i = 1, N do
    local br = B[i].bodyRot
    local w, x, y, z = m2q(br[1], br[2], br[3], br[4], br[5], br[6], br[7], br[8], br[9])
    bodyRot[i] = { w, x, y, z }
    bodyOff[i] = B[i].bodyOff
  end
  W.bodyRot, W.bodyOff = bodyRot, bodyOff

  -- collision shapes: capsules (a sphere: both ends the same) in their body's frame
  local G = {}
  for i = 1, N do
    for _, g in ipairs(B[i].geoms) do
      local ax_, ay_, az_ = g.a[1], g.a[2], g.a[3]
      local bx_, by_, bz_ = g.b[1], g.b[2], g.b[3]
      local hl = 0.5 * sqrt((ax_ - bx_) ^ 2 + (ay_ - by_) ^ 2 + (az_ - bz_) ^ 2)
      G[#G + 1] = { body = i, r = g.r, a = { ax_, ay_, az_ }, b = { bx_, by_, bz_ }, bound = hl + g.r, name = g.gname,
                    small = g.r < 0.012, prio = (g.prio or 0) > 0, wa = { 0, 0, 0 }, wb = { 0, 0, 0 } }
    end
  end
  W.G = G
  local excl = {}
  for _, p in ipairs(model.exclude) do excl[p[1] * 64 + p[2]] = true end
  W.excl = excl

  -- settings (the model's): friction - his parts 0.8, the ground 1.1, cars 1.0 (old) - the larger of the two
  W.FRIC_GROUND, W.FRIC_CAR, W.FRIC_SELF, W.FRIC_BODY = 1.1, 1.0, 0.8, 0.8
  -- (MuJoCo: the hands' and feet's shapes have priority - their own friction, not the larger)
  local function fric(g, other) if g.prio then return W.FRIC_BODY end; return max(W.FRIC_BODY, other) end
  W.FRIC_WALL = opt.fricWall or 0.25          -- (walls found by the per-end rays - W.sampleGround)
  W.FRIC_EDGE = opt.fricEdge or 0.2           -- (... and ground right at an edge: its corner)
  W.SOFT_GROUND = opt.softGround or 0.0       -- contact softness: time constant (s) - 0 hard
  W.SOFT_CAR = opt.softCar or 0.02
  W.SOFT_SELF = opt.softSelf or 0.0
  W.REST_CAR = 0.0               -- (bounce off cars: share of the speed in)
  W.SOFT_DAMP = 1.0              -- (soft contacts' damping: 1 critical)
  W.DEPEN_V = 3.0                -- (hard contacts: an old overlap pushed apart no faster than this, m/s)
  W.SOFT_LIMIT = opt.softLimit or 0.01     -- (joint limits: soft, time constant s - as MuJoCo's)
  W.SUB_H = opt.subH or (1 / 1000)
  W.GRAV = -9.81
  W.WMAX = 60                     -- (no part spinning faster than this, rad/s)
  W.VMAX = 35                     -- (... or moving faster than this, m/s)
  W.enableSelf = true
  W.enableWorld = true

  local ground = { z = -50, nx = 0, ny = 0, nz = 1, cx = 0, cy = 0 }
  W.ground = ground
  local cars = {}                -- { p = {x,y,z}, q = {w,x,y,z}, h = {hx,hy,hz}, v = {vx,vy,vz} }
  W.cars = cars

  ---------------------------------------------------------------------------
  -- applying corrections
  ---------------------------------------------------------------------------
  -- (world inverse inertia times a vector)
  local function invI(i, x, y, z)
    local w_, a, b, c = qw[i], qx[i], qy[i], qz[i]
    local lx, ly, lz = qrotT(w_, a, b, c, x, y, z)
    return qrot(w_, a, b, c, lx * iIx[i], ly * iIy[i], lz * iIz[i])
  end
  W.invI = invI
  -- (a sharp blow - a bullet: impulse j (N s) at world point p on body i - its speed and its spin changed at once)
  function W.impulse(i, x, y, z, jx, jy, jz)
    if not (i and mass[i]) then return end
    vx[i], vy[i], vz[i] = vx[i] + jx * im[i], vy[i] + jy * im[i], vz[i] + jz * im[i]
    local ax, ay, az = invI(i, cross(x - px[i], y - py[i], z - pz[i], jx, jy, jz))
    wx[i], wy[i], wz[i] = wx[i] + ax, wy[i] + ay, wz[i] + az
  end
  local function rotBy(i, dx, dy, dz)   -- (body i turned by the small rotation vector d)
    local w_, a, b, c = qw[i], qx[i], qy[i], qz[i]
    local rw, rx, ry, rz = qmul(0, dx, dy, dz, w_, a, b, c)
    qw[i], qx[i], qy[i], qz[i] = qnorm(w_ + 0.5 * rw, a + 0.5 * rx, b + 0.5 * ry, c + 0.5 * rz)
  end
  -- (the share of a push along n at r a body takes: its generalised inverse mass)
  local function genW(i, rx, ry, rz, nx, ny, nz)
    if i == 0 then return 0 end
    local cx, cy, cz = cross(rx, ry, rz, nx, ny, nz)
    local ix, iy, iz = invI(i, cx, cy, cz)
    return im[i] + cx * ix + cy * iy + cz * iz
  end
  -- a positional correction: body 1's point (r1 from its centre) moved by -C along n against body 2's
  -- (r2) - each by its share; alpha its softness (m/N). Returns the push (N s^2 - lambda)
  -- (gamma, dn: a damped soft constraint - XPBD's damping; dn how far the constraint moved this step)
  local function posCorr(i1, r1x, r1y, r1z, i2, r2x, r2y, r2z, nx, ny, nz, C, alpha, h, gamma, dn)
    local w1 = genW(i1, r1x, r1y, r1z, nx, ny, nz)
    local w2 = genW(i2, r2x, r2y, r2z, nx, ny, nz)
    gamma = gamma or 0
    local den = (1 + gamma) * (w1 + w2) + alpha / (h * h)
    if den <= 1e-12 then return 0 end
    local dl = (-C - gamma * (dn or 0)) / den
    local Px, Py, Pz = nx * dl, ny * dl, nz * dl
    if i1 > 0 then
      local k = im[i1]
      px[i1], py[i1], pz[i1] = px[i1] + Px * k, py[i1] + Py * k, pz[i1] + Pz * k
      local cx, cy, cz = cross(r1x, r1y, r1z, Px, Py, Pz)
      rotBy(i1, invI(i1, cx, cy, cz))
    end
    if i2 > 0 then
      local k = im[i2]
      px[i2], py[i2], pz[i2] = px[i2] - Px * k, py[i2] - Py * k, pz[i2] - Pz * k
      local cx, cy, cz = cross(r2x, r2y, r2z, Px, Py, Pz)
      local ix, iy, iz = invI(i2, cx, cy, cz)
      rotBy(i2, -ix, -iy, -iz)
    end
    return dl
  end
  W.posCorr = posCorr
  -- an angular correction: body 1 turned by the rotation vector (dx,dy,dz) against body 2 (each its share)
  -- (soft: alpha = 'soft' - a time constant, s - critically damped, as MuJoCo's soft limits)
  -- (how far body i turned this step - a function of its own, not a new closure every call: those
  -- were most of the ragdoll's garbage, and LuaJIT can't compile them)
  local function turned(i)
    if i == 0 then return 0, 0, 0 end
    local rw, rx, ry, rz = qmul(qw[i], qx[i], qy[i], qz[i], ow[i], -oqx[i], -oqy[i], -oqz[i])
    if rw < 0 then rx, ry, rz = -rx, -ry, -rz end
    return 2 * rx, 2 * ry, 2 * rz
  end
  local function angCorr(i1, i2, dx, dy, dz, soft, h)
    local th = sqrt(dx * dx + dy * dy + dz * dz)
    if th < 1e-9 then return 0 end
    local nx, ny, nz = dx / th, dy / th, dz / th
    local w1, w2 = 0, 0
    if i1 > 0 then local a, b, c = invI(i1, nx, ny, nz); w1 = nx * a + ny * b + nz * c end
    if i2 > 0 then local a, b, c = invI(i2, nx, ny, nz); w2 = nx * a + ny * b + nz * c end
    local den, num = w1 + w2, th
    if soft and soft > 0 then
      -- (how far body 1 turned toward it against body 2 this step - the damping)
      local ax, ay, az = turned(i1)
      local bx, by, bz = turned(i2)
      local dn = (ax - bx) * nx + (ay - by) * ny + (az - bz) * nz
      local gamma = 2 * soft / h
      den = (1 + gamma) * (w1 + w2) + (w1 + w2) * soft * soft / (h * h)
      num = th - gamma * dn
    end
    if den <= 1e-12 then return 0 end
    local dl = num / den
    local Px, Py, Pz = nx * dl, ny * dl, nz * dl
    if i1 > 0 then rotBy(i1, invI(i1, Px, Py, Pz)) end
    if i2 > 0 then local a, b, c = invI(i2, Px, Py, Pz); rotBy(i2, -a, -b, -c) end
    return dl
  end
  W.angCorr = angCorr

  -- a body's point (local, its state frame) in the world
  local function wpt(i, lx, ly, lz)
    local x, y, z = qrot(qw[i], qx[i], qy[i], qz[i], lx, ly, lz)
    return px[i] + x, py[i] + y, pz[i] + z
  end
  W.wpt = wpt
  -- the speed of a body's point (world offset r from its centre)
  local function pvel(i, rx, ry, rz)
    if i == 0 then return 0, 0, 0 end
    local cx, cy, cz = cross(wx[i], wy[i], wz[i], rx, ry, rz)
    return vx[i] + cx, vy[i] + cy, vz[i] + cz
  end
  W.pvel = pvel

  ---------------------------------------------------------------------------
  -- joints: their angles, springs, limits
  ---------------------------------------------------------------------------
  local MM = {}
  local TWO_PI = 2 * math.pi
  local function unwrap(a, ref) return a + TWO_PI * math.floor((ref - a) / TWO_PI + 0.5) end
  -- (the joint's turn now: the parent's joint frame to the child's body frame) and its angles, in its
  -- axes' order (then the locked ones) - followed on from their last values (a Newton step on the turn),
  -- as MuJoCo's own coordinates are: no jumps where the angles from the turn alone aren't unique
  -- (the shoulder's middle axis at 90 degrees), no flip at +-180
  local function jointAngles(j)
    local p, c = j.p, j.c
    local aw, ax, ay, az = qmul(qw[p], qx[p], qy[p], qz[p], j.jw, j.jx, j.jy, j.jz)      -- (the joint's zero frame)
    local bw, bx, by, bz = qmul(qw[c], qx[c], qy[c], qz[c], j.bw, j.bx, j.by, j.bz)      -- (the child's body frame)
    local rw, rx, ry, rz = qmul(aw, -ax, -ay, -az, bw, bx, by, bz)
    local o, ang = j.ord, j.ang
    if not j.tracked then
      q2m(rw, rx, ry, rz, MM)
      local a1, a2, a3 = euler(MM, o[1], o[2], o[3])
      ang[1], ang[2], ang[3] = a1, a2, a3
      j.tracked = true
    end
    for it = 1, 2 do
      -- R(q) and the axes (in the joint's frame)
      local t1w, t1x, t1y, t1z = axq(o[1], ang[1])
      local t2w, t2x, t2y, t2z = axq(o[2], ang[2])
      local t3w, t3x, t3y, t3z = axq(o[3], ang[3])
      local c12w, c12x, c12y, c12z = qmul(t1w, t1x, t1y, t1z, t2w, t2x, t2y, t2z)
      local qw_, qx_, qy_, qz_ = qmul(c12w, c12x, c12y, c12z, t3w, t3x, t3y, t3z)
      -- the turn still to go: r R(q)^-1, as a rotation vector
      local ew, ex, ey, ez = qmul(rw, rx, ry, rz, qw_, -qx_, -qy_, -qz_)
      if ew < 0 then ew, ex, ey, ez = -ew, -ex, -ey, -ez end
      local sn = sqrt(ex * ex + ey * ey + ez * ez)
      if sn < 1e-8 then break end
      local th = 2 * atan2(sn, ew)
      local vx_, vy_, vz_ = ex / sn * th, ey / sn * th, ez / sn * th
      if th > 0.5 then
        -- (far off - a jump: start again from the angles of the turn, the nearest way round)
        q2m(rw, rx, ry, rz, MM)
        local a1, a2, a3 = euler(MM, o[1], o[2], o[3])
        ang[1], ang[2], ang[3] = unwrap(a1, ang[1]), unwrap(a2, ang[2]), unwrap(a3, ang[3])
      else
        local k1, k2, k3 = o[1], o[2], o[3]
        local e1x, e1y, e1z = (k1 == 1) and 1 or 0, (k1 == 2) and 1 or 0, (k1 == 3) and 1 or 0
        local e2x, e2y, e2z = qrot(t1w, t1x, t1y, t1z, (k2 == 1) and 1 or 0, (k2 == 2) and 1 or 0, (k2 == 3) and 1 or 0)
        local e3x, e3y, e3z = qrot(c12w, c12x, c12y, c12z, (k3 == 1) and 1 or 0, (k3 == 2) and 1 or 0, (k3 == 3) and 1 or 0)
        -- (damped least squares: (J'J + l I) d = J' v)
        local l2 = 1e-4
        local a11 = e1x * e1x + e1y * e1y + e1z * e1z + l2
        local a12 = e1x * e2x + e1y * e2y + e1z * e2z
        local a13 = e1x * e3x + e1y * e3y + e1z * e3z
        local a22 = e2x * e2x + e2y * e2y + e2z * e2z + l2
        local a23 = e2x * e3x + e2y * e3y + e2z * e3z
        local a33 = e3x * e3x + e3y * e3y + e3z * e3z + l2
        local b1 = e1x * vx_ + e1y * vy_ + e1z * vz_
        local b2 = e2x * vx_ + e2y * vy_ + e2z * vz_
        local b3 = e3x * vx_ + e3y * vy_ + e3z * vz_
        local det = a11 * (a22 * a33 - a23 * a23) - a12 * (a12 * a33 - a23 * a13) + a13 * (a12 * a23 - a22 * a13)
        if abs(det) < 1e-14 then break end
        local d1 = (b1 * (a22 * a33 - a23 * a23) - a12 * (b2 * a33 - a23 * b3) + a13 * (b2 * a23 - a22 * b3)) / det
        local d2 = (a11 * (b2 * a33 - a23 * b3) - b1 * (a12 * a33 - a23 * a13) + a13 * (a12 * b3 - b2 * a13)) / det
        local d3 = (a11 * (a22 * b3 - b2 * a23) - a12 * (a12 * b3 - b2 * a13) + b1 * (a12 * a23 - a22 * a13)) / det
        ang[1], ang[2], ang[3] = ang[1] + d1, ang[2] + d2, ang[3] + d3
        if th < 2e-3 then break end       -- (a small step: one Newton step is plenty)
      end
    end
    -- (each angle kept within the turn centred on its range - a full turn round is the same pose)
    local axs = j.axes
    for n = 1, 3 do
      local a = axs[n]
      local mid = a and (0.5 * (a.lo + a.hi) * a.sgn) or 0
      ang[n] = unwrap(ang[n], mid)
    end
    return aw, ax, ay, az
  end
  W.jointAngles = jointAngles
  -- (each of its axes in the world, given its zero frame: the first as it is, each next turned by the
  -- ones before)
  local function jointAxis(j, n, aw, ax, ay, az)
    local o, ang = j.ord, j.ang
    local cw, cx, cy, cz = aw, ax, ay, az
    for m = 1, n - 1 do
      local tw, tx_, ty_, tz_ = axq(o[m], ang[m])
      cw, cx, cy, cz = qmul(cw, cx, cy, cz, tw, tx_, ty_, tz_)
    end
    local k = o[n]
    return qrot(cw, cx, cy, cz, k == 1 and 1 or 0, k == 2 and 1 or 0, k == 3 and 1 or 0)
  end
  W.jointAxis = jointAxis
  -- the joint's own coordinate (MuJoCo's qpos) for each of its axes
  function W.jointQ(j, n) return j.ang[n] * j.axes[n].sgn end

  -- (springs - toward the pose he went down in - pushing as torques at the step's start)
  local VC = {}
  local prepJoints
  local SE = { {}, {}, {} }
  local function dualAxes(j, aw, ax, ay, az)
    for n = 1, 3 do local e = SE[n]; e[1], e[2], e[3] = jointAxis(j, n, aw, ax, ay, az) end
    local e1, e2, e3 = SE[1], SE[2], SE[3]
    local c23x, c23y, c23z = cross(e2[1], e2[2], e2[3], e3[1], e3[2], e3[3])
    local det = e1[1] * c23x + e1[2] * c23y + e1[3] * c23z
    if abs(det) > 0.15 then
      local c31x, c31y, c31z = cross(e3[1], e3[2], e3[3], e1[1], e1[2], e1[3])
      local c12x, c12y, c12z = cross(e1[1], e1[2], e1[3], e2[1], e2[2], e2[3])
      e1[1], e1[2], e1[3] = c23x / det, c23y / det, c23z / det
      e2[1], e2[2], e2[3] = c31x / det, c31y / det, c31z / det
      e3[1], e3[2], e3[3] = c12x / det, c12y / det, c12z / det
    end
    return SE
  end
  local function jointSprings()
    for i = 1, N do
      local j = J[i]
      if j and j.kStiff > 0 then
        local D = VC[i].e
        local c, p = j.c, j.p
        for n = 1, j.nax do
          local a = j.axes[n]
          local k = a.stiff * j.kStiff * (a.kOn or 1)
          if k > 0 then
            local q = j.ang[n] * a.sgn
            local Q = -k * (q - a.rest) * a.sgn
            local ex, ey, ez = D[n][1], D[n][2], D[n][3]
            tx[c], ty[c], tz[c] = tx[c] + ex * Q, ty[c] + ey * Q, tz[c] + ez * Q
            tx[p], ty[p], tz[p] = tx[p] - ex * Q, ty[p] - ey * Q, tz[p] - ez * Q
          end
        end
      end
    end
  end

  local TT = { 0, 0, 0 }
  local function solveJoint(j, h, limits)
    local p, c = j.p, j.c
    -- the joint's point: together
    local aP, aC = j.aP, j.aC
    local r1x, r1y, r1z = qrot(qw[c], qx[c], qy[c], qz[c], aC[1], aC[2], aC[3])
    local r2x, r2y, r2z = qrot(qw[p], qx[p], qy[p], qz[p], aP[1], aP[2], aP[3])
    local dx = (px[c] + r1x) - (px[p] + r2x)
    local dy = (py[c] + r1y) - (py[p] + r2y)
    local dz = (pz[c] + r1z) - (pz[p] + r2z)
    local C = sqrt(dx * dx + dy * dy + dz * dz)
    if C > 1e-9 then posCorr(c, r1x, r1y, r1z, p, r2x, r2y, r2z, dx / C, dy / C, dz / C, C, 0, h) end
    if not limits then return end
    -- its angles within their range (the locked ones held at 0)
    local aw, ax, ay, az = jointAngles(j)
    local ang, o = j.ang, j.ord
    local t1, t2, t3 = ang[1], ang[2], ang[3]
    local changed = false
    local tt = TT
    tt[1], tt[2], tt[3] = t1, t2, t3
    for n = 1, 3 do
      local a = j.axes[n]
      local v = tt[n]
      if a then
        local q = v * a.sgn
        local lo, hi = a.lo, a.hi
        if q < lo then tt[n] = lo * a.sgn; changed = true elseif q > hi then tt[n] = hi * a.sgn; changed = true end
      elseif abs(v) > 1e-7 then
        tt[n] = 0; changed = true
      end
    end
    if not changed then return end
    -- (where the child's frame should be: the joint's frame turned by the allowed angles)
    local ew, ex, ey, ez = aw, ax, ay, az
    for n = 1, 3 do
      local a1, b1, c1, d1 = axq(o[n], tt[n])
      ew, ex, ey, ez = qmul(ew, ex, ey, ez, a1, b1, c1, d1)
    end
    ew, ex, ey, ez = qmul(ew, ex, ey, ez, j.bw, -j.bx, -j.by, -j.bz)      -- (back to the child's state frame)
    local dw, dx2, dy2, dz2 = qmul(ew, ex, ey, ez, qw[c], -qx[c], -qy[c], -qz[c])
    if dw < 0 then dw, dx2, dy2, dz2 = -dw, -dx2, -dy2, -dz2 end
    angCorr(c, p, 2 * dx2, 2 * dy2, 2 * dz2, (h < 0.5) and W.SOFT_LIMIT or 0, h)
  end
  W.solveJoint = solveJoint

  ---------------------------------------------------------------------------
  -- contacts
  ---------------------------------------------------------------------------
  local CT = {}         -- this step's contacts
  local nCT = 0
  W.CT = CT
  local function addContact(i1, i2, p1x, p1y, p1z, nx, ny, nz, d, mu, soft, carV, kind, gi)
    -- (body 1's point p1, the normal n out of the other thing toward body 1, d the gap - below 0: into it)
    nCT = nCT + 1
    local c = CT[nCT]
    if not c then c = {}; CT[nCT] = c end
    c.i1, c.i2, c.nx, c.ny, c.nz, c.d, c.mu, c.soft, c.kind, c.g = i1, i2, nx, ny, nz, d, mu, soft, kind, gi
    c.r1x, c.r1y, c.r1z = p1x - px[i1], p1y - py[i1], p1z - pz[i1]
    c.l1x, c.l1y, c.l1z = qrotT(qw[i1], qx[i1], qy[i1], qz[i1], c.r1x, c.r1y, c.r1z)
    -- the other's point: where body 1's touches it
    local p2x, p2y, p2z = p1x - nx * d, p1y - ny * d, p1z - nz * d
    if i2 > 0 then
      c.r2x, c.r2y, c.r2z = p2x - px[i2], p2y - py[i2], p2z - pz[i2]
      c.l2x, c.l2y, c.l2z = qrotT(qw[i2], qx[i2], qy[i2], qz[i2], c.r2x, c.r2y, c.r2z)
    else
      c.r2x, c.r2y, c.r2z = p2x, p2y, p2z       -- (the world point)
    end
    c.cvx, c.cvy, c.cvz = 0, 0, 0
    if carV then c.cvx, c.cvy, c.cvz = carV[1], carV[2], carV[3] end
    c.ln = 0
    -- (the speed it comes in at, along the normal - for a bounce)
    local ux, uy, uz = pvel(i1, c.r1x, c.r1y, c.r1z)
    local tx_, ty_, tz_ = c.cvx, c.cvy, c.cvz
    if i2 > 0 then tx_, ty_, tz_ = pvel(i2, c.r2x, c.r2y, c.r2z) end
    c.vn0 = (ux - tx_) * nx + (uy - ty_) * ny + (uz - tz_) * nz
    c.rest = (kind == 'car') and W.REST_CAR or 0
  end

  -- (each shape's ends in the world, this step)
  local function shapesNow()
    for gi = 1, #G do
      local g = G[gi]
      local i = g.body
      local a, b = g.a, g.b
      local wa, wb = g.wa, g.wb
      wa[1], wa[2], wa[3] = wpt(i, a[1], a[2], a[3])
      wb[1], wb[2], wb[3] = wpt(i, b[1], b[2], b[3])
    end
  end

  local carNear = {}
  local selfPairs, nSelf = {}, 0
  -- (near enough to matter this frame: shapes to cars, shapes to each other)
  function W.broadphase(margin)
    shapesNow()
    nSelf = 0
    if W.enableSelf then
      for a = 1, #G do
        local ga = G[a]
        if not ga.small then
          for b = a + 1, #G do
            local gb = G[b]
            if not gb.small and ga.body ~= gb.body then
              local i, j = ga.body, gb.body
              local key = (i < j) and (i * 64 + j) or (j * 64 + i)
              if not excl[key] then
                local ax_ = 0.5 * (ga.wa[1] + ga.wb[1]) - 0.5 * (gb.wa[1] + gb.wb[1])
                local ay_ = 0.5 * (ga.wa[2] + ga.wb[2]) - 0.5 * (gb.wa[2] + gb.wb[2])
                local az_ = 0.5 * (ga.wa[3] + ga.wb[3]) - 0.5 * (gb.wa[3] + gb.wb[3])
                local rr = ga.bound + gb.bound + margin
                if ax_ * ax_ + ay_ * ay_ + az_ * az_ < rr * rr then
                  nSelf = nSelf + 1
                  local sp = selfPairs[nSelf]
                  if not sp then sp = {}; selfPairs[nSelf] = sp end
                  sp[1], sp[2] = a, b
                end
              end
            end
          end
        end
      end
    end
    for ci = 1, #cars do
      local c = cars[ci]
      local near = carNear[ci] or {}
      carNear[ci] = near
      local n = 0
      local rr = sqrt(c.h[1] ^ 2 + c.h[2] ^ 2 + c.h[3] ^ 2) + margin
      for gi = 1, #G do
        local g = G[gi]
        local mx = 0.5 * (g.wa[1] + g.wb[1]) - c.p[1]
        local my = 0.5 * (g.wa[2] + g.wb[2]) - c.p[2]
        local mz = 0.5 * (g.wa[3] + g.wb[3]) - c.p[3]
        local r = rr + g.bound
        if mx * mx + my * my + mz * mz < r * r then n = n + 1; near[n] = gi end
      end
      near.n = n
    end
  end

  -- a capsule (a shape: its ends in the world, radius) on body i against a car's box (now - moved along at
  -- its speed), as MuJoCo does it: apart - one contact at the closest points; into it - the whole limb pushed
  -- out the shortest way (one direction for the limb), touching at the ends of the part that's inside
  -- (Liang-Barsky: a segment's slab test along one axis - no closure)
  local function lbClip(p0, d, h, t0, t1, inside)
    if abs(d) < 1e-12 then
      if p0 < -h or p0 > h then inside = false end
      return t0, t1, inside
    end
    local ta, tb = (-h - p0) / d, (h - p0) / d
    if ta > tb then ta, tb = tb, ta end
    if ta > t0 then t0 = ta end
    if tb < t1 then t1 = tb end
    if t0 > t1 then inside = false end
    return t0, t1, inside
  end
  local function capsuleBox(i, gi, wa, wb, r, c, cp)
    local q = c.q
    local qw_, qx_, qy_, qz_ = q[1], q[2], q[3], q[4]
    local ax_, ay_, az_ = qrotT(qw_, qx_, qy_, qz_, wa[1] - cp[1], wa[2] - cp[2], wa[3] - cp[3])
    local bx_, by_, bz_ = qrotT(qw_, qx_, qy_, qz_, wb[1] - cp[1], wb[2] - cp[2], wb[3] - cp[3])
    local hx, hy, hz = c.h[1], c.h[2], c.h[3]
    -- (the part of the segment inside the box: Liang-Barsky)
    local t0, t1 = 0, 1
    local dx, dy, dz = bx_ - ax_, by_ - ay_, bz_ - az_
    local inside = true
    t0, t1, inside = lbClip(ax_, dx, hx, t0, t1, inside)
    if inside then t0, t1, inside = lbClip(ay_, dy, hy, t0, t1, inside) end
    if inside then t0, t1, inside = lbClip(az_, dz, hz, t0, t1, inside) end
    if inside and t1 >= t0 then
      local p0x, p0y, p0z = ax_ + dx * t0, ay_ + dy * t0, az_ + dz * t0
      local p1x, p1y, p1z = ax_ + dx * t1, ay_ + dy * t1, az_ + dz * t1
      -- the shortest way out for the whole inside part
      local best, nx, ny, nz = huge, 0, 0, 0
      local v
      v = hx + r - min(p0x, p1x); if v < best then best, nx, ny, nz = v, 1, 0, 0 end
      v = hx + r + max(p0x, p1x); if v < best then best, nx, ny, nz = v, -1, 0, 0 end
      v = hy + r - min(p0y, p1y); if v < best then best, nx, ny, nz = v, 0, 1, 0 end
      v = hy + r + max(p0y, p1y); if v < best then best, nx, ny, nz = v, 0, -1, 0 end
      v = hz + r - min(p0z, p1z); if v < best then best, nx, ny, nz = v, 0, 0, 1 end
      -- (never out through its underside - the ground is there: a foot under it goes out sideways / up)
      local off = (nx ~= 0 and hx) or (ny ~= 0 and hy) or hz
      local wnx, wny, wnz = qrot(qw_, qx_, qy_, qz_, nx, ny, nz)
      for k = 0, 1 do
        local lx, ly, lz = p0x, p0y, p0z
        if k == 1 then lx, ly, lz = p1x, p1y, p1z end
        local dpt = (lx * nx + ly * ny + lz * nz) - off - r      -- (below 0: that far in, along the way out)
        local sx, sy, sz = qrot(qw_, qx_, qy_, qz_, lx, ly, lz)
        sx, sy, sz = sx + cp[1], sy + cp[2], sz + cp[3]
        addContact(i, 0, sx - wnx * r, sy - wny * r, sz - wnz * r, wnx, wny, wnz, dpt, W.FRIC_CAR, W.SOFT_CAR, c.v, 'car', gi)
        if t1 - t0 < 1e-6 then break end
      end
      return
    end
    -- apart: the closest points (the segment sampled, each clamped to the box), one contact if within r
    local bestD, bx2, by2, bz2, kx2, ky2, kz2 = huge
    for sI = 0, 4 do
      local t = sI / 4
      local lx, ly, lz = ax_ + dx * t, ay_ + dy * t, az_ + dz * t
      local kx, ky, kz = min(hx, max(-hx, lx)), min(hy, max(-hy, ly)), min(hz, max(-hz, lz))
      local ddx, ddy, ddz = lx - kx, ly - ky, lz - kz
      local dd = ddx * ddx + ddy * ddy + ddz * ddz
      if dd < bestD then bestD, bx2, by2, bz2, kx2, ky2, kz2 = dd, lx, ly, lz, kx, ky, kz end
    end
    local dl = sqrt(bestD)
    if dl - r > 0.002 or dl < 1e-9 then return end
    local nx, ny, nz = (bx2 - kx2) / dl, (by2 - ky2) / dl, (bz2 - kz2) / dl
    if nz < -0.7 then return end           -- (under the car: not pushed down into the ground)
    local wnx, wny, wnz = qrot(qw_, qx_, qy_, qz_, nx, ny, nz)
    local sx, sy, sz = qrot(qw_, qx_, qy_, qz_, bx2, by2, bz2)
    sx, sy, sz = sx + cp[1], sy + cp[2], sz + cp[3]
    addContact(i, 0, sx - wnx * r, sy - wny * r, sz - wnz * r, wnx, wny, wnz, dl - r, W.FRIC_CAR, W.SOFT_CAR, c.v, 'car', gi)
  end

  -- each shape end's own ground (and a wall it's moving into), instead of the one plane for all of him:
  -- traced from outside once a frame (W.sampleGround with a sampler - luarag), kept per end. With some of
  -- him on a ledge and some over the drop, the plane under all of him was the ledge's - the rest of him lay
  -- on nothing. None set: the one plane, as before
  local endPl = {}
  local sampler = nil
  function W.setGroundSampler(fn)
    sampler = fn
    if not fn then for k in pairs(endPl) do endPl[k] = nil end end
  end
  -- (its middle too, on a longer one: the edge of a ledge under a shin / a back holds it up there - a pivot
  -- he tips over - rather than only its ends seeing ground, the middle sagging through the corner)
  local midW = {}
  local function midOf(gi, g)
    local m = midW[gi]
    if not m then m = { 0, 0, 0 }; midW[gi] = m end
    m[1], m[2], m[3] = (g.wa[1] + g.wb[1]) * 0.5, (g.wa[2] + g.wb[2]) * 0.5, (g.wa[3] + g.wb[3]) * 0.5
    return m
  end
  local function longOne(g)
    local dx, dy, dz = g.wb[1] - g.wa[1], g.wb[2] - g.wa[2], g.wb[3] - g.wa[3]
    return dx * dx + dy * dy + dz * dz > 0.15 * 0.15
  end
  function W.sampleGround(dt)
    if not sampler then return end
    shapesNow()
    for gi = 1, #G do
      local g = G[gi]
      endPl[3 * gi - 2] = sampler(3 * gi - 2, g.wa, g.r, dt, endPl[3 * gi - 2])
      if g.wb[1] ~= g.wa[1] or g.wb[2] ~= g.wa[2] or g.wb[3] ~= g.wa[3] then
        endPl[3 * gi] = sampler(3 * gi, g.wb, g.r, dt, endPl[3 * gi])
        if longOne(g) then endPl[3 * gi - 1] = sampler(3 * gi - 1, midOf(gi, g), g.r, dt, endPl[3 * gi - 1]) else endPl[3 * gi - 1] = nil end
      end
    end
  end
  local function endContacts(i, gi, w, r, e, g)
    local d = (w[1] - e.fx) * e.fnx + (w[2] - e.fy) * e.fny + (w[3] - e.fz) * e.fnz - r
    if d < 0.002 then addContact(i, 0, w[1] - e.fnx * r, w[2] - e.fny * r, w[3] - e.fnz * r, e.fnx, e.fny, e.fnz, d, e.edge and W.FRIC_EDGE or fric(g, W.FRIC_GROUND), W.SOFT_GROUND, nil, 'ground', gi) end
    if e.wx then
      local dw = (w[1] - e.wx) * e.wnx + (w[2] - e.wy) * e.wny + (w[3] - e.wz) * e.wnz - r
      -- (a wall: slippery - only ever traced from a few rays, it's no place to hang on by friction)
      if dw < 0.002 and dw > -0.3 then addContact(i, 0, w[1] - e.wnx * r, w[2] - e.wny * r, w[3] - e.wnz * r, e.wnx, e.wny, e.wnz, dw, W.FRIC_WALL, W.SOFT_GROUND, nil, 'ground', gi) end
    end
  end

  local function detect(tCar)
    nCT = 0
    shapesNow()
    if W.enableWorld then
      -- the ground: a plane through (cx, cy, z) with normal n
      local gx, gy, gz0, gnx, gny, gnz = ground.cx, ground.cy, ground.z, ground.nx, ground.ny, ground.nz
      for gi = 1, #G do
        local g = G[gi]
        local i = g.body
        local r = g.r
        local wa, wb = g.wa, g.wb
        local ea = sampler and endPl[3 * gi - 2]
        if ea then
          endContacts(i, gi, wa, r, ea, g)
          if wb[1] ~= wa[1] or wb[2] ~= wa[2] or wb[3] ~= wa[3] then
            local eb, em = endPl[3 * gi], endPl[3 * gi - 1]
            if eb then endContacts(i, gi, wb, r, eb, g) end
            if em then endContacts(i, gi, midOf(gi, g), r, em, g) end
          end
        else
        local da = (wa[1] - gx) * gnx + (wa[2] - gy) * gny + (wa[3] - gz0) * gnz - r
        if da < 0.002 then addContact(i, 0, wa[1] - gnx * r, wa[2] - gny * r, wa[3] - gnz * r, gnx, gny, gnz, da, fric(g, W.FRIC_GROUND), W.SOFT_GROUND, nil, 'ground', gi) end
        if wb[1] ~= wa[1] or wb[2] ~= wa[2] or wb[3] ~= wa[3] then
          local db = (wb[1] - gx) * gnx + (wb[2] - gy) * gny + (wb[3] - gz0) * gnz - r
          if db < 0.002 then addContact(i, 0, wb[1] - gnx * r, wb[2] - gny * r, wb[3] - gnz * r, gnx, gny, gnz, db, fric(g, W.FRIC_GROUND), W.SOFT_GROUND, nil, 'ground', gi) end
        end
        end
      end
      -- the cars: each shape against each box
      for ci = 1, #cars do
        local c = cars[ci]
        local near = carNear[ci]
        if near and near.n > 0 then
          local cp = c.pNow
          cp[1], cp[2], cp[3] = c.p[1] + c.v[1] * tCar, c.p[2] + c.v[2] * tCar, c.p[3] + c.v[3] * tCar
          for k = 1, near.n do
            local gi = near[k]
            local g = G[gi]
            capsuleBox(g.body, gi, g.wa, g.wb, g.r, c, cp)
          end
        end
      end
    end
    -- himself: capsule against capsule
    for k = 1, nSelf do
      local sp = selfPairs[k]
      local ga, gb = G[sp[1]], G[sp[2]]
      local a1, b1, a2, b2 = ga.wa, ga.wb, gb.wa, gb.wb
      local s, t = segSeg(a1[1], a1[2], a1[3], b1[1], b1[2], b1[3], a2[1], a2[2], a2[3], b2[1], b2[2], b2[3])
      local c1x, c1y, c1z = a1[1] + (b1[1] - a1[1]) * s, a1[2] + (b1[2] - a1[2]) * s, a1[3] + (b1[3] - a1[3]) * s
      local c2x, c2y, c2z = a2[1] + (b2[1] - a2[1]) * t, a2[2] + (b2[2] - a2[2]) * t, a2[3] + (b2[3] - a2[3]) * t
      local dx, dy, dz = c1x - c2x, c1y - c2y, c1z - c2z
      local dl = sqrt(dx * dx + dy * dy + dz * dz)
      local d = dl - ga.r - gb.r
      if d < 0.001 and dl > 1e-7 then
        local nx, ny, nz = dx / dl, dy / dl, dz / dl
        addContact(ga.body, gb.body, c1x - nx * ga.r, c1y - ny * ga.r, c1z - nz * ga.r, nx, ny, nz, d, W.FRIC_SELF, W.SOFT_SELF, nil, 'self', sp[1])
      end
    end
  end
  W.detect = detect

  local function solveContacts(h)
    for k = 1, nCT do
      local c = CT[k]
      local i1, i2 = c.i1, c.i2
      -- (the points as they are now - the bodies have moved since)
      local r1x, r1y, r1z = qrot(qw[i1], qx[i1], qy[i1], qz[i1], c.l1x, c.l1y, c.l1z)
      local p1x, p1y, p1z = px[i1] + r1x, py[i1] + r1y, pz[i1] + r1z
      local r2x, r2y, r2z, p2x, p2y, p2z
      if i2 > 0 then
        r2x, r2y, r2z = qrot(qw[i2], qx[i2], qy[i2], qz[i2], c.l2x, c.l2y, c.l2z)
        p2x, p2y, p2z = px[i2] + r2x, py[i2] + r2y, pz[i2] + r2z
      else
        r2x, r2y, r2z = 0, 0, 0
        p2x, p2y, p2z = c.r2x, c.r2y, c.r2z
      end
      local nx, ny, nz = c.nx, c.ny, c.nz
      local d = (p1x - p2x) * nx + (p1y - p2y) * ny + (p1z - p2z) * nz
      c.r1x, c.r1y, c.r1z = r1x, r1y, r1z
      if i2 > 0 then c.r2x_, c.r2y_, c.r2z_ = r2x, r2y, r2z else c.r2x_, c.r2y_, c.r2z_ = 0, 0, 0 end
      if d < 0 then
        local alpha, gamma = 0, 0
        -- (how far the two points moved together along the normal this step)
        local q1x, q1y, q1z = qrot(ow[i1], oqx[i1], oqy[i1], oqz[i1], c.l1x, c.l1y, c.l1z)
        local m1x, m1y, m1z = p1x - (ox[i1] + q1x), p1y - (oy[i1] + q1y), p1z - (oz[i1] + q1z)
        local m2x, m2y, m2z = c.cvx * h, c.cvy * h, c.cvz * h
        if i2 > 0 then
          local q2x, q2y, q2z = qrot(ow[i2], oqx[i2], oqy[i2], oqz[i2], c.l2x, c.l2y, c.l2z)
          m2x, m2y, m2z = p2x - (ox[i2] + q2x), p2y - (oy[i2] + q2y), p2z - (oz[i2] + q2z)
        end
        local dn = (m1x - m2x) * nx + (m1y - m2y) * ny + (m1z - m2z) * nz
        if c.soft > 0 then
          -- (soft, as MuJoCo's: a spring of time constant 'soft', critically damped - an overlap pushed
          -- apart over a few hundredths of a second, without flinging him)
          local w1 = genW(i1, r1x, r1y, r1z, nx, ny, nz)
          local w2 = genW(i2, r2x, r2y, r2z, nx, ny, nz)
          alpha = (w1 + w2) * c.soft * c.soft
          gamma = 2 * W.SOFT_DAMP * c.soft / h
        else
          -- (hard: out at once - but an overlap that wasn't made this step (squeezed in, started inside) is
          -- pushed out no faster than DEPEN_V, not in one jump)
          -- (what it's already been moved out this step counts: each contact, each pass alone was held to it,
          -- but a dozen of them on one part, several passes - the ground jumping up under him at a mesh edge
          -- fired him off at 30 m/s)
          local allowed = max(0, W.DEPEN_V * h - dn)
          if -d > allowed then d = -allowed end
        end
        local dl = posCorr(i1, r1x, r1y, r1z, i2, r2x, r2y, r2z, nx, ny, nz, d, alpha, h, gamma, dn)
        c.ln = c.ln + dl
        -- static friction: the points' slide along the surface this step taken back, if the grip holds
        local q1x, q1y, q1z = qrot(ow[i1], oqx[i1], oqy[i1], oqz[i1], c.l1x, c.l1y, c.l1z)
        local s1x, s1y, s1z = (px[i1] + qrot(qw[i1], qx[i1], qy[i1], qz[i1], c.l1x, c.l1y, c.l1z)) - (ox[i1] + q1x), 0, 0
        do
          local ax_, ay_, az_ = qrot(qw[i1], qx[i1], qy[i1], qz[i1], c.l1x, c.l1y, c.l1z)
          s1x, s1y, s1z = (px[i1] + ax_) - (ox[i1] + q1x), (py[i1] + ay_) - (oy[i1] + q1y), (pz[i1] + az_) - (oz[i1] + q1z)
        end
        local s2x, s2y, s2z = c.cvx * h, c.cvy * h, c.cvz * h
        if i2 > 0 then
          local q2x, q2y, q2z = qrot(ow[i2], oqx[i2], oqy[i2], oqz[i2], c.l2x, c.l2y, c.l2z)
          local bx_, by_, bz_ = qrot(qw[i2], qx[i2], qy[i2], qz[i2], c.l2x, c.l2y, c.l2z)
          s2x, s2y, s2z = (px[i2] + bx_) - (ox[i2] + q2x), (py[i2] + by_) - (oy[i2] + q2y), (pz[i2] + bz_) - (oz[i2] + q2z)
        end
        local dpx, dpy, dpz = s1x - s2x, s1y - s2y, s1z - s2z
        local dn = dpx * nx + dpy * ny + dpz * nz
        local tx_, ty_, tz_ = dpx - nx * dn, dpy - ny * dn, dpz - nz * dn
        local tl = sqrt(tx_ * tx_ + ty_ * ty_ + tz_ * tz_)
        if tl > 1e-9 then
          local ux, uy, uz = tx_ / tl, ty_ / tl, tz_ / tl
          local r1bx, r1by, r1bz = qrot(qw[i1], qx[i1], qy[i1], qz[i1], c.l1x, c.l1y, c.l1z)
          local r2bx, r2by, r2bz = 0, 0, 0
          if i2 > 0 then r2bx, r2by, r2bz = qrot(qw[i2], qx[i2], qy[i2], qz[i2], c.l2x, c.l2y, c.l2z) end
          local wt = genW(i1, r1bx, r1by, r1bz, ux, uy, uz) + genW(i2, r2bx, r2by, r2bz, ux, uy, uz)
          if wt > 1e-12 and tl / wt < c.mu * abs(c.ln) then
            posCorr(i1, r1bx, r1by, r1bz, i2, r2bx, r2by, r2bz, ux, uy, uz, tl, 0, h)
          end
        end
      end
    end
  end

  -- (after the speeds are taken from the move: sliding friction, no bounce)
  local function velContacts(h)
    for k = 1, nCT do
      local c = CT[k]
      if c.ln ~= 0 then
        local i1, i2 = c.i1, c.i2
        local r1x, r1y, r1z = c.r1x, c.r1y, c.r1z
        local r2x, r2y, r2z = c.r2x_, c.r2y_, c.r2z_
        local v1x, v1y, v1z = pvel(i1, r1x, r1y, r1z)
        local v2x, v2y, v2z = c.cvx, c.cvy, c.cvz
        if i2 > 0 then v2x, v2y, v2z = pvel(i2, r2x, r2y, r2z) end
        local dvx, dvy, dvz = v1x - v2x, v1y - v2y, v1z - v2z
        local nx, ny, nz = c.nx, c.ny, c.nz
        local vn = dvx * nx + dvy * ny + dvz * nz
        local tx_, ty_, tz_ = dvx - nx * vn, dvy - ny * vn, dvz - nz * vn
        local vt = sqrt(tx_ * tx_ + ty_ * ty_ + tz_ * tz_)
        local Dx, Dy, Dz = 0, 0, 0
        if vt > 1e-9 then
          local fn = abs(c.ln) / (h * h)
          local k_ = min(h * c.mu * fn, vt) / vt
          Dx, Dy, Dz = -tx_ * k_, -ty_ * k_, -tz_ * k_
        end
        -- (no bounce - or, off a car, a little: back out at a share of the speed it came in at)
        local vnT = 0
        if c.rest > 0 and c.vn0 < -1 then vnT = -c.rest * c.vn0 end
        if vn < vnT then Dx, Dy, Dz = Dx + nx * (vnT - vn), Dy + ny * (vnT - vn), Dz + nz * (vnT - vn) end
        local dl = sqrt(Dx * Dx + Dy * Dy + Dz * Dz)
        if dl > 1e-9 then
          local ux, uy, uz = Dx / dl, Dy / dl, Dz / dl
          local w1 = genW(i1, r1x, r1y, r1z, ux, uy, uz)
          local w2 = genW(i2, r2x, r2y, r2z, ux, uy, uz)
          local P = dl / (w1 + w2)
          local Px, Py, Pz = ux * P, uy * P, uz * P
          vx[i1], vy[i1], vz[i1] = vx[i1] + Px * im[i1], vy[i1] + Py * im[i1], vz[i1] + Pz * im[i1]
          local a, b, cc = invI(i1, cross(r1x, r1y, r1z, Px, Py, Pz))
          wx[i1], wy[i1], wz[i1] = wx[i1] + a, wy[i1] + b, wz[i1] + cc
          if i2 > 0 then
            vx[i2], vy[i2], vz[i2] = vx[i2] - Px * im[i2], vy[i2] - Py * im[i2], vz[i2] - Pz * im[i2]
            local a2, b2, c2 = invI(i2, cross(r2x, r2y, r2z, Px, Py, Pz))
            wx[i2], wy[i2], wz[i2] = wx[i2] - a2, wy[i2] - b2, wz[i2] - c2
          end
        end
      end
    end
  end

  -- THE JOINTS AT SPEED LEVEL (after the speeds are taken from the move): the whole chain solved together a
  -- few passes - each joint's point moving with both its bodies, its locked axes and an axis at its limit
  -- not turning on into it, and its damping (implicit, as MuJoCo's - steady at any strength) - so a joint's
  -- damping acts against everything it's held to, not just its light neighbour
  W.VEL_ITERS = 4
  W.POS_ITERS = 1
  local LIM_EPS = 0.002
  -- (each body's inverse inertia in the world, as a matrix - the speed solve uses it many times a step)
  local IW = {}
  for i = 1, N do IW[i] = { 0, 0, 0, 0, 0, 0, 0, 0, 0 } end
  local RM = {}
  local function inertiaWorld()
    for i = 1, N do
      q2m(qw[i], qx[i], qy[i], qz[i], RM)
      local a, b, c = iIx[i], iIy[i], iIz[i]
      local M = IW[i]
      for r = 0, 2 do
        local r1, r2, r3 = RM[r * 3 + 1], RM[r * 3 + 2], RM[r * 3 + 3]
        for col = r, 2 do
          local v = r1 * a * RM[col * 3 + 1] + r2 * b * RM[col * 3 + 2] + r3 * c * RM[col * 3 + 3]
          M[r * 3 + col + 1] = v; M[col * 3 + r + 1] = v
        end
      end
    end
  end
  local function iw(i, x, y, z)
    local M = IW[i]
    return M[1] * x + M[2] * y + M[3] * z, M[4] * x + M[5] * y + M[6] * z, M[7] * x + M[8] * y + M[9] * z
  end
  -- (each joint, once a step: its angles, its axes in the world and their dual set - f_n . e_m = 1 if n = m,
  -- else 0: a push along f_n changes that joint coordinate's speed only, as MuJoCo's own coordinates)
  function prepJoints()
    for i = 1, N do
      local j = J[i]
      if j then
        local v = VC[i]
        if not v then
          v = { e = { {}, {}, {} }, ic = { {}, {}, {} }, ip = { {}, {}, {} }, w = {}, mode = {}, gam = {}, P = {}, K = {} }
          VC[i] = v
        end
        local aw, ax, ay, az = jointAngles(j)
        local E = v.e
        for n = 1, 3 do local e = E[n]; e[1], e[2], e[3] = jointAxis(j, n, aw, ax, ay, az) end
        local e1, e2, e3 = E[1], E[2], E[3]
        local c23x, c23y, c23z = cross(e2[1], e2[2], e2[3], e3[1], e3[2], e3[3])
        local det = e1[1] * c23x + e1[2] * c23y + e1[3] * c23z
        if abs(det) > 0.15 then
          local c31x, c31y, c31z = cross(e3[1], e3[2], e3[3], e1[1], e1[2], e1[3])
          local c12x, c12y, c12z = cross(e1[1], e1[2], e1[3], e2[1], e2[2], e2[3])
          e1[1], e1[2], e1[3] = c23x / det, c23y / det, c23z / det
          e2[1], e2[2], e2[3] = c31x / det, c31y / det, c31z / det
          e3[1], e3[2], e3[3] = c12x / det, c12y / det, c12z / det
        end
      end
    end
  end
  local function velPrep(h)
    inertiaWorld()
    for i = 1, N do
      local j = J[i]
      if j then
        local v = VC[i]
        local c, p = j.c, j.p
        local rcx, rcy, rcz = qrot(qw[c], qx[c], qy[c], qz[c], j.aC[1], j.aC[2], j.aC[3])
        local rpx_, rpy_, rpz_ = qrot(qw[p], qx[p], qy[p], qz[p], j.aP[1], j.aP[2], j.aP[3])
        v.rcx, v.rcy, v.rcz, v.rpx, v.rpy, v.rpz = rcx, rcy, rcz, rpx_, rpy_, rpz_
        -- the joint point's push matrix: K = (1/mc + 1/mp) I + [rc] Ic^-1 [rc]' + [rp] Ip^-1 [rp]' - inverted
        local K = v.K
        local m0 = im[c] + im[p]
        local k11, k12, k13, k22, k23, k33 = m0, 0, 0, m0, 0, m0
        for side = 1, 2 do
          local b, rx_, ry_, rz_ = c, rcx, rcy, rcz
          if side == 2 then b, rx_, ry_, rz_ = p, rpx_, rpy_, rpz_ end
          local M = IW[b]
          -- [r] = [[0,-z,y],[z,0,-x],[-y,x,0]]; A = [r] M [r]'
          -- rows of [r] M:
          local a1x, a1y, a1z = -rz_ * M[4] + ry_ * M[7], -rz_ * M[5] + ry_ * M[8], -rz_ * M[6] + ry_ * M[9]
          local a2x, a2y, a2z = rz_ * M[1] - rx_ * M[7], rz_ * M[2] - rx_ * M[8], rz_ * M[3] - rx_ * M[9]
          local a3x, a3y, a3z = -ry_ * M[1] + rx_ * M[4], -ry_ * M[2] + rx_ * M[5], -ry_ * M[3] + rx_ * M[6]
          -- times [r]' (columns = rows of [r]):  row r1 = (0,-z,y), r2 = (z,0,-x), r3 = (-y,x,0)
          k11 = k11 + (-a1y * rz_ + a1z * ry_)
          k12 = k12 + (a1x * rz_ - a1z * rx_)
          k13 = k13 + (-a1x * ry_ + a1y * rx_)
          k22 = k22 + (a2x * rz_ - a2z * rx_)
          k23 = k23 + (-a2x * ry_ + a2y * rx_)
          k33 = k33 + (-a3x * ry_ + a3y * rx_)
        end
        local i11 = k22 * k33 - k23 * k23
        local i12 = k13 * k23 - k12 * k33
        local i13 = k12 * k23 - k13 * k22
        local det = k11 * i11 + k12 * i12 + k13 * i13
        if abs(det) < 1e-12 then det = 1e-12 end
        K[1], K[2], K[3] = i11 / det, i12 / det, i13 / det
        K[4], K[5], K[6] = i12 / det, (k11 * k33 - k13 * k13) / det, (k12 * k13 - k11 * k23) / det
        K[7], K[8], K[9] = i13 / det, (k12 * k13 - k11 * k23) / det, (k11 * k22 - k12 * k12) / det
        for n = 1, 3 do
          local e = v.e[n]
          local ic, ip = v.ic[n], v.ip[n]
          ic[1], ic[2], ic[3] = iw(c, e[1], e[2], e[3])
          ip[1], ip[2], ip[3] = iw(p, e[1], e[2], e[3])
          v.w[n] = e[1] * (ic[1] + ip[1]) + e[2] * (ic[2] + ip[2]) + e[3] * (ic[3] + ip[3])
          v.P[n] = 0
          local a = j.axes[n]
          local mode, gam = 0, 0
          if not a then mode = 3                      -- (locked)
          else
            local q = j.ang[n] * a.sgn
            if q <= a.lo + LIM_EPS then mode = 1 elseif q >= a.hi - LIM_EPS then mode = 2 end
            local cd = a.damp * j.kDamp
            if cd > 0 then gam = 1 / (cd * h) end
          end
          v.mode[n], v.gam[n] = mode, gam
        end
      end
    end
  end
  local function velJoints(h)
    velPrep(h)
    for it = 1, W.VEL_ITERS do
      for i = 1, N do
        local j = J[i]
        if j then
          local v = VC[i]
          local c, p = j.c, j.p
          -- the joint's point: both bodies' speed there the same (solved in full, 3D)
          local rcx, rcy, rcz, rpx_, rpy_, rpz_ = v.rcx, v.rcy, v.rcz, v.rpx, v.rpy, v.rpz
          local dx = (vx[c] + wy[c] * rcz - wz[c] * rcy) - (vx[p] + wy[p] * rpz_ - wz[p] * rpy_)
          local dy = (vy[c] + wz[c] * rcx - wx[c] * rcz) - (vy[p] + wz[p] * rpx_ - wx[p] * rpz_)
          local dz = (vz[c] + wx[c] * rcy - wy[c] * rcx) - (vz[p] + wx[p] * rpy_ - wy[p] * rpx_)
          local K = v.K
          local Px = -(K[1] * dx + K[2] * dy + K[3] * dz)
          local Py = -(K[4] * dx + K[5] * dy + K[6] * dz)
          local Pz = -(K[7] * dx + K[8] * dy + K[9] * dz)
          local mc, mp = im[c], im[p]
          vx[c], vy[c], vz[c] = vx[c] + Px * mc, vy[c] + Py * mc, vz[c] + Pz * mc
          local a, b, cc = iw(c, rcy * Pz - rcz * Py, rcz * Px - rcx * Pz, rcx * Py - rcy * Px)
          wx[c], wy[c], wz[c] = wx[c] + a, wy[c] + b, wz[c] + cc
          vx[p], vy[p], vz[p] = vx[p] - Px * mp, vy[p] - Py * mp, vz[p] - Pz * mp
          a, b, cc = iw(p, rpy_ * Pz - rpz_ * Py, rpz_ * Px - rpx_ * Pz, rpx_ * Py - rpy_ * Px)
          wx[p], wy[p], wz[p] = wx[p] - a, wy[p] - b, wz[p] - cc
          -- its axes: locked / at a limit / damped
          local axs = j.axes
          for n = 1, 3 do
            local mode, gam = v.mode[n], v.gam[n]
            if mode > 0 or gam > 0 then
              local e = v.e[n]
              local s = (wx[c] - wx[p]) * e[1] + (wy[c] - wy[p]) * e[2] + (wz[c] - wz[p]) * e[3]
              local P = 0
              if mode == 3 then P = -s / v.w[n]
              else
                local sq = s * axs[n].sgn
                if (mode == 1 and sq < 0) or (mode == 2 and sq > 0) then
                  P = -s / v.w[n]
                elseif gam > 0 then
                  -- (damping: s + gam P_total = 0, solved a pass at a time)
                  P = -(s + gam * v.P[n]) / (v.w[n] + gam)
                  v.P[n] = v.P[n] + P
                end
              end
              if P ~= 0 then
                local ic, ip = v.ic[n], v.ip[n]
                wx[c], wy[c], wz[c] = wx[c] + ic[1] * P, wy[c] + ic[2] * P, wz[c] + ic[3] * P
                wx[p], wy[p], wz[p] = wx[p] - ip[1] * P, wy[p] - ip[2] * P, wz[p] - ip[3] * P
              end
            end
          end
        end
      end
    end
  end
  local jointDamping = velJoints
  W.jointDamping = jointDamping
  ---------------------------------------------------------------------------
  -- one short step
  ---------------------------------------------------------------------------
  W.onSub = nil            -- (called before each short step - the muscles: forces / torques added to fx.. / tx..)
  W.subK = 0
  W.time = 0
  function W.substep(h, tCar)
    for i = 1, N do fx[i], fy[i], fz[i], tx[i], ty[i], tz[i] = 0, 0, 0, 0, 0, 0 end
    if W.onSub then W.onSub(h) end
    prepJoints()
    jointSprings()
    local g = W.GRAV
    for i = 1, N do
      -- speed from the forces
      local k = im[i] * h
      vx[i], vy[i], vz[i] = vx[i] + fx[i] * k, vy[i] + fy[i] * k, vz[i] + (fz[i] * im[i] + g) * h
      -- (turning: the torque against the spin's own - in its own frame)
      local w_, a, b, c = qw[i], qx[i], qy[i], qz[i]
      local lwx, lwy, lwz = qrotT(w_, a, b, c, wx[i], wy[i], wz[i])
      local ltx, lty, ltz = qrotT(w_, a, b, c, tx[i], ty[i], tz[i])
      local Lx, Ly, Lz = Ix[i] * lwx, Iy[i] * lwy, Iz[i] * lwz
      local gx, gy, gz = cross(lwx, lwy, lwz, Lx, Ly, Lz)
      lwx = lwx + h * (ltx - gx) * iIx[i]
      lwy = lwy + h * (lty - gy) * iIy[i]
      lwz = lwz + h * (ltz - gz) * iIz[i]
      local nx_, ny_, nz_ = qrot(w_, a, b, c, lwx, lwy, lwz)
      local sp = sqrt(nx_ * nx_ + ny_ * ny_ + nz_ * nz_)
      if sp > W.WMAX then local s = W.WMAX / sp; nx_, ny_, nz_ = nx_ * s, ny_ * s, nz_ * s end
      wx[i], wy[i], wz[i] = nx_, ny_, nz_
    end
    -- the joints at speed level (coupled along the chain; damping implicit - on the speeds the parts move with)
    jointDamping(h)
    for i = 1, N do
      -- the move
      local w_, a, b, c = qw[i], qx[i], qy[i], qz[i]
      ox[i], oy[i], oz[i] = px[i], py[i], pz[i]
      ow[i], oqx[i], oqy[i], oqz[i] = w_, a, b, c
      px[i], py[i], pz[i] = px[i] + vx[i] * h, py[i] + vy[i] * h, pz[i] + vz[i] * h
      local rw, rx, ry, rz = qmul(0, wx[i], wy[i], wz[i], w_, a, b, c)
      qw[i], qx[i], qy[i], qz[i] = qnorm(w_ + 0.5 * h * rw, a + 0.5 * h * rx, b + 0.5 * h * ry, c + 0.5 * h * rz)
    end
    detect(tCar)
    for it = 1, W.POS_ITERS do
      for i = 1, N do local j = J[i]; if j then solveJoint(j, h, true) end end
    end
    solveContacts(h)
    -- speeds from the move
    for i = 1, N do
      vx[i], vy[i], vz[i] = (px[i] - ox[i]) / h, (py[i] - oy[i]) / h, (pz[i] - oz[i]) / h
      local dw, dx, dy, dz = qmul(qw[i], qx[i], qy[i], qz[i], ow[i], -oqx[i], -oqy[i], -oqz[i])
      local s = 2 / h
      if dw < 0 then s = -s end
      wx[i], wy[i], wz[i] = dx * s, dy * s, dz * s
    end
    velContacts(h)
    -- (a safety net: no part faster than VMAX - a car jumping into him, a game hitch)
    local vm = W.VMAX
    for i = 1, N do
      local sp = sqrt(vx[i] * vx[i] + vy[i] * vy[i] + vz[i] * vz[i])
      if sp > vm then local k = vm / sp; vx[i], vy[i], vz[i] = vx[i] * k, vy[i] * k, vz[i] * k end
    end
    W.time = W.time + h
    W.subK = W.subK + 1
  end

  -- a frame: cut into short steps (the cars moving on at their speed through it)
  function W.step(dt)
    local n = max(1, math.ceil(dt / W.SUB_H - 1e-6))
    local h = dt / n
    W.broadphase(0.05 + 0.1 * 0)
    for s = 1, n do W.substep(h, (s - 0.5) * h) end
    for ci = 1, #cars do
      local c = cars[ci]
      c.p[1], c.p[2], c.p[3] = c.p[1] + c.v[1] * dt, c.p[2] + c.v[2] * dt, c.p[3] + c.v[3] * dt
    end
    return n
  end

  -- (the cars' tables kept and refilled each frame - not five new tables a car a frame)
  local carPool = {}
  function W.setCars(list)
    local n = 0
    for k, c in ipairs(list or {}) do
      n = k
      local e = carPool[k]
      if not e then e = { p = { 0, 0, 0 }, q = { 1, 0, 0, 0 }, h = { 0, 0, 0 }, v = { 0, 0, 0 }, pNow = { 0, 0, 0 } }; carPool[k] = e end
      e.p[1], e.p[2], e.p[3] = c.p[1], c.p[2], c.p[3]
      e.q[1], e.q[2], e.q[3], e.q[4] = c.q[1], c.q[2], c.q[3], c.q[4]
      e.h[1], e.h[2], e.h[3] = c.h[1], c.h[2], c.h[3]
      local cv = c.v
      if cv then e.v[1], e.v[2], e.v[3] = cv[1], cv[2], cv[3] else e.v[1], e.v[2], e.v[3] = 0, 0, 0 end
      e.id = c.id
      cars[k] = e
    end
    for k = #cars, n + 1, -1 do cars[k] = nil end
  end
  function W.setGround(z, nx, ny, nz, cx, cy)
    ground.z, ground.nx, ground.ny, ground.nz, ground.cx, ground.cy = z, nx, ny, nz, cx or 0, cy or 0
  end

  -- (a whole pose: each body put where the model's rest pose turned by rot (w,x,y,z) puts it, at offset o)
  function W.setRest(rw, rx, ry, rz, ox_, oy_, oz_)
    for i = 1, N do
      local b = B[i]
      local x, y, z = qrot(rw, rx, ry, rz, b.c0[1], b.c0[2], b.c0[3])
      px[i], py[i], pz[i] = ox_ + x, oy_ + y, oz_ + z
      local R = b.R0          -- (rows: the state axes in the model's frame -> state frame to model: its transpose)
      local sw, sx, sy, sz = m2q(R[1], R[4], R[7], R[2], R[5], R[8], R[3], R[6], R[9])
      qw[i], qx[i], qy[i], qz[i] = qnorm(qmul(rw, rx, ry, rz, sw, sx, sy, sz))
      vx[i], vy[i], vz[i], wx[i], wy[i], wz[i] = 0, 0, 0, 0, 0, 0
    end
    for i = 1, N do if J[i] then J[i].tracked = false end end
  end

  -- (each joint turned a little back toward its rest angles: k the share - fitting him to the game's points,
  -- the turns the points don't fix (an upper arm's twist) stay as near rest as they can, as MuJoCo's do)
  function W.towardRest(k, alpha)
    for i = 1, N do
      local j = J[i]
      if j then
        local aw, ax, ay, az = jointAngles(j)
        local o, ang = j.ord, j.ang
        local ew, ex, ey, ez = aw, ax, ay, az
        for n = 1, 3 do
          local a1, b1, c1, d1 = axq(o[n], ang[n] * (1 - k))
          ew, ex, ey, ez = qmul(ew, ex, ey, ez, a1, b1, c1, d1)
        end
        local c, p = j.c, j.p
        ew, ex, ey, ez = qmul(ew, ex, ey, ez, j.bw, -j.bx, -j.by, -j.bz)
        local dw, dx, dy, dz = qmul(ew, ex, ey, ez, qw[c], -qx[c], -qy[c], -qz[c])
        if dw < 0 then dw, dx, dy, dz = -dw, -dx, -dy, -dz end
        angCorr(c, p, 2 * dx, 2 * dy, 2 * dz, alpha or 0, 1)
      end
    end
  end

  -- (rebuilt from the pelvis out: each joint's angles - within their range, the locked ones 0 - put each
  -- body exactly where its parent and joint say: no gaps, nothing past a limit)
  function W.rebuild()
    for i = 1, N do
      local j = J[i]
      if j then
        jointAngles(j)
        local o, ang = j.ord, j.ang
        for n = 1, 3 do
          local a = j.axes[n]
          if a then
            local q = ang[n] * a.sgn
            if q < a.lo then q = a.lo elseif q > a.hi then q = a.hi end
            ang[n] = q * a.sgn
          else ang[n] = 0 end
        end
        local p, c = j.p, i
        local ew, ex, ey, ez = qmul(qw[p], qx[p], qy[p], qz[p], j.jw, j.jx, j.jy, j.jz)
        for n = 1, 3 do
          local a1, b1, c1, d1 = axq(o[n], ang[n])
          ew, ex, ey, ez = qmul(ew, ex, ey, ez, a1, b1, c1, d1)
        end
        qw[c], qx[c], qy[c], qz[c] = qnorm(qmul(ew, ex, ey, ez, j.bw, -j.bx, -j.by, -j.bz))
        local jx, jy, jz = wpt(p, j.aP[1], j.aP[2], j.aP[3])
        local rx, ry, rz = qrot(qw[c], qx[c], qy[c], qz[c], j.aC[1], j.aC[2], j.aC[3])
        px[c], py[c], pz[c] = jx - rx, jy - ry, jz - rz
      end
    end
  end

  -- the model's body frame (origin, turn) of body i: MuJoCo's xpos / xquat
  function W.bodyFrame(i)
    local br, bo = bodyRot[i], bodyOff[i]
    local x, y, z = wpt(i, bo[1], bo[2], bo[3])
    local w, a, b, c = qmul(qw[i], qx[i], qy[i], qz[i], br[1], br[2], br[3], br[4])
    return x, y, z, w, a, b, c
  end

  -- whole body: centre of mass, its speed, momentum about it, the inertia (3x3, rows)
  function W.whole()
    local M, cx, cy, cz, lx, ly, lz = 0, 0, 0, 0, 0, 0, 0
    for i = 1, N do
      local m = mass[i]
      M = M + m
      cx, cy, cz = cx + m * px[i], cy + m * py[i], cz + m * pz[i]
      lx, ly, lz = lx + m * vx[i], ly + m * vy[i], lz + m * vz[i]
    end
    cx, cy, cz = cx / M, cy / M, cz / M
    local vcx, vcy, vcz = lx / M, ly / M, lz / M
    local Lx, Ly, Lz = 0, 0, 0
    local I = { 0, 0, 0, 0, 0, 0, 0, 0, 0 }
    local R = {}
    for i = 1, N do
      local m = mass[i]
      local rx, ry, rz = px[i] - cx, py[i] - cy, pz[i] - cz
      local ux, uy, uz = vx[i] - vcx, vy[i] - vcy, vz[i] - vcz
      local ax, ay, az = cross(rx, ry, rz, ux, uy, uz)
      -- (its own spin's momentum: I w, in the world)
      local w_, a, b, c = qw[i], qx[i], qy[i], qz[i]
      local lwx, lwy, lwz = qrotT(w_, a, b, c, wx[i], wy[i], wz[i])
      local sx, sy, sz = qrot(w_, a, b, c, Ix[i] * lwx, Iy[i] * lwy, Iz[i] * lwz)
      Lx, Ly, Lz = Lx + m * ax + sx, Ly + m * ay + sy, Lz + m * az + sz
      q2m(w_, a, b, c, R)
      local d = { Ix[i], Iy[i], Iz[i] }
      for r = 1, 3 do
        for col = 1, 3 do
          local s = 0
          for k = 1, 3 do s = s + R[(r - 1) * 3 + k] * d[k] * R[(col - 1) * 3 + k] end
          I[(r - 1) * 3 + col] = I[(r - 1) * 3 + col] + s
        end
      end
      local rr = rx * rx + ry * ry + rz * rz
      local rv = { rx, ry, rz }
      for r = 1, 3 do
        for col = 1, 3 do
          I[(r - 1) * 3 + col] = I[(r - 1) * 3 + col] + m * ((r == col and rr or 0) - rv[r] * rv[col])
        end
      end
    end
    return { com = { cx, cy, cz }, vel = { vcx, vcy, vcz }, L = { Lx, Ly, Lz }, I = I, M = M }
  end

  -- a body's subtree: its mass and centre of mass
  local kids = {}
  for i = 1, N do kids[i] = {} end
  for i = 1, N do if parent[i] > 0 then table.insert(kids[parent[i]], i) end end
  W.kids = kids
  function W.subtree(i)
    local M, cx, cy, cz = 0, 0, 0, 0
    local stack = { i }
    while #stack > 0 do
      local b = table.remove(stack)
      M = M + mass[b]
      cx, cy, cz = cx + mass[b] * px[b], cy + mass[b] * py[b], cz + mass[b] * pz[b]
      for _, k in ipairs(kids[b]) do stack[#stack + 1] = k end
    end
    return M, cx / M, cy / M, cz / M
  end

  function W.contacts() return CT, nCT end
  W.qrot, W.qrotT, W.qmul, W.qnorm, W.cross, W.m2q, W.axq = qrot, qrotT, qmul, qnorm, cross, m2q, axq
  W.rotBy = rotBy
  return W
end
