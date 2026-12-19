-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 44: USING A CAR FROM OUTSIDE on foot - its doors, trunk, tailgate, hood, cargo doors, hitches:
-- any of its clickable controls (its triggers) within his reach.
--   The game's own pointer in walking mode only finds a control within 3 m of the camera - with the camera behind
--   him, nothing outside a car is ever in reach. Here: the control nearest his hands, ahead of him (the camera's way
--   breaking a tie) is picked out - a dot on it and what it does next to it - and the use key (driverArmsUse - the
--   left mouse button unless bound otherwise) works it, as clicking it would: the same action of the car's own.
--   His near hand goes out to it as he does.
--   Not while he's in a car, climbing, down, swimming, or has the pistol out; when the game's own pointer has a
--   control (close up, first person) it's left to that.
local M = M
local abs, min, max, sin, cos, sqrt = math.abs, math.min, math.max, math.sin, math.cos, math.sqrt

USE_ON = true
USE_REACH = 1.35                         -- (m: a control this near his chest is in reach ...)
USE_AHEAD = -0.15                        -- (... and not behind him - the cos of its angle from his facing at least this)
USE_CAR_NEAR = 12                        -- (m: cars this near him looked at)
USE_SCAN_T = 0.1                         -- (s: looked for this often)
USE_REACH_T = 0.55                       -- (s: his hand out to it and back)
USE_DOT_R = 0.03                         -- (m: the dot on the control picked)
USE_TEXT = true                          -- (its action written next to it)

-- multiseat: each player's own picked control / scan timer / held key
local useBy = {}                         -- player -> { sel = { vid, t, c = world centre, title }, scanT = 0, held = { vid, t } }
local function useGet(player)
  local p = tonumber(player) or 0
  local u = useBy[p]
  if not u then u = { scanT = 0 }; useBy[p] = u end
  return u
end

local function upOf(w) return w.U or vec3(0, 0, 1) end
local function fwdWorld(w, by) return w.L * sin(by) - w.B * cos(by) end
local function walkerOn(player)
  local p = tonumber(player) or 0
  if darsPlayerIsRider and darsPlayerIsRider(p) then return nil end
  local pv = darsPlayerUnicycle(p)
  if not pv then
    local okW, walking = pcall(function() return gameplay_walk and gameplay_walk.isWalking(p) end)
    if not (okW and walking) then return nil end
    pv = darsPlayerVeh(p)
  end
  local vid = pv and pv:getId()
  local w = vid and walkers and walkers[vid]
  if w and w.bot and w.refPos and w.L and w.B then return w end
end
local function busy(w)
  return w.rag or w.ko or w.climb or w.car or w.swim or w.sdive or (pistolDrawn and pistolDrawn(w))
