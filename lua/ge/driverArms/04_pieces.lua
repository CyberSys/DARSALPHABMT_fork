-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 4: the AC mesh pieces: scene objects and vehicle props
-- Loaded by lua/ge/extensions/driverArms.lua; all parts share one environment, so a name
-- defined at the top level of one part is visible in all the others.
local abs, min, max, sin, cos, rad, sqrt, pi, floor = math.abs, math.min, math.max, math.sin, math.cos, math.rad, math.sqrt, math.pi, math.floor
local atan2 = math.atan2 or math.atan
local pairs, ipairs, type, tostring, tonumber, pcall, setmetatable, next, select = pairs, ipairs, type, tostring, tonumber, pcall, setmetatable, next, select
local math, table, string = math, table, string

-------------------------------------------------------------------------------
-- AC mesh pieces (TSStatic objects moved every frame, like BeamNG's own marker arrows)
-------------------------------------------------------------------------------
-- every mesh piece of the bake: arms (L/R), legs (L/R) and torso
function allPieces(anim)
  local out = {}
  local mesh = anim and anim.mesh
  if not mesh then return out end
  for _, grp in ipairs({ {'arm', mesh.chunks}, {'leg', mesh.legChunks} }) do
    local kind, sides = grp[1], grp[2]
    if sides then
      for si, side in ipairs({'L', 'R'}) do
        for _, ch in ipairs(sides[side] or {}) do out[#out + 1] = { kind = kind, side = si, key = side, ch = ch } end
      end
    end
  end
  for _, ch in ipairs(mesh.bodyChunks or {}) do out[#out + 1] = { kind = 'body', side = 1, key = 'C', ch = ch } end
  for _, ch in ipairs(mesh.headChunks or {}) do out[#out + 1] = { kind = 'head', side = 1, key = 'H', ch = ch } end
  for _, ch in ipairs(mesh.botChunks or {}) do out[#out + 1] = { kind = 'bot', side = 1, key = 'B', ch = ch } end   -- the walking character
  for _, ch in ipairs(mesh.drvChunks or {}) do out[#out + 1] = { kind = 'drv', side = 1, key = 'D', ch = ch } end   -- the driver in the car (26_cardrv)
  -- (his gear - shoes, a cap: 27_gear - on foot and on your driver in the car)
  if gearChunks and mesh.botChunks then for _, ch in ipairs(gearChunks(false)) do out[#out + 1] = { kind = 'gear', side = 1, key = 'G', ch = ch } end end
  if gearChunks and mesh.drvChunks then for _, ch in ipairs(gearChunks(true)) do out[#out + 1] = { kind = 'gearDrv', side = 1, key = 'g', ch = ch } end end
  return out
end

function pieceHidden(pc)
  local ch = pc.ch
  if pc.kind == 'arm' then
    return cfg.meshHideUpper and (ch.frame == 'upper' or (ch.a == 'upper' and (ch.t or 1) < 0.5))
  elseif pc.kind == 'leg' then
    -- (AI / traffic drivers: no legs - hardly seen from outside; the hips / seat band kept)
    if state and state.isAI and not (ch.a == 'body' or ch.frame == 'body') then return true end
    return not cfg.showLegs or (ch.a == 'body' and not cfg.showTorso and (ch.t or 1) < 0.5)
  elseif (pc.kind == 'bot' or pc.kind == 'gear') and state and state.skinOn then return true   -- (on foot, skinned: 30_skindrv; no add-ons)
  elseif pc.kind == 'bot' then
    return gearHidden ~= nil and gearHidden(ch.frame, false)
  elseif pc.kind == 'gearDrv' and state and state.skinOn then return true      -- (the skinned driver: no add-ons)
  elseif pc.kind == 'gear' or pc.kind == 'gearDrv' then
    return gearPieceHidden(ch, pc.kind == 'gearDrv')
  elseif pc.kind == 'drv' then
    -- (the driver in the car - the walking character: his helmet; legs / torso / upper arms as the old pieces' switches)
    -- (AI drivers: his own head, no helmet - a field of race helmets looked silly; yours: the helmet - or,
    -- with it switched off, his head)
    local ai = state and state.isAI
    if ch.helmet then return ai or not cfg.showHelmet or (state and state.skinOn) == true end   -- (the skinned driver: his own helmet - 30_skindrv)
    if state and state.skinOn then return true end                         -- (the skinned driver - 30_skindrv - is him)
    if ch.aiHead then return not (ai or not cfg.showHelmet) end
    local f = tostring(ch.frame or '')
    if gearHidden and gearHidden(f, true) then return true end
    if f:find('UpLeg') or f:find('Leg$') or f:find('Foot') or f:find('Toe') then return not cfg.showLegs end
    if f == 'Hips' or f:find('^Spine') then return not cfg.showTorso end
    if cfg.meshHideUpper and (f == 'LeftArm' or f == 'RightArm' or f:find('Shoulder$')) then return true end
    return false
  elseif pc.kind == 'head' then
    if state and state.isAI and state.skinOn then return true end         -- (an AI driver's model: his own helmet - 30_skindrv)
    return not cfg.showHelmet
  else
    return not cfg.showTorso
  end
end
function hideKey() return tostring(state and state.skinOn) .. tostring(cfg.meshHideUpper) .. tostring(cfg.showLegs) .. tostring(cfg.showTorso) .. tostring(cfg.showHelmet) .. tostring(state and state.isAI) .. (gearKey and gearKey() or '') end

poseFramesBot = { bot = {}, drv = {}, gear = {}, gearDrv = {} }
function poseFrames(pose)
  if pose.bot then   -- the walking character (on foot / driving): one frame per bone
    local F = poseFramesBot
    F.bot[1], F.drv[1] = pose.bot, pose.bot
    F.gear[1] = gearFrames and gearFrames(pose.bot, 1, false) or nil
    F.gearDrv[1] = gearFrames and gearFrames(pose.bot, CD_SCALE or 0.9, true) or nil
    return F
  end
  local F = { arm = { chunkFrames(pose.arms[1]), (chunkFrames(pose.arms[2])) } }
  if pose.legs and pose.body then
    F.leg = { legFrames(pose.legs[1], pose.body), (legFrames(pose.legs[2], pose.body)) }
    local b = pose.body
    F.body = { { body = b, chest = b.chest or b, _joints = { W = b.W or b.o } } }   -- lower body, chest, waist bands
  end
  if pose.head then F.head = { { head = pose.head } } end
  return F
end
function pieceFrame(frames, m)
  local set = frames[m.kind] and frames[m.kind][m.side]
  if not set then return nil end
  local f = set[m.frame]
  if not f and m.a then f = blendFrame(set, m.a, m.b, m.t, m.o) end
  return f
end

meshes = { source = nil, group = nil, list = {}, shown = false }

function destroyMeshes()
  for _, m in ipairs(meshes.list) do
    if m.obj and simObjectExists(m.obj) then m.obj:delete() end
  end
  if meshes.group and simObjectExists(meshes.group) then meshes.group:delete() end
  meshes.source, meshes.group, meshes.list, meshes.shown, meshes.headShown = nil, nil, {}, false, nil
end

function meshesValid()
  local first = meshes.list[1]
  return first and first.obj and simObjectExists(first.obj)
end

function ensureMeshes(anim)
  if not (anim and anim.mesh and anim.mesh.chunks) then
    if meshes.source then destroyMeshes() end
    return false
  end
  if meshes.source == anim.source and meshes.hideUpper == hideKey() and meshesValid() then return true end
  destroyMeshes()
  if anim.mesh.materials and loadJsonMaterialsFile then
    local okM, errM = pcall(loadJsonMaterialsFile, anim.mesh.materials)
    if not okM then log('W', logTag, 'Could not load materials ' .. tostring(anim.mesh.materials) .. ': ' .. tostring(errM)) end
  end
  local group = createObject('SimGroup')
  group:registerObject(Sim.getUniqueName('driverArmsMeshes'))
  group.canSave = false
  meshes.group = group
  for _, pc in ipairs(allPieces(anim)) do
      local ch, side = pc.ch, pc.key
      if pieceHidden(pc) then goto continue end
      local obj = createObject('TSStatic')
      obj:setField('shapeName', 0, ch.file)
      obj:setField('collisionType', 0, 'None')
      obj:setField('decalType', 0, 'None')
      obj.canSave = false
      obj:registerObject(Sim.getUniqueName('driverArms_' .. side .. '_' .. ch.frame))
      if simObjectExists(obj) then
        group:addObject(obj)
        obj.hidden = true
        table.insert(meshes.list, { obj = obj, kind = pc.kind, side = pc.side, frame = ch.frame, a = ch.a, b = ch.b, t = ch.t, o = ch.o, head = pc.kind == 'head' or ch.head == true })
      else
        log('E', logTag, 'Could not create mesh piece ' .. tostring(ch.file))
      end
      ::continue::
  end
  meshes.source = anim.source
  meshes.hideUpper = hideKey()
  log('I', logTag, 'Spawned ' .. #meshes.list .. ' arm mesh pieces for ' .. tostring(anim.source))
  return #meshes.list > 0
end

function setMeshesShown(v, headV)
  headV = v and headV and true or false
  if meshes.shown == v and meshes.headShown == headV then return end
  for _, m in ipairs(meshes.list) do
    if m.obj and simObjectExists(m.obj) then
      if m.head then m.obj.hidden = not headV else m.obj.hidden = not v end
    end
  end
  meshes.shown, meshes.headShown = v, headV
end

function updateMeshes(pose, ref, L, B, U)
  local frames = poseFrames(pose)
  for _, m in ipairs(meshes.list) do
    local f = pieceFrame(frames, m)
    if f then
      local o = ref + L * f.o.x + B * f.o.y + U * f.o.z
      local yw = L * f.y.x + B * f.y.y + U * f.y.z
      local zw = L * f.z.x + B * f.z.y + U * f.z.z
      local q = quatFromDir(yw, zw)          -- local +Y -> y axis, +Z -> z axis (so +X -> x axis)
      m.obj:setPosRot(o.x, o.y, o.z, q.x, q.y, q.z, q.w)
    end
  end
end

-------------------------------------------------------------------------------
-- AC mesh pieces as VEHICLE PROPS (rendered by the car itself: same interpolation
-- and motion vectors as the steering wheel, so no lag and no TAA ghosting).
-- Uses the same live-prop API as BeamNG's Prop Transformer editor.
-------------------------------------------------------------------------------
props = { vid = nil, source = nil, list = {}, stage = nil, wait = 0, failed = false, visible = nil, hideUpper = nil, headVisible = nil }

-- (your own driver's pieces shown / hidden: each change written down, with where it came from - to find a
-- driver blinking in and out; a few a session at most)
VIS_LOG_MAX = 40
local visLogN = 0
local function visLog(veh, what, v)
  if state.isAI or visLogN >= VIS_LOG_MAX then return end
  visLogN = visLogN + 1
  local info = debug and debug.getinfo and debug.getinfo(3, 'Sl')
  local from = info and (tostring(info.short_src):match('[^/]+$') .. ':' .. tostring(info.currentline)) or '?'
  local okI, id = pcall(function() return veh:getId() end)
  if okI and mpRemote and mpRemote(id) then visLogN = visLogN - 1; return end   -- (another player's: not yours)
  log('I', logTag, string.format('Your driver: %s %s (vehicle %s, from %s, %s)', what, v and 'shown' or 'hidden', tostring(okI and id),
    from, state.crash and 'in a crash' or 'no crash'))
end
function propsSendVisible(veh, v)
  if props.visible == v or not veh then return end
  if props.visible ~= nil then visLog(veh, 'pieces', v) end
  props.visible = v
  veh:queueLuaCommand(senderCmd('s.setPropsVisible(' .. tostring(v) .. ')'))
end

function propsSendHead(veh, v)
  if props.headVisible == v or not veh then return end
  if props.headVisible ~= nil then visLog(veh, 'head', v) end
  props.headVisible = v
  veh:queueLuaCommand(senderCmd('if s.setHeadVisible then s.setHeadVisible(' .. tostring(v) .. ') end'))
end

function propsSetCmd()
  return senderCmd('s.setProps({' .. table.concat(props.pids or {}, ',') .. '}, {'
    .. table.concat(props.hiddenPids or {}, ',') .. '}, {' .. table.concat(props.headPids or {}, ',') .. '})')
end

props.propsSetCmd = propsSetCmd   -- used by requestSender (defined earlier)
function newProps()
  return { vid = nil, source = nil, list = {}, stage = nil, wait = 0, failed = false, visible = nil, hideUpper = nil, headVisible = nil, propsSetCmd = propsSetCmd }
end

function propsReset()
  props.vid, props.source, props.list, props.stage, props.wait, props.visible, props.headVisible = nil, nil, {}, nil, 0, nil, nil
  props.pids, props.hiddenPids, props.headPids, props.allHidden = nil, nil, nil, nil
  props.validAt = nil
end

function propsValid(veh)
  local first = props.list[1]
  if not first then return props.allHidden == true end
  local okP, p = pcall(veh.getProp, veh, first.pid)
  if not okP or not p then return false end
  local okN, name = pcall(p.getMeshName, p)
  return okN and name == first.mesh
end

-- Arm props are injected into the player's vehicle data while it is being built
-- (onJbeamLoadingPhase2 below), so the game requests, loads and textures the meshes
-- exactly like the car's own props. Here we just find them again after spawn.
function propPrefix(anim) return 'da_' .. tostring(anim.source) .. '_' end

-- returns true when the props exist and can be driven this frame
function ensureProps(veh, anim)
  if not (anim and anim.mesh and anim.mesh.chunks) then return false end
  local vid = veh:getId()
  if props.vid == vid and props.source == anim.source and props.stage == 'ready' then
    if props.hideUpper ~= hideKey() then props.stage = nil
    elseif state.time - (props.validAt or -9) < 0.5 and state.time >= (props.validAt or -9) then return true   -- checked a moment ago
    elseif propsValid(veh) then props.validAt = state.time; return true
    else props.stage = nil; propsDirty() end
  end
  if props.vid == vid and props.source == anim.source and props.stage == 'missing' then
    -- the car may still have been loading: look again a few times
    props.missingTries = (props.missingTries or 0)
    if props.missingTries >= 3 or state.time - (props.missingAt or 0) < 2 then return false end
    props.missingTries = props.missingTries + 1
    props.stage = nil
  end
  if props.vid and props.vid ~= vid then
    local old = scenetree.findObjectById(props.vid)
    if old then propsSendVisible(old, false) end
  end
  local tries = (props.vid == vid) and props.missingTries or 0
  local missAt = (props.vid == vid) and props.missingAt or nil
  propsReset()
  props.vid, props.source, props.hideUpper = vid, anim.source, hideKey()
  props.missingTries, props.missingAt = tries, missAt

  local vmd = core_vehicle_manager.getVehicleData(vid)
  local vdata = vmd and vmd.vdata
  if not vdata then return false end
  local byMesh = {}
  for _, prop in pairs(vdata.props or {}) do
    if type(prop) == 'table' and type(prop.mesh) == 'string' and prop.pid and prop.mesh:sub(1, #propPrefix(anim)) == propPrefix(anim) then
      byMesh[prop.mesh] = prop.pid
    end
  end
  -- (his gear's pieces in this vehicle: only what's there hides his bare pieces - a car loaded without them keeps his hands)
  props.gearAvail = {}
  for _, pc in ipairs(allPieces(anim)) do
    if (pc.kind == 'gear' or pc.kind == 'gearDrv') and pc.ch.mesh and byMesh[pc.ch.mesh] then props.gearAvail[pc.ch.gear] = true end
  end
  local pids, hidden, head = {}, {}, {}
  for _, pc in ipairs(allPieces(anim)) do
    local ch = pc.ch
    local pid = ch.mesh and byMesh[ch.mesh]
    if pid then
      if pieceHidden(pc) then
        hidden[#hidden + 1] = pid
      else
        table.insert(props.list, { pid = pid, mesh = ch.mesh, kind = pc.kind, side = pc.side, frame = ch.frame, a = ch.a, b = ch.b, t = ch.t, o = ch.o })
        pids[#pids + 1] = pid
        if pc.kind == 'head' or ch.head then head[#head + 1] = pid end
      end
    end
  end
  props.pids, props.hiddenPids, props.headPids = pids, hidden, head
  -- (the car has our pieces, they're just all switched off - the skinned driver with "Wear the helmet" off:
  -- that's fine, not 'missing' - which gave up after 3 looks, so the helmet never came back on)
  if #props.list == 0 and #hidden > 0 then
    props.allHidden = true
  elseif #props.list == 0 then
    props.stage = 'missing'
    props.missingAt = state.time
    -- a freshly spawned car (spawned while another car was the player's) never got the pieces:
    -- reload it once, which is what Ctrl+R would do
    state.reloaded = state.reloaded or {}
    local born = state.spawnedAt and state.spawnedAt[vid]
    if state.isAI then return false end
    if anim.bot or tostring(state.model):lower() == 'unicycle' then             -- (never reload the walker)
      log('W', logTag, 'The walker has no walking-character pieces (it was spawned before the mod was ready) - get back in and out again')
      return false
    end
    if cfg.autoReloadNew and born and state.time - born < 10 and not state.reloaded[vid]
       and core_vehicle_manager and type(core_vehicle_manager.reloadVehicle) == 'function' then
      state.reloaded[vid] = true
      log('I', logTag, 'Reloading freshly spawned ' .. tostring(state.model) .. ' once to add the driver pieces')
      local okR, errR = pcall(core_vehicle_manager.reloadVehicle, 0)
      if okR then props.stage = nil; return false end
      log('W', logTag, 'Automatic reload failed: ' .. tostring(errR))
    end
    log('I', logTag, 'No arm props on ' .. tostring(state.model) .. ' (spawned before the mod was ready). Press Ctrl+R to reload the car; using scene objects meanwhile.')
    if ui_message then ui_message('DARS: press Ctrl+R once to load the arm meshes into this car', 6, 'driverArms') end
    return false
  end
  local nodes = vdata.nodes
  local jr, jl, jb = nodes[state.refId].pos, nodes[state.leftId].pos, nodes[state.backId].pos
  local L, B, U = basisFrom(vec3(jr.x, jr.y, jr.z), vec3(jl.x, jl.y, jl.z), vec3(jb.x, jb.y, jb.z))
  props.jRef, props.jL, props.jB, props.jU = vec3(jr.x, jr.y, jr.z), L, B, U
  veh:queueLuaCommand(propsSetCmd())
  props.visible, props.headVisible = nil, nil
  props.stage = 'ready'
  state.refreshQueue = state.refreshQueue or {}
  table.insert(state.refreshQueue, 1, state.time + 0.4)
  log('I', logTag, 'Driving ' .. #props.list .. ' arm props on ' .. tostring(state.model))
  -- (the driver's colours: put on his materials now the car's own loading is done - it reads the materials'
  -- files again after our early setting, back to as shipped - and once more a moment later - 26_cardrv)
  if anim.drv and carDriverColorsSoon and not state.isAI then pcall(carDriverColorsSoon, 'his pieces in the car ready') end   -- (an AI car's: the same paints - nothing to do)
  if gearColors and not state.isAI then pcall(gearColors, 'the pieces ready') end
  return true
end

-- jbeam hook: add the arm pieces as props of the player's car before its meshes load
function onJbeamLoadingPhase2(loadingProgress, objID, vehicle)
  -- the walking-mode vehicle ("unicycle", whatever its config - the game's or e.g. BeamMP's)
  local isWalker = false
  if type(vehicle) == 'table' then
    local model = tostring(vehicle.model or ''):lower()
    local dir = tostring(vehicle.vehicleDirectory or ''):lower()
    isWalker = model == 'unicycle' or dir:find('/unicycle/', 1, true) ~= nil
      or (vehicle.nodes and vehicle.nodes['ball_42'] and vehicle.nodes['r2'] and true or false)
  end
  -- (the walker with another Visual Meshes part - the beamling, the snowman: no character added to it)
  if isWalker then
    local foreign = false
    local function chk(list)
      for _, f in pairs(list or {}) do
        local m = type(f) == 'table' and tostring(f.mesh or '') or ''
        if m:find('^beamling') or m:find('^snowman') or m:find('^debug_') then foreign = true end
      end
    end
    chk(vehicle.flexbodies); chk(vehicle.props)
    if foreign then return end
  end
  if not (isWalker and botData and botData()) and not (cfg.useMeshes and cfg.useACAnim and cfg.meshMode == 'prop') then return end
  local playerId = be and be.getPlayerVehicleID and be:getPlayerVehicleID(0) or -1
  -- (yours: the car you're in - or the one the level starts you in (no player vehicle yet as it loads), or one
  -- spawned while you're on foot (the walker the player vehicle as it loads: it's yours to get into))
  local yours = objID == playerId or not playerId or playerId < 0
  -- (multiseat: every active player's car is a player's car too - its driver's pieces / gear go in)
  if not yours and darsPlayers then
    for _, pl in ipairs(darsPlayers()) do
      local id = darsPlayerVid(pl)
      if id and id == objID then yours = true; break end
    end
  end
  if not yours and not isWalker and be and be.getObjectByID then
    local okP, pv = pcall(function() return be:getObjectByID(playerId) end)
    local jb = okP and pv and pv.getJBeamFilename and tostring(pv:getJBeamFilename()) or ''
    -- (not the game's traffic / parked cars being spawned meanwhile: they're the AI's - no gear)
    local tst = gameplay_traffic and gameplay_traffic.getState and tostring(gameplay_traffic.getState()) or ''
    if jb == 'unicycle' and tst ~= 'spawning' and tst ~= 'loading' then yours = true end
  end
  -- the player's car, and (AI / traffic drivers on) every other car too
  if not yours and (function() local G = aiGlobalLoad and aiGlobalLoad() or {}; if G.aiDrivers ~= nil then return G.aiDrivers end; return cfg.aiDrivers end)() == false and not isWalker then return end
  local anim = getAnim(cfg.acAnim)
  -- (the driver in a car: the walking character - 26_cardrv)
  if not isWalker and carDriverAnim then local da = carDriverAnim(); if da then anim = da end end
  if isWalker and botAnim then
    local ba = botAnim()                                          -- on foot: the walking character, not the driver
    if ba then anim = ba end
  end
  if not (anim and anim.mesh and anim.mesh.chunks) or type(vehicle) ~= 'table' then return end
  local rn = vehicle.refNodes and vehicle.refNodes[0]
  if not rn then return end
  local function cid(n)
    if type(n) == 'number' then return n end
    local node = vehicle.nodes and vehicle.nodes[n]
    return node and node.cid
  end
  local ref, left, back = cid(rn.ref), cid(rn.left), cid(rn.back)
  if not (ref and left and back) then return end
  if anim.mesh.materials and loadJsonMaterialsFile then pcall(loadJsonMaterialsFile, anim.mesh.materials) end
  if anim.drv and carDriverColors then pcall(carDriverColors) end
  vehicle.props = vehicle.props or {}
  local n = tableSizeC and tableSizeC(vehicle.props) or 0
  local count = 0
  -- (his gear: on the walker what its parts say he wears - read here, kept; in a car only yours - every set,
  -- shown as he wears them; the AI drivers none)
  local wornSets = {}
  if isWalker and gearFromVehicle then pcall(gearFromVehicle, vehicle); wornSets = gearSets and gearSets() or {} end
  local gearCar = (not isWalker) and yours
  if (isWalker and next(wornSets)) or gearCar then if gearMaterials then gearMaterials() end end
  for _, pc in ipairs(allPieces(anim)) do
      local ch = pc.ch
      local skip = (pc.kind == 'gear' and not wornSets[ch.gear]) or (pc.kind == 'gearDrv' and not gearCar)
      if ch.mesh and not skip then
        vehicle.props[n] = {
          cid = n, func = 'driverArms_none', mesh = ch.mesh,
          idRef = ref, idX = left, idY = back,
          translation = {x = 0, y = 0, z = 0}, rotation = {x = 0, y = 0, z = 0},
          -- (well out of sight below the car until the driver's first placed - not drawn at its floor meanwhile)
          baseTranslation = {x = 0, y = 0, z = -100},
          min = 0, max = 0, offset = 0, multiplier = 0,
        }
        n = n + 1
        count = count + 1
      end
  end
  if vehicle.maxIDs then vehicle.maxIDs.props = n end
  if not isWalker and anim.drv then log('I', logTag, 'Walker gear on this car\'s driver: ' .. (gearCar and 'yes (your car)' or 'no (not yours as it loaded - Ctrl+R in it to add)')) end
  log('I', logTag, 'Added ' .. count .. (anim.bot and ' walking character props' or (anim.drv and ' driver props (the walking character, helmeted)' or ' driver props (arms, legs, torso)')) .. ' to vehicle ' .. tostring(objID))
end
M.onJbeamLoadingPhase2 = function(...)
  local okH, errH = pcall(onJbeamLoadingPhase2, ...)
  if not okH then log('E', logTag, 'Could not add arm props: ' .. tostring(errH)) end
end

-- the game's quatFromDir(dir, up) in plain numbers (the same matrix and the same steps): x, y, z, w
propG = vec3(0, 0, 0)
function quatDirUpXYZW(dx, dy, dz, ux, uy, uz)
  local sqrt = math.sqrt
  local l = sqrt(dx * dx + dy * dy + dz * dz)
  if l < 1e-12 then return 0, 0, 0, 1 end
  dx, dy, dz = dx / l, dy / l, dz / l
  -- (x axis: dir x up; z axis: x x dir)
  local ax, ay, az = dy * uz - dz * uy, dz * ux - dx * uz, dx * uy - dy * ux
  l = sqrt(ax * ax + ay * ay + az * az)
  if l < 1e-12 then local q = quatFromDir(vec3(dx, dy, dz), vec3(ux, uy, uz)); return q.x, q.y, q.z, q.w end
  ax, ay, az = ax / l, ay / l, az / l
  local bx, by, bz = ay * dz - az * dy, az * dx - ax * dz, ax * dy - ay * dx
  l = sqrt(bx * bx + by * by + bz * bz)
  bx, by, bz = bx / l, by / l, bz / l
  -- m[0] = (ax, ay, az), m[1] = (dx, dy, dz), m[2] = (bx, by, bz)
  local m00, m01, m02, m10, m11, m12, m20, m21, m22 = ax, ay, az, dx, dy, dz, bx, by, bz
  local x, y, z, w
  local tr = m00 + m11 + m22
  if tr > 0 then
    local s = sqrt(tr + 1)
    w = s * 0.5; s = 0.5 / s
    x, y, z = (m21 - m12) * s, (m02 - m20) * s, (m10 - m01) * s
  elseif m11 > m00 and m11 >= m22 then
    local s = sqrt((m11 - m22) - (m00 - 1))
    y = s * 0.5; s = 0.5 / s
    z, x, w = (m21 + m12) * s, (m01 + m10) * s, (m02 - m20) * s
  elseif m22 > m00 and m22 > m11 then
    local s = sqrt((m22 - m00) - (m11 - 1))
    z = s * 0.5; s = 0.5 / s
    x, y, w = (m02 + m20) * s, (m12 + m21) * s, (m10 - m01) * s
  else
    local s = sqrt((m00 - m11) - (m22 - 1))
    x = s * 0.5; s = 0.5 / s
    y, z, w = (m10 + m01) * s, (m20 + m02) * s, (m21 - m12) * s
  end
  local n = sqrt(x * x + y * y + z * z + w * w)
  return x / n, y / n, z / n, w / n
end
function updateProps(veh, pose)
  local frames = poseFrames(pose)
  local R0, L, B, U = props.jRef, props.jL, props.jB, props.jU
  -- The pieces are placed in the car's own frame (they ride along with it), so a piece whose
  -- pose didn't change needn't be sent again. How small a change still counts grows with the
  -- distance to the camera (AI drivers far away: a few mm). Everything is sent again now and
  -- then anyway.
  props.upd = (props.upd or 0) + 1
  local full = props.upd % 90 == 1
  local tol = state.isAI and max(0.0004, (state.camDist or 0) * 0.00012) or 0.0002
  local tol2 = tol * tol
  local sent = 0
  for _, m in ipairs(props.list) do
    local f = pieceFrame(frames, m)
    if f then
      local c = m.last
      local o, y, z = f.o, f.y, f.z
      local same = false
      if c and not full then
        local a, b, d = o.x - c[1], o.y - c[2], o.z - c[3]
        if a * a + b * b + d * d < tol2 then
          -- rotation: how far a point 10 cm along the piece's axes moves
          local e1, e2, e3 = y.x - c[4], y.y - c[5], y.z - c[6]
          local g1, g2, g3 = z.x - c[7], z.y - c[8], z.z - c[9]
          same = (e1 * e1 + e2 * e2 + e3 * e3 + g1 * g1 + g2 * g2 + g3 * g3) * 0.01 < tol2
        end
      end
      if not same then
        local p = m.obj
        if not p then p = veh:getProp(m.pid); m.obj = p end
        if p then
          -- (plain numbers, one reused vector: was ~20 new vectors and a quaternion per piece a frame)
          local fo, fy, fz = f.o, f.y, f.z
          propG.x = R0.x + L.x * fo.x + B.x * fo.y + U.x * fo.z
          propG.y = R0.y + L.y * fo.x + B.y * fo.y + U.y * fo.z
          propG.z = R0.z + L.z * fo.x + B.z * fo.y + U.z * fo.z
          local qx, qy, qz, qw = quatDirUpXYZW(
            L.x * fy.x + B.x * fy.y + U.x * fy.z, L.y * fy.x + B.y * fy.y + U.y * fy.z, L.z * fy.x + B.z * fy.y + U.z * fy.z,
            L.x * fz.x + B.x * fz.y + U.x * fz.z, L.y * fz.x + B.y * fz.y + U.y * fz.z, L.z * fz.x + B.z * fz.y + U.z * fz.z)
          p:setBaseTranslationGlobal(propG)
          if quatReuse == nil then
            -- (one quaternion refilled, if the engine's type lets its fields be set - else a new one each time)
            quatG = QuatF(0, 0, 0, 1)
            quatReuse = pcall(function() quatG.x, quatG.y, quatG.z, quatG.w = 0, 0, 0, 1 end) and quatG.w == 1
          end
          if quatReuse then
            quatG.x, quatG.y, quatG.z, quatG.w = qx, qy, qz, qw
            p:setBaseRotationGlobalQuat(quatG)
          else p:setBaseRotationGlobalQuat(QuatF(qx, qy, qz, qw)) end
          c = c or {}
          c[1], c[2], c[3], c[4], c[5], c[6], c[7], c[8], c[9] = o.x, o.y, o.z, y.x, y.y, y.z, z.x, z.y, z.z
          m.last = c
          sent = sent + 1
        end
      end
    end
  end
  props.sent = sent
end
-- forget what was sent (car reset / reloaded): everything goes again next time
function propsDirty()
  for _, m in ipairs(props.list or {}) do m.last, m.obj = nil, nil end
end
