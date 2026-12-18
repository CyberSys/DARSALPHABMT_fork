-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 27: THE WALKER'S GEAR - shoes, a cap, clothes (the skinned character - 30_skindrv - only). Picked in the game's own Vehicle Config >
-- Parts on the walker (Feet / Head - vehicles/unicycle/driverArms_walker.jbeam): shoes (red / blue /
-- black / grey), a black cap (forwards or backwards). Each is a set of rigid pieces
-- (driverArms_data/walker/gear.json, vehicles/common/driverArms/gear/), one per bone it covers, riding
-- that bone. The bare pieces it covers are hidden.
-- What's picked is kept (settings/DARS/walkerGear.json) for the next walker and worn by your driver
-- in the car too (the AI drivers wear none). The colours: one material a set, its texture swapped.
local M = M
local pairs, ipairs, type, tostring, tonumber, pcall = pairs, ipairs, type, tostring, tonumber, pcall

GEAR_FILE = DATA_DIR .. 'walker/gear.json'
GEAR_MATS = '/vehicles/common/driverArms/gear/main.materials.json'
GEAR_SAVE = SETTINGS_DIR .. 'walkerGear.json'
GEAR_SLOTS = { feet = 'driverArms_feet', head = 'driverArms_head', top = 'driverArms_top', bottom = 'driverArms_bottom' }
GEAR_LOG = false
-- the character (Vehicle Config > Parts on the walker: Character - the driver, his gear under him; or the racer:
-- tools/racer_bake.py) - kept with the gear, worn in the car too. Their colours: the walker's paints (Vehicle Config >
-- Paint): the driver - paint 1 shirt, 2 shorts, 3 shoes; the racer - paint 1 suit, 2 gloves and shoes, 3 helmet
CHAR_SLOT = 'driverArms_char'
RACER_DIR = '/vehicles/common/driverArms/racer/'
RACER_PAINT = { suit = 1, gloves = 2, shoes = 2, helmet = 3 }
DRIVER_PAINT = { shirt = 1, shorts = 2, shoes = 3 }
local function extraSlots() return { CHAR_SLOT } end
GEAR_DEFAULT_PARTS = { driverArms_feet = 'driverArms_feet_shoes', driverArms_head = 'driverArms_head_cap',
                       driverArms_top = 'driverArms_top_shirt', driverArms_bottom = 'driverArms_bottom_shorts' }   -- (worn till you pick otherwise)

local gearD                       -- gear.json (false: not there)
function gearData()
  if gearD ~= nil then return gearD or nil end
  gearD = false
  local okR, d = pcall(jsonReadFile, GEAR_FILE)
  if okR and type(d) == 'table' and type(d.sets) == 'table' then gearD = d end
  return gearD or nil
end

-- what he wears: per slot the part's name ('' / nil: nothing) - the walker's own parts, kept
gearWorn = gearWorn or { loaded = false, parts = {} }
function gearLoad()
  if gearWorn.loaded then return end
  gearWorn.loaded = true
  local okR, d = pcall(jsonReadFile, GEAR_SAVE)
  if not (okR and type(d) == 'table' and type(d.parts) == 'table') then d = { parts = GEAR_DEFAULT_PARTS } end
  if type(d.parts) == 'table' then
    for slot, sl in pairs(GEAR_SLOTS) do
      local p = d.parts[sl]
      if type(p) == 'string' and p == '' and (sl == 'driverArms_feet' or sl == 'driverArms_top' or sl == 'driverArms_bottom') then p = GEAR_DEFAULT_PARTS[sl] end
      if type(p) == 'string' and p:match('^driverArms_[a-z]+_[a-z]+_[a-z]+$') and sl ~= 'driverArms_head' then p = GEAR_DEFAULT_PARTS[sl] end   -- (the old colour parts: gone - the paints now)
      if type(p) == 'string' then gearWorn.parts[sl] = p
      elseif GEAR_DEFAULT_PARTS[sl] then gearWorn.parts[sl] = GEAR_DEFAULT_PARTS[sl] end   -- (a slot new since it was kept: its default)
    end
    for _, sl in ipairs(extraSlots()) do
      if type(d.parts[sl]) == 'string' then gearWorn.parts[sl] = d.parts[sl] end
    end
  end
