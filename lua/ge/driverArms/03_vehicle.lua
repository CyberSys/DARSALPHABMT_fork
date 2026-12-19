-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 3: per-driver state, animation data, vehicle setup, debug drawing
-- Loaded by lua/ge/extensions/driverArms.lua; all parts share one environment, so a name
-- defined at the top level of one part is visible in all the others.
local abs, min, max, sin, cos, rad, sqrt, pi, floor = math.abs, math.min, math.max, math.sin, math.cos, math.rad, math.sqrt, math.pi, math.floor
local atan2 = math.atan2 or math.atan
local pairs, ipairs, type, tostring, tonumber, pcall, setmetatable, next, select = pairs, ipairs, type, tostring, tonumber, pcall, setmetatable, next, select
local math, table, string = math, table, string

-------------------------------------------------------------------------------
-- engine side
-------------------------------------------------------------------------------
-- Shared between all drivers (vehicle id -> value), filled by the vehicle-side senders
SHARED = { steer = {}, lastMsg = {}, gear = {}, gearType = {}, pedalIn = {}, accW = {}, handbrakeIn = {},
  handbrakeLever = {}, spawnedAt = {}, senderSeen = {}, reloaded = {}, live = {}, emptyCars = {}, senderMs = {} }
function newState()
  local st = {
    vid = nil, ok = false, model = nil, rhd = false,
    refId = nil, leftId = nil, backId = nil, camId = nil,
    camLocal = nil, seat = vec3(0, 0, 0), seatTimer = 0,
    steerPrev = 0, steerRate = 0,
    hands = {}, time = 0, senderRequestAt = -10, lastPose = nil,
    shiftT = nil,
    steerProps = {}, propIdx = nil, propStatus = 'not found',
    knobNode = nil, knobProp = nil, knobStatus = 'not found', knobLocal = nil,
    pedalProps = {}, pedalStatus = 'none', pedalsNow = {},
    rfoot = { cur = 'throttle', prev = nil, t = 1, idle = 0, ht = 0 }, lfootPrev = nil,
    wRef = nil, wPrevRaw = 0, wAngle = 0,
  }
  for k, v in pairs(SHARED) do st[k] = v end
  return st
end
state = newState()
resetHands(state.hands, cfg.gripAngle)

-- Test buttons (one per tab): a short scripted movement so a setting can be checked without
-- driving. state.test = { kind, t }; each part of the driver reads its fake input from here.
TEST_LEN = { steer = 4, pedals = 4.5, hb = 2.2, sway = 4, lean = 4, reachShort = 2.5, reachLong = 3, door = 3.5 }
function testActive(kind)
  local T = state.test
  if T and T.kind == kind and T.t < (TEST_LEN[kind] or 0) then return T end
  return nil
