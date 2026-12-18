-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-------------------------------------------------------------------------------
-- Getting into and out of a car (on foot, the walking character): the game's walking-mode key
-- (toggleWalkingMode) taken over while the driver character is used.
--   out: at parking speed - the game puts the walker by the door as always, and the character
--        plays Exiting Car from the seat: hand to the inside handle, the car's real door unlatched
--        (its advancedCouplerControl - the game's own door latch, open push and all), out, turns,
--        pushes the door shut (latched again), walks on
--   in:  near a car (within CAR_WALK_R): he walks to the driver's door by himself, then Entering
--        Car - the outside handle (door opens), in, sits, pulls the door shut, hands to the wheel -
--        and you're in the car
-- The clips (baked 'cexit' / 'center') carry the hips from the seat (x left, y back, z up from the
-- ground outside), its height warped to the car's real seat; right-hand drive: mirrored. Anything
-- missing (no seat known, no driver character, the car moving) - the game's own instant swap.
-------------------------------------------------------------------------------
local abs, min, max, sqrt, floor = math.abs, math.min, math.max, math.sqrt, math.floor
local atan2 = math.atan2 or function(y, x) return math.atan(y, x) end
local UPV = vec3(0, 0, 1)

-- getting in / out: walking to the door, the door, climbing in / out (on) - or the game's own instant swap (off).
-- Experimental: on unless switched off in the DARS menu (On foot: "Walk to the door and climb in") - kept in its own file.
-- Any seat: the driver's, or one an add-on picks (carEnterSeatFor - a taxi's back seat), through the door nearest it
CAR_ANIM = true                          -- (on unless switched off in the menu)
CAR_ANIM_FILE = SETTINGS_DIR .. 'carAnim.json'
pcall(function()
  local d = jsonReadFile and jsonReadFile(CAR_ANIM_FILE)
  if type(d) == 'table' and d.on == false then CAR_ANIM = false end
end)
function carAnimSet(on)
  on = (on == true or on == 'true' or on == 1)
  CAR_ANIM = on
  if jsonWriteFile then pcall(jsonWriteFile, CAR_ANIM_FILE, { on = on }, true) end
  -- (off: the walking-mode key handed back - the game's own swap; our wrapper, if another mod's sits over it, passes on)
  if not on and gameplay_walk and gameplay_walk._daOrig then
    if gameplay_walk.toggleWalkingMode == gameplay_walk._daWrap then gameplay_walk.toggleWalkingMode = gameplay_walk._daOrig end
    gameplay_walk._daOrig, gameplay_walk._daWrap = nil, nil
  end
