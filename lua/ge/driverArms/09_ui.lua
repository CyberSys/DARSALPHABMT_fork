-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 9: hooks from the vehicles, test buttons, the UI app bridge
-- Loaded by lua/ge/extensions/driverArms.lua; all parts share one environment, so a name
-- defined at the top level of one part is visible in all the others.
local abs, min, max, sin, cos, rad, sqrt, pi, floor = math.abs, math.min, math.max, math.sin, math.cos, math.rad, math.sqrt, math.pi, math.floor
local atan2 = math.atan2 or math.atan
local pairs, ipairs, type, tostring, tonumber, pcall, setmetatable, next, select = pairs, ipairs, type, tostring, tonumber, pcall, setmetatable, next, select
local math, table, string = math, table, string

-- (ImGui: the game's immediate-mode UI - used for the hit vignette and the emote wheel; the settings are in the
-- HUD app, ui/modules/apps/DriverArms - the old ImGui settings window is gone)
im = ui_imgui
animList, animListAt = nil, -100
configList, configListAt = nil, -100    -- named configs on disk

function cfgCopy()
  local out = {}
  for k, v in pairs(cfg) do
    if DEFAULTS[k] ~= nil then out[k] = (cfgDeep and cfgDeep(v)) or v end
  end
  return out
end
-- UNSAVED CHANGES: the settings against how they were when last loaded / saved (state.cfgSaved)
function cfgDirty()
  local S = state.cfgSaved
  if not S then return false end
  for k, d in pairs(DEFAULTS) do
    if k ~= 'useACAnim' then
      local a, b = cfg[k], S[k]
      if cfgSame then
        if not cfgSame(a, b) then return true end
      elseif type(d) ~= 'table' then
        if type(a) == 'number' and type(b) == 'number' then
          if abs(a - b) > 1e-6 then return true end
        elseif a ~= b then return true end
      end
    end
  end
  return false
end
function cfgMarkSaved() state.cfgSaved = cfgCopy() end
-- back to how they were saved (the config this car uses, else its preset / the built-in settings)
function cfgDiscard()
  local nc, has, name = loadConfigFor(state.model)
  for k in pairs(cfg) do if nc[k] == nil then cfg[k] = nil end end
  for k, v in pairs(nc) do cfg[k] = (cfgDeep and cfgDeep(v)) or v end
  state.hasConfig, state.configName = has, name
  resetHands(state.hands, cfg.gripAngle)
  cfgMarkSaved()
end
-- got out of / changed from a car with unsaved changes: the app asks about them (Save / Discard)
leftDirty = nil

-- other drivers using config <name> (AI cars of models that use it) pick it up straight away
function refreshUsers(name)
  for _, c in pairs(M._ctxs or {}) do
    if c.cfg ~= cfg and c.state and c.state.model then
      local nc, found, n = loadConfigFor(c.state.model)
      if n == name then c.cfg = nc end
    end
  end
end

-- Configs: save the current settings under a name (this car then uses it), load one onto this
-- car (it uses it from now on), delete one.
function saveNamed(name)
  name = cleanName(name)
  if name == '' then if ui_message then ui_message('DARS: type a name for the config first', 3, 'driverArms') end return end
  if FS and FS.directoryCreate then pcall(function() FS:directoryCreate('/' .. CONFIG_DIR, true) end) end
  jsonWriteFile(CONFIG_DIR .. name .. '.json', cfgCopy(), true)
  linkConfig(state.model, name)
  state.configName, state.hasConfig = name, true
  cfgMarkSaved()
  refreshUsers(name)
  log('I', logTag, 'Saved config ' .. name .. ' (used by ' .. tostring(state.model) .. ')')
  if ui_message then ui_message('DARS config saved: ' .. name .. ' (used by this ' .. tostring(state.model) .. ')', 3, 'driverArms') end
end
function loadNamed(name)
  name = cleanName(name)
  local src = name ~= '' and readSettings(CONFIG_DIR .. name .. '.json')
  if not src then return end
  local c = copyDefaults()
  mergeInto(c, src)
  for k, v in pairs(c) do cfg[k] = v end           -- in place: this driver keeps the same settings table
  resetHands(state.hands, cfg.gripAngle)
  linkConfig(state.model, name)
  state.configName, state.hasConfig = name, true
  cfgMarkSaved()
  if ui_message then ui_message('DARS: this ' .. tostring(state.model) .. ' now uses ' .. name, 3, 'driverArms') end
end
function deleteNamed(name)
  name = cleanName(name)
  if name == '' then return end
  if FS and FS.removeFile then pcall(function() FS:removeFile('/' .. CONFIG_DIR .. name .. '.json') end) end
  local ix = readIndex()
  for m, n in pairs(ix.cars) do if n == name then ix.cars[m] = nil end end
  for i = #ix.names, 1, -1 do if ix.names[i] == name then table.remove(ix.names, i) end end
  writeIndex(ix)
  if state.configName == name then state.configName, state.hasConfig = nil, false end
end
-- console: driverArms.save() saves into the config this car uses (or one named after the car)
function save()
  -- (a car on its built-in preset - "autobello (built-in)", no file - gets its own config named after the car)
  local n = state.configName
  if not n or not configExists(n) then n = state.model end
  saveNamed(n)
end

