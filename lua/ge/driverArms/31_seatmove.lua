-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- The car's own driver seat, slid forward / back (the app's Seat panel: "Car seat forward / back").
--
-- How: as a car is built (the game's onJbeamLoadingPhase2 hook - nothing on disk touched), its driver seat's
-- meshes are given a nodeMove (the jbeam's own way of shifting a flexbody - the game's meshes code applies it
-- as it places the mesh) and the seat part's own nodes are moved by the same. The game only places meshes as
-- the car is built, so a new setting takes a reload of the car (Apply: the game's built-car cache cleared, the
-- car reloaded). The driver follows the seat it was built with (08_frame: state.seat).
-- Per car model, kept in settings/DARS/seatMove.json ({ model = metres forward, + forward }).

SEATMOVE_FILE = SETTINGS_DIR .. 'seatMove.json'
SEATMOVE_RANGE = { -0.25, 0.25 }
SEATMOVE_LOG = false
seatMoveBuilt = seatMoveBuilt or {}       -- vid -> { model, move, part } : what each car was built with
seatMovePending = nil                     -- the slider's value not applied yet (this model)

local seatMoves
function seatMoveLoad()
  if seatMoves then return seatMoves end
  local okR, d = pcall(jsonReadFile, SEATMOVE_FILE)
  seatMoves = (okR and type(d) == 'table') and d or {}
  return seatMoves
end
function seatMoveFor(model) return tonumber(seatMoveLoad()[tostring(model or '')]) or 0 end
local function seatMoveSave(model, v)
  local t = seatMoveLoad()
  t[tostring(model)] = (math.abs(v) > 1e-4) and v or nil
  pcall(jsonWriteFile, SEATMOVE_FILE, t, true)
end

-- the driver's seat part: the 'seat' meshes' parts, the one nearest where the steering wheel's held from
-- (beside it, half a metre or so behind it); its own nodes say where it is, or else the nodes its meshes hang on
local function findDriverSeat(vehicle)
  local byCid = {}
  for _, n in pairs(vehicle.nodes or {}) do if type(n) == 'table' and n.cid and n.pos then byCid[n.cid] = n end end
  local function mean(cids)
    local x, y, z, k = 0, 0, 0, 0
    for _, c in ipairs(cids) do local n = byCid[c]; if n then x, y, z, k = x + n.pos.x, y + n.pos.y, z + n.pos.z, k + 1 end end
    if k == 0 then return nil end
    return vec3(x / k, y / k, z / k), k
  end
  -- the wheel: its prop's reference node, else a 'steer' mesh's nodes
  local wheel
  for _, p in pairs(vehicle.props or {}) do
    if type(p) == 'table' and p.func == 'steering' and p.idRef and byCid[p.idRef] then wheel = vec3(byCid[p.idRef].pos); break end
  end
  if not wheel then
    for _, f in pairs(vehicle.flexbodies or {}) do
      if type(f) == 'table' and tostring(f.mesh or ''):lower():find('steer') and f._group_nodes then wheel = mean(f._group_nodes); if wheel then break end end
    end
  end
  if not wheel then return nil, 'no steering wheel found' end
  -- the seat meshes, by part
  local parts = {}
  for _, f in pairs(vehicle.flexbodies or {}) do
    local m = type(f) == 'table' and tostring(f.mesh or ''):lower() or ''
    if m:find('seat') and not m:find('belt') and f.partOrigin then
      local P = parts[f.partOrigin] or { flex = {}, groupNodes = {} }
      parts[f.partOrigin] = P
      P.flex[#P.flex + 1] = f
      for _, c in ipairs(f._group_nodes or {}) do P.groupNodes[#P.groupNodes + 1] = c end
    end
  end
  local own = {}
  for _, n in pairs(byCid) do if n.partOrigin and parts[n.partOrigin] then local o = own[n.partOrigin] or {}; own[n.partOrigin] = o; o[#o + 1] = n.cid end end
  local best, bestS
  for part, P in pairs(parts) do
    local c, k = mean(own[part] or {})
    if not c or k < 3 then c = mean(P.groupNodes) end
    if c then
      local dx, dy = c.x - wheel.x, c.y - (wheel.y + 0.5)          -- (+y: toward the back)
      local s = dx * dx + 0.3 * dy * dy
      if wheel.x * c.x < 0 and math.abs(wheel.x) > 0.1 then s = s + 1 end   -- (the other side of the car)
      if not part:lower():find('seat') then s = s + 0.05 end                -- (a part that's only partly seat)
      if not bestS or s < bestS then best, bestS = part, s end
    end
  end
  if not best then return nil, 'no seat meshes found' end
  return best, parts[best], own[best] or {}, byCid
end

local function seatMovePhase2(objID, vehicle, vehicleConfig)
  if type(vehicle) ~= 'table' or type(vehicle.flexbodies) ~= 'table' then return end
  local model = tostring((vehicleConfig and vehicleConfig.model) or vehicle.model or '')
  if model == '' or model == 'unicycle' then return end
  local mv = seatMoveFor(model)
  seatMoveBuilt[objID] = { model = model, move = 0 }
  if mv == 0 then return end
  local part, P, ownCids, byCid = findDriverSeat(vehicle)
  if not part then
    if SEATMOVE_LOG then log('W', logTag, 'Car seat: ' .. model .. ' - ' .. tostring(P) .. ', not moved') end
    return
  end
  local dy = -mv                                                     -- (jbeam: forward is -y)
  -- its meshes: all of the part's if it's a seat part, else only its seat meshes
  local flex = P.flex
  if part:lower():find('seat') then
    flex = {}
    for _, f in pairs(vehicle.flexbodies) do if type(f) == 'table' and f.partOrigin == part then flex[#flex + 1] = f end end
  end
  for _, f in ipairs(flex) do
    local key = 'nodeMove'
    for i = 1, 9 do if f[key] == nil then break end; key = 'nodeMove' .. i end
    f[key] = { x = 0, y = dy, z = 0 }
  end
  -- its own nodes, if it's a seat part (its collision where it's drawn)
  local nn = 0
  if part:lower():find('seat') then
    for _, c in ipairs(ownCids) do local n = byCid[c]; if n and n.pos then n.pos = vec3(n.pos.x, n.pos.y + dy, n.pos.z); nn = nn + 1 end end
  end
  seatMoveBuilt[objID] = { model = model, move = mv, part = part }
  if SEATMOVE_LOG then log('I', logTag, string.format('Car seat: %s - %s moved %+.0f cm (%d meshes, %d nodes)', model, part, mv * 100, #flex, nn)) end
end
do
  local prev = M.onJbeamLoadingPhase2
  M.onJbeamLoadingPhase2 = function(loadingProgress, objID, vehicle, unifyJournal, vehicleConfig, ...)
    local okS, errS = pcall(seatMovePhase2, objID, vehicle, vehicleConfig)
    if not okS then log('E', logTag, 'Car seat: ' .. tostring(errS)) end
    if prev then return prev(loadingProgress, objID, vehicle, unifyJournal, vehicleConfig, ...) end
  end
end

-- the seat the driver's car was built with: how far forward (the driver goes with it)
-- (a car the game built from its cache - the same model and config again - doesn't go through the hook: its
-- seat is as it was kept for the model, the cache being cleared whenever that changes)
function seatMoveOf(vid, model)
  local b = vid and seatMoveBuilt[vid]
  if b then return b.move or 0 end
  if model and model ~= '' and model ~= 'unicycle' then return seatMoveFor(model) end
  return 0
end

-- the app: the slider (not applied yet), Apply (kept for this model, the car reloaded)
function seatMoveSet(v)
  v = math.max(SEATMOVE_RANGE[1], math.min(SEATMOVE_RANGE[2], tonumber(v) or 0))
  seatMovePending = { model = state.model, v = v }
end
function seatMoveApply()
  local model = state.model
  if not model or model == '' or model == 'unicycle' then return end
  local v = (seatMovePending and seatMovePending.model == model) and seatMovePending.v or seatMoveFor(model)
  seatMoveSave(model, v)
  seatMovePending = nil
  -- (the game keeps built cars by their config: cleared, or the reload brings back the seat where it was)
  pcall(function() local L = require('jbeam/loader'); if L and L.onFileChanged then L.onFileChanged() end end)
  if core_vehicle_manager and type(core_vehicle_manager.reloadVehicle) == 'function' then
    pcall(core_vehicle_manager.reloadVehicle, 0)
  end
  log('I', logTag, string.format('Car seat: %s %+.0f cm - reloading the car', tostring(model), v * 100))
end
function seatMoveStatus()
  local model = state.model or ''
  local built = seatMoveBuilt[state.vid or -1]
  local saved = seatMoveFor(model)
  local pend = (seatMovePending and seatMovePending.model == model) and seatMovePending.v or nil
  return { value = pend or saved, saved = saved, pending = pend ~= nil and math.abs(pend - saved) > 1e-4,
           built = built and built.move or 0, part = built and built.part or '' }
end