end
-- which character: 'racer', a Mixamo model's id (29_skins: driverArms_char_<id>), or 'driver'
function charSelected()
  gearLoad()
  local p = gearWorn.parts[CHAR_SLOT]
  if p == CHAR_SLOT .. '_racer' then return 'racer' end
  local id = type(p) == 'string' and p:match('^' .. CHAR_SLOT .. '_(.+)$')
  if id and SKD_SKIN_BY_ID and SKD_SKIN_BY_ID[id] then return id end
  return 'driver'
end
-- a part's name -> its set and colour ('driverArms_feet_shoes_red' -> 'shoes', 'red')
function gearOfPart(part)
  if type(part) ~= 'string' or part == '' then return nil end
  local rest = part:match('^driverArms_%a+_(.+)$')
  if not rest then return nil end
  local set, col = rest:match('^(%a+)_(%a+)$')
  if not set then set = rest end
  local G = gearData()
  if not (G and G.sets[set]) then return nil end
  return set, col
end
-- the sets worn now: { set = colour or true }
function gearSets()
  gearLoad()
  local out = {}
  for _, sl in pairs(GEAR_SLOTS) do
    local set, col = gearOfPart(gearWorn.parts[sl])
    if set then out[set] = col or true end
  end
  return out
end
function gearKey()
  gearLoad()
  return tostring(gearWorn.parts.driverArms_feet) .. '|' .. tostring(gearWorn.parts.driverArms_head)
    .. '|' .. tostring(gearWorn.parts.driverArms_top) .. '|' .. tostring(gearWorn.parts.driverArms_bottom)
    .. '|' .. tostring(gearWorn.parts[CHAR_SLOT])
end

