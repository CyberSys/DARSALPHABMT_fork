-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 32: EVERY STEERING WHEEL MEASURED - the hands fitted to this car's own wheel by themselves.
--
-- The first time a steering wheel is met, its own model is read (the game's own readFile / FS - nothing on disk
-- changed) and its rim measured round the wheel's spin axis (the prop's own "rotation"), in the wheel's own frame:
--   R      the circle through the middle of the rim's tube - where the hands close round it
--   depth  how far along the spin axis the rim sits from the wheel's pivot (what "closer / further" guessed at)
--   tube   the rim's thickness (a fat rim: the fingers wrapped less far round)
--   rows   the grip radius all the way round (WM_BINS of them) - a flat-bottomed or oval wheel held where it is
-- Kept in settings/DARS/wheels.json under the wheel model's own name (yours, not the mod's), with the fine fit
-- you give a wheel in the app (fit = { r = radius +, d = closer +, both m }), for every car that uses that wheel.
-- A wheel whose model can't be read (only compiled, or not found): WM_FALLBACK_R, said in the log once.

WM_FILE = SETTINGS_DIR .. 'wheels.json'
WM_VERSION = 1                           -- (measured with an older rule: measured again)
WM_BINS = 36
WM_BAND = 0.045                          -- the rim's tube: the points this far in from its outer edge (m)
WM_FALLBACK_R = 0.185
WM_LOG = false

local wmStore                            -- mesh -> { v, R, Ro, Ri, tube, depth, rows, e1, src, fit }
local wmFailed = {}                      -- mesh -> true (not found / unreadable: tried once a session)

local function wmLoad()
  if wmStore then return wmStore end
  local okR, d = pcall(jsonReadFile, WM_FILE)
  wmStore = (okR and type(d) == 'table' and type(d.wheels) == 'table') and d.wheels or {}
  return wmStore
end
local function wmSave()
  if not wmStore then return end
  pcall(jsonWriteFile, WM_FILE, { format = 1, wheels = wmStore }, true)
end

---------------------------------------------------------------- which of the steering props is the wheel
-- (the steering also turns columns, shafts, paddles, horn buttons, badges: never those; a name saying wheel /
-- steer first; a rim of its own (split wheels) before the rest of it)
WHEEL_AUX_WORDS = { 'paddle', 'shaft', 'column', 'steerwheel_hub', 'steeringrod', 'steering_rod', 'steering_joint', '_logo', '_badge', '_buttons', '_trim', 'emblem' }
function wheelPropScore(mesh)
  local m = tostring(mesh or ''):lower()
  if m == '' then return nil end
  for _, w in ipairs(WHEEL_AUX_WORDS) do if m:find(w, 1, true) and not m:find('steer_paddles', 1, true) then return nil end end
  if m:match('_base$') then return nil end
  local sc = 1
  if m:find('steer', 1, true) or m:find('wheel', 1, true) then sc = 50 end
  if m:find('rim', 1, true) then sc = sc + 1 end
  return sc
end

