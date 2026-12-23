-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 10: one driver per car: player, AI and traffic drivers
-- Loaded by lua/ge/extensions/driverArms.lua; all parts share one environment, so a name
-- defined at the top level of one part is visible in all the others.
local abs, min, max, sin, cos, rad, sqrt, pi, floor = math.abs, math.min, math.max, math.sin, math.cos, math.rad, math.sqrt, math.pi, math.floor
local atan2 = math.atan2 or math.atan
local pairs, ipairs, type, tostring, tonumber, pcall, setmetatable, next, select = pairs, ipairs, type, tostring, tonumber, pcall, setmetatable, next, select
local math, table, string = math, table, string

-------------------------------------------------------------------------------
-- One driver per car. Every driver has its own state / pieces / settings / body motion; they
-- are swapped in while that car is updated, so all the code above works on "the current
-- driver". The player's car is updated every frame; AI / traffic cars (nearest few, not
-- parked) get their driver too, further ones a little less often.
-------------------------------------------------------------------------------
ctxs = {}                         -- vehicle id -> driver context
function newCtx()
  return { state = newState(), props = newProps(), cfg = copyDefaults(), meshes = { source = nil, group = nil, list = {}, shown = false },
           dynTorso = { recline = 0, lean = 0, twist = 0, dz = 0, dx = 0, dy = 0 }, lastE = {}, acc = 0, shown = false }
end
current = { state = state, props = props, cfg = cfg, meshes = meshes, dynTorso = dynTorso, lastE = lastE, acc = 0 }
spare = current                   -- the first context goes to the first player car
playerCtx = nil
function useCtx(c)
  current = c
  state, props, cfg, meshes, dynTorso, lastE = c.state, c.props, c.cfg, c.meshes, c.dynTorso, c.lastE
end
function saveCtx(c)
  c.state, c.props, c.cfg, c.meshes, c.dynTorso, c.lastE = state, props, cfg, meshes, dynTorso, lastE
end
function ctxFor(vid, create)
  local c = ctxs[vid]
  if not c and create then
    if spare then c = spare; spare = nil else c = newCtx() end
    ctxs[vid] = c
  end
  return c
