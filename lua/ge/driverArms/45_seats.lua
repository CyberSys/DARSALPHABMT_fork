-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 45: DARS's OWN SEATS - extra passenger places per vehicle config, the walker carrying someone,
-- and explicit seat switching. Loaded by lua/ge/extensions/driverArms.lua; all parts share one environment.
--
-- A vehicle config (the same settings file saved per car model: settings/DARS/configs/<name>.json) can list its own
-- passenger seats: cfg.seatCustom = true and cfg.seatList = { {x, y, z}, ... } - the eye's place of every seat in
-- the vehicle's own frame (metres: x left, y back, z up from its reference node). With seatCustom false DARS uses
-- its automatic places: old cars without the game's seat system get 3 passenger places behind / across the driver
-- (dars_rear, dars_rear2, dars_rear3), the walker (model 'unicycle') gets 1 place on his back (dars_carry) to carry
-- another player, and cars with the game's seats use those.
local abs, min, max, floor = math.abs, math.min, math.max, math.floor
local pairs, ipairs, type, tostring, tonumber, pcall = pairs, ipairs, type, tostring, tonumber, pcall
local table, string, math = table, string, math

PAX_CARRY_SEAT = 'dars_carry'
DARS_SEAT_DEFAULT_REAR = 3               -- (old cars without the game's seats: automatic passenger places)
DARS_CARRY_EYE = { 0, 0.24, 1.02 }       -- (the walker carrying someone: the rider's eye on his back / shoulders, from the walker's ref node)
DARS_PAX_SLOT = DARS_PAX_SLOT or {}      -- vid -> { player = slot } (who sits in which DARS-made passenger seat)
DARS_PENDING_SEAT = DARS_PENDING_SEAT or {}   -- player -> { vid, slot, t } (climbing in: the seat reserved for him)
DARS_SEAT_PREV = DARS_SEAT_PREV or {}    -- vid -> { [player] = true } (previous frame's local players in the vehicle)
DARS_CARRY_BLOCK = DARS_CARRY_BLOCK or {} -- player -> true while carried on a walker: his vehicle input action maps are masked
DARS_CARRY_MAPS = { 'VehicleCommon', 'VehicleSpecific' }  -- (the action maps a carried rider must not drive his carrier with)

function darsCustomSeatForSlot(slot) return 'dars_seat' .. tostring(slot) end
function darsCustomSlot(seatId)
  if type(seatId) ~= 'string' then return nil end
  local n = seatId:match('^dars_seat(%d+)$')
  return tonumber(n)
end
function darsIsCustomSeat(seatId) return darsCustomSlot(seatId) ~= nil end
function darsIsCarrySeat(seatId) return seatId == PAX_CARRY_SEAT end
function darsIsDarsSeat(seatId)
  if seatId == PAX_CARRY_SEAT then return true end
  if darsIsFakeSeat and darsIsFakeSeat(seatId) then return true end
  return darsIsCustomSeat(seatId)
end

function darsModelOfVid(vid)
  local v = vid and scenetree and scenetree.findObjectById and scenetree.findObjectById(vid)
  if not v then return nil end
  local ok, jb = pcall(function() return v:getJBeamFilename() end)
  return ok and jb and tostring(jb):lower() or nil
end
function darsUsesGameSeats(vid)
  local so = gameplay_seatOccupants
  if not (so and so.usesSeatSystem) then return false end
  local ok, u = pcall(so.usesSeatSystem, vid)
  return ok and u == true
end
-- the settings table of the vehicle's model (its config: seatCustom / seatList live here; edited and saved per car
-- config like every other DARS setting). Looks at a live context for this vehicle / player first, then the config.
function darsSeatCfgForVeh(vid, player)
  local model = darsModelOfVid(vid)
  if not model then return nil end
  local c = ctxs and ctxs[vid]
  if c and c.cfg and c.state and c.state.model == model then return c.cfg end
  local pl = tonumber(player) or 0
  local pc = playerCtxs and playerCtxs[pl]
  if pc and pc.cfg and pc.state and pc.state.model == model then return pc.cfg end
  local px = paxCtxs and paxCtxs[pl]
  if px and px.cfg and px.state and px.state.model == model then return px.cfg end
  for _, q in ipairs(darsPlayers and darsPlayers() or {}) do
    local c2 = playerCtxs and playerCtxs[q]
    if c2 and c2.cfg and c2.state and c2.state.model == model then return c2.cfg end
  end
  if loadConfigFor then
    local ok, c3 = pcall(loadConfigFor, model)
    if ok and type(c3) == 'table' then return c3 end
  end
  return nil
end
function darsCustomSeatCfg(vid, player)
  local c = darsSeatCfgForVeh(vid, player)
  local custom = c and c.seatCustom == true
  local list = custom and type(c.seatList) == 'table' and c.seatList or nil
  return custom, list, c
end
function darsCustomSeatList(vid, player)
  local custom, list = darsCustomSeatCfg(vid, player)
  if custom then return list or {} end
  return nil
end
-- how many DARS virtual passenger seats this vehicle has (beyond the driver's place)
function darsSeatCapacity(vid, player, fallback)
  local model = darsModelOfVid(vid)
  if model == 'unicycle' then
    local list = darsCustomSeatList(vid, player)
    if list and #list > 0 then return #list end
    return 1
  end
  local list = darsCustomSeatList(vid, player)
  if list then return #list end
  if not darsUsesGameSeats(vid) then return DARS_SEAT_DEFAULT_REAR end
  if fallback then return DARS_SEAT_DEFAULT_REAR end
  return 0
end
function darsVehSeatCount(vid, player) return darsSeatCapacity(vid, player, false) end
function darsSeatIdForSlot(vid, slot, player)
  slot = tonumber(slot) or 1
  local model = darsModelOfVid(vid)
  local custom = darsCustomSeatCfg(vid, player)
  if model == 'unicycle' then
    if slot == 1 then return PAX_CARRY_SEAT end
    return darsCustomSeatForSlot(slot)
  end
  if custom then return darsCustomSeatForSlot(slot) end
  return darsFakeSeatForSlot(slot)
end
function darsSeatSlotOfId(vid, seatId, player)
  if type(seatId) ~= 'string' then return nil end
  local n = darsCustomSlot(seatId)
  if n then return n end
  if seatId == PAX_CARRY_SEAT then return 1 end
  if darsIsFakeSeat and darsIsFakeSeat(seatId) then return darsFakeSlot(seatId) end
  return nil
end
-- the driver camera's place in the vehicle's own frame (x left, y back, z up from the ref node)
function darsDriverCamLocal(vid, player)
  local veh = vid and scenetree.findObjectById(vid)
  if not veh then return nil end
  local vmd = core_vehicle_manager and core_vehicle_manager.getVehicleData(vid)
  local rn = vmd and vmd.vdata and vmd.vdata.refNodes and vmd.vdata.refNodes[0]
  if not rn then return nil end
  local vp = vec3(veh:getPositionXYZ())
  local ref = vp + vec3(veh:getNodePositionXYZ(rn.ref))
  local left = vp + vec3(veh:getNodePositionXYZ(rn.left))
  local back = vp + vec3(veh:getNodePositionXYZ(rn.back))
  local L, B, U = basisFrom(ref, left, back)
  local camId
  if core_camera and core_camera.getDriverData then
    local ok, id = pcall(core_camera.getDriverData, veh, darsPlayerCtxId(player or 0))
    if ok then camId = id end
  end
  if not camId then camId = rn.ref end
  local c = (vp + vec3(veh:getNodePositionXYZ(camId))) - ref
  return vec3(c:dot(L), c:dot(B), c:dot(U))
end
local function seatXYZ(s)
  if type(s) ~= 'table' then return nil end
  local x = tonumber(s[1] or s.x); local y = tonumber(s[2] or s.y); local z = tonumber(s[3] or s.z)
  if not (x and y and z) then return nil end
  return { x = x, y = y, z = z }
end
-- a DARS seat's eye place in the vehicle's frame: {x, y, z} (nil: not a DARS seat / no such configured seat)
function darsSeatEyeLocal(vid, seatId, player)
  if not darsIsDarsSeat(seatId) then return nil end
  local model = darsModelOfVid(vid)
  local list = darsCustomSeatList(vid, player)
  if model == 'unicycle' then
    if seatId == PAX_CARRY_SEAT then
      local s = list and seatXYZ(list[1])
      if s then return s end
      return { x = DARS_CARRY_EYE[1], y = DARS_CARRY_EYE[2], z = DARS_CARRY_EYE[3] }
    end
    local i = darsCustomSlot(seatId)
    local s = list and i and seatXYZ(list[i])
    return s
  end
  local i = darsCustomSlot(seatId)
  if i then
    local s = list and seatXYZ(list[i])
    return s
  end
  if darsIsFakeSeat and darsIsFakeSeat(seatId) then
    local cl = darsDriverCamLocal(vid, player)
    if not cl then cl = vec3(0, 0.2, 1.0) end
    local l = paxFakeLocal(cl, seatId)
    return { x = l.x, y = l.y, z = l.z }
  end
  return nil
end
-- the offset from where the car's driver camera puts the view to this DARS seat (world vector) - fullBodyDriver
function darsSeatWorldOffset(vid, seatId, player)
  local veh = vid and scenetree.findObjectById(vid)
  if not (veh and darsIsDarsSeat(seatId)) then return nil end
  local vmd = core_vehicle_manager and core_vehicle_manager.getVehicleData(vid)
  local rn = vmd and vmd.vdata and vmd.vdata.refNodes and vmd.vdata.refNodes[0]
  if not rn then return nil end
  local target = darsSeatEyeLocal(vid, seatId, player)
  if not target then return nil end
  local cl = darsDriverCamLocal(vid, player)
  if not cl then cl = vec3(0, 0, 0) end
  local d = vec3(target.x, target.y, target.z) - cl
  local vp = vec3(veh:getPositionXYZ())
  local ref = vp + vec3(veh:getNodePositionXYZ(rn.ref))
  local left = vp + vec3(veh:getNodePositionXYZ(rn.left))
  local back = vp + vec3(veh:getNodePositionXYZ(rn.back))
  local L, B, U = basisFrom(ref, left, back)
  return L * d.x + B * d.y + U * d.z
end
-- which local player drives this vehicle (nil: no local driver - a passenger is never promoted by itself)
function darsSeatDriverOf(vid)
  local players = darsVehPlayers(vid)
  if #players == 0 then return nil end
  local function inCar(p) for _, q in ipairs(players) do if q == p then return true end end return false end
  local model = darsModelOfVid(vid)
  if model == 'unicycle' then
    local owner = DARS_WALK_OWNER and DARS_WALK_OWNER[vid]
    if owner ~= nil and inCar(owner) then return owner end
    for _, q in ipairs(players) do
      local okS, sid = pcall(function() return gameplay_walk and gameplay_walk.getStoredUnicycleId and gameplay_walk.getStoredUnicycleId(q) end)
      if okS and sid == vid then return q end
    end
    return players[1]
  end
  local uses = darsUsesGameSeats(vid)
  local cfg_ = darsSeatCfgForVeh(vid, players[1])
  local custom = cfg_ and cfg_.seatCustom == true
  if (not uses) or custom then
    local d = SEATLESS_DRIVER and SEATLESS_DRIVER[vid]
    if d and inCar(d) then return d end
    if not uses then return nil end
  end
  local dseat = carDriverSeatId and carDriverSeatId(vid) or nil
  if dseat then
    for _, q in ipairs(players) do
      local pr = darsPlayerPresence(q)
      if pr and pr.vehicleId == vid and pr.seatId == dseat then return q end
    end
  end
  return nil
end
local function darsRealSeatInfo(vid, player)
  local pr = darsPlayerPresence(player)
  if not (pr and pr.vehicleId == vid and pr.seatId) then return nil end
  local so = gameplay_seatOccupants
  local okS, seats = pcall(function() return so and so.getSeats and so.getSeats(vid) end)
  for _, s2 in ipairs(okS and type(seats) == 'table' and seats or {}) do
    if s2.seatId == pr.seatId then return s2 end
  end
  if pr.permissionMode == 'passenger' then return { seatId = pr.seatId, isDriver = false } end
  return nil
end
-- the DARS passenger slot of a player in the vehicle (assigns the lowest free one)
function darsPaxSlotFor(vid, player, capacity)
  player = tonumber(player); capacity = tonumber(capacity) or 0
  if not player or capacity <= 0 then return nil end
  if darsPlayerVid(player) ~= vid then return nil end
  local driver = darsSeatDriverOf(vid)
  if driver == player then
    if DARS_PAX_SLOT[vid] then DARS_PAX_SLOT[vid][player] = nil end
    return nil
  end
  local map = DARS_PAX_SLOT[vid]
  if not map then map = {}; DARS_PAX_SLOT[vid] = map end
  local inCar = {}
  for _, q in ipairs(darsVehPlayers(vid)) do if q ~= driver then inCar[#inCar + 1] = q end end
  local ok = {}
  for _, q in ipairs(inCar) do ok[q] = true end
  for q in pairs(map) do if not ok[q] then map[q] = nil end end
  for q, s in pairs(map) do if type(s) ~= 'number' or s < 1 or s > capacity then map[q] = nil end end
  local used = {}
  for _, q in ipairs(inCar) do
    local s = map[q]
    if s then if used[s] then map[q] = nil else used[s] = q end end
  end
  if map[player] then return map[player] end
  for s = 1, capacity do
    if not used[s] then map[player] = s; return s end
  end
  return nil
end
-- the seat a player in the vehicle gets as a passenger (nil: he is the driver / not in any DARS passenger seat)
function darsPassengerSeatOf(vid, player)
  local pl = tonumber(player) or 0
  if not vid or not scenetree or not scenetree.findObjectById then return nil end
  local veh = scenetree.findObjectById(vid)
  if not veh then return nil end
  local model = tostring(veh:getJBeamFilename()):lower()
  if model == 'unicycle' then
    if darsPlayerVid(pl) ~= vid then return nil end
    local owner = DARS_WALK_OWNER and DARS_WALK_OWNER[vid]
    if owner == nil then
      local players = darsVehPlayers(vid)
      for _, q in ipairs(players) do
        local okS, sid = pcall(function() return gameplay_walk and gameplay_walk.getStoredUnicycleId and gameplay_walk.getStoredUnicycleId(q) end)
        if okS and sid == vid then owner = q; break end
      end
      owner = owner or players[1]
      if owner then DARS_WALK_OWNER = DARS_WALK_OWNER or {}; DARS_WALK_OWNER[vid] = owner end
    end
    if owner == nil or owner == pl then return nil end
    return PAX_CARRY_SEAT
  end
  if paxFakeFor then local okF, f = pcall(paxFakeFor, vid); if okF and f then return PAX_FAKE_SEAT end end
  local inCar = false
  for _, q in ipairs(darsVehPlayers(vid)) do if q == pl then inCar = true; break end end
  if not inCar then return nil end
  local uses = darsUsesGameSeats(vid)
  local cfg_ = darsSeatCfgForVeh(vid, pl)
  local custom = cfg_ and cfg_.seatCustom == true
  local driver = darsSeatDriverOf(vid)
  local real = darsRealSeatInfo(vid, pl)
  if (not uses) or custom then
    if driver == pl then return nil end
    local cap = darsSeatCapacity(vid, pl, false)
    if cap <= 0 then return PAX_FAKE_SEAT end
    local slot = darsPaxSlotFor(vid, pl, cap)
    if slot then return darsSeatIdForSlot(vid, slot, pl), nil end
    return nil
  end
  -- cars with the game's seats, DARS's automatic places not customised
  if real then
    if real.isDriver then return nil end
    return real.seatId, real.cameraName
  end
  if driver == pl then return nil end
  local pr = darsPlayerPresence(pl)
  if pr and pr.vehicleId == vid and pr.seatId and pr.permissionMode == 'passenger' then return pr.seatId end
  local slot = darsPaxSlotFor(vid, pl, DARS_SEAT_DEFAULT_REAR)
  if slot then return darsFakeSeatForSlot(slot) end
  return nil
end
-- what is on offer for a player on foot getting into the vehicle: nil (driver's place), seatId, targetPlayer (eject),
-- full. The seat list is not mutated: the seat only becomes his when he is in (carUpdate / darsSeatsTick).
function darsChooseSeat(veh, player, opts)
  local pl = tonumber(player) or 0
  local vid = veh:getId()
  local so = gameplay_seatOccupants
  local wantsEject = opts and opts.eject == true
  local model = darsModelOfVid(vid)
  if model == 'unicycle' then return nil, nil, false end
  local uses = darsUsesGameSeats(vid)
  local cfg_ = darsSeatCfgForVeh(vid, pl)
  local custom = cfg_ and cfg_.seatCustom == true
  local list = custom and type(cfg_.seatList) == 'table' and cfg_.seatList or {}
  local cap = custom and #list or nil
  local inCar = {}
  for _, q in ipairs(darsPlayers()) do if darsPlayerVid(q) == vid then inCar[#inCar + 1] = q end end
  local driver = darsSeatDriverOf(vid)
  local driverLocal = driver ~= nil and darsPlayerVid(driver) == vid
  if wantsEject then
    if driverLocal and driver ~= pl then return nil, driver, false end
    for _, q in ipairs(inCar) do
      if q ~= pl and q ~= driver then
        local s = darsPassengerSeatOf(vid, q)
        return s, q, false
      end
    end
    return nil, nil, false
  end
  local function usedSlots(n)
    local used = {}
    for _, q in ipairs(inCar) do
      if q ~= pl and q ~= driver then
        local s = DARS_PAX_SLOT[vid] and DARS_PAX_SLOT[vid][q]
        if not s then s = darsPaxSlotFor(vid, q, n) end
        if s then used[s] = true end
      end
    end
    for q, pend in pairs(DARS_PENDING_SEAT) do
      if q ~= pl and pend and pend.vid == vid and pend.slot and (not pend.t or os.clock() - pend.t < 6) then used[pend.slot] = true end
    end
    return used
  end
  if not uses then
    -- cars without the game's seat system: an empty car's first player takes the wheel; in an occupied car a new
    -- player is always a passenger (an existing passenger is never moved to the wheel by itself)
    if #inCar == 0 and not driverLocal then return nil, nil, false end
    local n = cap or DARS_SEAT_DEFAULT_REAR
    local used = usedSlots(n)
    for slot = 1, n do
      if not used[slot] then return darsSeatIdForSlot(vid, slot, pl), nil, false end
    end
    return nil, nil, true
  end
  local okS, seats = pcall(function() return so and so.getSeats and so.getSeats(vid) end)
  seats = okS and type(seats) == 'table' and seats or {}
  local driverFree = false
  for _, st in ipairs(seats) do
    if st.isDriver and st.player == nil and not st.occupied then driverFree = true; break end
  end
  if custom then
    -- DARS custom seats on a car that has game seats: the driver's place is the game's driver seat when free;
    -- otherwise one of the configured passenger places
    if #inCar == 0 and driverLocal then return nil, nil, true end
    if driverFree and not driverLocal then return nil, nil, false end
    local n = cap or 0
    if n <= 0 then return nil, nil, true end
    local used = usedSlots(n)
    for slot = 1, n do
      if not used[slot] then return darsSeatIdForSlot(vid, slot, pl), nil, false end
    end
    return nil, nil, true
  end
  -- the game's own seats (automatic)
  local paxFree = {}
  for _, st in ipairs(seats) do
    if st.player == nil and not st.occupied and not st.isDriver then paxFree[#paxFree + 1] = st end
  end
  if driverFree then return nil, nil, false end
  if #paxFree > 0 then return paxFree[1].seatId, nil, false end
  return nil, nil, true
end

-- ---------------------------------------------------------------------------------------------------------------
-- THE PER-FRAME BOOKKEEPING (10_drivers, before the contexts are picked)
-- ---------------------------------------------------------------------------------------------------------------
-- seatless old cars and custom-seat cars: the tracked driver (SEATLESS_DRIVER) stays the driver while he's in the
-- car. When he leaves, nobody is promoted by itself: the others keep their passenger places (and 'passenger'
-- permission) until someone explicitly takes the wheel (darsSeatKey). Permissions are enforced here too.
function darsSeatsTick(players)
  local so = gameplay_seatOccupants
  if not so then return end
  players = players or darsPlayers()
  local byVid = {}
  for _, p in ipairs(players) do
    local vid = darsPlayerVid(p)
    if vid then
      local veh = scenetree.findObjectById(vid)
      if veh then
        local jb = tostring(veh:getJBeamFilename()):lower()
        if jb ~= 'unicycle' then
          local uses = darsUsesGameSeats(vid)
          local cfg_ = darsSeatCfgForVeh(vid, p)
          local custom = cfg_ and cfg_.seatCustom == true
          if (not uses) or custom then
            byVid[vid] = byVid[vid] or {}
            byVid[vid][#byVid[vid] + 1] = p
          end
        end
      end
    end
  end
  -- drivers of cars with no local players left: clear (an ejector still on his way to the car is kept below)
  if SEATLESS_DRIVER then
    for vid, d in pairs(SEATLESS_DRIVER) do
      if not byVid[vid] then
        local any = false
        for _, q in ipairs(players) do if darsPlayerVid(q) == vid then any = true; break end end
        if not any then
          SEATLESS_DRIVER[vid] = nil
          if SEATLESS_DRIVER_HOLD then SEATLESS_DRIVER_HOLD[vid] = nil end
        end
      end
    end
  end
  for vid, list in pairs(byVid) do
    local uses = darsUsesGameSeats(vid)
    local prev = DARS_SEAT_PREV[vid] or {}
    local driver = SEATLESS_DRIVER and SEATLESS_DRIVER[vid]
    if driver then
      local still = false
      for _, p in ipairs(list) do if p == driver then still = true; break end end
      if not still then
        local hold = SEATLESS_DRIVER_HOLD and SEATLESS_DRIVER_HOLD[vid]
        local entering = false
        if hold and os.clock() < hold and darsPlayerOnFoot and darsPlayerOnFoot(driver) then
          local u = darsPlayerUnicycle(driver)
          local wu = u and walkers and walkers[u:getId()]
          entering = (wu and wu.car and wu.car.kind == 'enter' and wu.car.S and wu.car.S.vid == vid) and true or false
        end
        if not entering then
          SEATLESS_DRIVER[vid] = nil
          if SEATLESS_DRIVER_HOLD then SEATLESS_DRIVER_HOLD[vid] = nil end
          driver = nil
        end
      else
        if SEATLESS_DRIVER_HOLD then SEATLESS_DRIVER_HOLD[vid] = nil end
      end
    end
    if driver == nil then
      if not uses then
        local prevStill = false
        for _, p in ipairs(list) do if prev[p] then prevStill = true; break end end
        if not prevStill then
          -- a car that had nobody in it: the first player stepping in takes the wheel
          SEATLESS_DRIVER = SEATLESS_DRIVER or {}
          SEATLESS_DRIVER[vid] = list[1]
          driver = list[1]
        end
      else
        local dseat = carDriverSeatId and carDriverSeatId(vid) or nil
        if dseat then
          for _, p in ipairs(list) do
            local pr = darsPlayerPresence(p)
            if pr and pr.vehicleId == vid and pr.seatId == dseat then
              SEATLESS_DRIVER = SEATLESS_DRIVER or {}
              SEATLESS_DRIVER[vid] = p
              driver = p
              break
            end
          end
        end
      end
    end
    for _, p in ipairs(list) do
      local want = (driver == p) and 'unrestricted' or 'passenger'
      local pr = darsPlayerPresence(p)
      if pr and pr.vehicleId == vid and pr.permissionMode ~= want and so.setPlayerPermissionMode then
        pcall(so.setPlayerPermissionMode, p, want)
      end
    end
    local ns = {}
    for _, p in ipairs(list) do ns[p] = true end
    DARS_SEAT_PREV[vid] = ns
    local cap = darsSeatCapacity(vid, list[1], false)
    local map = DARS_PAX_SLOT[vid]
    if map then
      local inSet = {}
      for _, p in ipairs(list) do if p ~= driver then inSet[p] = true end end
      for q, s in pairs(map) do
        if not inSet[q] then map[q] = nil
        elseif cap and cap > 0 and type(s) == 'number' and s > cap then map[q] = nil end
      end
    end
  end
  for pl, pend in pairs(DARS_PENDING_SEAT) do
    if not pend or (pend.t and os.clock() - pend.t > 5) then DARS_PENDING_SEAT[pl] = nil end
  end
  for vid in pairs(DARS_SEAT_PREV) do
    if not byVid[vid] then DARS_SEAT_PREV[vid] = nil end
  end
end

-- ---------------------------------------------------------------------------------------------------------------
-- EXPLICIT SEAT SWITCHING (input action driverArmsSeatKey; also the walker carry / get off)
-- ---------------------------------------------------------------------------------------------------------------
-- take the wheel from a passenger seat (swapping with the driver if there is one) or leave the wheel for a free
-- passenger seat. Works for seatless old cars and custom-seat cars (game-seat cars use the game's switchSeat).
local function darsSeatToggleDriver(vid, p)
  local so = gameplay_seatOccupants
  local uses = darsUsesGameSeats(vid)
  local cfg_ = darsSeatCfgForVeh(vid, p)
  local custom = cfg_ and cfg_.seatCustom == true
  local cap = custom and #(type(cfg_.seatList) == 'table' and cfg_.seatList or {}) or DARS_SEAT_DEFAULT_REAR
  local driver = darsSeatDriverOf(vid)
  if driver == p then
    local used = {}
    for _, q in ipairs(darsVehPlayers(vid)) do
      if q ~= p then
        local s = darsPaxSlotFor(vid, q, cap)
        if s then used[s] = true end
      end
    end
    local target
    for s = 1, cap do if not used[s] then target = s; break end end
    if not target then
      if ui_message then pcall(ui_message, 'DARS: no free passenger seat', 2, 'driverArms') end
      return false
    end
    DARS_PAX_SLOT[vid] = DARS_PAX_SLOT[vid] or {}
    DARS_PAX_SLOT[vid][p] = target
    if SEATLESS_DRIVER then SEATLESS_DRIVER[vid] = nil end
    if uses and so and so.requestUnseatedPresence then pcall(so.requestUnseatedPresence, p, vid, 'passenger') end
    if so and so.setPlayerPermissionMode then pcall(so.setPlayerPermissionMode, p, 'passenger') end
    if ui_message then pcall(ui_message, 'DARS: moved to a passenger seat', 2, 'driverArms') end
    return true
  end
  -- a passenger explicitly taking the wheel
  local curSlot = darsPaxSlotFor(vid, p, cap)
  local function freeSlot()
    local used = {}
    for _, q in ipairs(darsVehPlayers(vid)) do
      if q ~= p and q ~= driver then
        local s = darsPaxSlotFor(vid, q, cap)
        if s then used[s] = true end
      end
    end
    for s = 1, cap do if not used[s] then return s end end
    return nil
  end
  if driver and driver ~= p then
    local slot = curSlot or freeSlot()
    if not slot then
      if ui_message then pcall(ui_message, 'DARS: no free seat for the driver', 2, 'driverArms') end
      return false
    end
    DARS_PAX_SLOT[vid] = DARS_PAX_SLOT[vid] or {}
    DARS_PAX_SLOT[vid][driver] = slot
    DARS_PAX_SLOT[vid][p] = nil
    if uses and so and so.requestUnseatedPresence then pcall(so.requestUnseatedPresence, driver, vid, 'passenger') end
    if so and so.setPlayerPermissionMode then pcall(so.setPlayerPermissionMode, driver, 'passenger') end
    SEATLESS_DRIVER = SEATLESS_DRIVER or {}
    SEATLESS_DRIVER[vid] = p
    if uses then
      local dseat = carDriverSeatId and carDriverSeatId(vid)
      if dseat and so and so.requestEnterSeat then pcall(so.requestEnterSeat, vid, dseat, p) end
    end
    if so and so.setPlayerPermissionMode then pcall(so.setPlayerPermissionMode, p, 'unrestricted') end
    if ui_message then pcall(ui_message, "DARS: took the driver's seat (swapped)", 2, 'driverArms') end
    return true
  end
  DARS_PAX_SLOT[vid] = DARS_PAX_SLOT[vid] or {}
  DARS_PAX_SLOT[vid][p] = nil
  SEATLESS_DRIVER = SEATLESS_DRIVER or {}
  SEATLESS_DRIVER[vid] = p
  if uses then
    local dseat = carDriverSeatId and carDriverSeatId(vid)
    if dseat and so and so.requestEnterSeat then pcall(so.requestEnterSeat, vid, dseat, p) end
  end
  if so and so.setPlayerPermissionMode then pcall(so.setPlayerPermissionMode, p, 'unrestricted') end
  if ui_message then pcall(ui_message, "DARS: took the driver's seat", 2, 'driverArms') end
  return true
end
function darsIsCarryRider(vid, player)
  local pl = tonumber(player) or 0
  if darsModelOfVid(vid) ~= 'unicycle' then return false end
  if darsPlayerVid(pl) ~= vid then return false end
  local owner = DARS_WALK_OWNER and DARS_WALK_OWNER[vid]
  if owner == nil then return false end
  return owner ~= pl
end
function darsPlayerIsRider(p)
  local pl = tonumber(p) or 0
  local u = darsPlayerUnicycle(pl)
  return u ~= nil and darsIsCarryRider(u:getId(), pl)
end
-- the player carried on this walker (nil: nobody / not a walker)
function darsCarryRiderOf(vid)
  if darsModelOfVid(vid) ~= 'unicycle' then return nil end
  for _, p in ipairs(darsVehPlayers(vid)) do
    if darsIsCarryRider(vid, p) then return p end
  end
  return nil
end
-- a rider carried on another player's walker shares the carrier's unicycle vehicle: the game would feed BOTH players'
-- input into that one vehicle (and his unicycle camera would overwrite the carrier's camera direction). For the
-- unicycle only, mask the carried player's vehicle-input action maps while he rides (our own actions - seat key,
-- camera, UI - live in the Normal action map and keep working). Cleared again on getting down.
function darsCarryInputTick()
  local af = core_input_actionFilter
  if not (af and af.setActionMapPlayerBlocked) then return end
  local want = {}
  if darsPlayerIsRider then
    for _, p in ipairs(darsPlayers()) do
      local ok, rider = pcall(darsPlayerIsRider, p)
      if ok and rider then want[p] = true end
    end
  end
  for p in pairs(DARS_CARRY_BLOCK) do
    if not want[p] then
      for _, m in ipairs(DARS_CARRY_MAPS) do pcall(af.setActionMapPlayerBlocked, 'darsCarryRider', m, p, false) end
      DARS_CARRY_BLOCK[p] = nil
    end
  end
  for p in pairs(want) do
    if not DARS_CARRY_BLOCK[p] then
      for _, m in ipairs(DARS_CARRY_MAPS) do pcall(af.setActionMapPlayerBlocked, 'darsCarryRider', m, p, true) end
      DARS_CARRY_BLOCK[p] = true
    end
  end
end
function darsCarryInputClear()
  local af = core_input_actionFilter
  if af and af.clearActionMapPlayerMasks then pcall(af.clearActionMapPlayerMasks, 'darsCarryRider') end
  DARS_CARRY_BLOCK = {}
end

-- explicit seat switch / take the driver's seat / get off someone's back
function darsSeatKey(player)
  local p = tonumber(player) or 0
  local veh = darsPlayerVeh(p)
  if not veh then return false end
  local vid = veh:getId()
  local model = darsModelOfVid(vid)
  if model == 'unicycle' then
    local owner = DARS_WALK_OWNER and DARS_WALK_OWNER[vid]
    if owner and owner ~= p then
      if darsSeatDismount(p) then
        if ui_message then pcall(ui_message, 'DARS: off his back', 2, 'driverArms') end
        return true
      end
      return false
    end
    return false
  end
  local uses = darsUsesGameSeats(vid)
  local cfg_ = darsSeatCfgForVeh(vid, p)
  local custom = cfg_ and cfg_.seatCustom == true
  if uses and not custom then
    local so = gameplay_seatOccupants
    if so and so.switchSeat then
      local ok, moved = pcall(so.switchSeat, p, 1)
      if ok and moved then return true end
    end
    return false
  end
  return darsSeatToggleDriver(vid, p)
end
M.seatKey = function(player)
  local p = tonumber(player) or 0
  local veh = darsPlayerVeh(p)
  if not veh then return false end
  local vid = veh:getId()
  if darsModelOfVid(vid) == 'unicycle' then
    local owner = DARS_WALK_OWNER and DARS_WALK_OWNER[vid]
    if owner and owner ~= p then
      if darsSeatDismount(p) then
        if ui_message then pcall(ui_message, 'DARS: off his back', 2, 'driverArms') end
        return true
      end
      return false
    end
    -- the carrier: put the carried player back down (if he is carrying someone)
    local carried = darsCarryRiderOf(vid)
    if carried then
      if darsSeatDismount(carried) then
        if ui_message then pcall(ui_message, 'DARS: put him down', 2, 'driverArms') end
        return true
      end
      return false
    end
    -- on foot near another player on foot: carry him on the walker's back / shoulders
    local victim = darsNearOnFootPlayer(p, 2.6)
    if victim then
      if darsSeatPickUp(p, victim) then
        if ui_message then pcall(ui_message, 'DARS: picked him up', 2, 'driverArms') end
        return true
      end
      return false
    end
    return false
  end
  return darsSeatKey(p)
end

-- ---------------------------------------------------------------------------------------------------------------
-- CARRYING SOMEONE ON THE WALKER (the unicycle's passenger place)
-- ---------------------------------------------------------------------------------------------------------------
local function walkingWalker(player)
  local u = darsPlayerUnicycle and darsPlayerUnicycle(player)
  if not u then return nil end
  local w = walkers and walkers[u:getId()]
  if w and w.bot and w.refPos then return w, u end
  return nil, u
end
-- put a player on another player's walker (the carry place)
function darsSeatMount(rider, uni, seatId)
  rider = tonumber(rider)
  if not (rider and uni) then return false end
  local vid = uni:getId()
  if be:getPlayerVehicleID(rider) == vid then return true end
  DARS_WALK_OWNER = DARS_WALK_OWNER or {}
  if DARS_WALK_OWNER[vid] == nil then
    for _, q in ipairs(darsPlayers()) do
      local u = darsPlayerUnicycle(q)
      if u and u:getId() == vid and darsPlayerVid(q) == vid then DARS_WALK_OWNER[vid] = q; break end
    end
  end
  local ok = pcall(function()
    if gameplay_walk and gameplay_walk.getInVehicle then gameplay_walk.getInVehicle(uni, rider) else be:enterVehicle(rider, uni) end
  end)
  if not ok or be:getPlayerVehicleID(rider) ~= vid then return false end
  local so = gameplay_seatOccupants
  if so and so.setPlayerPermissionMode then pcall(so.setPlayerPermissionMode, rider, 'passenger') end
  if darsCarryInputTick then pcall(darsCarryInputTick) end
  return true
end
-- take a rider off another player's walker: back on his own walking character beside it
function darsSeatDismount(rider)
  rider = tonumber(rider)
  if not rider then return false end
  local veh = darsPlayerVeh(rider)
  if not veh then return false end
  local vid = veh:getId()
  if darsModelOfVid(vid) ~= 'unicycle' then return false end
  DARS_WALK_OWNER = DARS_WALK_OWNER or {}
  local owner = DARS_WALK_OWNER[vid]
  if owner == nil or owner == rider then return false end
  local vp = vec3(veh:getPositionXYZ())
  local pos = vp + vec3(0.9, 0, 0.3)
  local vis
  pcall(function()
    local d = vec3(veh:getDirectionVector())
    local side = vec3(-d.y, d.x, 0)
    if side:length() > 1e-3 then side = side:normalized() end
    pos = vp + d * 0.2 + side * 0.85 + vec3(0, 0, 0.35)
  end)
  local own
  local ownId = gameplay_walk and gameplay_walk.getStoredUnicycleId and gameplay_walk.getStoredUnicycleId(rider)
  if ownId and ownId ~= vid then
    local o = getObjectByID(ownId)
    if o and o:getId() ~= vid then own = o end
  end
  if own then
    pcall(function() own:setActive(1) end)
    pcall(function() spawn.safeTeleport(own, pos, nil, nil, vis, false) end)
    own.playerUsable = false
  else
    local config = { model = 'unicycle', format = 2, parts = { unicycle_meshes = 'unicycle_driverArms' } }
    if carWalkerVars then pcall(carWalkerVars, config) end
    if gearToConfig then pcall(gearToConfig, config) end
    local opts = { config = config, pos = pos, visibilityPoint = vis, removeTraffic = false, canSpawnAnotherVehicleCheck = false }
    if carWalkerPaints then pcall(carWalkerPaints, opts) end
    local okS, uni = pcall(function() return extensions.core_vehicles.spawnNewVehicle('unicycle', opts) end)
    own = okS and uni or nil
    if own then own.playerUsable = false end
  end
  if not own then return false end
  local ok = pcall(function() be:enterVehicle(rider, own) end)
  if not ok or be:getPlayerVehicleID(rider) ~= own:getId() then return false end
  DARS_WALK_OWNER[own:getId()] = rider
  if darsCarryInputTick then pcall(darsCarryInputTick) end
  return true
end
-- nearest other player on foot (not already carried) within r of player's walker
function darsNearOnFootPlayer(player, r)
  player = tonumber(player) or 0
  local own = darsPlayerUnicycle(player)
  if not own or darsPlayerIsRider(player) then return nil end
  local p0 = vec3(own:getPositionXYZ())
  local best, bd
  for _, q in ipairs(darsPlayers()) do
    if q ~= player and not darsPlayerIsRider(q) then
      local u = darsPlayerUnicycle(q)
      if u and u:getId() ~= own:getId() then
        local d = (vec3(u:getPositionXYZ()) - p0):length()
        if d <= (r or 2.6) and (not bd or d < bd) then best, bd = q, d end
      end
    end
  end
  return best, bd
end
function darsSeatPickUp(carrier, victim)
  carrier, victim = tonumber(carrier), tonumber(victim)
  if not (carrier and victim) or carrier == victim then return false end
  local w, own = walkingWalker(carrier)
  if not (w and own) then return false end
  local vuni = darsPlayerUnicycle(victim)
  if not vuni or vuni:getId() == own:getId() then return false end
  DARS_WALK_OWNER = DARS_WALK_OWNER or {}
  local vown = DARS_WALK_OWNER[vuni:getId()]
  if vown ~= nil and vown ~= victim then return false end
  if darsPlayerIsRider(victim) then return false end
  local p0 = vec3(own:getPositionXYZ())
  if (vec3(vuni:getPositionXYZ()) - p0):length() > 3.0 then return false end
  DARS_WALK_OWNER[own:getId()] = carrier
  if not darsSeatMount(victim, own, PAX_CARRY_SEAT) then return false end
  DARS_WALK_OWNER[own:getId()] = carrier
  return true
end

-- ---------------------------------------------------------------------------------------------------------------
-- UI: per-car seat editing (the Seats page of the DARS pause menu; saved with the car's config)
-- ---------------------------------------------------------------------------------------------------------------
function darsSeatUIModel()
  local m = state and state.model
  if m and m ~= '' then return m end
  local vid = state and state.vid
  if not vid and darsPlayerVid then vid = darsPlayerVid(0) end
  return vid and darsModelOfVid(vid) or nil
end
local function uiApplySeats()
  local model = darsSeatUIModel()
  if model then darsSeatApplyToModel(model, cfg.seatCustom, cfg.seatList) end
end
local function uiNormalizeList()
  if type(cfg.seatList) ~= 'table' then cfg.seatList = {} end
  local out = {}
  for _, s in ipairs(cfg.seatList) do
    local v = seatXYZ(s)
    if v then out[#out + 1] = { v.x, v.y, v.z } end
  end
  cfg.seatList = out
  return out
end
function darsBuiltinSeatLocals(vid, player)
  local model = vid and darsModelOfVid(vid) or nil
  local out = {}
  if model == 'unicycle' then
    out[1] = { DARS_CARRY_EYE[1], DARS_CARRY_EYE[2], DARS_CARRY_EYE[3] }
    return out
  end
  if vid and not darsUsesGameSeats(vid) then
    local cl = darsDriverCamLocal(vid, player)
    if not cl then cl = vec3(0, 0.2, 1.0) end
    for slot = 1, DARS_SEAT_DEFAULT_REAR do
      local l = paxFakeLocal(cl, darsFakeSeatForSlot(slot))
      out[#out + 1] = { l.x, l.y, l.z }
    end
  end
  return out
end
function darsSeatUIBuiltin()
  local model = darsSeatUIModel()
  if model == 'unicycle' then return { { DARS_CARRY_EYE[1], DARS_CARRY_EYE[2], DARS_CARRY_EYE[3] } } end
  local vid = state and state.vid
  if vid and darsModelOfVid(vid) == model then
    return darsBuiltinSeatLocals(vid, state.player or 0)
  end
  return {}
end
function darsSeatApplyToModel(model, custom, list)
  if not model then return end
  local snap = cfgDeep and cfgDeep(list or {}) or list
  local seen = {}
  local function apply(cfg_)
    if not cfg_ or seen[cfg_] then return end
    seen[cfg_] = true
    cfg_.seatCustom = custom == true
    cfg_.seatList = cfgDeep and cfgDeep(snap) or snap
  end
  if state and state.model == model then apply(cfg) end
  for _, c in pairs(ctxs or {}) do if c.cfg and c.state and c.state.model == model then apply(c.cfg) end end
  for _, c in pairs(paxCtxs or {}) do if c.cfg and c.state and c.state.model == model then apply(c.cfg) end end
  for _, c in pairs(playerCtxs or {}) do if c.cfg and c.state and c.state.model == model then apply(c.cfg) end end
end
function M.uiSeatCustomise()
  if cfg.seatCustom == true then return end
  local b = darsSeatUIBuiltin()
  if #b == 0 then
    local cl = (state and state.vid) and darsDriverCamLocal(state.vid, state.player or 0) or nil
    local cx, cy, cz = -0.35, 0.15, 0.95
    if cl then cx, cy, cz = -cl.x, cl.y + 0.9, cl.z end
    b = { { cx, cy, cz } }
  end
  cfg.seatList = cfgDeep(b)
  cfg.seatCustom = true
  uiApplySeats()
end
function M.uiSeatAuto()
  cfg.seatCustom = false
  cfg.seatList = {}
  uiApplySeats()
end
function M.uiSeatAdd()
  if cfg.seatCustom ~= true then M.uiSeatCustomise() end
  local l = uiNormalizeList()
  local last = l[#l]
  if last then
    local y = tonumber(last[2]) or 0.5
    l[#l + 1] = { tonumber(last[1]) or 0, y + 0.9, tonumber(last[3]) or 1.0 }
  else
    l[1] = { 0, 0.9, 1.0 }
  end
  uiApplySeats()
end
function M.uiSeatRemove(i)
  i = tonumber(i)
  if not i then return end
  if cfg.seatCustom ~= true then M.uiSeatCustomise() end
  local l = uiNormalizeList()
  if l[i] then table.remove(l, i) end
  uiApplySeats()
end
-- axis: 1 x (left + / right -), 2 y (back +), 3 z (up +)
function M.uiSeatSet(i, axis, value)
  i, axis, value = tonumber(i), tonumber(axis), tonumber(value)
  if not (i and axis and value) then return end
  if cfg.seatCustom ~= true then M.uiSeatCustomise() end
  local l = uiNormalizeList()
  local s = l[i]
  if not s then return end
  value = math.max(-20, math.min(20, value))
  s[axis] = floor(value * 1000 + 0.5) / 1000
  uiApplySeats()
end
function M.uiSeatAction(cmd)
  cmd = tostring(cmd or '')
  if cmd == 'customise' or cmd == 'seatCustomise' then M.uiSeatCustomise(); return true
  elseif cmd == 'auto' or cmd == 'seatAuto' then M.uiSeatAuto(); return true
  elseif cmd == 'add' or cmd == 'seatAdd' then M.uiSeatAdd(); return true
  elseif cmd:sub(1, 10) == 'seatRemove' then
    local i = tonumber(cmd:match(':(%d+)$')); if i then M.uiSeatRemove(i) end; return true
  elseif cmd:sub(1, 8) == 'seatSet:' or cmd:sub(1, 4) == 'set:' then
    local body = cmd:match('^seat[^:]*:(.+)$') or cmd:match('^set:(.+)$')
    local i, axis, val = body and body:match('^(%d+):(%d+):(.+)$')
    if i then M.uiSeatSet(tonumber(i), tonumber(axis), tonumber(val)); return true end
  elseif cmd:sub(1, 7) == 'remove:' then
    M.uiSeatRemove(tonumber(cmd:match(':(%d+)$'))); return true
  end
  return false
end
function darsSeatUIInfo()
  local custom = cfg.seatCustom == true
  local list = {}
  if custom and type(cfg.seatList) == 'table' then
    for i, s in ipairs(cfg.seatList) do
      local v = seatXYZ(s)
      if v then list[i] = { v.x, v.y, v.z } end
    end
  end
  local model = darsSeatUIModel()
  local builtin = darsSeatUIBuiltin()
  local desc
  local vid = state and state.vid
  if model == 'unicycle' then desc = 'the walker: 1 place on his back (dars_carry) for carrying another player'
  elseif vid and darsModelOfVid(vid) == model and darsUsesGameSeats(vid) and not custom then
    desc = "the game's own seats of this car (customise for DARS passenger places)"
  else
    desc = string.format('%d automatic passenger places behind / across the driver', DARS_SEAT_DEFAULT_REAR)
  end
  return { custom = custom, list = list, builtin = builtin, builtinDesc = desc,
           model = model or '', id = (state and state.configName) or '',
           canEdit = (state and (state.ok == true or state.model == 'unicycle')) or false,
           count = #list }
end

-- unloaded / mission ended while someone is carried: the rider's vehicle input must be unmasked again
do
  local prevUnload, prevEnd = M.onExtensionUnloaded, M.onClientEndMission
  M.onExtensionUnloaded = function(...)
    pcall(darsCarryInputClear)
    if prevUnload then return prevUnload(...) end
  end
  M.onClientEndMission = function(...)
    pcall(darsCarryInputClear)
    if prevEnd then return prevEnd(...) end
  end
end
