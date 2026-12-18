-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArmsSender: runs inside the vehicle.
--  * streams the steering-wheel angle (electrics.steering, degrees, + = left) and
--    gearbox state to the game-engine side (driverArms.lua)
--  * keeps the driver-arm props (added by driverArms.lua) visible/hidden; props are
--    only drawn when the vehicle side calls propUpdate on them every frame
local M = {}
-- (the log: only what's gone wrong - warnings and errors)
M._log = function(lvl, ...) if lvl == 'E' or lvl == 'W' then return log(lvl, ...) end end

local lastSent = nil
local lastGear = nil
local lastPedals = nil
local lastSelector = nil
local stateTimer = 0
local lastHB = nil
local accPrevV = nil
local vLag = nil           -- lagging velocity (crash detection)
local vK, kMed, knockPk = nil, nil, nil   -- knock detection (AI reactions)
-- how much this car reports to the game side (set by it): 3 = everything, finest (the player's
-- car), 2 = everything (an AI driver shown close by), 1 = steering and gears only (far / behind the camera), 0 = nothing but hits and
-- the heartbeat (no driver shown in this car: most traffic)
local live = 3
local leverNames, leverPrev, leverMoving, leverStillT = nil, {}, false, 0   -- (leverWatch)
local leverWatch
local hornIn = false
local lastCrashSent = -9
local crashQuietUntil = 0
local accS = nil          -- smoothed felt acceleration (world, m/s^2, gravity removed)
local lastAcc = nil
local gearbox = nil
local gearboxType = ''
local propIds = {}
local propsVisible = false
local retired = {}
local alwaysHidden = {}
local managed = {}        -- pid -> v.data.props row, when vehicle props.lua already updates it
local headSet = {}        -- helmet pieces: shown only while headVisible (set by the GE side per camera)
local headVisible = false
local idleRows = {}          -- driver pieces not in use: kept hidden
local fmt = string.format
local walkDamp = 1                       -- the walking keys scaled by this (eased down turning round)
-- Unreal-style movement (set by the game side, cfg.walkDrive): this script drives the walker's ball
-- itself - see 'drive' below
local drive = { on = false, vx = 0, vy = 0, base = 1, sprint = false, frozen = false, crouch = false, cam = nil, nodes = nil, set = nil }

-- The MAIN gearbox only. Trucks like the T-series also have range / splitter boxes in the
-- 'gearbox' category; switching those (e.g. the split-mode trigger) must not count as a shift.
local MAIN_TYPES = { manualGearbox = true, automaticGearbox = true, dctGearbox = true,
                     sequentialGearbox = true, cvtGearbox = true }
local AUTO_SELECTOR = { automaticGearbox = true, dctGearbox = true, cvtGearbox = true }
local function findGearbox()
  gearbox, gearboxType = nil, ''
  M._sr = nil                                                       -- (the shift-ready check: its engine read again)
  if not (powertrain and powertrain.getDevicesByCategory) then return end
  local ok, list = pcall(powertrain.getDevicesByCategory, 'gearbox')
  if not ok or type(list) ~= 'table' then return end
  local best, bestScore
  for _, dev in pairs(list) do
    if type(dev) == 'table' then
      local t = tostring(dev.type or '')
      local name = tostring(dev.name or ''):lower()
      local score = 0
      if MAIN_TYPES[t] then score = score + 100 end
      if name == 'gearbox' then score = score + 50 end
      if name:find('range') or name:find('split') or name:find('transfer') or name:find('reduction') or t:lower():find('range') then score = score - 200 end
      local parent = dev.parent
      if type(parent) == 'table' and (tostring(parent.category or ''):find('engine') or tostring(parent.type or ''):find('Engine') or tostring(parent.type or ''):find('Motor')) then
        score = score + 40                      -- directly behind the engine
      end
      if type(dev.gearRatios) == 'table' then score = score + math.min(#dev.gearRatios, 20) end
      if not bestScore or score > bestScore then best, bestScore = dev, score end
    end
  end
  if best then
    gearbox = best
    gearboxType = tostring(best.type or '')
  end
end


-------------------------------------------------------------------------------
-- Bound buttons: when a cabin control's action is fired from a keyboard / controller
-- binding (not by clicking the control), tell the game side so the driver reaches for it.
-- The game side sends the functions those actions call; we wrap them here.
-------------------------------------------------------------------------------
local hooks = {}          -- list of installed wrappers { parent=, field=, orig=, entries= }
local nHooks = 0
local visDirty, visTimer = 3, 0   -- (re-hiding our props: declared up here - setBoundHooks sets it)
local quietUntil = 0      -- ignore calls right after spawn / reset (the game sets things up)
local clock = 0
local lastNotify = {}

local function normArg(a)
  local t = type(a)
  if t == 'number' then return fmt('%g', a) end
  if t == 'boolean' or t == 'string' then return tostring(a) end
  return '?'
end

local function argsMatch(want, ...)
  if want == nil or want == '*' then return true end
  local n = select('#', ...)
  for i = 1, #want do
    local w = want[i]
    if w ~= '*' then
      if i > n then return false end
      if normArg((select(i, ...))) ~= w then return false end
    end
  end
  return true
end

local function notify(h, ...)
  if clock < quietUntil then return end
  for _, e in ipairs(h.entries) do
    if argsMatch(e.args, ...) then
      local phase = e.phase
      if phase == 'change' then
        local val = select(e.valueArg or 1, ...)
        if type(val) == 'boolean' then val = val and 1 or 0 end
        phase = (tonumber(val) or 0) > 0.5 and 'down' or 'up'
      end
      local k = e.key .. phase
      if clock - (lastNotify[k] or -9) > 0.15 then
        lastNotify[k] = clock
        obj:queueGameEngineLua(fmt("if driverArms and driverArms.onBoundAction then driverArms.onBoundAction(%d,%d,%q) end", objectId, e.key, phase))
      end
    end
  end
end

local function wrapField(parent, field, entry)
  if type(parent) ~= 'table' or type(parent[field]) ~= 'function' then return false end
  for _, h in ipairs(hooks) do
    if h.parent == parent and h.field == field then table.insert(h.entries, entry); return true end
  end
  local h = { parent = parent, field = field, orig = parent[field], entries = { entry } }
  h.wrapper = function(...)
    pcall(notify, h, ...)
    return h.orig(...)
  end
  parent[field] = h.wrapper
  table.insert(hooks, h)
  return true
end

-- walking mode: the walker's crouch (player controller) reported to the walking character
local crouchHook
local yawLock = nil                      -- (hanging: the camera turn the walker's controller is given - the way it faces)
local firmRelease                        -- (the walker's suspension let go for a jump: below)
local ballCids, ballTouch, ballOffT      -- (the walker's ball touching anything: below)
local ballTouchNow = false               -- (this very step - not the short grace the report keeps)
local walkJumpMode, pendingJumpAt = false, nil
local walkTier, walkHoldRun, applyWalkTier = 0, false, nil
-- the game's own controller's normal and top ("sprint") speeds (m/s - read from its settings: our walker may
-- have them raised, so a full walk key can ask it for anything our model does)
local pcSpeeds
local function pcTopSpeed()
  if not pcSpeeds then
    pcSpeeds = { normal = 1.8, top = 5 }
    pcall(function()
      for _, c in pairs(v.data.controller or {}) do
        if c.fileName == 'playerController' then
          if tonumber(c.movementSpeedNormal) then pcSpeeds.normal = tonumber(c.movementSpeedNormal) end
          if tonumber(c.movementSpeedSprint) then pcSpeeds.top = tonumber(c.movementSpeedSprint) end
        end
      end
    end)
  end
  return pcSpeeds.top, pcSpeeds.normal
end
-- (the game's own walking - our drive off: its walk / jog / run as before, whatever its top speed is now)
local PC_TIER_SPEED = { [0] = 1.8, 3.4, 5.0 }
local function pcCoefFor(tier)
  local top, normal = pcTopSpeed()
  local want = PC_TIER_SPEED[tier] or normal
  if top - normal < 1e-3 then return tier == 0 and 0 or 1 end
  return math.max(0, math.min(1, (want - normal) / (top - normal)))
end
local function hookCrouch()
  if crouchHook then return true end
  local pc = controller and controller.getControllerSafe and controller.getControllerSafe('playerController')
  if not (pc and type(pc.crouch) == 'function') then return false end
  local on = false
  local function report(v)
    on = v
    drive.crouch = v and true or false
    obj:queueGameEngineLua(fmt("if driverArms and driverArms.onWalkerCrouch then driverArms.onWalkerCrouch(%d,%s) end", objectId, tostring(v)))
  end
  local h = { pc = pc, crouch = pc.crouch, toggle = pc.toggleCrouch }
  -- (the game's own crouch key - C - doesn't crouch him: only the mod's "crouch / slide on foot"
  -- bind does (it goes through modCrouch); standing up is always let through)
  h.wCrouch = function(value, ...)
    local n = tonumber(value) or 0
    if n < 0 and not h.allow then return end
    if n < 0 then report(true) elseif n > 0 then report(false) end
    return h.crouch(value, ...)
  end
  pc.crouch = h.wCrouch
  if type(h.toggle) == 'function' then
    h.wToggle = function(...)
      if not on and not h.allow then return end
      report(not on); return h.toggle(...)
    end
    pc.toggleCrouch = h.wToggle
  end
  -- jump: with the walking character the game side plays a crouch first and then asks for
  -- the jump (doJump, bigger when the jump key was held); speed: Shift cycles walk / jog / run /
  -- sprint (sprint above the game's top speed)
  h.jump = pc.jump
  if type(h.jump) == 'function' then
    h.wJump = function(value, ...)
      if walkJumpMode and (tonumber(value) or 1) > 0 then
        pendingJumpAt = clock
        obj:queueGameEngineLua(fmt("if driverArms and driverArms.onWalkerJumpKey then driverArms.onWalkerJumpKey(%d) end", objectId))
        return
      end
      if (tonumber(value) or 1) > 0 and firmRelease then firmRelease(0.45) end
      return h.jump(value, ...)
    end
    pc.jump = h.wJump
  end
  h.setSpeed, h.toggleSpeed = pc.setSpeedCoef, pc.toggleSpeedCoef
  if type(h.setSpeed) == 'function' then
    -- each press of the speed key (hold or toggle binding) steps up: walk, jog, run, then walk
    -- (Unreal-style movement: a toggle binding switches walking / jogging, a hold binding runs while held)
    h.wToggleSpeed = function()
      if drive.on then drive.base = 1 - drive.base; applyWalkTier(true); return end
      walkTier = (walkTier + 1) % 3; applyWalkTier(true)
    end
    h.wSetSpeed = function(v)
      local held = (tonumber(v) or 0) > 0.5
      if drive.on then
        if held ~= drive.sprint then drive.sprint = held; applyWalkTier(true) end
        walkHoldRun = held
        return
      end
      if held and not walkHoldRun then walkTier = (walkTier + 1) % 3; applyWalkTier(true) end
      walkHoldRun = held
    end
    pc.setSpeedCoef = h.wSetSpeed
    if type(h.toggleSpeed) == 'function' then pc.toggleSpeedCoef = h.wToggleSpeed end
  end
  -- the walking keys (forward / back, left / right): mirrored here and reported, so the game
  -- side knows what you press while the walker is held still (climbing, hanging)
  local walkVec = { x = 0, y = 0 }
  local function reportWalk()
    local x, y = math.max(-1, math.min(1, walkVec.x)), math.max(-1, math.min(1, walkVec.y))
    obj:queueGameEngineLua(fmt("if driverArms and driverArms.onWalkerInput then driverArms.onWalkerInput(%d,%.2f,%.2f) end", objectId, x, y))
  end
  h.walk = {}
  for _, nm in ipairs({ 'walkLeftRight', 'walkUpDown', 'walkLeftRightRaw', 'walkUpDownRaw' }) do
    local orig = pc[nm]
    if type(orig) == 'function' then
      local axis = nm:find('LeftRight') and 'x' or 'y'
      local raw = nm:find('Raw') ~= nil
      local wrap = function(value, ...)
        local n = tonumber(value) or 0
        if raw then walkVec[axis] = n else walkVec[axis] = walkVec[axis] + n end
        reportWalk()
        if drive.on then return end                                  -- (driven by this script: the keys only read)
        -- (slowed down - turning round: the walker gets the keys scaled, as set absolutely)
        if walkDamp < 0.999 and h.pushWalk then h.pushWalk(); return end
        return orig(value, ...)
      end
      h.walk[nm] = { orig = orig, wrap = wrap }
      pc[nm] = wrap
    end
  end
  h.walkVec = walkVec
  -- (the camera's turn - the keys are along it - and frozen or not: read for the drive)
  h.setFreeze, h.setCam = pc.setFreeze, pc.setCameraControlData
  if type(h.setFreeze) == 'function' then
    h.wSetFreeze = function(mode, ...) drive.frozen = (mode == 1); return h.setFreeze(mode, ...) end
    pc.setFreeze = h.wSetFreeze
  end
  if type(h.setCam) == 'function' then
    h.wSetCam = function(data, ...)
      if type(data) == 'table' and data.cameraRotation then
        -- (0.40's walking camera sends its whole turn, looking up / down included: only its heading kept - the
        -- keys go along the ground whatever the pitch; looking straight up / down, the last heading)
        local okF, f = pcall(function() return data.cameraRotation * vec3(0, 1, 0) end)
        if okF and f then
          local fx, fy = f.x, f.y
          local l = math.sqrt(fx * fx + fy * fy)
          if l > 1e-3 then drive.cam = quatFromDir(vec3(fx / l, fy / l, 0), vec3(0, 0, 1)) end
        else
          drive.cam = data.cameraRotation
        end
      end
      -- (hanging: the walker's turn toward the camera kept off - it's told the camera looks the way it faces)
      if yawLock and type(data) == 'table' then
        local d2 = {}; for k, v2 in pairs(data) do d2[k] = v2 end
        d2.cameraRotation = yawLock
        return h.setCam(d2, ...)
      end
      return h.setCam(data, ...)
    end
    pc.setCameraControlData = h.wSetCam
  end
  h.pushWalk = function()
    local rx, ry = h.walk.walkLeftRightRaw, h.walk.walkUpDownRaw
    if not (rx and ry) then return end
    if drive.on then return end
    pcall(rx.orig, walkVec.x * walkDamp); pcall(ry.orig, walkVec.y * walkDamp)
  end
  crouchHook = h
  return true
end

-- the speed step: walk / jog / run (the game's own top speed; the vehicle sandbox doesn't let
-- a mod change the controller's limits)
applyWalkTier = function(report)
  local h = crouchHook
  if not (h and h.setSpeed) then return end
  if drive.on then
    -- (driven: the game's controller at its top speed coefficient - driveGfx asks it for our model's speed out
    -- of that; the gait is this script's)
    h.setSpeed(1)
    if report then obj:queueGameEngineLua(fmt("if driverArms and driverArms.onWalkerTier then driverArms.onWalkerTier(%d,%d) end", objectId, drive.sprint and 2 or drive.base)) end
    return
  end
  h.setSpeed(pcCoefFor(walkTier))
  if report then obj:queueGameEngineLua(fmt("if driverArms and driverArms.onWalkerTier then driverArms.onWalkerTier(%d,%d) end", objectId, walkTier)) end
end
local function setJumpMode(on) walkJumpMode = on and true or false end
-- the walking speed eased down / back up by the game side (0..1 of the keys)
local function setWalkDamp(k)
  local nk = math.max(0, math.min(1, tonumber(k) or 1))
  if math.abs(nk - walkDamp) < 1e-3 then return end
  walkDamp = nk
  if crouchHook and crouchHook.pushWalk then crouchHook.pushWalk() end
end
-------------------------------------------------------------------------------
-- The drive (Unreal-style movement): the walker moved the way Unreal's character movement moves a
-- character. A velocity (the model) goes toward where the keys point (along the camera) at the
-- gait's speed: turned toward the keys by friction (the turning circle grows with speed), sped up
-- at the gait's acceleration, braked to a stop when let go; it gives way when he's held back or
-- pushed. Every physics step the ball gets the torque that rolls him at the model's velocity. The
-- game's controller still keeps him upright and facing the camera (its own push kept to nothing,
-- and its ball lock when he's stopped). Frozen (climbing, knocked over ...) or in the air: nothing.
-------------------------------------------------------------------------------
local function driveNodes()
  if drive.nodes ~= nil then return drive.nodes end
  drive.nodes = false
  local ids = {}
  for _, n in pairs(v.data.nodes or {}) do
    if n.name == 'ib7' then ids[1] = n.cid elseif n.name == 'ib2' then ids[2] = n.cid elseif n.name == 'ib8' then ids[3] = n.cid end
  end
  if ids[1] and ids[2] and ids[3] then drive.nodes = ids end
  return drive.nodes
end
-- the keys as a world direction (along the camera) and how far pressed (0..1)
local autoMv = nil                      -- the game side walking him somewhere (to a car's door): { x, y, m, t }
local function driveInput()
  if autoMv and os.clock() - autoMv.t < 0.4 and autoMv.m > 0 then return autoMv.x, autoMv.y, autoMv.m * walkDamp end
  local h = crouchHook
  local wv = h and h.walkVec
  if not (wv and drive.cam) then return 0, 0, 0 end
  local x, y = math.max(-1, math.min(1, wv.x)), math.max(-1, math.min(1, wv.y))
  local m = math.sqrt(x * x + y * y)
  if m < 0.15 then return 0, 0, 0 end
  if m > 1 then x, y, m = x / m, y / m, 1 end
  local d = drive.cam * vec3(x, y, 0)
  local l = math.sqrt(d.x * d.x + d.y * d.y)
  if l < 1e-6 then return 0, 0, 0 end
  return d.x / l, d.y / l, m * walkDamp
end
-- sliding (the sample's BP_MovementMode_Slide): a boost to 8 m/s for its first 0.2 s (20 m/s2), then
-- on flat ground slowing (5 m/s2) toward 1 m/s; downhill (past 10 deg) its speed 5 m/s, up to 8 at
-- 40 deg (sped up at 3 m/s2); uphill slowing harder (5 - 20 m/s2 for 10 - 40 deg). Keys steer it
-- (turning strength 1/s); let go of them: it slows to a stop. The game side sets it (setSlide).
local SLIDE = { boostT = 0.2, boostSpeed = 8.0, boostAcc = 20.0, afterAcc = 3.0, flatSpeed = 1.0, flatDec = 5.0,
                shallow = 10, steep = 40, shallowSpeed = 5.0, steepSpeed = 8.0, steepDec = 20.0, turn = 1.0 }
local SLIDE_HOLD_SPEED = 4.0                         -- the slide key held, on the flat: slowing only to this (m/s) - one long slide
local function mapRange(v, a, b, c, d)
  local t = (v - a) / (b - a)
  if t < 0 then t = 0 elseif t > 1 then t = 1 end
  return c + (d - c) * t
end
local function slideStep(dt, vx, vy, ix, iy, m)
  local sl, P = drive.slide, SLIDE
  sl.t = sl.t + dt
  local sv = math.sqrt(vx * vx + vy * vy)
  local dx, dy = 0, 0
  if sv > 1e-3 then dx, dy = vx / sv, vy / sv elseif m > 0 then dx, dy = ix, iy end
  if m > 0 then
    local k = math.min(1, dt * P.turn)
    dx, dy = dx + (ix - dx) * k, dy + (iy - dy) * k
    local l = math.sqrt(dx * dx + dy * dy)
    if l > 1e-6 then dx, dy = dx / l, dy / l end
  end
  local slope = sl.slope or 0                                  -- (deg along the way he goes: - downhill)
  local boost = sl.t < P.boostT
  local maxS
  if boost then maxS = P.boostSpeed
  elseif slope > -P.shallow then maxS = sl.hold and SLIDE_HOLD_SPEED or P.flatSpeed   -- (the slide key held: kept sliding)
  else maxS = mapRange(slope, -P.shallow, -P.steep, P.shallowSpeed, P.steepSpeed) end
  if m <= 0 and not sl.hold then maxS = 0 end                   -- (keys let go: it slows to a stop - unless the slide key's held)
  local acc = boost and P.boostAcc or P.afterAcc
  local dec = mapRange(slope, P.shallow, P.steep, P.flatDec, P.steepDec)
  if sv < maxS then sv = math.min(maxS, sv + acc * dt) else sv = math.max(maxS, sv - dec * dt) end
  return dx * sv, dy * sv
end
local function setSlide(on, slope, hold)
  if on then
    drive.slide = drive.slide or { t = 0 }
    drive.slide.slope = tonumber(slope) or 0
    drive.slide.hold = hold == true
    drive.slide.seen = 0                                       -- (not kept up from the game side: it ends)
  else drive.slide = nil end
end

local DRIVE_TORQUE_GRACE = 0.025             -- (s)
local DRIVE_SPIN_PAD = 0.6                  -- (m/s) on top of something: the ball's spin kept under the speed he's meant to go plus this
local DRIVE_SPIN_EVERY = 3                  -- (its spin measured every this many physics steps)
local DRIVE_SUPPORT_VZ = 0.5                -- (m/s) on top of something: pushed only while going up / down slower than this
-- No-roll walking (cfg.walkSkid): his ball no longer rolls him along. The game's controller is
-- kept holding it locked (it's never given the walking keys - it still keeps him upright and facing
-- the camera), its nodes' grip on the ground turned low with the game's own friction setter, and
-- every physics step his whole body is sped up / slowed evenly (every node the same acceleration, no
-- tipping) toward the velocity the drive model wants. Frozen / held / led by the game side: its grip
-- back as it was (as before this). Off: the rolling ball, as before.
local SKID_FRICTION = 0.08                   -- the ball's grip while it slides (the game's ball: 1.5)
local SKID_TAU = 0.04                        -- (s) the body brought to the model's velocity this quickly ...
local SKID_AMAX = 30.0                       -- (m/s2) ... at most this hard
local skid = { on = false, low = false, nodes = nil, ball = nil }
local function skidNodes()
  if skid.nodes ~= nil then return skid.nodes end
  skid.nodes, skid.ball = false, {}
  local list = {}
  for _, n in pairs(v.data.nodes or {}) do
    local okM, m = pcall(obj.getNodeMass, obj, n.cid)
    if okM and m and m > 0 then list[#list + 1] = { n.cid, m } end
    if n.tag == 'ball' then
      local f = tonumber(n.frictionCoef) or 1.5
      skid.ball[#skid.ball + 1] = { n.cid, f, tonumber(n.slidingFrictionCoef) or f }
    end
  end
  if #list > 0 then skid.nodes = list end
  return skid.nodes
end
local function skidGrip(low)
  low = low and true or false
  if low == skid.low then return end
  skidNodes()
  skid.low = low
  for _, b in ipairs(skid.ball or {}) do
    if low then pcall(obj.setNodeFrictionSlidingCoefs, obj, b[1], SKID_FRICTION, SKID_FRICTION)
    else pcall(obj.setNodeFrictionSlidingCoefs, obj, b[1], b[2], b[3]) end
  end
end
local function setSkid(on)
  on = on and true or false
  if on == skid.on then return end
  skid.on = on
  if not on then skidGrip(false); skid.lockBeams(false) end
  drive.lx, drive.ly = nil, nil                        -- (the controller told the keys afresh)
  if log then pcall(log, 'I', 'driverArms', 'walker no-roll walking ' .. (on and 'on' or 'off')) end
end
-- (the ball's turn round his up axis held to the body's: the game's lock beams all run from one point on
-- that axis, so they hold the ball against rolling but not against spinning round it - before, its grip
-- on the ground stopped that; with the grip low, sliding down a hill set it spinning)
skid.SPIN_K = 25.0                           -- (Nm per rad/s) the ball's spin against the body damped this hard ...
skid.SPIN_TMAX = 400.0                       -- (Nm) ... at most
function skid.spinNodes()
  if skid.spinN ~= nil then return skid.spinN end
  skid.spinN = false
  local id = {}
  for _, n in pairs(v.data.nodes or {}) do if n.name then id[n.name] = n.cid end end
  if id.ib7 and id.ib2 and id.ib8 and id.b2 and id.b8 and id.b16 and id.r1 and id.r2 then
    skid.spinN = { ball = { id.ib7, id.ib2, id.ib8 }, body = { id.b2, id.b8, id.b16 }, r1 = id.r1, r2 = id.r2 }
  end
  return skid.spinN
end
function skid.spinDamp()
  local sn = skid.spinNodes()
  if not sn then return end
  local okU, up = pcall(function() return (obj:getNodePosition(sn.r2) - obj:getNodePosition(sn.r1)):normalized() end)
  if not okU or not up or up:length() < 0.5 then return end
  local b, d = sn.ball, sn.body
  local okA, wb = pcall(obj.get3nodeAngularVelocity, obj, up, b[1], b[2], b[3])
  local okB, wd = pcall(obj.get3nodeAngularVelocity, obj, up, d[1], d[2], d[3])
  if not (okA and okB) or wb ~= wb or wd ~= wd then return end
  local rel = wb - wd
  if math.abs(rel) < 0.05 then return end
  local T = math.max(-skid.SPIN_TMAX, math.min(skid.SPIN_TMAX, -skid.SPIN_K * rel))
  obj:apply3nodeTorque(up, T, b[1], b[2], b[3])
end
-- (the ball held from twisting: our walker part's damping-only beams from the bottom ring of his body out
-- to the inner ball - off the centre line, so unlike the game's lock beams they hold it against spinning
-- round it too. Damping only: crouching and the suspension settling aren't fought. Off: nothing, as before)
skid.LOCK_DAMP = 400                         -- (each beam's damping while no-roll walking is on)
function skid.lockBeams(on)
  on = on and true or false
  if skid.locked == on then return end
  skid.locked = on
  if skid.lockIds == nil then
    skid.lockIds = {}
    for _, b in pairs(v.data.beams or {}) do if b.tag == 'driverArmsSpinLock' and b.cid then skid.lockIds[#skid.lockIds + 1] = b.cid end end
    if log then pcall(log, 'I', 'driverArms', 'walker spin-lock beams: ' .. #skid.lockIds .. ' found') end
  end
  for _, cid in ipairs(skid.lockIds) do
    pcall(obj.setBeamSpringDamp, obj, cid, 0, on and skid.LOCK_DAMP or 0, -1, -1)
  end
end
-- (a hit told from a slope: how much his velocity changed this last moment that neither our push nor a
-- slope's steady pull explains - a car, a wall, a shove change it suddenly)
skid.HIT_TAU = 0.05                          -- (s) looked at over about this long ...
skid.HIT_DV = 1.2                            -- (m/s) ... changed this much unexplained: a hit - the drive gives way
skid.AIR_KEEP = 0.25                         -- (s) off the ground this short (a bump, a bounce): his speed not taken from the ball's
function skid.track(dt, vel)
  if skid.pvx then
    local ux = vel.x - (skid.pvx + (skid.ax or 0) * dt)
    local uy = vel.y - (skid.pvy + (skid.ay or 0) * dt)
    local k = math.exp(-dt / skid.HIT_TAU)
    skid.hx, skid.hy = (skid.hx or 0) * k + ux, (skid.hy or 0) * k + uy
  end
  skid.pvx, skid.pvy, skid.ax, skid.ay = vel.x, vel.y, 0, 0
end
function skid.hit() local hx, hy = skid.hx or 0, skid.hy or 0; return hx * hx + hy * hy > skid.HIT_DV * skid.HIT_DV end
-- (the whole body sped up by (ax, ay) this step)
local function skidPush(ax, ay, az)
  local nl = skidNodes()
  if not nl then return end
  az = az or 0
  for i = 1, #nl do
    local m = nl[i][2]
    obj:applyForceVector(nl[i][1], vec3(ax * m, ay * m, az * m))
  end
  skid.ax, skid.ay = ax, ay
end
-- THE GROUND UNDER HIM (no-roll walking - the game side traces it and says, each frame: setGround): how
-- it leans, how far under his ball. Too steep to walk (Unreal's walkable floor angle): he can't run up it -
-- slowed going up past SLOW_DEG, none of it at MAX_DEG - and on it, not held: he slides down. And over the
-- top of a slope / a crest: kept on the ground (Unreal's walking keeps him on the floor) - his speed up off
-- it taken back to what the ground's lean gives, while the ground's this close under him - not launched
-- into the air off its edge by the speed he ran up it with. Not while jumping / in the air
skid.SLOW_DEG = 45                           -- (deg) uphill slowed from here (eased in) ...
skid.MAX_DEG = 65                            -- (deg) ... to none at all here; steeper: he slips and slides down it
skid.STICK_H = 0.45                          -- (m) the ground this close under his ball: kept on it
skid.STICK_AMAX = 25.0                       -- (m/s2) pulled back down on to it at most this hard
skid.STICK_TAU = 0.05                        -- (s)
skid.STICK_DROP = 0.03                       -- (m) the ground ahead at least this much lower than here: kept on it
skid.STOP_DEG = 62                           -- (deg) his speed up a slope down to none here (slipping back past MAX_DEG)
skid.DIAG = false                            -- (the drive's numbers logged every 2 s while he moves)
M.setGround = function(gx, gy, h, jumping, aheadDrop)
  local g = skid.gnd or {}
  g.gx, g.gy, g.h, g.jump, g.age = tonumber(gx) or 0, tonumber(gy) or 0, tonumber(h) or 9, jumping == true, 0
  g.drop = tonumber(aheadDrop) or -1
  skid.gnd = g
end
function skid.ground(dt)
  local g = skid.gnd
  if not g then return nil end
  g.age = g.age + dt
  if g.age > 0.25 then skid.gnd = nil; return nil end
  return g
end
-- (a step / stair / kerb ahead - the ground ahead higher than here by up to STEP_MAX: lifted up on to it, as
-- Unreal's walking steps up. The locked ball slid into a step's edge with next to no grip: pushed along
-- the ground alone it hardly got up a stair. nil: none)
skid.STEP_MAX = 0.45                         -- (m) steps up to this high
skid.STEP_AMAX = 40.0                        -- (m/s2) lifted at most this hard
function skid.stepAz(G, vel, wantSpd)
  if not (G and not G.jump and G.h < skid.STICK_H) then return nil end
  local rise = -(G.drop or 1)
  if rise < 0.05 or rise > skid.STEP_MAX or wantSpd < 0.3 then return nil end
  local hs = math.max(math.sqrt(vel.x * vel.x + vel.y * vel.y), wantSpd)
  local vzT = hs * rise / 0.5 * 1.3 + 0.6
  if vel.z >= vzT then return 0 end
  return math.min(skid.STEP_AMAX, (vzT - vel.z) / 0.05)
end
-- (his speed up a slope over the cap - see driveStep - and the way up it: nil when it's walkable)
function skid.upExcess(G, vx, vy, S)
  if not (G and not G.jump) then return nil end
  local gl = math.sqrt(G.gx * G.gx + G.gy * G.gy)
  if gl < 1e-3 then return nil end
  local deg = math.deg(math.atan(gl))
  if deg <= skid.SLOW_DEG then return nil end
  local ux, uy = G.gx / gl, G.gy / gl
  local up = vx * ux + vy * uy
  local t = math.min(1, (deg - skid.SLOW_DEG) / (skid.STOP_DEG - skid.SLOW_DEG))
  local cut = t * t * (3 - 2 * t)
  local gg = drive.sprint and 2 or drive.base
  local top = (drive.crouch and S.crouch or (S.speed[gg] or S.speed[1])) or 0
  local allowed = top * (1 - cut)
  if up > allowed then return up - allowed, ux, uy end
  return nil
end
-- (how hard he's pulled back down on to the ground this step - over a crest, or a bump in it)
function skid.stickAz(G, vel)
  if not (G and not G.jump and G.h < skid.STICK_H) then return 0 end
  -- (only with the ground ahead no higher than here - over a crest / down a step. Going up on to a step, a
  -- kerb, a bump, pulled down he couldn't get up it)
  if (G.drop or -1) < skid.STICK_DROP then return 0 end
  local vzT = vel.x * G.gx + vel.y * G.gy
  if vel.z > vzT + 0.3 then return -math.min(skid.STICK_AMAX, (vel.z - vzT) / skid.STICK_TAU) end
  return 0
end

local function driveStep(dt)
  if not drive.on or not crouchHook or not drive.set or dt <= 0 then return end
  local S = drive.set
  local okV, vel = pcall(obj.getVelocity, obj)
  if not okV or not vel then return end
  if skid.on and not drive.lie then
    skidGrip(not drive.frozen and not (drive.ext and drive.ext())); skid.lockBeams(true); skid.spinDamp(); skid.track(dt, vel)
    -- (a bump or bounce off the ground: the model kept, not his speed off the ball - bouncing down a hill
    -- otherwise ratcheted him faster and faster)
    skid.G = skid.ground(dt)
    if not drive.frozen and not (ballTouch or drive.support) then
      drive.airT = (drive.airT or 0) + dt
      if drive.airT < skid.AIR_KEEP then
        -- (just off the ground - over a crest: pulled back on to it)
        local az = skid.stickAz(skid.G, vel)
        -- (and bounced up off a steep slope running at it: his speed up it still capped - it carried him on
        -- up past the limit in the air before)
        local ax, ay = 0, 0
        local G0 = skid.G
        if G0 and G0.h < skid.STICK_H then
          local ex_, ux, uy = skid.upExcess(G0, vel.x, vel.y, drive.set)
          if ex_ then
            local a = math.min(SKID_AMAX, ex_ / SKID_TAU)
            ax, ay = -ux * a, -uy * a
          end
        end
        if az ~= 0 or ax ~= 0 or ay ~= 0 then skidPush(ax, ay, az) end
        return
      end
    else drive.airT = 0 end
  end
  if drive.lie then drive.vx, drive.vy = vel.x, vel.y; return end      -- (the dive's slide moving him: not the drive)
  if drive.frozen or not (ballTouch or drive.support) then drive.vx, drive.vy = vel.x, vel.y; return end
  local ix, iy, m = driveInput()
  local g = drive.sprint and 2 or drive.base
  local vx, vy = drive.vx, drive.vy
  local sv = math.sqrt(vx * vx + vy * vy)
  if drive.slide then
    drive.slide.seen = (drive.slide.seen or 0) + dt
    if drive.slide.seen > 0.5 then drive.slide = nil end
  end
  if drive.slide then
    vx, vy = slideStep(dt, vx, vy, ix, iy, m)
  elseif m > 0 then
    local maxS = (drive.crouch and S.crouch or S.speed[g]) * m
    -- (the sample's walking mode: per-gait turning and acceleration - running speeds up slowly past
    -- the jog's speed - and a slower gait eased down to gently)
    local k = math.min(1, dt * ((S.turn and S.turn[g]) or S.friction))
    vx, vy = vx - (vx - ix * sv) * k, vy - (vy - iy * sv) * k
    local a = S.accel[g]
    if g == 2 and S.sprintAccel and sv >= S.speed[1] then a = S.sprintAccel end
    vx, vy = vx + ix * a * dt, vy + iy * a * dt
    local ns = math.sqrt(vx * vx + vy * vy)
    local allowed = math.max(maxS, sv - (S.gaitDecel or S.brake) * dt)
    if ns > allowed and ns > 1e-6 then vx, vy = vx * allowed / ns, vy * allowed / ns end
  elseif sv > 1e-4 then
    local ns = math.max(0, sv - (S.brake + S.brakeFriction * sv) * dt)
    vx, vy = vx * ns / sv, vy * ns / sv
  else
    vx, vy = 0, 0
  end
  -- (no-roll: too steep to walk - see skid.ground)
  local G = skid.on and skid.G or nil
  local steep = false
  if G and not G.jump then
    local gl = math.sqrt(G.gx * G.gx + G.gy * G.gy)
    if gl > 1e-3 then
      local deg = math.deg(math.atan(gl))
      local ux, uy = G.gx / gl, G.gy / gl
      local up = vx * ux + vy * uy
      if up > 0 and deg > skid.SLOW_DEG then
        -- (his speed up it capped - the cap easing down from his full speed at SLOW_DEG to nothing at MAX_DEG.
        -- A share of it taken off every physics step instead piled up - 2000 a second: a dead stop on any of it)
        local t = math.min(1, (deg - skid.SLOW_DEG) / (skid.STOP_DEG - skid.SLOW_DEG))
        local cut = t * t * (3 - 2 * t)
        local gg = drive.sprint and 2 or drive.base
        local top = (drive.crouch and S.crouch or (S.speed[gg] or S.speed[1])) or 0
        local allowed = top * (1 - cut)
        if up > allowed then vx, vy = vx - ux * (up - allowed), vy - uy * (up - allowed) end
      end
      steep = deg > skid.MAX_DEG and G.h < skid.STICK_H
    end
  end
  if steep then
    -- (on it: not held - he slides down it, his keys no help; still going up it (run at it): that stopped)
    drive.vx, drive.vy, drive.m = vel.x, vel.y, m
    local ex_, ux, uy = skid.upExcess(G, vel.x, vel.y, S)
    if ex_ then
      local a = math.min(SKID_AMAX, ex_ / SKID_TAU)
      skidPush(-ux * a, -uy * a, 0)
    end
    if not drive.steepLog and log then drive.steepLog = true; pcall(log, 'I', 'driverArms', 'walker on ground too steep to walk - sliding down it') end
    return
  end
  drive.steepLog = nil
  local stepAz = skid.on and skid.stepAz(G, vel, math.sqrt(vx * vx + vy * vy)) or nil
  -- (held back - a wall, a slope, a car: the model gives way instead of shoving him on)
  local ex, ey = vx - vel.x, vy - vel.y
  local el = math.sqrt(ex * ex + ey * ey)
  local give = el > S.slip and not stepAz                    -- (held up by a step he's going up on to: not given way to)
  if give and skid.on and not skid.hit() then
    -- (no-roll: a slope's pull isn't given way to - only a hit, or being held back: slower than the model
    -- along the way it goes - a wall, a car he walks into)
    local ms = math.sqrt(vx * vx + vy * vy)
    give = ms > 0.3 and (ex * vx + ey * vy) / ms > 0.5 * el
  end
  if give then vx, vy = vel.x + ex / el * S.slip, vel.y + ey / el * S.slip; ex, ey, el = ex / el * S.slip, ey / el * S.slip, S.slip end
  drive.vx, drive.vy, drive.m = vx, vy, m
  local nd = driveNodes()
  -- (only while the ball's really on something this step: in the reported touch's short grace after a
  -- bump threw it up, the torque spun the free ball up - and it hit the ground again flinging him off at
  -- several times his speed)
  local touchNow = ballTouchNow
  if ballCids then
    touchNow = false
    for i = 1, #ballCids do
      local okC, c = pcall(obj.isNodeColliding, obj, ballCids[i])
      if okC and c then touchNow = true; break end
    end
  end
  -- (a few hundredths of a second's grace: the ball's contact flickers rolling over rough ground)
  if touchNow then drive.offT = 0 else drive.offT = (drive.offT or 0) + dt end
  -- (on top of a vehicle / prop the game reports no touch, so it's pushed regardless - but only while it
  -- rests there: not while its ball is bouncing up off its soft surface or coming back down on to it,
  -- the spin it got in the air flinging him on faster when it landed)
  local resting = drive.support and math.abs(vel.z) < DRIVE_SUPPORT_VZ
  -- (and up there the ball never spun faster than the speed he's meant to go: its soft surface lets the ball
  -- slip / lift a moment, the torque spun it up with nothing holding it, and it caught again flinging him on
  -- faster - his speed on a container creeping up. Its spin: its nodes' fastest speed round its middle)
  local spinOk = true
  if drive.support and ballCids and #ballCids > 0 then
    drive.spinN = (drive.spinN or 0) + 1
    if not drive.spin or drive.spinN % DRIVE_SPIN_EVERY == 0 then
      local n = #ballCids
      local vs = drive.spinV or {}; drive.spinV = vs
      local cx, cy, cz = 0, 0, 0
      for i = 1, n do
        local nv = obj:getNodeVelocityVector(ballCids[i])
        vs[i] = nv; cx, cy, cz = cx + nv.x, cy + nv.y, cz + nv.z
      end
      cx, cy, cz = cx / n, cy / n, cz / n
      local m2 = 0
      for i = 1, n do
        local nv = vs[i]
        local dx, dy, dz = nv.x - cx, nv.y - cy, nv.z - cz
        local q = dx * dx + dy * dy + dz * dz
        if q > m2 then m2 = q end
      end
      drive.spin = math.sqrt(m2)
    end
    spinOk = drive.spin <= math.sqrt(vx * vx + vy * vy) + DRIVE_SPIN_PAD
  else drive.spin = nil end
  if skid.on then
    -- (no-roll: the body itself sped toward the model - while it's on something, as the ball's push was)
    -- (over a crest: kept on the ground - his rise taken back to what the ground's lean under him gives)
    local az = skid.stickAz(G, vel)
    if stepAz and stepAz > 0 then az = stepAz end
    -- (what the drive's doing, every 2 s while he moves: finding why he's slower than asked)
    if skid.DIAG then
      local dg = skid.dg or { t = 0, n = 0, ms = 0, vs = 0, az = 0, deg = 0, give = 0 }
      skid.dg = dg
      dg.t, dg.n = dg.t + dt, dg.n + 1
      dg.ms, dg.vs, dg.az = dg.ms + math.sqrt(vx * vx + vy * vy), dg.vs + math.sqrt(vel.x * vel.x + vel.y * vel.y), dg.az + az
      if G then dg.deg = dg.deg + math.deg(math.atan(math.sqrt(G.gx * G.gx + G.gy * G.gy))) end
      if give then dg.give = dg.give + 1 end
      if dg.t > 2 then
        if dg.ms / dg.n > 0.5 and log then
          pcall(log, 'I', 'driverArms', string.format('walker drive (no-roll), last 2 s: wants %.2f m/s, goes %.2f | ground %.0f deg | pulled down %.1f m/s2 | gave way %.0f%% of steps | keys %.2f, sprint %s',
            dg.ms / dg.n, dg.vs / dg.n, dg.deg / dg.n, -dg.az / dg.n, 100 * dg.give / dg.n, m or 0, tostring(drive.sprint)))
        end
        skid.dg = nil
      end
    end
    if el > 0.005 and (drive.offT < DRIVE_TORQUE_GRACE or resting) then
      local a = math.min(SKID_AMAX, el / SKID_TAU)
      skidPush(ex / el * a, ey / el * a, az)
    elseif az ~= 0 then skidPush(0, 0, az) end
    return
  end
  if nd and el > 0.01 and spinOk and (drive.offT < DRIVE_TORQUE_GRACE or resting) then
    local T = math.min(S.tmax, S.kp * el)
    local axis = vec3(ex / el, ey / el, 0):cross(vec3(0, 0, 1))
    obj:apply3nodeTorque(axis, T, nd[1], nd[2], nd[3])
  end
end
-- once a frame: the game's controller kept on (not locking the ball) while he moves, its own push
-- next to nothing; stopped with no keys: its ball lock holds him
local DRIVE_PC_MIN = 1e-3                     -- (the least it's ever asked for: the ball kept unlocked while he moves)
local function driveGfx()
  local h = crouchHook
  if not (drive.on and h) then return end
  local rx, ry = h.walk and h.walk.walkLeftRightRaw, h.walk and h.walk.walkUpDownRaw
  if not (rx and ry and drive.cam) then return end
  local dx, dy = drive.vx or 0, drive.vy or 0
  local moving = (dx * dx + dy * dy) > 0.05 * 0.05 or (drive.m or 0) > 0
  -- (frozen, or the game side moving him - a ragdoll he's led under, a climb, held: our model only copies
  -- the speed he has then. Asking the game's controller for that kept the ball rolling him on and on - a
  -- 30 m/s ragdoll for 20 s: then as in 0.39, the least asked of it)
  local driving = not drive.frozen and not (drive.ext and drive.ext())
  local x, y = 0, 0
  if moving and not skid.on then
    -- 0.40: the game's controller pushes toward the speed its walk key asks for - and brakes anything faster
    -- (0.39 only ever pushed). So it's asked for what our model wants now: the same way, as fast, out of its
    -- top speed (it's at its top speed coefficient while we drive: applyWalkTier) - it helps, not brakes
    local l = math.sqrt(dx * dx + dy * dy)
    local sp = l
    if l < 1e-3 then local ix, iy = driveInput(); dx, dy, l, sp = ix, iy, 1, 0 end
    local R, F = drive.cam * vec3(1, 0, 0), drive.cam * vec3(0, 1, 0)
    x, y = (dx * R.x + dy * R.y) / math.max(l, 1e-6), (dx * F.x + dy * F.y) / math.max(l, 1e-6)
    local n = math.sqrt(x * x + y * y)
    local k = driving and math.max(DRIVE_PC_MIN, math.min(1, sp / (pcTopSpeed()))) or DRIVE_PC_MIN
    if n > 1e-6 then x, y = x / n * k, y / n * k else x, y = 0, k end
    -- (only sent when it's changed a little: not a call every frame for nothing)
    if drive.lx and math.abs(x - drive.lx) + math.abs(y - drive.ly) < 0.002 then x, y = drive.lx, drive.ly end
  end
  if x ~= drive.lx or y ~= drive.ly then
    drive.lx, drive.ly = x, y
    pcall(rx.orig, x); pcall(ry.orig, y)
  end
end
local function setDrive(on, set)
  on = on and true or false
  if type(set) == 'table' then drive.set = set end
  if on and not drive.set then return end
  if on == drive.on then return end
  local h = crouchHook
  drive.on = on
  drive.vx, drive.vy, drive.lx, drive.ly = 0, 0, nil, nil
  if on then
    drive.base, drive.sprint = 0, false                 -- (walking to begin with - the sprint key runs flat out)
    -- (this script's step every physics step: the game's hook switched on for this vehicle)
    if type(enablePhysicsStepHook) == 'function' then pcall(enablePhysicsStepHook) end
    pcall(function() local vl = obj:getVelocity(); drive.vx, drive.vy = vl.x, vl.y end)
    applyWalkTier(true)
  else
    skidGrip(false)                                                  -- (the ball's grip as it was)
    if h and h.pushWalk then h.pushWalk() end                        -- (the keys as pressed back to the controller)
    applyWalkTier(true)
  end
  if log then pcall(log, 'I', 'driverArms', 'walker drive (Unreal-style movement) ' .. (on and 'on' or 'off')) end
end
-- the mod's own keys (game side actions): run while held / walk toggle
local function setSprint(held) if drive.on and held ~= drive.sprint then drive.sprint = held and true or false; applyWalkTier(true) end end
local function toggleWalk() if drive.on then drive.base = 1 - drive.base; applyWalkTier(true) end end

-- the game side used the jump key itself (climbing): no jump of ours after the wait
local function cancelJump() pendingJumpAt = nil end

-- The walker's body rides on its ball on a long, soft spring (the jbeam's 'ballShock', ~2800 N/m):
-- it bobs up and down on it, and the ball hangs ~15 cm lower whenever he's off the ground. Firmed
-- up with the jbeam's own spare beam beside it ('suspensionLock', shipped with spring 0): held at
-- the length he stands at. Let go for a jump (the game's jump pushes the body up off the ball) and
-- eased back after it. Nothing in the game files is changed - only this walker, while it runs.
-- (gentle: the body's top node weighs ~1.6 kg - a stiff / heavily damped beam on it makes it
-- shake; the shipped spring is 2800 / 480 - this adds 4x the spring and under that damping again)
local FIRM_SPRING, FIRM_DAMP = 12000, 350
local FIRM_MIN, FIRM_MAX = 1.28, 1.48     -- (the body-ball length it may be held at: around the shipped 1.5 m, less its sag)
local firm = { on = false, state = 'off' }
local function firmFind()
  if firm.cid ~= nil then return firm.cid end
  firm.cid = false
  for _, b in pairs(v.data.beams or {}) do
    if b.tag == 'suspensionLock' and b.cid then firm.cid, firm.n1, firm.n2 = b.cid, b.id1, b.id2 end
  end
  return firm.cid
end
local function firmDist()
  local okD, d = pcall(function()
    local a, b = obj:getNodePosition(firm.n1), obj:getNodePosition(firm.n2)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
  end)
  return okD and d or nil
end
local function firmSet(spring, damp)
  if firm.cid then pcall(obj.setBeamSpringDamp, obj, firm.cid, spring, damp, -1, -1) end
end
local function firmLen(l)
  if firm.cid and l then pcall(obj.setBeamLength, obj, firm.cid, l) end
end
local function setFirm(on)
  on = on and true or false
  if on and not firmFind() then return end
  if on == firm.on then return end
  firm.on = on
  if on then firm.state, firm.t, firm.sum, firm.nS, firm.age = 'learn', 0, 0, 0, 0
  else firm.state = 'off'; firmSet(0, 0) end
end
-- jumping: the body free of the ball for a moment
firmRelease = function(t)
  if not firm.on or firm.state == 'learn' then return end
  firmSet(0, 0)
  firm.state, firm.t, firm.hold = 'free', 0, t or 0.5
end
-- climbing: held at its standing length now (back from a jump's let-go straight away)
local function firmHold()
  if not firm.on or not firm.len or firm.state ~= 'free' then return end
  firm.cur = firmDist() or firm.len
  firmLen(firm.cur); firmSet(FIRM_SPRING, FIRM_DAMP)
  firm.state, firm.t = 'ease', 0
end
local function firmUpdate(dt)
  if not firm.on or not firm.cid then return end
  firm.t = (firm.t or 0) + dt
  firm.age = (firm.age or 0) + dt
  if firm.state == 'learn' then
    -- (not straight after spawning / a reset: the shipped spring takes ~0.5 s to reach its length)
    if firm.age < 2.0 then firm.t = 0; return end
    -- (standing still on the ground: the length he stands at, averaged over half a second)
    local okV, vel = pcall(function() return obj:getVelocity() end)
    local still = okV and vel and math.sqrt(vel.x * vel.x + vel.y * vel.y) < 0.3 and math.abs(vel.z) < 0.2 and ballTouch
    local d = firmDist()
    if still and d then firm.sum, firm.nS = firm.sum + d, firm.nS + 1 else firm.sum, firm.nS, firm.t = 0, 0, 0 end
    if firm.t > 1.0 and firm.nS > 10 then
      firm.len = math.max(FIRM_MIN, math.min(FIRM_MAX, firm.sum / firm.nS))
      if log then pcall(log, 'I', 'driverArms', string.format('walker suspension held at %.2f m (measured standing %.2f m)', firm.len, firm.sum / firm.nS)) end
      firm.cur = firmDist() or firm.len
      firmLen(firm.cur); firmSet(FIRM_SPRING, FIRM_DAMP)
      firm.state, firm.t = 'ease', 0
    end
  elseif firm.state == 'free' then
    -- (back once the jump is done: on the ground again, or after a while in the air)
    if firm.t > firm.hold and (ballTouch or firm.t > 1.2) then
      firm.cur = firmDist() or firm.len
      firmLen(firm.cur); firmSet(FIRM_SPRING, FIRM_DAMP)
      firm.state, firm.t = 'ease', 0
    end
  elseif firm.state == 'ease' then
    -- (from where the ball is to the length he stands at, over a quarter second - no snap)
    local k = math.min(1, firm.t / 0.4)
    firmLen(firm.cur + (firm.len - firm.cur) * k)
    if k >= 1 then firm.state = 'held' end
  end
end

-- the jump itself: the game's own (same physics), after the game side's crouch
local function doJump(k)
  pendingJumpAt = nil
  local h = crouchHook
  if h and h.jump then firmRelease(0.45); pcall(h.jump, 1) end
end
local function unhookCrouch()
  local h = crouchHook
  if not h then return end
  setFirm(false)                                                    -- (its suspension as shipped)
  if h.pc.crouch == h.wCrouch then h.pc.crouch = h.crouch end
  if h.wToggle and h.pc.toggleCrouch == h.wToggle then h.pc.toggleCrouch = h.toggle end
  if h.wJump and h.pc.jump == h.wJump then h.pc.jump = h.jump end
  if h.wToggleSpeed and h.pc.toggleSpeedCoef == h.wToggleSpeed then h.pc.toggleSpeedCoef = h.toggleSpeed end
  if h.wSetSpeed and h.pc.setSpeedCoef == h.wSetSpeed then h.pc.setSpeedCoef = h.setSpeed end
  if h.wSetFreeze and h.pc.setFreeze == h.wSetFreeze then h.pc.setFreeze = h.setFreeze end
  if h.wSetCam and h.pc.setCameraControlData == h.wSetCam then h.pc.setCameraControlData = h.setCam end
  drive.on = false
  if walkDamp < 1 then walkDamp = 1; if h.pushWalk then h.pushWalk() end end      -- (full speed again)
  for nm, e in pairs(h.walk or {}) do if h.pc[nm] == e.wrap then h.pc[nm] = e.orig end end
  walkTier, walkHoldRun, walkJumpMode = 0, false, false
  pcall(applyWalkTier, false)                                       -- (sprint speed back to the game's)
  crouchHook = nil
end

local function unwrapAll()
  for i = #hooks, 1, -1 do
    local h = hooks[i]
    if h.parent[h.field] == h.wrapper then h.parent[h.field] = h.orig end
  end
  hooks, nHooks = {}, 0
end

local function resolvePath(path)
  local cur = _G
  local parent, field
  for part in path:gmatch('[^%.]+') do
    if type(cur) ~= 'table' then return nil end
    parent, field = cur, part
    cur = cur[part]
  end
  return parent, field
end

-- list entries: { key=, phase='down'|'up'|'change', args={...}|nil, valueArg=,
--                 path='electrics.toggle_lights' | ctrl='esc' | ctype='lightbar', fn= }
local watches = {}
local function setBoundHooks(list)
  unwrapAll()
  watches = {}
  for _, e in ipairs(list or {}) do
    local ok = pcall(function()
      if e.watch then
        local ev = electrics and electrics.values
        watches[#watches + 1] = { name = e.watch, last = ev and ev[e.watch], h = { entries = { e } } }
        nHooks = nHooks + 1
      elseif e.path then
        local parent, field = resolvePath(e.path)
        if parent and wrapField(parent, field, e) then nHooks = nHooks + 1 end
      elseif e.ctrl and controller then
        local c = controller.getController and controller.getController(e.ctrl)
        if c and wrapField(c, e.fn, e) then nHooks = nHooks + 1 end
      elseif e.ctype and controller and controller.getControllersByType then
        for _, c in pairs(controller.getControllersByType(e.ctype) or {}) do
          if wrapField(c, e.fn, e) then nHooks = nHooks + 1 end
        end
      end
    end)
  end
  if nHooks == 0 then nHooks = -1 end      -- "received, nothing to hook"
  quietUntil = clock + 1.5
  visDirty = 5                          -- (props.lua's reset shows every prop again: hide ours again)
end

-- the walker's ball touching anything (ground, a car, a container - the game side's ray only
-- sees the static world): reported on change, letting go only after a short gap
local function walkerContact(dt)
  if not ballCids then
    ballCids = {}
    for _, n in pairs(v.data.nodes or {}) do if n.tag == 'ball' then ballCids[#ballCids + 1] = n.cid end end
  end
  if #ballCids == 0 then return end
  local on = false
  for i = 1, #ballCids do
    local okC, c = pcall(obj.isNodeColliding, obj, ballCids[i])
    if okC and c then on = true; break end
  end
  ballTouchNow = on
  if on then ballOffT = 0 else ballOffT = (ballOffT or 0) + dt end
  local rep = on or (ballOffT or 0) < 0.08
  if rep ~= ballTouch then
    ballTouch = rep
    obj:queueGameEngineLua(fmt("if driverArms and driverArms.onWalkerContact then driverArms.onWalkerContact(%d,%s) end", objectId, tostring(rep)))
  end
end

-- WATER: the walker's nodes in water or not (the game's own test, whatever the map's water is): how many,
-- the highest wet one and the lowest dry one (the surface between them) - reported ~15 times a second while
-- any is wet, once more when none is
local waterCids, waterT, waterWas = nil, 0, false
local function walkerWater(dt)
  if not obj.inWater then return end
  waterT = waterT + dt
  if waterT < 0.066 then return end
  waterT = 0
  if not waterCids then
    waterCids = {}
    for _, n in pairs(v.data.nodes or {}) do waterCids[#waterCids + 1] = n.cid end
  end
  local n = #waterCids
  if n == 0 then return end
  local vp = obj:getPosition()
  local wet, wetTop, dryBot = 0, -1e9, 1e9
  for i = 1, n do
    local cid = waterCids[i]
    local okW, inW = pcall(obj.inWater, obj, cid)
    local z = vp.z + obj:getNodePosition(cid).z
    if okW and inW then wet = wet + 1; if z > wetTop then wetTop = z end
    elseif z < dryBot then dryBot = z end
  end
  if wet > 0 or waterWas then
    waterWas = wet > 0
    obj:queueGameEngineLua(fmt("if driverArms and driverArms.onWalkerWater then driverArms.onWalkerWater(%d,%d,%d,%.3f,%.3f) end", objectId, wet, n, wetTop, dryBot))
  end
end

-- SOUNDS (the walker): the mod's sound files played at his feet - one source per file, made the first time
-- it's asked for (the game's own sound sources, as its tyres' and crashes' - placed at a node, heard in 3D)
local SFX_DIR = 'art/sound/driverArms/'
local sfxSrc, sfxNode, sfxLoops = {}, nil, {}
local function sfxNodeId()
  if sfxNode then return sfxNode end
  -- (the lowest of the walker's ball - his feet; else its reference node)
  local best, bz
  for _, n in pairs(v.data.nodes or {}) do
    if n.tag == 'ball' then
      local okP, p = pcall(obj.getNodePosition, obj, n.cid)
      if okP and p and (not bz or p.z < bz) then best, bz = n.cid, p.z end
    end
  end
  sfxNode = best or (v.data.refNodes and v.data.refNodes[0] and v.data.refNodes[0].ref) or 0
  return sfxNode
end
local function sfxGet(name, loop)
  local s_ = sfxSrc[name]
  if s_ == nil then
    -- (a name with a path: one of the game's own files, as it is - else ours)
    local path = name:find('/') and name or (SFX_DIR .. name .. '.ogg')
    local okS, id = pcall(obj.createSFXSource, obj, path, loop and 'AudioDefaultLoop3D' or 'AudioDefault3D', 'driverArms_' .. name:gsub('[^%w_]', '_'), sfxNodeId())
    s_ = (okS and id) or false
    sfxSrc[name] = s_
    if not s_ then obj:queueGameEngineLua(fmt("log('W', 'driverArms', %q)", 'Sounds: could not load ' .. path)) end
  end
  return s_ or nil
end
M.sfx = function(name, vol, pitch)
  local id = sfxGet(name, false)
  if not id then return end
  pcall(obj.setVolumePitchCT, obj, id, vol or 1, pitch or 1, 0, 0)
  pcall(obj.cutSFX, obj, id)
  pcall(obj.playSFX, obj, id)
end
-- a loop: its loudness / pitch set (0: stopped)
M.sfxLoop = function(name, vol, pitch)
  local id = sfxGet(name, true)
  if not id then return end
  vol = vol or 0
  if vol > 0.005 then
    pcall(obj.setVolumePitchCT, obj, id, vol, pitch or 1, 0, 0)
    if not sfxLoops[name] then sfxLoops[name] = true; pcall(obj.playSFX, obj, id) end
  elseif sfxLoops[name] then
    sfxLoops[name] = nil
    pcall(obj.setVolumePitchCT, obj, id, 0, pitch or 1, 0, 0)
    pcall(obj.stopSFX or obj.cutSFX, obj, id)
  end
end
M.sfxStopAll = function()
  for name in pairs(sfxLoops) do M.sfxLoop(name, 0) end
end

-- WHAT HE'S STANDING ON: the ground's surface type under the walker's ball (the game's own: what its
-- collisions report - asphalt, dirt, grass, metal ...), told to the game side when it changes
local ballSet, gmNow, gmT, gmSent, gmCand, gmCandT, gmPair = nil, nil, 0, nil, nil, 0, nil
local function gmCollision(id1, m1, m2)
  if not ballSet then return end
  if not ballSet[id1] then return end
  -- (the other side's surface: not the ball's own)
  local own = ballSet[id1]
  local m = (m2 ~= own) and m2 or m1
  if m and m >= 0 then gmNow, gmT, gmPair = m, clock, gmPair or { m1, m2, own } end
end
local function hookGround()
  if ballSet then return end
  ballSet = {}
  for _, n in pairs(v.data.nodes or {}) do if n.tag == 'ball' then ballSet[n.cid] = n.nodeMaterial or -1 end end
  if not next(ballSet) then return end
  local orig = rawget(_G, 'onNodeCollision')
  if type(orig) ~= 'function' then return end
  rawset(_G, 'onNodeCollision', function(id1, pos, normal, nodeVel, perpendicularVel, slipVec, slipVel, slipForce, normalForce, depth, materialId1, materialId2)
    orig(id1, pos, normal, nodeVel, perpendicularVel, slipVec, slipVel, slipForce, normalForce, depth, materialId1, materialId2)
    gmCollision(id1, materialId1, materialId2)
  end)
end
local function groundReport()
  hookGround()
  if not gmNow or clock - gmT > 0.5 then return end
  -- (changed and held a moment: told)
  if gmNow ~= gmCand then gmCand, gmCandT = gmNow, clock end
  if gmCand ~= gmSent and clock - gmCandT > 0.08 then
    gmSent = gmCand
    local pr = gmPair or {}
    obj:queueGameEngineLua(fmt("if driverArms and driverArms.onWalkerGround then driverArms.onWalkerGround(%d,%d,%d,%d,%d) end", objectId, gmSent, pr[1] or -9, pr[2] or -9, pr[3] or -9))
  end
end

local unmanaged = {}          -- shown pieces props.lua doesn't know (updated here every frame)
local rowsByPid = nil
-- a prop row shown / hidden (hidden: off props.lua's per-frame list too)
local function setRow(row, vis)
  if vis then
    row.hidden, row.disabled = false, false
  elseif not (row.hidden and row.disabled) then
    row.hidden, row.disabled = true, false
    pcall(obj.propUpdate, obj, row.pid, 0, 0, 0, 0, 0, 0, false, 0, 0)   -- (hidden now, then left alone)
    row.disabled = true
  end
end
local function applyVis()
  for i = 1, #propIds do
    local pid = propIds[i]
    local row = managed[pid]
    if row then setRow(row, propsVisible and (not headSet[pid] or headVisible)) end
  end
  for i = 1, #idleRows do setRow(idleRows[i], false) end
  for pid, row in pairs(alwaysHidden) do
    if row ~= true then setRow(row, false) else obj:propUpdate(pid, 0, 0, 0, 0, 0, 0, false, 0, 0) end
  end
end

local costT, costN = 0, 0                -- this script's own time (reported with the heartbeat)
-- SHIFT COMING: the engine high in its revs with the throttle down in a gear below the top one - the shifting hand
-- goes to the knob ready (the game side: driverArms.onShiftReady), before the gear change itself. Told on change only.
-- Manual and sequential gearboxes (the ones the player shifts himself). M._sr: { on, max }
M._SR_ON, M._SR_OFF = 0.88, 0.82          -- (ready from this share of the engine's top revs; off again below this)
M._SR_THR_ON, M._SR_THR_OFF = 0.5, 0.3    -- (with the throttle down at least this far; off again below this)
function M._shiftReadyTick(ev)
  local sr = M._sr
  if not sr then sr = { on = false }; M._sr = sr end
  -- (the range splitter switched - a truck's: its own electric. The game side moves the hand: the twin stick's range
  -- lever flipped, or the thumb on the knob's switch - driverArms.onSplitter. Told on change, not the first look)
  local sp = tonumber(ev.splitter_state)
  if sp ~= nil then
    if sr.split ~= nil and sp ~= sr.split then
      obj:queueGameEngineLua(fmt("if driverArms and driverArms.onSplitter then driverArms.onSplitter(%d,%d) end", objectId, sp))
    end
    sr.split = sp
  end
  local want = false
  if gearbox and (gearboxType == 'manualGearbox' or gearboxType == 'sequentialGearbox') then
    if not sr.max then
      local eng = powertrain and powertrain.getDevice and powertrain.getDevice('mainEngine')
      sr.max = (eng and tonumber(eng.maxRPM)) or tonumber(ev.maxrpm) or 0
    end
    local mx, rpm, thr = sr.max or 0, tonumber(ev.rpm) or 0, tonumber(ev.throttle) or 0
    local gi, top = tonumber(gearbox.gearIndex) or 0, tonumber(gearbox.maxGearIndex) or 99
    if mx > 500 and gi > 0 and gi < top then
      if sr.on then want = rpm >= mx * M._SR_OFF and thr >= M._SR_THR_OFF
      else want = rpm >= mx * M._SR_ON and thr >= M._SR_THR_ON end
    end
  end
  if want ~= sr.on then
    sr.on = want
    obj:queueGameEngineLua(fmt("if driverArms and driverArms.onShiftReady then driverArms.onShiftReady(%d,%s) end", objectId, tostring(want)))
  end
end

local function updateGFXInner(dt)
  clock = clock + dt
  -- (just reset: the sounds from before kept silent - see onReset)
  local mu = drive.sfxMute
  if mu then
    mu.t = mu.t - dt
    for i = 1, #mu.ids do pcall(obj.setVolumePitchCT, obj, mu.ids[i], 0, 1, 0, 0); pcall(obj.stopSFX or obj.cutSFX, obj, mu.ids[i]) end
    if mu.t <= 0 then drive.sfxMute = nil end
  end
  pcall(drive.folHitCheck)
  if crouchHook then walkerContact(dt); pcall(walkerWater, dt); pcall(groundReport); driveGfx() end
  -- the game side didn't answer a jump key (no walking character): jump as the game does
  if pendingJumpAt and clock - pendingJumpAt > 1.0 then
    pendingJumpAt = nil
    local h = crouchHook
    if h and h.jump then firmRelease(0.45); pcall(h.jump, 1) end
  end
  if crouchHook then firmUpdate(dt) end
  -- (the walk / jog / run speed stays as you set it - only Shift changes it; climbing, jumping or
  -- standing still don't put it back to walking)
  if #watches > 0 then
    local ev = electrics.values
    for i = 1, #watches do
      local w = watches[i]
      local val = ev[w.name]
      if val ~= w.last then
        w.last = val
        notify(w.h)
      end
    end
  end
  local ev0 = electrics.values
  -- horn (the player honking at other drivers): reported on change, always
  local hn = ev0.horn
  hn = hn == true or (tonumber(hn) or 0) > 0.5
  if hn ~= hornIn then
    hornIn = hn
    obj:queueGameEngineLua(fmt("if driverArms and driverArms.onHorn then driverArms.onHorn(%d,%s) end", objectId, tostring(hn)))
  end
  local s = electrics.values.steering or 0
  if live >= 1 and (lastSent == nil or math.abs(s - lastSent) > 0.05) then
    lastSent = s
    obj:queueGameEngineLua(fmt("if driverArms then driverArms.onSteer(%d,%.3f) end", objectId, s))
  end
  local ev = electrics.values
  local t, b, c = ev.throttle or 0, ev.brake or 0, ev.clutch or 0
  -- (and what the player himself presses - the car's own brakes / an auto clutch aside: pose mode's feet)
  local ti, bi, ci = ev.throttle_input or t, ev.brake_input or b, ev.clutch_input or 0
  if live >= 2 and (lastPedals == nil or math.abs(t - lastPedals[1]) > 0.01 or math.abs(b - lastPedals[2]) > 0.01 or math.abs(c - lastPedals[3]) > 0.01
     or math.abs(ti - lastPedals[4]) > 0.01 or math.abs(bi - lastPedals[5]) > 0.01 or math.abs(ci - lastPedals[6]) > 0.01) then
    lastPedals = {t, b, c, ti, bi, ci}
    obj:queueGameEngineLua(fmt("if driverArms and driverArms.onPedals then driverArms.onPedals(%d,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f) end", objectId, t, b, c, ti, bi, ci))
  end
  if live >= 2 and M._shiftReadyTick then pcall(M._shiftReadyTick, ev) end
  if AUTO_SELECTOR[gearboxType] then
    -- automatics: animate when the selector moves (P/R/N/D/M..., incl. manual-mode gears),
    -- not on the gearbox's own automatic up/down shifts
    local sel = tostring(ev.gear or '')
    if sel ~= '' and sel ~= lastSelector then
      local first = lastSelector == nil
      lastSelector = sel
      lastGear = (lastGear or 0) + (first and 0 or 1)
      obj:queueGameEngineLua(fmt("if driverArms then driverArms.onGear(%d,%d,%q,%q) end", objectId, lastGear, gearboxType, sel))
    end
  else
    local gi = gearbox and gearbox.gearIndex
    if gi ~= nil and gi ~= lastGear then
      lastGear = gi
      obj:queueGameEngineLua(fmt("if driverArms then driverArms.onGear(%d,%d,%q) end", objectId, gi, gearboxType))
    end
  end
  -- the gear lever's own animation (the game's propAnimation controllers: H-pattern, sequential, selector,
  -- two-axis): still moving or settled - the shifting hand stays on the knob till it's done (leverWatch)
  if live >= 2 then pcall(leverWatch, dt) end
  -- handbrake input (0..1)
  -- handbrake: the player's input AND where the lever actually is (electrics.parkingbrake,
  -- what the lever prop shows - it keeps moving after the input changes)
  local hb = ev.parkingbrake_input or ev.parkingbrake or 0
  local lv = ev.parkingbrake or hb
  if type(hb) == 'boolean' then hb = hb and 1 or 0 end
  if type(lv) == 'boolean' then lv = lv and 1 or 0 end
  if live >= 2 and (lastHB == nil or math.abs(hb - lastHB[1]) > 0.005 or math.abs(lv - lastHB[2]) > 0.005) then
    lastHB = { hb, lv }
    obj:queueGameEngineLua(fmt("if driverArms and driverArms.onHandbrake then driverArms.onHandbrake(%d,%.3f,%.3f) end", objectId, hb, lv))
  end
  -- felt acceleration for the body sway, measured here with the physics' own time step
  -- (doing it per rendered frame on the game side gives a noisy, jittery result)
  if dt > 1e-4 and obj.getVelocity then
    local okV, v = pcall(function() return obj:getVelocity() end)
    if okV and v then
      local vx, vy, vz = v.x, v.y, v.z
      if accPrevV then
        local ax, ay, az = (vx - accPrevV[1]) / dt, (vy - accPrevV[2]) / dt, (vz - accPrevV[3]) / dt
        if ax * ax + ay * ay + az * az > 6400 then ax, ay, az = 0, 0, 0 end    -- reset / teleport
        az = az + 9.81                                                           -- what the body feels
        local k = math.min(1, dt / 0.08)
        if not accS then accS = { ax, ay, az } end
        accS[1] = accS[1] + (ax - accS[1]) * k
        accS[2] = accS[2] + (ay - accS[2]) * k
        accS[3] = accS[3] + (az - accS[3]) * k
      end
      accPrevV = { vx, vy, vz }
      -- crash detection: average acceleration over the last ~0.1 s (a real impact, not a
      -- single noisy physics step); reported while above 3 g, the game side decides
      if clock >= crashQuietUntil then
        if not vLag then vLag = { vx, vy, vz } end
        local k = math.min(1, dt / 0.1)
        vLag[1] = vLag[1] + (vx - vLag[1]) * k
        vLag[2] = vLag[2] + (vy - vLag[2]) * k
        vLag[3] = vLag[3] + (vz - vLag[3]) * k
        local cx, cy, cz = (vx - vLag[1]) / 0.1, (vy - vLag[2]) / 0.1, (vz - vLag[3]) / 0.1
        -- knock detection (AI / traffic reactions): a short, sharp sideways / front-back jolt.
        -- Fast acceleration (~0.04 s) minus its own slower average (~0.15 s): cornering,
        -- braking and steering change too slowly to show up, a car tapping ours does.
        if not vK then vK = { vx, vy }; kMed = { 0, 0 } end
        local kf = math.min(1, dt / 0.04)
        vK[1] = vK[1] + (vx - vK[1]) * kf
        vK[2] = vK[2] + (vy - vK[2]) * kf
        local fx, fy = (vx - vK[1]) / 0.04, (vy - vK[2]) / 0.04
        local km = math.min(1, dt / 0.15)
        kMed[1] = kMed[1] + (fx - kMed[1]) * km
        kMed[2] = kMed[2] + (fy - kMed[2]) * km
        local kx, ky = fx - kMed[1], fy - kMed[2]
        if kx * kx + ky * ky > 3 * 3 then if not knockPk or kx * kx + ky * ky > knockPk[1] * knockPk[1] + knockPk[2] * knockPk[2] then knockPk = { kx, ky } end end
        local big = cx * cx + cy * cy > (1.5 * 9.81) ^ 2 or cx * cx + cy * cy + cz * cz > (3 * 9.81) ^ 2
        if (big or knockPk) and clock - lastCrashSent > 0.05 then
          lastCrashSent = clock
          local px, py = 0, 0
          if knockPk then px, py = knockPk[1], knockPk[2]; knockPk = nil end
          obj:queueGameEngineLua(fmt("if driverArms and driverArms.onCrash then driverArms.onCrash(%d,%.2f,%.2f,%.2f,%.2f,%.2f) end", objectId, cx, cy, cz, px, py))
        end
      else
        vLag, vK, knockPk = nil, nil, nil
      end
      if live >= 2 and accS and (not lastAcc or math.abs(accS[1] - lastAcc[1]) + math.abs(accS[2] - lastAcc[2]) + math.abs(accS[3] - lastAcc[3]) > (live >= 3 and 0.05 or 0.3)) then
        lastAcc = { accS[1], accS[2], accS[3] }
        obj:queueGameEngineLua(fmt("if driverArms and driverArms.onAccel then driverArms.onAccel(%d,%.3f,%.3f,%.3f) end", objectId, accS[1], accS[2], accS[3]))
      end
    end
  end
  -- heartbeat: tell the game side what we currently have, so it can resend anything we missed
  -- (e.g. commands sent while this car was still spawning)
  stateTimer = stateTimer - dt
  if stateTimer <= 0 then
    stateTimer = 1
    local physMs = M._physCost and M._physCost() or 0            -- (ms of physics-step work in the last second)
    obj:queueGameEngineLua(fmt("if driverArms and driverArms.onSenderState then driverArms.onSenderState(%d,%d,%s,%s,%q,%d,%d,%.4f,%.3f) end",
      objectId, #propIds, tostring(propsVisible), tostring(headVisible), gearboxType, nHooks, live, costN > 0 and costT * 1000 / costN or 0, physMs))
    costT, costN = 0, 0
  end
  -- the driver pieces shown / hidden: only when that changes (and once a second, and for a few
  -- frames after a reset - props.lua puts every prop back to shown then). A hidden piece is also
  -- 'disabled': props.lua then skips it altogether, instead of updating it every frame for nothing
  -- (141 pieces in every car, most of them with no driver showing)
  visTimer = visTimer - dt
  if visTimer <= 0 then visTimer = 1; visDirty = math.max(visDirty, 1) end
  if visDirty > 0 then
    visDirty = visDirty - 1
    applyVis()
  end
  for i = 1, #unmanaged do
    local pid = unmanaged[i]
    obj:propUpdate(pid, 0, 0, 0, 0, 0, 0, propsVisible and (not headSet[pid] or headVisible), 0, 0)
  end
  if #retired > 0 then
    for i = 1, #retired do
      local row = rowsByPid and rowsByPid[retired[i]]
      if row then row.hidden = true; row.disabled = true end
      obj:propUpdate(retired[i], 0, 0, 0, 0, 0, 0, false, 0, 0)
    end
    retired = {}
  end
end

local followAgeStepF
-- THE HANDBRAKE LEVER AS SHOWN (the game side's driver: 08_frame): held where it was till his hand is on it, then
-- moved with his hand - not jumped up before he gets there. Only the lever's own props see it (the props'
-- update run with the parking brake's value swapped for this one, then put back): the brakes, the light,
-- everything else, as the game has it. Not sent for a while (another driver, the mod off): let go
local HV = { v = nil, at = -9, funcs = { 'parkingbrake', 'parkingbrake_input', 'handbrake' } }
-- ANIMATED CONTROLS AS SHOWN (the same way, for any control whose mesh moves - a range lever, a switch...): the game
-- side tells which of this car's electrics values move one (propWatch). When one changes, its mesh is held where it
-- was and the game side told (onPropState); when his hand's on it, it's let go (propGo) and moved to where the game
-- has it at its own pace, his hand riding it. Not let go within HV.ph.wait: moved anyway. Pose mode shows it at an end
-- (propPose)
HV.ph = { watch = {}, st = {}, any = false, wait = 1.5, eps = 0.02 }
HV.ph.step = function(dt)
  local ev = electrics and electrics.values
  HV.ph.any = false
  if not ev then return end
  -- (the game side told how it's going: 'start' (held - from, to), 'move' (shown now, each frame), 'done' (where it is))
  local function tell(name, phase, a, b)
    obj:queueGameEngineLua(fmt("if driverArms and driverArms.onPropState then driverArms.onPropState(%d,%q,%q,%.3f,%.3f) end", objectId, name, phase, a, b))
  end
  for name in pairs(HV.ph.watch) do
    local real = tonumber(ev[name])
    if real then
      local s = HV.ph.st[name]
      if not s then s = { settled = real }; HV.ph.st[name] = s end
      if s.pose ~= nil then
        s.shown = s.pose
      elseif not s.mode then
        if math.abs(real - s.settled) > HV.ph.eps then
          s.mode, s.shown, s.t = 'hold', s.settled, 0
          tell(name, 'start', s.settled, real)
        else s.settled, s.shown = real, nil end
      end
      if s.mode then
        s.t = s.t + dt
        if s.mode == 'hold' and s.t > HV.ph.wait then s.mode, s.rate = 'follow', 6 end
        if s.mode == 'follow' then
          local step = (s.rate or 4) * dt
          local d = real - s.shown
          s.shown = s.shown + math.max(-step, math.min(step, d))
          -- (over only once it's where the game has it and that's stopped moving - switched back and forth, it goes on
          -- to wherever it ends up, the hand still on it)
          local still = s.prevReal ~= nil and math.abs(real - s.prevReal) < 1e-4
          if math.abs(real - s.shown) < 0.003 and still then
            s.mode, s.shown, s.settled = nil, nil, real
            tell(name, 'done', real, real)
          else
            tell(name, 'move', s.shown, real)
          end
        end
      end
      s.prevReal = real
      if s.shown ~= nil then HV.ph.any = true end
    end
  end
end
M.propWatch = function(csv)
  local w = {}
  for n in tostring(csv or ''):gmatch('[^,]+') do w[n] = true end
  for n in pairs(HV.ph.st) do if not w[n] then HV.ph.st[n] = nil end end
  HV.ph.watch = w
end
M.propGo = function(name, rate)
  local s = HV.ph.st[name]
  if s and s.mode == 'hold' then s.mode, s.rate = 'follow', tonumber(rate) or 4 end
end
M.propPose = function(name, v)
  local s = HV.ph.st[name]
  if not s then return end
  s.pose = tonumber(v)
  if s.pose == nil then s.shown = nil; s.mode = nil end
end
HV.wrap = function(...)
  local ev = electrics and electrics.values
  if not ((HV.v or HV.ph.any) and ev and HV.orig) then if HV.orig then return HV.orig(...) end return end
  local keep = {}
  if HV.v then for i, f in ipairs(HV.funcs) do keep[i] = ev[f]; if ev[f] ~= nil then ev[f] = HV.v end end end
  local keepP = {}
  if HV.ph.any then for name, s in pairs(HV.ph.st) do if s.shown ~= nil then keepP[name] = ev[name]; ev[name] = s.shown end end end
  local ok, err = pcall(HV.orig, ...)
  if HV.v then for i, f in ipairs(HV.funcs) do ev[f] = keep[i] end end
  for name, v in pairs(keepP) do ev[name] = v end
  if not ok then M._log('E', 'driverArmsSender', 'props update: ' .. tostring(err)) end
end
HV.unwrap = function()
  local P = rawget(_G, 'props')
  if P and P.updateGFX == HV.wrap and HV.orig then P.updateGFX = HV.orig end
  HV.orig = nil
end
HV.step = function()
  if clock - (HV.toldAt or -9) > 2 then
    HV.toldAt = clock
    obj:queueGameEngineLua(fmt("if driverArms and driverArms.onHbVisOk then driverArms.onHbVisOk(%d) end", objectId))
  end
  if HV.v and clock - HV.at > 0.5 then HV.v = nil end
  local P = rawget(_G, 'props')
  if not (P and type(P.updateGFX) == 'function') then return end
  if HV.v or HV.ph.any then
    -- (props.lua's reset puts its own update back: wrapped again)
    if P.updateGFX ~= HV.wrap then
      HV.orig = P.updateGFX; P.updateGFX = HV.wrap
      if not HV.logged and HV.v then HV.logged = true; M._log('I', 'driverArmsSender', 'Handbrake lever: shown held for the hand') end
    end
  elseif HV.orig then HV.unwrap() end
end
M.setHbVis = function(v)
  v = tonumber(v)
  HV.v = v and math.max(0, math.min(1, v)) or nil
  HV.at = clock
end

local function updateGFX(dt)
  local t0 = os.clock()
  pcall(HV.ph.step, dt)
  pcall(HV.step)
  if followAgeStepF then pcall(followAgeStepF, dt) end
  updateGFXInner(dt)
  if M.carDoorReport then pcall(M.carDoorReport) end
  costT, costN = costT + (os.clock() - t0), costN + 1
end

local function findRows()
  local rows = {}
  local props = v and v.data and v.data.props
  if props then
    for _, row in pairs(props) do
      if type(row) == 'table' and row.pid then rows[row.pid] = row end
    end
  end
  return rows
end

-- every driver piece in this car (props named da_...) that the game side doesn't drive
local function findIdleRows()
  idleRows = {}
  local props = v and v.data and v.data.props
  if not props then return end
  local used = {}
  for _, pid in ipairs(propIds) do used[pid] = true end
  for _, row in pairs(props) do
    if type(row) == 'table' and row.pid and type(row.mesh) == 'string' and row.mesh:sub(1, 3) == 'da_' and not used[row.pid] then
      idleRows[#idleRows + 1] = row
    end
  end
end

local function setProps(list, hiddenList, headList)
  local keep = {}
  for _, pid in ipairs(list or {}) do keep[pid] = true end
  for _, pid in ipairs(propIds) do
    if not keep[pid] then table.insert(retired, pid) end
  end
  propIds = list or {}
  local rows = findRows()
  managed = {}
  for _, pid in ipairs(propIds) do
    if rows[pid] then managed[pid] = rows[pid]; rows[pid].hidden = true end
  end
  headSet = {}
  for _, pid in ipairs(headList or {}) do headSet[pid] = true end
  alwaysHidden = {}
  for _, pid in ipairs(hiddenList or {}) do alwaysHidden[pid] = rows[pid] or true end
  unmanaged = {}
  for _, pid in ipairs(propIds) do if not managed[pid] then unmanaged[#unmanaged + 1] = pid end end
  rowsByPid = rows
  findIdleRows()
  visDirty = 3
end

local function setPropsVisible(v)
  propsVisible = v and true or false
  visDirty = math.max(visDirty, 2)
end

local function setHeadVisible(v)
  headVisible = v and true or false
  visDirty = math.max(visDirty, 2)
end

local function onReset()
  HV.v = nil                                                         -- (the lever as the game has it again)
  drive.glassHits, drive.dent = nil, nil                             -- (a reset: the glass whole again)
  skid.low = nil                                                     -- (reset: the ball's grip set again, whichever it should be)
  skid.locked = nil; skid.pvx = nil; skid.hx, skid.hy = 0, 0
  drive.lie = nil
  leverPrev = {}
  -- (the loops playing stopped first: a reset doesn't always take them with it - the wind went on for good,
  -- its stop later going to a source this had already forgotten)
  -- (and every one-shot too - the pain, the thuds: the game's reset played the ones made so far over again,
  -- every R after a ragdoll a burst of his pain and the impacts. All of them silenced, and kept silenced
  -- for a moment in case the reset plays them after this)
  local old_ = {}
  for name, id in pairs(sfxSrc) do
    if id then
      old_[#old_ + 1] = id
      pcall(obj.setVolumePitchCT, obj, id, 0, 1, 0, 0); pcall(obj.stopSFX or obj.cutSFX, obj, id)
    end
  end
  drive.sfxMute = { ids = old_, t = 0.6 }
  sfxSrc, sfxLoops, sfxNode = {}, {}, nil           -- (made afresh)
  obj:queueGameEngineLua(string.format('if driverArms and driverArms.onWalkerReset then driverArms.onWalkerReset(%d) end', objectId))
  lastSent, lastHB = nil, nil
  accPrevV, accS, lastAcc = nil, nil, nil
  vLag, vK, knockPk, crashQuietUntil = nil, nil, nil, clock + 0.5            -- a reset is not a crash
  stateTimer = 0
  quietUntil = clock + 1.5
  visDirty = 5                          -- (props.lua's reset shows every prop again: hide ours again)
  -- (a reset rebuilds the walker's beams as shipped: its suspension learnt and firmed up again)
  if firm.on then firm.on = false; setFirm(true) end
end

-- the electrics values the game's lever animations write (their default names, and any a car's own
-- controller sets up - its jbeam data's electricsName...): found once per load
local LEVER_DEFAULT = { 'hPatternAxisX', 'hPatternAxisY', 'sequentialLeverY', 'dualAxisX', 'dualAxisY' }
local LEVER_MOVE_V = 0.05                     -- (gate units a second: faster than this is moving)
local LEVER_SETTLE = 0.08                     -- still this long: settled
local function leverFind()
  leverNames = {}
  local seen = {}
  local function add(n) if type(n) == 'string' and n ~= '' and not seen[n] then seen[n] = true; leverNames[#leverNames + 1] = n end end
  for _, n in ipairs(LEVER_DEFAULT) do add(n) end
  local d = v and v.data
  if type(d) == 'table' then
    for _, t in pairs(d) do
      if type(t) == 'table' then
        add(rawget(t, 'electricsNameXAxis')); add(rawget(t, 'electricsNameYAxis'))
        local pn = rawget(t, 'electricsNamePosition'); if pn ~= 'gearModeIndex' then add(pn) end
      end
    end
  end
  leverPrev = {}
end
leverWatch = function(dt)
  if not leverNames then leverFind() end
  if dt <= 1e-5 then return end
  local ev = electrics.values
  local vmax = 0
  for i = 1, #leverNames do
    local n = leverNames[i]
    local x = tonumber(ev[n])
    if x then
      local p = leverPrev[n]
      if p then local sp = math.abs(x - p) / dt; if sp > vmax then vmax = sp end end
      leverPrev[n] = x
    end
  end
  local mv
  if vmax > LEVER_MOVE_V then mv, leverStillT = true, 0
  else leverStillT = leverStillT + dt; mv = leverMoving and leverStillT < LEVER_SETTLE end
  if mv ~= leverMoving then
    leverMoving = mv
    obj:queueGameEngineLua(string.format("if driverArms and driverArms.onLever then driverArms.onLever(%d,%s) end", objectId, tostring(mv)))
  end
end

local function onExtensionLoaded()
  pcall(hookCrouch)
  findIdleRows()
  visDirty = 5
  lastSent, lastGear, lastPedals, lastSelector, lastHB = nil, nil, nil, nil, nil
  stateTimer = 0                        -- report straight away
  findGearbox()
  leverNames, leverMoving = nil, false
end

-- A lane change for the angry-driver AI that may cross onto the other side of the road (to
-- overtake). The AI's own laneChange keeps a car inside the lanes going ITS way when its route
-- was planned with lane keeping on, so it never got across the centre line. This opens the
-- whole road width on the route he already has first (the route lives inside ai.lua; it's
-- reached through the laneChange function's upvalues).
local function aiRoute()
  if not (ai and ai.laneChange and debug and debug.getupvalue) then return nil end
  for i = 1, 100 do
    local n, v = debug.getupvalue(ai.laneChange, i)
    if not n then break end
    if n == 'currentRoute' then return v end
  end
end
rawset(_G, 'daLaneChange', function(dist, disp)
  if not (ai and ai.laneChange) then return end
  pcall(function()
    local r = aiRoute()
    local plan = r and r.plan
    if plan and plan.planCount then
      for i = 2, plan.planCount do
        local nd = plan[i]
        if nd then nd.rangeLeft, nd.rangeRight = 0, 1 end
      end
    end
  end)
  ai.laneChange(nil, dist, disp)
end)

-- how much to report (see 'live' above); going up: send everything again straight away
local function setLive(n)
  n = tonumber(n) or 3
  if n > live then lastSent, lastPedals, lastHB, lastAcc = nil, nil, nil, nil end
  live = n
end

M.updateGFX = updateGFX
M.setLive = setLive
M.onReset = onReset
M.onExtensionLoaded = onExtensionLoaded
M.setProps = setProps
M.setPropsVisible = setPropsVisible
M.setHeadVisible = setHeadVisible
M.setBoundHooks = setBoundHooks
M.setJumpMode = function(on) setJumpMode(on) end
M.doJump = function(k) doJump(k) end
M.cancelJump = function() cancelJump() end
M.setWalkDamp = function(k) setWalkDamp(k) end
M.setDrive = function(on, set) setDrive(on, set) end
M.setSkid = function(on) setSkid(on) end
M.setSprint = function(held) setSprint(held) end
-- standing on a vehicle / prop (the game side sees it; the ball's touch isn't reported there): driven as on the ground
M.setSupport = function(on) drive.support = on == true end
M.toggleWalk = function() toggleWalk() end
M.setSlide = function(on, slope, hold) setSlide(on, slope, hold) end
-- hanging (the game side asks): the walker held still between frames - its speed taken away every
-- physics step, so it can't sag on its spring and spring back between the frames that place it
local holdOn = false
local holdTarget = nil                   -- (held at: the ref node eased to it - the game side's hang)
local HOLD_K, HOLD_VMAX = 10.0, 2.0            -- (how quickly: 1/s; at most m/s)
local FOLLOW_K, FOLLOW_VMAX = 8.0, 6.0         -- (following him as a ragdoll: his speed, plus this to close the gap)
local followOn, followTarget, followAge, followVel = false, nil, 0, nil
-- (led under the ragdoll: its body column - not the ball, that's on the ground - touching something)
drive.FOL_STUCK_V = 2.0                      -- (m/s) the walker this far off the speed it's led at ...
drive.FOL_STUCK_T = 0.08                     -- (s) ... this long: not keeping up - blocked
drive.FOL_BLOCKED_AMAX = 40.0                -- (m/s2) blocked: pushed no harder than this
function drive.folHitCheck()
  if not (followOn and not holdOn) then drive.folHit = false; return end
  if drive.colIds == nil then
    drive.colIds = {}
    for _, n in pairs(v.data.nodes or {}) do
      local nm = tostring(n.name or '')
      if nm:match('^b%d+$') or nm:match('^bc%d+$') then drive.colIds[#drive.colIds + 1] = n.cid end
    end
  end
  local hit = false
  for i = 1, #drive.colIds do
    local okC, c = pcall(obj.isNodeColliding, obj, drive.colIds[i])
    if okC and c then hit = true; break end
  end
  if hit and not drive.folHit and log then pcall(log, 'I', 'driverArms', 'walker led under the ragdoll: blocked - pushed gently') end
  drive.folHit = hit
end
local pendingKick = nil
local followPred = nil
local followVelOnly = false
-- (the game side moving the walker itself - held, or led under the ragdoll / a climb: our drive isn't driving
-- then, and the game's controller mustn't be asked to keep its speed up - driveGfx)
drive.ext = function() return holdOn or followOn end
local followPredStep                     -- (below)
local HOLD_GRAVITY_BACK = true
local HOLD_YAW_LOCK = true            -- (hanging: the controller's turn toward the camera kept off)
local setYawLock                         -- (below)
-- the driver's door, worked for the game side's getting in / out (19_car): the coupler controller
-- nearest a world point (its latch), opened (unlatched) and swung open to an angle and held there
-- (a pull on its latch node about where the hinge is), then swung shut and latched again
local door = nil
local function doorFind(P)
  local vp = obj:getPosition()
  local best, bd, bn, bc
  for _, c in ipairs(controller.getControllersByType('advancedCouplerControl') or {}) do
    local d = v.data[c.name]
    local rows = d and d.couplerNodes and tableFromHeaderTable(d.couplerNodes) or {}
    for _, cn in ipairs(rows) do
      local c1 = cn.cid1 and beamstate.nodeNameMap[cn.cid1]
      local c2n = type(cn.cid2) == 'table' and cn.cid2[1] or cn.cid2
      local c2 = c2n and beamstate.nodeNameMap[c2n]
      for _, cid in ipairs({ c1, c2 }) do
        if cid then
          local dd = (vp + obj:getNodePosition(cid) - P):length()
          if not bd or dd < bd then best, bd, bn, bc = c, dd, c.name, { c1, c2 } end
        end
      end
    end
  end
  return best, bd, bn, bc
end
-- begin: P the latch's rough place, F the car's forward, S out from the door (world), R the door's
-- length (latch to hinge), ang how far open (deg)
M.carDoorBegin = function(px, py, pz, fx, fy, sx, sy, R, ang)
  local ok, err = pcall(function()
    local c, bd, bn, cids = doorFind(vec3(px, py, pz))
    if not c or bd > 1.6 or not (cids[1] and cids[2]) then
      door = nil
      M._log('I', 'driverArms', 'Car door: no door latch near the driver (' .. (bd and string.format('nearest %.2f m', bd) or 'none') .. ')')
      obj:queueGameEngineLua(string.format('if driverArms and driverArms.onCarDoor then driverArms.onCarDoor(%d, false) end', objectId))
      return
    end
    -- (the car's own physics-step hook on - only the walker had it: the door's pull runs there)
    if type(enablePhysicsStepHook) == 'function' then pcall(enablePhysicsStepHook) end
    local vp = obj:getPosition()
    door = { c = c, name = bn, cids = cids, p0 = { obj:getNodePosition(cids[1]), obj:getNodePosition(cids[2]) },
             F = vec3(fx, fy, 0):normalized(), S = vec3(sx, sy, 0):normalized(), R = R or 1.0, ang = math.rad(ang or 65),
             mode = 'shut', t = 0, cid = nil }
    M._log('I', 'driverArms', string.format('Car door: the driver\'s door is %s (%.2f m from where it was looked for)', tostring(bn), bd))
  end)
  if not ok then M._log('W', 'driverArms', 'Car door: ' .. tostring(err)) end
end
-- opened / shut the way its own cabin trigger does it (code: the car's door action - what clicking
-- the handle runs; else the latch's own toggle), only if it isn't that way already; shutting
-- tried once more if it hasn't latched a moment later
local function doorRun(code)
  if type(code) == 'string' and code ~= '' then
    local fn = (loadstring or load)(code)
    if fn then local ok = pcall(fn); if ok then return true end end
  end
  return false
end
-- modes: 'open' - unlatched as its handle does it (its action, its own little push), then held at
-- least DOOR_MIN_ANG open while he passes; 'closing' - no hold, latched again (its action) once his
-- hand has pushed / pulled it within DOOR_LATCH_D of shut; 'close' - shut by its action now (the
-- end of it, if the hand didn't get it there); 'stop' - left alone
M.carDoorSet = function(mode, code)
  if not door then return end
  local ok, err = pcall(function()
    local st = door.c.getGroupState and door.c.getGroupState()
    local latched = st == 'attached'
    door.code = code or door.code
    if (mode == 'open' and latched) or (mode == 'close' and not latched) then
      if not doorRun(door.code) then door.c.toggleGroup() end
      M._log('I', 'driverArms', string.format('Car door: %s %s (%s)', mode == 'open' and 'unlatched' or 'shut', tostring(door.name), door.code and 'its door action' or 'its latch'))
    end
    door.t, door.retried = 0, nil
    door.hold = mode == 'open'
    door.closing = mode == 'closing'
    door.mode = (mode == 'open' or mode == 'closing' or mode == 'close') and mode or 'off'
  end)
  if not ok then M._log('W', 'driverArms', 'Car door: ' .. tostring(err)) end
end
-- his hand on it (each frame while it's in contact): where the hand would put the handle / door
-- face (hx..) against where it is (sx..), world - the door pulled / pushed after it
-- the door swung to this angle (deg, 0 shut) - the game side times it to his hand (each frame
-- while it moves; nil: left alone / held)
M.carDoorAngle = function(deg)
  if not door then return end
  door.angT = deg and math.rad(deg) or nil
  door.angAt = os.clock()
end
M.carDoorHand = function(hx, hy, hz, sx, sy, sz)
  if not door then return end
  door.hand = { d = vec3(hx - sx, hy - sy, hz - sz), t = os.clock(), fresh = true }
end
local DOOR_PD = true
local DOOR_K, DOOR_C, DOOR_MAX = 1600, 80, 600     -- the hand's pull / push on the door (N/m, N s/m, N)
local DOOR_MIN_ANG = 50                            -- held at least this far open while he passes (deg)
local DOOR_LATCH_D = 0.09                          -- pushed this close to shut: latched (m)
local function doorStep(dt)
  local d = door
  if not d or d.mode == 'off' then return end
  d.t = d.t + dt
  local latched = d.c.getGroupState and d.c.getGroupState() == 'attached'
  if latched then
    if d.mode == 'closing' or d.mode == 'close' then d.mode = 'off' end
    return
  end
  -- (which latch node is the door's: the one that's moved away once it's let go)
  if not d.cid then
    local m1 = (obj:getNodePosition(d.cids[1]) - d.p0[1]):length()
    local m2 = (obj:getNodePosition(d.cids[2]) - d.p0[2]):length()
    if math.max(m1, m2) < 0.01 then return end
    d.ci = m1 >= m2 and 1 or 2
    d.cid = d.cids[d.ci]
  end
  local p0 = d.p0[d.ci]
  local p = obj:getNodePosition(d.cid)
  local okV, vel = pcall(obj.getNodeVelocityVector, obj, d.cid)
  local vrel = (okV and vel) and (vel - (obj:getVelocity() or vec3(0, 0, 0))) or nil
  local tgt
  local h = d.hand
  if d.angT and os.clock() - (d.angAt or 0) < 0.3 then
    -- (swung to the angle his hand has it at - its latch on the arc round the hinge)
    local H = p0 + d.F * d.R
    tgt = H + (d.F * -math.cos(d.angT) + d.S * math.sin(d.angT)) * d.R
  elseif h and os.clock() - h.t < 0.15 then
    -- (the hand has it: the latch pulled / pushed along with the hand's move)
    if h.fresh then h.fresh = false; h.tgt = p + h.d end
    tgt = h.tgt
  elseif d.hold then
    -- (nobody holding it: kept at least DOOR_MIN_ANG open - swung no further if it's already wider)
    local H = p0 + d.F * d.R
    local th = math.rad(DOOR_MIN_ANG)
    local chord = 2 * d.R * math.sin(th * 0.5)
    if (p - p0):length() < chord then tgt = H + (d.F * -math.cos(th) + d.S * math.sin(th)) * d.R end
  end
  if d.closing and (p - p0):length() < DOOR_LATCH_D then
    d.closing = false
    d.c.tryAttachGroupImpulse()
    M._log('I', 'driverArms', 'Car door: pushed shut - latched ' .. tostring(d.name))
  end
  if not (DOOR_PD and tgt) then return end
  local f = (tgt - p) * DOOR_K
  if vrel then f = f - vrel * DOOR_C end
  f.z = f.z * 0.3
  local fl = f:length()
  if fl > DOOR_MAX then f = f * (DOOR_MAX / fl) end
  obj:applyForceVector(d.cid, f)
end
-- (each frame while it's being worked: where its latch is, for the hands)
local function doorReport()
  local d = door
  if not d then return end
  if d.mode == 'off' and (d.offT or 0) > 1 then return end
  d.offT = d.mode == 'off' and (d.offT or 0) + 0.016 or 0
  local vp = obj:getPosition()
  local p = vp + obj:getNodePosition(d.cid or d.cids[1])
  local p0 = vp + (d.p0[d.ci or 1])
  obj:queueGameEngineLua(string.format('if driverArms and driverArms.onCarDoor then driverArms.onCarDoor(%d, true, %.3f, %.3f, %.3f, %.3f, %.3f, %.3f) end',
    objectId, p.x, p.y, p.z, p0.x, p0.y, p0.z))
end
M.carDoorReport = doorReport

-- the walker moved as one piece by FORCES on every node (each its mass times the same acceleration): the
-- game's "add speed" call from here only nudges it (a couple of physics steps' worth), and from the game
-- side it jolts it a couple of cm in one step - the jitter. Speed matched every physics step: smooth.
local massList, massTmp = nil, nil
local function buildMass()
  massList = {}
  for _, n in pairs(v.data.nodes or {}) do
    if type(n) == 'table' and n.cid then
      local okM, m = pcall(obj.getNodeMass, obj, n.cid)
      if not (okM and type(m) == 'number' and m > 0) then m = tonumber(n.nodeWeight) or 1 end
      massList[#massList + 1] = { n.cid, m }
    end
  end
  massTmp = vec3(0, 0, 0)
end
local function pushAll(ax, ay, az)
  if not massList then buildMass() end
  local t = massTmp
  for i = 1, #massList do
    local e = massList[i]
    local m = e[2]
    t.x, t.y, t.z = ax * m, ay * m, az * m
    obj:applyForceVector(e[1], t)
  end
end
-- lying after the camera dive (cfg.diveLiePhys): the dive's slide carried out here, every physics step -
-- the game side only says how fast he should slide along the ground (each frame, setLieV). Before, it set
-- his speed itself once a frame against the ball's full grip, from a speed read a frame late - the two
-- fighting threw him back and forth. Here: the ball's grip low and its spin held (no grip / spin to
-- fight), his whole body eased to the slide's speed along the ground, up / down left to the physics -
-- only a bounce back up off the ground damped while he's just down. No word for a quarter second: off
drive.LIE_TAU = 0.05                     -- (s) brought to the slide's speed this quickly ...
drive.LIE_AMAX = 25.0                    -- (m/s2) ... at most this hard
drive.LIE_BOUNCE_TAU = 0.04              -- (s) just down: going back up taken away this quickly
M.setLieV = function(vx, vy, nb)
  local l = drive.lie or { }
  l.vx, l.vy, l.nb, l.age = tonumber(vx) or 0, tonumber(vy) or 0, nb == true, 0
  if not drive.lie and log then pcall(log, 'I', 'driverArms', 'dive slide: carried out by the walker (physics step)') end
  drive.lie = l
end
function drive.lieEnd()
  if not drive.lie then return end
  drive.lie = nil
  skidGrip(false); skid.lockBeams(skid.on)          -- (the walking drive sets its own again next step)
end
M.lieOff = function() drive.lieEnd() end
function drive.lieStep(dt)
  local l = drive.lie
  if not l then return end
  l.age = l.age + dt
  if l.age > 0.25 then drive.lieEnd(); return end
  skidGrip(true); skid.lockBeams(true)
  local okV, vel = pcall(obj.getVelocity, obj)
  if not okV or not vel then return end
  local ex, ey = l.vx - vel.x, l.vy - vel.y
  local el = math.sqrt(ex * ex + ey * ey)
  local ax, ay, az = 0, 0, 0
  if el > 0.005 then
    local a = math.min(drive.LIE_AMAX, el / drive.LIE_TAU)
    ax, ay = ex / el * a, ey / el * a
  end
  if l.nb and vel.z > 0.2 then az = -math.min(drive.LIE_AMAX, vel.z / drive.LIE_BOUNCE_TAU) end
  if ax ~= 0 or ay ~= 0 or az ~= 0 then pcall(pushAll, ax, ay, az) end
end
local HOLD_TAU = 0.01                    -- (how quickly its speed is brought to what it should be: s)
local HOLD_AMAX = 2000                   -- (at most this hard: m/s2 - a car hit throws him at 20+ m/s in a blink)
local function kickStep(dt)
  local k = pendingKick
  if not k then return end
  pendingKick = nil
  local rn = v and v.data and v.data.refNodes and v.data.refNodes[0]
  local rid = rn and rn.ref
  if not rid then return end
  local okV, cv = pcall(obj.getNodeVelocityVector, obj, rid)
  if not (okV and cv) then return end
  local ddt = math.max(dt or 0.0005, 1e-4)
  local tx, ty, tz = cv.x * k[1] + k[2], cv.y * k[1] + k[3], cv.z * k[1] + k[4]
  pcall(pushAll, (tx - cv.x) / ddt, (ty - cv.y) / ddt, (tz - cv.z) / ddt)
end
local function holdStep(dt)
  kickStep(dt)
  local fol = followOn and (followTarget or followVelOnly)
  if not (holdOn or fol) then return end
  local rn = v and v.data and v.data.refNodes and v.data.refNodes[0]
  local rid = rn and rn.ref
  if not rid then return end
  local tg, tv
  if holdOn then tg = holdTarget
  elseif followVelOnly then
    followAge = followAge + (dt or 0)
    if followAge > 0.25 then followOn, followVel, followVelOnly = false, nil, false; return end
    tv = followVel
  else tg = followPredStep(dt); tv = followVel end
  if not (holdOn or tg or tv) then return end
  local K, VMAX = HOLD_K, HOLD_VMAX
  if not holdOn then K, VMAX = FOLLOW_K, FOLLOW_VMAX end
  -- (the speed it should have: his own (following him), plus toward its place, eased)
  local wx, wy, wz = 0, 0, 0
  if tg then
    local okP, cur = pcall(function() return obj:getPosition() + obj:getNodePosition(rid) end)
    if okP and cur then
      local d = tg - cur
      wx, wy, wz = d.x * K, d.y * K, d.z * K
      local l = math.sqrt(wx * wx + wy * wy + wz * wz)
      if l > VMAX then local k = VMAX / l; wx, wy, wz = wx * k, wy * k, wz * k end
    end
  end
  if tv then wx, wy, wz = wx + tv.x, wy + tv.y, wz + tv.z end
  local okV, cv = pcall(obj.getNodeVelocityVector, obj, rid)
  if not (okV and cv) then return end
  local tau = math.max(HOLD_TAU, (dt or 0.0005) * 4)
  local ax, ay, az = (wx - cv.x) / tau, (wy - cv.y) / tau, (wz - cv.z) / tau
  local l = math.sqrt(ax * ax + ay * ay + az * az)
  -- (led under the ragdoll and blocked - its body against a post, a wall, the thing he's fallen on - or not
  -- keeping up for a moment: pushed only gently. Shoved on at full strength it was crushed into it - its ball
  -- lock beams snapped and the physics blew up. The game side puts it where he is if it falls too far behind)
  local amax = HOLD_AMAX
  if not holdOn then
    local ev = math.sqrt((wx - cv.x) ^ 2 + (wy - cv.y) ^ 2 + (wz - cv.z) ^ 2)
    drive.folStuckT = ev > drive.FOL_STUCK_V and (drive.folStuckT or 0) + (dt or 0) or 0
    if drive.folHit or drive.folStuckT > drive.FOL_STUCK_T then amax = drive.FOL_BLOCKED_AMAX end
  end
  if l > amax then local k = amax / l; ax, ay, az = ax * k, ay * k, az * k end
  -- (and its weight carried: gravity cancelled)
  if HOLD_GRAVITY_BACK then az = az + 9.81 end
  pcall(pushAll, ax, ay, az)
end
-- a speed given (the game side, out of a climb / vault / the water): the hold off first, then the speed
M.kick = function(scale, vx, vy, vz)
  followOn, followTarget, followVel, followPred, followVelOnly = false, nil, nil, nil, false
  if holdOn and yawLock and setYawLock then setYawLock(false) end
  holdOn = false
  -- (given on the next physics step, by forces - all of it at once: the game's own call only nudges it from here)
  pendingKick = { tonumber(scale) or 0, tonumber(vx) or 0, tonumber(vy) or 0, tonumber(vz) or 0 }
end

-- the way the walker faces, as the game's controller measures it (its top centre to its front node), flat
local function walkerFacing()
  local rn = v and v.data and v.data.refNodes and v.data.refNodes[0]
  if not rn then return nil end
  local top, front = rn.up, nil
  for _, b in pairs(v.data.beams or {}) do
    if b.tag == 'stabilizationFront' then front = (b.id1 == top) and b.id2 or b.id1; break end
  end
  local d
  if top and front then d = obj:getNodePosition(front) - obj:getNodePosition(top)
  else d = obj:getNodePosition(rn.ref) - obj:getNodePosition(rn.back) end
  d = vec3(d.x, d.y, 0)
  if d:length() < 1e-4 then return nil end
  return d:normalized()
end
-- a turn about the vertical that points the controller's camera forward (0,1,0) along d
local function yawQuat(d)
  local a = math.atan2(-d.x, d.y)
  local best, bd
  for _, sg in ipairs({ 1, -1 }) do
    local q = quat(0, 0, math.sin(sg * a * 0.5), math.cos(sg * a * 0.5))
    local f = q * vec3(0, 1, 0)
    local dd = f:dot(d)
    if not bd or dd > bd then best, bd = q, dd end
  end
  return best
end
setYawLock = function(on)
  local h = crouchHook
  if on then
    local okF, d = pcall(walkerFacing)
    local okQ, q = false, nil
    if okF and d then okQ, q = pcall(yawQuat, d) end
    yawLock = (okQ and q) or nil
    if yawLock and h and h.setCam then pcall(h.setCam, { cameraRotation = yawLock }) end
    if log then pcall(log, 'I', 'driverArms', yawLock and string.format('hanging: walker turn locked facing %.2f, %.2f', d.x, d.y) or 'hanging: walker turn lock failed') end
  else
    yawLock = nil
    if h and h.setCam and drive.cam then pcall(h.setCam, { cameraRotation = drive.cam }) end
  end
end
-- the ragdoll's walker led along under him (the game side sends where, every frame it moves); no word
-- for a quarter second: let go
-- only how fast it should go (the game side works it out from where it really is, every frame): no
-- place to chase here - a word late by a frame or two then costs nothing (a place late by one, at 15 m/s,
-- was 25 cm off and back - the jitter in the air)
M.setFollowV = function(vx, vy, vz)
  followOn, followTarget, followPred, followAge = true, nil, nil, 0
  followVel = vec3(tonumber(vx) or 0, tonumber(vy) or 0, tonumber(vz) or 0)
  followVelOnly = true
end
M.setFollow = function(x, y, z, vx, vy, vz)
  followVelOnly = false
  if x then
    followOn, followTarget, followAge = true, vec3(x, y, z), 0
    followVel = vx and vec3(vx, vy, vz) or nil
    if not followPred then followPred = vec3(x, y, z) end
  else followOn, followTarget, followVel, followPred = false, nil, nil, nil end
end
-- (the word comes in bunches - the walker's own frames can run slower than the game's (30 a second with
-- traffic about): where to be is carried on smoothly every physics step - his speed - and only eased
-- toward each new word, never jumped to it)
local FOLLOW_SMOOTH = 0.06
followPredStep = function(dt)
  if not (followOn and followTarget) then return nil end
  followAge = followAge + (dt or 0)
  if followAge > 0.25 then followOn, followTarget, followVel, followPred = false, nil, nil, nil; return nil end
  local tv = followVel
  local said = tv and (followTarget + tv * followAge) or followTarget
  if not followPred or (said - followPred):length() > 0.8 then followPred = said end      -- (put there by the game side: from there)
  if tv then followPred = followPred + tv * (dt or 0) end
  followPred = followPred + (said - followPred) * math.min(1, (dt or 0) / FOLLOW_SMOOTH)
  return followPred
end
local function followAgeStep(dt) end
followAgeStepF = followAgeStep
M.setHoldKeep = function(on) end                    -- (no longer used)
M.setHold = function(on, x, y, z)
  local was = holdOn
  holdOn = on and true or false
  holdTarget = (holdOn and x) and vec3(x, y, z) or nil
  if HOLD_YAW_LOCK and holdOn ~= was then setYawLock(holdOn) end
end
-- the mod's own crouch bind: let through to the walker's crouch
M.modCrouch = function(v)
  local h = crouchHook
  local pc = controller and controller.getControllerSafe and controller.getControllerSafe('playerController')
  if h then h.allow = true end
  if pc and pc.crouch then pcall(pc.crouch, v) end
  if h then h.allow = nil end
end
-- (its cost measured: it runs every physics step - 2000 a second - so the game side can show it)
local psT, psN = 0, 0
M.onPhysicsStep = function(dt) local t0 = os.clock(); local dn = drive.dent; if dn then obj:applyForceVector(dn.cid, dn.f); dn.n = dn.n - 1; if dn.n <= 0 then drive.dent = nil end end; holdStep(dt); driveStep(dt); if drive.lie then drive.lieStep(dt) end; if door then doorStep(dt) end; psT, psN = psT + (os.clock() - t0), psN + 1 end
M._physCost = function() local r = psT * 1000; psT, psN = 0, 0; return r end
M.setFirm = function(on) setFirm(on) end
M.firmHold = function() firmHold() end
M.onExtensionUnloaded = function() unwrapAll(); unhookCrouch(); HV.v = nil; HV.unwrap() end
-- walked by the game side (to a car's door): a world direction and how far the keys would be pressed
M.autoMove = function(x, y, m)
  if (m or 0) <= 0 then autoMv = nil else autoMv = { x = x, y = y, m = m, t = os.clock() } end
end


-- A BULLET (the walker's pistol - GE 34_pistol): where it struck the car (world) and the way it was going. Glass
-- near it broken (the beams of a glass break group within a hand's width of the line - the windows, the lamps);
-- a tyre near it let down (beamstate.deflateTire)
M.bulletHit = function(px, py, pz, dx, dy, dz, dent, glassN, tri)
  local BH = { R = 0.22, RT = 0.45 }
  drive.glassHits = drive.glassHits or {}
  local min = math.min
  if not (v and v.data and obj) then return end
  local okP, cp = pcall(function() return obj:getPosition() end)
  if not okP or not cp then return end
  local P = vec3(px, py, pz)
  local D = vec3(dx, dy, dz)
  local function nodeW(cid) local p = obj:getNodePosition(cid); return vec3(cp.x + p.x, cp.y + p.y, cp.z + p.z) end
  -- (how near a point is to the bullet's line, a little either side of where it struck)
  local function near(q)
    local r = q - P
    local t = r:dot(D)
    if t < -0.6 or t > 1.2 then return 99 end
    return (r - D * t):length()
  end
  local function isGlass(g)
    local gl = type(g) == 'table' and g or { g }
    for _, gn in ipairs(gl) do
      local l = type(gn) == 'string' and gn:lower() or ''
      if l:find('glass') or l:find('window') or l:find('windshield') or l:find('windscreen') or l:find('light') then return gn end
    end
  end
  -- the glass: a window's break group (it falls out) or the windscreen's deform group (it cracks - as a stone
  -- or a crash does it: beamstate's own deformed beam, the broken glass material switched in) - and its shards
  local groups, deformed, glassHit = {}, 0, false
  for _, b in pairs(v.data.beams or {}) do
    local bg = b.breakGroup and b.breakGroup ~= '' and isGlass(b.breakGroup)
    local dg = b.deformGroup and isGlass(b.deformGroup)
    if bg or dg then
      local okN, d = pcall(function()
        local a, c = nodeW(b.id1), nodeW(b.id2)
        return min(near(a), near(c), near((a + c) * 0.5))
      end)
      -- (the glass itself struck: its beam near where the bullet hit, not anywhere along its way - a hit on the
      -- door under a window had taken the hole away with it)
      -- (with the face it struck - its three nodes, GE's ray: glass only if this glass beam is one of that
      -- face's edges, or both its ends among its nodes; without it, a glass beam right at the hit)
      local onFace
      if type(tri) == 'table' then
        local inT = function(n) return n == tri[1] or n == tri[2] or n == tri[3] end
        onFace = inT(b.id1) and inT(b.id2)
      else
        local okP2, dp = pcall(function() local a, c = nodeW(b.id1), nodeW(b.id2); return ((a + c) * 0.5 - P):length() end)
        onFace = okP2 and dp < 0.15
      end
      if okN and d < BH.R and onFace then
        glassHit = true
        if bg and not groups[bg] then groups[bg] = { b.id1, b.id2 } end
        if dg and b.cid then
          deformed = deformed + 1
          drive.glassHitNow = drive.glassHitNow or {}
          drive.glassHitNow[dg] = true
          pcall(beamstate.onBeamDeformed, b.cid, 1)
          if b.deformSwitches and material and material.switchBrokenMaterial then pcall(material.switchBrokenMaterial, b) end
          if deformed <= 2 then pcall(function() obj:addParticleByNodesRelative(b.id1, b.id2, math.random(1), 68, 0.2, 10) end) end
        end
      end
    end
  end
  -- (glass with no break group - a windscreen: cracked by the first shots, out after glassN of them - its
  -- meshes switched to the game's own invisible glass material, its shards thrown)
  for dg in pairs(drive.glassHitNow or {}) do
    local n = (drive.glassHits[dg] or 0) + 1
    drive.glassHits[dg] = n
    if n == (tonumber(glassN) or 5) then
      local shards = 0
      for _, b in pairs(v.data.beams or {}) do
        local g2 = b.deformGroup and isGlass(b.deformGroup)
        if g2 == dg then
          if b.deformSwitches then for msc in pairs(b.deformSwitches) do pcall(obj.switchMaterial, obj, msc, 'glass_invisible') end end
          if shards < 6 then shards = shards + 1; pcall(function() obj:addParticleByNodesRelative(b.id1, b.id2, math.random(1), 68, 0.3, 20); obj:addParticleByNodesRelative(b.id1, b.id2, math.random(1), 69, 0.3, 20) end) end
        end
      end
    end
  end
  drive.glassHitNow = nil
  -- (small parts hanging off the body - mirrors, lamps, aerial, plates, wipers: a hit right at one breaks it off,
  -- as a knock would - its own break group)
  for _, b in pairs(v.data.beams or {}) do
    local g = b.breakGroup
    if g and g ~= '' then
      local gl = type(g) == 'table' and g or { g }
      for _, gn in ipairs(gl) do
        local l = type(gn) == 'string' and gn:lower() or ''
        if not groups[gn] and (l:find('mirror') or l:find('antenna') or l:find('license') or l:find('plate') or l:find('wiper') or l:find('lamp') or l:find('light') or l:find('signal') or l:find('emblem') or l:find('badge')) then
          local okN, d = pcall(function()
            local a, c = nodeW(b.id1), nodeW(b.id2)
            return min(near(a), near(c), near((a + c) * 0.5))
          end)
          if okN and d < 0.12 then groups[gn] = { b.id1, b.id2, part = true } end
        end
      end
    end
  end
  for gn, nn in pairs(groups) do
    pcall(function() beamstate.breakBreakGroup(gn) end)
    if nn.part then pcall(function() obj:addParticleByNodesRelative(nn[1], nn[2], math.random(1), 55 + math.random(3), 0.1, 3 + math.random(5)) end)
    else pcall(function() obj:addParticleByNodesRelative(nn[1], nn[2], math.random(1), 68, 0.2, 15); obj:addParticleByNodesRelative(nn[1], nn[2], math.random(1), 69, 0.2, 15) end) end
  end
  -- (the glass hit: the hole that was put in it goes - GE 34_pistol)
  if glassHit then obj:queueGameEngineLua(string.format('if driverArms and driverArms.pistolGlassHit then driverArms.pistolGlassHit(%d, %.4f, %.4f, %.4f) end', objectId or obj:getId(), px, py, pz)) end
  -- sparks off the body where it struck (the game's own: as metal scraping)
  if not glassHit then
    pcall(function()
      local best, bestD, second, secondD
      for _, n in pairs(v.data.nodes or {}) do
        local cid = n.cid
        if cid then
          local d = (nodeW(cid) - P):length()
          if not bestD or d < bestD then second, secondD = best, bestD; best, bestD = cid, d
          elseif not secondD or d < secondD then second, secondD = cid, d end
        end
      end
      if best and second and bestD < 0.5 then
        -- (different every hit: more or fewer sparks, sometimes a wisp of smoke, sometimes paint / plastic bits)
        obj:addParticleByNodesRelative(best, second, 0.5 + math.random() * 1.5, 1, 0, 2 + math.random(10))
        if math.random() < 0.6 then obj:addParticleByNodesRelative(best, second, 0.3 + math.random(), 22, 0.05 + math.random() * 0.15, 1 + math.random(3)) end
        if math.random() < 0.35 then obj:addParticleByNodesRelative(best, second, 1 + math.random(), 55 + math.random(3), 0.05, 1 + math.random(3)) end
        -- a dent: the nearest node pushed along the bullet's way, over a few physics steps (onPhysicsStep)
        local J = tonumber(dent) or 0
        if J > 0 then drive.dent = { cid = best, f = D:normalized() * (J / (4 * 0.0005)), n = 4 } end
      end
    end)
  end
  -- a tyre
  local okW = pcall(function()
    for wi, wd in pairs(v.data.wheels or {}) do
      local c1, c2 = wd.node1 and nodeW(wd.node1), wd.node2 and nodeW(wd.node2)
      local c = (c1 and c2) and (c1 + c2) * 0.5 or c1 or c2
      if c and near(c) < (wd.radius or BH.RT) + 0.05 and (P - c):length() < (wd.radius or BH.RT) + 0.15 then
        beamstate.deflateTire(wi)
      end
    end
  end)
  if not okW then M._log('W', 'driverArms', 'bullet: tyre check failed') end
end


return M