end
-- you as a passenger: your own context (the car's ctxs[vid] stays its AI driver's / driver's). Multiseat: per player
playerCtxs = playerCtxs or {}            -- player index -> his driver context (own or passenger)
lastPlayerVids = lastPlayerVids or {}    -- player index -> the vehicle he was last in
PAX_BY = PAX_BY or {}                    -- player index -> { vid, ctx } while a passenger
paxCtxs = {}                             -- player index -> passenger context
paxEnterT = paxEnterT or {}              -- player index -> clock of his last vehicle change
PAX_VID = nil                            -- player 0's passenger vehicle (compat)
PAX_WAIT_VID = nil
PROPS_RESEND_T = 2                       -- (s: AI cars' old pieces told shown / hidden again this often)
propsResendAt = -99
PAX_WAIT = 0.8                           -- (s: got into a car with an AI driver - waited at most this long for your seat)
PLAYER_VIDS, PAX_VIDS, WAIT_VIDS = {}, {}, {}   -- vid -> player / flags, refreshed each frame (pickAICars)
-- left that seat (out of the car, to the wheel, another car): the game's occupant there handed back, the context dropped
function paxLeave(player)
  local p = tonumber(player) or 0
  local E = PAX_BY[p]
  local vid = E and E.vid
  local c = paxCtxs[p] or (E and E.ctx)
  PAX_BY[p] = nil
  paxCtxs[p] = nil
  if p == 0 then PAX_VID = nil end
  if not c then return end
  local v = vid and scenetree and scenetree.findObjectById and scenetree.findObjectById(vid)
  local jb = v and tostring(v:getJBeamFilename()):lower() or ''
  if v and jb ~= 'unicycle' then
    saveCtx(current); useCtx(c)
    pcall(occupantRestore, v)
    saveCtx(c)
  end
  -- (the car's own context: set up again as whoever's in it now - its AI driver, or you at the wheel)
  local cc = vid and ctxs[vid]
  if cc and cc.state and not darsIsPlayerCtx(cc) then cc.state.vid = nil end
end
-- run fn with vehicle vid's driver as the current one (callbacks from the vehicles)
function inCtx(vid, fn, ...)
  local c = vid and ctxs[vid]
  if not c or c == current then return fn(...) end
  local prev = current
  saveCtx(prev)
  useCtx(c)
  local res = { pcall(fn, ...) }
  saveCtx(c)
  useCtx(prev)
  if not res[1] then log('W', logTag, 'Driver callback failed: ' .. tostring(res[2])); return nil end
  return res[2], res[3]                    -- (two answers at most: getCameraAim's point and the reach's camera move)
end
M._ctxs = ctxs

function isParked(v, vid)
  local okP, p = pcall(function() return v.isParked end)
  if okP and (p == 'true' or p == true) then return true end
  if gameplay_parking and gameplay_parking.getParkedCarsData then
    local okD, d = pcall(gameplay_parking.getParkedCarsData)
    if okD and type(d) == 'table' and d[vid] then return true end
  end
  return false
end

-- a car with a driver that is NOT a local player: an AI / traffic / hired / dummy driver. A car a local player only
-- rides in as a passenger (its driver's seat empty) has none - DARS must never put an AI driver in it.
function carHasNonPlayerDriver(vid)
  if not vid then return false end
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
  local br = rawget(_G, 'darsRlsBridge')
  if br and br.isHired then
    local okH, h = pcall(br.isHired, vid)
    if okH and h then return true end
  end
  return false
end

-- the AI / traffic cars that get a driver now: nearest first, within range, not parked
aiPick, aiPickAt = {}, -99
function pickAICars(pid, pc)
  local out = {}
  if pc.aiDrivers == false then return out end
  local camPos
  if core_camera and core_camera.getPosition then
    local p = darsCamPos(0)
    if p then camPos = vec3(p.x, p.y, p.z) end
  end
  -- which way the camera looks (cars behind it only steer)
  local camFwd
  if core_camera then
    local f = darsCamFwd(0)
    if not (f and f.x) then
      local q = darsCamQuat(0)
      if q then f = quat(q) * vec3(0, 1, 0) end
    end
    if f and f.x then camFwd = vec3(f.x, f.y, f.z) end
  end
  local list, all = {}, {}
  local okV, vehs = pcall(function() return getAllVehicles and getAllVehicles() end)
  if not okV or type(vehs) ~= 'table' then
    vehs = {}
    if be and be.getObjectCount then
      for i = 0, be:getObjectCount() - 1 do vehs[#vehs + 1] = be:getObject(i) end
    end
  end
  for _, v in ipairs(vehs) do
    local okI, vid = pcall(function() return v:getId() end)
    if okI and vid then all[#all + 1] = { v = v, vid = vid } end
    -- (multiseat: every player's own driven car skipped - a passenger's car / a car waiting for his seat kept)
    local pv = okI and vid and PLAYER_VIDS[vid] or nil
    local skip = pv ~= nil and not PAX_VIDS[vid] and not WAIT_VIDS[vid]
    -- (a seatless car with local players in it is DARS's own driver / passenger places - never an AI driver's, even
    -- while its driver is on foot about to get in)
    if not skip and pv ~= nil and SEATLESS_DRIVER and SEATLESS_DRIVER[vid] ~= nil then skip = true end
    -- (the car a local player rides in as a passenger without any driver of its own: never given an AI driver -
    -- he's just sitting in it; only a real AI / traffic / hired driver's car keeps one while he rides along)
    local paxNoDriver = false
    if not skip and pv ~= nil and PAX_VIDS[vid] then
      if not (mpRemotePlayerCar and mpRemotePlayerCar(vid) and not (mpCarEmpty and mpCarEmpty(vid))) and not carHasNonPlayerDriver(vid) then
        paxNoDriver = true
      end
    end
    if paxNoDriver then skip = true end
    if okI and vid and not skip then
      local active = true
      pcall(function() active = v:getActive() ~= false end)
      local c = ctxs[vid]
      local useless = c and (c.state.noDriver or (c.props.stage == 'missing' and (c.props.missingTries or 0) >= 3))
      if SHARED.emptyCars[vid] then useless = true end              -- the player got out of it on foot
      if not useless then
        local okF, fv = pcall(function() return v:getField('darsEmptyCar', 0) end)
        if okF and fv == '1' then useless = true; SHARED.emptyCars[vid] = true end
      end
      -- (multiplayer: another player's car he isn't in - empty)
      if not useless and mpCarEmpty and mpCarEmpty(vid) then useless = true end
      local mpDriven = mpRemotePlayerCar and mpRemotePlayerCar(vid) or false
      if not useless then                                           -- walkers (other players on foot) have no driver
        local okJ, jb = pcall(function() return v:getJBeamFilename() end)
        if okJ and tostring(jb):lower() == 'unicycle' then useless = true end
      end
      if active and not useless and (mpDriven or WAIT_VIDS[vid] or not isParked(v, vid) or (driverSeatTaken and driverSeatTaken(vid))) then
        local vp = vec3(v:getPositionXYZ())
        local d = camPos and (vp - camPos):length() or 0
        local behind = camPos and camFwd and (vp - camPos):dot(camFwd) < -6 or false
        if d <= (pc.aiRange or 150) then list[#list + 1] = { v = v, vid = vid, d = d, behind = behind } end
      end
    end
  end
  table.sort(list, function(a, b) return a.d < b.d end)
  for i = 1, min(#list, pc.aiMax or 10) do out[#out + 1] = list[i] end
  return out, all
end

AI_BUDGET_MAX = 3                        -- (at most this many AI drivers updated in one frame, whatever's kept in the settings)
-- detail level by distance from the camera:
--   every : update every n-th frame at most
--   lod   : 0 full / 1 legs and pedals frozen / 2 steering only (no sway, look, legs, crash work)
function aiDetail(e)
  if e.behind then return 4, 2 end
  -- (each driver a model of his own now, carried along with his car between updates: even the nearest every other frame)
  if e.d < 25 then return 2, 0 end
  if e.d < 60 then return 3, 1 end
  if e.d < 100 then return 4, 2 end
  return 6, 2
end

-- how much each car's vehicle side reports (see driverArmsSender.setLive)
function setSenderLive(v, vid, n)
  if SHARED.live[vid] == n then return end
  SHARED.live[vid] = n
  pcall(function() v:queueLuaCommand('local s = extensions.driverArmsSender; if s and s.setLive then s.setLive(' .. n .. ') end') end)
end

perf = { player = 0, ai = 0, n = 0, t = 0 }
PERF_LOG_T = 30                          -- the performance line in beamng.log this often (s); cfg.perfLog = false: none
local tick = (os and (os.clockhp or os.clock)) or function() return 0 end

frameNo = 0
sendersLoaded = false
lastPlayerVid = nil
function preRenderAll(dtReal, dtSim)
  pcall(hitchCheck)
  local dt = dtReal or 0.016
  clock = clock + dt
  frameNo = frameNo + 1
  if not sendersLoaded and getAllVehicles then
    sendersLoaded = true
    pcall(function()
      for _, v in ipairs(getAllVehicles()) do v:queueLuaCommand('extensions.load("driverArmsSender")') end
    end)
  end
  if M._unloading then return end
  local pveh0 = getPlayerVehicle and getPlayerVehicle(0)
  local pid = pveh0 and pveh0:getId()
  local players = darsPlayers()
  -- (seatless old cars: the first player in one drives it, the others get their own made-up passenger places - before
  -- the player contexts are picked this frame)
  if darsSeatlessTick then pcall(darsSeatlessTick, players) end
  -- (a carried rider must not drive the carrier's walker with his own device input)
  if darsCarryInputTick then pcall(darsCarryInputTick) end
  -- (multiseat: every active player's vehicle change - the car he left must not keep a frozen driver: hide it now
  -- (an AI / traffic car gets its driver back below if it's picked); left on foot: that car is empty, no driver in
  -- it at all until he gets back in)
  local anyChanged = false
  for _, p in ipairs(players) do
    local pveh = darsPlayerVeh(p)
    local pvid = pveh and pveh:getId()
    if pvid ~= lastPlayerVids[p] then
      anyChanged = true
      local oldVid = lastPlayerVids[p]
      lastPlayerVids[p] = pvid
      paxEnterT[p] = clock
      local pcPrev = playerCtxs[p]
      local onFoot = false
      pcall(function() onFoot = pveh and tostring(pveh:getJBeamFilename()):lower():find('unicycle') ~= nil end)
      local wasPaxVid = PAX_BY[p] and PAX_BY[p].vid
      if PAX_BY[p] and PAX_BY[p].vid ~= pvid then paxLeave(p) end
      if oldVid then
        local oc = ctxs[oldVid]
        local ov = scenetree and scenetree.findObjectById and scenetree.findObjectById(oldVid)
        local otherDrives = false
        for _, q in ipairs(players) do
          if q ~= p and darsPlayerVid(q) == oldVid then otherDrives = true; break end
        end
        -- (he was a passenger in oldVid and left it: no local player is in it now and it has no real driver of its own -
        -- it must be left empty: no stale driver context, the car marked empty so an AI driver never takes it)
        if wasPaxVid and wasPaxVid == oldVid and not otherDrives then
          local model = darsModelOfVid and darsModelOfVid(oldVid) or ''
          if model ~= 'unicycle' and not carHasNonPlayerDriver(oldVid) then
            if ov then
              SHARED.emptyCars[oldVid] = true
              pcall(function() ov:setField('darsEmptyCar', 0, '1') end)
            end
            if oc and not darsIsPlayerCtx(oc) then
              saveCtx(current); useCtx(oc)
              pcall(propsSendVisible, ov, false)
              pcall(propsSendHead, ov, false)
              oc.shown = false
              local st_ = oc.state
              if st_ then st_.isAI, st_.ok, st_.vid = false, false, nil end
              saveCtx(oc)
              if playerCtx then useCtx(playerCtx) end
            end
          end
        end
        -- (only the car he drove himself - not another player's car he was only a passenger in)
        if oc and ov and pcPrev == oc and not otherDrives then
          saveCtx(current); useCtx(oc)
          pcall(propsSendVisible, ov, false)
          pcall(propsSendHead, ov, false)
          saveCtx(oc)
          if playerCtx then useCtx(playerCtx) end
          oc.shown = false
          -- (only a car you drove: got out of the back of a taxi, its driver's still in it)
          if onFoot and not (PAX_BY[p] and PAX_BY[p].vid == oldVid) then
            SHARED.emptyCars[oldVid] = true
            -- (noted on the car itself too: the mod reloaded (Ctrl+L) forgets its own list - the empty car got an AI
            -- driver, the old cut pieces sitting in it)
            if ov then pcall(function() ov:setField('darsEmptyCar', 0, '1') end) end
          end
        end
      end
      if pvid then
        SHARED.emptyCars[pvid] = nil
        pcall(function() if pveh then pveh:setField('darsEmptyCar', 0, '0') end end)
      end
    end
  end
  if anyChanged then aiPickAt = -99 end
  local t0 = tick()
  -- the players' drivers (one context each: own car / unicycle or a passenger seat)
  PLAYER_VIDS, PAX_VIDS, WAIT_VIDS = {}, {}, {}
  local playersCtx = {}
  local usedCtx = {}
  for _, p in ipairs(players) do
    local pveh = darsPlayerVeh(p)
    local pvid = pveh and pveh:getId()
    local pc
    local paxSeat
    if pvid then
      -- (you a passenger - a taxi's back seat: you get a driver context of your own, and the car's own one stays its
      -- AI driver's, at the wheel - drawn with the AI drivers below. Back at the wheel / out: as before)
      if passengerSeatOf then
        local okPS, ps = pcall(passengerSeatOf, pvid, p)
        paxSeat = okPS and ps or nil
      end
      if PAX_BY[p] and (PAX_BY[p].vid ~= pvid or not paxSeat) then paxLeave(p) end
      -- (just got into a car that has an AI driver, the game not yet saying which seat you're in: not made your driver
      -- yet - for a moment - so the car's AI driver isn't turned into you, then back (his pieces were left in the car))
      local waitSeat = false
      if not paxSeat and clock - (paxEnterT[p] or -99) < PAX_WAIT then
        local ac = ctxs[pvid]
        if ac and ac.state and ac.state.isAI and carHasNonPlayerDriver(pvid) then
          local so = gameplay_seatOccupants
          local okP, pr = pcall(function() return so and so.getPlayerPresence and so.getPlayerPresence(p) end)
          local okU, uses = pcall(function() return so and so.usesSeatSystem and so.usesSeatSystem(pvid) end)
          if so and not (okU and uses == false) and not (okP and type(pr) == 'table' and pr.vehicleId == pvid) then waitSeat = true end
        end
      end
      if paxSeat then
        pc = paxCtxs[p]
        if not pc then
          pc = newCtx(); paxCtxs[p] = pc
          -- (the car's own context made yours a moment ago: set up again as its AI driver's; never a walker - its
          -- context is the carrier's own walking character)
          if darsModelOfVid and darsModelOfVid(pvid) ~= 'unicycle' then
            local ac = ctxs[pvid]
            local otherUses = false
            for q, cq in pairs(playerCtxs or {}) do if q ~= p and cq == ac then otherUses = true; break end end
            if ac and ac.state and not ac.state.isAI and not otherUses then ac.state.vid = nil end
          end
        end
        PAX_BY[p] = { vid = pvid, ctx = pc }
        if p == 0 then PAX_VID = pvid end
        if not PLAYER_VIDS[pvid] then PLAYER_VIDS[pvid] = p; PAX_VIDS[pvid] = true end
      else
        pc = ctxFor(pvid, true)
        if p == 0 then PAX_VID = nil end
        PLAYER_VIDS[pvid] = p; PAX_VIDS[pvid] = nil
      end
      if waitSeat then
        if not paxSeat then WAIT_VIDS[pvid] = true; PLAYER_VIDS[pvid] = p end   -- (its AI driver kept on meanwhile - pickAICars)
        pc = nil
      end
    else
      if PAX_BY[p] then paxLeave(p) end
    end
    -- (never share one driver context between two players: if two resolved to the same car's context, the later one
    -- gets a passenger context of his own - shared state broke the driver model and the camera)
    if pc and usedCtx[pc] and usedCtx[pc] ~= p then
      local pv2 = paxCtxs[p]
      if not pv2 then pv2 = newCtx(); paxCtxs[p] = pv2 end
      PAX_BY[p] = { vid = pvid, ctx = pv2 }
      if not PLAYER_VIDS[pvid] then PLAYER_VIDS[pvid] = p; PAX_VIDS[pvid] = true end
      pc = pv2
      paxSeat = paxSeat or passengerSeatOf and select(1, passengerSeatOf(pvid, p)) or true
    end
    if pc then usedCtx[pc] = p end
    if pc then
      playerCtxs[p] = pc
      if p == 0 then playerCtx = pc end
      playersCtx[#playersCtx + 1] = { p = p, pc = pc, veh = pveh, vid = pvid, pax = paxSeat }
    else
      playerCtxs[p] = nil
      if p == 0 then playerCtx = nil end
    end
  end
  for _, e in ipairs(playersCtx) do
    local p, pc, pveh, pvid = e.p, e.pc, e.veh, e.vid
    DARS_CUR_PLAYER = p
    saveCtx(current); useCtx(pc)
    state.player = p
    state.isAI = false
    state.lite = false
    state.lod = 0
    local wk = walkerKind and walkerKind(pveh)
    if wk == 'driver' then pcall(walkCamHook, pveh, p) end    -- third-person camera on foot (app / change-camera key) - the character only
    if wk == 'driver' and not e.pax then
      -- on foot: the walking character
      local tH = perfT(); walkerHideSnowman(pveh); perfAdd('hiding the walker mesh', tH)
      -- (the garbage it makes: Lua's collector has to clear it later - a stutter when it does)
      local kb0 = collectgarbage('count')
      local okW, errW = pcall(walkerFrame, dtReal or 0.016, pveh, walkerFirstPerson(pveh, p), p)
      local kb = collectgarbage('count') - kb0
      if kb > 0 then perf.kb = (perf.kb or 0) + kb; perf.kbN = (perf.kbN or 0) + 1 end
      if not okW then log('E', logTag, 'Walking character: ' .. tostring(errW)) end
    elseif wk == 'snowman' and not e.pax then
      if props.vid == pvid then pcall(propsSendVisible, pveh, false) end
    else
      local ok, err = pcall(onPreRender, dtReal, dtSim, pveh)
      if not ok then log('E', logTag, 'Error: ' .. tostring(err)); state.ok = false end
    end
    saveCtx(pc)
  end
  DARS_CUR_PLAYER = 0
  local t1 = tick()
  local pcfg = (playerCtx and playerCtx.cfg) or cfg
  if aiGlobalApply then aiGlobalApply(pcfg) end
  -- AI / traffic drivers
  if clock - aiPickAt > 0.5 then
    local all
    aiPick, all = pickAICars(pid, pcfg)
    aiPickAt = clock
    local lvl = {}
    for _, e in ipairs(aiPick) do local _, lod = aiDetail(e); lvl[e.vid] = (lod >= 2) and 1 or 2 end
    for _, a in ipairs(all or {}) do
      local isPCar = PLAYER_VIDS[a.vid] ~= nil and not PAX_VIDS[a.vid]
      setSenderLive(a.v, a.vid, isPCar and 3 or (lvl[a.vid] or 0))
    end
  end
  local want, due = {}, {}
  for _, e in ipairs(aiPick) do
    local v = e.v
    local okA = pcall(function() return v:getId() end)
    if okA then
      want[e.vid] = true
      local c = ctxFor(e.vid, true)
      c.acc = (c.acc or 0) + dt
      c.waited = (c.waited or 0) + 1
      local every, lod = aiDetail(e)
      if (c.state.react or c.state.anger) and lod > 0 and not e.behind then every, lod = min(every, 2), min(lod, 1) end   -- worked up: keep him lively
      e.every, e.lod = every, lod
      e.prio = c.waited / every
      if c.waited >= every or not c.shown then due[#due + 1] = e end
    end
  end
  -- a frame budget: at most this many AI drivers updated per frame, the longest-waiting first
  table.sort(due, function(a, b) return a.prio > b.prio end)
  for i = 1, min(#due, min(pcfg.aiBudget or 3, AI_BUDGET_MAX)) do
    local e = due[i]
    local c = ctxs[e.vid]
    saveCtx(current); useCtx(c)
    state.isAI = true
    state.lod = e.lod
    state.camDist = e.d
    state.lite = e.lod >= 2                                              -- steering only
    local tAI = perfT()
    local ok, err = pcall(onPreRender, c.acc, (dtSim or dt) * c.acc / dt, e.v)
    perfAdd('AI drivers (each one\'s update)', tAI)
    if not ok then log('W', logTag, 'AI driver error: ' .. tostring(err)); state.ok = false end
    c.acc, c.waited = 0, 0
    c.shown = true
    saveCtx(c)
  end
  if skinAiFollow then local tSF = perfT(); pcall(skinAiFollow); perfAdd('AI drivers\' models: carried with their cars', tSF) end                       -- (their skinned models carried along with their cars - 30_skindrv)
  pcall(aggroUpdate, dt, pid)
  local tM0 = tick()
  if mpTick and clock - (mpTickAt or -9) > 0.5 then mpTickAt = clock; pcall(mpTick) end
  if mpPoseFrame then pcall(mpPoseFrame, dtReal or dt) end            -- (the other players on foot)
  if mpDoorGhost then pcall(mpDoorGhost) end                         -- (their doors left to them)
  local t2 = tick()
  perf.sumM = (perf.sumM or 0) + (t2 - tM0) * 1000                  -- (multiplayer: its own share)
  local mpMsF = (t2 - tM0) * 1000
  t2 = tM0
  -- mod cost readout (ms per frame, smoothed)
  perf.player = perf.player + ((t1 - t0) * 1000 - perf.player) * 0.05
  perf.ai = perf.ai + ((t2 - t1) * 1000 - perf.ai) * 0.05
  -- drivers no longer picked (too far, parked, over the limit): hide them
  for vid, c in pairs(ctxs) do
    if (not darsIsPlayerCtx(c)) and c.shown and not want[vid] and not c.mpWalker then
      c.shown = false
      if c.state.react and c.state.react.horn then                  -- honking when it went out of range
        local hv = scenetree and scenetree.findObjectById and scenetree.findObjectById(vid)
        if hv then hv:queueLuaCommand('if electrics and electrics.horn then electrics.horn(false) end') end
      end
      c.state.react = nil
      local v = scenetree and scenetree.findObjectById and scenetree.findObjectById(vid)
      if v then
        saveCtx(current); useCtx(c)
        pcall(propsSendVisible, v, false)
        saveCtx(c)
      end
    end
  end
  if occHideAllTick then pcall(occHideAllTick) end                  -- (the game's own seated figures: never shown - 03_vehicle)
  -- (the old cut pieces in AI cars: shown / hidden told again every PROPS_RESEND_T - a car whose own script restarted
  -- (traffic recycled, reset) had them back on while we'd told it once and taken it as done: the old driver showing
  -- under / over the new one)
  if clock - (propsResendAt or -99) > PROPS_RESEND_T then
    propsResendAt = clock
    local cur = current
    for vid, c in pairs(ctxs) do
      if (not darsIsPlayerCtx(c)) and c.props then
        c.props.visible, c.props.headVisible = nil, nil
        if not c.shown then
          local v = scenetree and scenetree.findObjectById and scenetree.findObjectById(vid)
          if v then
            saveCtx(current); useCtx(c)
            pcall(propsSendVisible, v, false)
            pcall(propsSendHead, v, false)
            saveCtx(c)
          end
        end
      end
    end
    if current ~= cur then saveCtx(current); useCtx(cur) end
  end
  local n, nOk = 0, 0
  for vid, c in pairs(ctxs) do if (not darsIsPlayerCtx(c)) and c.shown then n = n + 1; if c.state.ok and c.props.stage == 'ready' then nOk = nOk + 1 end end end
  M._aiStatus = string.format('%d cars with a driver', nOk) .. ((n > nOk) and string.format(' (%d more need a reload / respawn to get the driver pieces)', n - nOk) or '')
  M._perf = string.format('%.2f ms per frame: you %.2f, AI drivers %.2f', perf.player + perf.ai, perf.player, perf.ai)
  -- (every PERF_LOG_T seconds in beamng.log: the frame rate and what this mod costs of it)
  perf.logT = (perf.logT or 0) + dt
  perf.fT, perf.fN = (perf.fT or 0) + dt, (perf.fN or 0) + 1
  -- (the worst frames: stutters don't show in an average)
  if dt > (perf.fMax or 0) then perf.fMax = dt end
  if dt > 1 / 30 then perf.slow = (perf.slow or 0) + 1 end
  local modMs = (t2 - t0) * 1000
  if modMs > (perf.modMax or 0) then perf.modMax = modMs end
  perf.sumP, perf.sumA = (perf.sumP or 0) + (t1 - t0) * 1000, (perf.sumA or 0) + (t2 - t1) * 1000
  if cfg.perfLog ~= false and perf.logT >= PERF_LOG_T then
    local nShown, nPieces = 0, 0
    for _, c in pairs(ctxs) do
      if (not darsIsPlayerCtx(c)) and c.shown then nShown = nShown + 1; nPieces = nPieces + #(c.props and c.props.list or {}) end
    end
    local vSum, vCars = 0, 0
    for _, ms in pairs(SHARED.senderMs or {}) do vSum = vSum + ms; vCars = vCars + 1 end
    local wk = ''
    local w = pid and walkers and walkers[pid]
    if w then
      local pm = SHARED.physMs and SHARED.physMs[pid]
      wk = string.format(' | on foot: motion matching %s, the walker\'s physics-step script %.1f ms a second', (w.mmOn and 'on' or 'off'), pm or -1)
      if w.rag then wk = wk .. ', ragdoll now' end
    end
    local fms = perf.fT * 1000 / max(1, perf.fN)
    log('I', logTag, string.format('Performance (last %.0f s): %.0f fps (%.1f ms a frame) | this mod, game side: %.2f ms a frame - you %.2f, AI / traffic drivers %.2f (%d shown, %d pieces) | inside the cars: %.2f ms a frame over %d cars%s',
      perf.logT, 1000 / max(fms, 0.01), fms, (perf.sumP + perf.sumA + (perf.sumM or 0)) / max(1, perf.fN), perf.sumP / max(1, perf.fN), perf.sumA / max(1, perf.fN), nShown, nPieces, vSum, vCars, wk))
    -- (the steering wheel's straight ahead taken again: how often, how far it had drifted)
    if WHEEL_STATS and WHEEL_STATS.inMax > 0 then
      log('I', logTag, string.format('Steering wheel (last 30 s): steering input up to %.2f, the wheel turned up to %.0f deg',
        WHEEL_STATS.inMax, WHEEL_STATS.angMax))
      WHEEL_STATS.inMax, WHEEL_STATS.angMax = 0, 0
    end
    -- (multiplayer, and the garbage collector: their own line)
    do
      local nMp = 0
      for _, e in pairs(mpPoses or {}) do if e.snaps and #e.snaps > 0 then nMp = nMp + 1 end end
      log('I', logTag, string.format('Performance, multiplayer and memory: multiplayer %.2f ms a frame (%d other player%s on foot) | the whole game\'s Lua made %.0f KB a frame, the mod\'s steady clearing %.2f ms a frame (%s), Lua memory %.0f MB (low %.0f, high %.0f), collector rounds %d (the slowest frame at one %.0f ms)',
        (perf.sumM or 0) / max(1, perf.fN), nMp, nMp == 1 and '' or 's', (perf.sumMade or 0) / max(1, perf.fN), (perf.sumGC or 0) / max(1, perf.fN),
        MOD_GC_STEP and 'on' or 'off', collectgarbage('count') / 1024, (perf.memLo or 0) / 1024, (perf.memHi or 0) / 1024, perf.gcRounds or 0, (perf.gcWorst or 0) * 1000))
      perf.sumM, perf.sumMade, perf.sumGC, perf.memLo, perf.memHi, perf.gcRounds, perf.gcWorst = 0, 0, 0, nil, nil, 0, 0
    end
    -- (the mod's parts: where its time goes - the biggest first)
    local parts = {}
    for nm, ms in pairs(PERF_PARTS or {}) do parts[#parts + 1] = { nm, ms / max(1, perf.fN) } end
    table.sort(parts, function(a, b) return a[2] > b[2] end)
    if #parts > 0 then
      local tx = {}
      for i = 1, min(8, #parts) do tx[#tx + 1] = string.format('%s %.2f', parts[i][1], parts[i][2]) end
      log('I', logTag, 'Performance, the mod on foot (ms a frame): ' .. table.concat(tx, ' | '))
      -- (and each part's worst single frame)
      local pk = {}
      for nm, ms in pairs(PERF_MAX or {}) do pk[#pk + 1] = { nm, ms } end
      table.sort(pk, function(a, b) return a[2] > b[2] end)
      local tx2 = {}
      for i = 1, min(6, #pk) do tx2[#tx2 + 1] = string.format('%s %.1f', pk[i][1], pk[i][2]) end
      local gk = {}
      for nm, kb in pairs(PERF_KB or {}) do gk[#gk + 1] = { nm, kb / max(1, perf.fN) } end
      table.sort(gk, function(a, b) return a[2] > b[2] end)
      local tx3 = {}
      for i = 1, min(8, #gk) do tx3[#tx3 + 1] = string.format('%s %.0f', gk[i][1], gk[i][2]) end
      log('I', logTag, string.format('Performance, stutters: the slowest frame %.0f ms, %d frames over 33 ms (%.1f%%) | the mod\'s slowest frame %.1f ms | garbage made on foot %.0f KB a frame, Lua memory %.0f MB | the worst of each part (ms): %s',
        (perf.fMax or 0) * 1000, perf.slow or 0, 100 * (perf.slow or 0) / max(1, perf.fN), perf.modMax or 0, (perf.kb or 0) / max(1, perf.kbN or 1),
        collectgarbage('count') / 1024, table.concat(tx2, ' | ')))
      log('I', logTag, 'Performance, garbage by part (KB a frame): ' .. table.concat(tx3, ' | '))
    end
    PERF_MAX, PERF_KB, PERF_KB_AT = {}, {}, {}
    perf.fMax, perf.slow, perf.modMax, perf.kb, perf.kbN = 0, 0, 0, 0, 0
    PERF_PARTS = {}
    perf.logT, perf.fT, perf.fN, perf.sumP, perf.sumA = 0, 0, 0, 0, 0
  end
  local restore = playerCtx or (playersCtx[1] and playersCtx[1].pc)
  if restore and current ~= restore then saveCtx(current); useCtx(restore) end
  if fbdTick then local okF, eF = pcall(fbdTick); if not okF and not fbdErr then fbdErr = true; log('W', logTag, 'Full-body driver camera: ' .. tostring(eF)) end end
  -- THE GARBAGE, CLEARED A LITTLE EVERY FRAME: as much as the game's Lua made since the last frame - not let pile
  -- up for the collector to clear in one go (a 20-30 ms freeze now and then, more often the longer you play)
  local kb = collectgarbage('count')
  local made = gcPrevKB and (kb - gcPrevKB) or 0
  if made > 0 then perf.sumMade = (perf.sumMade or 0) + made end
  -- (a round of the collector finished - memory down a lot at once: counted, with the frame time then)
  if made < -10240 then perf.gcRounds = (perf.gcRounds or 0) + 1; if dt > (perf.gcWorst or 0) then perf.gcWorst = dt end end
  if MOD_GC_STEP then
    if made > 0 then
      local g0 = tick()
      collectgarbage('step', math.min(MOD_GC_STEP_MAX, made * MOD_GC_STEP_K))
      perf.sumGC = (perf.sumGC or 0) + (tick() - g0) * 1000
      kb = collectgarbage('count')
    end
  end
  gcPrevKB = kb
  if not perf.memLo or kb < perf.memLo then perf.memLo = kb end
  if not perf.memHi or kb > perf.memHi then perf.memHi = kb end
  pcall(dropWatch, dtReal or dt, modMs, mpMsF, made, pid)
  pcall(speedWatch, dtReal or dt, pid)
  pcall(hitchEnd, modMs, made, pid)
end

-- HOW FAST HE REALLY GOES ON FOOT, against what the walk / jog / run asks for: on the ground, keys held, not
-- climbing / jumping / sliding / ragdolling, the speed held a moment (the starts and stops left out) - written
-- every 30 s it's been seen. (0.40's game controller braked our walker: this says whether it's right again)
local spW = { t = 0, held = 0, s = { [0] = 0, 0, 0 }, w = { [0] = 0, 0, 0 }, n = { [0] = 0, 0, 0 } }
-- THE "FULL-BODY DRIVER" CAMERA (core/cameraModes/fullBodyDriver): in the C cycle when the driver is on (and the car
-- has a driver camera to build it on), the one you're in as you get into a car (or spawn in one) - for
-- FBD_SET_FRAMES frames, over the game's own seat camera setting itself; switched off while in it: back to the
-- game's driver camera
FBD_SET_FRAMES = 45
local fbd = { vid = nil, want = 0, logged = {} }
function fbdUiWrap()
  local A = ui_appLayouts
  if not A or A._darsWrapped then return end
  local oc, gm = A.onCameraChanged, A.getPlayerCameraModes
  if type(oc) == 'function' then
    A.onCameraChanged = function(player, camName, ...)
      local n = camName or (core_camera and core_camera.getActiveCamName and core_camera.getActiveCamName(player or 0))
      if n == FBD_CAM then camName = 'driver' end
      return oc(player, camName, ...)
    end
  end
  if type(gm) == 'function' then
    A.getPlayerCameraModes = function(...)
      local r = gm(...)
      if type(r) == 'table' then for _, m in ipairs(r) do if type(m) == 'table' and m.name == FBD_CAM then m.name = 'driver' end end end
      return r
    end
  end
  A._darsWrapped = true
end
-- THE GAME'S VEHICLE TRIGGERS (0.40) treat the in-car cameras by name: "driver" / "occupant.*" pick controls
-- within 3 m, every other camera out to 50 m. Ours isn't one of those names: its aim reached out of the cab,
-- and the trigger names / highlights flickered on and off. The trigger code alone is told our camera is the
-- car's own driver camera (its "occupant.FL" or the like) - asked from anywhere else, it's still ours
FBD_TRIG_AS_DRIVER = true
function fbdTrigWrap()
  local cc = core_camera
  if not FBD_TRIG_AS_DRIVER or not cc or cc._darsTrigWrapped or type(cc.getActiveCamName) ~= 'function' then return end
  local orig = cc.getActiveCamName
  local dbg = debug and debug.getinfo
  if not dbg then return end
  cc.getActiveCamName = function(player, ...)
    local n = orig(player, ...)
    if n == FBD_CAM then
      local okI, info = pcall(dbg, 2, 'S')
      local src = okI and info and info.source or ''
      if src:find('vehicleTriggers', 1, true) then
        local okD, dn = pcall(function()
          local vid = be:getPlayerVehicleID(player or 0)
          return cc.getDriverCameraNameById and cc.getDriverCameraNameById(vid)
        end)
        if okD and type(dn) == 'string' and dn ~= '' then return dn end
        return 'driver'
      end
    end
    return n
  end
  cc._darsTrigWrapped = true
  log('I', logTag, 'Full-body driver camera: the game\'s vehicle triggers treat it as the car\'s own driver camera')
end
FBD_COCKPIT_UI = true                    -- the HUD apps set to hide in the cockpit hidden in the Full-body driver camera too
local FBD_BY = {}                         -- player -> { vid, want, logged, uiN } (multiseat: per player)
function fbdTick()
  if not (core_camera and core_camera.getCameraDataById and be) then return end
  -- (multiseat: every player's own view context / vehicle / driver camera)
  for _, p in ipairs(darsPlayers()) do
    local st = FBD_BY[p]
    if not st then st = { vid = nil, want = 0, logged = {}, uiN = 0 }; FBD_BY[p] = st end
    local ctxId = darsPlayerCtxId(p)
    local vid = be:getPlayerVehicleID(p)
    if vid and vid >= 0 then
      local cams = core_camera.getCameraDataById(vid, ctxId)
      local mine = cams and cams[FBD_CAM]
      if mine then
        local veh = darsPlayerVeh(p)
        local walker = veh and tostring(veh:getJBeamFilename()) == 'unicycle'
        local dn = core_camera.getDriverCameraNameById and core_camera.getDriverCameraNameById(vid, ctxId)
        local cfgP = (playerCtxs and playerCtxs[p] and playerCtxs[p].cfg) or cfg
        local on = cfgP and cfgP.enabled ~= false and not walker and dn ~= nil
        -- (you in another seat - a passenger: the full-body camera is the driver's seat's; that seat's own camera kept)
        local ps, pcn
        if passengerSeatOf then local okPS; okPS, ps, pcn = pcall(passengerSeatOf, vid, p); if not okPS then ps = nil end end
        local fakeSeat = darsIsDarsSeat and darsIsDarsSeat(ps) or false
        -- (a passenger in a real seat: the seat's own occupant camera (the game's); in one of DARS's made-up seats
        -- (seatless old cars): our full-body camera, shifted to that seat by getPaxSeatOffset)
        if ps and not fakeSeat then on = false end
        mine.hidden = not on
        local active = core_camera.getActiveCamName and core_camera.getActiveCamName(p)
        if ps and fakeSeat then
          st.vid, st.want = vid, 0
          if on and active ~= FBD_CAM then pcall(core_camera.setByName, p, FBD_CAM) end
        elseif ps then
          st.vid, st.want = vid, 0
          local pname = pcn or ('occupant.' .. tostring(ps))
          if active == FBD_CAM then pcall(core_camera.setByName, p, pname) end
          -- (that seat's camera given your field of view too (the DARS camera page), as the full-body camera has it)
          local pc = cams[pname]
          if type(pc) == 'table' and not rawget(pc, '_daFov') and type(pc.update) == 'function' then
            local orig = pc.update
            pc._daFov = true
            pc.update = function(self, data, ...)
              local r = orig(self, data, ...)
              local da = driverArms
              if da and da.getCameraFov and data and data.res then
                local okF, f = pcall(da.getCameraFov, p)
                if okF and f then data.res.fov = f end
              end
              return r
            end
          end
        else
          if vid ~= st.vid then st.vid, st.want = vid, (on and FBD_SET_FRAMES or 0) end
          -- (the game's HUD apps set to hide in the cockpit - the tacho, the boost gauge, any you've marked: hidden in
          -- ours too. The game's UI only counts its own driver / occupant cameras as the cockpit: its own app-layout
          -- extension's report of the camera to the UI is wrapped (at run time, the game's file untouched) to call this
          -- one a driver camera - told once as it switches, as the game does. Telling the UI every second instead made
          -- its overlay - the vehicle trigger buttons with it - redraw over and over: flickering, and hitches)
          if fbdTrigWrap then pcall(fbdTrigWrap) end
          if FBD_COCKPIT_UI then
            fbdUiWrap()
            -- (a few times just after it switches - in case the game's own report lands after this one - then never)
            if active == FBD_CAM then
              st.uiN = (st.uiN or 0) + 1
              local n = st.uiN
              if (n == 1 or n == 3 or n == 10 or n == 30) and guihooks and guihooks.trigger then
                pcall(guihooks.trigger, 'PlayerCameraModeChanged', { player = p, name = 'driver' })
              end
            else st.uiN = 0 end
          end
          if not on and active == FBD_CAM and dn then pcall(core_camera.setByName, p, dn)
          elseif st.want > 0 then
            st.want = st.want - 1
            if on and active ~= FBD_CAM then
              pcall(core_camera.setByName, p, FBD_CAM)
              if not st.logged[vid] then st.logged[vid] = true; log('I', logTag, 'Full-body driver camera: on (built on the car\'s ' .. tostring(dn) .. ')') end
            end
          end
        end
      end
    end
  end
end

function speedWatch(dt, pid)
  spW.t = spW.t + (dt or 0)
  local w = pid and walkers and walkers[pid]
  if w and w.vWorld and moveWanted and not (w.rag or w.climb or w.jump or w.slide or w.landC or w.inAir or w.car or w.crouch) then
    local _, _, sp, g = moveWanted(w)
    if sp and sp > 0.5 and g then
      spW.held = spW.held + (dt or 0)
      if spW.held > 1.0 then
        local v = w.vWorld
        spW.s[g] = (spW.s[g] or 0) + math.sqrt(v.x * v.x + v.y * v.y) * dt
        spW.w[g] = (spW.w[g] or 0) + sp * dt
        spW.n[g] = (spW.n[g] or 0) + dt
      end
    else spW.held = 0 end
  else spW.held = 0 end
  -- (far faster than any gait on the ground, not thrown by anything of the mod's: said with what he was doing -
  -- the bursts of speed running)
  if w and w.vWorld and not (w.rag or w.climb or w.car or w.sdive or w.inAir) then
    local v = w.vWorld
    local hs = math.sqrt(v.x * v.x + v.y * v.y)
    if hs > (DRIVE_SPEED and DRIVE_SPEED[2] or 5.85) + 2.5 then spW.fastT = (spW.fastT or 0) + (dt or 0) else spW.fastT = 0 end
    if spW.fastT > 0.15 and (w.clock or 0) - (spW.fastLog or -99) > 5 then
      spW.fastLog = w.clock or 0
      local inp = walkerInput and walkerInput[w.vid] or {}
      log('W', logTag, string.format('On foot: going %.1f m/s on the ground (%.1f up) - keys %.1f %.1f, tier %s, on something %s, touching %s, %.2f m over the ground | jump %s, landing %s, slide %s, crouch %s, %.1f s since a landing',
        hs, v.z, inp.x or 0, inp.y or 0, tostring(walkerTier and walkerTier[w.vid]), tostring(w.onThing), tostring(walkerContact and walkerContact[w.vid]), w.hAbove or -1,
        tostring(w.jump and (w.jump.phase or true)), tostring(w.landC and w.landC.clip and w.landC.clip.name or w.landC ~= nil), tostring(w.slide ~= nil), tostring(w.crouch), w.sinceLand or -1))
    end
  end
  if spW.t < 30 then return end
  spW.t = 0
  local tx = {}
  local names = { [0] = 'walk', 'jog', 'run' }
  for g = 0, 2 do
    if (spW.n[g] or 0) > 0.5 then
      tx[#tx + 1] = string.format('%s %.2f m/s (asked %.2f, %.0f%%, over %.0f s)', names[g], spW.s[g] / spW.n[g], spW.w[g] / spW.n[g],
        100 * spW.s[g] / math.max(1e-6, spW.w[g]), spW.n[g])
    end
    spW.s[g], spW.w[g], spW.n[g] = 0, 0, 0
  end
  if #tx > 0 then log('I', logTag, 'On foot, how fast he really goes: ' .. table.concat(tx, ' | ')) end
end

-- A SINGLE LONG FRAME, CAUGHT: the time from one frame's start to the next by the clock (the game's own frame
-- time is smoothed - a 20 ms frame of the mod's showed as a 10 ms frame), and when one is over HITCH_MS, what
-- that frame held: the mod's time in it and its biggest parts, the garbage made, a collector round, what he
-- was doing. Mostly to find what's behind a stutter at one moment (a dive's landing, say)
HITCH_MS = 20
HITCH_LOG_MAX = 150                      -- (lines at most, a session)
local hT, hN, hLogT = nil, 0, -9
local hPrev = { mod = 0, made = 0, pid = nil }
local function walkerDoing(pid)
  local w = pid and walkers and walkers[pid]
  if not w then return 'in a car' end
  local t = {}
  pcall(function()
    if w.rag then t[#t + 1] = 'ragdoll' end
    if w.climb then t[#t + 1] = 'climbing' end
    if w.jump then t[#t + 1] = 'jumping' .. ((type(w.jump) == 'table' and w.jump.clip and w.jump.clip.name) and (' (' .. w.jump.clip.name .. ')') or '') end
    if w.landC then t[#t + 1] = 'landing ' .. tostring(w.landC.clip and w.landC.clip.name) .. string.format(' f%.0f', w.landC.f or 0) end
    if w.slide then t[#t + 1] = 'sliding' end
    if w.sdive then t[#t + 1] = 'camera dive (' .. tostring(w.sdive.phase) .. ')' end
    if w.emote then t[#t + 1] = 'an emote' end
    if w.blendOff then t[#t + 1] = 'blending out of something' end
    t[#t + 1] = string.format('moving %.1f m/s', w.vWorld and w.vWorld:length() or 0)
  end)
  return 'on foot: ' .. table.concat(t, ', ')
end
function hitchCheck()
  local t = os.clock()
  local last = hT
  hT = t
  if not last then return end
  local ms = (t - last) * 1000
  if ms < HITCH_MS or hN >= HITCH_LOG_MAX or t - hLogT < 0.25 or ms > 5000 then return end
  hN, hLogT = hN + 1, t
  local parts = {}
  for nm, v in pairs(PERF_PREV) do if v > 0.5 then parts[#parts + 1] = { nm, v } end end
  table.sort(parts, function(a, b) return a[2] > b[2] end)
  local tx = {}
  for i = 1, math.min(4, #parts) do tx[#tx + 1] = string.format('%s %.1f', parts[i][1], parts[i][2]) end
  local g = hPrev.gc
  -- (the mod's other per-frame work - its window, the emote wheel, reading clips ahead - and the app's poll)
  local extra = ''
  if (UPD_MS or 0) > 1 then extra = extra .. string.format(', its other work %.1f ms', UPD_MS) end
  if UI_POLL and UI_POLL.t and UI_POLL.t > last then extra = extra .. string.format(', the app\'s poll %.1f ms (%s, %.0f KB)', UI_POLL.ms or 0, UI_POLL.full and 'all of it' or 'status only', UI_POLL.kb or 0) end
  log('I', logTag, string.format('Hitch: a %.0f ms frame | the mod %.1f ms of it%s%s | the game\'s Lua made %.0f KB then%s%s | %s',
    ms, hPrev.mod, #tx > 0 and (' (' .. table.concat(tx, ', ') .. ')') or '', extra, math.max(0, hPrev.made), hPrev.made < -10240 and ', a collector round finished then' or '',
    g and string.format(', the collector ran inside "%s" (%.1f MB cleared, that part %.1f ms)', g[1], g[2] / 1024, g[3]) or '',
    walkerDoing(hPrev.pid)))
end
function hitchEnd(modMs, made, pid)
  hPrev.mod, hPrev.made = modMs or 0, made or 0
  hPrev.gc = PERF_GC_PART
  PERF_GC_PART = nil
  hPrev.pid = pid                        -- (what he was doing: looked at only when there's a hitch to write down)
  -- (this frame's parts kept as the last frame's; the table they go in emptied, not made anew)
  PERF_PREV, PERF_FRAME = PERF_FRAME, PERF_PREV
  for k in pairs(PERF_FRAME) do PERF_FRAME[k] = nil end
end

-- A SUDDEN DROP IN FRAME RATE, CAUGHT AS IT HAPPENS: the 30 s lines only show the average. Second by second,
-- against the usual; when a second comes in well under it, what was different then is written down, and how
-- long it lasted when it's back. And every DROP_GROW_T seconds, how much there is of what could pile up
DROP_K = 0.75                            -- (a second under this share of the usual frame rate: a drop)
DROP_BACK_K = 0.9                        -- (back over this share: over)
DROP_MIN_FPS = 70                        -- (the usual this high at least - not when it's already low)
DROP_LOG_MAX = 60                        -- (drops written down at most, a session)
DROP_GROW_T = 120
DROP_FALL = 0.005                        -- (the usual frame rate's share of a lower second taken in: ~0.5% a second)
local dw = { t = 0, n = 0, mod = 0, mp = 0, made = 0, gc = 0 }
local dUsual = nil                       -- (the usual: fps, mod ms, multiplayer ms, Lua made KB, vehicles)
local dIn, dLogged, dGrowT = nil, 0, 0
local function nVehicles()
  local ok, vs = pcall(function() return getAllVehicles and getAllVehicles() or {} end)
  return ok and #vs or -1
end
local function youNow(pid)
  local w = pid and walkers and walkers[pid]
  if not w then return 'in a car' end
  local v = w.vWorld and w.vWorld:length() or 0
  return string.format('on foot%s, moving %.1f m/s', w.rag and ' (ragdoll)' or '', v)
end
function dropWatch(dt, modMs, mpMs, made, pid)
  dw.t, dw.n = dw.t + (dt or 0), dw.n + 1
  dw.mod, dw.mp = dw.mod + (modMs or 0), dw.mp + (mpMs or 0)
  if (made or 0) > 0 then dw.made = dw.made + made end
  if (made or 0) < -10240 then dw.gc = dw.gc + 1 end
  dGrowT = dGrowT + (dt or 0)
  if dGrowT >= DROP_GROW_T then
    dGrowT = 0
    local nCtx, nWalk, nMp = 0, 0, 0
    for _ in pairs(ctxs) do nCtx = nCtx + 1 end
    for _ in pairs(walkers or {}) do nWalk = nWalk + 1 end
    for _ in pairs(mpPoses or {}) do nMp = nMp + 1 end
    -- (not the world's object count: listing its ~18000 objects was itself a hitch every 2 minutes)
    local cc = (climbCacheCounts and select(2, pcall(climbCacheCounts))) or ''
    log('I', logTag, string.format('Performance, what\'s piled up: %d vehicles | the mod: %d drivers kept, %d walkers, %d other players\' characters%s',
      nVehicles(), nCtx, nWalk, nMp, type(cc) == 'string' and cc ~= '' and (', ' .. cc) or ''))
  end
  if dw.t < 1.0 then return end
  local s = { fps = dw.n / dw.t, mod = dw.mod / dw.n, mp = dw.mp / dw.n, made = dw.made / dw.n, gc = dw.gc, veh = nVehicles() }
  dw.t, dw.n, dw.mod, dw.mp, dw.made, dw.gc = 0, 0, 0, 0, 0, 0
  if not dUsual then dUsual = s; return end
  if not dIn then
    if dUsual.fps >= DROP_MIN_FPS and s.fps < dUsual.fps * DROP_K then
      dIn = { t0 = os.clock(), n = 0, fps = 0, worst = s.fps, usual = dUsual, first = s }
      dLogged = dLogged + 1
      if dLogged <= DROP_LOG_MAX then
        local u = dUsual
        log('I', logTag, string.format('Frame drop: %.0f fps this second (usually %.0f) | the mod %.2f ms a frame (usually %.2f), multiplayer %.2f (usually %.2f) | the whole game\'s Lua made %.0f KB a frame (usually %.0f), collector rounds %d | %d vehicles (usually %d) | you: %s',
          s.fps, u.fps, s.mod, u.mod, s.mp, u.mp, s.made, u.made, s.gc, s.veh, u.veh, youNow(pid)))
      end
    else
      -- (the usual: followed only by seconds that aren't a drop. Its frame rate rises quickly but falls only
      -- very slowly - DROP_FALL a second - so a slide from 145 to 85 over half a minute is caught, not taken
      -- as the new usual on the way down)
      local k = 0.1
      for _, f in ipairs({ 'mod', 'mp', 'made' }) do dUsual[f] = dUsual[f] + (s[f] - dUsual[f]) * k end
      if s.fps > dUsual.fps then dUsual.fps = dUsual.fps + (s.fps - dUsual.fps) * 0.2
      else dUsual.fps = dUsual.fps + (s.fps - dUsual.fps) * DROP_FALL end
      dUsual.veh = s.veh
    end
  else
    if s.fps < dIn.worst then dIn.worst = s.fps end
    if s.fps < dIn.usual.fps * DROP_BACK_K then dIn.n, dIn.fps = dIn.n + 1, dIn.fps + s.fps end
    if os.clock() - dIn.t0 > 90 and s.fps < dIn.usual.fps * DROP_BACK_K then
      -- (a minute and a half on: this is the new usual - written down once, and followed from here)
      if dLogged <= DROP_LOG_MAX then
        log('I', logTag, string.format('Frame drop: still low after %.0f s - %.0f fps on average then (the lowest %.0f), taken as the usual from here | you: %s',
          os.clock() - dIn.t0, dIn.fps / max(1, dIn.n), dIn.worst, youNow(pid)))
      end
      dUsual = s; dIn = nil
    elseif s.fps >= dIn.usual.fps * DROP_BACK_K then
      if dLogged <= DROP_LOG_MAX then
        log('I', logTag, string.format('Frame drop over: lasted %.0f s, %.0f fps on average then (the lowest %.0f) - now %.0f | you: %s',
          os.clock() - dIn.t0, dIn.n > 0 and dIn.fps / dIn.n or dIn.first.fps, dIn.worst, s.fps, youNow(pid)))
      end
      dIn = nil
    end
  end
end
-- (off: tried - clearing a little every frame only finished the collector's rounds more often, and each round's
-- last step is the 20 ms freeze: more of them, not fewer. Less garbage made is what helps)
MOD_GC_STEP = false
MOD_GC_STEP_K = 1.0                      -- (cleared a frame: this share of what was made, KB)
MOD_GC_STEP_MAX = 2048                   -- (at most this much in one frame, KB)
gcPrevKB = nil
M.onPreRender = function(...)
  local ok, err = pcall(preRenderAll, ...)
  if not ok then log('E', logTag, 'Error: ' .. tostring(err)) end
end
M.onUpdate = onUpdate

-- vehicle callbacks go to that car's driver
for _, name in ipairs({ 'onSteer', 'onPedals', 'onSenderState', 'onAccel', 'onHandbrake', 'onGear', 'onLever', 'getCameraLean', 'getCameraAim', 'onCrash' }) do
  local fn = M[name]
  M[name] = function(vid, ...) return inCtx(vid, fn, vid, ...) end
end

M.onVehicleSwitched = function(oldId, newId)
  if occBump then occBump() end                                    -- (the game seats you and puts its driver back: ours hides it again)
  -- the car we left keeps its driver (as an AI / parked car); the new one uses its own
  local c = newId and ctxs[newId]
  if c then c.shown = false end
  -- (left with unsaved changes: the app asks - Save / Discard - for that car)
  local oc = oldId and ctxs[oldId]
  if oc and oc.state and oc.state.model and tostring(oc.state.model) ~= 'unicycle' then
    local okD, d = pcall(inCtx, oldId, function() return cfgDirty and cfgDirty() end)
    if okD and d then
      leftDirty = { vid = oldId, model = oc.state.model, name = oc.state.configName }
      -- (the HUD app asked there and then; now the DARS tab does - said on screen so it isn't missed)
      if ui_message then pcall(ui_message, 'DARS: you left the ' .. tostring(oc.state.model) .. ' with unsaved changes - open DARS (pause menu) to save or discard them', 6, 'darsLeft') end
    end
  end
end
M.onVehicleSpawned = function(vid)
  -- every car gets the vehicle-side helper: it keeps the driver pieces hidden until used
  local v = scenetree and scenetree.findObjectById and scenetree.findObjectById(vid)
  if v and v.queueLuaCommand then v:queueLuaCommand('extensions.load("driverArmsSender")') end
  SHARED.spawnedAt[vid] = clock
  occDirty[vid] = clock                                            -- (the game's seated driver put in it: ours hides it again)
  -- (its controls' places taken again: a new car / config under the same id - 06_reach)
  if trigLocalCache then local pre = tostring(vid) .. ':'; for k in pairs(trigLocalCache) do if k:sub(1, #pre) == pre then trigLocalCache[k] = nil end end end
  if walkerHideReset then walkerHideReset(vid) end
  if walkerNodeCacheReset then pcall(walkerNodeCacheReset, vid) end
  if walkers and walkers[vid] then walkers[vid] = nil end            -- (respawned: measured afresh - its ground, its ball)
  SHARED.senderSeen[vid] = nil
  SHARED.live[vid] = nil
  local c = ctxs[vid]
  if c then
    inCtx(vid, function()
      state.vid = nil
      propsReset()
      if state.occMeshes then state.occMeshes[vid] = nil end      -- (its meshes found again: a new car may name them otherwise)
      if state.occSwap and state.occSwap[vid] then state.occSwap[vid].recheck = true end   -- (its seat looked at again: 39_occupant)
    end)
  end
end
M.onVehicleResetted = function(vid)
  occDirty[vid] = clock                                            -- (the game's seated driver back in it: ours hides it again)
  if walkers and walkers[vid] and botOnReset then pcall(botOnReset, walkers[vid]) end
  inCtx(vid, function()
    if vid == state.vid then resetHands(state.hands, cfg.gripAngle); state.shiftT = nil; state.wRef = nil; state.crash, state.crashOut = nil, nil end
    pcall(propsDirty)
  end)
end
-- (the walker's own word of its reset - the vehicle side's onReset - in case the game's doesn't reach here)
M.onWalkerReset = function(vid)
  local w = walkers and walkers[vid]
  if w and botOnReset and (w.clock or 0) - (w.resetT or -9) > 0.2 then pcall(botOnReset, w) end
end
M.onVehicleDestroyed = function(vid)
  occDirty[vid] = nil
  if walkerHideReset then walkerHideReset(vid) end
  SHARED.steer[vid], SHARED.lastMsg[vid], SHARED.gear[vid], SHARED.live[vid], SHARED.senderMs[vid] = nil, nil, nil, nil, nil
  pcall(aggroForget, vid)
  if climbCacheForget then pcall(climbCacheForget, vid) end
  if climbVehForget then pcall(climbVehForget, vid) end
  local c = ctxs[vid]
  if c then
    inCtx(vid, function() propsReset(); state.vid = nil end)
    if not darsIsPlayerCtx(c) then ctxs[vid] = nil end
  end
end
-- (debug / tests: the multiseat state as a table / JSON - player vehicles, contexts, walkers, guns, health)
function M._msDump()
  local out = { players = darsPlayers(), isMulti = darsIsMulti(), byPlayer = {}, frame = frameNo,
                models = (skinDrvDebug and skinDrvDebug()) or {} }
  for _, p in ipairs(out.players) do
    local v = darsPlayerVeh(p)
    local vid = v and v:getId()
    local c = playerCtxs[p]
    local w = vid and walkers and walkers[vid]
    out.byPlayer[tostring(p)] = {
      vid = vid, jb = v and tostring(v:getJBeamFilename()) or nil,
      ctx = c ~= nil, isAI = c and c.state.isAI or nil, passenger = c and c.state.passenger or nil,
      skinOn = c and c.state.skinOn or nil, walker = w ~= nil, wplayer = w and w.player or nil,
      gun = w and w.gun and { want = w.gun.want, wi = w.gun.wi, ammo = w.gun.ammo, trigger = w.gun.trigger } or nil,
      hp = w and w.hp or nil, dead = w and w.dead or nil,
      cam = darsCamName(p), camCtx = darsPlayerCtxId(p),
      pax = PAX_BY[p] and PAX_BY[p].vid or nil, pending = CAR_PENDING_BY[p] ~= nil, hold = CAR_HOLD_BY[p] ~= nil,
    }
  end
  return out
end
function M._msJson() local ok, r = pcall(function() return jsonEncode(M._msDump()) end); return ok and r or ('err ' .. tostring(r)) end
M.onExtensionLoaded = function() log('I', logTag, 'driverArms loaded') end

-- the mod switched off in the mod manager: its files are gone, so put everything back the way
-- the game had it (driver pieces hidden, car-side helper and its hooks removed, angry AI back
-- to normal, no guides or stand-in arms drawn) and unload
local function shutdown()
  M._unloading = true
  pcall(function() for vid, a in pairs(aggro or {}) do if a.stage > 0 or a.mode then aggroCalm(vid) end end end)
  for vid, c in pairs(ctxs) do
    local v = scenetree and scenetree.findObjectById and scenetree.findObjectById(vid)
    if v then
      saveCtx(current); useCtx(c)
      pcall(propsSendVisible, v, false)
      pcall(propsSendHead, v, false)
      if c.state.react and c.state.react.horn then pcall(function() v:queueLuaCommand('if electrics and electrics.horn then electrics.horn(false) end') end) end
      saveCtx(c)
    end
  end
  pcall(destroyMeshes)
  pcall(walkCamUnhook)
  if carUnhookWalk then pcall(carUnhookWalk) end
  pcall(function()
    for _, v in ipairs(getAllVehicles and getAllVehicles() or {}) do
      v:queueLuaCommand('local s = extensions.driverArmsSender; if s then if s.setPropsVisible then s.setPropsVisible(false) end; extensions.unload("driverArmsSender") end')
    end
  end)
end
M.onModDeactivated = function(mod)
  local name = type(mod) == 'table' and tostring(mod.modname or mod.modName or ''):lower() or ''
  local path = type(mod) == 'table' and tostring(mod.fullpath or ''):lower() or ''
  if name:find('driverarms', 1, true) or path:find('driverarms', 1, true) then
    -- (another copy of the mod still on - joining a BeamMP server: the server's copy (multiplayer/driverArms.zip)
    -- is switched on, then the local one switched off as 'not on this server'. The same files, still mounted
    -- from the server's copy: staying loaded - unloading here left the mod off for the whole session)
    local other
    pcall(function()
      for mn, md in pairs(core_modmanager and core_modmanager.getMods and core_modmanager.getMods() or {}) do
        local n2 = tostring(mn):lower()
        if md.active and n2 ~= name and (n2:find('driverarms', 1, true) or tostring(md.fullpath or ''):lower():find('driverarms', 1, true)) then other = mn end
      end
    end)
    if other then
      log('I', logTag, 'Mod copy switched off (' .. name .. ') - another copy is still on (' .. tostring(other) .. '): staying loaded')
      return
    end
    log('I', logTag, 'Mod switched off: cleaning up and unloading')
    pcall(shutdown)
    M._unloadNext = true
  end
end
local prevOnUpdate = M.onUpdate
M.onUpdate = function(...)
  local tU = os.clock()
  onUpdateInner(...)
  UPD_MS = (os.clock() - tU) * 1000
end
function onUpdateInner(...)
  if M._unloadNext then
    M._unloadNext = false
    if extensions and extensions.unload then pcall(extensions.unload, 'driverArms') end
    return
  end
  if M._unloading then return end
  -- (getting into / out of cars: the walking-mode key taken over - 19_car)
  if carHookWalk then pcall(carHookWalk) end
  -- (on foot as the character: the snowman kept hidden here too - the game's walking mode shows
  -- the whole walker every frame in the free camera, and its update may come after ours)
  pcall(function()
    for _, p in ipairs(darsPlayers()) do
      local pv = darsPlayerVeh(p)
      if pv and walkerKind and walkerKind(pv) == 'driver' then local tH = perfT(); walkerHideSnowman(pv); perfAdd('hiding the walker mesh', tH) end
    end
  end)
  if prevOnUpdate then return prevOnUpdate(...) end
end
M.onExtensionUnloaded = function() destroyMeshes() end
M.onClientEndMission = function() destroyMeshes() end
M.onClientStartMission = function() destroyMeshes() end