-- back to the built-in settings: a list of keys (one tab), or everything
function resetKeys(keys)
  -- (the seat's own sliders and what they move go back together - else they'd say one thing and do another)
  local seatKeys = { acBodyFwd = true, hipFwd = true, seatFwd = true, seatLean = true }
  local chestKeys = { acBodySide = true, hipSide = true, chestSide = true, acBodyUp = true, hipUp = true, chestUp = true }
  local anyC = false
  for _, k in ipairs(keys) do if chestKeys[k] then anyC = true end end
  if anyC then for k in pairs(chestKeys) do keys[#keys + 1] = k end end
  local any = false
  for _, k in ipairs(keys) do if seatKeys[k] then any = true end end
  if any then for k in pairs(seatKeys) do keys[#keys + 1] = k end end
  local base = defaultsFor and defaultsFor(state.model) or DEFAULTS       -- (this car's preset, if it has one)
  for _, k in ipairs(keys) do
    local d = base[k]
    if d ~= nil then cfg[k] = type(d) == 'table' and ((cfgDeep and cfgDeep(d)) or d) or d end
  end
  if darsSeatApplyToModel and state.model then
    local wantKeys = false
    for _, k in ipairs(keys) do if k == 'seatCustom' or k == 'seatList' then wantKeys = true end end
    if wantKeys then pcall(darsSeatApplyToModel, state.model, cfg.seatCustom, cfg.seatList) end
  end
  resetHands(state.hands, cfg.gripAngle)
  -- (the seat's settings back to the car's own: fitted to its seat again - hips and back against the seat back)
  if any and M.seatFit then pcall(M.seatFit) end
end
function resetAll()
  local keys = {}
  for k in pairs(DEFAULTS) do keys[#keys + 1] = k end
  resetKeys(keys)
end

function onUpdate()
  if mmPrewarm then pcall(mmPrewarm) end
  if botGroupsPrewarm and walkers then
    for _, pl in ipairs(darsPlayers()) do
      local v = darsPlayerVeh(pl)
      local w = v and walkers[v:getId()]
      if w then
        local okG, eG = pcall(botGroupsPrewarm, w.clock or 0)
        if not okG and not botGroupsErr then botGroupsErr = true; log('W', logTag, 'Reading clips ahead: ' .. tostring(eG)) end
      end
    end
  end
  if camFxDraw then pcall(camFxDraw) end
  if skinDrvTick then pcall(skinDrvTick) end
  if poseEditDraw then
    local okP, errP = pcall(poseEditDraw)
    if not okP and not poseDrawErr then poseDrawErr = true; log('W', logTag, 'Pose mode: ' .. tostring(errP)) end
  end
  if checkPassTick then
    local okC, errC = pcall(checkPassTick)
    if not okC and not checkPassErr then checkPassErr = true; log('W', logTag, 'Check pass: ' .. tostring(errC)) end
  end
  if poseStudioFrame then
    local okS, errS = pcall(poseStudioFrame)
    if not okS and not poseStudioErr then poseStudioErr = true; log('W', logTag, 'Pose studio: ' .. tostring(errS)) end
  end
  if emoteDrawWheel then
    local okE, errE = pcall(emoteDrawWheel)
    if not okE and not emoteDrawErr then emoteDrawErr = true; log('W', logTag, 'Emote wheel: ' .. tostring(errE)) end
  end
  -- (the pistol: put away off foot; its crosshair and the rounds left - 34_pistol)
  if pistolOff then pcall(pistolOff) end
  if pistolFx then local tX = perfT(); pcall(pistolFx); perfAdd('pistol: holes and dust', tX) end                             -- (its dust, the holes on cars)
  if pistolDrawHud then
    local okG, errG = pcall(pistolDrawHud)
    if not okG and not pistolHudErr then pistolHudErr = true; log('W', logTag, 'Pistol crosshair: ' .. tostring(errG)) end
  end
  if healthDrawHud then
    local okH, errH = pcall(healthDrawHud)
    if not okH and not healthHudErr then healthHudErr = true; log('W', logTag, 'Health bars: ' .. tostring(errH)) end
  end
end

-------------------------------------------------------------------------------
-- hooks & public API
-------------------------------------------------------------------------------

function M.onSteer(vid, value)
  state.steer[vid] = value
  state.lastMsg[vid] = state.time
end

-- the shifting hand on its way as the clutch goes down (a manual's gear change comes after it): on the knob
-- by the time the lever moves. No gear change after it (stopping, launching): back to the wheel (08_frame)
SHIFT_CLUTCH_ON, SHIFT_CLUTCH_OFF = 0.6, 0.3
function M.onPedals(vid, throttle, brake, clutch, tIn, bIn, cIn)
  local prev = state.pedalIn[vid]
  state.pedalIn[vid] = { throttle = throttle, brake = brake, clutch = clutch,
                         raw = { throttle = tIn or throttle, brake = bIn or brake, clutch = cIn or 0 } }
  if vid ~= state.vid or not (cfg.useACAnim and cfg.acShift) then return end
  local gt = tostring(state.gearType[vid] or '')
  if gt ~= 'manualGearbox' then return end
  local was = prev and prev.clutch or 0
  if clutch >= SHIFT_CLUTCH_ON and was < SHIFT_CLUTCH_ON and state.shiftT == nil and not state.crash then
    state.shiftT, state.shiftPre, state.shiftHold = 0, { changed = false }, nil
  end
end
-- the range splitter switched (a truck's - driverArmsSender _shiftReadyTick): a twin stick's range lever (the
-- T-series' tsh_ lever, 03_vehicle) - the hand goes to it and back; a switch on the knob (the cab-over's) - the hand
-- to the knob and the thumb pressed on it (08_frame thumbPressApply). Already on the gear lever: the thumb only
function M.onSplitter(vid, v)
  if vid ~= state.vid or not (cfg.useACAnim and cfg.acShift) or state.crash then return end
  if not (state.knobNode or state.knobProp or state.splitNode) then return end
  if state.shiftT ~= nil then
    if not state.splitNode then state.thumbPending = true end
    return
  end
  if state.splitNode then
    state.shiftT, state.shiftPre, state.shiftHold = 0, { changed = true, split = true }, nil
  else
    state.shiftT, state.shiftPre, state.shiftHold = 0, { changed = true, thumb = true }, nil
    state.thumbPending = true
  end
end
-- a gear change coming (driverArmsSender _shiftReadyTick): the engine high in its revs, the throttle down - the shifting
-- hand on its way to the knob, ready, before the change. Held there while it stays ready (08_frame: SHIFT_RPM_WAIT at
-- most); the change comes - on through the shift; it doesn't (off the throttle, the revs down) - back to the wheel
function M.onShiftReady(vid, on)
  state.shiftReady = state.shiftReady or {}
  state.shiftReady[vid] = on and true or false
  if not on or vid ~= state.vid or not (cfg.useACAnim and cfg.acShift) then return end
  if not (state.knobNode or state.knobProp) or state.hasPaddles or cfg.paddleForce then return end   -- (a lever to go to: not paddles)
  if state.shiftT == nil and not state.crash then
    state.shiftT, state.shiftPre, state.shiftHold = 0, { changed = false, rpm = true }, nil
  end
end
-- the gear lever's own animation moving / settled (driverArmsSender leverWatch)
function M.onLever(vid, moving)
  state.leverMoving = moving and true or false
  if moving then state.leverMoveT = state.time end
end

-- heartbeat from the vehicle side (every second, and right after it loads): resend whatever
-- it is missing. Fixes cars that were switched to / spawned while their Lua wasn't ready.
function M.onSenderState(vid, nProps, vis, headVis, gearboxType, nHooks, live, ms, physMs)
  state.lastMsg[vid] = state.time
  if physMs then SHARED.physMs = SHARED.physMs or {}; SHARED.physMs[vid] = tonumber(physMs) end
  if ms then SHARED.senderMs = SHARED.senderMs or {}; SHARED.senderMs[vid] = tonumber(ms) end
  if live and SHARED.live[vid] and live ~= SHARED.live[vid] then SHARED.live[vid] = nil; aiPickAt = -99 end   -- a fresh vehicle Lua: tell it again
  state.senderSeen = state.senderSeen or {}
  if not state.senderSeen[vid] and vid == state.vid then
    state.senderSeen[vid] = true
    state.refreshQueue = state.refreshQueue or {}
    table.insert(state.refreshQueue, state.time + 0.3)
    table.sort(state.refreshQueue)
  end
  if gearboxType and gearboxType ~= '' then state.gearType[vid] = gearboxType end
  local veh = scenetree and scenetree.findObjectById and scenetree.findObjectById(vid)
  if not veh then return end
  -- bound-button hooks: send them to a fresh vehicle Lua, or again when the setting changed
  if vid == state.vid and not state.isAI then
    state.boundHooked = nHooks
    local wantB = cfg.reachTriggers and cfg.reachBound ~= false
    local fresh = (nHooks or 0) == 0
    if (fresh or state.boundSentCfg ~= wantB) and state.time - (state.boundSentAt or -99) > 2 then
      local okB, errB = pcall(sendBoundHooks, veh)
      if not okB then log('W', logTag, 'Bound-button setup failed: ' .. tostring(errB)); state.boundSentAt = state.time end
    end
  end
  if vid == props.vid and props.stage == 'ready' then
    if nProps ~= #(props.pids or {}) then
      veh:queueLuaCommand(propsSetCmd())
      props.visible, props.headVisible = nil, nil
    else
      if props.visible ~= nil and vis ~= props.visible then props.visible = nil end
      if props.headVisible ~= nil and headVis ~= props.headVisible then props.headVisible = nil end
    end
  elseif vis and vid ~= props.vid then
    veh:queueLuaCommand(senderCmd('s.setPropsVisible(false)'))     -- a car we left still shows its driver
  end
end

-- the driver camera's field of view (core/cameraModes/fullBodyDriver), when you've set one: nil - the game's own
function M.getCameraFov()
  if not (cfg and cfg.camFovOn) then return nil end
  local f = tonumber(cfg.camFov)
  return f and math.max(20, math.min(130, f)) or nil
end

-- driver camera offset for the camera filter (world vector): smoothed lean follow + fixed offset
function M.getCameraLean(vid)
  local b = state.camBasis
  if not b or b.vid ~= vid or state.time - b.t > 0.5 or not isDriverCam() then return nil end
  local sm = (state.camLeanSm and state.camLeanT and state.time - state.camLeanT < 0.5) and state.camLeanSm or vec3(0, 0, 0)
  local d = sm + vec3(cfg.camOffsetSide or 0, -(cfg.camOffsetFwd or 0), cfg.camOffsetUp or 0)
  -- (CAM_AT_EYES: at his own eyes - 08_frame - in place of the fixed offset, which was set against the seat camera's spot)
  -- (moved from his eyes by the menu's camera position - camEye*)
  if CAM_AT_EYES and state.camEyeBase and state.time - (state.camEyeT or -9) < 0.5 then
    d = sm + state.camEyeBase + vec3(cfg.camEyeSide or 0, -(cfg.camEyeFwd or 0), cfg.camEyeUp or 0)
  end
  if d.x == 0 and d.y == 0 and d.z == 0 then return nil end
  return b.L * d.x + b.B * d.y + b.U * d.z
end

-- the control he's leaning toward (world), while he reaches for it: the camera filter (driverArmsLean) turns the
-- view a touch as it leans so that control stays where it was on the screen - under the cursor / crosshair. The
-- game picks the control under the aim from where the camera is now: leaning moved the aim off it, the trigger's
-- name came and went
-- (the game re-shows its seated driver when cameras / seats change: every car of ours hides it again next time)
function M.onCameraChanged() occBump() end
function M.onSeatOccupantEnter() occBump() end
function M.onSeatOccupantExit() occBump() end
function M.onSettingsChanged() occBump() end
function M.getCameraAim(vid, camPos)
  local R, b = state.reach, state.camBasis
  if not (R and R.cur and R.aim and R.aim.hit and (R.w or 0) > 0.02 and b and b.vid == vid and state.refId) then return nil end
  if not isDriverCam() or not cfg.camFollowLean then return nil end
  local h = R.aim.hit
  local veh = scenetree.findObjectById(vid)
  if not veh then return nil end
  local ref = vec3(veh:getPositionXYZ()) + vec3(veh:getNodePositionXYZ(state.refId))
  -- (and how far the reach alone has moved the camera: the view turned only for that - turned for the whole offset
  -- (your fixed camera offset, the g-force sway), it swung the moment a control was only aimed at)
  local r = state.camReachSm or vec3(0, 0, 0)
  return ref + b.L * h.x + b.B * h.y + b.U * h.z, b.L * r.x + b.B * r.y + b.U * r.z
end

-- a hard impact from the vehicle side (car's acceleration averaged over 0.1 s, world, m/s^2)
function M.onCrash(vid, ax, ay, az, kx, ky)
  if vid ~= state.vid or not state.ok then return end
  if state.crash and not state.crash.recover and state.crashSettled then return end   -- a wreck at rest creaking: not a new hit
  local b = state.camBasis
  if not b then return end
  local a = vec3(ax, ay, az)
  local gL = vec3(a:dot(b.L), a:dot(b.B), a:dot(b.U)) * (1 / 9.81)
  if gL:length() < (cfg.crashThreshold or 8) or not cfg.crashEnabled then
    if state.isAI then pcall(aiHit, a, gL, kx, ky) end          -- a knock: AI / traffic drivers react
    return
  end
  crashStart(gL)
end

-- AI / traffic driver reactions when another car hits theirs ------------------------------
REACT_DUR = { flip = 2.5, slam = 2.5, handsup = 1.9, horn = 1.6, wth = 2.0, rage = 2.6 }
REACT_PICK = {                                                    -- temperament -> light / solid hit -> weights
  calm    = { light = { handsup = 0.6, wth = 0.4 },  solid = { wth = 0.5, handsup = 0.2, horn = 0.3 } },
  annoyed = { light = { horn = 0.45, wth = 0.4, rage = 0.15 }, solid = { slam = 0.4, wth = 0.15, flip = 0.25, rage = 0.2 } },
  angry   = { light = { flip = 0.5, horn = 0.3, rage = 0.2 },  solid = { slam = 0.4, flip = 0.3, rage = 0.3 } },
}
function pickWeighted(t)
  local sum = 0
  for _, w in pairs(t) do sum = sum + w end
  local r = math.random() * sum
  for k, w in pairs(t) do r = r - w; if r <= 0 then return k end end
  return next(t)
end
-- start a reaction on the current driver (kind nil = pick by temperament); other = who hit us
function startReaction(kind, other, solid)
  if state.vid and mpRemotePlayerCar and mpRemotePlayerCar(state.vid) then return end   -- (another player's driver: a person - no reactions of his own)
  if not state.temper then
    local r = math.random()
    state.temper = (r < 0.3 and 'calm') or (r < 0.65 and 'annoyed') or 'angry'
  end
  if not kind then
    local tbl = REACT_PICK[state.temper] or REACT_PICK.annoyed
    kind = pickWeighted(solid and tbl.solid or tbl.light)
  end
  state.react = { kind = kind, t = 0, dur = REACT_DUR[kind] or 2, other = other }
  state.reactUntil = state.time + (REACT_DUR[kind] or 2) + 2.5     -- then a short cooldown
  if state.isAI and state.vid and aggroFromReaction then pcall(aggroFromReaction, state.vid, other, kind) end   -- AI vs AI: the other one takes it badly
end
function aiHit(aW, gL, kx, ky)
  local pc = (playerCtx and playerCtx.cfg) or cfg
  if pc.aiReactions == false or state.lite or state.crash then return end   -- (getting angry / fleeing: 11_aggro, for every car)
  -- the sharp part of the jolt (kx, ky: sudden change, measured on the vehicle side); older
  -- senders only send the averaged acceleration
  local hg
  if kx and ky then
    hg = math.sqrt(kx * kx + ky * ky) / 9.81
    if hg > 0.05 then aW = vec3(kx, ky, 0) end
  else
    hg = math.sqrt(gL.x * gL.x + gL.y * gL.y)
  end
  if hg < (pc.aiReactMin or 0.5) then return end                 -- kerbs, potholes, braking: not a hit
  -- hit again soon after: the next reaction is angrier
  if state.lastHitAt and state.time - state.lastHitAt < 12 then state.reactLevel = (state.reactLevel or 0) + 1 else state.reactLevel = 0 end
  state.lastHitAt = state.time
  if state.react or (state.reactUntil and state.time < state.reactUntil) then return end
  -- who hit us: the car right next to us on the side the push came from
  local me = scenetree.findObjectById(state.vid)
  if not me then return end
  local mp = vec3(me:getPositionXYZ())
  local push = vec3(aW.x, aW.y, 0)
  if push:length() < 1e-3 then return end
  push = push * (-1 / push:length())                             -- toward the other car
  local best, bestS
  local okV, vehs = pcall(function() return getAllVehicles and getAllVehicles() or {} end)
  for _, v in ipairs(okV and vehs or {}) do
    local okI, id = pcall(function() return v:getId() end)
    if okI and id and id ~= state.vid then
      local d = vec3(v:getPositionXYZ()) - mp
      d = vec3(d.x, d.y, 0)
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
  if not best then return end
  local solid = hg >= 2 or (state.reactLevel or 0) >= 1
  local kind
  if (state.reactLevel or 0) >= 2 then kind = pickWeighted({ slam = 0.4, flip = 0.35, rage = 0.25 }) end
  startReaction(kind, best, solid)
end

-- app test: the nearest AI driver does this reaction at you
function M.testReaction(kind)
  local pid = playerCtx and playerCtx.state and playerCtx.state.vid
  local camP
  if core_camera and core_camera.getPosition then local okC, p = pcall(core_camera.getPosition); if okC and p then camP = vec3(p.x, p.y, p.z) end end
  local bestVid, bestD
  for vid, c in pairs(M._ctxs or {}) do
    if c ~= playerCtx and c.shown and c.state.ok then
      local v = scenetree.findObjectById(vid)
      if v then
        local d = camP and (vec3(v:getPositionXYZ()) - camP):length() or 0
        if not bestD or d < bestD then bestVid, bestD = vid, d end
      end
    end
  end
  if not bestVid then
    if ui_message then ui_message('DARS: no AI / traffic driver nearby', 3, 'driverArms') end
    return
  end
  inCtx(bestVid, function() state.react = nil; state.reactUntil = nil; startReaction(kind ~= 'random' and kind or nil, pid, true) end)
end

-- hands back on the wheel (key binding "Driver: recover after a crash", the app button)
function M.crashRecover()
  if state.crash then state.crash.recover = true end
end

-- try it out: 'front', 'side' or 'roll'
function M.crashTest(kind)
  if not state.ok then return end
  local g = 9.81
  local a, t = vec3(0, -18 * g, 0), 0.12                                 -- front hit: thrown forward
  if kind == 'side' then a, t = vec3((state.rhd and 1 or -1) * 16 * g, 0, 0), 0.12   -- hit on the driver's side
  elseif kind == 'roll' then a, t = vec3(0, 0, 2 * g), 1.5 end           -- upside down for a moment
  crashStart(a * (1 / g))
  state.crash.test = { a = a, t = t }
end

-- (each car's felt acceleration - its own driver's sway: the AI cars' too, kept by car, not in whichever driver's
-- settings happen to be in use as it comes)
ACC_W, ACC_T = ACC_W or {}, ACC_T or {}
function M.onAccel(vid, x, y, z)
  state.accW = state.accW or {}
  state.accW[vid] = vec3(x, y, z)
  ACC_W[vid], ACC_T[vid] = state.accW[vid], clock or 0
  if vid == state.vid then state.accT = state.time end
end

-- (the car side can show the handbrake lever held for the hand - driverArmsSender HV: said every 2 s)
function M.onHbVisOk(vid)
  state.hbVisOk = state.hbVisOk or {}
  state.hbVisOk[vid] = state.time
end

function M.onHandbrake(vid, value, lever)
  state.handbrakeIn = state.handbrakeIn or {}
  state.handbrakeIn[vid] = value
  state.handbrakeLever = state.handbrakeLever or {}
  state.handbrakeLever[vid] = lever or value
end

-- (paddles - a car with them (named for them, or a dual-clutch gearbox): a manual-mode or sequential up / down shift is a finger flick (the right hand up,
-- the left down - AC's paddle clips), not a reach for the lever. P / R / N / D: the lever, as ever. A car without
-- paddles: the lever. An H-pattern manual: the lever)
PADDLE_T = 0.35                          -- s: the whole flick, out and back
local function selNum(s) return tonumber(tostring(s or ''):match('^[MS](%d+)$')) end
function M.onGear(vid, gearIndex, gearboxType, sel)
  local prev = state.gear[vid]
  local prevSel = state.gearSel and state.gearSel[vid]
  state.gear[vid], state.gearType[vid] = gearIndex, gearboxType
  state.gearSel = state.gearSel or {}
  state.gearSel[vid] = sel
  state.lastMsg[vid] = state.time
  if prev == nil or prev == gearIndex or vid ~= state.vid then return end
  if not (cfg.useACAnim and cfg.acShift) then return end
  -- (paddles: a prop / mesh named for them, or a dual-clutch gearbox - those are shifted with paddles on the wheel,
  -- their paddles often part of the wheel's own model with no name of their own)
  -- (paddle shifts forced on for this car - the menu: every gear change a flick, whatever its gearbox / shifter)
  local force = cfg.paddleForce == true
  if force or ((state.hasPaddles or gearboxType == 'dctGearbox') and gearboxType ~= 'manualGearbox') then
    local dir
    if sel ~= nil and sel ~= '' then
      local a, b = selNum(prevSel), selNum(sel)
      if a and b and a ~= b then dir = b > a and 'up' or 'dn' end      -- (M3 -> M4; to / from P R N D: the lever)
    elseif gearboxType == 'sequentialGearbox' and gearIndex ~= 0 and prev ~= 0 and gearIndex > 0 and prev > 0 then
      dir = gearIndex > prev and 'up' or 'dn'
    end
    if force and not dir and gearIndex > 0 and prev > 0 then dir = gearIndex > prev and 'up' or 'dn' end
    if dir then
      local anim = getAnim and getAnim(cfg.acAnim)
      if anim and anim.paddle then
        -- (the clip whose hand ends up the right one: up the right hand, down the left - mirrored for right-hand drive)
        local key = dir
        if isMirrored and isMirrored() then key = (dir == 'up') and 'dn' or 'up' end
        if anim.paddle[key] then state.paddle = { key = key, t = 0 }; return end
      end
      return                                                          -- (paddles, no clip: no lever either)
    end
  end
  -- (an automatic / dual-clutch / CVT with no shifter found in the car - buttons on the dash, paddles: no lever to
  -- reach for, so no shift)
  -- (a selector of buttons - a bus's: the hand presses the button for the gear picked - 06_reach gearButtonPress)
  if (gearboxType == 'automaticGearbox' or gearboxType == 'dctGearbox' or gearboxType == 'cvtGearbox')
     and not (state.knobNode or state.knobProp) then
    if sel ~= nil and sel ~= '' and gearButtonPress then pcall(gearButtonPress, vid, prevSel, sel) end
    return
  end
  -- (going up through the gears with the throttle down: the hand kept on the knob for the next one a while - 08_frame
  -- SHIFT_LINGER)
  local thr = state.pedalIn and state.pedalIn[vid] and state.pedalIn[vid].throttle or 0
  local up = (gearboxType == 'manualGearbox' or gearboxType == 'sequentialGearbox') and prev > 0 and gearIndex > prev
    and thr > SHIFT_LINGER_THR and not state.hasPaddles and not cfg.paddleForce
  if up then state.shiftLinger = state.time + SHIFT_LINGER end
  if state.shiftT == nil then state.shiftT, state.shiftPre, state.shiftHold = 0, up and { changed = true, rpm = true } or nil, nil   -- (a shift playing: it holds on through this one)
  elseif state.shiftPre then state.shiftPre.changed = true; if up then state.shiftPre.rpm = true end
  elseif up then state.shiftPre = { changed = true, rpm = true } end
  if state.shiftHold then state.shiftHold.t = 0 end                 -- (each change: its own wait on the knob)
end

-------------------------------------------------------------------------------
-- UI app bridge (ui/modules/apps/DriverArms): JSON state out, simple commands in
-------------------------------------------------------------------------------
function M.uiGetState(full)
  local t0 = os.clock()
  local out = uiGetState_(full ~= false)
  UI_POLL = UI_POLL or {}
  UI_POLL.t, UI_POLL.ms, UI_POLL.full, UI_POLL.kb = os.clock(), (os.clock() - t0) * 1000, full ~= false, #out / 1024
  return out
end
function uiGetState_(full)
  if walkCamLoad then pcall(walkCamLoad) end
  local pose = state.lastPose
  local reach = true
  if pose and pose.arms and pose.arms[1] and pose.arms[2] then
    reach = (pose.arms[1].reachable ~= false) and (pose.arms[2].reachable ~= false)
  end
  local legReach = true
  if pose and pose.legs and pose.legs[1] and pose.legs[2] then
    legReach = (pose.legs[1].reachable ~= false) and (pose.legs[2].reachable ~= false)
  end
  local anim = activeAnim and activeAnim() or (cfg.useACAnim and getAnim(cfg.acAnim)) or nil
  local c
  if full then
    if state.time - animListAt > 3 then animList = listAnims(); animListAt = state.time end
    if not configList or os.clock() - configListAt > 2 then configList = listConfigs(); configListAt = os.clock() end
    c = {}
    for k, v in pairs(cfg) do if type(v) ~= 'table' then c[k] = v end end
    -- (the first-person field of view: the walking camera's own, as kept - 12_walker)
    if walkCam then
      if not walkCam.loaded and walkCamLoad then pcall(walkCamLoad) end
      c.walkFpFovOn, c.walkFpFov = walkCam.fovOn == true, walkCam.fov or 80
      c.walkCrosshair = walkCam.crosshair ~= false
    end
    c.carAnim = CAR_ANIM == true                                     -- (getting in / out animated - 19_car, its own file)
  end
  return jsonEncode({
    cfg = c,
    status = {
      model = state.model or '', ok = state.ok, rhd = state.rhd,
      hasConfig = state.hasConfig == true, configName = state.configName or '',
      dirty = cfgDirty() == true,
      pose = poseEditOn and poseEditOn() == true, posePrompt = (poseEdit and poseEdit.prompt) or '',
      poseSel = (poseEdit and poseEdit.on and poseEdit.sel) or '',
      poseAct = (poseEdit and poseEdit.on and poseEdit.act) or 'drive',
      poseActs = (poseEdit and poseEdit.on and poseEditActs and poseEditActs()) or nil,
      leftDirty = leftDirty and (tostring(leftDirty.model) .. (leftDirty.name and (' (' .. leftDirty.name .. ')') or '')) or '',
      test = state.test and state.test.kind or '',
      steer = math.floor((state.steerPrev or 0) + 0.5),
      camera = tostring(core_camera and core_camera.getActiveCamName and core_camera.getActiveCamName(0) or ''),
      wheel = tostring(state.propStatus), wheelAuto = state.wfAuto ~= nil, steerProps = #(state.steerProps or {}),
      knob = tostring(state.knobStatus), armsReach = reach, legReach = legReach,
      look = math.floor(((state.look and state.look.out) or 0) + 0.5),
      handbrake = tostring(state.hbStatus or 'not found') .. ' (' .. tostring(state.hbType or cfg.hbLeverType) .. ')',
      reach = tostring(state.reachStatus or 'idle'),
      bound = tostring(state.boundStatus or 'waiting for the car'),
      aiStatus = tostring(M._aiStatus or 'none yet'),
      perf = tostring(M._perf or ''),
      carSeat = seatMoveStatus and seatMoveStatus() or nil,
      seats = darsSeatUIInfo and darsSeatUIInfo() or nil,
      wheelFit = (state.wheelMesh and wheelFitOf) and (function()
        local f = wheelFitOf(state.wheelMesh); local m = state.wheelMeasured
        return { r = f.r, d = f.d, measured = m ~= nil, R = m and m.R or nil, tube = m and m.tube or nil }
      end)() or nil,
      walkCam = { third = walkCam and walkCam.third == true, dist = walkCam and walkCam.dist or 2.6, side = walkCam and walkCam.side or 0,
                  onFoot = walkerOnFoot and (walkerOnFoot()) == true },
      crash = (not state.crash and 'driving') or (state.crash.recover and 'recovering')
        or (state.crash.since < (cfg.crashThrowTime or 0.6) and ((state.crash.why or string.format('%.0f g', state.crash.peak or 0)) .. ': thrown about'))
        or 'limp - the Recover button / key or a reset puts his hands back',
      hbIn = math.floor(((state.handbrakeIn and state.handbrakeIn[state.vid or -1]) or 0) * 100 + 0.5),
      gearbox = tostring(state.gearType[state.vid or -1] or ''),
      pedals = tostring(state.pedalStatus), feet = tostring(state.feetStatus or ''),
      handlebar = state.barCand ~= nil,
      anim = anim and string.format('%s (lock %d, rim %.3f m)', tostring(cfg.acAnim), anim.lock, anim.wheel.radius) or (cfg.useACAnim and (tostring(cfg.acAnim) .. ' (not found)') or 'procedural'),
      meshes = (props.stage == 'ready' and ('car props (' .. #props.list .. ')')) or (meshes.source and ('scene objects (' .. #meshes.list .. ')')) or (props.stage == 'missing' and 'press Ctrl+R to load meshes') or 'off',
    },
    anims = full and (animList or {}) or nil,
    configs = full and (configList or {}) or nil,
  })
end

-- the seat (the app's Seat panel): forward / back moves the whole body, the lean only the chest (hips kept) -
-- each by what it changed, on to the settings that do it
SEAT_RANGE = { seatFwd = { -0.5, 0.5 }, seatLean = { -0.2, 0.2 }, chestSide = { -0.2, 0.2 }, chestUp = { -0.2, 0.2 } }
function seatSet(key, v)
  local r = SEAT_RANGE[key]
  v = math.max(r[1], math.min(r[2], tonumber(v) or 0))
  local d = v - (cfg[key] or 0)
  cfg[key] = v
  -- (the upper body moved, the hips kept: the whole body one way, the hips back the other)
  if key == 'chestSide' then cfg.acBodySide = (cfg.acBodySide or 0) + d; cfg.hipSide = (cfg.hipSide or 0) - d; return end
  if key == 'chestUp' then cfg.acBodyUp = (cfg.acBodyUp or 0) + d; cfg.hipUp = (cfg.hipUp or 0) - d; return end
  cfg.acBodyFwd = (cfg.acBodyFwd or 0) + d
  if key == 'seatLean' then cfg.hipFwd = (cfg.hipFwd or 0) - d end
end
-- "Fit to this car": a few frames of nudging - the seat forward / back until his legs reach the pedals with
-- the knees a little bent, the lean until his arms reach the wheel with the elbows bent (state.fit, 08_frame)
FIT_ARM, FIT_LEG = 0.80, 0.90            -- reach: hand / foot this far out of the arm's / leg's full length
FIT_FRAMES, FIT_STEP = 120, 0.02         -- at most this many frames; at most this far a frame (m)
local function limbRatio(l)
  if not (l and l.len and l.len > 0) then return nil end
  local base, tip = l.shoulder or l.hip, l.wrist or l.ankle
  if not (base and tip) then return nil end
  return ((tip - base):length() + (l.over or 0)) / l.len, l.len
end
function seatFitStep(pose)
  local f = state.fit
  f.n = f.n + 1
  local ra1, la = limbRatio(pose.arms and pose.arms[1]); local ra2 = limbRatio(pose.arms and pose.arms[2])
  local rl1, ll = limbRatio(pose.legs and pose.legs[1]); local rl2 = limbRatio(pose.legs and pose.legs[2])
  local function done(msg)
    state.fit = nil
    log('I', logTag, string.format('Fit to this car: %s (seat %+.0f cm, lean %+.0f cm, %d frames)', msg, (cfg.seatFwd or 0) * 100, (cfg.seatLean or 0) * 100, f.n))
    if ui_message then ui_message('DARS: ' .. msg, 4, 'driverArms') end
  end
  if not (ra1 and ra2) then
    if f.n > 30 then done('could not fit - no driver pose in this car') end
    return
  end
  local ea = (ra1 + ra2) * 0.5 - FIT_ARM
  local el = (rl1 and rl2) and ((rl1 + rl2) * 0.5 - FIT_LEG) or 0
  if math.abs(ea) < 0.01 and math.abs(el) < 0.01 then return done('seat roughly fitted - use the adjusters, and the adjusters in Advanced, for a perfect fit, then Save') end
  if f.n >= FIT_FRAMES then return done('seat fitted as near as it goes (rough) - use the adjusters, and the adjusters in Advanced, for a perfect fit, then Save') end
  if f.n % 2 == 1 then return end                                -- (one nudge, then a frame to see it)
  local clampS = function(x) return math.max(-FIT_STEP, math.min(FIT_STEP, x)) end
  if ll and el ~= 0 then seatSet('seatFwd', (cfg.seatFwd or 0) + clampS(el * ll * 0.6)) end
  seatSet('seatLean', (cfg.seatLean or 0) + clampS(ea * la * 0.6))
end
-- the posture presets (the app's Driver tab): his back, neck and head, and the seat back
POSTURES = {
  upright = { drvHunch = 8, drvSlump = 2, drvNeck = -4, drvHeadDown = 4, torsoRecline = -5 },
  relaxed = { drvHunch = 24, drvSlump = 10, drvNeck = -12, drvHeadDown = 8, torsoRecline = 0 },
  race = { drvHunch = 14, drvSlump = 4, drvNeck = -18, drvHeadDown = 12, torsoRecline = 12 },
}
function M.uiSet(key, value)
  if key == 'carSeatMove' then if seatMoveSet then seatMoveSet(value) end; return end   -- (31_seatmove: the car's own seat)
  -- (this steering wheel's fine fit - 32_wheelmeasure: kept for the wheel, every car with it, straight away)
  if key == 'wheelFitR' or key == 'wheelFitD' then
    if wheelFitSet and state.wheelMesh then wheelFitSet(state.wheelMesh, key == 'wheelFitR' and 'r' or 'd', value) end
    return
  end
  -- (the first-person field of view: kept with the walking camera - every walk, saved at once - not a car's setting)
  if key == 'walkFpFovOn' or key == 'walkFpFov' then
    if walkCamSet then walkCamSet(key == 'walkFpFovOn' and 'fovOn' or 'fov', value) end
    return
  end
  if key == 'carAnim' then
    if carAnimSet then carAnimSet(value) end
    return
  end
  if key == 'walkCrosshair' then
    if walkCamSet then walkCamSet('crosshair', value) end
    return
  end
  if DEFAULTS[key] == nil or type(DEFAULTS[key]) == 'table' then return end
  if key == 'useACAnim' then return end                           -- (always on: the old tube arms are gone)
  if SEAT_RANGE[key] then seatSet(key, value); return end
  local t = type(DEFAULTS[key])
  if t == 'number' then value = tonumber(value) or cfg[key]
  elseif t == 'boolean' then value = (value == true or value == 'true' or value == 1)
  else value = tostring(value) end
  cfg[key] = value
  if AI_GLOBAL_SET and AI_GLOBAL_SET[key] then aiGlobalSet(key, value) end
  if key == 'gripAngle' then resetHands(state.hands, cfg.gripAngle) end
end

function M.uiAction(name)
  if type(name) ~= 'string' then return end
  if name == 'save' then save()
  elseif name:sub(1, 8) == 'cfgSave:' then saveNamed(name:sub(9)); configList = nil
  elseif name:sub(1, 8) == 'cfgLoad:' then loadNamed(name:sub(9))
  elseif name:sub(1, 10) == 'cfgDelete:' then deleteNamed(name:sub(11)); configList = nil
  elseif name:sub(1, 6) == 'reset:' then
    local keys = {}
    for k in name:sub(7):gmatch('[^,]+') do keys[#keys + 1] = k end
    resetKeys(keys)
    for _, k in ipairs(keys) do if AI_GLOBAL_SET and AI_GLOBAL_SET[k] then aiGlobalSet(k, cfg[k]) end end
  elseif name == 'resetAll' then resetAll()
  elseif name == 'fitSeat' then state.fit = { n = 0 }
  elseif name:sub(1, 8) == 'carSeat:' then if seatMoveSet then seatMoveSet(name:sub(9)) end
  elseif name == 'carSeatApply' then if seatMoveApply then seatMoveApply() end
  elseif name == 'poseEdit' then M.poseEditToggle()
  elseif name:sub(1, 11) == 'poseAnswer:' then poseEditStop(name:sub(12))
  elseif name:sub(1, 8) == 'poseAct:' then poseEditSetAct(name:sub(9))
  elseif name:sub(1, 5) == 'seat:' then if M.uiSeatAction then M.uiSeatAction(name:sub(6)) end
  elseif name == 'discard' then cfgDiscard()
  elseif name:sub(1, 11) == 'leftAnswer:' then
    local L_ = leftDirty
    leftDirty = nil
    if L_ and M._ctxs and M._ctxs[L_.vid] and inCtx then
      local a = name:sub(12)
      if a == 'save' then pcall(inCtx, L_.vid, function() save() end)
      elseif a == 'discard' then pcall(inCtx, L_.vid, function() cfgDiscard() end) end
    end
  elseif name:sub(1, 8) == 'posture:' then
    local p = POSTURES[name:sub(9)]
    if p then for k, v in pairs(p) do cfg[k] = v end end
  elseif name:sub(1, 8) == 'gesture:' then M.gesture(name:sub(9))
  elseif name:sub(1, 6) == 'react:' then M.testReaction(name:sub(7))
  elseif name:sub(1, 6) == 'aggro:' then M.testAggro(name:sub(7))
  elseif name:sub(1, 8) == 'walkCam:' then walkCamSet(name:sub(9))
  elseif name:sub(1, 12) == 'walkCamDist:' then walkCamSet('dist', name:sub(13))
  elseif name:sub(1, 12) == 'walkCamSide:' then walkCamSet('side', name:sub(13))
  elseif name:sub(1, 12) == 'gestureHand:' then cfg.gestureHand = name:sub(13)
  elseif name:sub(1, 4) == 'set:' then                              -- (a row of choices for a setting: set:<key>:<value>)
    local k, v = name:match('^set:([%w_]+):(.*)$')
    if k then M.uiSet(k, v) end
  elseif name:sub(1, 5) == 'test:' then
    local kind = name:sub(6)
    if kind == 'shift' then state.shiftT, state.shiftPre, state.shiftHold = 0, nil, nil
    elseif TEST_LEN[kind] then
      state.test = { kind = kind, t = 0 }
      if state.reach then state.reach.chk = nil end
    end
  elseif name == 'reload' then state.vid = nil; animCache = {}; destroyMeshes(); props.failed = false; props.stage = nil; props.source = nil
  elseif name == 'testShift' then state.shiftT = 0
  elseif name == 'crashFront' then M.crashTest('front')
  elseif name == 'crashSide' then M.crashTest('side')
  elseif name == 'crashRoll' then M.crashTest('roll')
  elseif name == 'crashRecover' then M.crashRecover()
  elseif name == 'hbRedetect' then state.hbProp = nil; state.hbFoot, state.hbFootUp = nil, nil; if state.pedalCandidates then state.pedalCandidates.parkingbrake = nil end
  elseif name == 'hbType' then
    cfg.hbLeverType = (cfg.hbLeverType == 'auto') and 'pullup' or ((cfg.hbLeverType == 'pullup') and 'drift' or ((cfg.hbLeverType == 'drift') and 'foot' or 'auto'))
    if state.hbProp then state.hbProp.armLocal = nil end
    state.hbFoot, state.hbFootUp, state.hbFootPress = nil, nil, nil
    if state.pedalCandidates then state.pedalCandidates.parkingbrake = nil end
  elseif name == 'nextProp' then
    if #state.steerProps > 1 then state.propIdx = (state.propIdx or 0) % #state.steerProps + 1; state.wRef = nil end
  elseif name == 'mirror' then
    cfg.acMirror = (cfg.acMirror == 'auto') and 'on' or ((cfg.acMirror == 'on') and 'off' or 'auto')
  elseif name == 'meshMode' then
    cfg.meshMode = (cfg.meshMode == 'prop') and 'static' or 'prop'; props.failed = false
  elseif name == 'hinge' then
    cfg.pedalHinge = (cfg.pedalHinge == 'auto') and 'hanging' or ((cfg.pedalHinge == 'hanging') and 'floor' or 'auto')
    for _, list in pairs(state.pedalCandidates or {}) do for _, sp in ipairs(list) do sp.armLocal = nil end end
  elseif type(name) == 'string' and name:sub(1, 9) == 'leftFoot:' then cfg.leftFoot = name:sub(10)
  elseif type(name) == 'string' and name:sub(1, 5) == 'anim:' then cfg.acAnim = name:sub(6)
  end
end

-- gestures: 'flip' (middle finger at the car in front). hand: 'left' / 'right' / nil = setting
function M.gesture(kind, hand)
  kind = kind or 'flip'
  if not state.ok or state.crash then return end
  if state.gesture and state.gesture.kind == kind then
    state.gesture.t = math.min(state.gesture.t, 0.30)                -- again while showing it: hold it longer
    if aggroPlayerGesture then pcall(aggroPlayerGesture, kind, true) end
    return
  end
  hand = hand or cfg.gestureHand
  local out
  if hand == 'left' then out = 1 elseif hand == 'right' then out = 2
  else
    -- (auto: the hand on the side he's looking - the window side looking ahead)
    local cl = gestureCamLocal and gestureCamLocal()
    if cl and math.abs(cl.x) > 0.25 then out = cl.x > 0 and 1 or 2 else out = isMirrored() and 2 or 1 end
  end
  state.gesture = { kind = kind, hand = out, t = 0 }
  if aggroPlayerGesture then pcall(aggroPlayerGesture, kind) end    -- the car in front takes it badly
end

function M.toggle() cfg.enabled = not cfg.enabled end
function M.setEnabled(v) cfg.enabled = v and true or false end
function M.toggleUI() log('I', logTag, 'The settings are in the DARS HUD app (UI apps)') end
function M.save() save() end
function M.set(key, value) if DEFAULTS[key] ~= nil then cfg[key] = value end end
function M.getConfig() return cfg end
function M.testShift() state.shiftT = 0 end
-- (console: driverArms.testPaddle('up') / ('dn') - a paddle flick, paddles on the car or not)
function M.testPaddle(dir)
  local key = (dir == 'dn' or dir == 'down') and 'dn' or 'up'
  if isMirrored and isMirrored() then key = (key == 'up') and 'dn' or 'up' end
  state.paddle = { key = key, t = 0 }
end