end
CAR_WALK_R = 7.0                         -- getting in from this far (m, to the car's box): he walks to the door himself
CAR_WALK_TIMEOUT = 8.0                   -- ... giving up after this long (s)
CAR_PARK_V = 1.7                         -- the car at most this fast (m/s) to get out / in
CAR_SEAT_EST = vec3(0, 0.12, -0.62)      -- no seat known yet (never driven): the hips from the driver camera (car frame: x left, y back, z up)
CAR_LOG = false
-- the hand on the door through each clip (frames): in from, held from, let go from, gone by; on the
-- door this far from the latch toward the hinge, out from its face (- inside), up (m)
CAR_HAND = {
  exit  = { { 6, 14, 40, 50, 'in', 0, 'pull' },             -- (the inside handle, then pushing it open)
            { 106, 114, 128, 138, 'out', 0.05, 'push' } },   -- (pushing it shut from outside)
  enter = { { 14, 22, 44, 54, 'out', 0, 'pull' },            -- (the outside handle, pulling it open - held till it's open)
            { 114, 122, 134, 144, 'in', 0, 'push' } },       -- (pulling it shut from inside)
}
CAR_DOOR_SWING = { exit = { 16, 46, 110, 128 }, enter = { 27, 44, 120, 138 } }   -- (frames: opening from / open by, shutting from / shut by)
CAR_PALM = 0.05                          -- the wrist this far off the door's face (the palm's thickness)
CAR_DOOR_THICK = 0.11                    -- the door's thickness (m): the outside handle / outer skin this far out from the inside handle
CAR_DOOR_HAND_M = 0.04                   -- a hand kept this far off the door's face (its wrist - m) ...
CAR_DOOR_FING_M = 0.015                  -- ... its fingertips this far
CAR_FACE_TOL = 0.04                      -- the door's real face (its mesh) taken only this near the handle's own place (m)
CAR_FOOT_OUT = 0.45                      -- a foot this far out from the seat (m) is outside the car: kept on the ground

local function smooth01(t) t = t < 0 and 0 or (t > 1 and 1 or t); return t * t * (3 - 2 * t) end
local function rootAtC(clip, f)
  local r = clip.root
  local n = #r
  local i0 = floor(f); local t = f - i0
  local a = r[min(n, max(1, i0 + 1))]; local b = r[min(n, max(1, i0 + 2))]
  return vec3(a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t)
end

-- the car's frame (its reference nodes) and the driver's seat: hips (world), forward / left (level),
-- right-hand drive, and the ground outside the driver's door
local function carHasLocalPlayer(vid, exceptPlayer)
  for _, q in ipairs(darsPlayers()) do
    if q ~= exceptPlayer and darsPlayerVid(q) == vid then return true end
  end
  return false
end
-- (an AI / traffic driver, or the game's own figure in the driver's seat - a local player sitting there is not this:
-- another player joins him in a free seat, see carChooseSeat)
function carHasDriver(veh)
  local vid = veh:getId()
  local c = ctxs and ctxs[vid]
  if c and c.shown and c.state and c.state.isAI then return true end
  local tr = gameplay_traffic
  local okT, d = pcall(function() return tr and tr.getTrafficData and tr.getTrafficData() end)
  if okT and type(d) == 'table' and d[vid] then return true end
  local so = gameplay_seatOccupants
  if so and so.getSeats then
    local okS, seats = pcall(so.getSeats, vid)
    for _, st in ipairs(okS and type(seats) == 'table' and seats or {}) do
      if st.isDriver and st.player == nil and (st.occupied or st.occupantType == 'dummy') then return true end
    end
  end
  if driverSeatTaken and driverSeatTaken(vid) and not carHasLocalPlayer(vid) then return true end
  return false
end
-- TEMPORARY (taxi checks): each get in / out told in the log as a warning - the car, the seat, the door side and why
CAR_DIAG = false                         -- (the "Car check" lines to the log - off)
function carDiag(msg) if CAR_DIAG then log('W', logTag, 'Car check: ' .. msg) end end
function carDiagCar(veh)
  local vid = veh:getId()
  local okC, cf = pcall(function() local d = core_vehicle_manager.getVehicleData(vid); return d and d.config and d.config.partConfigFilename end)
  local so = gameplay_seatOccupants
  local okS, seats = pcall(function() return so and so.getSeats and so.getSeats(vid) end)
  local ss = {}
  for _, st in ipairs(okS and type(seats) == 'table' and seats or {}) do
    ss[#ss + 1] = tostring(st.seatId) .. (st.isDriver and '(driver)' or '') .. (st.occupantType and ('=' .. st.occupantType) or '')
  end
  local br = rawget(_G, 'darsRlsBridge')
  local hired = br and br.isHired and br.isHired(vid)
  return string.format('%s [%s] seats {%s} hired %s', tostring(veh:getJBeamFilename()), tostring(okC and cf or '?'),
    table.concat(ss, ' '), tostring(hired))
end
function carDiagS(S)
  if not S then return 'no seat worked out' end
  local h = S.hipL
  return string.format('seat %s, %s door (from %s), seat at x %.2f y %.2f', tostring(S.seatId or 'driver'), S.mir and 'right' or 'left',
    tostring(S.sideSrc), h and h.x or 0, h and h.y or 0)
end
-- a seat's camera's name, as the game lists the seat
function carSeatCamName(vid, seatId)
  local so = gameplay_seatOccupants
  local okS, seats = pcall(function() return so and so.getSeats and so.getSeats(vid) end)
  for _, st in ipairs(okS and type(seats) == 'table' and seats or {}) do
    if st.seatId == seatId then return st.cameraName end
  end
end
-- which side a seat's door is (1 left, -1 right; car frame x left), as the game gets you out of it: its exit node's
-- side, else its exit side, else the seat's name (..L / ..R); nil: not known
CAR_SEAT_SIDE_MIN = 0.15                 -- (m: a seat camera nearer the middle than this - put out to that side ...)
CAR_SEAT_SIDE_X = 0.4                    -- (... this far)
function carSeatSide(veh, vid, seatId, ref, L)
  local vd = core_vehicle_manager and core_vehicle_manager.getVehicleData(vid)
  local vdata = vd and vd.vdata
  local slot = vdata and vdata.occupantSlotsById and vdata.occupantSlotsById[seatId]
  if slot and slot.exitNode ~= nil and vdata.nodes then
    local nr = tonumber(slot.exitNode)
    for nid, n in pairs(vdata.nodes) do
      if n.name == slot.exitNode or (nr and n.cid == nr) then
        local p = vec3(veh:getPositionXYZ()) + vec3(veh:getNodePositionXYZ(n.cid or nid))
        local x = (p - ref):dot(L)
        if abs(x) > 0.05 then return (x > 0 and 1 or -1), 'its exit point' end
        break
      end
    end
  end
  local es = slot and type(slot.exitSide) == 'string' and slot.exitSide:lower() or nil
  if es == 'left' or es == 'l' then return 1, 'its exit side' end
  if es == 'right' or es == 'r' then return -1, 'its exit side' end
  local sid = tostring(seatId or '')
  if sid:match('[Rr]$') then return -1, 'its name' end
  if sid:match('[Ll]$') then return 1, 'its name' end
  return nil
end
function carSeatW(veh, seatId, player)
  local pl = tonumber(player) or 0
  local ctxId = darsPlayerCtxId(pl)
  local vid = veh:getId()
  local vd = core_vehicle_manager and core_vehicle_manager.getVehicleData(vid)
  local rn = vd and vd.vdata and vd.vdata.refNodes and vd.vdata.refNodes[0]
  if not rn then return nil end
  local vp = vec3(veh:getPositionXYZ())
  local ref = vp + vec3(veh:getNodePositionXYZ(rn.ref))
  local left = vp + vec3(veh:getNodePositionXYZ(rn.left))
  local back = vp + vec3(veh:getNodePositionXYZ(rn.back))
  local L, B, U = basisFrom(ref, left, back)
  local camId, rhd, rhdDoor = core_camera.getDriverData(veh, ctxId)
  local cs = SHARED.carSeat and SHARED.carSeat[vid]
  local hipL, mir, sideSrc
  -- (another seat than the driver's - a taxi's back seat: from that seat's own camera (its name as the game lists the
  -- seat - not always 'occupant.<seat>'); its door the side the game gets you out of it, else the camera's side)
  local pNode = seatId and passengerCamOf and passengerCamOf(vid, seatId, carSeatCamName(vid, seatId), pl)
  if seatId and not pNode and darsIsFakeSeat(seatId) then pNode = rn.ref end
  if seatId and not pNode then return nil end
  if pNode then
    local e = vp + vec3(veh:getNodePositionXYZ(pNode)) - ref
    hipL = vec3(e:dot(L), e:dot(B), e:dot(U)) + CAR_SEAT_EST
    if darsIsFakeSeat(seatId) then hipL = paxFakeLocal(hipL, seatId) end   -- (made up seat - 39_occupant)
    local sd, src = carSeatSide(veh, vid, seatId, ref, L)
    if sd then
      if hipL.x * sd < CAR_SEAT_SIDE_MIN then hipL.x = sd * CAR_SEAT_SIDE_X end   -- (a camera in the middle: the seat put that side)
    else sd, src = (hipL.x < 0 and -1 or 1), 'its camera' end
    sideSrc = src
    mir = sd < 0                                                     -- (x left: a seat right of the middle - the right door)
    camId, rhdDoor = pNode, nil
  elseif cs then hipL, mir = cs.hip, cs.mir
  else
    if not camId then return nil end
    local e = vp + vec3(veh:getNodePositionXYZ(camId)) - ref
    hipL = vec3(e:dot(L), e:dot(B), e:dot(U)) + CAR_SEAT_EST
    mir = rhd and true or false
  end
  if rhdDoor ~= nil then mir = rhdDoor and true or false end
  local hips = ref + L * hipL.x + B * hipL.y + U * hipL.z
  local F = vec3(-B.x, -B.y, 0)
  if F:length() < 1e-3 then return nil end
  F = F:normalized()
  local Lh = UPV:cross(F)
  local side = mir and (Lh * -1) or Lh
  -- (the ground outside the door: a ray down a step out from the seat)
  local o = hips + side * 1.5 + UPV * 1.5
  local okR, t = pcall(castRayStatic, o, UPV * -1, 6)
  local gz = (okR and type(t) == 'number' and t < 5.99) and (o.z - t) or (hips.z - 0.55)
  local cam
  if camId then cam = vp + vec3(veh:getNodePositionXYZ(camId)) end
  return { vid = vid, hips = hips, F = F, L = Lh, side = side, mir = mir, ground = gz, cam = cam, seatId = seatId,
           hipL = hipL, sideSrc = sideSrc or (seatId and '?' or 'driver') }
end
-- a clip vector (x left, y back, z up) at the seat -> world
local function seatW(S, r) return S.L * (S.mir and -r.x or r.x) - S.F * r.y + UPV * r.z end

-- the car's driver door, worked on the car's side (driverArmsSender carDoor*): found (the latch
-- nearest where it should be), swung open and held, swung shut and latched. Where its latch is
-- comes back each frame (CAR_DOOR[vid]: p now, p0 shut) - the hands go to it, the clip is lined up
-- with it
CAR_DOOR_LEN = 1.05                      -- the door's length, latch to hinge (m; about - it only aims the pull)
CAR_DOOR_ANG = 62                        -- opened this far (deg)
CAR_DOOR = {}
local function carCmd(vid, cmd)
  pcall(function()
    local veh = scenetree.findObjectById(vid)
    veh:queueLuaCommand('local s = extensions.driverArmsSender; if s then ' .. cmd .. ' end')
  end)
end
-- the car's own action for this door (what clicking its handle runs), from its cabin triggers:
-- the door action whose trigger is nearest the driver's door
local function carDoorCode(S)
  local vmd = core_vehicle_manager and core_vehicle_manager.getVehicleData(S.vid)
  local vd = vmd and vmd.vdata
  if not (vd and vd.triggerEventLinksDict and actionDef) then return nil end
  local vo = getObjectByID and getObjectByID(S.vid)
  local guess = S.hips + S.side * 0.75
  local best, bd, bname, btrig
  local cands = {}
  for t, perAction in pairs(vd.triggerEventLinksDict) do
    for _, links in pairs(type(perAction) == 'table' and perAction or {}) do
      for _, lnk in pairs(type(links) == 'table' and links or {}) do
        if type(lnk) == 'table' then
          local okD, def, plain = pcall(actionDef, vd, lnk)
          local pl = tostring(plain or ''):lower()
          if okD and def and type(def.onDown) == 'string' and pl:find('door', 1, true) and not pl:find('lock', 1, true)
             and (def.ctx == nil or def.ctx == 'vlua') then
            local tr = vo and vo.getTrigger and vo:getTrigger(t)
            local c = tr and tr:getCenter()
            if c then
              local cv = vec3(c.x, c.y, c.z)
              local d = (cv - guess):length()
              cands[#cands + 1] = { code = def.onDown, trig = t, out = (cv - S.hips):dot(S.side), d = d }
              if not bd or d < bd then best, bd, bname, btrig = def.onDown, d, plain, t end
            end
          end
        end
      end
    end
  end
  if best and bd < 1.6 then
    -- (that action's handles: the one furthest out - outside - and furthest in - inside; most cars
    -- have both, some only one)
    local tin, tout
    for _, c in ipairs(cands) do
      if c.code == best and c.d < 1.8 then
        if not tin or c.out < tin.out then tin = c end
        if not tout or c.out > tout.out then tout = c end
      end
    end
    return best, bname, btrig, tin and tin.trig, tout and tout.trig
  end
  return nil
end
-- the door handle's trigger (the one you click): where it is now (world) - it rides on the door
function carTrigW(S, trig)
  trig = trig or (S and S.doorTrig)
  if not (S and trig) then return nil end
  local okT, c = pcall(function()
    local vo = getObjectByID(S.vid)
    local tr = vo and vo.getTrigger and vo:getTrigger(trig)
    return tr and tr:getCenter()
  end)
  if okT and c then return vec3(c.x, c.y, c.z) end
  return nil
end
function carDoorBegin(S, kind)
  CAR_DOOR[S.vid] = nil
  local okC, code, nm, trig, tin, tout = pcall(carDoorCode, S)
  S.doorCode = okC and code or nil
  S.trigIn, S.trigOut = okC and (tin or trig) or nil, okC and (tout or trig) or nil
  S.twoTrigs = S.trigIn ~= nil and S.trigIn ~= S.trigOut
  -- (the handle he goes to: getting out - the inside one, getting in - the outside one)
  S.doorTrig = (kind == 'enter') and S.trigOut or S.trigIn
  S.trig0 = carTrigW(S)                                             -- (the handle as it is now, shut)
  if CAR_LOG then log('I', logTag, S.doorCode and string.format('Car: the door works by its action %s (%s)', tostring(nm),
    S.twoTrigs and 'inside and outside handles' or 'one handle') or 'Car: no door action found - its latch toggled instead') end
  local p = S.hips + S.side * 0.8 - S.F * 0.2
  carCmd(S.vid, string.format('if s.carDoorBegin then s.carDoorBegin(%.3f, %.3f, %.3f, %.4f, %.4f, %.4f, %.4f, %.2f, %.0f) end',
    p.x, p.y, p.z, S.F.x, S.F.y, S.side.x, S.side.y, CAR_DOOR_LEN, CAR_DOOR_ANG))
end
function carDoorMode(S, mode)
  carCmd(S.vid, string.format("if s.carDoorSet then s.carDoorSet('%s', %s) end", mode, S.doorCode and string.format('%q', S.doorCode) or 'nil'))
end
function carDoor(S, open) carDoorMode(S, open and 'open' or 'close') end
M.onCarDoor = function(vid, ok, x, y, z, x0, y0, z0)
  if not ok then CAR_DOOR[vid] = { none = true }; return end
  CAR_DOOR[vid] = { p = vec3(x, y, z), p0 = vec3(x0, y0, z0), t = os.clock() }
end
-- the clip lined up with the real door, front to back: where its hand takes the handle against
-- where this door's handle is (the latch, a little toward the hinge)
local CLIP_HANDLE_FWD = { exit = 0.13, enter = 0.02 }   -- (the clips' handles, ahead of the seat's hips - read off them)
local function carShift(S, kind)
  local D = CAR_DOOR[S.vid]
  local handle
  if S.trig0 then handle = S.trig0                                  -- (the handle's own trigger: exactly where it is)
  elseif D and D.p0 then handle = D.p0 + S.F * (kind == 'exit' and 0.30 or 0.12)
  else return S.shift or 0 end
  S.shiftDoor = true
  local real = (handle - S.hips):dot(S.F)
  local sh = clampN(real - CLIP_HANDLE_FWD[kind], -0.5, 0.5)
  if CAR_LOG and S.shiftLogged ~= kind then
    S.shiftLogged = kind
    log('I', logTag, string.format('Car: lined up with the door - %+.2f m along the car (its handle %.2f m out from the seat, %s)', sh, (handle - S.hips):dot(S.side), S.trig0 and 'its trigger' or 'from the latch'))
  end
  return sh
end

-- the walking-mode key taken over (once): ours first, the game's if we don't take it
function carHookWalk()
  pcall(carHookSpawn)
  if not (CAR_ANIM and gameplay_walk and type(gameplay_walk.toggleWalkingMode) == 'function') then return end
  if gameplay_walk._daOrig then return end
  local orig = gameplay_walk.toggleWalkingMode
  gameplay_walk._daOrig = orig
  local wrap
  wrap = function(player, ...)
    -- (taken off - switched off, or another mod's wrapper sat over ours: passed straight on)
    if gameplay_walk._daWrap ~= wrap then return orig(player, ...) end
    local okT, took = pcall(carToggle, tonumber(player) or 0)
    if not okT and CAR_LOG then log('W', logTag, 'Car in / out: ' .. tostring(took)) end
    if okT and took then return end
    return orig(player, ...)
  end
  gameplay_walk._daWrap = wrap
  gameplay_walk.toggleWalkingMode = wrap
end
-- (getting out: the walker spawned as the driver character - our config, Visual Meshes = Driver -
-- whenever the game spawns one without asking for a config of its own; cfg.walkAsDriver)
CAR_DRIVER_PC = 'vehicles/unicycle/driverArms.pc'
function carHookSpawn()
  local cv = extensions and extensions.core_vehicles
  if not (cv and type(cv.spawnNewVehicle) == 'function') or cv._daOrigSpawn then return end
  local orig = cv.spawnNewVehicle
  cv._daOrigSpawn = orig
  cv.spawnNewVehicle = function(model, opts, ...)
    if model == 'unicycle' and cfg and cfg.walkAsDriver ~= false and cfg.enabled ~= false then
      opts = opts or {}
      -- (the game's walking mode passes config = false outside career: 'none asked for' too)
      if not opts.config or opts.config == '' then
        opts.config = { model = 'unicycle', format = 2, parts = { unicycle_meshes = 'unicycle_driverArms' } }
        carWalkerVars(opts.config)
        if gearToConfig then pcall(gearToConfig, opts.config) end
        carWalkerPaints(opts)
        if CAR_LOG then log('I', logTag, 'Walker: spawned as the driver character') end
      elseif type(opts.config) == 'table' then
        -- (0.40: the game's walking mode asks for its own character by parts - Visual Meshes = "Player
        -- Character" (or the snowman, or none said): ours put in that slot instead, the rest left as asked)
        local parts = opts.config.parts
        local vm = type(parts) == 'table' and parts.unicycle_meshes or nil
        if vm == nil or vm == 'unicycle_character' or vm == 'unicycle_snowman' then
          local c = deepcopy(opts.config)
          c.parts = c.parts or {}
          c.parts.unicycle_meshes = 'unicycle_driverArms'
          carWalkerVars(c)
          if gearToConfig then pcall(gearToConfig, c) end
          opts.config = c
          carWalkerPaints(opts)
          if CAR_LOG then log('I', logTag, 'Walker: spawned as the driver character (in place of the game\'s ' .. tostring(vm or 'default') .. ')') end
        end
      end
    end
    return orig(model, opts, ...)
  end
  if CAR_LOG then log('I', logTag, 'Walker: new walkers spawn as the driver character (Walk as the driver: on)') end
end
-- (0.40: the game's walking controller brakes anything faster than its walk key asks for, and asks for 5 m/s
-- at most - our run is 5.85, a slide 8. With our own drive on (cfg.walkDrive), its top speed raised for our walker
-- and its push turned down: driverArmsSender's driveGfx asks it for our model's speed, so it helps, not brakes)
-- (his paints - the three groups' colours: the ones kept from the last walker, else the shipped colour - 12_walker)
function carWalkerPaints(opts)
  if not walkPaintsFor then return end
  local okP, l = pcall(walkPaintsFor)
  if not (okP and l) then return end
  if type(opts.config) == 'table' and opts.config.paints == nil then opts.config.paints = l end
  if opts.paint == nil then opts.paint, opts.paint2, opts.paint3 = l[1], l[2], l[3] end
end
CAR_WALKER_VARS = { ['$moveSpeedSprint'] = 12, ['$maxBallTorque'] = 300 }
function carWalkerVars(c)
  if not (cfg and cfg.walkDrive ~= false) then return end
  c.vars = c.vars or {}
  for k, val in pairs(CAR_WALKER_VARS) do if c.vars[k] == nil then c.vars[k] = val end end
end
-- the car's driver's seat in the game's seats (0.40): its id - nil for a car without them
function carDriverSeatId(vid)
  local okS, uses = pcall(function() return gameplay_seatOccupants.usesSeatSystem and gameplay_seatOccupants.usesSeatSystem(vid) end)
  if okS and uses == false then return nil end
  local vd = core_vehicle_manager and core_vehicle_manager.getVehicleData(vid)
  local slots = vd and vd.vdata and vd.vdata.occupantSlotsById
  if not slots then return nil end
  for seatId, slot in pairs(slots) do
    if slot.defaultPermissionMode == 'driver' then return seatId end
  end
  return nil
end
function carUnhookWalk()
  local cv = extensions and extensions.core_vehicles
  if cv and cv._daOrigSpawn then cv.spawnNewVehicle = cv._daOrigSpawn; cv._daOrigSpawn = nil end
  if gameplay_walk and gameplay_walk._daOrig then
    if gameplay_walk.toggleWalkingMode == gameplay_walk._daWrap then gameplay_walk.toggleWalkingMode = gameplay_walk._daOrig end
    gameplay_walk._daOrig, gameplay_walk._daWrap = nil, nil
  end
end

local function vehSpeed(veh)
  local okV, v = pcall(function() return vec3(veh:getVelocity()) end)
  return okV and v and v:length() or 0
end
-- the driver character on foot (the walker as the 'driver' kind), if there is one
local function driverWalker(player)
  local p = tonumber(player) or 0
  local uni = gameplay_walk and gameplay_walk.getCurrentUnicycle and gameplay_walk.getCurrentUnicycle(p)
  if not uni then return nil end
  local w = walkers and walkers[uni:getId()]
  if w and w.bot and w.refPos then return w end
  return nil
end
-- per-player get-out / get-in state (multiseat: every player his own)
CAR_PENDING_BY = CAR_PENDING_BY or {}
CAR_HOLD_BY = CAR_HOLD_BY or {}
function carPendingOf(player)
  player = tonumber(player) or 0
  return CAR_PENDING_BY[player]
end
local function setPending(player, v)
  player = tonumber(player) or 0
  CAR_PENDING_BY[player] = v
  if player == 0 then CAR_PENDING = v end
  return v
end
-- the nearest car to him (its box), within r
local function carNear(w, r)
  local best, bd
  for _, veh in ipairs(getAllVehicles and getAllVehicles() or {}) do
    local id = veh:getId()
    if id ~= w.vid and veh:getJBeamFilename() ~= 'unicycle' and veh.playerUsable ~= false and veh:getActive() then
      local okB, d = pcall(function()
        local c = vec3(be:getObjectOOBBCenterXYZ(id))
        local ax = { vec3(be:getObjectOOBBHalfAxisXYZ(id, 0)), vec3(be:getObjectOOBBHalfAxisXYZ(id, 1)), (vec3(be:getObjectOOBBHalfAxisXYZ(id, 2))) }
        local q = w.refPos - c
        local d2 = 0
        for i = 1, 3 do
          local l = ax[i]:length()
          if l > 1e-4 then local e = abs(q:dot(ax[i] * (1 / l))) - l; if e > 0 then d2 = d2 + e * e end end
        end
        return sqrt(d2)
      end)
      if okB and d and d < r and (not bd or d < bd) then best, bd = veh, d end
    end
  end
  return best, bd
end

-- WHICH SEAT a player on foot gets into a car: a free seat - the driver's if it is free, else a free passenger seat;
-- in old cars without a seat system (usesSeatSystem false) DARS's own places: the driver's, or the first free
-- made-up passenger seat (dars_rear, dars_rear2, dars_rear3). opts.eject: the seat of the player to pull out instead
-- (the driver's first, else the first player's passenger seat).
-- Returns seatId (nil = the driver's place of a car without seat ids), targetPlayer (opts.eject), full (no place free).
function carChooseSeat(veh, player, opts)
  local pl = tonumber(player) or 0
  local vid = veh:getId()
  local so = gameplay_seatOccupants
  local wantsEject = opts and opts.eject == true
  if so and so.usesSeatSystem and so.usesSeatSystem(vid) and so.getSeats then
    local okS, seats = pcall(so.getSeats, vid)
    seats = okS and type(seats) == 'table' and seats or {}
    if #seats > 0 then
      local occPlayers, driverFree, paxFree = {}, nil, {}
      for _, st in ipairs(seats) do
        if st.player ~= nil and st.player ~= pl then
          occPlayers[#occPlayers + 1] = st
        elseif st.player == nil and not st.occupied then
          if st.isDriver then driverFree = st else paxFree[#paxFree + 1] = st end
        end
      end
      if wantsEject then
        if #occPlayers > 0 then
          local pick
          for _, st in ipairs(occPlayers) do if st.isDriver then pick = st; break end end
          pick = pick or occPlayers[1]
          return pick.seatId, pick.player, false
        end
        return nil, nil, false
      end
      -- (the driver's seat free: the old driver-seat path - seatId nil, carUpdate asks for the game's driver seat)
      if driverFree then return nil, nil, false end
      if #paxFree > 0 then return paxFree[1].seatId, nil, false end
      return nil, nil, true
    end
  end
  -- seatless / no seats: DARS's virtual places among the players in the car
  local driverP, paxSeats = nil, {}
  for _, q in ipairs(darsPlayers()) do
    if darsPlayerVid(q) == vid then
      local s = passengerSeatOf(vid, q)
      if s == nil then driverP = q else paxSeats[#paxSeats + 1] = { p = q, seat = s } end
    end
  end
  if wantsEject then
    if driverP and driverP ~= pl then return nil, driverP, false end
    for _, e in ipairs(paxSeats) do if e.p ~= pl then return e.seat, e.p, false end end
    return nil, nil, false
  end
  if driverP == nil then return nil, nil, false end          -- (empty car / no driver: he takes the driver's place)
  local used = {}
  for _, e in ipairs(paxSeats) do local sl = darsFakeSlot(e.seat); if sl then used[sl] = true end end
  for slot = 1, 3 do
    if not used[slot] then return darsFakeSeatForSlot(slot), nil, false end
  end
  return nil, nil, true
end

-- pull a player out of the car he sits in by force (as the game's own seat ejection: to walking mode, pushed away
-- from the car)
function darsEjectPlayer(occ, vid)
  occ = tonumber(occ)
  if not (occ and vid) then return false end
  if be:getPlayerVehicleID(occ) ~= vid then return false end
  if CAR_PENDING_BY[occ] then CAR_PENDING_BY[occ] = nil; if occ == 0 then CAR_PENDING = nil end end
  local ok = pcall(function() return gameplay_walk and gameplay_walk.setWalkingMode and gameplay_walk.setWalkingMode(true, nil, nil, true, occ) end)
  if not ok then pcall(function() be:exitVehicle(occ) end) end
  local pv = be:getPlayerVehicle(occ)
  local src = scenetree.findObjectById(vid)
  if pv and src and pv ~= src and pv.applyClusterVelocityScaleAdd then
    pcall(function()
      local direction = pv:getPosition() - src:getPosition()
      direction.z = 0
      if direction:squaredLength() < 1e-6 then direction = src:getDirectionVector() end
      direction = direction:normalized() * 8
      pv:applyClusterVelocityScaleAdd(pv:getRefNodeId(), 1, direction.x, direction.y, 4)
    end)
  end
  return be:getPlayerVehicleID(occ) ~= vid
end

-- the eject key (DARS: pull a player out of a car and take his place - GTA style). player: whose key (multiseat)
function M.ejectKey(player)
  local p = tonumber(player) or 0
  local w = driverWalker(p)
  if not w then return false end
  if w.car then return false end
  if w.climb or w.rag or w.ko or w.jump then return false end
  local veh = carNear(w, CAR_WALK_R)
  if not veh or vehSpeed(veh) > CAR_PARK_V then return false end
  local vid = veh:getId()
  local seatId, target = carChooseSeat(veh, p, { eject = true })
  if not target then return carToggle(p, veh) end           -- (nobody else in it: an ordinary get-in)
  local wasDriver = (seatId == nil)
  if not darsEjectPlayer(target, vid) then return false end
  if wasDriver then
    SEATLESS_DRIVER[vid] = p
    SEATLESS_DRIVER_HOLD = SEATLESS_DRIVER_HOLD or {}
    SEATLESS_DRIVER_HOLD[vid] = os.clock() + 18
  end
  local okT, took = pcall(carToggle, p, veh)
  if not okT then return false end
  if took ~= false then return true end
  -- (no climb animation / no seat data: straight into the freed place through the game's own swap)
  local so = gameplay_seatOccupants
  if seatId and not darsIsFakeSeat(seatId) and so and so.requestEnterSeat then
    local okE, r = pcall(so.requestEnterSeat, vid, seatId, p)
    if okE and r == true then return true end
  end
  pcall(function()
    if gameplay_walk and gameplay_walk.getInVehicle then gameplay_walk.getInVehicle(veh, p) else be:enterVehicle(p, veh) end
  end)
  if darsIsFakeSeat(seatId) and so and so.setPlayerPermissionMode then pcall(so.setPlayerPermissionMode, p, 'passenger') end
  if wasDriver then
    if so and so.setPlayerPermissionMode then pcall(so.setPlayerPermissionMode, p, 'unrestricted') end
    SEATLESS_DRIVER[vid] = p
  end
  return true
end

-- the key: true if we took it (player: whose key - multiseat; targetVeh: the car chosen already - eject)
function carToggle(player, targetVeh)
  local p = tonumber(player) or 0
  if not CAR_ANIM then return false end
  local C = botClips and botClips()
  if not (C and C.cexit and C.center and C.cexit.root and C.center.root) then return false end
  local walking = gameplay_walk.isWalking and gameplay_walk.isWalking(p)
  if not walking then
    -- getting out
    if CAR_PENDING_BY[p] then return true end
    local veh = getPlayerVehicle and getPlayerVehicle(p)
    if not veh or vehSpeed(veh) > CAR_PARK_V then return false end
    local S = carSeatW(veh, passengerSeatOf and passengerSeatOf(veh:getId(), p) or nil, p)
    carDiag('out: ' .. carDiagCar(veh) .. ' - ' .. carDiagS(S))
    if not S then return false end
    setPending(p, { kind = 'exit', S = S, t = os.clock(), player = p })
    if S.seatId and not darsIsFakeSeat(S.seatId) then carHold(S.vid, true, p) end   -- (a seatless car's made-up place: the driver may drive on)
    carDoorBegin(S, 'exit')
    if CAR_LOG then log('I', logTag, string.format('Car: getting out of %s (%s-hand drive, seat %.2f m off the ground)', tostring(veh:getJBeamFilename()), S.mir and 'right' or 'left', S.hips.z - S.ground)) end
    return false                                                     -- (the game does the swap; the walker then plays it)
  end
  -- getting in
  local w = driverWalker(p)
  if not w then return false end
  if w.car then
    -- (pressed again while walking to it: called off)
    if w.car.phase == 'walk' then carCancel(w, 'called off'); return true end
    return true
  end
  if w.climb or w.rag or w.ko or w.jump then return false end
  local veh = targetVeh or carNear(w, CAR_WALK_R)
  if not veh or vehSpeed(veh) > CAR_PARK_V then return false end
  -- (the seat to get into: an add-on's say - a taxi's back seat, the bridge's - else a FREE seat: the driver's if
  -- free, else a free passenger seat / DARS made-up seat of a seatless old car. A car occupied by another player is
  -- joined in a free seat - never his seat)
  local seatFor, addon
  if carEnterSeatFor then
    local okSF, sid = pcall(carEnterSeatFor, veh, p)
    if okSF and sid ~= nil then seatFor, addon = sid, true end
    if okSF and sid == false then
      carDiag('in: ' .. carDiagCar(veh) .. ' - no climbing in (the add-on said no: no back seat for it) - the game\'s swap')
      return false
    end
  end
  if not addon then
    -- (a car an AI / traffic / the game's own figure drives - never climbed into at the driver's door: the game's own
    -- swap. A car with only local players in it is handled here, in a free seat.)
    if carHasDriver(veh) and not carHasLocalPlayer(veh:getId(), p) then
      carDiag('in: ' .. carDiagCar(veh) .. ' - someone drives it: the game\'s swap')
      return false
    end
    local full
    seatFor, _, full = carChooseSeat(veh, p, { eject = false })
    if full then
      -- (no free place: never let the game push him into another player's seat; the eject key pulls one out instead)
      if gameplay_seatOccupants and gameplay_seatOccupants.showVehicleFullMessage then pcall(gameplay_seatOccupants.showVehicleFullMessage, p) end
      carDiag('in: ' .. carDiagCar(veh) .. ' - full (free seat: none)')
      return true
    end
  end
  local S = carSeatW(veh, seatFor, p)
  if not S then carDiag('in: ' .. carDiagCar(veh) .. ' - wanted seat ' .. tostring(seatFor) .. ': ' .. carDiagS(S) .. ' - the game\'s swap'); return false end
  carDiag('in: ' .. carDiagCar(veh) .. ' - you on its ' .. tostring(carDiagSide or '?') .. ' side - ' .. carDiagS(S))
  w.car = { kind = 'enter', phase = 'walk', S = S, veh = veh, t = 0, player = p }
  carDoorBegin(S, 'enter')
  if CAR_LOG then log('I', logTag, string.format('Car: walking to the door of %s', tostring(veh:getJBeamFilename()))) end
  return true
end

-- (walking him to the door: the walk input pointed at it, as if the keys were pressed - his walking steps played,
-- not a glide; your own keys handed back after)
function carAutoInput(w, dn, m)
  if not (w and w.L and w.B) then return end
  carAutoIn[w.vid] = true
  walkerInput[w.vid] = { x = -dn:dot(w.L) * m, y = -dn:dot(w.B) * m }
end
function carAutoRelease(w)
  if not (w and carAutoIn[w.vid]) then return end
  carAutoIn[w.vid] = nil
  local k = walkerKeys[w.vid]
  walkerInput[w.vid] = k and { x = k.x, y = k.y } or { x = 0, y = 0 }
end
-- (getting out of a car you ride in - a taxi: it held in park till you're out, so it can't drive off through you)
CAR_HOLD_MAX = 8                         -- (s: let go after this at most)
function carHold(vid, on, player)
  local p = tonumber(player) or 0
  pcall(function()
    local v = scenetree.findObjectById(vid)
    if v then v:queueLuaCommand(string.format('if controller and controller.setFreeze then controller.setFreeze(%d) end', on and 1 or 0)) end
  end)
  if on then CAR_HOLD_BY[p] = { vid = vid, t = os.clock() }
  elseif CAR_HOLD_BY[p] and CAR_HOLD_BY[p].vid == vid then CAR_HOLD_BY[p] = nil end
  if p == 0 then CAR_HOLD = CAR_HOLD_BY[0] end
end
function carCancel(w, why)
  local p = (w and (w.player or (darsWalkerPlayer and darsWalkerPlayer(w.vid)))) or 0
  local cr = w.car
  w.car = nil
  carAutoRelease(w)
  if CAR_HOLD_BY[p] then carHold(CAR_HOLD_BY[p].vid, false, p) end
  if cr and cr.S then carCmd(cr.S.vid, "if s.carDoorSet then s.carDoorSet('stop') end") end
  pcall(function()
    local v = scenetree.findObjectById(w.vid)
    v:queueLuaCommand('local s = extensions.driverArmsSender; if s and s.autoMove then s.autoMove(0, 0, 0) end')
  end)
  if w.climb and w.climb.phase == 'car' then
    w.climb, w.climbWant, w.climbRoot, w.climbTilt = nil, nil, nil, nil
    if climbGhost then climbGhost(w, false) end
    botFreeze(w, false)
  end
  if CAR_LOG then log('I', logTag, 'Car: ' .. tostring(why or 'stopped')) end
  if why ~= 'walked away' and why ~= 'called off' then carDiag('stopped: ' .. tostring(why or '?')) end
end

-- how much he's in the seat at frame f: 1 sitting .. 0 out
function carSeatU(cl, f)
  local R = cl.clip
  if cl.kind == 'exit' then return 1 - smooth01((f - (R.o0 or 52)) / max(1, (R.o1 or 98) - (R.o0 or 52))) end
  return smooth01((f - (R.o0 or 70)) / max(1, (R.o1 or 96) - (R.o0 or 70)))
end
-- the clip's start (in) / where it is now, in the world
local function clipPoint(cl, f)
  local S, R = cl.S, cl.clip
  local r = rootAtC(R, f)
  local P = vec3(S.hips.x, S.hips.y, S.ground) + seatW(S, r)
  -- (the seat's real height: the clip's warped to it while he's sitting / getting in or out)
  local u = carSeatU(cl, f)
  local sh = S.hips.z - S.ground
  P = P + UPV * ((sh - (R.seatH or 0.84)) * u)
  -- (lined up with the door: outside - the seat's where it is, in it)
  P = P + S.F * ((S.shift or 0) * (1 - u))
  return P
end

-- the clip started (the walker's climb machinery carries it: held, passing through the car, the
-- camera on the body)
local function carStart(C, w, kind, S)
  local clip = kind == 'exit' and C.cexit or C.center
  S.shift = carShift(S, kind)
  local bOff, bR = walkerBall(w)
  local cl = { phase = 'car', kind = kind, clip = clip, f = 0, t = 0, S = S, fast = 14.0, direct = true, ghost = true,
               gOff = climbBallOff(w, bOff), ballR = bR or 0.37, mir = S.mir }
  w.climb = cl
  w.jump, w.tc, w.landC, w.stopC, w.react, w.slide = nil, nil, nil, nil, nil, nil
  w.unfreezeAt = nil
  botFreeze(w, true)
  climbGhost(w, true)
  if climbHoldBall then climbHoldBall(w) end
  w.climbRoot = clipPoint(cl, 0)
  -- (into it from the seated pose at once - getting out: no blend from standing by the door)
  if kind == 'exit' then w.xfade, w.xfadeNew, w.blendOff = 0, nil, nil end
  if CAR_LOG then log('I', logTag, string.format('Car: %s (%s)', kind == 'exit' and 'Exiting Car' or 'Entering Car', S.mir and 'mirrored' or 'left door')) end
end

-- per frame, before the climbs (13_bot botBlend): a pending get-out started, the walk to the door
function carTick(C, w, dt)
  local p = w.player or (darsWalkerPlayer and darsWalkerPlayer(w.vid)) or 0
  local hold = CAR_HOLD_BY[p]
  if hold and os.clock() - hold.t > CAR_HOLD_MAX then carHold(hold.vid, false, p) end
  local P = CAR_PENDING_BY[p]
  if P and P.kind == 'exit' then
    if os.clock() - P.t > 6 then
      CAR_PENDING_BY[p] = nil
      if p == 0 then CAR_PENDING = nil end
      if CAR_HOLD_BY[p] then carHold(CAR_HOLD_BY[p].vid, false, p) end
    elseif w.bot and w.refPos and not w.climb then
      CAR_PENDING_BY[p] = nil
      if p == 0 then CAR_PENDING = nil end
      w.car = { kind = 'exit', phase = 'clip', S = P.S, t = 0, player = p }
      carStart(C, w, 'exit', P.S)
    end
  end
  local cr = w.car
  if not cr then return end
  if not cr.player then cr.player = p end
  if w.rag or w.ko then carCancel(w, 'knocked over'); return end
  cr.t = cr.t + dt
  if cr.phase == 'walk' then
    -- (the car started moving: never mind)
    if cr.veh and vehSpeed(cr.veh) > CAR_PARK_V + 1 then carCancel(w, 'the car moved off'); return end
    -- (the keys pressed: you've changed your mind)
    local inp = walkerKeys[w.vid] or {}
    if cr.t > 0.4 and (abs(inp.x or 0) > 0.5 or abs(inp.y or 0) > 0.5) then carCancel(w, 'walked away'); return end
    if cr.t > CAR_WALK_TIMEOUT then carCancel(w, "couldn't get to the door"); return end
    -- where Entering Car starts (re-read: the car may roll a little)
    local okS, S = pcall(carSeatW, cr.veh, cr.S and cr.S.seatId, cr.player or p)
    if okS and S then
      for _, k in ipairs({ 'shiftLogged', 'doorCode', 'doorTrig', 'trig0', 'trigIn', 'trigOut', 'twoTrigs', 'recline' }) do S[k] = cr.S[k] end
      cr.S = S
    end
    cr.S.shift = carShift(cr.S, 'enter')
    local tgt = clipPoint({ S = cr.S, clip = C.center, kind = 'enter' }, 0)
    local feet = w.refPos
    local d = vec3(tgt.x - feet.x, tgt.y - feet.y, 0)
    local dl = d:length()
    if dl < 0.22 or (dl < 0.5 and cr.t > CAR_WALK_TIMEOUT * 0.6) then
      pcall(function()
        local v = scenetree.findObjectById(w.vid)
        v:queueLuaCommand('local s = extensions.driverArmsSender; if s and s.autoMove then s.autoMove(0, 0, 0) end')
      end)
      carAutoRelease(w)
      cr.phase = 'clip'
      carStart(C, w, 'enter', cr.S)
      return
    end
    -- (walking there: the walker's own drive, steered at it - slowing for the last metre)
    local m = clampN(dl / 1.2, 0.35, 0.9)
    local dn = d * (1 / dl)
    carAutoInput(w, dn, m)
    pcall(function()
      local v = scenetree.findObjectById(w.vid)
      v:queueLuaCommand(string.format('local s = extensions.driverArmsSender; if s and s.autoMove then s.autoMove(%.3f, %.3f, %.2f) end', dn.x, dn.y, m))
      -- (the walker's own drive not taking it - the older walking: pushed there instead)
      local hv = w.vWorld and vec3(w.vWorld.x, w.vWorld.y, 0):length() or 0
      if cr.t > 0.8 and hv < 0.3 then
        v:applyClusterVelocityScaleAdd(v:getRefNodeId(), 0, dn.x * 1.3 * m, dn.y * 1.3 * m, w.vWorld and w.vWorld.z or 0)
      end
    end)
  end
end

-- his steps while getting in / out: each foot put down on the ground outside the car (not in its footwell)
-- - his feet as they are in the world (kept on the ground, 13_bot), by height and speed
CAR_STEP_UP = 0.055                      -- a foot this far off the ground (m), or just off it moving faster than CAR_STEP_V_UP, is lifted ...
CAR_STEP_DOWN = 0.045                    -- ... and put down again under this (heard as it touches - not dragged faster than CAR_STEP_V_DOWN)
CAR_STEP_V_UP, CAR_STEP_V_DOWN = 0.9, 2.0
CAR_STEP_OUT = 0.5                       -- only outside the car: this far out from the seat (m)
function carSteps(w, cl, S, dt)
  local B = botData and botData()
  local H = w.poseH
  if not (B and H and w.refPos and w.L and w.B and sfxFoot and dt and dt > 0) then return end
  local up = w.U or UPV
  cl.stepUp, cl.stepP = cl.stepUp or {}, cl.stepP or {}
  for si, sd in ipairs({ 'Left', 'Right' }) do
    local iT, iA = B.idx[sd .. 'ToeBase'], B.idx[sd .. 'Foot']
    if iT and iA and H[iT] and H[iA] then
      local function wp(h) return w.refPos + w.L * h.x + w.B * h.y + up * h.z end
      local toe, ank = wp(H[iT]), wp(H[iA])
      local hgt = min(toe.z, ank.z - 0.06) - S.ground
      local pp = cl.stepP[si]
      local sp = pp and vec3(toe.x - pp.x, toe.y - pp.y, 0):length() / dt or 0
      cl.stepP[si] = toe
      local out = (toe - S.hips):dot(S.side) > CAR_STEP_OUT
      if hgt > CAR_STEP_UP or (sp > CAR_STEP_V_UP and hgt > CAR_STEP_DOWN - 0.005) then cl.stepUp[si] = true
      elseif cl.stepUp[si] and hgt < CAR_STEP_DOWN and sp < CAR_STEP_V_DOWN then
        cl.stepUp[si] = false
        if out then pcall(sfxFoot, w, si, 'car') end
      end
    end
  end
end

-- sitting: the whole body leaned back about the hips, as the car's seat has him - his head where the car's
-- driver camera (its eyes) is, the legs up off the floor with it (the clip sits bolt upright)
CAR_HEAD_BACK = 0.06                     -- his head this far behind the camera (m - the eyes are ahead of it)
CAR_RECLINE_MAX = 32                     -- at most this far back (deg)
CAR_HEAD_H = 0.59                        -- the clip's head above its hips, sitting (m)
local function carRecline(S)
  if S.recline ~= nil then return S.recline end
  S.recline = 0
  if S.cam then
    local want = (S.cam - S.hips):dot(S.F) - CAR_HEAD_BACK          -- (where the head should be, ahead of the hips)
    local sn = clampN(-want / CAR_HEAD_H, 0, math.sin(math.rad(CAR_RECLINE_MAX)))
    S.recline = math.asin(sn)
    if CAR_LOG then log('I', logTag, string.format('Car: leaned back %.0f deg in the seat (his head to the driver camera)', math.deg(S.recline))) end
  end
  return S.recline
end

-- (once each time: where he sits against the car's own driver camera - his eyes' place in it - logged)
function carSeatCheck(w, cl, S, f)
  if cl.seatChecked or not CAR_LOG then return end
  local atSeat = (cl.kind == 'exit' and f >= 3) or (cl.kind == 'enter' and f >= (cl.clip.done or (cl.clip.n - 1)) - 3)
  if not atSeat then return end
  cl.seatChecked = true
  pcall(function()
    local B, H = botData(), w.poseH
    local veh = scenetree.findObjectById(S.vid)
    local camId = core_camera.getDriverData(veh, darsPlayerCtxId(cl.player or w.player or 0))
    if not (B and H and camId and w.refPos) then return end
    local cam = vec3(veh:getPositionXYZ()) + vec3(veh:getNodePositionXYZ(camId))
    local up = w.U or UPV
    local function wp(h) return w.refPos + w.L * h.x + w.B * h.y + up * h.z end
    local function rel(p) local d = p - cam; return string.format('fwd %+.2f up %+.2f out %+.2f', d:dot(S.F), d.z, d:dot(S.side)) end
    local cs = SHARED.carSeat and SHARED.carSeat[S.vid]
    log('I', logTag, string.format('Car seat check (%s) from the driver camera: seat hips %s (%s); drawn hips %s; drawn head %s; ground %.2f below the seat',
      cl.kind, rel(S.hips), cs and 'from the driver character' or 'estimated', rel(wp(H[B.idx.Hips])), rel(wp(H[B.idx.Head])), S.hips.z - S.ground))
  end)
end

-- one frame of the clip (14_climb climbUpdate's 'car' phase)
function carUpdate(C, w, cl, dt)
  local R = cl.clip
  cl.f = min(R.n - 1, cl.f + dt * R.fps)
  local f = cl.f
  local S = cl.S
  -- (the door: opened at the handle, shut again after)
  if not cl.opened and f >= (R.open or 20) then cl.opened = true; carDoorMode(S, 'open') end
  if not cl.closed and f >= (R.close or 125) then cl.closed = true; carDoorMode(S, 'closing') end
  if not S.shiftDoor then S.shift = carShift(S, cl.kind) end         -- (the door's place came in late)
  -- (the door swung with his hand: open as he pushes / pulls it, held, shut as he pushes / pulls it
  -- to - the car's side swings it to this angle; his hand rides on it)
  if cl.opened then
    local A = CAR_DOOR_SWING[cl.kind]
    local ang
    if f < A[3] then ang = CAR_DOOR_ANG * smooth01((f - A[1]) / max(1, A[2] - A[1]))
    else ang = CAR_DOOR_ANG * (1 - smooth01((f - A[3]) / max(1, A[4] - A[3]))) end
    carCmd(S.vid, string.format('if s.carDoorAngle then s.carDoorAngle(%.1f) end', ang))
  end
  local P = clipPoint(cl, f)
  -- (the hand on the door: its handle, then shutting it - wherever the door is now)
  cl.handW, cl.handTgt, cl.handSurf, cl.handN = 0, nil, nil, nil
  local D = CAR_DOOR[S.vid]
  local Tin, Tout = carTrigW(S, S.trigIn), carTrigW(S, S.trigOut)
  local T = carTrigW(S)
  cl.door = nil
  if T or (D and D.p and D.p0) then
    -- (the door's outward face: square to it - from the handle to its latch, both on the door -
    -- the side that faced out when it was shut)
    local along
    if T and D and D.p then along = vec3(D.p.x - T.x, D.p.y - T.y, 0) end
    if not along or along:length() < 0.05 then
      local hinge = (D and D.p0 or S.hips) + S.F * CAR_DOOR_LEN
      along = D and D.p and vec3(D.p.x - hinge.x, D.p.y - hinge.y, 0) or (S.F * -1)
    end
    along = along:length() > 1e-3 and along:normalized() or (S.F * -1)
    local sg = (UPV:cross(S.F * -1)):dot(S.side) > 0 and 1 or -1
    local n = UPV:cross(along) * sg
    -- (the door's inside face and how thick it is: from its two handles when it has both)
    local inner = Tin or T or (D.p + along * -0.30)
    local thick = CAR_DOOR_THICK
    if S.twoTrigs and Tin and Tout then thick = clampN((Tout - Tin):dot(n), 0.05, 0.2) end
    if D and D.p then
      cl.door = { o = inner, n = n, u = along, latch = D.p, thick = thick, zlo = inner.z - 0.55, zhi = inner.z + 0.5 }
    end
    for _, h in ipairs(CAR_HAND[cl.kind]) do
      local wt = smooth01((f - h[1]) / max(1, h[2] - h[1])) * (1 - smooth01((f - h[3]) / max(1, h[4] - h[3])))
      if wt > 0.001 then
        -- (the handle on that side of the door: inside / outside - the one handle when it has only one)
        local Th = (h[5] == 'out' and Tout or Tin) or T
        local base = Th or (D.p + along * -0.30)
        -- (the door's face his hand is on - inside: the handle's own; outside: the outside handle's
        -- own, or through the door to its outer skin - and the palm on it, not in it)
        local hn = h[5] == 'out' and n or (n * -1)
        local through = (h[5] == 'out' and not (S.twoTrigs and Tout)) and n * CAR_DOOR_THICK or vec3(0, 0, 0)
        local surf = base + through + UPV * (h[6] or 0)
        -- (its real face there: a ray at the door's own mesh from his side - the inner panel / the
        -- outer skin as they are now)
        -- (only a face near where it should be: the car's collision mesh often has no inside door
        -- panel - its ray then finds the outer skin through the door, and the hand went there)
        if vehMeshRay then
          local o = surf + hn * 0.35
          local t = vehMeshRay(S.vid, o, hn * -1, 0.6)
          if type(t) == 'number' and t < 0.6 and abs(t - 0.35) < CAR_FACE_TOL then surf = o - hn * t end
        end
        cl.handSurf, cl.handN = surf, hn
        cl.handTgt = surf + hn * CAR_PALM
        cl.handW = wt
      end
    end
    cl.handSide = cl.mir and 'Right' or 'Left'
  end
  carSteps(w, cl, S, dt)
  carSeatCheck(w, cl, S, f)
  local out = { { R, f, 1, cl.mir } }
  local F = S.F
  local by = 0
  if w.L and w.B then by = atan2(F:dot(w.L), -F:dot(w.B)) end
  local done = (cl.kind == 'enter' and f >= (R.done or (R.n - 1))) or f >= R.n - 1
  if done then
    local player = tonumber(cl.player or (w and w.player)) or (darsWalkerPlayer and darsWalkerPlayer(w.vid)) or 0
    carDoorMode(S, 'close')                                         -- (shut by its action if his hand didn't get it there)
    w.climb, w.climbWant, w.climbRoot, w.climbTilt = nil, nil, nil, nil
    climbGhost(w, false)
    botFreeze(w, false)
    w.car = nil
    if cl.kind == 'exit' and CAR_HOLD_BY[player] and CAR_HOLD_BY[player].vid == S.vid then carHold(S.vid, false, player) end
    if cl.kind == 'enter' then
      -- (in: the game's own swap into the car - the walker put away, the driver at the wheel)
      if CAR_LOG then log('I', logTag, 'Car: in') end
      if sfxSilence then pcall(sfxSilence, w) end                    -- (his loops off: he's put away in the car)
      local veh = scenetree.findObjectById(S.vid)
      -- (0.40: into the driver's seat through the game's seats - its occupant, its camera, its weight; the
      -- old plain swap if the car has no seats of that kind)
      local seated = false
      S.player = player
      local so = gameplay_seatOccupants
      local gSeat = S.seatId
      if darsIsFakeSeat(gSeat) then
        -- (one of DARS's made-up passenger seats (seatless old car / unseated passenger): in through the game's
        -- walking mode, then passenger permission - the game blocks his driving controls)
        pcall(function()
          carDiag(string.format('in the car: climbed to DARS seat %s', tostring(gSeat)))
          if gameplay_walk and gameplay_walk.getInVehicle then gameplay_walk.getInVehicle(veh, player) else be:enterVehicle(player, veh) end
        end)
        if so and so.setPlayerPermissionMode then pcall(so.setPlayerPermissionMode, player, 'passenger') end
        seated = true
      else
        -- (a real seat - an add-on's own way first (taxi: RLS seats you as you arrive), else the game's own seat request;
        -- then the old plain swap if the car has no seats of that kind)
        if gSeat and veh then
          if carEnterFinish then local okF, took = pcall(carEnterFinish, S, player); seated = okF and took == true end
          pcall(function()
            local pr = so and so.getPlayerPresence and so.getPlayerPresence(player)
            carDiag(string.format('in the car: climbed to seat %s, the game has you in seat %s (%s)', tostring(gSeat), tostring(pr and pr.seatId), tostring(pr and pr.permissionMode)))
          end)
          if not seated and so and so.requestEnterSeat then
            local okE, r = pcall(so.requestEnterSeat, S.vid, gSeat, player)
            if okE and r == true then seated = true end
            if not okE and CAR_LOG then log('W', logTag, 'Car: the game\'s seat - ' .. tostring(r)) end
          end
          if not seated and gameplay_walk and gameplay_walk.getInVehicle then
            pcall(gameplay_walk.getInVehicle, veh, player)
            if so and so.requestUnseatedPresence then pcall(so.requestUnseatedPresence, player, S.vid, 'passenger') end
            if so and so.setOccupied then pcall(so.setOccupied, S.vid, gSeat, player, nil, 'passenger') end
            seated = true
          end
        end
        if not seated and veh and so and so.requestEnterSeat then
          local seatId = carDriverSeatId(S.vid)
          if seatId then
            local okE, r = pcall(so.requestEnterSeat, S.vid, seatId, player)
            seated = okE and r ~= nil and r ~= false
            if not okE and CAR_LOG then log('W', logTag, 'Car: the game\'s seat - ' .. tostring(r)) end
          end
        end
        if not seated and veh and gameplay_walk and gameplay_walk.getInVehicle then pcall(gameplay_walk.getInVehicle, veh, player) end
        -- (a seatless car's driver: tracked as its driver, with driving permission)
        if seated and not gSeat then
          if so and so.setPlayerPermissionMode then pcall(so.setPlayerPermissionMode, player, 'unrestricted') end
          if SEATLESS_DRIVER then SEATLESS_DRIVER[S.vid] = player end
        end
      end
    else
      w.exitBlend = 0.35
      if CAR_LOG then log('I', logTag, 'Car: out') end
    end
    return out, by
  end
  w.climbRoot = P
  -- (sitting: leaned back about his hips - easing in / out with the seat)
  local rc = carRecline(S) * carSeatU(cl, f)
  w.climbTilt = rc > 1e-3 and { angle = rc, axis = S.F:cross(UPV), pivot = P } or nil
  -- the walker under him: on the ground (passing through the car while he's in it)
  local gOff = cl.gOff or WALK_GROUND
  local want = P - UPV * ((C.standH or 0.95) + gOff)
  local o = vec3(want.x, want.y, P.z + 0.3)
  local okR, t = pcall(castRayStatic, o, UPV * -1, 3.0)
  if okR and type(t) == 'number' and t < 2.99 then
    local gz = o.z - t
    if want.z + gOff < gz + 0.01 then want.z = gz + 0.01 - gOff end
  end
  w.climbWant = climbEaseWant and climbEaseWant(cl, want, dt) or want
  return out, by
end
