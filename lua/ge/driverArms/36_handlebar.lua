-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 36: HANDLEBARS - a car steered by a bar, its throttle and brake on the bar's grips (the 6-wheeled
-- ATV). The game names that bar's throttle and brake as the car's pedals: his feet went up to his hands, and his hands
-- held a steering wheel that isn't there. Here:
--   his hands round the two grips, turned with the bar as it steers (the grips' own nodes, live)
--   the throttle hand's wrist rolled back as the throttle opens (barTwist at full throttle)
--   the brake hand's first two fingers out on the lever, pulled in with the brake; the other two round the grip
--   his shoulders turned a little with the bar (BAR_TWIST_K of its turn); his seat and lean otherwise as ever
--   his feet flat on the floor in front of the seat - the car's own floor, read from its models once
-- Found by itself: a throttle and a brake far apart across the car, up near his hands rather than down by the floor.
-- Fitted in pose mode: each wrist's handles move the fist on its grip and turn it round the bar, the feet's as ever.
local abs, min, max, sin, cos, rad, deg, sqrt, floor = math.abs, math.min, math.max, math.sin, math.cos, math.rad, math.deg, math.sqrt, math.floor
local atan2 = math.atan2 or math.atan
local pairs, ipairs, type, tostring, tonumber, pcall = pairs, ipairs, type, tostring, tonumber, pcall
local math, table, string = math, table, string

BAR_SEP_MIN = 0.30          -- the two grips at least this far apart across the car (m)
BAR_DROP_MAX = 0.75         -- and no further below his eyes than this (a car's pedals are 0.8 - 1.0 m below them)
BAR_LEVEL_MAX = 0.15        -- the two grips level and in line with each other, within this (m)
BAR_GRIP_IN = 0.06          -- the middle of his fist this far in from the grip's end node (m)
BAR_TWIST_K = 0.35          -- his shoulders turn by this much of the bar's turn
BAR_TWIST_MAX = 12          -- at most (deg)
BAR_ELBOW = { side = 0.7, back = 0.3, down = 0.6 }   -- where his elbows point: out to the sides and down
BAR_FINGERS = { rest = { 8, 18, 12 }, pull = { 22, 30, 20 } }  -- the brake fingers' joints bent (deg): on the lever / + at full brake
BAR_FOOT_FWD = 0.55         -- the balls of his feet this far ahead of his hips, unless the floor stops sooner (m)
BAR_FOOT_SIDE = 0.0         -- ... and this much further out than his hips (m)
BAR_TOE = 0.06              -- the ball of the foot this far back from where the floor rises ahead (m)
BAR_FLOOR_CELL = 0.03       -- the floor in front of the seat, measured on a grid this fine (m)
BAR_FLOOR_R = 0.07          -- a foot stands on the floor's middle height within this of its ball (a hump or a column doesn't lift it)
BAR_FLOOR_RISE = 0.04       -- going forward, still the same floor while it's no more than this higher ...
BAR_FLOOR_DROP = 0.10       -- ... or this much lower
BAR_FLOOR_UP = 0.7          -- a floor face is at least this level
BAR_FLOOR_BELOW_EYE = 0.45  -- only faces this far below his eyes count (not the dash, the bars, the roof)
BAR_FLOOR_FILE = SETTINGS_DIR .. 'floors.json'
BAR_FLOOR_VERSION = 1
BAR_MESH_SKIP = { 'seat', 'handlebar', 'steer', 'occupant', 'glass', 'window', 'wheel', 'tire', 'tyre', 'hub', 'rim',
  'brake', 'light', 'lamp', 'mirror', 'door', 'driver', 'pedal', 'display', 'gauge', 'shifter', 'throttle' }

local function un(v) local l = v:length(); return l > 1e-9 and v * (1 / l) or nil end

---------------------------------------------------------------- found (03_vehicle setupVehicle, once per car)
-- iRef, L0, B0, U0: the car's reference node and its left / back / up as built; iCam: the driver camera's node as built
function barDetect(veh, vdata, iRef, L0, B0, U0, iCam)
  state.barCand, state.barFloor, state.barXf = nil, nil, { o = iRef, L = L0, B = B0, U = U0 }
  state.barRange, state.barRangeSt = nil, nil
  local F = state.pedalCandidates or {}
  local t, b = F.throttle and F.throttle[1], F.brake and F.brake[1]
  if not (t and b and iCam) then return end
  local function loc(cid)
    if type(cid) ~= 'number' then return nil end
    local ok, p = pcall(function() return vec3(veh:getInitialNodePosition(cid)) end)
    if not ok or not p then return nil end
    local d = p - iRef
    return vec3(d:dot(L0), d:dot(B0), d:dot(U0))
  end
  local pts = {}
  for _, sp in ipairs({ t, b }) do
    for _, c in ipairs({ sp.ref, sp.nx, sp.ny }) do local p = loc(c); if p then pts[#pts + 1] = { c = c, p = p, sp = sp } end end
  end
  if #pts < 4 then return end
  local mx = 0
  for _, q in ipairs(pts) do mx = mx + q.p.x end
  mx = mx / #pts
  -- (each control's grip: of its nodes, the one furthest out to the side - the bar's end)
  local function endOf(sp)
    local best, bd
    for _, q in ipairs(pts) do
      if q.sp == sp then local d = abs(q.p.x - mx); if not bd or d > bd then best, bd = q, d end end
    end
    return best
  end
  local eT, eB = endOf(t), endOf(b)
  if not (eT and eB) or eT.c == eB.c then return end
  local dc = iCam - iRef
  local cam = vec3(dc:dot(L0), dc:dot(B0), dc:dot(U0))
  local pT, pB = eT.p, eB.p
  if abs(pT.x - pB.x) < BAR_SEP_MIN then return end
  if abs(pT.y - pB.y) > BAR_LEVEL_MAX or abs(pT.z - pB.z) > BAR_LEVEL_MAX then return end
  if pT.z < cam.z - BAR_DROP_MAX or pB.z < cam.z - BAR_DROP_MAX then return end
  local a = (pT.x > pB.x) and (pT - pB) or (pB - pT)                 -- (across the bar, to his left)
  state.barCand = { tNode = eT.c, bNode = eB.c, yaw0 = deg(atan2(a.y, a.x)) }
  -- (the car's own models, for the floor his feet go on: all but the seat, the bar, the glass, the wheels...)
  local ms, seen = {}, {}
  for _, fb in pairs(vdata.flexbodies or {}) do
    local m = type(fb) == 'table' and type(fb.mesh) == 'string' and fb.mesh or nil
    local ml = m and m:lower() or ''
    local skip = (m == nil) or seen[m]
    if not skip then for _, w in ipairs(BAR_MESH_SKIP) do if ml:find(w, 1, true) then skip = true; break end end end
    if not skip then seen[m] = true; ms[#ms + 1] = m end
  end
  table.sort(ms)
  state.barMeshes = ms
  pcall(barRangeFind, vdata)                                      -- (its range lever, if it has one)
end

-- on: a car found to have handlebars, and riding them not turned off in the app
function barOn()
  return state.barCand ~= nil and cfg.barRide ~= false
end

---------------------------------------------------------------- the bar, live (08_frame, every frame)
-- returns the two grips (car frame: his left / back / up from the reference node), across the bar to his left (a),
-- ahead along the bar (f), its turn from straight (yaw, deg, + = turned to his left), and which hand holds the
-- throttle / the brake (1 his left, 2 his right)
function barGrips(veh, vpos, ref, L, B, U)
  local C = state.barCand
  if not C then return nil end
  local function loc(cid) local d = vpos + vec3(veh:getNodePositionXYZ(cid)) - ref; return vec3(d:dot(L), d:dot(B), d:dot(U)) end
  local okG, pT, pB = pcall(function() return loc(C.tNode), loc(C.bNode) end)
  if not okG then return nil end
  local tLeft = pT.x > pB.x
  local gl, gr = tLeft and pT or pB, tLeft and pB or pT
  local a = un(gl - gr)
  if not a then return nil end
  local f = un(a:cross(vec3(0, 0, 1))) or vec3(0, -1, 0)             -- (left x up = ahead)
  local up = f:cross(a)
  local inn = BAR_GRIP_IN
  -- (each hand's own place on its grip, pose mode's: along the bar's left / ahead / up - turned with it)
  local function off(sd) return a * (tonumber(cfg['barHandSide' .. sd]) or 0) + f * (tonumber(cfg['barHandFwd' .. sd]) or 0) + up * (tonumber(cfg['barHandUp' .. sd]) or 0) end
  local yaw = deg(atan2(a.y, a.x)) - (C.yaw0 or 0)
  while yaw > 180 do yaw = yaw - 360 end
  while yaw < -180 do yaw = yaw + 360 end
  return { L = gl - a * inn + off('L'), R = gr + a * inn + off('R'), a = a, f = f, up = up, yaw = yaw,
           tHand = tLeft and 1 or 2, bHand = tLeft and 2 or 1 }
end

-- his shoulders turned with the bar (dynTorso.twist, deg - 08_frame adds it)
function barShoulderTurn(G)
  if not G then return 0 end
  return clampN(G.yaw * BAR_TWIST_K, -BAR_TWIST_MAX, BAR_TWIST_MAX)
end

---------------------------------------------------------------- his hands on the grips (08_frame, after the pose)
-- pose: buildPoseAC's (its arms' hand points replaced); reach: a hand away to a control / a gesture - that hand only
-- as far as it isn't
-- shiftOut / shiftW: the hand gone to the shift lever (as a car's) and how far it's there - off the grip that far
function barPose(pose, anim, G, reach, shiftOut, shiftW)
  if not (pose and pose.arms and G and anim and anim.shift and anim.armLength) then return end
  local gf = min(cfg.shiftGrabFrame or 45, #anim.shift - 1)
  local inp = (testPedals and testPedals()) or (state.pedalIn and state.pedalIn[state.vid]) or {}
  local thr, brk = clampN(inp.throttle or 0, 0, 1), clampN(inp.brake or 0, 0, 1)
  local rwOf = {}
  if reach then
    if reach.out then rwOf[reach.out] = reach.w or 0
    else for _, r in ipairs(reach) do if r.out then rwOf[r.out] = r.w or 0 end end end
  end
  for o = 1, 2 do
    local arm = pose.arms[o]
    local fr = anim.shift[gf + 1] and anim.shift[gf + 1][(o == 1) and 'L' or 'R']
    if arm and arm.hand and fr and fr.hand then
      -- the clip's fist (its hand on the shift knob): his left hand's for his left
      local hp = {}
      for j = 1, NJ do local i = (j - 1) * 3; hp[j] = vec3(fr.hand[i + 1], fr.hand[i + 2], fr.hand[i + 3]) end
      local gr = tonumber(cfg[(o == 1) and 'barGripL' or 'barGripR']) or 0
      if gr ~= 0 then curlHand(hp, gr) end
      local c0 = vec3(0, 0, 0)
      for _, j in ipairs(FIST) do c0 = c0 + hp[j] end
      c0 = c0 * (1 / #FIST)
      local ey = un(hp[6] - hp[18])
      local ex = ey and perpTo(hp[10] - hp[1], ey, vec3(0, 0, 1))
      if ey and ex then
        local ez = ex:cross(ey)
        -- on the grip: the bar through the fist, the index finger toward the middle of the bar, the knuckles ahead -
        -- along his arm, half way to level
        local side = (o == 1) and 1 or -1
        local grip = (o == 1) and G.L or G.R
        local Ey = G.a * (-side)
        local sh = arm.sh0 or arm.shoulder
        local toG = un(grip - sh) or G.f
        local Ex = perpTo(toG + G.f, Ey, G.f)
        -- (pose mode's turn of this hand round the bar - about the bar's own left, as its ring turns it)
        local wp = tonumber(cfg[(o == 1) and 'barWristL' or 'barWristR']) or 0
        if wp ~= 0 then Ex = rotAround(Ex, G.a, rad(wp)) end
        local Ez = Ex:cross(Ey)
        local pts = {}
        for j = 1, NJ do
          local d = hp[j] - c0
          pts[j] = grip + Ex * d:dot(ex) + Ey * d:dot(ey) + Ez * d:dot(ez)
        end
        -- (pose mode's in / out: the hand turned round the up through its grip - its ring about the bar's up)
        local wy = tonumber(cfg[(o == 1) and 'barWristYawL' or 'barWristYawR']) or 0
        if wy ~= 0 then
          local ay = rad(wy)
          for j = 1, NJ do pts[j] = grip + rotAround(pts[j] - grip, G.up, ay) end
          Ex, Ey, Ez = rotAround(Ex, G.up, ay), rotAround(Ey, G.up, ay), rotAround(Ez, G.up, ay)
        end
        -- the throttle hand: the whole hand rolled back round the grip with the throttle (the knuckles up, the wrist down)
        if o == G.tHand then
          local tw = rad(tonumber(cfg.barTwist) or 30) * thr
          if tw > 1e-4 then
            if rotAround(Ex, Ey, tw).z < Ex.z then tw = -tw end
            for j = 1, NJ do pts[j] = grip + rotAround(pts[j] - grip, Ey, tw) end
            Ex = rotAround(Ex, Ey, tw)
          end
        end
        -- the brake hand: index and middle fingers out of the fist onto the lever ahead of the grip, bent in toward the
        -- palm as the brake's pulled
        if o == G.bHand then
          local curl = perpTo(pts[17] - pts[14], Ey, Ez * -1)          -- (the way the fingers curl: to the palm)
          local k = un(Ex:cross(curl))
          if k then
            for _, j0 in ipairs({ 6, 10 }) do
              local segs = { (hp[j0 + 1] - hp[j0]):length(), (hp[j0 + 2] - hp[j0 + 1]):length(), (hp[j0 + 3] - hp[j0 + 2]):length() }
              local a, p = 0, pts[j0]
              for s = 1, 3 do
                a = a + rad(BAR_FINGERS.rest[s] + BAR_FINGERS.pull[s] * brk)
                p = p + rotAround(Ex, k, a) * segs[s]
                pts[j0 + s] = p
              end
            end
          end
        end
        -- (a hand away to a control / a gesture: off the grip that far)
        local away = rwOf[o] or 0
        if shiftOut == o then away = max(away, shiftW or 0) end
        local kw = 1 - clampN(away, 0, 1)
        if kw > 0 then
          local H = arm.hand
          for j = 1, NJ do H[j] = H[j] + (pts[j] - H[j]) * kw end
          arm.wrist = H[1]
          local want = vec3(side * BAR_ELBOW.side, BAR_ELBOW.back, -BAR_ELBOW.down)
          arm.pole = (arm.pole or want) * (1 - kw) + want * kw
          arm.exactW = (arm.exactW or 0) * (1 - kw)               -- (the exact steering's wheel clip: not here)
          arm.padH0, arm.padHk = nil, nil
          local lens = anim.armLength[arm.srcSide or ((o == 1) and 'L' or 'R')]
          if lens and arm.shoulder then
            local E = solveIK(arm.shoulder, arm.wrist, lens[1], lens[2], arm.pole, vec3(0, 0, -1))
            if E then arm.elbow = E end
          end
        end
      end
    end
  end
end

---------------------------------------------------------------- the floor in front of the seat (measured once a car)
local floorStore
local function floorLoad()
  if floorStore then return floorStore end
  local okR, d = pcall(jsonReadFile, BAR_FLOOR_FILE)
  floorStore = (okR and type(d) == 'table' and type(d.floors) == 'table') and d.floors or {}
  return floorStore
end
local function plainFind(s, needle, from) return s:find(needle, from or 1, true) end
-- this file's node of that name: its triangles (its own transform on them), as flat lists of points
local function trianglesIn(s, mesh)
  local i = plainFind(s, '<node id="' .. mesh .. '"') or plainFind(s, 'name="' .. mesh .. '"')
  if not i then return nil end
  local nodeStart = i
  if s:sub(i, i + 4) ~= '<node' then
    local j = i
    while j > 1 and s:sub(j, j + 4) ~= '<node' do j = j - 1; if i - j > 400 then return nil end end
    nodeStart = j
  end
  local gs = plainFind(s, '<instance_geometry', nodeStart)
  local nextNode = plainFind(s, '<node', nodeStart + 5)
  if not gs or (nextNode and nextNode < gs) then return nil end
  local url = s:match('url="#([^"]+)"', gs)
  if not url then return nil end
  local M = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0 }
  local mtx = s:sub(nodeStart, gs):match('<matrix[^>]*>([^<]+)</matrix>')
  if mtx then
    local m = {}
    for n in mtx:gmatch('%S+') do m[#m + 1] = tonumber(n) or 0 end
    if #m >= 12 then M = m end
  end
  local g0 = plainFind(s, '<geometry id="' .. url .. '"')
  if not g0 then return nil end
  local g1 = plainFind(s, '</geometry>', g0) or #s
  local geo = s:sub(g0, g1)
  local posSrc = geo:match('<input semantic="POSITION" source="#([^"]+)"')
  local sp = posSrc and plainFind(geo, '<source id="' .. posSrc .. '"')
  local arr = sp and geo:match('<float_array[^>]*>([^<]*)</float_array>', sp)
  if not arr then return nil end
  local P, k, x, y = {}, 0, 0, 0
  for n in arr:gmatch('%S+') do
    k = k + 1
    local v = tonumber(n) or 0
    local c = k % 3
    if c == 1 then x = v elseif c == 2 then y = v
    else P[#P + 1] = vec3(M[1] * x + M[2] * y + M[3] * v + M[4], M[5] * x + M[6] * y + M[7] * v + M[8], M[9] * x + M[10] * y + M[11] * v + M[12]) end
  end
  local T = {}
  local pos = 1
  while true do
    -- (the next block of faces: triangles, polylist or polygons)
    local a, tag
    for _, tg in ipairs({ 'triangles', 'polylist', 'polygons' }) do
      local q = plainFind(geo, '<' .. tg .. ' ', pos)
      if q and (not a or q < a) then a, tag = q, tg end
    end
    if not a then break end
    local close = plainFind(geo, '</' .. tag .. '>', a)
    if not close then break end
    do
      local blk = geo:sub(a, close)
      local stride, voff = 1, 0
      for inp in blk:gmatch('<input[^>]*>') do
        local o = tonumber(inp:match('offset="(%d+)"') or '0') or 0
        if o + 1 > stride then stride = o + 1 end
        if inp:find('semantic="VERTEX"', 1, true) then voff = o end
      end
      local function polys(pstr, counts)
        local idx, n = {}, 0
        for v in pstr:gmatch('%d+') do
          if n % stride == voff then idx[#idx + 1] = tonumber(v) + 1 end
          n = n + 1
        end
        local q = 1
        local function add(c)
          for e = 2, c - 1 do T[#T + 1] = { P[idx[q]], P[idx[q + e - 1]], P[idx[q + e]] } end
          q = q + c
        end
        if counts then for _, c in ipairs(counts) do add(c) end
        else while q + 2 <= #idx do add(3) end end
      end
      if tag == 'polylist' then
        local vc = blk:match('<vcount>([^<]*)</vcount>')
        local counts = {}
        if vc then for v in vc:gmatch('%d+') do counts[#counts + 1] = tonumber(v) end end
        local pstr = blk:match('<p>([^<]*)</p>')
        if pstr then polys(pstr, counts) end
      elseif tag == 'polygons' then
        for pstr in blk:gmatch('<p>([^<]*)</p>') do
          local n = 0
          for _ in pstr:gmatch('%d+') do n = n + 1 end
          polys(pstr, { math.floor(n / stride) })
        end
      else
        for pstr in blk:gmatch('<p>([^<]*)</p>') do polys(pstr) end
      end
    end
    pos = close + 1
  end
  return T
end
local function daeFiles(dir)
  local out, seen = {}, {}
  for _, pat in ipairs({ '*.dae', '*.DAE', '*.Dae' }) do
    local okF, list = pcall(function() return FS:findFiles(dir, pat, -1, true, false) end)
    if okF and type(list) == 'table' then
      for _, f in ipairs(list) do local k = tostring(f):lower(); if not seen[k] then seen[k] = true; out[#out + 1] = tostring(f) end end
    end
  end
  return out
end
-- the grid: around the driver camera, BAR_FLOOR_CELL across; each cell the highest level face over it that's at
-- least BAR_FLOOR_BELOW_EYE below his eyes (or none). Measured once, kept in settings/DARS/floors.json
local function floorBuild()
  local X, cam = state.barXf, state.camLocal
  if not (X and cam and state.barMeshes) then return nil end
  local key = tostring(state.model) .. '|' .. table.concat(state.barMeshes, ',')
  local G = { x0 = cam.x - 0.6, y0 = cam.y - 1.4, nx = 40, ny = 60, c = BAR_FLOOR_CELL, zMax = cam.z - BAR_FLOOR_BELOW_EYE }
  local st = floorLoad()
  local e = st[key]
  if e and e.v == BAR_FLOOR_VERSION and type(e.h) == 'table' and abs((e.x0 or 0) - G.x0) < 0.01 and abs((e.y0 or 0) - G.y0) < 0.01
     and abs((e.zMax or 0) - G.zMax) < 0.01 then
    G.h = {}
    for i, v in ipairs(e.h) do if v > -90 then G.h[i] = v end end
    return G
  end
  G.h = {}
  local left = {}
  for _, m in ipairs(state.barMeshes) do left[m] = true end
  local function toLoc(p) local d = p - X.o; return vec3(d:dot(X.L), d:dot(X.B), d:dot(X.U)) end
  local x1, y1 = G.x0 + G.nx * G.c, G.y0 + G.ny * G.c
  local function raster(a, b, c)
    a, b, c = toLoc(a), toLoc(b), toLoc(c)
    if max(a.x, b.x, c.x) < G.x0 or min(a.x, b.x, c.x) > x1 or max(a.y, b.y, c.y) < G.y0 or min(a.y, b.y, c.y) > y1 then return end
    if min(a.z, b.z, c.z) > G.zMax then return end
    local n = (b - a):cross(c - a)
    local nl = n:length()
    if nl < 1e-9 or abs(n.z) / nl < BAR_FLOOR_UP then return end
    local den = (b.y - c.y) * (a.x - c.x) + (c.x - b.x) * (a.y - c.y)
    if abs(den) < 1e-12 then return end
    local i0 = max(0, floor((min(a.x, b.x, c.x) - G.x0) / G.c)); local i1 = min(G.nx - 1, floor((max(a.x, b.x, c.x) - G.x0) / G.c))
    local j0 = max(0, floor((min(a.y, b.y, c.y) - G.y0) / G.c)); local j1 = min(G.ny - 1, floor((max(a.y, b.y, c.y) - G.y0) / G.c))
    for ix = i0, i1 do
      local px = G.x0 + (ix + 0.5) * G.c
      for iy = j0, j1 do
        local py = G.y0 + (iy + 0.5) * G.c
        local w1 = ((b.y - c.y) * (px - c.x) + (c.x - b.x) * (py - c.y)) / den
        local w2 = ((c.y - a.y) * (px - c.x) + (a.x - c.x) * (py - c.y)) / den
        local w3 = 1 - w1 - w2
        if w1 >= -1e-6 and w2 >= -1e-6 and w3 >= -1e-6 then
          local z = a.z * w1 + b.z * w2 + c.z * w3
          local id = ix + iy * G.nx + 1
          if z <= G.zMax and (not G.h[id] or z > G.h[id]) then G.h[id] = z end
        end
      end
    end
  end
  local found = 0
  for _, f in ipairs(daeFiles(state.vehDir or '')) do
    if not next(left) then break end
    local okR, s = pcall(readFile, f)
    if okR and type(s) == 'string' then
      for m in pairs(left) do
        if plainFind(s, m) then
          local okT, T = pcall(trianglesIn, s, m)
          if okT and T then
            left[m] = nil
            found = found + 1
            for _, t in ipairs(T) do if t[1] and t[2] and t[3] then raster(t[1], t[2], t[3]) end end
          end
        end
      end
    end
  end
  if found == 0 then
    log('W', logTag, 'Handlebars: the floor in front of the seat not found in ' .. tostring(state.model) .. "'s models - his feet where they'd rest in a car")
  end
  local flat = {}
  for i = 1, G.nx * G.ny do flat[i] = G.h[i] and math.floor(G.h[i] * 10000 + 0.5) / 10000 or -99 end
  st[key] = { v = BAR_FLOOR_VERSION, x0 = G.x0, y0 = G.y0, zMax = G.zMax, h = flat }
  pcall(jsonWriteFile, BAR_FLOOR_FILE, { format = 1, floors = st }, true)
  return G
end
-- the floor's height at (x, y): the middle of the heights round it (nil: no floor there)
local function floorAt(G, x, y)
  local r = math.ceil(BAR_FLOOR_R / G.c)
  local cx, cy = floor((x - G.x0) / G.c), floor((y - G.y0) / G.c)
  local hs = {}
  for ix = cx - r, cx + r do
    for iy = cy - r, cy + r do
      if ix >= 0 and ix < G.nx and iy >= 0 and iy < G.ny then
        local px, py = G.x0 + (ix + 0.5) * G.c - x, G.y0 + (iy + 0.5) * G.c - y
        local v = (px * px + py * py <= BAR_FLOOR_R * BAR_FLOOR_R) and G.h[ix + iy * G.nx + 1]
        if v then hs[#hs + 1] = v end
      end
    end
  end
  if #hs < 3 then return nil end
  table.sort(hs)
  return hs[floor(#hs / 2) + 1]
end

---------------------------------------------------------------- his feet on it (05_body buildLegs)
-- returns { left foot, right foot, why } as footOnSurface makes them, or nil (then the feet as ever)
function barFeet(anim, wc, bodyOff, hipOff)
  if not (anim and anim.legs and anim.legs.L and anim.legs.R) then return nil end
  if state.barFloor == nil then
    local okB, G = pcall(floorBuild)
    if not okB then log('W', logTag, 'Handlebars: measuring the floor failed: ' .. tostring(G)) end
    state.barFloor = (okB and G) or false
  end
  local G = state.barFloor or nil
  local out, how = {}, 'on the floor'
  for si, sd in ipairs({ 'L', 'R' }) do
    local Ld = anim.legs[sd]
    local side = (si == 1) and 1 or -1
    -- (pose mode's foot joint: its own keys - forward, to the left, up; its toes up / in / roll)
    -- (where the floor takes his foot by itself - BAR_FOOT_FWD ahead, or short of where it rises - and then pose
    -- mode's forward / back on from there, wherever that is: over a rise too, stood on whatever's there)
    local fwd = BAR_FOOT_FWD
    local move = tonumber(cfg['footFwd' .. sd]) or 0
    local upAdj = tonumber(cfg['footSlideUp' .. sd]) or 0
    local hip = wc + v3(Ld.hip) + bodyOff + hipOff
    local x = hip.x + side * BAR_FOOT_SIDE + (tonumber(cfg['footSlideSide' .. sd]) or 0)
    local yWant = hip.y - fwd
    local pad
    if G then
      local yS = hip.y - 0.35                                     -- (clear of the seat's front)
      local z0 = floorAt(G, x, yS)
      if z0 then
        local yy, last = yS, yS
        while yy > yWant do
          yy = yy - 0.02
          local h = floorAt(G, x, yy)
          if not h or h - z0 > BAR_FLOOR_RISE or z0 - h > BAR_FLOOR_DROP then break end
          last = yy
        end
        local y = max((last <= yWant + 1e-3) and yWant or (last + BAR_TOE), yWant) - move
        local z = floorAt(G, x, y) or z0
        pad = vec3(x, y, z + upAdj)
      end
    end
    if not pad then
      -- (no floor found: where the feet rest in a car)
      local ac = wc + v3(Ld.ball)
      pad = vec3(x, ac.y - (tonumber(cfg['footFwd' .. sd]) or 0), ac.z + upAdj)
      how = 'resting (no floor found)'
    end
    local adj = { pitch = tonumber(cfg['footPitch' .. sd]) or 0, yaw = tonumber(cfg['footYaw' .. sd]) or 0, roll = tonumber(cfg['footRoll' .. sd]) or 0, slideUp = 0, slideSide = 0 }
    out[si] = footOnSurface(vec3, Ld, pad, vec3(0, 0, 1), cfg.soleGap or 0, 0, 1, adj)
  end
  out.why = 'handlebars: feet ' .. how
  return out
end

---------------------------------------------------------------- the range lever (hi / lo): the right hand works it
-- The ATV's range box lever (its prop: func 'rangebox_lever', or a mesh named for a range selector). When the range
-- changes, the lever is held where it was (the car side - driverArmsSender propWatch) while his right hand leaves
-- its grip for its knob; once it's there the lever's let go and moved over at its own pace, the hand riding its
-- knob as it goes - as the handbrake lever is - a moment more, then back to the grip. Posed at each end in pose mode
-- ("Range lever": High / Low - rangeFwd / Side / Up and rangeLoFwd / Side / Up)
BAR_RANGE_HAND = 2                       -- (his right hand)
BAR_RANGE_IN = 0.22                      -- the hand there in this long (s) ...
BAR_RANGE_HOLD = 0.3                     -- ... kept on it this long after the lever's over (s)
BAR_RANGE_RATE = 3.0                     -- the lever moved over at this much of its swing a second, the hand on it
BAR_RANGE_MOVE_DEG = 1.5                 -- (no word from the car side: the lever turning more than this in a frame - moving)

function barRangeFind(vdata)
  state.barRange, state.barRangeSt = nil, nil
  for _, prop in pairs(vdata.props or {}) do
    if type(prop) == 'table' and prop.pid and not prop.disabled and type(prop.mesh) == 'string' then
      local f, m = tostring(prop.func or ''):lower(), prop.mesh:lower()
      if f:find('rangebox', 1, true) or m:find('range_selector', 1, true) or m:find('rangebox', 1, true) then
        if not m:find('base', 1, true) and not m:find('blank', 1, true) then
          state.barRange = { pid = prop.pid, mesh = prop.mesh, func = tostring(prop.func or '') }
          break
        end
      end
    end
  end
  local R = state.barRange
  if R and shifterKnobs then
    local okK, K = pcall(shifterKnobs, { R.mesh }, state.vehDir)
    if okK and K and K[R.mesh] then R.top = K[R.mesh] end
  end
end

-- the car side: the lever's value changed (from -> to) - held there till his hand's on it
-- (called from 38_controls' M.onPropState - the one the car side calls, for every moving control)
-- phase: 'start' (held where it was - a from, b to), 'move' (let go: a where it's shown now), 'done' (a where it is)
function barRangeOnState(vid, name, phase, a, b)
  local R = state.barRange
  if not (R and vid == state.vid and name == R.func) then return end
  local S = state.barRangeSt
  if not S then S = { w = 0, untilT = -9, val = tonumber(a) or 0 }; state.barRangeSt = S end
  S.sideOk, S.msgT = true, state.time or 0
  a = tonumber(a) or S.val
  if phase == 'start' then S.phase, S.val = 'reach', a
  elseif phase == 'move' then S.val = a; if S.phase ~= 'reach' then S.phase = 'follow' end
  elseif phase == 'done' then S.val, S.phase, S.untilT = a, nil, (state.time or 0) + BAR_RANGE_HOLD end
end

-- pose mode's end being posed: 'hi' (its value 0) / 'lo' (1)
function barRangeEnd() return (poseEdit and poseEdit.rangeEnd) or 'hi' end

-- this frame's reach for it (08_frame: as a reach for a control - the hand off its grip as far as it's there), or nil
function barRangeReach(veh, vpos, ref, L, B, U, dt, posing)
  local R = state.barRange
  if not R then return nil end
  local okM, M_ = pcall(function() return veh:getProp(R.pid):getLiveTransformWorld() end)
  if not (okM and M_) then
    if not R.warned then R.warned = true; log('W', logTag, 'Handlebars: the range lever ' .. tostring(R.mesh) .. ' could not be read: ' .. tostring(M_)) end
    return nil
  end
  local now = state.time or 0
  local S = state.barRangeSt
  if not S then S = { w = 0, untilT = -9, val = 0 }; state.barRangeSt = S end
  -- (the car side told which value moves it - again now and then: its Lua can be reloaded)
  if ctlWatch then pcall(ctlWatch, veh) end                         -- (with the car's other moving controls - 38_controls)
  local c0, c1, c2, c3 = M_:getColumn(0), M_:getColumn(1), M_:getColumn(2), M_:getColumn(3)
  local x, y, z = vec3(c0.x, c0.y, c0.z), vec3(c1.x, c1.y, c1.z), vec3(c2.x, c2.y, c2.z)
  local p = vec3(c3.x, c3.y, c3.z) + vpos
  local t = R.top
  if t then p = p + x * t.x + y * t.y + z * t.z end
  local d = p - ref
  local loc = vec3(d:dot(L), d:dot(B), d:dot(U))
  S.loc = loc                                                       -- (where its knob is: pose mode's ball on it)
  -- (no word from the car side - an old one: moving seen from its own axes turning)
  local yl = vec3(y:dot(L), y:dot(B), y:dot(U))
  if not S.sideOk and S.prevY then
    local c = clampN(yl:dot(S.prevY) / max(yl:length() * S.prevY:length(), 1e-9), -1, 1)
    if deg(math.acos(c)) > BAR_RANGE_MOVE_DEG then S.untilT = now + BAR_RANGE_HOLD end
  end
  S.prevY = yl
  -- the lever's own move: held (reach) -> let go as the hand's there (follow) -> over (a moment more on it)
  if S.phase == 'reach' and S.w >= 0.97 then
    S.phase = 'follow'
    pcall(function() veh:queueLuaCommand(senderCmd(string.format('if s.propGo then s.propGo(%q, %.2f) end', R.func, BAR_RANGE_RATE))) end)
  end
  -- (the car side says how it goes, and when it's over - no word for a while: over)
  if S.phase == 'follow' and now - (S.msgT or now) > 2 then S.phase = nil; S.untilT = now + BAR_RANGE_HOLD end
  -- pose mode, this lever: shown at the end being posed
  local pEnd = posing and barRangeEnd() or nil
  if pEnd ~= S.poseEnd then
    S.poseEnd = pEnd
    local v = pEnd and ((pEnd == 'lo') and 1 or 0) or nil
    pcall(function() veh:queueLuaCommand(senderCmd(string.format('if s.propPose then s.propPose(%q, %s) end', R.func, v and tostring(v) or 'nil'))) end)
  end
  -- (its control hovered / clicked in the cab - 06_reach: the hand on it as posed)
  local hovered = state.barRangeHoverT and now - state.barRangeHoverT < 0.25
  local want = posing or hovered or S.phase ~= nil or now < S.untilT
  S.w = clampN(S.w + (want and 1 or -1) * dt / BAR_RANGE_IN, 0, 1)
  if S.w <= 0 then return nil end
  -- the hand's place on it: posed at each end, between them as the lever is
  local k = pEnd and ((pEnd == 'lo') and 1 or 0) or clampN(S.val or 0, 0, 1)
  local function g(a) return tonumber(cfg[a]) or 0 end
  local hi = vec3(g('rangeSide'), -g('rangeFwd'), g('rangeUp'))
  local lo = vec3(g('rangeLoSide'), -g('rangeLoFwd'), g('rangeLoUp'))
  return { out = BAR_RANGE_HAND, w = smooth(S.w), target = loc + hi + (lo - hi) * k, press = 0, gesture = 'grab', close = 0, ctx = 'range' }
end
