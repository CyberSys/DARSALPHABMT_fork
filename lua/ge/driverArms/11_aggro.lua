-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 11: aggravation - AI / traffic drivers getting angry and driving like it
-- Loaded by lua/ge/extensions/driverArms.lua; all parts share one environment, so a name
-- defined at the top level of one part is visible in all the others.
local abs, min, max, sin, cos, rad, sqrt, pi, floor = math.abs, math.min, math.max, math.sin, math.cos, math.rad, math.sqrt, math.pi, math.floor
local pairs, ipairs, type, tostring, tonumber, pcall, next = pairs, ipairs, type, tostring, tonumber, pcall, next
local math, table, string = math, table, string

-------------------------------------------------------------------------------
-- Every AI / traffic driver has an anger level (0..100). Being hit, flipped off, honked at or
-- gestured at by the car next to him raises it (more for a hot temper), and it slowly runs
-- out again. The level decides how he drives:
--   stage 1 (30+)  tailgate and harass: sits right on the other car's tail, honks, gestures
--   stage 2 (60+)  pass and cut off: gets alongside, pulls into its lane in front, brake-checks,
--                  then holds it up
--   stage 3 (85+)  road rage: chases it and rubs / pushes it (closing speed is limited: he
--                  backs off whenever he comes in too fast, so no full-speed rams)
-- Traffic cars are driven through the game's own traffic roles (the same way the game does
-- its own "follow / chase after a crash"), and handed back to them when he calms down.
-------------------------------------------------------------------------------
AGGRO_MARK = 'driverArmsAggro'
AGGRO_STAGE = { 30, 60, 85 }
AGGRO_PED_TAIL_T = 18                   -- angry at him on foot: tailing him this long (s) ...
AGGRO_PED_RUN_T = 14                    -- ... or trying to run him down this long
aggro = {}                         -- vid -> { anger, stage, target, ... }
aggroTick = 0
local hornHeld = {}                -- vid -> seconds the horn has been held

local function pcfg() return (playerCtx and playerCtx.cfg) or cfg end
-- what angry drivers do goes to the game log (beamng.log), to find out why one did something odd
local function alog(vid, msg) log('I', logTag, string.format('Aggro %s: %s', tostring(vid), msg)) end
local function vobj(vid) return vid and scenetree and scenetree.findObjectById and scenetree.findObjectById(vid) end
local function vcmd(vid, s)
  local v = vobj(vid)
  if v then pcall(function() v:queueLuaCommand(s) end) end
end
local function vpos(v) local ok, x, y, z = pcall(function() return v:getPositionXYZ() end); if ok and x then return vec3(x, y, z) end end
local function vdir(v)
  local ok, d = pcall(function() return v:getDirectionVector() end)
  if ok and d then return vec3(d.x, d.y, d.z) end
  return vec3(0, 1, 0)
end
local function vvel(v)
  local ok, d = pcall(function() return v:getVelocity() end)
  if ok and d then return vec3(d.x, d.y, d.z) end
  return vec3(0, 0, 0)
end
local function trafficOf(vid)
  if not (gameplay_traffic and gameplay_traffic.getTrafficData) then return nil end
  local ok, d = pcall(gameplay_traffic.getTrafficData)
  return ok and type(d) == 'table' and d[vid] or nil
end
local function playerId()
  local okP, pv = pcall(function() return getPlayerVehicle and getPlayerVehicle(0) end)
  if okP and pv then local okI, id = pcall(function() return pv:getId() end); if okI then return id end end
end

