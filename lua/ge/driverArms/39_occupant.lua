-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 39: OUR DRIVER AS THE SEAT'S OCCUPANT. The game seats its own occupant (occupant_generic: a body,
-- a head) in the driver's seat; hiding it again every time the game puts it back left it flashing in. Instead the
-- driver's seat gets the mod's own occupant part - "DARS Driver" (vehicles/common/driverArms/dars_occupant.jbeam): the
-- game's occupant as it is, its seat, camera, weight and physics, with no body - so there's nothing of the game's
-- there to show. Done once for each car you drive (the car reloads once, as changing a part does), through the game's
-- own part configuration (core_vehicle_partmgmt). Off in the app ("This car": "DARS driver in the seat"): left as is.
-- Other seats, AI and traffic cars: the game's occupants, hidden under ours as before (03_vehicle occupantHide).
local pairs, ipairs, type, tostring, tonumber, pcall = pairs, ipairs, type, tostring, tonumber, pcall

OCC_PART = 'dars_occupant'
OCC_GENERIC = 'occupant_generic'
OCC_VERIFY_AFTER = 3                     -- (and looked at again this long after changing it (s): ours there, or given up)
OCC_SWAP_AFTER = 0.6                     -- (a car just in: changed this long after - the game done seating you first (s))

local function deepCopy(t)
  if type(t) ~= 'table' then return t end
  local o = {}
  for k, v in pairs(t) do o[k] = deepCopy(v) end
  return o
end
-- the driver's seat the way the game picks it: the one marked for the driver, else FL / FR by the side it's driven from
local function driverSeat(vid, vdata)
  for id, slot in pairs(vdata.occupantSlotsById or {}) do if slot.defaultPermissionMode == 'driver' then return id end end
  local okD, _, rhd = pcall(function() return core_camera.getDriverDataById(vid) end)
  return (okD and rhd) and 'FR' or 'FL'
end