---------------------------------------------------------------- finding the wheel's model
local function filesIn(dir)
  local out, seen = {}, {}
  for _, pat in ipairs({ '*.dae', '*.DAE', '*.Dae' }) do
    local okF, list = pcall(function() return FS:findFiles(dir, pat, -1, true, false) end)
    if okF and type(list) == 'table' then
      for _, f in ipairs(list) do local k = tostring(f):lower(); if not seen[k] then seen[k] = true; out[#out + 1] = tostring(f) end end
    end
  end
  return out
end
local function plainFind(s, needle, from) return s:find(needle, from or 1, true) end
-- this file's node of that name: its scale (the node's own - a prop keeps it) and its geometry's points
local function geometryIn(s, mesh)
  local i = plainFind(s, '<node id="' .. mesh .. '"') or plainFind(s, 'name="' .. mesh .. '"')
  if not i then return nil end
  local nodeStart = i
  if s:sub(i, i + 4) ~= '<node' then
    -- (found by name: back to its node's start)
    local j = i
    while j > 1 and s:sub(j, j + 4) ~= '<node' do j = j - 1; if i - j > 400 then return nil end end
    nodeStart = j
  end
  local gs = plainFind(s, '<instance_geometry', nodeStart)
  local nextNode = plainFind(s, '<node', nodeStart + 5)
  if not gs or (nextNode and nextNode < gs) then return nil end
  local url = s:match('url="#([^"]+)"', gs)
  if not url then return nil end
  local scale = 1
  local mtx = s:sub(nodeStart, gs):match('<matrix[^>]*>([^<]+)</matrix>')
  if mtx then
    local m = {}
    for n in mtx:gmatch('%S+') do m[#m + 1] = tonumber(n) or 0 end
    if #m >= 11 then scale = math.sqrt(m[1] * m[1] + m[5] * m[5] + m[9] * m[9]) end
    if scale < 1e-6 then scale = 1 end
  end
  local g0 = plainFind(s, '<geometry id="' .. url .. '"')
  if not g0 then return nil end
  local g1 = plainFind(s, '</geometry>', g0) or #s
  local geo = s:sub(g0, g1)
  local posSrc = geo:match('<input semantic="POSITION" source="#([^"]+)"')
  if not posSrc then return nil end
  local sp = plainFind(geo, '<source id="' .. posSrc .. '"')
  if not sp then return nil end
  local arr = geo:match('<float_array[^>]*>([^<]*)</float_array>', sp)
  if not arr then return nil end
  local P, k, x, y = {}, 0, 0, 0
  for n in arr:gmatch('%S+') do
    k = k + 1
    local v = (tonumber(n) or 0) * scale
    local c = k % 3
    if c == 1 then x = v elseif c == 2 then y = v else P[#P + 1] = vec3(x, y, v) end
  end
  return P
end
local function findWheelModel(mesh, vehDir)
  local tried = 0
  local function search(files, filter)
    for _, f in ipairs(files) do
      if not filter or filter(f) then
        local okR, s = pcall(readFile, f)
        tried = tried + 1
        if okR and type(s) == 'string' and plainFind(s, mesh) then
          local P = geometryIn(s, mesh)
          if P and #P >= 12 then return P, f end
        end
      end
    end
  end
  local own = (vehDir and vehDir ~= '') and filesIn(vehDir) or {}
  local common = filesIn('/vehicles/common/')
  local function steerName(f) return f:lower():find('steer', 1, true) ~= nil end
  local P, f = search(own, steerName)
  if not P then P, f = search(common, steerName) end
  if not P then P, f = search(own) end
  return P, f, tried
end

---------------------------------------------------------------- measuring the rim
local function wmMeasure(P, axis)
  local a = axis:normalized()
  local e1 = a:cross((math.abs(a.z) < 0.9) and vec3(0, 0, 1) or vec3(1, 0, 0)):normalized()
  local e2 = a:cross(e1)
  local n = #P
  local hs, rs, as = {}, {}, {}
  local rmax = 0
  for i = 1, n do
    local p = P[i]
    local h = p:dot(a)
    local lx, ly = p:dot(e1), p:dot(e2)
    local r = math.sqrt(lx * lx + ly * ly)
    hs[i], rs[i], as[i] = h, r, math.atan2 and math.atan2(ly, lx) or math.atan(ly, lx)
    if r > rmax then rmax = r end
  end
  if rmax < 0.05 then return nil, 'too small (' .. string.format('%.3f', rmax) .. ' m)' end
  -- per angle: the outer edge, the tube within WM_BAND of it, its middle (radius) and its span along the axis
  local bins = {}
  for b = 1, WM_BINS do bins[b] = { ro = 0 } end
  local w = 2 * math.pi / WM_BINS
  local function binOf(ang) return math.floor(((ang + math.pi) / w) % WM_BINS) + 1 end
  for i = 1, n do local B = bins[binOf(as[i])]; if rs[i] > B.ro then B.ro = rs[i] end end
  for i = 1, n do
    local B = bins[binOf(as[i])]
    if rs[i] > B.ro - WM_BAND then
      B.ri = B.ri and math.min(B.ri, rs[i]) or rs[i]
      B.hmin = B.hmin and math.min(B.hmin, hs[i]) or hs[i]
      B.hmax = B.hmax and math.max(B.hmax, hs[i]) or hs[i]
    end
  end
  local list = function(f) local t = {}; for _, B in ipairs(bins) do if B.ri then t[#t + 1] = f(B) end end; table.sort(t); return t end
  local function median(t) return (#t > 0) and t[math.floor(#t / 2) + 1] or nil end
  local Ro = median(list(function(B) return B.ro end))
  local Ri = median(list(function(B) return B.ri end))
  local depth = median(list(function(B) return (B.hmin + B.hmax) * 0.5 end))
  if not (Ro and Ri and depth) then return nil, 'no rim found' end
  local R = (Ro + Ri) * 0.5
  local rows = {}
  for b, B in ipairs(bins) do
    -- (a bin at a spoke: its inside runs down the spoke - the outer edge less the usual tube instead)
    local rc = B.ri and (B.ro + math.max(B.ri, B.ro - (Ro - Ri) * 1.4)) * 0.5 or R
    rows[b] = math.floor(rc * 10000 + 0.5) / 10000
  end
  local function r4(v) return math.floor(v * 10000 + 0.5) / 10000 end
  return { v = WM_VERSION, R = r4(R), Ro = r4(Ro), Ri = r4(Ri), tube = r4(Ro - Ri), depth = r4(depth), rows = rows,
           e1 = { r4(e1.x), r4(e1.y), r4(e1.z) }, axis = { r4(a.x), r4(a.y), r4(a.z) } }
end

---------------------------------------------------------------- the wheel's measurement (measured once, kept)
-- sp: a steering prop (03_vehicle: { mesh, axis (its own spin axis) }); vehDir: the vehicle's folder
function wheelMeasureOf(sp, vehDir)
  if not (sp and sp.mesh) then return nil end
  local st = wmLoad()
  local e = st[sp.mesh]
  if e and e.v == WM_VERSION and e.R then return e end
  if wmFailed[sp.mesh] then return nil end
  local t0 = os.clock()
  local okF, P, src, tried = pcall(findWheelModel, sp.mesh, vehDir)
  if not okF or not P then
    wmFailed[sp.mesh] = true
    if WM_LOG then log('W', logTag, string.format('Steering wheel %s: its model not found or not readable (%s files looked in%s) - the rim taken as %.0f cm',
      sp.mesh, tostring(tried or '?'), okF and '' or (', ' .. tostring(P)), WM_FALLBACK_R * 100)) end
    return nil
  end
  local m, why = wmMeasure(P, sp.axis)
  if not m then
    wmFailed[sp.mesh] = true
    if WM_LOG then log('W', logTag, 'Steering wheel ' .. sp.mesh .. ': ' .. tostring(why)) end
    return nil
  end
  m.src = src
  m.fit = (e and e.fit) or nil                                      -- (your fine fit kept over a new measure)
  st[sp.mesh] = m
  wmSave()
  if WM_LOG then log('I', logTag, string.format('Steering wheel %s measured: grip radius %.1f cm (rim %.1f - %.1f), tube %.1f cm, rim %.1f cm along the column, %d points (%s, %.0f ms)',
    sp.mesh, m.R * 100, m.Ri * 100, m.Ro * 100, m.tube * 100, m.depth * 100, #P, tostring(src), (os.clock() - t0) * 1000)) end
  return m
end

-- the fine fit for this wheel (the app): { r, d } m, kept with its measurement
function wheelFitOf(mesh)
  local e = mesh and wmLoad()[mesh]
  local f = e and e.fit
  return { r = (f and tonumber(f.r)) or 0, d = (f and tonumber(f.d)) or 0 }
end
function wheelFitSet(mesh, key, v)
  if not mesh or mesh == '' then return end
  local st = wmLoad()
  local e = st[mesh]
  if not e then e = {}; st[mesh] = e end
  e.fit = e.fit or { r = 0, d = 0 }
  e.fit[key] = math.max(-0.08, math.min(0.08, tonumber(v) or 0))
  wmSave()
end
-- the grip radius where a hand is, round the rim (rows: the wheel's own, turning with it): wf.e1 / e2 the
-- wheel's own directions as it is now
function wheelRadiusAt(wf, dir)
  local rows = wf and wf.rows
  if not (rows and wf.e1 and wf.e2 and dir) then return wf and wf.R end
  local ang = (math.atan2 or math.atan)(dir:dot(wf.e2), dir:dot(wf.e1))
  local x = (ang + math.pi) / (2 * math.pi) * #rows + 0.5
  local i0 = math.floor(x)
  local t = x - i0
  local a = rows[((i0 - 1) % #rows) + 1]
  local b = rows[(i0 % #rows) + 1]
  return (a + (b - a) * t) + (wf.Rfit or 0)
end
-- (console: forget a wheel's measurement - measured again next time it's met)
function M.wheelRemeasure(mesh)
  local st = wmLoad()
  if mesh then st[mesh] = st[mesh] and { fit = st[mesh].fit } or nil else for k, e in pairs(st) do st[k] = { fit = e.fit } end end
  wmFailed = {}
  wmSave()
end

---------------------------------------------------------------- the pedals measured too
-- A pedal turns round its hinge, so where its pivot sits along the hinge doesn't matter to the game - and some
-- cars put every pedal's pivot on the car's middle line, the pedals themselves well off to the side (the Miramar:
-- all three pivots at x = 0, the pedals 27 - 54 cm across). His feet went to the pivots: into the middle of the car.
-- Each pedal's model read once (like the wheel's): its middle, in its own frame - the pad then put that far along
-- the hinge from the pivot (05_body samplePedals). Kept in settings/DARS/pedals.json.
PM_FILE = SETTINGS_DIR .. 'pedals.json'
PM_VERSION = 2                           -- (2: models not found before looked for again - the shared race shifter's)
local pmStore
local function pmLoad()
  if pmStore then return pmStore end
  local okR, d = pcall(jsonReadFile, PM_FILE)
  pmStore = (okR and type(d) == 'table' and type(d.pedals) == 'table') and d.pedals or {}
  return pmStore
end
-- meshes: the models' mesh names; kind 'centre' (a pedal: the middle of it) or 'top' (a shift lever: the middle of
-- its top KNOB_BAND - the knob); returns mesh -> vec3 (its own frame) for those found
KNOB_BAND = 0.05
LEVER_BAND = 0.07                        -- (a handbrake lever's handle: its last this-many m from the far end)
local function measureMeshes(meshes, vehDir, kind, commonWord)
  local st = pmLoad()
  local function key(m) return (kind == 'top') and ('knob:' .. m) or ((kind == 'far') and ('grip:' .. m) or m) end
  local out, left = {}, {}
  for _, m in ipairs(meshes) do
    local e = st[key(m)]
    if e and (e.c or e.v == PM_VERSION) then
      if e.c then out[m] = vec3(e.c[1], e.c[2], e.c[3]) end
    else left[m] = true end
  end
  if not next(left) then return out end
  local t0 = os.clock()
  local function r4(v) return math.floor(v * 10000 + 0.5) / 10000 end
  local function measure(P)
    local c, n = vec3(0, 0, 0), 0
    if kind == 'far' then                                          -- (a lever's handle: the end of it farthest from its pivot)
      local dm = 0
      for i = 1, #P do local d = P[i]:length(); if d > dm then dm = d end end
      for i = 1, #P do if P[i]:length() > dm - LEVER_BAND then c = c + P[i]; n = n + 1 end end
    elseif kind == 'top' then
      local zt = -math.huge
      for i = 1, #P do if P[i].z > zt then zt = P[i].z end end
      for i = 1, #P do if P[i].z > zt - KNOB_BAND then c = c + P[i]; n = n + 1 end end
    else
      for i = 1, #P do c = c + P[i] end
      n = #P
    end
    return (n > 0) and (c * (1 / n)) or nil
  end
  local function search(files, filter)
    for _, f in ipairs(files) do
      if not next(left) then return end
      if not filter or filter(f) then
        local okR, s = pcall(readFile, f)
        if okR and type(s) == 'string' then
          for m in pairs(left) do
            if plainFind(s, m) then
              local P = geometryIn(s, m)
              local c = P and #P >= 4 and measure(P)
              if c then
                st[key(m)] = { v = PM_VERSION, c = { r4(c.x), r4(c.y), r4(c.z) } }
                out[m] = c
                left[m] = nil
              end
            end
          end
        end
      end
    end
  end
  search((vehDir and vehDir ~= '') and filesIn(vehDir) or {})
  local common
  if next(left) then
    common = filesIn('/vehicles/common/')
    search(common, function(f) return f:lower():find(commonWord, 1, true) ~= nil end)
  end
  -- (the shared parts' models in files named otherwise - the race shifter's in racinginterior/generic_racing_interior)
  if next(left) and common then
    search(common, function(f)
      local l = f:lower()
      return not l:find(commonWord, 1, true) and (l:find('interior', 1, true) or l:find('generic', 1, true) or l:find('racing', 1, true)) ~= nil
    end)
  end
  for m in pairs(left) do st[key(m)] = { v = PM_VERSION } end         -- (not found: not looked for again)
  pcall(jsonWriteFile, PM_FILE, { format = 1, pedals = st }, true)
  if WM_LOG then log('I', logTag, string.format('Models measured (%s) in %.0f ms', kind, (os.clock() - t0) * 1000)) end
  return out
end
function pedalCentres(meshes, vehDir) return measureMeshes(meshes, vehDir, 'centre', 'pedal') end
-- a pedal's far end from its hinge (its pad's end) - 03_vehicle
function pedalEnds(meshes, vehDir) return measureMeshes(meshes, vehDir, 'far', 'pedal') end
-- a model's own points (its own frame): this car's models first, then the shared ones in files named with one of
-- words (42_seatfit - the driver's seat). Not kept: the caller keeps what it works out from them
function meshPointsOf(mesh, vehDir, words)
  local function search(files, filter)
    for _, f in ipairs(files) do
      if not filter or filter(f) then
        local okR, s = pcall(readFile, f)
        if okR and type(s) == 'string' and plainFind(s, mesh) then
          local P = geometryIn(s, mesh)
          if P and #P >= 12 then return P, f end
        end
      end
    end
  end
  local P, f = search((vehDir and vehDir ~= '') and filesIn(vehDir) or {})
  if P then return P, f end
  local common = filesIn('/vehicles/common/')
  P, f = search(common, function(fl)
    local l = fl:lower()
    for _, w in ipairs(words or {}) do if l:find(w, 1, true) then return true end end
    return false
  end)
  return P, f
end
-- the shift lever's knob: the middle of the top of its model (03_vehicle - the hand put there, not on a node part
-- way down the lever: the Miramar's knob is its sh_l4, the hand went to sh_l3 8 cm below)
function shifterKnobs(meshes, vehDir) return measureMeshes(meshes, vehDir, 'top', 'shift') end
-- a column shifter's stalk: its end - the farthest of its model from its pivot (03_vehicle - the hand there, not on
-- the top of the column)
function shifterStalkEnds(meshes, vehDir) return measureMeshes(meshes, vehDir, 'far', 'shift') end
-- the handbrake lever's handle: the middle of the far end of its model from its pivot (05_body - the hand put there,
-- not at a guessed 18 cm up the lever)
function leverGrips(meshes, vehDir) return measureMeshes(meshes, vehDir, 'far', 'brake') end