end
-- pedals: throttle, brake, clutch, then heel-toe (brake + throttle)
function testPedals()
  -- (pose mode: no pedal pressed - the car's held there by its own brakes)
  -- (pose mode: what the player presses himself - not the car's brakes holding it there, not an auto clutch)
  if poseEditOn and poseEditOn() and not state.isAI then
    local p = state.pedalIn and state.pedalIn[state.vid]
    local r = p and p.raw or {}
    -- (an action picked there: its pedals held - the foot on them to fit it)
    local a = poseEditAct and poseEditAct()
    if a == 'throttle' then return { throttle = 0.5, brake = 0, clutch = 0 } end
    if a == 'brake' then return { throttle = 0, brake = 0.5, clutch = 0 } end
    if a == 'heeltoe' then return { throttle = 0.4, brake = 0.5, clutch = 0 } end
    return { throttle = r.throttle or 0, brake = r.brake or 0, clutch = r.clutch or 0 }
  end
  local T = testActive('pedals')
  if not T then return nil end
  local t = T.t
  local function bump(a, b) if t < a or t > b then return 0 end return sin(pi * (t - a) / (b - a)) end
  local thr = bump(0.1, 1.1) + bump(3.2, 4.3) * 0.6
  return { throttle = thr, brake = bump(1.2, 2.2) + bump(3.1, 4.4), clutch = bump(2.2, 3.1) }
end
-- handbrake: pull, hold, let go
function testHandbrake()
  -- (pose mode: the handbrake left alone - or, its hand selected there, held on the lever, near the top)
  if poseEditOn and poseEditOn() and not state.isAI then
    local hk = poseEditHold()
    -- (the handbrake hand being posed: the lever at rest or fully pulled, whichever end is being posed)
    if hk == 'hb' then return (poseEditHbEnd and poseEditHbEnd() == 'pull') and 1 or 0 end
    return 0
  end
  local T = testActive('hb')
  if not T then return nil end
  local t = T.t
  if t < 0.3 then return t / 0.3 elseif t < 1.3 then return 1 elseif t < 1.6 then return 1 - (t - 1.3) / 0.3 end
  return 0
end

-- handbrakeGrip, handbrakeGripImpl: defined further on (defined below (handbrake lever tracking))
-- updateReach: defined further on (defined below (cabin controls))
animCache = {}
-- (a name that isn't there - the steering animation's old name, kept in saved settings: the steering one)
ANIM_DEFAULT = 'steering'
function getAnim(name)
  if not name or name == '' then return nil end
  if name ~= ANIM_DEFAULT and animCache[name] == nil and FS and FS.fileExists and not FS:fileExists(DATA_DIR .. name .. '.json') then
    animCache[name] = getAnim(ANIM_DEFAULT) or false
  end
  local a = animCache[name]
  if a == nil then
    a = jsonReadFile(DATA_DIR .. name .. '.json') or false
    if a and not (a.steer and a.frames and a.lock and a.wheel and a.armLength) then
      log('E', logTag, 'Animation file ' .. name .. ' is not a driverArms bake')
      a = false
    end
    -- (the motion only: no driver pieces of its own - the driver is the walking character's, 26_cardrv;
    -- no other driver drawn in its place if that can't be had)
    if a then a.mesh = nil end
    if a then log('I', logTag, 'Loaded the steering animation ' .. name .. ' (' .. tostring(a.frames) .. ' frames, lock ' .. tostring(a.lock) .. ')')
    else log('W', logTag, 'Could not load ' .. DATA_DIR .. name .. '.json') end
    animCache[name] = a
  end
  return a or nil
end

-- a square / formula wheel (02_math yokeWanted - 08_frame state.yokeNow): the formula car's own steering animation
-- (tools/ac_bake.py from Assetto Corsa's tatuusfa1 - its arms only; the body, shifting and paddles the main one's)
ANIM_FORMULA = 'steering_formula'
function activeAnim()
  local base = cfg.useACAnim and getAnim(cfg.acAnim) or nil
  if base and state.yokeNow and cfg.formulaAnim ~= false then
    local f = getAnim(ANIM_FORMULA)
    if f and f.formula then return f end
  end
  return base
end

function listAnims()
  local out = {}
  local ok, files = pcall(function() return FS:findFiles(DATA_DIR, '*.json', 0, false, false) end)
  if ok and files then
    for _, f in ipairs(files) do
      local name = f:match('([^/]+)%.json$')
      if name then out[#out + 1] = name end
    end
  end
  table.sort(out)
  return out
end

function basisFrom(ref, left, back)
  local L = (left - ref):normalized()
  local B = (back - ref):normalized()
  local U = L:cross(B):normalized()
  L = B:cross(U):normalized()
  return L, B, U
end

function toV(p) return vec3(p.x, p.y, p.z) end

-- vehicle-side command that (re)loads driverArmsSender first if it is missing
function senderCmd(body)
  return 'if not extensions.driverArmsSender then extensions.load("driverArmsSender") end; local s = extensions.driverArmsSender; if s then ' .. body .. ' end'
end

-- props: defined further on (forward declaration (vehicle-prop mesh mode, defined below))
function requestSender(veh)
  if not veh then return end
  veh:queueLuaCommand('extensions.load("driverArmsSender")')
  state.senderRequestAt = state.time
  -- a freshly (re)loaded sender has no prop list: send it again
  if props and props.stage == 'ready' and props.vid == veh:getId() and #props.list > 0 then
    veh:queueLuaCommand(props.propsSetCmd())
    props.visible, props.headVisible = nil, nil
  end
end

function setupVehicle(veh)
  -- (the game's seated driver this car had hidden under ours - an AI driver's, or yours - handed back first: set up
  -- afresh - you got into a taxi's back seat - the one hidden may not be ours to hide any more)
  if state.occHidden and state.occHidden[veh:getId()] then pcall(occupantRestore, veh) end
  state.vid, state.ok, state.lastPose, state.shiftT = veh:getId(), false, nil, nil
  state.crash, state.crashOut, state.crashShell, state.crashHeadDrop = nil, nil, nil, 0
  state.occMeshes, state.occLogged = nil, nil                        -- (the game's own occupant: looked for again)
  state.pedalRest = nil                                             -- (this car's pedals' rest: taken afresh)
  state.barCand, state.barFloor = nil, nil                          -- (handlebars: looked for again - 36_handlebar)
  state.model = veh:getJBeamFilename()
  cfg, state.hasConfig, state.configName = loadConfigFor(state.model)
  state.cfgSaved = cfgCopy and cfgCopy() or nil                       -- (as saved: unsaved changes are told apart from it)
  resetHands(state.hands, cfg.gripAngle)

  local vmd = core_vehicle_manager and core_vehicle_manager.getVehicleData(state.vid)
  local vdata = vmd and vmd.vdata
  if not vdata or not vdata.refNodes or not vdata.refNodes[0] then return end
  local rn = (vdata.cameraRefNodes and vdata.cameraRefNodes['onboard.driver']) or vdata.refNodes[0]
  -- (a player carried on another player's walker: seated from the carry place of the unicycle's own frame - no
  -- wheel, pedals, levers or driver camera; 45_seats)
  if not state.isAI and passengerSeatOf and tostring(state.model):lower() == 'unicycle' then
    local ps = passengerSeatOf(state.vid, state.player or 0)
    if ps == PAX_CARRY_SEAT then
      local eyeL = darsSeatEyeLocal and darsSeatEyeLocal(state.vid, PAX_CARRY_SEAT, state.player or 0)
      local rn0 = vdata.refNodes and vdata.refNodes[0]
      if eyeL and rn0 then
        state.refId, state.leftId, state.backId, state.camId, state.rhd = rn0.ref, rn0.left, rn0.back, rn0.ref, false
        state.camLocal = vec3(eyeL.x, eyeL.y, eyeL.z)
        state.passenger, state.passengerCam, state.seatKey, state.ok = PAX_CARRY_SEAT, nil, PAX_CARRY_SEAT, true
        state.vehDir = tostring(vdata.vehicleDirectory or ('/vehicles/' .. tostring(state.model) .. '/'))
        state.propStatus, state.knobStatus, state.hbStatus, state.pedalStatus = 'not found', 'not found', 'not found', 'none'
        state.hasPaddles, state.wRef, state.wUpLocal, state.pedalRest, state.knobLocal = false, nil, nil, nil, nil
        state.steerProps, state.propIdx, state.hbCandidates, state.hb = {}, nil, {}, nil
        state.knobNode, state.knobProp, state.splitNode, state.barCand = nil, nil, nil, nil
        state.pedalCandidates, state.barFloor, state.neutralSh = {}, false, nil
        requestSender(veh)
        log('I', logTag, 'Set up ' .. tostring(state.model) .. ': you as a passenger (seat ' .. tostring(state.passenger) .. ')')
        return
      end
    end
  end
  -- steering wheel props (func = "steering") so we can read the real wheel every frame
  state.steerProps, state.propIdx, state.wRef, state.wUpLocal = {}, nil, nil, nil
  state.propStatus = 'not found'
  state.vehDir = tostring(vdata.vehicleDirectory or ('/vehicles/' .. tostring(state.model) .. '/'))
  for _, prop in pairs(vdata.props or {}) do
    if type(prop) == 'table' and prop.func == 'steering' and prop.pid and not prop.disabled and not prop.hidden
       and prop.mesh ~= 'SPOTLIGHT' and prop.mesh ~= 'POINTLIGHT' and prop.rotation then
      local ax = vec3(prop.rotation.x or 0, prop.rotation.y or 0, prop.rotation.z or 0)
      local mesh = tostring(prop.originalMesh or prop.mesh)
      local score = wheelPropScore and wheelPropScore(mesh) or 1
      if ax:length() > 1e-6 and score then
        ax = ax:normalized()
        local helper = (abs(ax.x) < 0.9) and vec3(1, 0, 0) or vec3(0, 1, 0)
        table.insert(state.steerProps, { pid = prop.pid, mesh = mesh, axis = ax, perp = ax:cross(helper):normalized(), score = score })
      end
    end
  end
  -- (the likeliest wheel first: the rim itself before anything else the steering turns)
  table.sort(state.steerProps, function(a, b) if a.score ~= b.score then return a.score > b.score end; return a.mesh < b.mesh end)
  -- paddle shifters on this car: a prop or mesh of its own named for them (e.g. a wheel 'with paddle shifters')
  state.hasPaddles = false
  for _, list in ipairs({ vdata.props or {}, vdata.flexbodies or {} }) do
    for _, pr in pairs(list) do
      if type(pr) == 'table' and not pr.disabled and tostring(pr.mesh or ''):lower():find('paddle') then state.hasPaddles = true end
    end
  end
  state.paddle = nil
  -- shift knob: manual shifters are physical (node 'sh_l3' = knob top), automatics use a shifter prop
  state.knobNode, state.knobProp, state.knobStatus, state.knobMesh = nil, nil, 'not found', nil
  local bestZ
  for _, node in pairs(vdata.nodes or {}) do
    if type(node) == 'table' and type(node.name) == 'string' and node.cid then
      if node.name == 'sh_l3' then state.knobNode = node.cid; bestZ = math.huge
      elseif node.name:sub(1, 3) == 'sh_' and node.pos and (not bestZ or node.pos.z > bestZ) then state.knobNode = node.cid; bestZ = node.pos.z end
    end
  end
  -- (the knob itself, from the shifter's own model: the sh_ node nearest it, and how far the knob is from that
  -- node - 32_wheelmeasure. A lever whose model isn't found keeps the node above)
  state.knobOff, state.knobPropTop, state.knobRefShift, state.knobCorr = nil, nil, nil, nil
  state.knobMesh, state.knobFrom = nil, nil
  state.splitNode, state.splitOff, state.splitMesh = nil, nil, nil
  local oldKnob = state.knobNode and vdata.nodes[state.knobNode]           -- (where the hand went before: kept for 'shifterFit')
  if state.knobNode and shifterKnobs then
    -- (each of the lever's models measured in its own frame, then put where the car puts it - its part's own
    -- move / turn / size (knobXf): the race shifter, the Bastion's knob... were measured where they were modelled)
    local meshes, fbOf = {}, {}
    for _, fb in pairs(vdata.flexbodies or {}) do
      local m = type(fb) == 'table' and type(fb.mesh) == 'string' and fb.mesh or nil
      if m and not fbOf[m] and knobMeshOk(m) then meshes[#meshes + 1] = m; fbOf[m] = fb end
    end
    local okK, K0 = pcall(shifterKnobs, meshes, state.vehDir)
    if okK and K0 then
      local K = {}
      for m, k in pairs(K0) do K[m] = knobXf(fbOf[m], k) end
      -- (which lever each model rides on - the nodes of its own group: a range / transfer case lever beside the gear
      -- lever (the D-series' tsh_ one, the T-series') is never taken for the gear lever's knob, nor the other way)
      local groupPre = {}
      for _, node in pairs(vdata.nodes or {}) do
        if type(node) == 'table' and type(node.name) == 'string' then
          local pre = (node.name:sub(1, 4) == 'tsh_' and 'tsh_') or (node.name:sub(1, 3) == 'sh_' and 'sh_') or nil
          if pre then
            local g = node.group
            for _, gn in ipairs(type(g) == 'table' and g or { g }) do
              if type(gn) == 'string' and gn ~= '' then groupPre[gn] = groupPre[gn] or {}; groupPre[gn][pre] = true end
            end
          end
        end
      end
      local function rides(m, pre)
        local fb = fbOf[m]
        local g = fb and fb.group
        for _, gn in ipairs(type(g) == 'table' and g or { g }) do
          local gp = type(gn) == 'string' and groupPre[gn]
          if gp and gp[pre] then return true end
        end
        return false
      end
      local Kg, Kt = {}, {}
      for m, k in pairs(K) do
        local onT, onG = rides(m, 'tsh_'), rides(m, 'sh_')
        if not (onT and not onG) then Kg[m] = k end
        if not (onG and not onT) then Kt[m] = k end
      end
      local n, k, m = leverKnobFit(vdata, Kg, 'sh_')
      if n then
        state.knobNode, state.knobMesh, state.knobFrom = n.cid, m, 'model'
        state.knobOff = k - vec3(n.pos.x, n.pos.y, n.pos.z)                -- (the car's own axes: left, back, up - as the frame here)
        if oldKnob and oldKnob.pos then state.knobRefShift = vec3(oldKnob.pos.x, oldKnob.pos.y, oldKnob.pos.z) - k end
      end
      -- (a twin-stick gearbox - the T-series': its range lever beside it, on its own tsh_ nodes - 09_ui onSplitter)
      local tn, tk, tm = leverKnobFit(vdata, Kt, 'tsh_', m, SPLIT_KNOB_LOOSE)
      if tn then state.splitNode, state.splitOff, state.splitMesh = tn.cid, tk - vec3(tn.pos.x, tn.pos.y, tn.pos.z), tm end
    end
  end
  if not state.splitNode then
    for _, node in pairs(vdata.nodes or {}) do
      if type(node) == 'table' and node.name == 'tsh_l3' and node.cid then state.splitNode = node.cid end
    end
  end
  if state.knobNode then
    state.knobFrom = state.knobFrom or 'node'
    state.knobStatus = 'node ' .. tostring(vdata.nodes[state.knobNode] and vdata.nodes[state.knobNode].name)
      .. (state.knobOff and (' (the knob measured: ' .. tostring(state.knobMesh) .. ')') or ' (its model not found: on the node)')
  else
    local bestScore
    for _, prop in pairs(vdata.props or {}) do
      if type(prop) == 'table' and prop.pid and type(prop.mesh) == 'string' and not prop.disabled then
        local m = prop.mesh:lower()
        if (m:find('shift') or m:find('gearstick') or m:find('gearlever')) and knobMeshOk(m) then
          local score = (m:find('knob') and 3 or 0) + (prop.func == 'gearModeIndex' and 2 or 0) + 1
          if not bestScore or score > bestScore then state.knobProp, bestScore = prop.pid, score; state.knobStatus = 'prop ' .. prop.mesh; state.knobMesh = prop.mesh end
        end
      end
    end
    state.knobFrom = state.knobProp and 'prop' or nil
    -- (the knob on top of that lever's model, in its own frame - carried with the prop as it moves; a column
    -- shifter's stalk: its end, the farthest of it from its pivot, not its top)
    if state.knobProp and state.knobMesh then
      local col = state.knobMesh:lower():find('column', 1, true) ~= nil
      local fn = col and shifterStalkEnds or shifterKnobs
      local okK, K = false, nil
      if fn then okK, K = pcall(fn, { state.knobMesh }, state.vehDir) end
      if okK and K and K[state.knobMesh] then
        state.knobPropTop = K[state.knobMesh]
        state.knobFrom = 'model'
        state.knobStatus = state.knobStatus .. (col and ' (the stalk end measured)' or ' (the knob measured)')
      else
        state.knobStatus = state.knobStatus .. ' (its model not found: on its pivot)'
      end
    end
  end
  -- pedal props (func throttle / brake / clutch), closest one to the driver for each
  state.pedalProps, state.pedalStatus, state.brakeRest = {}, 'none', nil
  state.rfoot = { cur = 'throttle', prev = nil, t = 1, idle = 0, ht = 0 }
  state.lfoot = nil
  local found = {}
  for _, prop in pairs(vdata.props or {}) do
    if type(prop) == 'table' and prop.pid and (prop.func == 'throttle' or prop.func == 'brake' or prop.func == 'clutch')
       and prop.rotation and not prop.disabled then
      local ax = vec3(prop.rotation.x or 0, prop.rotation.y or 0, prop.rotation.z or 0)
      if ax:length() > 1e-6 then
        found[prop.func] = found[prop.func] or {}
        -- (how far it turns for its value - the prop's own rotation, multiplier, limits, offset: where it rests worked out)
        table.insert(found[prop.func], { pid = prop.pid, mesh = tostring(prop.mesh), axis = ax:normalized(), deg = math.deg(ax:length()),   -- (radians, as loaded)
                                         ref = prop.idRef, nx = prop.idX, ny = prop.idY,     -- (its nodes: a handlebar's grips - 36_handlebar)
                                        
                                         mult = tonumber(prop.multiplier) or 1, lo = tonumber(prop.min), hi = tonumber(prop.max), off = tonumber(prop.offset) or 0 })
      end
    end
  end
  -- (each pedal's own middle along its hinge: some cars' pivots all sit on the car's middle line - 32_wheelmeasure)
  if pedalCentres then
    local meshes = {}
    for _, list in pairs(found) do for _, sp in ipairs(list) do meshes[#meshes + 1] = sp.mesh end end
    local okC, C = pcall(pedalCentres, meshes, state.vehDir)
    if okC and C then
      for _, list in pairs(found) do
        for _, sp in ipairs(list) do
          local c = C[sp.mesh]
          local lat = c and c:dot(sp.axis) or 0
          if math.abs(lat) > PEDAL_LAT_MIN then sp.lat = lat end
        end
      end
    end
    -- (each pedal's pad, from its own model: the far end of it from its hinge - not a fixed 16 cm down the arm. A
    -- truck's pedals are long: the feet went up under the dash. 05_body samplePedals)
    local okE, E = pcall(pedalEnds, meshes, state.vehDir)
    if okE and E then
      for _, list in pairs(found) do
        for _, sp in ipairs(list) do
          local e = E[sp.mesh]
          -- (a pad of its own - a race pedal box's: its middle; else the far end of the pedal, a little back)
          local isPad = sp.mesh:lower():find('pad', 1, true) ~= nil and okC and C and C[sp.mesh]
          if isPad then e = C[sp.mesh] end
          if e and sp.axis then
            local r = e - sp.axis * e:dot(sp.axis)                       -- (square to its hinge: the arm out to the pad)
            local l = r:length()
            if l > PEDAL_PAD_MIN and l < PEDAL_PAD_MAX then sp.padModel = isPad and r or r * ((l - PEDAL_PAD_IN) / l) end
          end
        end
      end
    end
    -- (a pedal made of several moving parts - a race pedal box: its arm, its pad, rods and links: its pad if it has
    -- one, else its parts that reach out to a pad - not a rod that turns its own way)
    for func, list in pairs(found) do
      local pads, reach = {}, {}
      for _, sp in ipairs(list) do
        if sp.padModel then reach[#reach + 1] = sp; if sp.mesh:lower():find('pad', 1, true) then pads[#pads + 1] = sp end end
      end
      if #pads > 0 then found[func] = pads elseif #reach > 0 then found[func] = reach end
    end
  end
  state.pedalCandidates = found
  -- handbrake lever prop (func parkingbrake..., or a mesh named like one), nearest to the driver
  state.hbCandidates, state.hbProp, state.hbStatus = {}, nil, 'not found (using a guessed spot)'
  state.hbGripLocal = nil                                            -- (the last car's grip: worked out again for this one)
  for _, prop in pairs(vdata.props or {}) do
    if type(prop) == 'table' and prop.pid and not prop.disabled and type(prop.mesh) == 'string' then
      local f = tostring(prop.func or ''):lower()
      local m = prop.mesh:lower()
      local isFunc = f == 'parkingbrake' or f == 'parkingbrake_input' or f == 'handbrake'
      local isMesh = (m:find('handbrake') or m:find('parkingbrake') or m:find('ebrake') or m:find('e_brake'))
                     and not (m:find('light') or m:find('lamp') or m:find('indicator') or m:find('switch') or m:find('button'))
      if (isFunc or isMesh) and prop.mesh ~= 'SPOTLIGHT' and prop.mesh ~= 'POINTLIGHT' then
        local r = prop.rotation or {}
        -- (degrees: the game's loading turned the jbeam's degrees into radians - read as degrees, every lever's
        -- swing of tens of degrees came out under 3, a 'knob', its grip put on its pivot: the hand never rode it)
        local rotMag = math.deg(math.sqrt((r.x or 0) ^ 2 + (r.y or 0) ^ 2 + (r.z or 0) ^ 2))
        local tr = prop.translation or {}
        local trMag = math.sqrt((tr.x or 0) ^ 2 + (tr.y or 0) ^ 2 + (tr.z or 0) ^ 2)
        local ml = m
        -- the lever is the part that swings the most (rods / linkages barely move)
        local score = rotMag + (isFunc and 2 or 0) + (isMesh and 1 or 0) + (ml:find('lever') and 10 or 0) + (ml:find('knob') and 4 or 0)
        if rotMag < 3 and trMag > 0.001 and not ml:find('switch') and not ml:find('knob') then score = score - 20 end   -- sliding rod
        local drift = (ml:find('hb_lever') or ml:find('hydro') or ml:find('drift') or ml:find('vertical')) and true or false
        local axis = rotMag > 1e-6 and vec3(r.x or 0, r.y or 0, r.z or 0):normalized() or nil
        table.insert(state.hbCandidates, { pid = prop.pid, mesh = prop.mesh, score = score, rotMag = rotMag, drift = drift, axis = axis,
          mult = tonumber(prop.multiplier) or 1, lo = tonumber(prop.min), hi = tonumber(prop.max), off = tonumber(prop.offset) or 0 })
      end
    end
  end
  state.hb = { w = 0, onT = 0, offT = 99, fullT = 0, parked = false }
  state.hbFoot, state.hbFootUp, state.hbFootPress = nil, nil, nil       -- (a foot-operated parking brake - 05_body)
  local camId, rhd = core_camera.getDriverData(veh, darsPlayerCtxId(state.player or 0))
  -- (you in another seat - a taxi's back seat: seated from that seat's own camera, as the driver from the driver's;
  -- no wheel, pedals or levers for him there - 08_frame passengerHands, 05_body buildLegs)
  state.passenger, state.passengerCam = nil, nil
  if not state.isAI and passengerSeatOf then
    local ps, pcn = passengerSeatOf(state.vid, state.player or 0)
    local node, name
    if ps then node, name = passengerCamOf(state.vid, ps, pcn, state.player or 0) end
    if node then
      camId, rhd = node, false
      state.passenger, state.passengerCam = ps, name
    elseif darsIsDarsSeat and darsIsDarsSeat(ps) then
      state.passenger = ps                                           -- (made up / configured / carried: no camera of its own - 45_seats, 08_frame)
    end
    state.seatKey = state.passenger or ''
  end
  state.noDriver, state.camFromWheel = false, false
  -- (a DARS seat in a vehicle with no driver camera: still seated from the seat's own place in the frame)
  if not camId and state.passenger and darsIsDarsSeat and darsIsDarsSeat(state.passenger) then
    local eyeL = darsSeatEyeLocal and darsSeatEyeLocal(state.vid, state.passenger, state.player or 0)
    local rn0 = vdata.refNodes and vdata.refNodes[0]
    if eyeL and rn0 then
      state.refId, state.leftId, state.backId, state.camId, state.rhd = rn0.ref, rn0.left, rn0.back, rn0.ref, false
      state.camLocal, state.passengerCam, state.ok = vec3(eyeL.x, eyeL.y, eyeL.z), nil, true
      state.steerProps, state.propIdx, state.hbCandidates, state.hb = {}, nil, {}, nil
      state.knobNode, state.knobProp, state.splitNode, state.barCand = nil, nil, nil, nil
      state.pedalCandidates, state.barFloor, state.neutralSh = {}, false, nil
      requestSender(veh)
      log('I', logTag, 'Set up ' .. tostring(state.model) .. ': you as a passenger (seat ' .. tostring(state.passenger) .. ')')
      return
    end
  end
  if not camId then
    if #state.steerProps > 0 then
      -- no driver camera (simplified traffic cars...): seat the driver behind the steering wheel
      state.refId, state.leftId, state.backId, state.camId, state.rhd = rn.ref, rn.left, rn.back, nil, false
      state.camLocal, state.camFromWheel, state.ok = nil, true, true
      requestSender(veh)
      state.refreshQueue = { state.time + 0.6, state.time + 2.0 }
      log('I', logTag, 'Set up arms for ' .. tostring(state.model) .. ' (no driver camera: seated from the steering wheel)')
      return
    end
    state.noDriver = true
    log('I', logTag, 'Vehicle ' .. tostring(state.model) .. ' has no driver camera or steering wheel; no driver for it')
    return
  end
  state.refId, state.leftId, state.backId, state.camId, state.rhd = rn.ref, rn.left, rn.back, camId, rhd and true or false

  local iRef  = toV(veh:getInitialNodePosition(rn.ref))
  local iLeft = toV(veh:getInitialNodePosition(rn.left))
  local iBack = toV(veh:getInitialNodePosition(rn.back))
  local iCam  = toV(veh:getInitialNodePosition(camId))
  local L, B, U = basisFrom(iRef, iLeft, iBack)
  local d = iCam - iRef
  state.camLocal = vec3(d:dot(L), d:dot(B), d:dot(U))
  if state.passenger and darsSeatEyeLocal then
    local eyeL = darsSeatEyeLocal(state.vid, state.passenger, state.player or 0)
    if eyeL then state.camLocal = vec3(eyeL.x, eyeL.y, eyeL.z) end   -- (any DARS seat: 45_seats)
  end
  -- (a throttle and brake up on a handlebar's grips, not pedals down by the floor - 36_handlebar)
  if barDetect then
    local okB, eB = pcall(barDetect, veh, vdata, iRef, L, B, U, iCam)
    if not okB then log('W', logTag, 'Handlebar check failed: ' .. tostring(eB)); state.barCand = nil end
  end
  if state.passenger then
    -- (a passenger: nothing of the driver's to reach for - the car's own wheel, pedals, levers and switches left alone)
    state.steerProps, state.propIdx, state.hbCandidates, state.hb = {}, nil, {}, nil
    state.knobNode, state.knobProp, state.splitNode, state.barCand = nil, nil, nil, nil
    state.pedalCandidates, state.barFloor, state.neutralSh = {}, false, nil
    state.ok = true
    requestSender(veh)
    state.refreshQueue = { state.time + 0.6, state.time + 2.0 }
    log('I', logTag, 'Set up ' .. tostring(state.model) .. ': you as a passenger (seat ' .. tostring(state.passenger) .. ')')
    return
  end
  state.ok = true
  -- (every control's place in the car: taken a moment after this, the car still - 08_frame, 06_reach triggerCacheWarm)
  state.trigWarmAt = state.time + TRIG_WARM_AFTER
  state.hbFootAt = state.time + HB_FOOT_AFTER                       -- (a foot parking brake or a lever: told once the car's settled - 05_body)
  requestSender(veh)
  -- after a car loads, hide + show the driver a few times (what toggling "Show driver" does,
  -- which is what makes freshly loaded pieces appear)
  state.refreshQueue = { state.time + 0.6, state.time + 2.0 }
  log('I', logTag, 'Set up arms for ' .. tostring(state.model) .. (state.rhd and ' (right-hand drive)' or ''))
end

-- the hide-and-show after a car's pieces load (how freshly loaded pieces come up): how long each is hidden,
-- and refreshes asked for this close together done as one. Was 0.2 s, three to five times after getting in:
-- seen as the driver blinking in and out
REFRESH_HIDE = 0.05
REFRESH_MERGE = 0.8
function readSeatOffset()
  -- (the game's own driver-camera seat adjustment: not followed any more - the seat is ours, 31_seatmove)
  if true then state.seat = vec3(0, 0, 0); return end
  local s = settings.getValue('cameraDriverVehicleConfigs')
  if type(s) ~= 'string' then state.seat = vec3(0, 0, 0); return end
  local okDecode, t = pcall(jsonDecode, (s:gsub("'", '"')))
  local c = okDecode and type(t) == 'table' and t[state.model]
  if type(c) == 'table' then
    state.seat = vec3(0, tonumber(c[2]) or 0, tonumber(c[3]) or 0)
  else
    state.seat = vec3(0, 0, 0)
  end
end

-- cylArgs: defined further on (5 = (a,b,r,col,useZ), 4 = (a,b,r,col), false = fall back to lines)
function cylinder(a, b, r, col)
  if cylArgs == nil then
    if pcall(function() debugDrawer:drawCylinder(a, b, r, col, true) end) then cylArgs = 5; return end
    if pcall(function() debugDrawer:drawCylinder(a, b, r, col) end) then cylArgs = 4; return end
    cylArgs = false
    log('W', logTag, 'debugDrawer:drawCylinder unavailable, falling back to lines')
  end
  if cylArgs == 5 then debugDrawer:drawCylinder(a, b, r, col, true)
  elseif cylArgs == 4 then debugDrawer:drawCylinder(a, b, r, col)
  else debugDrawer:drawLineInstance(a, b, max(2, r * 120), col) end
end

function sphere(p, r, col)
  if cylArgs == false then return end
  debugDrawer:drawSphere(p, r, col, true)
end

function colorOf(t) return ColorF(t[1] or 0, t[2] or 0, t[3] or 0, t[4] or 1) end

-- 0.40's seat occupants: the game's own person in the driver's seat (its body and head meshes) - hidden while
-- ours sits there, every frame (the game shows them again on a camera change, a reset...). Found once per car:
-- the driver's seat, its occupant part, that part's meshes
HB_LOG = false                            -- (the handbrake: each pull's first moments to the log)
HB_VIS_RATE = 7                          -- (the handbrake lever as shown, his hand on it: moved to where it is this fast - full travel in 1/7 s)
HB_KNOB_PRESS_T = 0.5                    -- (s: a parking-brake knob / switch pressed this long, then let go)
OCC_MESH_KINDS = { character_torso = true, character_head = true }
OCC_VIEW_BITS = 8                        -- (the game hides its occupant's head per player view: bits 0 .. 7)
-- THE SHIFT HAND'S FIT ON A MEASURED KNOB: shifterSide / Fwd / Up are from the knob now. A car's fit saved before
-- (from the node / pivot the hand used to go to) is carried over so the hand stays where you put it; the old
-- built-in default (OLD_SHIFT_FIT - made for one car, 20 cm off the knob on the rest) and nothing set: on the knob
OLD_SHIFT_FIT = { side = -0.098, fwd = 0.2, up = -0.11 }
function shifterFit(c)
  local s, f, u = c.shifterSide or 0, c.shifterFwd or 0, c.shifterUp or 0
  if math.abs(s) + math.abs(f) + math.abs(u) < 1e-6 then return 0, 0, 0 end
  local cb = state.knobCorr
  if cb == nil then
    cb = false
    local base = state.knobRefShift
    if base then
      local O = OLD_SHIFT_FIT
      if math.abs(s - O.side) < 1e-4 and math.abs(f - O.fwd) < 1e-4 and math.abs(u - O.up) < 1e-4 then cb = vec3(-s, f, -u)
      else cb = base end
    end
    state.knobCorr = cb
  end
  if cb then return s + cb.x, f - cb.y, u + cb.z end
  return s, f, u
end
-- THE GEAR LEVER'S KNOB, from its models (setupVehicle). Which of the car's models can be the lever's knob: named
-- for the shifter, not its boot, base, gate, plaque, decal... (KNOB_SKIP)
KNOB_SKIP = { 'boot', 'cover', 'paddle', 'indicator', 'light', 'needle', 'base', 'bracket', 'cabel', 'cable', 'pattern',
  'plaque', 'decal', 'gate', 'housing', 'details', 'padding', 'mount', 'panel', 'display' }
SPLIT_KNOB_LOOSE = 0.35      -- a twin stick's range lever: its knob this near its top node at most (m)
KNOB_GRIP_UP = 0.02                      -- the shift hand this much higher on a knob found from its model (m)
KNOB_PREFER = 0.1           -- a model named for the knob (knob / sphere) taken over the rest of the lever this much nearer (m)
function knobMeshOk(m)
  local ml = tostring(m or ''):lower()
  if not (ml:find('shift', 1, true) or ml:find('gearstick', 1, true) or ml:find('gearlever', 1, true)) then return false end
  for _, w in ipairs(KNOB_SKIP) do if ml:find(w, 1, true) then return false end end
  return true
end
local function knobIsKnob(m) local ml = tostring(m or ''):lower(); return ml:find('knob', 1, true) ~= nil or ml:find('sphere', 1, true) ~= nil end
-- a point of a model (its own frame) put where its part puts it: sized, turned (deg - the game's own order for a
-- part's turn), moved - the flexbody's own "scale" / "rot" / "pos"
function knobXf(fb, k)
  if not (fb and k) then return k end
  local function v3(t, d) if type(t) ~= 'table' then return d, d, d end; return tonumber(t.x) or d, tonumber(t.y) or d, tonumber(t.z) or d end
  local sx, sy, sz = v3(fb.scale, 1)
  local x, y, z = k.x * sx, k.y * sy, k.z * sz
  local rx, ry, rz = v3(fb.rot, 0)
  if rx ~= 0 or ry ~= 0 or rz ~= 0 then
    local cx, sxr, cy, syr, cz, szr = math.cos(math.rad(rx)), math.sin(math.rad(rx)), math.cos(math.rad(ry)), math.sin(math.rad(ry)), math.cos(math.rad(rz)), math.sin(math.rad(rz))
    local x2 = (cy * cz - sxr * syr * szr) * x + (-cx * szr) * y + (syr * cz + sxr * cy * szr) * z
    local y2 = (cy * szr + sxr * syr * cz) * x + (cx * cz) * y + (syr * szr - sxr * cy * cz) * z
    local z2 = (-cx * syr) * x + sxr * y + (cx * cy) * z
    x, y, z = x2, y2, z2
  end
  local px, py, pz = v3(fb.pos, 0)
  return vec3(x + px, y + py, z + pz)
end
-- the lever on its nodes named prefix ('sh_' the gear lever, 'tsh_' a twin stick's range lever): which measured
-- knob is its, and the node carrying it. The knob within KNOB_NODE_MAX of one of its nodes, else on the lever's
-- own line past its top node (a tall truck lever). Never the knob of avoid (the other lever's). Returns node, knob, mesh
function leverKnobFit(vdata, K, prefix, avoid, loose)
  local nodes = {}
  for _, node in pairs(vdata.nodes or {}) do
    if type(node) == 'table' and type(node.name) == 'string' and node.cid and node.pos and node.name:sub(1, #prefix) == prefix then nodes[#nodes + 1] = node end
  end
  if #nodes == 0 then return nil end
  local bestN, bestS, bestK, bestM
  for _, node in ipairs(nodes) do
    local np = vec3(node.pos.x, node.pos.y, node.pos.z)
    for m, k in pairs(K) do
      if m ~= avoid then
        local d = (k - np):length()
        local sc = d - (knobIsKnob(m) and KNOB_PREFER or 0)
        if d < KNOB_NODE_MAX and (not bestS or sc < bestS) then bestN, bestS, bestK, bestM = node, sc, k, m end
      end
    end
  end
  if bestN then return bestN, bestK, bestM end
  -- (a tall lever - a truck's, a bus's: its knob well above its top node (the T-series' 20 cm over sh_l3), past
  -- KNOB_NODE_MAX of any node. The knob on the lever's own line instead: from its lowest node up through its
  -- highest, on past the top, carried by that top node)
  local lo, hi
  for _, node in ipairs(nodes) do
    if not lo or node.pos.z < lo.pos.z then lo = node end
    if not hi or node.pos.z > hi.pos.z then hi = node end
  end
  if not (lo and hi and hi ~= lo) then return nil end
  local a = vec3(lo.pos.x, lo.pos.y, lo.pos.z)
  local b = vec3(hi.pos.x, hi.pos.y, hi.pos.z)
  local ax = b - a
  local len = ax:length()
  if len <= 0.05 then return nil end
  ax = ax * (1 / len)
  for m, k in pairs(K) do
    if m ~= avoid then
      local past = (k - b):dot(ax)                              -- (how far on past the top node, along the lever)
      local off = ((k - a) - ax * (k - a):dot(ax)):length()     -- (how far off the lever's line)
      local sc = off - (knobIsKnob(m) and 0.03 or 0)
      if past > -0.02 and past < KNOB_LINE_PAST and off < KNOB_LINE_OFF and (not bestS or sc < bestS) then bestN, bestS, bestK, bestM = hi, sc, k, m end
    end
  end
  -- (loose: the nearest knob to its top node within that far - a twin stick's range lever, leant back in its model)
  if not bestN and loose then
    local top = hi
    for _, node in ipairs(nodes) do if node.name == prefix .. 'l3' then top = node end end
    local tp = vec3(top.pos.x, top.pos.y, top.pos.z)
    for m, k in pairs(K) do
      if m ~= avoid then
        local d = (k - tp):length()
        if d < loose and (not bestS or d < bestS) then bestN, bestS, bestK, bestM = top, d, k, m end
      end
    end
  end
  return bestN, bestK, bestM
end
KNOB_LINE_PAST = 0.55                    -- (a tall lever's knob: up to this far past its top node along the lever (m))
KNOB_LINE_OFF = 0.07                     -- (and this near the lever's line (m) - not the lever beside it)
KNOB_NODE_MAX = 0.15                     -- (the shifter's measured knob: a node this near it (m) carries it)
PEDAL_PAD_IN = 0.03                      -- (a pedal's pad: this far back from the far end of its model toward its hinge (m))
PEDAL_PAD_MIN, PEDAL_PAD_MAX = 0.06, 0.5 -- (its pad this far from its hinge at least / at most - else the fixed guess)
PEDAL_BALL_OFF = 0.05                    -- (the ball of his foot this far behind a measured pad's middle (m) - the sole on it)
PEDAL_LAT_MIN = 0.03                     -- (a pedal this far (m) or more along its hinge from its pivot: the feet go to the pedal, not the pivot)
OCC_RETRY_T = 1.0                        -- (nothing found yet - the car still loading: looked for again after this (s))
-- the driver's seat the way the game picks it: the seat marked for the driver, else FL / FR by which
-- side the car's driven from (many cars have no seat marked)
local function occDriverSeat(vid, slots)
  for id, slot in pairs(slots or {}) do if slot.defaultPermissionMode == 'driver' then return id end end
  local okD, _, rhd = pcall(function() return core_camera.getDriverDataById(vid) end)
  return (okD and rhd) and 'FR' or 'FL'
end
function occupantMeshes(vid)
  state.occMeshes = state.occMeshes or {}
  local c = state.occMeshes[vid]
  if c and (c.n > 0 or (state.time or 0) - c.t < OCC_RETRY_T) then return c end
  c = { n = 0, t = state.time or 0 }
  state.occMeshes[vid] = c
  local vd = core_vehicle_manager and core_vehicle_manager.getVehicleData(vid)
  local vdata = vd and vd.vdata
  if not vdata then return c end
  local seatId = (not state.isAI and state.passenger) or occDriverSeat(vid, vdata.occupantSlotsById)
  local paths = {}
  for _, ct in pairs(vdata.cargoStorage or {}) do
    if type(ct.groupId) == 'string' and ct.groupId == seatId .. 'Occupant' and ct.partPath then paths[ct.partPath] = true end
  end
  if not next(paths) then return c end
  local seen = {}
  local function add(m)
    if m.partPath and paths[m.partPath] and m.mesh and OCC_MESH_KINDS[m.originalMesh or m.mesh] and not seen[m.mesh] then
      seen[m.mesh] = true; c.n = c.n + 1; c[c.n] = m.mesh
    end
  end
  for _, f in pairs(vdata.flexbodies or {}) do add(f) end
  for _, p in pairs(vdata.props or {}) do add(p) end
  if c.n > 0 and not (state.occLogged and state.occLogged[vid]) then
    state.occLogged = state.occLogged or {}
    state.occLogged[vid] = true
    log('I', logTag, string.format('The game\'s own driver in the %s seat (%s): hidden while ours sits there (%s)', tostring(seatId),
      tostring(state.model), table.concat(c, ', ')))
  end
  return c
end
-- the game's own seated driver (0.40 occupants, when they're switched on) hidden while ours sits there:
-- in every player's view and see-through - the game shows its head in our camera (it counts only its own
-- driver cameras as first person). Every frame: the game puts it back when seats / cameras change
OCC_REHIDE_T = nil                       -- (and once in this long anyway (s) - nil: only on the game's own changes)
OCC_REHIDE_AI_T = 1                      -- (an AI / traffic car's: hidden again this often (s) anyway - the game puts its
                                         -- driver back in a traffic car as it's reset / sent round again, some of that
                                         -- a moment later, and seats a new one in it: theirs showed through ours)
OCC_DIRTY_T = 2                          -- (a car the game has just reset / spawned: hidden again for this long (s), twice a second)
OCC_BURST_T = 0.4                        -- (a camera / seat change: hidden again every frame for this long (s) first)
occGenT = -99                            -- (when the game last changed cameras / seats / settings)
function occBump() occGen = occGen + 1; occGenT = clock or 0 end
occGen = 0                               -- (the game's camera / seat / settings changes counted: every car hides it again - not
                                         -- just the first one to look, as a single flag did)
occDirty = {}                            -- (vid -> when the game reset / spawned that car)
function occupantHide(veh)
  local vid = veh:getId()
  -- (only when it's needed: hiding the meshes every frame made the game redo the car's mesh state each frame -
  -- the vehicle trigger highlights and their names flashed on and off with it)
  state.occHidden = state.occHidden or {}
  state.occHideT = state.occHideT or {}
  state.occGenSeen = state.occGenSeen or {}
  local now = state.time or 0
  local since = now - (state.occHideT[vid] or -99)
  local dT = occDirty[vid]
  local due = not state.occHidden[vid] or state.occGenSeen[vid] ~= occGen
    or (dT and now - dT < OCC_DIRTY_T and since > 0.5)
    -- (the game's own change - a camera / seat switch: it puts its driver back a frame or so later too - every frame for
    -- the first OCC_BURST_T of it (it showed for half a second, then went), then twice a second)
    or (now - (occGenT or -99) < OCC_DIRTY_T and since > ((now - (occGenT or -99) < OCC_BURST_T) and 0 or 0.5))
    or (state.isAI and since > OCC_REHIDE_AI_T)
    or (OCC_REHIDE_T and since > OCC_REHIDE_T)
  if not due then return end
  state.occGenSeen[vid] = occGen
  state.occHideT[vid] = now
  -- (occupants switched off in the game's settings: nothing of the game's in the seat to hide)
  local okS, on = pcall(function() return settings.getValue('enableSeatOccupants', true) end)
  if okS and on == false then state.occHidden[vid] = true; return end
  local list = occupantMeshes(vid)
  if (list.n or #list) == 0 then return end
  for i = 1, list.n or #list do
    local m = list[i]
    for bit = 0, OCC_VIEW_BITS - 1 do pcall(veh.setMeshHiddenInRenderView, veh, m, bit, true) end
    veh:setMeshAlpha(0, m, false)
  end
  state.occHidden = state.occHidden or {}
  state.occHidden[veh:getId()] = true
end
-- ours not shown there any more (the game's own driver camera, the mod off, got out): the game's
-- occupant handed back - the game re-applies its own visibility (as it does on a camera change)
function occupantRestore(veh)
  local vid = veh and veh:getId()
  if not (vid and state.occHidden and state.occHidden[vid]) then return end
  state.occHidden[vid] = nil
  -- (the game's seated figures are never shown while DARS is on - occHideAllTick: nothing handed back)
  if OCC_HIDE_ALL and occAllOn() then return end
  local list = occupantMeshes(vid)
  for i = 1, list.n or #list do
    for bit = 0, OCC_VIEW_BITS - 1 do pcall(veh.setMeshHiddenInRenderView, veh, list[i], bit, false) end
    pcall(veh.setMeshAlpha, veh, 1, list[i], false)                -- (seen again: hiding it set it see-through too)
  end
  if gameplay_seatOccupants and gameplay_seatOccupants.onCameraChanged then
    pcall(gameplay_seatOccupants.onCameraChanged, 0, nil, nil)
  end
  occBump()                                                        -- (and any other car of ours: hidden again)
end

-- the views: ours - "Full-body driver" (core/cameraModes/fullBodyDriver), the driver drawn, the lean, the
-- helmet kept out of the view - and the game's own driver camera, plain vanilla (our driver off in it)
FBD_CAM = 'fullBodyDriver'
function isDriverCam(player)
  local p = player or DARS_CUR_PLAYER or 0
  local name = core_camera and core_camera.getActiveCamName and core_camera.getActiveCamName(p) or ''
  return name == FBD_CAM
end
function isVanillaDriverCam(player)
  local p = player or DARS_CUR_PLAYER or 0
  local name = core_camera and core_camera.getActiveCamName and core_camera.getActiveCamName(p) or ''
  if type(name) ~= 'string' or name == FBD_CAM then return false end
  if name == 'driver' or name:find('driver', 1, true) ~= nil then return true end
  -- (0.40: the driver camera is the driver's seat's occupant camera - "occupant.FL" and the like; another
  -- seat's isn't)
  if name:find('^occupant%.') then
    local okD, dn = pcall(function()
      local vid = be:getPlayerVehicleID(p)
      return core_camera.getDriverCameraNameById and core_camera.getDriverCameraNameById(vid, darsPlayerCtxId(p))
    end)
    if okD and dn then return dn == name end
    return true
  end
  return false
end

function isMirrored()
  if cfg.acMirror == 'on' then return true end
  if cfg.acMirror == 'off' then return false end
  return state.rhd
end

-- finger chains in the baked hand layout (1-based): wrist = 1, then 4 joints per finger
FINGER_START = {2, 6, 10, 14, 18}

function drawHandAC(W, hand, handCol, c)
  local wrist = W(hand[1])
  sphere(wrist, c.handRadius * 0.9, handCol)
  local knuckles = {}
  for fi, s in ipairs(FINGER_START) do
    local j1 = W(hand[s])
    knuckles[fi] = j1
    cylinder(wrist, j1, (fi == 1) and c.handRadius * 0.55 or c.handRadius * 0.6, handCol)   -- palm
  end
  cylinder(knuckles[2], knuckles[5], c.handRadius * 0.55, handCol)                          -- knuckle bar
  if not c.drawFingers then return end
  for fi, s in ipairs(FINGER_START) do
    local r = (fi == 1) and c.fingerRadius * 1.15 or c.fingerRadius
    local prev = knuckles[fi]
    for k = 1, 3 do
      local p = W(hand[s + k])
      cylinder(prev, p, r, handCol)
      sphere(p, r, handCol)
      prev = p
    end
  end
end


-- THE GAME'S OWN SEATED FIGURES, EVERY SEAT OF EVERY CAR: never shown while DARS is on - its drivers are DARS's own; a
-- car DARS gives no driver (parked, too far, over the limit) is simply empty, never the game's figure in its place
OCC_HIDE_ALL = true
OCC_ALL_SWEEP_T = 0.5                    -- (s: the cars looked over this often)
OCC_ALL_AGAIN_T = 3                      -- (s: and each hidden again this often anyway - the game puts them back)
OCC_ALL_NEAR = 80                        -- (m: cars this near the camera hidden again every sweep - a traffic car fading in
                                         -- shows its seated figures again with it, as RLS's taxis do)
local occAll = { at = -99, meshes = {}, gen = {}, t = {}, hidden = {} }
function occAllOn()
  local c = playerCtx and playerCtx.cfg or cfg
  return not (c and c.enabled == false)
end
-- a car's seated figures, all its seats (each seat's occupant part's torso / head)
local function occAllMeshes(veh, vid)
  local c = occAll.meshes[vid]
  if c and (c.n > 0 or (clock or 0) - c.t < OCC_RETRY_T) then return c end
  c = { n = 0, t = clock or 0 }
  occAll.meshes[vid] = c
  local vd = core_vehicle_manager and core_vehicle_manager.getVehicleData(vid)
  local vdata = vd and vd.vdata
  if not vdata then return c end
  -- (every seated figure's mesh in the car: the game's figure meshes wherever they are, and anything in a part that is
  -- an occupant - a seat's occupant part, or a part named for its occupants (an older car's / a taxi's))
  local occParts = {}
  for _, ct in pairs(vdata.cargoStorage or {}) do
    if type(ct) == 'table' and type(ct.groupId) == 'string' and ct.groupId:sub(-8) == 'Occupant' and ct.partPath then occParts[ct.partPath] = true end
  end
  local seen = {}
  local function isOcc(m)
    if OCC_MESH_KINDS[m.originalMesh or m.mesh] then return true end
    local pp = type(m.partPath) == 'string' and m.partPath or ''
    if occParts[pp] then return true end
    local last = pp:match('([^/]+)$') or ''
    return last:lower():find('occupant', 1, true) ~= nil
  end
  local function add(m)
    if type(m) == 'table' and m.mesh and not seen[m.mesh] and isOcc(m) then
      seen[m.mesh] = true; c.n = c.n + 1; c[c.n] = m.mesh
    end
  end
  for _, f in pairs(vdata.flexbodies or {}) do add(f) end
  for _, p in pairs(vdata.props or {}) do add(p) end
  return c
end
local function occAllSet(veh, list, hide)
  for i = 1, list.n or #list do
    for bit = 0, OCC_VIEW_BITS - 1 do pcall(veh.setMeshHiddenInRenderView, veh, list[i], bit, hide) end
    pcall(veh.setMeshAlpha, veh, hide and 0 or 1, list[i], false)
  end
end
-- (cars this near the camera: their figures hidden again every frame, after the career's own painting of them -
-- RLS draws its taxi / job passengers every frame)
OCC_ALL_FRAME_NEAR = 45
local function occHideFrame()
  local okC, cp = pcall(function() return darsCamPos(0) end)
  if not (okC and cp) then return end
  local cam = vec3(cp.x, cp.y, cp.z)
  for vid in pairs(occAll.hidden) do
    local v = scenetree.findObjectById(vid)
    local list = occAll.meshes[vid]
    if v and list and list.n > 0 then
      local okP, vp = pcall(function() return vec3(v:getPositionXYZ()) end)
      if okP and vp and (darsCamNear(vp, OCC_ALL_FRAME_NEAR) or (vp - cam):length() < OCC_ALL_FRAME_NEAR) then
        for i = 1, list.n do pcall(v.setMeshAlpha, v, 0, list[i], false) end
      end
    end
  end
end
function occHideAllTick()
  if not OCC_HIDE_ALL then return end
  local now = clock or 0
  if occAllOn() then pcall(occHideFrame) end
  if now - occAll.at < OCC_ALL_SWEEP_T then return end
  occAll.at = now
  local on = occAllOn()
  local okS, setOn = pcall(function() return settings.getValue('enableSeatOccupants', true) end)
  local live = {}
  local okC, cp = pcall(function() return darsCamPos(0) end)
  local cam = okC and cp and vec3(cp.x, cp.y, cp.z) or nil
  local pid = be and be.getPlayerVehicleID and be:getPlayerVehicleID(0)
  for _, v in ipairs(getAllVehicles and getAllVehicles() or {}) do
    local okI, vid = pcall(function() return v:getId() end)
    local okJ, jb = pcall(function() return v:getJBeamFilename() end)
    if okI and vid and not (okJ and tostring(jb):lower() == 'unicycle') then
      live[vid] = true
      if on and not (okS and setOn == false) then
        local dT = occDirty and occDirty[vid]
        local near = false
        if cam and vid ~= pid then
          local okP, vp = pcall(function() return vec3(v:getPositionXYZ()) end)
          near = okP and vp and (darsCamNear(vp, OCC_ALL_NEAR) or (vp - cam):length() < OCC_ALL_NEAR) or false
        end
        local due = not occAll.hidden[vid] or occAll.gen[vid] ~= occGen or now - (occAll.t[vid] or -99) > OCC_ALL_AGAIN_T
          or (dT and now - dT < OCC_DIRTY_T) or near
        if due then
          local list = occAllMeshes(v, vid)
          if list.n > 0 then occAllSet(v, list, true); occAll.hidden[vid] = true
          else pcall(occAllUnknown, v, vid) end
          occAll.gen[vid], occAll.t[vid] = occGen, now
        end
      elseif occAll.hidden[vid] then
        occAll.hidden[vid] = nil
        occAllSet(v, occAllMeshes(v, vid), false)                -- (DARS off: the game's figures handed back)
      end
    end
  end
  for vid in pairs(occAll.meshes) do
    if not live[vid] then occAll.meshes[vid], occAll.hidden[vid], occAll.gen[vid], occAll.t[vid] = nil, nil, nil, nil end
  end
end
-- (a car the game seats figures in, none of whose meshes are known here: its meshes told in the log once a model -
-- so they can be added to OCC_MESH_KINDS)
local occUnknownTold = {}
function occAllUnknown(v, vid)
  local okJ, model = pcall(function() return v:getJBeamFilename() end)
  model = okJ and tostring(model) or '?'
  if occUnknownTold[model] then return end
  local so = gameplay_seatOccupants
  local okS, seats = pcall(function() return so and so.getSeats and so.getSeats(vid) end)
  local any = false
  for _, st in ipairs(okS and type(seats) == 'table' and seats or {}) do
    if st.occupantType == 'dummy' or st.occupied then any = true end
  end
  if not any then return end
  occUnknownTold[model] = true
  local vd = core_vehicle_manager and core_vehicle_manager.getVehicleData(vid)
  local vdata = vd and vd.vdata
  local names = {}
  for _, m in pairs(vdata and vdata.flexbodies or {}) do
    if type(m) == 'table' and m.mesh then
      local pp = tostring(m.partPath or ''):lower()
      if pp:find('seat') or pp:find('occup') or pp:find('driver') or pp:find('passenger') or pp:find('interior') then
        names[#names + 1] = tostring(m.mesh) .. ' (' .. tostring(m.partPath) .. ')'
      end
    end
  end
  log('W', logTag, 'Seated figures in a ' .. model .. ' not recognised - its seat / cabin meshes: ' .. table.concat(names, ', '):sub(1, 1500))
end
-- the game says someone's in the car's driver's seat (its own figure or a player): a car being driven, parked or not
function driverSeatTaken(vid)
  local so = gameplay_seatOccupants
  local okS, seats = pcall(function() return so and so.getSeats and so.getSeats(vid) end)
  for _, st in ipairs(okS and type(seats) == 'table' and seats or {}) do
    if st.isDriver then return st.occupied == true or st.occupantType == 'dummy' or st.player ~= nil end
  end
  return false
end