-- the walker's parts read as it's built (the jbeam hook): what he wears from now on - kept
function gearFromVehicle(vehicle)
  local ap = type(vehicle) == 'table' and vehicle.activeParts
  if type(ap) ~= 'table' then return end
  gearLoad()
  local found = {}
  local all = extraSlots()
  for _, sl in pairs(GEAR_SLOTS) do all[#all + 1] = sl end
  for _, name in pairs(ap) do
    if type(name) == 'string' then
      for _, sl in ipairs(all) do
        if name:sub(1, #sl + 1) == sl .. '_' then found[sl] = name end
      end
    end
  end
  local changed = false
  -- (the racer: the driver's gear slots aren't his - left as they were, for when you're the driver again)
  local racer = found[CHAR_SLOT] == CHAR_SLOT .. '_racer'
  for _, sl in ipairs(all) do
    if not racer or sl == CHAR_SLOT then
      local now = found[sl] or ''
      if (gearWorn.parts[sl] or '') ~= now then gearWorn.parts[sl] = now; changed = true end
    end
  end
  if changed then
    if jsonWriteFile then pcall(jsonWriteFile, GEAR_SAVE, { parts = gearWorn.parts }, true) end
    if gearColors then pcall(gearColors, 'the walker\'s parts changed') end
    if GEAR_LOG then log('I', logTag, 'Walker gear: ' .. gearKey() .. ' - kept for the next walker and your driver') end
  end
end
-- a new walker spawned: given what he wore last (unless its config already says)
function gearToConfig(c)
  if type(c) ~= 'table' then return end
  gearLoad()
  c.parts = c.parts or {}
  for _, sl in pairs(GEAR_SLOTS) do
    local p = gearWorn.parts[sl]
    if c.parts[sl] == nil and type(p) == 'string' and p ~= '' and gearOfPart(p) then c.parts[sl] = p end
  end
  for _, sl in ipairs(extraSlots()) do
    local p = gearWorn.parts[sl]
    if c.parts[sl] == nil and type(p) == 'string' and p ~= '' then c.parts[sl] = p end
  end
end

-- the pieces: the walker's (kind 'gear') and the driver's in the car (kind 'gearDrv'), cached
local chunkCache = {}
function gearChunks(drv)
  local key = drv and 'drv' or 'bot'
  if chunkCache[key] then return chunkCache[key] end
  local G = gearData()
  if not G then return {} end
  local out = {}
  for set, st in pairs(G.sets) do
    for _, p in ipairs(drv and st.drvPieces or st.pieces or {}) do
      out[#out + 1] = { file = p.file, mesh = p.mesh, frame = 'g:' .. set .. ':' .. p.frame, gear = set, bone = p.frame,
                        head = (st.head or p.frame == 'Head') or nil }
    end
  end
  chunkCache[key] = out
  return out
end

-- the bones the worn gear covers: their bare pieces hidden (only when the gear's pieces are there)
function gearHidden(bone, drv)
  if drv and state and state.isAI then return false end
  local G = gearData()
  local avail = props and props.gearAvail
  if not (G and avail) then return false end
  for set in pairs(gearSets()) do
    if avail[set] then
      for _, b in ipairs(G.sets[set].hides or {}) do if b == bone then return true end end
    end
  end
  return false
end
function gearPieceHidden(ch, drv)
  if drv and state and state.isAI then return true end
  local sets = gearSets()
  if not sets[ch.gear] then return true end
  -- (the cap: under your helmet in the car - shown only with the helmet off)
  if drv and ch.head and cfg.showHelmet then return true end
  return false
end

-- each gear piece's frame: its bone's (shoes, cap - rigid on their bone)
local fpool = {}
function gearFrames(F, scale, drv)
  local G = gearData()
  if not (G and F) then return nil end
  local key = drv and 'drv' or 'bot'
  local out = fpool[key]
  if not out then out = {}; fpool[key] = out end
  for set in pairs(gearSets()) do
    local st = G.sets[set]
    for _, p in ipairs(drv and st.drvPieces or st.pieces or {}) do
      local bf = F[p.frame]
      if bf then out['g:' .. set .. ':' .. p.frame] = bf end
    end
  end
  return out
end

-- the colours: each set's material given its colour's texture (after the car's / walker's materials are read)
function gearColors(why)
  local G = gearData()
  if not (G and scenetree and scenetree.findObject) then return end
  local n = 0
  for set, col in pairs(gearSets()) do
    local st = G.sets[set]
    local tex = type(col) == 'string' and st.colors and st.colors[col]
    if tex then
      local mat = scenetree.findObject(st.material)
      if mat then
        pcall(function()
          if tostring(mat:getField('baseColorMap', 0)) ~= tex then mat:setField('baseColorMap', 0, tex); mat:reload(); n = n + 1 end
        end)
      end
    end
  end
  -- (your character's clothes: the walker's paints - the driver's shirt / shorts / shoes, the racer's suit / gloves
  -- and shoes / helmet)
  local P = walkPaintsFor and walkPaintsFor() or {}
  local function rgb(i) local p_ = P[i]; return p_ and type(p_.baseColor) == 'table' and p_.baseColor or nil end
  for set, i in pairs(DRIVER_PAINT) do pcall(dressTint, DRESS_SETS[set], DRESS_TINT[set], DRESS_ORIG[set], rgb(i)) end
  for part, i in pairs(RACER_PAINT) do
    pcall(dressTint, 'driverArms_racer_' .. part, RACER_DIR .. 'racer_' .. part .. '_tint.png', RACER_DIR .. 'racer_' .. part .. '.png', rgb(i))
  end
  if n > 0 and why and GEAR_LOG then log('I', logTag, string.format('Walker gear: colours on (%s) - %d', why, n)) end
end

-------------------------------------------------------------------------------
-- THE CLOTHES' COLOURS (driverArms_data/walker/colors.json - tools/dress_colors.py): yours (Vehicle Config > Parts on
-- the walker: "T-shirt (red)" ...) and the AI / traffic drivers' (the AI Drivers tab - 30_skindrv, each driver's
-- model with materials of its own). Shirt and shorts: their texture as light grey, coloured by the material's
-- baseColorFactor; the shoes: a texture each colour (their white panels kept).
-------------------------------------------------------------------------------
DRESS_SETS = { shirt = 'driverArms_attire_shirt', shorts = 'driverArms_attire_shorts', shoes = 'driverArms_remy_shoes' }
DRESS_DIR = '/vehicles/common/driverArms/gear/'
DRESS_ORIG = { shirt = DRESS_DIR .. 'attire_shirt.png', shorts = DRESS_DIR .. 'attire_shorts.png', shoes = DRESS_DIR .. 'remy_shoes.png' }
DRESS_TINT = { shirt = DRESS_DIR .. 'attire_shirt_tint.png', shorts = DRESS_DIR .. 'attire_shorts_tint.png', shoes = DRESS_DIR .. 'remy_shoes_tint.png' }
DRESS_TINT_MED = 0.7                     -- (the grey textures' middle, linear - tools/dress_colors.py TINT_MED)
local dressD
function dressColors()
  if dressD == nil then
    local okR, d = pcall(jsonReadFile, DATA_DIR .. 'walker/colors.json')
    dressD = (okR and type(d) == 'table' and type(d.colors) == 'table') and d or false
  end
  return dressD or nil
end
local function dLin(c)
  c = math.max(0, math.min(1, (tonumber(c) or 0) / 255))
  return c <= 0.04045 and c / 12.92 or ((c + 0.055) / 1.055) ^ 2.4
end
local dressNow = {}                      -- material name -> { id, what it was given }
-- a material given a colour (col: a colors.json name; nil: its own)
function dressColor(matName, set, col)
  if not (scenetree and scenetree.findObject) then return false end
  local mat = scenetree.findObject(matName)
  if not mat then return false end
  local C = dressColors()
  local rgb = col and C and C.colors[col]
  local map, fac = DRESS_ORIG[set], '1 1 1 1'
  if rgb and DRESS_TINT[set] then
    map = DRESS_TINT[set]
    local function f(i) return math.min(1.6, dLin(rgb[i]) / DRESS_TINT_MED) end
    fac = string.format('%.4f %.4f %.4f 1', f(1), f(2), f(3))
  end
  if not map then return false end
  local id = mat.getId and mat:getId() or 0
  local sig = map .. '|' .. fac
  local was = dressNow[matName]
  if was and was.id == id and was.sig == sig then return true end
  local ok = pcall(function()
    mat:setField('baseColorMap', 0, map)
    mat:setField('baseColorFactor', 0, fac)
    mat:reload()
  end)
  if ok then dressNow[matName] = { id = id, sig = sig } end
  return ok
end
-- a material given a paint (rgb: its baseColor, 0..1 as the paint picker has it - nil: its own texture): its grey
-- texture times the colour (what isn't the cloth - panels, soles, pads - its overlay mesh's, untouched)
function dressTint(matName, tint, orig, rgb)
  if not (scenetree and scenetree.findObject) then return false end
  local mat = scenetree.findObject(matName)
  if not mat then return false end
  local map, fac = orig, '1 1 1 1'
  if type(rgb) == 'table' and tint then
    map = tint
    local function f(i) return math.min(1.6, dLin((tonumber(rgb[i]) or 1) * 255) / DRESS_TINT_MED) end
    fac = string.format('%.4f %.4f %.4f 1', f(1), f(2), f(3))
  end
  local id = mat.getId and mat:getId() or 0
  local sig = tostring(map) .. '|' .. fac
  local was = dressNow[matName]
  if was and was.id == id and was.sig == sig then return true end
  local ok = pcall(function()
    mat:setField('baseColorMap', 0, map)
    mat:setField('baseColorFactor', 0, fac)
    mat:reload()
  end)
  if ok then dressNow[matName] = { id = id, sig = sig } end
  return ok
end
-- (the colours' names, in order - the AI tab's choices)
function dressOrder()
  local C = dressColors()
  return C and C.order or {}
end
function gearMaterials()
  if loadJsonMaterialsFile then pcall(loadJsonMaterialsFile, GEAR_MATS) end
end