-- temper -> how easily he gets worked up (the shown driver's temper, or one of his own)
local TEMPER_MULT = { calm = 0.6, annoyed = 1.0, angry = 1.5 }
local function entry(vid)
  local a = aggro[vid]
  if not a then
    local c = ctxs[vid]
    local temper = c and c.state and c.state.temper
    if not temper then
      local tv = trafficOf(vid)
      local p = tv and tv.role and tv.role.driver and tv.role.driver.personality
      if p and p.aggression then
        local h = (p.aggression or 0.5) + (p.bravery or 0.5) - (p.patience or 0.5) * 0.5
        temper = (h < 0.55 and 'calm') or (h < 0.85 and 'annoyed') or 'angry'
      else
        local r = math.random()
        temper = (r < 0.3 and 'calm') or (r < 0.65 and 'annoyed') or 'angry'
      end
      if c and c.state then c.state.temper = temper end
    end
    a = { anger = 0, stage = 0, temper = temper, quiet = 0 }
    aggro[vid] = a
  end
  return a
end

-- someone (src) annoyed vid by this much (before his temper)
function aggroProvoke(vid, src, amount, why)
  local P = pcfg()
  if P.aggro == false or not vid or vid == src then return end
  local pid = playerId()
  if vid == pid then return end                                  -- never the player's car
  if mpRemotePlayerCar and mpRemotePlayerCar(vid) then return end -- (nor another player's)
  if src ~= pid and P.aggroAI == false then return end           -- AI provoking AI: off
  local a = entry(vid)
  if src ~= pid then amount = amount * 0.6 end                   -- other AI: a bit less than you
  amount = amount * (TEMPER_MULT[a.temper] or 1) * (P.aggroEase or 1)
  a.anger = min(100, a.anger + amount)
  a.quiet = 0
  -- he's angry with whoever provoked him last (and a lot)
  if not a.target or a.stage == 0 or amount >= 10 then a.target = src end
  a.why = why
  -- (at him on foot: tailing him, or running him down)
  if why == 'pedTail' or why == 'pedRunOver' then
    a.ped, a.pedT = (why == 'pedRunOver') and 'run' or 'tail', 0
    a.target = src
  end
  -- rear-ended: he takes off. And from you: a gesture or a touch makes him take off too, fast,
  -- unless he's already worked up (then he stays and fights: tailgating, shoves, cutting in)
  if why == 'hitRear' or (src == pid and (why == 'gesture' or why == 'hit') and a.anger < AGGRO_STAGE[2]) then
    a.fleeUntil = max(a.fleeUntil or 0, clock + 10 + math.random() * 5)
  end
  -- the driver shows it straight away (if he's shown and free)
  local c = ctxs[vid]
  if c and c.shown and c.state and c.state.ok and not c.state.crash and not c.state.react
     and not (c.state.reactUntil and c.state.time < c.state.reactUntil) and why ~= 'hit' then
    local kind
    if a.anger >= AGGRO_STAGE[1] then
      kind = pickWeighted({ flip = 0.35, slam = 0.25, rage = 0.2, horn = 0.2 })
    elseif a.anger >= 12 then
      kind = pickWeighted({ wth = 0.4, horn = 0.35, flip = 0.25 })
    end
    if kind then inCtx(vid, function() startReaction(kind, src, a.anger >= AGGRO_STAGE[1]) end) end
  end
end

-- a shot near him (the walker's pistol - 34_pistol): he takes off, away from you, for about secs
function aggroFlee(vid, secs)
  local P = pcfg()
  if P.aggro == false or not vid then return end
  local pid = playerId()
  if not pid or vid == pid then return end
  if mpRemotePlayerCar and mpRemotePlayerCar(vid) then return end
  local a = entry(vid)
  a.target, a.quiet, a.ped = pid, 0, nil
  a.fleeUntil = max(a.fleeUntil or 0, clock + (secs or 12) + math.random() * 4)
end

-- the car right in front of src (or beside it, close), within maxD
function aggroTargetAhead(srcVid, maxD, sideD)
  local sv = vobj(srcVid)
  if not sv then return nil end
  local sp, sd = vpos(sv), vdir(sv)
  if not sp then return nil end
  local best, bestS
  local okV, vehs = pcall(function() return getAllVehicles and getAllVehicles() or {} end)
  for _, v in ipairs(okV and vehs or {}) do
    local okI, id = pcall(function() return v:getId() end)
    if okI and id and id ~= srcVid then
      local p = vpos(v)
      if p then
        local r = p - sp
        local d = r:length()
        if d > 0.5 and d < maxD then
          local fwd = r:dot(sd) / d
          local ok = fwd > 0.6 or (sideD and d < sideD and fwd > -0.3)
          if ok then
            local s = d - fwd * 5
            if not bestS or s < bestS then best, bestS = id, s end
          end
        end
      end
    end
  end
  return best
end

-- a hit on any car (shown driver or not): who did it, from behind?, and he gets angry / flees
local lastHit = {}
function aggroHit(vid, ax, ay, az, kx, ky)
  local P = pcfg()
  if P.aggro == false or vid == playerId() then return end
  local hx, hy = ax or 0, ay or 0
  if kx and ky and (kx * kx + ky * ky) > 0.25 then hx, hy = kx, ky end
  local hg = sqrt(hx * hx + hy * hy) / 9.81
  if hg < (P.aiReactMin or 0.5) then return end
  if lastHit[vid] and clock - lastHit[vid] < 0.4 then return end   -- (one hit reported a few times)
  lastHit[vid] = clock
  local me = vobj(vid)
  local mp = me and vpos(me)
  if not mp then return end
  local push = vec3(-hx, -hy, 0) * (1 / max(1e-6, sqrt(hx * hx + hy * hy)))   -- toward whoever hit us
  local best, bestS
  local okV, vehs = pcall(function() return getAllVehicles and getAllVehicles() or {} end)
  for _, v in ipairs(okV and vehs or {}) do
    local okI, id = pcall(function() return v:getId() end)
    if okI and id and id ~= vid then
      local p = vpos(v)
      if p then
        local d = vec3(p.x - mp.x, p.y - mp.y, 0)
        local dist = d:length()
        if dist < 10 and dist > 0.1 then
          local c = (d * (1 / dist)):dot(push)
          if c > 0.2 then
            local sc = c - dist * 0.08
            if not bestS or sc > bestS then best, bestS = id, sc end
          end
        end
      end
    end
  end
  if not best then return end
  local f = vdir(me); f = vec3(f.x, f.y, 0)
  local why = (f:length() > 0.1 and (push * -1):dot(f * (1 / f:length())) > 0.6) and 'hitRear' or 'hit'
  aggroProvoke(vid, best, (hg >= 2) and 40 or 25, why)
end
do
  local prevOnCrash = M.onCrash
  M.onCrash = function(vid, ...)
    pcall(aggroHit, vid, ...)
    return prevOnCrash(vid, ...)
  end
end

-- the player flipped off / gestured
-- the car the camera's looking at (from his car, within maxD; the nearest to the line of sight)
function aggroTargetLook(srcVid, maxD, minCos)
  local sv = vobj(srcVid)
  if not (sv and core_camera) then return nil end
  local sp = vpos(sv)
  local okF, c = pcall(function()
    if core_camera.getForward then return core_camera.getForward() end
    if core_camera.getQuat then return quat(core_camera.getQuat()) * vec3(0, 1, 0) end
  end)
  if not (sp and okF and c and c.x) then return nil end
  local cf = vec3(c.x, c.y, c.z)
  local best, bestS
  local okV, vehs = pcall(function() return getAllVehicles and getAllVehicles() or {} end)
  for _, v in ipairs(okV and vehs or {}) do
    local okI, id = pcall(function() return v:getId() end)
    if okI and id and id ~= srcVid then
      local p = vpos(v)
      if p then
        local r = p - sp
        local d = r:length()
        if d > 0.5 and d < maxD then
          local cs = r:dot(cf) / d
          if cs > (minCos or 0.8) then
            local s = d * (2 - cs)
            if not bestS or s < bestS then best, bestS = id, s end
          end
        end
      end
    end
  end
  return best
end
function aggroPlayerGesture(kind, again)
  local pid = playerId()
  local t = pid and (aggroTargetLook(pid, 40, 0.8) or aggroTargetAhead(pid, 35, 9))
  if t then aggroProvoke(t, pid, again and 10 or 28, 'gesture') end
end

-- a horn (any car's) went on / off
function M.onHorn(vid, on)
  if on then
    hornHeld[vid] = 0
    local t = aggroTargetAhead(vid, 25, 8)
    if t then aggroProvoke(t, vid, 8, 'horn') end
  else
    hornHeld[vid] = nil
  end
end

-- AI driver vid reacted (gesture / horn) at other: other takes it badly too (AI vs AI)
function aggroFromReaction(vid, other, kind)
  if not other then return end
  local AMT = { flip = 20, slam = 14, horn = 8, rage = 15, wth = 8, handsup = 0 }
  local amt = AMT[kind] or 0
  if amt <= 0 then return end
  local a, b = vobj(vid), vobj(other)
  local pa, pb = a and vpos(a), b and vpos(b)
  if not (pa and pb) or (pa - pb):length() > 20 then return end
  aggroProvoke(other, vid, amt, 'gesture')
end

function aggroForget(vid)
  aggro[vid] = nil
  hornHeld[vid] = nil
  for _, a in pairs(aggro) do if a.target == vid then a.target = nil end end
end

-- does this car drive itself (AI on)? traffic: the traffic data says; others: asked once
function M.onAiMode(vid, mode)
  local a = aggro[vid]
  if a then a.aiMode = tostring(mode or 'disabled') end
end
local function aiDriven(vid, a)
  local tv = trafficOf(vid)
  if tv then return tv.isAi ~= false, tv end
  if a.aiMode == nil and (a.askedAt or -9) < clock - 5 then
    a.askedAt = clock
    vcmd(vid, 'obj:queueGameEngineLua("if driverArms and driverArms.onAiMode then driverArms.onAiMode(" .. objectId .. ",\'" .. tostring(ai and ai.mode or "disabled") .. "\') end")')
  end
  local m = a.aiMode
  return m ~= nil and m ~= 'disabled' and m ~= 'manual' and m ~= 'script' and m ~= 'stop', nil
end

-- driving commands -------------------------------------------------------------------
-- Switching the AI with ai.setMode() throws its map and route away: it brakes until it has
-- planned a new one. Chase and follow are the same driving code with a different target
-- distance, so between those two the mode is switched in place (ai.mode) and the route carries
-- on. Any other change (traffic <-> chase / follow / flee) must go through ai.setMode(): each of
-- those keeps its own route state, and switching in place there breaks the AI (the game's
-- "error loading vehicle" and a car that only drives straight on).
local FAMILY = { chase = 'cf', follow = 'cf', flee = 'flee', manual = 'manual' }
local function family(m) return FAMILY[m or ''] or 'traffic' end
local function setMode(vid, a, mode, aggr, extra)
  local s
  local cur = a.mode
  if not cur then                                                  -- not ours yet: what he drives in now
    local tv = trafficOf(vid)
    cur = tv and ((tv.vars and tv.vars.aiMode) or 'traffic') or a.aiMode
  end
  if cur and family(cur) == family(mode) and cur ~= 'random' and cur ~= 'span' or (cur == mode) then
    s = string.format('ai.mode = "%s"', mode)
    if a.target then s = 'ai.setTargetObjectID(' .. a.target .. '); ' .. s end
  else
    s = string.format('ai.setMode("%s")', mode)
    if a.target then s = 'ai.setTargetObjectID(' .. a.target .. '); ' .. s end
    if mode ~= 'traffic' then s = s .. '; ai.setSpeedMode("off"); ai.setAggressionMode("off")' end
  end
  if aggr then s = s .. '; ai.setAggression(' .. string.format('%.2f', aggr) .. ')' end
  if extra then s = s .. '; ' .. extra end
  vcmd(vid, s)
  local inPlace = s:find('ai.mode = ', 1, true) ~= nil
  if not inPlace then a.modeAt = clock end
  if a.mode ~= mode then alog(vid, string.format('AI mode %s -> %s (%s)', tostring(a.mode or cur), mode, inPlace and 'in place' or 'setMode')) end
  a.mode = mode
end

local function takeRole(vid, a, tv, force)
  if not (tv and tv.role) then return true end
  local r = tv.role
  if r.actionName ~= 'none' and r.actionName ~= AGGRO_MARK and not (force and r.actionName == 'pullOver') then return false end   -- the game is busy with him (pull over, its own follow...)
  if r.actionName ~= AGGRO_MARK then
    pcall(function() r:setTarget(a.target) end)
    r.actionName, r.state = AGGRO_MARK, 'follow'
  end
  return true
end

local function release(vid, a)
  if a.mode then alog(vid, 'calm: back to normal driving') end
  if a.mode then vcmd(vid, 'ai.setAvoidCars("auto")') end
  if a.mode then
    local tv = trafficOf(vid)
    if tv and tv.role and family(a.mode) == 'traffic' then
      -- already in traffic mode (fleeing / going round): just the normal settings back, no
      -- route reset (that makes him brake to re-plan)
      local r = tv.role
      local aggr = (r.driver and r.driver.aggression) or (tv.vars and tv.vars.baseAggression) or 0.3
      vcmd(vid, string.format('ai.setSpeedMode("legal"); ai.driveInLane("on"); ai.setAggression(%.3f)', aggr))
      if r.actionName == AGGRO_MARK then
        r.actionName, r.state, r.targetId = 'none', 'none', nil
        if r.flags then for k in pairs(r.flags) do r.flags[k] = nil end end
      end
    elseif tv and tv.role then
      local r = tv.role
      if r.actionName == AGGRO_MARK then
        pcall(function() r:resetAction() end)                      -- the game's own way back to traffic
      else
        pcall(function() tv:setAiMode() end)
      end
    elseif family(a.mode) == 'traffic' and (not a.aiMode or a.aiMode == 'traffic') then
      vcmd(vid, 'ai.setSpeedMode("legal"); ai.driveInLane("on"); ai.setAggression(0.3)')
    else
      local back = (a.aiMode and family(a.aiMode) == 'traffic' and a.aiMode ~= 'manual' and a.aiMode ~= 'script') and a.aiMode or 'traffic'
      vcmd(vid, string.format('ai.setMode("%s"); ai.setAggression(0.3)', back))
    end
  end
  a.mode, a.phase, a.stage, a.phaseT, a.beh, a.begun, a.shoves = nil, nil, 0, 0, nil, nil, nil
  a.pass, a.swerve, a.fleeSet, a.runNode, a.runDamaged = nil, nil, nil, nil, nil
  local c = ctxs[vid]
  if c and c.state then c.state.anger = nil end
end

-- The game's traffic pulls over and waits to swap insurance after every little knock. With
-- "Keep driving after small hits" those are skipped (a car too damaged to drive still stops).
local SMALL_HIT_STOPS = { pullOver = true, askInsurance = true, disabled = true }
local WRECKED = 150000              -- (vehicle damage) beyond this he really has stopped for good
local SMALL_HIT_REASONS = { selfCollision = true, otherCollision = true, otherCrash = true }
function aggroWrapRoles()
  if not (gameplay_traffic and gameplay_traffic.getTrafficData) then return end
  local ok, data = pcall(gameplay_traffic.getTrafficData)
  if not ok or type(data) ~= 'table' then return end
  for vid, tv in pairs(data) do
    local r = type(tv) == 'table' and tv.role
    if type(r) == 'table' and not rawget(r, '__daSetAction') and type(r.setAction) == 'function' then
      local orig = r.setAction
      r.__daSetAction = orig
      r.setAction = function(self, name, args)
        local P = pcfg()
        if P.aiKeepDriving ~= false and SMALL_HIT_STOPS[name] then
          local reason = type(args) == 'table' and args.reason
          local dmg = (self.veh and self.veh.damage) or 0
          local high = 50000
          pcall(function() high = gameplay_traffic_trafficUtils.getBaseValues().highDamage or high end)
          if name == 'disabled' then high = WRECKED end              -- badly damaged: still drives on if it can
          if (name == 'askInsurance' or name == 'disabled' or SMALL_HIT_REASONS[reason]) and dmg < high then
            -- just carry on (and don't wait around for insurance either)
            if self.flags then self.flags.askInsurance = nil end
            self.actionTimer = 0
            if (self.__daSkipLog or 0) < clock - 2 then
              self.__daSkipLog = clock
              alog(vid, string.format("skipped the game's '%s' (%s, damage %.0f)", name, tostring(reason), dmg))
            end
            return
          end
        end
        if name ~= AGGRO_MARK then alog(vid, string.format("game traffic action '%s' (%s)", tostring(name), tostring(type(args) == 'table' and args.reason))) end
        return orig(self, name, args)
      end
    end
  end
end

-- which side of the road overtaking happens on (+ = right): the left where they drive on the
-- right, and the other way round
function passSide()
  local rhd = false
  pcall(function() rhd = map.getRoadRules().rightHandDrive and true or false end)
  return rhd and 1 or -1
end

-- Level with them, a lane apart, both moving on a fairly straight road: now and then he moves
-- over into them (a lane change aimed past the gap, so the sides touch) and holds it for a moment
-- - a swerve, or in road rage a longer rub - then moves back. How often goes with how angry.
function sideBySide(vid, a, v, p, tvh, tp, my, their, stage, dt)
  if a.swerve then
    a.swerve.t = a.swerve.t + dt
    if a.swerve.t >= a.swerve.hold then
      vcmd(vid, string.format('(daLaneChange or function(d, x) ai.laneChange(nil, d, x) end)(%.1f, %.2f)', max(10, my:length() * 0.9), -a.swerve.off))
      alog(vid, 'side by side: moves back')
      a.swerve = nil
      a.swerveNext = clock + ((stage >= 3) and 2.5 or (stage == 2 and 4 or 6)) + math.random() * 3
    end
    return
  end
  if a.pass or (a.swerveNext and clock < a.swerveNext) then return end
  local d = vdir(v); d = vec3(d.x, d.y, 0)
  if d:length() < 0.1 then return end
  d = d * (1 / d:length())
  local td = vdir(tvh); td = vec3(td.x, td.y, 0)
  if td:length() < 0.1 then return end
  td = td * (1 / td:length())
  local spd, tspd = my:length(), their:length()
  if spd < 6 or tspd < 6 or d:dot(td) < 0.96 then return end        -- moving, same way, roughly parallel
  local mv = vec3(my.x, my.y, 0)
  if mv:length() > 1 and (mv * (1 / mv:length())):dot(d) < 0.985 then return end   -- not mid-corner / sliding
  local r = tp - p
  local fwd, lat = r:dot(d), r:dot(vec3(d.y, -d.x, 0))
  if abs(fwd) > 3.5 or abs(lat) < 1.4 or abs(lat) > 4.2 then return end
  -- would he do it now? (an annoyed / fleeing driver less often than one in a rage)
  local chance = (stage >= 3) and 0.6 or (stage == 2 and 0.4 or 0.2)
  if math.random() > chance then a.swerveNext = clock + 1.5; return end
  local sgn = (lat > 0) and 1 or -1
  local off = sgn * (abs(lat) - 1.0)                                  -- aimed ~1 m past touching
  local hold = (stage >= 3) and (1.6 + math.random() * 1.4) or (0.6 + math.random() * 0.9)
  vcmd(vid, string.format('ai.driveInLane("off"); (daLaneChange or function(d, x) ai.laneChange(nil, d, x) end)(%.1f, %.2f)', max(8, spd * 0.6), off))
  a.swerve = { t = 0, hold = hold, off = off }
  alog(vid, string.format('side by side: %s into them (%.1f m over, %.1f s)', (stage >= 3) and 'rubs' or 'swerves', abs(off), hold))
end

-- Running away / driving on flat out.
--   undamaged: the AI's own traffic driving with the limiter off (no mode change, so no
--     braking to re-plan)
--   damaged (1000+, one proper knock): the traffic AI would pull over with hazards and stop -
--     that's built into the AI - so then its "go to a point" mode, toward a point found by
--     following the road he's on forward (straightest way on, away from them at junctions), so
--     the route never asks him to turn round. A new point only when he's nearly there.
function damageOf(vid)
  local d = 0
  pcall(function() d = map.objects[vid].damage or 0 end)
  return d
end
function roadAhead(p, h, away, want)
  local okM, m = pcall(function() return map.getMap() end)
  local nodes = okM and m and m.nodes
  if type(nodes) ~= 'table' then return nil end
  -- the road node just ahead of him, on his road
  local start, startS
  for name, n in pairs(nodes) do
    local np = n.pos
    if np and abs(np.z - p.z) < 6 then
      local rx, ry = np.x - p.x, np.y - p.y
      local f = rx * h.x + ry * h.y
      local lat = abs(rx * h.y - ry * h.x)
      if f > 3 and f < 80 and lat < 12 then
        local sc = lat * 2 + f * 0.2
        if not startS or sc < startS then start, startS = name, sc end
      end
    end
  end
  if not start then return nil end
  -- follow it on: at each junction the branch that keeps his direction (and leads away from them)
  local cur, dir, total = start, vec3(h.x, h.y, 0), 0
  local seen = { [start] = true }
  for _ = 1, 400 do
    local cn = nodes[cur]
    local best, bestS, bestV, bestL
    for nx in pairs(cn.links or {}) do
      local nn = nodes[nx]
      if nn and nn.pos and not seen[nx] then
        local v = vec3(nn.pos.x - cn.pos.x, nn.pos.y - cn.pos.y, 0)
        local l = v:length()
        if l > 0.1 then
          v = v * (1 / l)
          local straight = v:dot(dir)
          if straight > -0.1 then
            local sc = straight + (away and 0.35 * v:dot(away) or 0)
            if not bestS or sc > bestS then best, bestS, bestV, bestL = nx, sc, v, l end
          end
        end
      end
    end
    if not best then break end
    seen[best] = true
    total = total + bestL
    dir = bestV
    cur = best
    if total >= want then break end
  end
  if total < 60 then return nil end
  local np = nodes[cur].pos
  return cur, vec3(np.x, np.y, np.z), total
end
function runTo(vid, a, v, p, my, tp, away)
  local h = vec3(my.x, my.y, 0)
  if h:length() < 3 then local dv = vdir(v); h = vec3(dv.x, dv.y, 0) end
  if h:length() < 0.1 then h = vec3(0, 1, 0) end
  h = h * (1 / h:length())
  if damageOf(vid) >= 900 then a.runDamaged = true end
  if not a.runDamaged then
    -- undamaged: the traffic driving flat out (in place when he's already in it)
    if a.mode ~= 'traffic' or not a.fleeSet then
      setMode(vid, a, 'traffic', 1.25, 'ai.setSpeedMode("off"); ai.driveInLane("on")')
      a.fleeSet = true
    end
    return
  end
  local need = not a.runNode or a.mode ~= 'manual'
  if a.runNode then
    local d = (a.runNode - p):length()
    local near = min(150, (a.runDist0 or 300) * 0.35)
    if d < near or d > (a.runDist0 or 1e9) + 150 then need = true end   -- nearly there / it went wrong
  end
  if not need or (a.runAskAt or -9) > clock - 4 then return end
  a.runAskAt = clock
  local aw
  if away and tp then
    aw = vec3(p.x - tp.x, p.y - tp.y, 0)
    aw = (aw:length() > 0.5) and aw * (1 / aw:length()) or nil
  end
  local name, np, len = roadAhead(p, h, aw, 900)
  if name and len < 250 and a.mode == 'manual' then name = nil end   -- only a short way on: keep what he has
  if not name then
    if a.mode == 'manual' then return end                              -- keep going where he's going
    -- no road map: traffic driving after all
    if a.mode ~= 'traffic' then setMode(vid, a, 'traffic', 1.1, 'ai.setSpeedMode("off"); ai.driveInLane("on")') end
    a.runNode, a.runDist0 = p + h * 1000, 1e9
    return
  end
  local cmd = string.format('ai.setTarget(%q); ai.setSpeedMode("off"); ai.driveInLane("on"); ai.setAvoidCars("on")', name)
  if a.mode ~= 'manual' then setMode(vid, a, 'manual', 1.25, cmd) else vcmd(vid, cmd) end
  a.runNode, a.runDist0 = np, (np - p):length()
  alog(vid, string.format('damaged: heads for %s, %.0f m on along his road', name, len))
end

-- every car's position / velocity / heading, read once per update for all angry drivers
aggroScan = {}
function aggroRescan()
  local out = {}
  local okV, vehs = pcall(function() return getAllVehicles and getAllVehicles() or {} end)
  for _, o in ipairs(okV and vehs or {}) do
    local okI, id = pcall(function() return o:getId() end)
    if okI and id then
      local op = vpos(o)
      if op then
        local ov = vvel(o)
        if not (ov.x == ov.x and ov.y == ov.y and abs(ov.x) + abs(ov.y) + abs(ov.z) < 300) then ov = vec3(0, 0, 0) end   -- junk from a car being (re)spawned
        out[#out + 1] = { id = id, p = op, vel = ov }
      end
    end
  end
  aggroScan = out
end

-- Overtaking, done by hand: find the car he's catching in his lane (time to reach it, gap, its
-- speed), check the other lane is clear long enough for the whole pass (oncoming cars: when they'd
-- meet; same-way cars there: not alongside), then move over a lane - watching that he really
-- does (the AI sometimes re-plans and drops it: then it's asked again) - stay out until the car
-- is well behind him and his own lane is free, then move back. Gives up and tucks back in if
-- something comes toward him before he's alongside.
local function headingOf(v, my)
  local d = vec3(my.x, my.y, 0)
  if d:length() < 3 then local dv = vdir(v); d = vec3(dv.x, dv.y, 0) end
  if d:length() < 0.1 then return nil end
  return d * (1 / d:length())
end
function passController(vid, a, v, p, my, dt, ignoreLead)
  local d = headingOf(v, my)
  if not d then return end
  local right = vec3(d.y, -d.x, 0)
  local spd = my:dot(d)
  local P = a.pass
  if not P then
    if a.swerve then return end
    -- the car in front in his lane
    local lead, leadFwd, leadSpd
    local look = max(35, spd * 3)
    for _, o in ipairs(aggroScan) do
      if o.id ~= vid then
        local r = o.p - p
        local fwd, lat = r:dot(d), r:dot(right)
        if fwd > 3 and fwd < look and abs(lat) < 2.0 and abs(r.z) < 4 and (not leadFwd or fwd < leadFwd) then
          lead, leadFwd, leadSpd = o, fwd, o.vel:dot(d)
        end
      end
    end
    if not lead then a.passWait = nil; return end
    local closing = spd - leadSpd
    -- he's running away flat out: anything in his lane that isn't pulling away from him holds
    -- him up - catching it, sitting behind it at its pace (the traffic driving just follows), or
    -- stopped behind it
    local blocked = (closing > 1.5 and leadFwd / closing < 5)
      or (leadSpd < spd + 1.5 and leadFwd < max(25, spd * 2.5))
      or (leadSpd < 3 and leadFwd < 30)
    if not blocked then a.blockedT = 0; return end
    a.blockedT = (a.blockedT or 0) + dt
    if spd < 4 and a.blockedT < 1.0 then return end               -- stopped: a moment first (it may just be moving off)
    -- not straight after a mode change (the new route isn't there yet), and not when he's
    -- already too close to get round it: then he slows down behind it first
    if a.modeAt and clock - a.modeAt < 1.2 then return end
    local minGap = (spd < 8) and 3 or ((leadSpd < 3) and 6 or max(8, spd * 0.45))   -- slow / stopped: pull out right behind it
    if leadFwd < minGap then return end
    -- is the other lane clear for as long as the pass takes?
    local side = passSide()
    local off = side * 3.8                                         -- a touch past the other lane's middle
    local need = clampN((leadFwd + 14) / max(2, closing), 2, 9)
    local free, why = true, nil
    for _, o in ipairs(aggroScan) do
      if o.id ~= vid and o.id ~= lead.id then
        local r = o.p - p
        local fwd, lat = r:dot(d), r:dot(right)
        if abs(lat - off) < 2.4 and fwd > -8 and abs(r.z) < 5 then
          local ov = o.vel:dot(d)
          if ov < 0 then
            if fwd > 0 and fwd / max(1, spd - ov) < need + 2 then free, why = false, 'oncoming' end
          elseif fwd < leadFwd + 12 then free, why = false, 'a car in the other lane' end
        end
      end
    end
    if not free then
      if (a.passWaitLog or 0) < clock - 3 then a.passWaitLog = clock; alog(vid, 'car in front, ' .. why .. ': waiting to overtake') end
      return
    end
    -- out into the other lane well before reaching it (a long, lazy lane change clipped its
    -- rear corner). Lane keeping has to go off for it: with it on, the AI only ever moves
    -- within the lanes going HIS way, so it never got across (0.1 - 1 m over, then the rear of
    -- the car in front). Off, its route drifts toward the middle of the road - the checks
    -- below push him back out whenever that happens.
    local dist = clampN(leadFwd * 0.6, (spd < 8) and 4 or 7, max(12, spd * 0.9))
    vcmd(vid, string.format('ai.driveInLane("off"); (daLaneChange or function(d, x) ai.laneChange(nil, d, x) end)(%.1f, %.2f)', dist, off))
    a.pass = { lead = lead.id, off = off, t = 0, sent = 1, best = 0, lastSend = clock }
    alog(vid, string.format('overtaking (car %.0f m ahead, %.1f m/s slower)', leadFwd, closing))
    return
  end
  -- overtaking
  P.t = P.t + dt
  local L
  for _, o in ipairs(aggroScan) do if o.id == P.lead then L = o end end
  local back = false
  if not L or P.t > 15 then back = true
  else
    local r = L.p - p
    local fwd = r:dot(d)
    local myLat = -r:dot(right)                                      -- how far over from its line
    -- keep him out there: he lags his route, and the route itself slides back toward the middle
    -- of the road (re-planning, the AI's drift to the centre) - topped up whenever he's less than
    -- most of the way over
    local over = myLat * ((P.off > 0) and 1 or -1)                  -- how far over toward the passing side
    P.best = max(P.best, over)
    if fwd > -4 and clock - P.lastSend > 1.0 and P.sent < 12 and P.t > 0.9 and over < abs(P.off) - 0.7 then
      local want = P.off - myLat                                     -- the rest of the way over
      vcmd(vid, string.format('ai.driveInLane("off"); (daLaneChange or function(d, x) ai.laneChange(nil, d, x) end)(%.1f, %.2f)', clampN(max(fwd, 6) * 0.6, 5, 12), want))
      P.sent, P.lastSend = P.sent + 1, clock
      if P.sent % 3 == 2 then alog(vid, string.format('overtaking: keeps him out (%.1f m over)', over)) end
    end
    -- out in the other lane: stop the AI braking for the car he's passing (its route still runs
    -- close by it for a moment and the AI holds back to its speed - the "brake, then gas beside
    -- it"). Back on the moment anything else is near his path, and when he's done.
    local others = false
    for _, o in ipairs(aggroScan) do
      if o.id ~= vid and o.id ~= P.lead then
        local ro = o.p - p
        local of, ol = ro:dot(d), ro:dot(right)
        if of > -5 and of < max(30, spd * 2) and abs(ol) < 3.5 then others = true end
      end
    end
    local wantOff = over > 2.0 and fwd > -4 and not others
    if wantOff ~= (P.noAvoid or false) then
      vcmd(vid, wantOff and 'ai.setAvoidCars("off")' or 'ai.setAvoidCars("on")')
      P.noAvoid = wantOff
    end
    -- about to run into its rear corner, still not out: abort, he brakes behind it
    if spd > 8 and fwd > 0 and fwd < 6 and over < 1.6 and P.t > 0.8 then back = true; alog(vid, 'could not get out in time: stays behind') end
    -- something coming before he's alongside: tuck back in
    if fwd > 2 then
      for _, o in ipairs(aggroScan) do
        if o.id ~= vid and o.id ~= P.lead then
          local ro = o.p - p
          local of, ol = ro:dot(d), ro:dot(right)
          local ov = o.vel:dot(d)
          if ov < 0 and of > 0 and abs(ol) < 2.4 and of / max(1, spd - ov) < 2.5 then   -- in the lane he's in now
            back = true; alog(vid, 'oncoming car: gives up the overtake')
          end
        end
      end
    end
    -- well past it and his lane is free: back in
    if not back and fwd < -7 then
      local clear = true
      for _, o in ipairs(aggroScan) do
        if o.id ~= vid then
          local ro = o.p - p
          local of, ol = ro:dot(d), ro:dot(right)
          if abs(ol + myLat) < 2.2 and of > -6 and of < 10 then clear = false end
        end
      end
      if clear then back = true; alog(vid, 'past it: back in his lane') end
    end
    P.myLat = myLat
  end
  if back then
    local lat = P.myLat or P.off
    vcmd(vid, string.format('ai.setAvoidCars("on"); (daLaneChange or function(d, x) ai.laneChange(nil, d, x) end)(%.1f, %.2f); ai.driveInLane("on")', max(10, spd * 0.8), -lat))
    a.pass = nil
  end
end

-- one driver, a few times a second
local function drive(vid, a, dt, nAngry)
  local P = pcfg()
  local v, tvh = vobj(vid), vobj(a.target)
  if not v or not tvh then release(vid, a); a.anger = 0; return end
  local p, tp = vpos(v), vpos(tvh)
  if not (p and tp) then return end
  local rel = tp - p
  local dist = rel:length()
  if dist > 150 then release(vid, a); a.anger = 0; return end     -- got away: he lets it go
  -- stage from the anger level (a little hysteresis on the way down)
  local want = 0
  for i = 1, 3 do if a.anger >= AGGRO_STAGE[i] - ((a.stage >= i) and 10 or 0) then want = i end end
  if want >= 3 and P.aggroRage == false then want = 2 end
  -- one stage at a time: tailgating first, at least a few seconds of each before the next
  a.stageT = (a.stageT or 0) + dt
  if want > a.stage + 1 then want = a.stage + 1 end
  if want > a.stage and a.stage > 0 and a.stageT < 8 then want = a.stage end
  -- who is driving him
  local driven, tv = aiDriven(vid, a)
  if not driven then want = 0 end
  if want > 0 and a.stage == 0 and nAngry >= (P.aggroMax or 3) then want = 0 end   -- enough angry drivers already
  if want > 0 and not takeRole(vid, a, tv) then want = 0 end
  -- rear-ended: he takes off (even when not that angry)
  local fleeing = a.fleeUntil and clock < a.fleeUntil
  if not fleeing and a.beh == 'around' and driven and takeRole(vid, a, tv) then want = max(want, 1) end   -- going round them: he finishes it
  if fleeing and driven and (a.stage > 0 or nAngry < (P.aggroMax or 3) + 2) and takeRole(vid, a, tv) then
    want = max(want, 1)
  else
    fleeing = false
    if a.fleeUntil and clock >= a.fleeUntil and a.pass and driven then   -- mid-overtake: finish it first
      a.fleeUntil = clock + 1
      fleeing = true
      want = max(want, 1)
    elseif a.fleeUntil and clock >= a.fleeUntil then                  -- got away: calmer now
      a.fleeUntil = nil
      a.anger = min(a.anger, AGGRO_STAGE[1] - 12)
      if a.mode then release(vid, a) end
      return
    end
  end
  -- (the one he's angry with is on foot - the finger at him: a driver doesn't overtake or PIT a walker;
  -- he tails him, honking and gesturing, or drives straight at him - as picked when provoked)
  if a.ped and walkers and walkers[a.target] then
    local c0 = ctxs[vid]
    a.pedT = (a.pedT or 0) + dt
    if a.pedT > (a.ped == 'run' and AGGRO_PED_RUN_T or AGGRO_PED_TAIL_T) or not driven or not takeRole(vid, a, tv, true) then
      a.ped, a.pedT = nil, nil
      a.anger = min(a.anger, AGGRO_STAGE[1] - 12)
      if a.mode then release(vid, a) end
      a.stage = 0
      return
    end
    if c0 and c0.state then c0.state.anger = true end
    a.stage = max(1, a.stage)
    local beh = a.ped == 'run' and 'runover' or 'pedtail'
    if a.beh ~= beh then
      alog(vid, string.format('%s -> %s (on foot, %.0f m)', tostring(a.beh), beh, dist))
      a.beh, a.phaseT = beh, 0
      if beh == 'runover' then setMode(vid, a, 'chase', 1.0, 'ai.driveInLane("off"); ai.setAvoidCars("off")')
      else setMode(vid, a, 'follow', 0.85, 'ai.driveInLane("off")') end
    end
    a.harassT = (a.harassT or 0) - dt
    if dist < 25 and a.harassT <= 0 then
      a.harassT = 1.5 + math.random() * 2.5
      local shown = c0 and c0.shown and c0.state and c0.state.ok and not c0.state.crash
      if shown and not c0.state.react and not (c0.state.reactUntil and c0.state.time < c0.state.reactUntil) then
        local kind = pickWeighted({ flip = 0.4, rage = 0.25, slam = 0.15, horn = 0.2 })
        inCtx(vid, function() startReaction(kind, a.target, true) end)
      end
      vcmd(vid, 'electrics.horn(true)')
      a.hornOff = 0.3 + math.random() * 0.6
    end
    return
  end
  -- (angry at him on foot but not set on chasing him: the car-to-car moves make no sense against a walker -
  -- the reaction was shown; he drives on as he was, calming down)
  if walkers and walkers[a.target] then
    if a.stage > 0 or a.mode then release(vid, a) end
    a.stage = 0
    return
  end
  if want == 0 then
    if a.stage > 0 then release(vid, a) end
    return
  end
  local c = ctxs[vid]
  if c and c.state then c.state.anger = true end
  local my, their = vvel(v), vvel(tvh)
  local tdir = vdir(tvh)
  local ahead = -rel:dot(tdir)                                    -- how far I'm ahead of them along their way
  local closing = (my - their):dot(rel * (1 / max(dist, 0.1)))     -- m/s toward them
  local theirSpeed = their:length()
  a.phaseT = (a.phaseT or 0) + dt
  a.tStopped = (theirSpeed < 1.5) and (a.tStopped or 0) + dt or 0  -- they're standing still: no point waiting behind them
  local entering = want ~= a.stage
  if entering then a.stageT = 0 end
  a.stage = want
  local behind = ahead < -1.5                                      -- I'm behind them
  local function go(beh)
    if a.beh ~= beh then
      alog(vid, string.format('%s -> %s (anger %.0f, stage %d, %.0f m, %s them, their speed %.1f m/s)', tostring(a.beh), beh, a.anger, want, dist,
        behind and 'behind' or (ahead > 3 and 'ahead of' or 'beside'), theirSpeed))
      if a.pass and a.pass.noAvoid then vcmd(vid, 'ai.setAvoidCars("on")') end
      if a.swerve and family(a.mode) == 'cf' then vcmd(vid, string.format('(daLaneChange or function(d, x) ai.laneChange(nil, d, x) end)(12, %.2f)', -a.swerve.off)) end
      a.beh, a.phaseT = beh, 0; a.begun, a.laned, a.pass, a.swerve, a.fleeSet, a.runNode = nil, nil, nil, nil, nil, nil
    end
  end
  -- what to do now -------------------------------------------------------------------
  if fleeing then go('flee')
  elseif a.beh == 'around' then
    if ahead > 6 then go('flee'); a.fleeUntil = clock + 8 + math.random() * 6   -- got past: off he goes
    elseif a.phaseT > 20 then go('flee'); a.fleeUntil = clock + 8 end
  elseif want == 1 then
    -- annoyed: behind them a few seconds of tailgating and honking, then he speeds past and
    -- away; already in front (or they stopped): he just takes off
    if behind and a.tStopped < 1.5 and (a.beh ~= 'tail' or a.phaseT < 5 + (a.tailFor or 0)) then
      if a.beh ~= 'tail' then a.tailFor = math.random() * 3 - 2 end
      go('tail')
    elseif behind then go('around')
    else go('flee'); a.fleeUntil = clock + 8 + math.random() * 5 end
  else
    -- worked up: behind / beside them he tries to shove or PIT them; in front he cuts in and
    -- holds them up; if they just stand there he gives one more shove and goes around
    if behind or ahead <= 3 then
      if a.tStopped > 4 and (a.shoves or 0) > 0 then go('around')
      elseif a.beh ~= 'shove' then go('stalk') end
    else
      if a.tStopped > 3 then go('flee'); a.fleeUntil = clock + 8
      else go('block') end
    end
  end
  -- doing it ------------------------------------------------------------------------
  local beh = a.beh
  if beh == 'flee' then
    -- flat out, in his own lane; the other side of the road only to get past a car in front
    -- (driven in the AI's traffic mode, flat out: its flee mode doesn't slow down for cars in
    -- front at all - it drives straight into them, which is what kept hitting their rear ends)
    runTo(vid, a, v, p, my, tp, true)
    passController(vid, a, v, p, my, dt)
  elseif beh == 'around' then
    -- on at full pace toward a point well up the road past them; the overtaking takes him round
    runTo(vid, a, v, p, my, tp, false)
    passController(vid, a, v, p, my, dt)
  elseif beh == 'tail' then
    if a.mode ~= 'follow' then setMode(vid, a, 'follow', 0.75, 'ai.driveInLane("on")') end
  elseif beh == 'block' then
    if not a.begun then
      if a.mode ~= 'follow' then setMode(vid, a, 'follow', 0.8) end
      a.begun = true
    elseif not a.laned and a.phaseT >= 0.6 then                     -- (a freshly planned route needs a moment)
      local right = vec3(tdir.y, -tdir.x, 0)
      vcmd(vid, string.format('(daLaneChange or function(d, x) ai.laneChange(nil, d, x) end)(10, %.2f)', clampN(rel:dot(right), -4, 4)))
      a.laned = true
    end
    if a.phaseT > 14 then a.beh = nil end                           -- long enough: decide again
  elseif beh == 'stalk' or beh == 'shove' then
    -- close up behind (follow), then a short burst at them (chase). A PIT: the burst aims at a
    -- rear corner. Too fast = break it off (stage 2 gentler than road rage).
    local cap = (want >= 3) and 7 or 5
    if beh == 'stalk' then
      if a.mode ~= 'follow' then setMode(vid, a, 'follow', 0.9, 'ai.driveInLane("off")') end
      local wait = (want >= 3) and 2 or 4
      if a.phaseT > wait + (a.nextShove or 0) and dist < 11 and closing < 2 then
        local extra
        if math.random() < 0.5 then                                 -- PIT: line up with a rear corner
          local right = vec3(tdir.y, -tdir.x, 0)
          local side = (rel:dot(right) >= 0) and 1 or -1
          extra = string.format('(daLaneChange or function(d, x) ai.laneChange(nil, d, x) end)(6, %.2f)', side * 1.1)
        end
        setMode(vid, a, 'chase', 1.0, extra)
        a.beh, a.phaseT = 'shove', 0
        a.shoves = (a.shoves or 0) + 1
        a.nextShove = math.random() * 3
      end
    else
      if closing > cap or a.phaseT > 2.0 or dist > 16 or ahead > 2 then
        setMode(vid, a, 'follow', 0.9)
        a.beh, a.phaseT = 'stalk', 0
      end
    end
  end
  -- side by side with them: swerve into them / lean on them for a moment
  pcall(sideBySide, vid, a, v, p, tvh, tp, my, their, want, dt)
  -- close behind / beside them: honk and gesture now and then
  a.harassT = (a.harassT or 0) - dt
  if dist < 18 and a.harassT <= 0 then
    a.harassT = 2.5 + math.random() * 3.5
    local shown = c and c.shown and c.state and c.state.ok and not c.state.crash
    if shown and not c.state.react and not (c.state.reactUntil and c.state.time < c.state.reactUntil) then
      local kind = (dist < 9) and pickWeighted({ flip = 0.35, rage = 0.25, slam = 0.25, horn = 0.15 }) or pickWeighted({ slam = 0.5, horn = 0.5 })
      inCtx(vid, function() startReaction(kind, a.target, true) end)
    elseif not shown then
      vcmd(vid, 'electrics.horn(true)')                              -- no driver shown: just the horn
      a.hornOff = 0.3 + math.random() * 0.5
    end
  end
end

function aggroUpdate(dt, pid)
  local P = pcfg()
  -- horns held on: keep annoying whoever is in front
  for vid, t in pairs(hornHeld) do
    hornHeld[vid] = t + dt
    if t > 0.4 and t < 4 and math.floor(t / 0.5) ~= math.floor((t + dt) / 0.5) then   -- (a long honk counts up to 4 s)
      local tg = aggroTargetAhead(vid, 25, 8)
      if tg then aggroProvoke(tg, vid, 2, 'horn') end
    end
  end
  for vid, a in pairs(aggro) do
    if a.hornOff then
      a.hornOff = a.hornOff - dt
      if a.hornOff <= 0 then a.hornOff = nil; vcmd(vid, 'electrics.horn(false)') end
    end
  end
  aggroTick = aggroTick + dt
  if aggroTick < 0.25 then return end
  local step = aggroTick
  aggroTick = 0
  aggroWrapT = (aggroWrapT or 0) - step
  if aggroWrapT <= 0 then aggroWrapT = 2; pcall(aggroWrapRoles) end   -- (new traffic cars get it too)
  if P.aggro == false then
    for vid, a in pairs(aggro) do if a.stage > 0 then release(vid, a) end end
    return
  end
  -- calming down: from the top to nothing in about "Stays angry for" seconds, once left alone
  pcall(aggroRescan)
  local rate = 100 / max(5, P.aggroLen or 30)
  local nAngry = 0
  for _, a in pairs(aggro) do if a.stage > 0 then nAngry = nAngry + 1 end end
  for vid, a in pairs(aggro) do
    if not vobj(vid) then aggroForget(vid)
    else
      a.quiet = (a.quiet or 0) + step
      if a.quiet > 3 then a.anger = max(0, a.anger - rate * step) end
      if a.target and (a.anger > 0 or a.stage > 0 or a.fleeUntil) then
        local okD, err = pcall(drive, vid, a, step, nAngry - ((a.stage > 0) and 1 or 0))
        if not okD then log('W', logTag, 'Aggravation failed: ' .. tostring(err)); release(vid, a); a.anger = 0 end
      elseif a.stage > 0 then
        release(vid, a)
      end
      if a.anger <= 0 and a.stage == 0 and not a.hornOff and not a.fleeUntil then aggro[vid] = nil end
    end
  end
end

-- the game's own traffic decided something (its own follow / flee after a crash, ...):
-- the driver shows it
function M.onTrafficAction(vid, action, data)
  if action == AGGRO_MARK then return end
  if aggro[vid] and action ~= 'collision' and action ~= 'crashDamage' then alog(vid, "game traffic took over: '" .. tostring(action) .. "'") end
  local other = type(data) == 'table' and data.targetId
  if not other or other == 0 then return end
  local c = ctxs[vid]
  if not (c and c.shown and c.state and c.state.ok) or c.state.crash or c.state.react then return end
  local kind
  if action == 'followPostCrash' then kind = pickWeighted({ flip = 0.4, rage = 0.3, slam = 0.3 })
  elseif action == 'fleePostCrash' then kind = pickWeighted({ handsup = 0.6, wth = 0.4 })
  elseif action == 'collision' then kind = nil                     -- our own hit reactions handle it
  end
  if kind then inCtx(vid, function() startReaction(kind, other, true) end) end
end

-- calm one driver down and give him back to normal driving (mod switching off)
function aggroCalm(vid)
  local a = aggro[vid]
  if not a then return end
  a.anger, a.fleeUntil = 0, nil
  release(vid, a)
end

-- app tests: the nearest shown AI driver gets angry with you (stage 1..3), or everyone calms down
function M.testAggro(what)
  if what == 'calm' then
    for vid, a in pairs(aggro) do a.anger = 0; a.fleeUntil = nil; if a.stage > 0 or a.mode then release(vid, a) end end
    return
  end
  local pid = playerId()
  local stage = tonumber(what) or 1
  local camP
  if core_camera and core_camera.getPosition then local okC, p = pcall(core_camera.getPosition); if okC and p then camP = vec3(p.x, p.y, p.z) end end
  local bestVid, bestD
  for vid, c in pairs(ctxs) do
    if c ~= playerCtx and c.shown and c.state.ok then
      local v = vobj(vid)
      local p = v and vpos(v)
      if p then
        local d = camP and (p - camP):length() or 0
        if not bestD or d < bestD then bestVid, bestD = vid, d end
      end
    end
  end
  if not bestVid or not pid then
    if ui_message then ui_message('DARS: no AI / traffic driver nearby', 3, 'driverArms') end
    return
  end
  local a = entry(bestVid)
  a.anger, a.target, a.quiet = ({ 40, 70, 95 })[stage] or 40, pid, 0
  a.stage, a.stageT = max(0, stage - 1), 99                           -- straight to that stage
  inCtx(bestVid, function() state.react = nil; state.reactUntil = nil; startReaction(stage >= 2 and 'rage' or 'flip', pid, true) end)
  aggroTick = 1
end
M._aggro = aggro