end
-- (the game's own pointer has a control: it does it - both doing it would undo it)
local function gameHasOne(player)
  if (tonumber(player) or 0) ~= 0 then return false end
  local vt = core_vehicleTriggers
  return vt and vt.state and vt.state.crosshairHasTarget == true
end

-- what the control does when clicked (its first action's own name), or nil: nothing to click
local function useTitle(vd, t)
  local links = vd.triggerEventLinksDict and vd.triggerEventLinksDict[t]
  local l0 = type(links) == 'table' and links.action0
  local lnk = type(l0) == 'table' and l0[1]
  if type(lnk) ~= 'table' then return nil end
  local def = actionDef and select(1, actionDef(vd, lnk))
  local title = def and def.title
  if type(title) == 'string' and title ~= '' then
    local okT, tr = pcall(function() return _tr and _tr(title) end)
    if okT and type(tr) == 'string' and tr ~= '' then title = tr end
  end
  if type(title) ~= 'string' or title == '' then
    local tr = vd.triggers and vd.triggers[t]
    title = tr and (tr.name or tr.id) or 'Use'
  end
  return tostring(title)
end

local function useScan(w, player)
  local u = useGet(player)
  local up = upOf(w)
  local chest = w.refPos + up * 0.35
  local fwd = fwdWorld(w, w.lagYaw or 0)
  local cf = w.camFwd or fwd
  local best, bestS
  for _, v in ipairs(getAllVehicles and getAllVehicles() or {}) do
    local okI, vid = pcall(function() return v:getId() end)
    if okI and vid and vid ~= w.vid then
      local okP, x, y, z = pcall(function() return v:getPositionXYZ() end)
      if okP and x and (vec3(x, y, z) - chest):length() < USE_CAR_NEAR then
        local vmd = core_vehicle_manager and core_vehicle_manager.getVehicleData(vid)
        local vd = vmd and vmd.vdata
        if vd and type(vd.triggers) == 'table' and type(vd.triggerEventLinksDict) == 'table' then
          for t in pairs(vd.triggers) do
            local links = vd.triggerEventLinksDict[t]
            if type(links) == 'table' and type(links.action0) == 'table' and links.action0[1] then
              local okC, c = pcall(function() local tr = v:getTrigger(t); return tr and tr:getCenter() end)
              if okC and c then
                local cv = vec3(c.x, c.y, c.z)
                local d = cv - chest
                local dl = d:length()
                if dl <= USE_REACH then
                  local dh = d - up * d:dot(up)
                  local hl = dh:length()
                  local ahead = hl > 1e-3 and dh:dot(fwd) / hl or 1
                  if ahead >= USE_AHEAD then
                    local look = hl > 1e-3 and dh:dot(cf) / hl or 1
                    local s = dl + 0.35 * (1 - ahead) + 0.45 * (1 - look)
                    if not bestS or s < bestS then best, bestS = { vid = vid, t = t, c = cv, vd = vd }, s end
                  end
                end
              end
            end
          end
        end
      end
    end
  end
  if best then
    if u.sel and u.sel.vid == best.vid and u.sel.t == best.t and u.sel.title then best.title = u.sel.title
    else best.title = useTitle(best.vd, best.t) end
    best.vd = nil
  end
  return best
end

local function useDraw(w, s)
  if not s then return end
  -- (it rides on the car: where it is this frame)
  local okC, c = pcall(function()
    local v = getObjectByID and getObjectByID(s.vid)
    local tr = v and v:getTrigger(s.t)
    return tr and tr:getCenter()
  end)
  if okC and c then s.c = vec3(c.x, c.y, c.z) end
  pcall(function() debugDrawer:drawSphere(s.c, USE_DOT_R, ColorF(1, 0.82, 0.2, 0.85), true) end)
  if USE_TEXT and s.title then
    pcall(function()
      debugDrawer:drawTextAdvanced(s.c + upOf(w) * 0.07, String(s.title), ColorF(1, 1, 1, 1), true, false, ColorI(0, 0, 0, 170))
    end)
  end
end

-- the car's own action for it, as a click on it does (down, then up)
local function useFire(vid, t, value, player)
  local vt = core_vehicleTriggers
  local vmd = core_vehicle_manager and core_vehicle_manager.getVehicleData(vid)
  local vd = vmd and vmd.vdata
  if not (vt and vt.triggerEvent and vd) then return false end
  local ok, e = pcall(vt.triggerEvent, 'action0', value, t, vid, vd, tonumber(player) or 0)
  if not ok then log('W', logTag, 'Using a control from outside: ' .. tostring(e)) end
  return ok
end

-- the key (driverArmsUse); player: whose key (multiseat)
function M.useKey(down, player)
  local p = tonumber(player) or 0
  if not USE_ON then return end
  local u = useGet(p)
  if not down then
    if u.held then useFire(u.held.vid, u.held.t, 0, p); u.held = nil end
    return
  end
  local w = walkerOn(p)
  if not (w and u.sel) or busy(w) or gameHasOne(p) then return end
  if useFire(u.sel.vid, u.sel.t, 1, p) then
    u.held = { vid = u.sel.vid, t = u.sel.t }
    -- (his near hand out to it)
    local leftW = w.L * cos(w.lagYaw or 0) + w.B * sin(w.lagYaw or 0)
    local side = (u.sel.c - w.refPos):dot(leftW) >= 0 and 'Left' or 'Right'
    w.reach = { vid = u.sel.vid, t = u.sel.t, p = u.sel.c, side = side, t0 = os.clock() }
  end
end

-- each frame on foot: the control in reach picked out and shown; his hand's reach timed (every player)
function useTick(dt)
  if not USE_ON then for _, u in pairs(useBy) do u.sel = nil end; return end
  for _, p in ipairs(darsPlayers()) do
    local u = useGet(p)
    local w = walkerOn(p)
    if not w or busy(w) then
      u.sel = nil
    else
      u.scanT = u.scanT - (dt or 0.016)
      if u.scanT <= 0 then
        u.scanT = USE_SCAN_T
        local okS, s = pcall(useScan, w, p)
        if okS then u.sel = s else u.sel = nil; log('W', logTag, 'Looking for controls: ' .. tostring(s)) end
      end
      if u.sel and not gameHasOne(p) then useDraw(w, u.sel) end
      local r = w.reach
      if r then
        local age = os.clock() - r.t0
        if age > USE_REACH_T then w.reach = nil
        else
          local okC, c = pcall(function()
            local v = getObjectByID and getObjectByID(r.vid)
            local tr = v and v:getTrigger(r.t)
            return tr and tr:getCenter()
          end)
          if okC and c then r.p = vec3(c.x, c.y, c.z) end
          local uu = age / USE_REACH_T
          r.k = uu < 0.4 and smooth(uu / 0.4) or smooth(clampN((1 - uu) / 0.6, 0, 1))
        end
      end
    end
  end
end

-- (his hand on it - 13_bot's hand pose: the one hand, palm to it, as a wrist target in his own frame)
function useHandTargets(w)
  local r = w and w.reach
  if not (r and r.p and r.k and r.k > 0.001 and w.refPos and w.L and w.B) then return nil end
  local up = upOf(w)
  local d = r.p - (w.refPos + up * 0.35)
  local a = d:length() > 1e-3 and d:normalized() or fwdWorld(w, w.lagYaw or 0)
  local function dl(v) return vec3(v:dot(w.L), v:dot(w.B), v:dot(up)) end
  local q = (r.p - a * 0.07) - w.refPos
  return { [r.side] = { o = vec3(q:dot(w.L), q:dot(w.B), q:dot(up)), a = dl(a), b = dl(up * -1), k = r.k } }
end

do
  local prev = M.onUpdate
  M.onUpdate = function(dtReal, dtSim, ...)
    local r = prev and prev(dtReal, dtSim, ...)
    if USE_ON then pcall(useTick, dtReal) end
    return r
  end
end