-- every frame for your car (08_frame): once a car, a moment after it's set up, its driver's seat given our occupant
function occSwapCheck(veh)
  if state.isAI or cfg.darsOccupant == false then return end
  if state.passenger then return end                               -- (you're a passenger: the driver's seat isn't yours)
  local vid = veh:getId()
  state.occSwap = state.occSwap or {}
  local S = state.occSwap[vid]
  if S == nil then state.occSwap[vid] = { at = (state.time or 0) + OCC_SWAP_AFTER }; return end
  -- (the car spawned again under the same id - another config picked, Replace, a part changed: its seat looked at
  -- again. The game's occupant came back with the new config and was left there - hidden, put back by the game,
  -- hidden again: it flashed in and out - 10_drivers onVehicleSpawned)
  if S.recheck then S.recheck, S.done, S.at = nil, false, (state.time or 0) + OCC_SWAP_AFTER; return end
  if S.done or (state.time or 0) < S.at then return end
  S.done = true
  local pm = core_vehicle_partmgmt
  local vmd = core_vehicle_manager and core_vehicle_manager.getVehicleData(vid)
  local vdata, config = vmd and vmd.vdata, vmd and vmd.config
  if not (pm and pm.setConfigOfVehicle and vdata and config and config.partsTree) then return end
  local seat = driverSeat(vid, vdata)
  -- (its occupant part: the one holding that seat's occupant)
  local path
  for _, ct in pairs(vdata.cargoStorage or {}) do
    if type(ct) == 'table' and ct.groupId == seat .. 'Occupant' then path = ct.partPath end
  end
  local tree = deepCopy(config.partsTree)
  local hit
  local function visit(node)
    if hit or type(node) ~= 'table' then return end
    for _, child in pairs(node.children or {}) do
      if type(child) == 'table' then
        local name = child.chosenPartName
        if name == OCC_PART and (child.partPath == path or tostring(child.id or ''):sub(-#seat - 1) == '_' .. seat) then hit = 'already'; return end
        if name == OCC_GENERIC and ((path and child.partPath == path) or tostring(child.id or ''):sub(-#seat - 1) == '_' .. seat) then
          child.chosenPartName = OCC_PART
          hit = child
          return
        end
        visit(child)
      end
    end
  end
  visit(tree)
  if hit == 'already' then S.swapped = nil; return end           -- (ours in the seat)
  if not hit then return end
  -- (changed once already and the game's still there after it: not tried again - no reloading the car over and over)
  if S.swapped then S.failed = true; return end
  S.swapped = true
  pcall(pm.setConfigOfVehicle, veh, { partsTree = tree }, true)
  S.done, S.at = false, (state.time or 0) + OCC_VERIFY_AFTER        -- (looked at once more when it's reloaded: took or not)
end

-- YOU AS A PASSENGER (a taxi's back seat, a friend's car): the seat you're in when it isn't the driver's - the game's
-- seats (0.40): its id, else nil (in the driver's seat, on foot, or a car without the seat system)
-- (a car with no seats of its own you ride in - an older / simplified taxi: a back seat made up for you, a row behind
-- the driver's, across from it - PAX_FAKE_SEAT; an add-on's say (paxFakeFor - the bridge: a taxi you hired) or the game's:
-- you in it as a passenger with no seat)
PAX_FAKE_SEAT = 'dars_rear'
PAX_FAKE_BACK = 0.9                      -- (m: the made-up seat this far behind the driver's)
-- (multiseat: up to 3 made-up passenger places in a car without seats - 'dars_rear', 'dars_rear2', 'dars_rear3')
function darsFakeSeatForSlot(slot)
  slot = tonumber(slot) or 1
  if slot <= 1 then return PAX_FAKE_SEAT end
  return PAX_FAKE_SEAT .. tostring(slot)
end
function darsFakeSlot(seatId)
  if type(seatId) ~= 'string' or seatId:sub(1, #PAX_FAKE_SEAT) ~= PAX_FAKE_SEAT then return nil end
  local rest = seatId:sub(#PAX_FAKE_SEAT + 1)
  if rest == '' then return 1 end
  if rest:match('^%d+$') then return math.max(1, tonumber(rest)) end
  return nil
end
function darsIsFakeSeat(seatId) return darsFakeSlot(seatId) ~= nil end
-- the fake seat's place in the car's frame (x left, y back, z up from the driver camera)
-- slot 1: across and a seat back (the old taxi rear seat); slot 2: behind the driver; slot 3: behind, across
function paxFakeLocal(c, seatId)
  local slot = darsFakeSlot(seatId) or 1
  local back = PAX_FAKE_BACK
  if slot <= 1 then return vec3(-c.x, c.y + back, c.z) end
  if slot == 2 then return vec3(c.x, c.y + back * 2, c.z) end
  if slot == 3 then return vec3(-c.x, c.y + back * 2, c.z) end
  return vec3(-c.x, c.y + back * (1 + (slot - 1) * 0.9), c.z)
end
local function noSeats(so, vid)
  local okS, seats = pcall(function() return so.getSeats and so.getSeats(vid) end)
  return not (okS and type(seats) == 'table' and #seats > 0)
end
function fakeSeatFor(vid, player)
  if darsPassengerSeatOf then return darsPassengerSeatOf(vid, player) end
  return nil
end
function passengerSeatOf(vid, player)
  if darsPassengerSeatOf then return darsPassengerSeatOf(vid, player) end
  return nil
end
-- that seat's camera: its node (he's seated from it, as the driver from the driver's camera) and its name
function passengerCamOf(vid, seatId, camName, player)
  local ctxId = darsPlayerCtxId(player or 0)
  -- (DARS-made seats: the driver's camera - moved to the seat's place by whoever uses it (darsSeatEyeLocal); no camera of its own)
  if darsIsDarsSeat and darsIsDarsSeat(seatId) then
    local v = scenetree.findObjectById(vid)
    local okD, cid = pcall(function() return v and core_camera.getDriverData(v, ctxId) end)
    if not (okD and cid) then
      local vmd = core_vehicle_manager and core_vehicle_manager.getVehicleData(vid)
      local rn = vmd and vmd.vdata and vmd.vdata.refNodes and vmd.vdata.refNodes[0]
      cid = rn and rn.ref or nil
    end
    return cid, nil
  end
  local okC, cams = pcall(function() return core_camera.getCameraDataById(vid, ctxId) end)
  if not (okC and cams) then return nil end
  local name = camName or ('occupant.' .. tostring(seatId))
  local c = cams[name]
  if type(c) ~= 'table' then return nil end
  return c.camNodeID, name
end


-- SEATLESS CARS / custom-seat cars: the per-frame driver / passenger bookkeeping (darsSeatsTick in 45_seats).
-- The tracked driver keeps the wheel; the other players get their own DARS passenger place and 'passenger'
-- permission. A passenger is never promoted to driver automatically - he has to take the wheel explicitly.
function darsSeatlessTick(players)
  if darsSeatsTick then return darsSeatsTick(players) end
end

-- WHERE A FAKE-SEAT PASSENGER'S EYE IS, relative to where the car's driver camera puts it (world vector): the
-- full-body driver camera adds this for a passenger sitting in one of DARS's made-up seats (39_occupant), so he
-- looks out from his seat - across / a seat back behind the driver's - with the same mouse look.
function M.getPaxSeatOffset(vid, player)
  local pl = tonumber(player) or 0
  local pr = passengerSeatOf(vid, pl)
  if not (pr and darsIsDarsSeat and darsIsDarsSeat(pr)) then return nil end
  local veh = vid and scenetree.findObjectById(vid)
  if not veh then return nil end
  local vmd = core_vehicle_manager and core_vehicle_manager.getVehicleData(vid)
  local rn = vmd and vmd.vdata and vmd.vdata.refNodes and vmd.vdata.refNodes[0]
  if not rn then return nil end
  local target
  if darsSeatEyeLocal then target = darsSeatEyeLocal(vid, pr, pl) end
  if not target then return nil end
  local camId = core_camera.getDriverData(veh, darsPlayerCtxId(pl)) or rn.ref
  local vp = vec3(veh:getPositionXYZ())
  local ref = vp + vec3(veh:getNodePositionXYZ(rn.ref))
  local left = vp + vec3(veh:getNodePositionXYZ(rn.left))
  local back = vp + vec3(veh:getNodePositionXYZ(rn.back))
  local L, B, U = basisFrom(ref, left, back)
  local camW = vp + vec3(veh:getNodePositionXYZ(camId))
  local c = camW - ref
  local cl = vec3(c:dot(L), c:dot(B), c:dot(U))
  local d = vec3(target.x, target.y, target.z) - cl
  return L * d.x + B * d.y + U * d.z
end
