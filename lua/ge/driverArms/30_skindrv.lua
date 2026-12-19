-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part: YOUR DRIVER IN THE CAR AS ONE SKINNED MODEL - nothing cut, the skin bending at every joint.
-- The pose is worked out exactly as before (02_math / 05_body / 26_cardrv carDriverFrames: a frame per bone);
-- here each bone's frame becomes its setting on the skinned character (tools/skin_bake.py:
-- vehicles/common/driverArms/walker_skin/skin.dae - the Y Bot: its body, head and neck as three meshes on one
-- skeleton). The helmet is still the piece it was (04_pieces), on the head bone's frame.
-- CAR_SKIN = false: the old cut pieces again (kept, switched off).
-- AI / traffic drivers: a model each too (a pool of them, 'ai01' ... - as many as the AI tab's "How many cars"),
-- each with its own clothes' materials so each wears his own colours; helmet on or off (the AI tab). Posed when
-- their driver is updated (every few frames further away), carried along with their car in between.
-- You on foot too (WALK_SKIN, 12_walker): his own model, the same way.
-- How (the game's own functions only): the model copied to /temp and compiled,
-- a TSShapeConstructor beside it under its own name (that's what ties the two), a StaticShape of it; each
-- frame the changed bones go on the object as fields, a small script hands them to setNodeTransform, and the
-- model's clip thread is nudged so the game takes them.
local abs, sqrt, rad, sin, cos = math.abs, math.sqrt, math.rad, math.sin, math.cos

CAR_SKIN = true
WALK_SKIN = true                   -- the walking character on foot the same way (12_walker); false: his cut pieces
SKD_SRC = '/vehicles/common/driverArms/walker_skin/skin.dae'
SKD_SRC_DRV = '/vehicles/common/driverArms/walker_skin/skin_drv.dae'   -- (your driver with the exact steering on: his arms its proportions - tools/exact_bake.py)
SKD_RACER = '/vehicles/common/driverArms/walker_skin/racer.dae'          -- (the racer - Character in the walker's parts: tools/racer_bake.py)
SKD_RACER_DRV = '/vehicles/common/driverArms/walker_skin/racer_drv.dae'
SKD_RACER_MATS = '/vehicles/common/driverArms/racer/main.materials.json'
SKD_MATS = '/vehicles/common/driverArms/walker_drv/main.materials.json'   -- (his body: the three paints - 26_cardrv carDriverColors)
SKD_TMP = '/temp/dars_skin_drv/'
SKD_LOG = false
-- (one model each: 'drv' your driver in the car, 'walk' you on foot - a bone's setting goes on to the model's
-- file itself, so two characters can't share one)
local SKI = {}                     -- key -> { obj, ctor, data, poseCs, prev = {}, seen, hidden, mh = {} }
local skFailed = {}
local skdSerial = 0

local function skLog(lvl, s) log(lvl, logTag, 'Skinned character: ' .. s) end

local function skClean(prefix)
  for _, p in ipairs(FS:findFiles(SKD_TMP, prefix .. '*', 0, false, false) or {}) do pcall(function() FS:removeFile(p) end) end
end

local function skDestroy(key)
  local S = SKI[key]
  if not S then return end
  for _, k in ipairs({ 'obj', 'data', 'ctor' }) do
    local o = S[k]
    if o then pcall(function() o:delete() end) end
  end
  SKI[key] = nil
  pcall(skClean, 'dars_' .. tostring(key) .. '_')
end
function skinDrvDestroy() for k in pairs(SKI) do skDestroy(k) end end
-- (debug / tests: the skinned models loaded - hidden, seen, posed when)
function skinDrvDebug()
  local out = {}
  for k, S in pairs(SKI) do
    out[k] = { hidden = S.hidden == true, seen = S.seen == true, src = tostring(S.src or ''):match('[^/]+$'), vid = S.vid,
               posedAt = S.posedAt, tick = S.tick, meshHidden = S.mh and next(S.mh) ~= nil }
  end
  return out
end

-- (the model a key wears: your driver in the car with the exact steering on, the driving model; else the walking one)
-- (multiseat: each player's own character - player 0 wears what was picked in Vehicle Config, players 1..3 get
-- their own Mixamo character from the list - 29_skins)
function darsCharForPlayer(p)
  p = tonumber(p) or 0
  local base = charSelected and charSelected() or 'driver'
  if p == 0 then return base end
  local list = SKD_SKINS
  if not (list and #list > 0) then return base end
  local n = #list
  local start = ((p - 1) * 7 + 3) % n
  for k = 0, n - 1 do
    local s = list[((start + k) % n) + 1]
    if s and s.id ~= base then return s.id end
  end
  return base
end
local function keyPlayer(key)
  local k = tostring(key or '')
  local p = k:match('^drv(%d+)$') or k:match('^walk(%d+)$')
  return tonumber(p) or 0
end
local function keyBase(key)
  local k = tostring(key or '')
  if k == 'walk' or k:match('^walk%d+$') then return 'walk' end
  if k == 'drv' or k:match('^drv%d+$') then return 'drv' end
  return k
end
local function skSrcFor(key)
  local exact = (key == 'drv' or (type(key) == 'string' and key:match('^drv%d+$') ~= nil)) and carExactOn and carExactOn()
  -- (yours only - on foot and in the car; the AI drivers are the driver): the racer, or one of the Mixamo
  -- characters (29_skins)
  if type(key) == 'string' and not key:match('^ai%d%d$') and charSelected then
    local who = darsCharForPlayer(keyPlayer(key))
    if who == 'racer' and FS:fileExists(SKD_RACER) then
      if exact and FS:fileExists(SKD_RACER_DRV) then return SKD_RACER_DRV end
      return SKD_RACER
    end
    local SK = who ~= 'driver' and SKD_SKIN_BY_ID and SKD_SKIN_BY_ID[who]
    if SK and FS:fileExists(SK.dae) then return SK.dae end
  end
  if exact and FS:fileExists(SKD_SRC_DRV) then return SKD_SRC_DRV end
  return SKD_SRC
end
-- (an AI driver's model: its clothes' materials under names of its own - their colours his alone)
local function skAiMaterials(key)
  local okR, all = pcall(jsonReadFile, GEAR_MATS)
  if not (okR and type(all) == 'table') then error('no ' .. tostring(GEAR_MATS)) end
  local out = {}
  for _, base in pairs(DRESS_SETS) do
    local m = all[base]
    if type(m) == 'table' then
      local c = deepcopy and deepcopy(m) or jsonDecode(jsonEncode(m))
      c.name, c.mapTo = base .. '_' .. key, base .. '_' .. key
      out[c.name] = c
    end
  end
  local path = SKD_TMP .. 'darsmat_' .. key .. '.materials.json'
  FS:directoryCreate(SKD_TMP, true)
  if jsonWriteFile(path, out, true) == false then error('could not write ' .. path) end
  if loadJsonMaterialsFile then loadJsonMaterialsFile(path) end
end
local function isAiKey(key) return type(key) == 'string' and key:match('^ai%d%d$') ~= nil end
-- THE MODELS, BUILT ONCE: each key's model (with its source) compiled once and kept in SKD_CACHE - loaded straight
-- from there next time (no reading, rewriting and compiling a 4 MB model in the middle of play: half a second each).
-- Its meshes named its own (the key's and the source's mark in front - "ai01s_dars_skin"): the game keeps every mesh
-- it loads by name, and the same names from another file were checked mesh by mesh and written to the log - hundreds
-- of lines for each AI driver's model. The same model again (a new map, Ctrl+L): the one already built.
SKD_CACHE = '/temp/dars_skin_cache/'
local function srcMark(path)
  if path == SKD_SRC_DRV then return 'e' elseif path == SKD_RACER then return 'r' elseif path == SKD_RACER_DRV then return 'q' end
  local SK = SKD_SKIN_BY_SRC and SKD_SKIN_BY_SRC[path]
  if SK then return SK.code end
  return 's'
end
function skMeshPrefix(key, srcPath) return key .. srcMark(srcPath) .. '_' end
local function skCached(key, srcPath)
  local st = FS.stat and FS:stat(srcPath) or nil
  local stamp = st and (tostring(st.filesize or 0) .. '_' .. tostring(st.modtime or 0)):gsub('[^%w_]', '') or 'x'
  local base = SKD_CACHE .. key .. srcMark(srcPath) .. '_' .. stamp
  if FS:fileExists(base .. '_c.cdae') then return base .. '_c.cdae' end
  -- (not built yet: the model's text - its meshes renamed, an AI driver's clothes' materials his own - compiled)
  local src = readFile(srcPath)
  if not src then error('no ' .. srcPath) end
  local meshes = {}
  for g in src:gmatch('<geometry id="([%w_]+)%-mesh"') do meshes[g] = true end
  local mats = {}
  if isAiKey(key) then for _, b in pairs(DRESS_SETS) do mats[b] = b .. '_' .. key end end
  local pre = skMeshPrefix(key, srcPath)
  src = src:gsub('([\"#])([%w_]+)([\"%-])', function(a, n, b)
    if meshes[n] then return a .. pre .. n .. b end
    if mats[n] then return a .. mats[n] .. b end
  end)
  FS:directoryCreate(SKD_CACHE, true)
  for _, f in ipairs(FS:findFiles(SKD_CACHE, key .. srcMark(srcPath) .. '_*', 0, false, false) or {}) do pcall(function() FS:removeFile(f) end) end
  if writeFile(base .. '.dae', src) == false then error('could not write ' .. base .. '.dae') end
  src = nil
  if compileCollada then
    local okC, r = pcall(compileCollada, base .. '.dae', base .. '_c.cdae', '', false)
    if okC and r == 0 and FS:fileExists(base .. '_c.cdae') then return base .. '_c.cdae' end
    skLog('W', 'compileCollada: ' .. tostring(r) .. ' - loading the .dae as it is')
  end
  return base .. '.dae'
end
local function skCreate(key)
  local srcPath = skSrcFor(key)
  local asset = skCached(key, srcPath)
  FS:directoryCreate(SKD_TMP, true)
  skClean('dars_' .. tostring(key) .. '_')
  skdSerial = skdSerial + 1
  local tag = 'dars_' .. tostring(key) .. '_' .. os.time() .. '_' .. skdSerial
  local stem = SKD_TMP .. tag
  if loadJsonMaterialsFile then pcall(loadJsonMaterialsFile, SKD_MATS) end
  if loadJsonMaterialsFile then pcall(loadJsonMaterialsFile, '/vehicles/common/driverArms/pistol/main.materials.json') end   -- (the pistol in his hand - 34_pistol)
  if gearMaterials then pcall(gearMaterials) end                    -- (shoes, caps - 27_gear)
  if isAiKey(key) then skAiMaterials(key) end
  if srcPath == SKD_RACER or srcPath == SKD_RACER_DRV then pcall(loadJsonMaterialsFile, SKD_RACER_MATS) end
  local SK_ = SKD_SKIN_BY_SRC and SKD_SKIN_BY_SRC[srcPath]
  if SK_ and loadJsonMaterialsFile then pcall(loadJsonMaterialsFile, SK_.mats) end
  local meshPre_ = SK_ and (SK_.id .. '_') or ''
  local ctorName, dataName, objName = tag .. 'Ctor', tag .. 'Data', tag .. 'Obj'
  local ctorCs = asset:gsub('%.c?dae$', '') .. '.cs'
  -- (its bounds made big enough for any pose - the game culls a model by the bounds it had when loaded: his arms out
  -- ahead with the gun, first person, sat outside them and the whole of him vanished now and then)
  if writeFile(ctorCs, 'function ' .. ctorName .. '::onLoad(%this) { %this.setSequenceCyclic("dars_pose", false); %this.setBounds("-1.6 -1.6 -0.6 1.6 1.6 2.6"); }\n'
      .. 'singleton TSShapeConstructor(' .. ctorName .. ') { baseShape = "' .. asset .. '"; };\n') == false then error('could not write the constructor') end
  TorqueScriptLua.exec(ctorCs)
  local cs = 'function darsSkinPoseFn(%ctor, %obj) {\n'
    .. '  %ok = true;\n'
    .. '  %n = %obj.getFieldValue("darsN", 0);\n'
    .. '  for (%i = 0; %i < %n; %i++) {\n'
    .. '    %ok = %ctor.setNodeTransform(%obj.getFieldValue("darsB" @ %i, 0), %obj.getFieldValue("darsP" @ %i, 0), false) && %ok;\n'
    .. '  }\n'
    .. '  %obj.setFieldValue("darsOk", %ok, 0);\n'
    .. '}\n'
    .. 'datablock StaticShapeData(' .. dataName .. ') { shapeFile = "' .. asset .. '"; };\n'
    .. 'new StaticShape(' .. objName .. ') { dataBlock = ' .. dataName .. '; position = "0 0 -10000"; scale = "1 1 1"; };\n'
  if writeFile(stem .. '_actor.cs', cs) == false then error('could not write the script') end
  TorqueScriptLua.exec(stem .. '_actor.cs')
  local obj, ctor, data = scenetree.findObject(objName), scenetree.findObject(ctorName), scenetree.findObject(dataName)
  if not (obj and ctor) then error('the model did not load') end
  local poseCs = stem .. '_pose.cs'
  writeFile(poseCs, 'darsSkinPoseFn(' .. ctorName .. ', ' .. objName .. ');')
  obj.canSave = false
  if scenetree.MissionGroup then pcall(function() scenetree.MissionGroup:add(obj.obj) end) end
  pcall(function() obj:playThread(0, 'dars_pose') end)
  pcall(function() obj:setThreadTimeScale(0, 0) end)
  obj:setHidden(true)
  SKI[key] = { obj = obj, ctor = ctor, data = data, poseCs = poseCs, prev = {}, prevIn = {}, tick = 0, hidden = true, mh = {}, src = srcPath, mp = skMeshPrefix(key, srcPath), meshPre = meshPre_ }
  skLog('I', key .. ': loaded ' .. asset .. ' (' .. srcPath .. ')')
  -- (his colours - the paints - and his gear's, on the materials just read)
  if carDriverColorsSoon then pcall(carDriverColorsSoon, 'the skinned character loaded') end
  if gearColors then pcall(gearColors, 'the skinned character loaded') end
end

local function playerVid(p)
  local okP, pv = pcall(function() return be:getPlayerVehicleID(tonumber(p) or 0) end)
  return okP and pv or nil
end
-- the player this context belongs to (set by 10_drivers; 0 for the single player / older callers)
local function ctxPlayer() return (state and state.player) or 0 end
-- the skinned driver for this car? (your car only, the pieces' switch on, nothing gone wrong)
function skinDrvWanted()
  if not CAR_SKIN or not cfg.useMeshes then return false end
  if state.isAI then return skinAiWanted(state.vid) end
  local p = ctxPlayer()
  if skFailed[darsDrvKey(p)] then return false end
  return playerVid(p) == state.vid
end
-- the skinned walking character? (any player on foot - his own model)
function skinWalkWanted(vid, p)
  local pl = p or (walkers and walkers[vid] and walkers[vid].player) or darsWalkerPlayer(vid) or 0
  if not WALK_SKIN or skFailed[darsWalkKey(pl)] then return false end
  if p then return darsWalkerPlayer(vid) ~= nil end
  return playerVid(pl) == vid
end

local function skHide(key)
  local S = SKI[key]
  if S and not S.hidden then pcall(function() S.obj:setHidden(true) end); S.hidden = true end
end
function skinDrvHide()
  if state and state.isAI then
    local k = skinAiKey(state.vid)
    if k then skHide(k) end
    return
  end
  skHide(darsDrvKey(ctxPlayer()))
end
-- (what the walking character's doing - 34_pistol's check)
function skinWalkState(p)
  local key = darsWalkKey(p or ctxPlayer())
  local S = SKI[key]
  local oh
  if S and S.obj then pcall(function() oh = S.obj:isHidden() end) end
  return { hidden = S and S.hidden or nil, failed = skFailed[key] or false, objHidden = oh, exists = S ~= nil, key = key }
end
function skinWalkHide(p) skHide(darsWalkKey(p or ctxPlayer())) end

-- (each frame, GE onUpdate: a model not posed since the last check - its car gone, out of it, back in a car:
-- hidden)
-- (not after one frame missed: the game now and then runs its update twice between two of the frames that pose
-- him - first person with the pistol out he blinked away, the muzzle flash left hanging)
SKD_MISS_FRAMES = 4
function skinDrvTick()
  for key, S in pairs(SKI) do
    if S.seen then S.miss = 0 else S.miss = (S.miss or 0) + 1 end
    if S.miss >= SKD_MISS_FRAMES and not S.hidden then
      skHide(key)
      if SKD_LOG then skLog('I', key .. ': hidden - not posed for ' .. S.miss .. ' frames') end
    end
    S.seen = false
  end
end

local function setMesh(S, name, show)
  if S.mh[name] == show then return end
  S.mh[name] = show
  -- (a Mixamo character's model has its own mesh names - <id>_dars_skin, 29_skins / skinMetaGet meshPrefix)
  pcall(function() S.obj:setMeshHidden((S.mp or '') .. (S.meshPre or '') .. name, not show) end)
end

-- a bone's setting from its frame and its parent's: "x y z  ax ay az angle" (angle in radians), in the
-- parent's frame and the model's own size
local function txfmGame(fr, pf, d, s)
  local px, py, pz = pf.x, pf.y, pf.z
  local m = MatrixF(true)
  m:setColumn(0, vec3(px:dot(fr.x), py:dot(fr.x), pz:dot(fr.x)))
  m:setColumn(1, vec3(px:dot(fr.y), py:dot(fr.y), pz:dot(fr.y)))
  m:setColumn(2, vec3(px:dot(fr.z), py:dot(fr.z), pz:dot(fr.z)))
  local r = quat(m:toQuatF()):toTorqueQuat()
  local ax = vec3(r.x, r.y, r.z)
  if ax:length() < 1e-6 then ax = vec3(0, 0, 1) end
  return string.format('%.5f %.5f %.5f %.5f %.5f %.5f %.6f', px:dot(d) / s, py:dot(d) / s, pz:dot(d) / s, ax.x, ax.y, ax.z, rad(r.w))
end
-- (the same in plain numbers - no matrix, no quaternion objects: a bone's worth of garbage each, every bone every
-- frame. Which way round the game's own takes the turn is checked against it on the first bones posed (either
-- way round), and its own kept if neither matches)
local TXF = { n = 0, ok = { 0, 0 }, mode = nil }
SKIN_TXF_CHECK = 40                      -- (bones compared before the plain one's trusted)
local function txfmNums(fr, pf, d, s, conj)
  local px, py, pz = pf.x, pf.y, pf.z
  local m00, m10, m20 = px:dot(fr.x), py:dot(fr.x), pz:dot(fr.x)
  local m01, m11, m21 = px:dot(fr.y), py:dot(fr.y), pz:dot(fr.y)
  local m02, m12, m22 = px:dot(fr.z), py:dot(fr.z), pz:dot(fr.z)
  local tr = m00 + m11 + m22
  local qw, qx, qy, qz
  if tr > 0 then
    local t = sqrt(tr + 1) * 2
    qw, qx, qy, qz = 0.25 * t, (m21 - m12) / t, (m02 - m20) / t, (m10 - m01) / t
  elseif m00 > m11 and m00 > m22 then
    local t = sqrt(1 + m00 - m11 - m22) * 2
    qw, qx, qy, qz = (m21 - m12) / t, 0.25 * t, (m01 + m10) / t, (m02 + m20) / t
  elseif m11 > m22 then
    local t = sqrt(1 + m11 - m00 - m22) * 2
    qw, qx, qy, qz = (m02 - m20) / t, (m01 + m10) / t, 0.25 * t, (m12 + m21) / t
  else
    local t = sqrt(1 + m22 - m00 - m11) * 2
    qw, qx, qy, qz = (m10 - m01) / t, (m02 + m20) / t, (m12 + m21) / t, 0.25 * t
  end
  local l = sqrt(qw * qw + qx * qx + qy * qy + qz * qz)
  qw, qx, qy, qz = qw / l, qx / l, qy / l, qz / l
  if conj then qx, qy, qz = -qx, -qy, -qz end
  local sh = sqrt(qx * qx + qy * qy + qz * qz)
  local ang = 2 * math.acos(math.max(-1, math.min(1, qw)))
  local ax, ay, az = 0, 0, 1
  if sh >= 1e-6 then ax, ay, az = qx / sh, qy / sh, qz / sh end
  return px:dot(d) / s, py:dot(d) / s, pz:dot(d) / s, ax, ay, az, ang
end
local function fmtT(a, b, c, x, y, z, w) return string.format('%.5f %.5f %.5f %.5f %.5f %.5f %.6f', a, b, c, x, y, z, w) end
-- (two axis-angle turns the same turn? either sign of the quaternion)
local function sameTurn(x1, y1, z1, a1, x2, y2, z2, a2)
  local s1, s2 = sin(a1 / 2), sin(a2 / 2)
  local w1, w2 = cos(a1 / 2), cos(a2 / 2)
  local dt = w1 * w2 + (x1 * s1) * (x2 * s2) + (y1 * s1) * (y2 * s2) + (z1 * s1) * (z2 * s2)
  return abs(abs(dt) - 1) < 1e-4
end
local function txfm(fr, pf, d, s)
  if TXF.mode then return fmtT(txfmNums(fr, pf, d, s, TXF.mode == 2)) end
  local t = txfmGame(fr, pf, d, s)
  if TXF.mode == false then return t end
  -- (checking: the game's against the plain one, both ways round)
  local g = {}
  for v in t:gmatch('%S+') do g[#g + 1] = tonumber(v) end
  for k = 1, 2 do
    local a, b, c, x, y, z, w = txfmNums(fr, pf, d, s, k == 2)
    if abs(a - g[1]) < 1e-4 and abs(b - g[2]) < 1e-4 and abs(c - g[3]) < 1e-4 and sameTurn(x, y, z, w, g[4], g[5], g[6], g[7]) then
      TXF.ok[k] = TXF.ok[k] + 1
    end
  end
  TXF.n = TXF.n + 1
  -- (decided once one way round has matched every bone and the other hasn't - turned bones, not ones at rest that
  -- both match; or given up after many)
  if TXF.n >= SKIN_TXF_CHECK then
    local a1, a2 = TXF.ok[1] == TXF.n, TXF.ok[2] == TXF.n
    if a1 and not a2 then TXF.mode = 1 elseif a2 and not a1 then TXF.mode = 2
    elseif not (a1 or a2) or TXF.n > 2000 then TXF.mode = false end
    if TXF.mode == false then skLog('W', 'the bones\' settings in plain numbers did not match the game\'s own - the game\'s kept') end
  end
  return t
end
-- his gear's meshes in the model (tools/skin_bake.py), per set (27_gear: gear.json); what each covers
SKIN_GEAR_MESH = { shoes = 'dars_gear_shoes', cap = 'dars_gear_cap', capback = 'dars_gear_capback',
                   shirt = 'dars_attire_shirt', shorts = 'dars_attire_shorts' }
SKIN_GEAR_HIDES = { shoes = 'dars_skin_feet' }
SKIN_OVERLAID = { 'dars_skin', 'dars_skin_neck', 'dars_skin_hands', 'dars_gear_shoes', 'dars_gear_helmet' }
-- (the model's own notes - skin.json, written by its bake: which character, what he always wears (Remy: his body is
-- only there where his clothes don't cover it - shirt, shorts and shoes always on), a body cut for the clothes or not)
local skinMetas = {}
-- (key: the model's notes - each Mixamo character's own (<id>.json beside its model), the racer's own (racer.json),
-- else skin.json)
function skinMetaGet(key)
  local S = key and SKI[key]
  local file
  if S then
    local SK = SKD_SKIN_BY_SRC and SKD_SKIN_BY_SRC[S.src]
    if SK then file = SK.meta
    elseif S.src == SKD_RACER or S.src == SKD_RACER_DRV then file = DATA_DIR .. 'walker/racer.json' end
  end
  file = file or DATA_DIR .. 'walker/skin.json'
  local skinMeta = skinMetas[file]
  if skinMeta == nil then
    local okR, d = pcall(jsonReadFile, file)
    skinMeta = (okR and type(d) == 'table') and d or false
    if skinMeta then
      skinMeta.always = {}
      for _, s in ipairs(skinMeta.clothesAlways or {}) do skinMeta.always[s] = true end
      skinMeta.hasDressed = type(skinMeta.meshes) == 'table' and skinMeta.meshes.dars_skin_dressed ~= nil
    end
    skinMetas[file] = skinMeta
  end
  return skinMeta or nil
end
-- (his body cut for the clothes - dars_skin_dressed, made by hand: in place of his whole body only while he
-- wears both the shirt and the shorts; one of them, or neither: his whole body)
SKIN_GEAR_HEAD = { cap = true, capback = true }      -- (on the head: off with it - the driver camera, first person, the helmet)
local ROOT = { o = vec3(0, 0, 0), x = vec3(1, 0, 0), y = vec3(0, 1, 0), z = vec3(0, 0, 1) }
SKIN_ORIGIN_HIPS = true            -- (the model placed at his hips - see skinPose)
FINGER_BONE = {}                         -- (bone name -> a finger's or not)
SKIN_SAME = 2e-5                         -- (a bone's frame against its parent's changed less than this: left as it is)

-- HIS WRISTS (tools/skin_wrist.py: the model's wrist joints an inch further down toward his hands than the walking
-- skeleton's - its own rig had them up his forearms): the hand kept exactly where the arms' work put it (the grips,
-- the magazine in it); the model's forearm turned at the elbow to reach the hand's own new wrist (the point an inch
-- down from the old one, on the hand), and the hand turned about there, where it was put. Before: the forearm left as it was and the
-- hand hung off its end - with the wrist bent the hand sat a centimetre or two off where it was put
local wristKids = {}
local function rotAbout(v, ax, c, s_)                -- (v turned round the unit axis ax: cos / sin of the angle)
  return v * c + ax:cross(v) * s_ + ax * (ax:dot(v) * (1 - c))
end
local function wristFrames(key, F, s, Bd, xb)
  local meta = skinMetaGet(key)
  local sh = meta and type(meta.wristShift) == 'table' and tonumber(meta.wristShift[isAiKey(key) and 'drv' or keyBase(key)]) or 0
  if sh == 0 then return F end
  local F2 = setmetatable({}, { __index = F })
  for _, sd in ipairs({ 'Right', 'Left' }) do
    local hn, fn, tn = sd .. 'Hand', sd .. 'ForeArm', sd .. 'ForeArmTwist'
    local fa, h = F[fn], F[hn]
    if type(fa) == 'table' and type(h) == 'table' and fa.o and h.o and fa.x and h.x then
      -- (the forearm runs along the model's -x on his right, +x on his left, at rest)
      local k = (sd == 'Right' and -1 or 1) * sh * s
      local e = fa.o
      local pStar = h.o + h.x * k                     -- (the new wrist, on the hand where it was put)
      local cur = h.o + fa.x * k - e                  -- (the forearm's end now, the model's own length)
      local want = pStar - e
      local cl, wl = cur:length(), want:length()
      local newPivot = pStar
      if cl > 1e-4 and wl > 1e-4 then
        local cu, wu = cur * (1 / cl), want * (1 / wl)
        local ax = cu:cross(wu)
        local sn = ax:length()
        local cs = cu:dot(wu)
        if sn > 1e-6 then
          ax = ax * (1 / sn)
          F2[fn] = { o = fa.o, x = rotAbout(fa.x, ax, cs, sn), y = rotAbout(fa.y, ax, cs, sn), z = rotAbout(fa.z, ax, cs, sn) }
          local tw = F[tn]
          if type(tw) == 'table' and tw.o and tw.x then
            F2[tn] = { o = e + rotAbout(tw.o - e, ax, cs, sn), x = rotAbout(tw.x, ax, cs, sn), y = rotAbout(tw.y, ax, cs, sn), z = rotAbout(tw.z, ax, cs, sn) }
          end
        end
        -- (the hand right where it was put: its wrist on it - the forearm's end within a few millimetres, the skin
        -- between taking it up)
      end
      F2[hn] = { o = newPivot, x = h.x, y = h.y, z = h.z }
      local delta = newPivot - pStar
      local kids = wristKids[sd]
      if not kids then
        kids = {}
        local iH = Bd.idx and Bd.idx[hn]
        for bi = 1, Bd.n do
          local p = Bd.parent[bi]
          while p and p > 0 and p ~= iH do p = Bd.parent[p] end
          if iH and p == iH then kids[#kids + 1] = Bd.names[bi] end
        end
        for nm, par in pairs(xb or {}) do if par == hn then kids[#kids + 1] = nm end end
        wristKids[sd] = kids
      end
      if delta:length() > 1e-6 then
        for _, nm in ipairs(kids) do
          local f = F[nm]
          if type(f) == 'table' and f.o then F2[nm] = { o = f.o + delta, x = f.x, y = f.y, z = f.z } end
        end
      end
    end
  end
  return F2
end

-- pose a model: F = frames per bone (in the frame ref + L / B / U: x left, y back, z up), s = his size
function skinPose(key, F, ref, L, B, U, s, show)
  -- (the exact steering switched on / off: his other model)
  if SKI[key] and SKI[key].src and SKI[key].src ~= skSrcFor(key) then pcall(skDestroy, key) end
  if not SKI[key] then
    local okC, e = pcall(skCreate, key)
    if not okC then
      skFailed[key] = true; if isAiKey(key) then skFailed.ai = true end
      skLog('E', key .. ': ' .. tostring(e) .. ' - the cut pieces instead')
      pcall(skDestroy, key)
      return false
    end
  end
  local S = SKI[key]
  local Bd = botData and botData()
  if not (Bd and F) then return false end
  s = s or 1
  do
    local meta_w = skinMetaGet(key)
    local xbw = meta_w and (meta_w.extraBones or (meta_w.helmetBone == 'DarsHelmet' and { DarsHelmet = 'Head' }))
    local okW, F2 = pcall(wristFrames, key, F, s, Bd, xbw)
    if okW and F2 then F = F2 end
  end
  local x, y = L:normalized(), B:normalized()
  local z = x:cross(y):normalized()
  y = z:cross(x)
  -- (the model's own place: at his hips, not the car's reference node - the game draws a model only while the box
  -- round its own place is in view, and a truck's reference node is metres behind the cab: from his eyes, looking
  -- ahead, that box was behind the camera and he wasn't drawn at all - the Percheron. His bones set from there)
  local O = vec3(0, 0, 0)
  if SKIN_ORIGIN_HIPS and F.Hips and F.Hips.o then O = vec3(F.Hips.o.x, F.Hips.o.y, F.Hips.o.z) end
  local origin = ref + L * O.x + B * O.y + U * O.z
  local rootF = { o = O, x = ROOT.x, y = ROOT.y, z = ROOT.z }
  local M = MatrixF(true)
  M:setColumn(0, x); M:setColumn(1, y); M:setColumn(2, z); M:setColumn(3, origin)
  S.obj:setTransform(M)
  S.obj:setScale(vec3(s, s, s))
  S.posedAt = frameNo
  if S.vid then
    -- (an AI driver: where he sits in his car - carried along with it in the frames he isn't posed)
    local okB, p, f, u, r = pcall(skaCarBasis, S.vid)
    if okB and p then
      local function lc(w) return vec3(w:dot(f), w:dot(u), w:dot(r)) end
      S.loc = { o = lc(origin - p), x = lc(x), y = lc(y), z = lc(z) }
    else S.loc = nil end
  end
  local n = 0
  -- (an AI driver further off - not the nearest: his fingers left as they are; nobody sees them from there, and they're
  -- half his bones)
  local skipFingers = isAiKey(key) and state and (state.lod or 0) >= 1 and S.fingersSet
  for bi = 1, Bd.n do
    local name = Bd.names[bi]
    local fr = F[name]
    local finger = FINGER_BONE[name]
    if finger == nil then finger = name:match('Hand[TIMRP][a-z]+%d') ~= nil; FINGER_BONE[name] = finger end
    if fr and fr.o and not (skipFingers and finger) then
      local pi_ = Bd.parent[bi]
      local pf = rootF
      if pi_ and pi_ > 0 then pf = F[Bd.names[pi_]] end
      -- (the bone's setting only worked out - a matrix, a turn, a string - when it's changed: its frame against its
      -- parent's in plain numbers first. Most of a driver's bones - legs, back, fingers - hold still between updates,
      -- and the garbage those made fed the collector's pauses)
      local same = false
      if pf and pf.o then
        local c = S.prevIn[name]
        local ax, ay, az = pf.x:dot(fr.x), pf.y:dot(fr.x), pf.z:dot(fr.x)
        local bx, by, bz = pf.x:dot(fr.y), pf.y:dot(fr.y), pf.z:dot(fr.y)
        local ox, oy, oz = fr.o.x - pf.o.x, fr.o.y - pf.o.y, fr.o.z - pf.o.z
        local dx, dy, dz = pf.x.x * ox + pf.x.y * oy + pf.x.z * oz, pf.y.x * ox + pf.y.y * oy + pf.y.z * oz, pf.z.x * ox + pf.z.y * oy + pf.z.z * oz
        if c and abs(c[1] - ax) < SKIN_SAME and abs(c[2] - ay) < SKIN_SAME and abs(c[3] - az) < SKIN_SAME and abs(c[4] - bx) < SKIN_SAME
            and abs(c[5] - by) < SKIN_SAME and abs(c[6] - bz) < SKIN_SAME and abs(c[7] - dx) < SKIN_SAME and abs(c[8] - dy) < SKIN_SAME and abs(c[9] - dz) < SKIN_SAME then
          same = true
        else
          if not c then c = {}; S.prevIn[name] = c end
          c[1], c[2], c[3], c[4], c[5], c[6], c[7], c[8], c[9] = ax, ay, az, bx, by, bz, dx, dy, dz
        end
      end
      local d = (not same and pf and pf.o) and (fr.o - pf.o) or nil
      if d then
        local t = txfm(fr, pf, d, s)
        if S.prev[name] ~= t then
          S.prev[name] = t
          S.obj:setField('darsB' .. n, 0, name)
          S.obj:setField('darsP' .. n, 0, t)
          n = n + 1
        end
      end
    end
  end
  -- (the model's own extra bones - not walking bones: the helmet's, the forearms' twist bones - posed only in a
  -- model that has them, skin.json extraBones { name = parent })
  local meta_ = skinMetaGet(key)
  local xb = meta_ and (meta_.extraBones or (meta_.helmetBone == 'DarsHelmet' and { DarsHelmet = 'Head' }))
  if xb then
    for nm, par in pairs(xb) do
      local fb, pb = F[nm], F[par]
      if type(fb) == 'table' and fb.o and type(pb) == 'table' and pb.o then
        local t = txfm(fb, pb, fb.o - pb.o, s)
        if S.prev[nm] ~= t then
          S.prev[nm] = t
          S.obj:setField('darsB' .. n, 0, nm)
          S.obj:setField('darsP' .. n, 0, t)
          n = n + 1
        end
      end
    end
  end
  S.fingersSet = true
  if n > 0 then
    S.obj:setField('darsN', 0, tostring(n))
    local tE = perfT()
    TorqueScriptLua.exec(S.poseCs)
    perfAdd(isAiKey(key) and 'AI drivers\' models: bones to the game' or 'your model: bones to the game', tE)
    if S.obj:getField('darsOk', 0) ~= '1' then
      skFailed[key] = true; if isAiKey(key) then skFailed.ai = true end
      skLog('E', key .. ': the game would not take his bones - the cut pieces instead')
      pcall(skDestroy, key)
      return false
    end
    S.tick = 1 - S.tick
    pcall(function() S.obj:setThreadPosition(0, S.tick == 0 and 0.25 or 0.75) end)
  end
  -- what he wears (27_gear - Vehicle Config > Parts on the walker): its meshes shown, what it covers hidden
  show = show or {}
  local worn = show.worn or (gearSets and gearSets() or {})
  local meta = skinMetaGet(key)
  if meta and next(meta.always) then
    local w2 = {}
    for k_, v_ in pairs(worn) do w2[k_] = v_ end
    for s_ in pairs(meta.always) do if not w2[s_] then w2[s_] = true end end
    worn = w2
  end
  local hide = {}
  local inModel = meta and type(meta.meshes) == 'table' and meta.meshes or nil
  for set, mesh in pairs(SKIN_GEAR_MESH) do
    local on = worn[set] ~= nil and worn[set] ~= false
    if on and SKIN_GEAR_HEAD[set] then on = show.gearHead == true end
    setMesh(S, mesh, on)
    -- (a Mixamo character has no gear meshes of his own: the set isn't worn - his feet stay his)
    if on and SKIN_GEAR_HIDES[set] and (not inModel or inModel[mesh] ~= nil) then
      hide[SKIN_GEAR_HIDES[set]] = true
    end
  end
  local dressed = worn.shirt ~= nil and worn.shirt ~= false and worn.shorts ~= nil and worn.shorts ~= false
  if not (meta and meta.hasDressed) then dressed = false end       -- (no body cut for the clothes in this model: his own, always)
  setMesh(S, 'dars_skin', not dressed)
  setMesh(S, 'dars_skin_dressed', dressed)
  setMesh(S, 'dars_skin_hands', not hide.dars_skin_hands)
  setMesh(S, 'dars_skin_feet', not hide.dars_skin_feet)
  if meta and meta.helmetBuiltIn then
    setMesh(S, 'dars_gear_helmet', show.helmet == true or show.head == true)   -- (the racer: his helmet always on - wherever his head would show)
  else
    setMesh(S, 'dars_gear_helmet', show.helmet == true)                     -- (the driver's helmet - Wear the helmet)
  end
  -- (the gun - 34_pistol: in his right hand while it's out, this weapon's meshes only; the magazine as the reload
  -- has it. Every weapon is on the same DarsGun bones; the model has them all, one shown)
  local gun = show.gun == true
  local gunMesh = show.gunMesh or 'dars_gun'
  for _, p_ in ipairs(GUN_MESHES or { 'dars_gun' }) do
    local cur = (p_ == gunMesh)
    setMesh(S, p_ .. '_body', gun and cur)
    setMesh(S, p_ .. '_slide', gun and cur)
    setMesh(S, p_ .. '_trigger', gun and cur)
    setMesh(S, p_ .. '_lever', gun and cur)
    setMesh(S, p_ .. '_mag', gun and cur and show.gunMag ~= false)
  end
  setMesh(S, 'dars_skin_head', show.head or false)
  setMesh(S, 'dars_skin_neck', show.neck or false)
  -- (the overlays - what of the clothes isn't coloured by the paint: panels, soles, pads - with their meshes)
  for _, b in ipairs(SKIN_OVERLAID) do setMesh(S, b .. '_ov', S.mh[b] == true) end
  if S.hidden then S.obj:setHidden(false); S.hidden = false end
  S.seen = true
  if not S.said and SKD_LOG then S.said = true; skLog('I', key .. ': posed (' .. n .. ' bones)') end
  return true
end
function skinDrvUpdate(F, ref, L, B, U, show)
  if state and state.isAI then
    local key = skinAiKey(state.vid)
    if not key then return false end
    local hel = aiOpt('aiHelmet') == true
    return skinPose(key, F, ref, L, B, U, CD_SCALE or 1, { head = not hel, neck = true, helmet = hel, worn = SKA_WORN })
  end
  return skinPose(darsDrvKey(ctxPlayer()), F, ref, L, B, U, CD_SCALE or 1, show)
end

-------------------------------------------------------------------------------
-- THE AI / TRAFFIC DRIVERS' MODELS: a pool ('ai01' ...), one to a car while it has a driver; made when first
-- needed (one at a time - each is a model compiled, a moment's work; till then that car's driver is the cut pieces)
-- and kept for the next car. Each wears his own colours (the AI tab: a colour, or Random - each driver his own).
-------------------------------------------------------------------------------
SKA_MAX = 20
SKA_CREATE_GAP = 0.75                    -- a new model at most this often (s)
SKA_WORN = { shirt = true, shorts = true, shoes = true }
local SKA = { slotOf = {}, vidOf = {}, look = {}, lastCreate = -99 }
local function skaKey(slot) return string.format('ai%02d', slot) end
function skinAiKey(vid) local sl = vid and SKA.slotOf[vid]; return sl and skaKey(sl) or nil end
local function skaCap() return math.max(0, math.min(SKA_MAX, math.floor(tonumber(aiOpt('aiMax')) or 6))) end
local DRESS_KEYS = { shirt = 'aiShirt', shorts = 'aiShorts', shoes = 'aiShoes' }
-- (a car's colours: as the AI tab says; Random - picked once for that car, kept while the game runs)
local function skaColour(vid, set)
  local v = aiOpt(DRESS_KEYS[set])
  local C = dressColors and dressColors()
  if type(v) == 'string' and v ~= 'random' then return (C and C.colors[v]) and v or nil end
  local lk = SKA.look[vid]
  if not lk then lk = {}; SKA.look[vid] = lk end
  if not lk[set] then
    local order = dressOrder and dressOrder() or {}
    lk[set] = #order > 0 and order[math.random(#order)] or false
  end
  return lk[set] or nil
end
local function skaDress(slot, vid)
  local key = skaKey(slot)
  for set, base in pairs(DRESS_SETS) do pcall(dressColor, base .. '_' .. key, set, skaColour(vid, set)) end
end
local function skaRelease(vid)
  local sl = SKA.slotOf[vid]
  if not sl then return end
  SKA.slotOf[vid], SKA.vidOf[sl] = nil, nil
  local S = SKI[skaKey(sl)]
  if S then S.vid, S.loc = nil, nil end
  skHide(skaKey(sl))
end
-- this AI car's driver as a model? (a model free for it - or one made now)
function skinAiWanted(vid)
  if not vid then return false end
  local sl = SKA.slotOf[vid]
  if sl and SKI[skaKey(sl)] then return true end
  if sl then skaRelease(vid) end
  local cap = skaCap()
  for i = 1, cap do
    local S = SKI[skaKey(i)]
    if S and not SKA.vidOf[i] then
      SKA.vidOf[i], SKA.slotOf[vid], S.vid, S.loc = vid, i, vid, nil
      skaDress(i, vid)
      return true
    end
  end
  if skFailed.ai then return false end
  local now = os.clock()
  if now - SKA.lastCreate < SKA_CREATE_GAP then return false end
  for i = 1, cap do
    if not SKA.vidOf[i] and not SKI[skaKey(i)] then
      SKA.lastCreate = now
      local okC, e = pcall(skCreate, skaKey(i))
      if not okC then
        skFailed.ai = true
        skLog('E', 'AI drivers: ' .. tostring(e) .. ' - the cut pieces instead')
        pcall(skDestroy, skaKey(i))
        return false
      end
      SKA.vidOf[i], SKA.slotOf[vid], SKI[skaKey(i)].vid = vid, i, vid
      skaDress(i, vid)
      return true
    end
  end
  return false
end
-- (a new map, behind its loading screen: the models made now - yours on foot and in the car, and the AI drivers' as
-- many as the AI tab's "How many cars" - not one by one in the middle of play)
function skinPrebuild()
  if not CAR_SKIN then return end
  local keys = { 'walk', 'drv' }
  -- (multiseat: the other players' models built up front too - not one after another in the middle of play)
  if darsIsMulti and darsIsMulti() then
    for _, p in ipairs(darsPlayers()) do
      if p ~= 0 then keys[#keys + 1] = darsWalkKey(p); keys[#keys + 1] = darsDrvKey(p) end
    end
  end
  if aiOpt('aiDrivers') ~= false then for i = 1, skaCap() do keys[#keys + 1] = skaKey(i) end end
  for _, k in ipairs(keys) do
    if not SKI[k] and not (isAiKey(k) and skFailed.ai) and not skFailed[k] then
      local okC, e = pcall(skCreate, k)
      if not okC then
        skLog('E', k .. ': ' .. tostring(e) .. ' - the cut pieces instead')
        skFailed[k] = true; if isAiKey(k) then skFailed.ai = true end
        pcall(skDestroy, k)
      end
    end
  end
end
-- (where a car is and which way it faces: its position, forward, up, side)
function skaCarBasis(vid)
  local v = scenetree and scenetree.findObjectById and scenetree.findObjectById(vid)
  if not v then return nil end
  local p = vec3(v:getPosition())
  local f = vec3(v:getDirectionVector())
  local u = vec3(v:getDirectionVectorUp())
  if f:length() < 1e-6 or u:length() < 1e-6 then return nil end
  f = f:normalized()
  u = (u - f * u:dot(f)):normalized()
  return p, f, u, f:cross(u)
end
-- each frame (10_drivers, after the drivers): each AI driver's model carried along with his car (not posed this
-- frame), the colours as the AI tab says, models of cars no longer with a driver let go
function skinAiFollow()
  local sig = tostring(aiOpt('aiShirt')) .. tostring(aiOpt('aiShorts')) .. tostring(aiOpt('aiShoes'))
  if sig ~= SKA.sig then
    SKA.sig = sig
    for vid, sl in pairs(SKA.slotOf) do skaDress(sl, vid) end
  end
  if not next(SKA.slotOf) then return end
  local cap = skaCap()
  for vid, sl in pairs(SKA.slotOf) do
    local S = SKI[skaKey(sl)]
    local c = ctxs and ctxs[vid]
    local gone = not (scenetree and scenetree.findObjectById and scenetree.findObjectById(vid))
    if gone or not (S and c and c.shown and c.state and c.state.isAI and c.state.skinOn) or sl > cap then
      skaRelease(vid)
    elseif not S.hidden then
      if S.loc and S.posedAt ~= frameNo then
        local okB, p, f, u, r = pcall(skaCarBasis, vid)
        if okB and p then
          local L_ = S.loc
          local function wd(l) return f * l.x + u * l.y + r * l.z end
          local M_ = MatrixF(true)
          M_:setColumn(0, wd(L_.x)); M_:setColumn(1, wd(L_.y)); M_:setColumn(2, wd(L_.z)); M_:setColumn(3, p + wd(L_.o))
          pcall(function() S.obj:setTransform(M_) end)
        end
      end
      S.seen = true
    end
  end
end

-- (Ctrl+L / the mod unloaded / a new map: the models go)
do
  local prevUnload, prevEnd, prevStart = M.onExtensionUnloaded, M.onClientEndMission, M.onClientStartMission
  M.onExtensionUnloaded = function(...) pcall(skinDrvDestroy); SKA.slotOf, SKA.vidOf = {}, {}; if prevUnload then return prevUnload(...) end end
  M.onClientEndMission = function(...) pcall(skinDrvDestroy); SKA.slotOf, SKA.vidOf = {}, {}; if prevEnd then return prevEnd(...) end end
  M.onClientStartMission = function(...) pcall(skinDrvDestroy); SKA.slotOf, SKA.vidOf = {}, {}; skFailed = {}; if prevStart then return prevStart(...) end end
  local prevPost = M.onClientPostStartMission
  M.onClientPostStartMission = function(...)
    local r = prevPost and { prevPost(...) } or {}
    pcall(skinPrebuild)
    return unpack(r)
  end
end

-- TEMPORARY (motion blur makes the model blurry - looking for a setting on it): from the console,
-- driverArms.skinDump() writes everything the game knows about your driver model (its fields and functions),
-- its datablock, and your car's, to beamng.log between "DARS dump" lines. To be removed once read.
function M.skinDump()
  local S = SKI.drv or SKI.walk
  if not S then for _, s in pairs(SKI) do S = s; break end end
  log('W', logTag, 'DARS dump: start')
  local ids = {}
  if S and S.obj then
    pcall(function() ids[#ids + 1] = { 'the driver model', S.obj:getID() } end)
    pcall(function() ids[#ids + 1] = { 'its datablock', S.data:getID() } end)
    -- (the Lua side's view of the model too)
    pcall(function()
      local f = S.obj:getFields()
      if type(f) == 'table' then
        for k, v in pairs(f) do log('W', logTag, 'DARS dump: model field (Lua) ' .. tostring(k) .. ' = ' .. tostring(type(v) == 'table' and (v.type or v.val or '') or v)) end
      end
    end)
    pcall(function() log('W', logTag, 'DARS dump: model class ' .. tostring(S.obj:getClassName())) end)
  else
    log('W', logTag, 'DARS dump: no driver model loaded yet - get in a car first')
  end
  pcall(function() local v = be:getPlayerVehicle(0); if v then ids[#ids + 1] = { 'your car', v:getID() } end end)
  for _, e in ipairs(ids) do
    log('W', logTag, 'DARS dump: ' .. e[1] .. ' (' .. tostring(e[2]) .. ')')
    local f = SKD_TMP .. 'dars_dump.cs'
    if writeFile(f, tostring(e[2]) .. '.dump();\n') ~= false then pcall(TorqueScriptLua.exec, f) end
  end
  log('W', logTag, 'DARS dump: end')
end
