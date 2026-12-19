-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 0: LOCAL MULTISEAT (split screen / several monitors, up to 4 players on one PC).
-- Loaded by lua/ge/extensions/driverArms.lua; all parts share one environment.
--
-- BeamNG 0.40 multiseat: every active player is a player index (0..3, core_multiseat.getPlayers()). Each player has
-- his own vehicle (be:getPlayerVehicleID(p) / getPlayerVehicle(p)), his own camera context
-- (core_camera.getContextIdForPlayer(p) -> "splitscreen0".."splitscreen3"; nil = the main view) and his own input
-- device (actions run with PLAYER replaced by the player index - core/input/actions.lua _replaceCmd).
-- These helpers keep every lookup by player in one place; a function called without a player means player 0
-- (single player behaves exactly as before).
DARS_MAX_PLAYERS = 64                    -- (the game's own local multiseat limit; remote MP players are separate)
DARS_VIEW_SCAN_MAX = 64
DARS_CUR_PLAYER = 0                      -- the player whose context is being updated right now (set in 10_drivers)

-- active player indices (sorted, 0..3); {0} when not in multiseat
function darsPlayers()
  local ok, pl = pcall(function() return core_multiseat and core_multiseat.getPlayers and core_multiseat.getPlayers() end)
  if ok and type(pl) == 'table' and #pl > 0 then
    local out = {}
    for _, p in ipairs(pl) do
      p = tonumber(p)
      if p and p >= 0 and p < DARS_MAX_PLAYERS then out[#out + 1] = p end
    end
    if #out > 0 then return out end
  end
  return { 0 }
end
function darsIsMulti()
  local ok, m = pcall(function() return core_multiseat and core_multiseat.isMultiseatActive and core_multiseat.isMultiseatActive() end)
  return ok and m == true
end
function darsPlayerVeh(p)
  local ok, v = pcall(getPlayerVehicle, tonumber(p) or 0)
  return ok and v or nil
end
function darsPlayerVid(p)
  local ok, id = pcall(function() return be:getPlayerVehicleID(tonumber(p) or 0) end)
  if ok and type(id) == 'number' and id >= 0 then return id end
  local v = darsPlayerVeh(p)
  if v and v.getId then local ok2, id2 = pcall(function() return v:getId() end); if ok2 then return id2 end end
  return nil
end
-- the camera context id of a player's view (nil = main view = player 0 in single player)
function darsPlayerCtxId(p)
  if core_camera and core_camera.getContextIdForPlayer then
    local ok, c = pcall(core_camera.getContextIdForPlayer, tonumber(p) or 0)
    if ok then return c end
  end
  return nil
end
-- the player whose current vehicle is vid (the driver preferred over a passenger of the same car)
function darsPlayerOfVeh(vid)
  if not vid then return nil end
  local first
  for _, p in ipairs(darsPlayers()) do
    if darsPlayerVid(p) == vid then
      local pax = false
      if passengerSeatOf then
        local ok, ps = pcall(passengerSeatOf, vid, p)
        if ok and ps then pax = true end
      end
      if not pax then return p end
      first = first or p
    end
  end
  return first
end
function darsVehPlayers(vid)
  local out = {}
  if not vid then return out end
  for _, p in ipairs(darsPlayers()) do if darsPlayerVid(p) == vid then out[#out + 1] = p end end
  return out
end
-- the walking unicycle of a player (nil when he's in a car)
function darsPlayerUnicycle(p)
  local ok, uni = pcall(function() return gameplay_walk and gameplay_walk.getCurrentUnicycle and gameplay_walk.getCurrentUnicycle(tonumber(p) or 0) end)
  return ok and uni or nil
end
function darsPlayerOnFoot(p) return darsPlayerUnicycle(p) ~= nil end
-- the game's seat presence of a player (vehicleId, seatId, permissionMode) - a copy, nil when not seated
function darsPlayerPresence(p)
  local ok, pr = pcall(function() return gameplay_seatOccupants and gameplay_seatOccupants.getPlayerPresence and gameplay_seatOccupants.getPlayerPresence(tonumber(p) or 0) end)
  if ok and type(pr) == 'table' then return pr end
  return nil
end
-- seatless (old mod) cars: vid -> the player index who drives it (the game has no seats in them; DARS tracks it)
SEATLESS_DRIVER = SEATLESS_DRIVER or {}
SEATLESS_DRIVER_HOLD = SEATLESS_DRIVER_HOLD or {}   -- vid -> os.clock until which the tracked (about to enter) driver is kept
-- the player whose walking unicycle is vid (nil when it isn't any active player's)
function darsWalkerPlayer(vid)
  if not vid then return nil end
  for _, p in ipairs(darsPlayers()) do
    local u = darsPlayerUnicycle(p)
    if u and u.getId then local ok, id = pcall(function() return u:getId() end); if ok and id == vid then return p end end
  end
  return nil
end
-- per-player model keys (each player's skinned character is its own model file / StaticShape)
function darsDrvKey(p) p = tonumber(p) or 0; return p == 0 and 'drv' or ('drv' .. tostring(p)) end
function darsWalkKey(p) p = tonumber(p) or 0; return p == 0 and 'walk' or ('walk' .. tostring(p)) end
-- is this ctx one of the players' (own or passenger) contexts
function darsIsPlayerCtx(c)
  if not c then return false end
  if c == playerCtx then return true end
  for _, cc in pairs(playerCtxs or {}) do if cc == c then return true end end
  for _, cc in pairs(paxCtxs or {}) do if cc == c then return true end end
  return false
end
function darsIsPlayerCar(vid)
  if not vid then return false end
  for _, p in ipairs(darsPlayers()) do if darsPlayerVid(p) == vid then return true end end
  local c = ctxs and ctxs[vid]
  if c and c.state and not c.state.isAI and darsIsPlayerCtx(c) then return true end
  return false
end

-- camera getters for a player's own view (the main context when not in multiseat)
function darsCamPos(p) local ok, v = pcall(core_camera.getPosition, darsPlayerCtxId(p)); return ok and v or nil end
function darsCamQuat(p) local ok, v = pcall(core_camera.getQuat, darsPlayerCtxId(p)); return ok and v or nil end
function darsCamFwd(p) local ok, v = pcall(core_camera.getForward, darsPlayerCtxId(p)); return ok and v or nil end
function darsCamRight(p) local ok, v = pcall(core_camera.getRight, darsPlayerCtxId(p)); return ok and v or nil end
function darsCamUp(p) local ok, v = pcall(core_camera.getUp, darsPlayerCtxId(p)); return ok and v or nil end
function darsCamFov(p) local ok, v = pcall(core_camera.getFovDeg, darsPlayerCtxId(p)); return ok and tonumber(v) or nil end
function darsCamName(p) local ok, v = pcall(core_camera.getActiveCamName, tonumber(p) or 0); return ok and v or nil end

-- the player's view rectangle on the window (split screen views are composited into their own rects; single player:
-- the whole main viewport). { Pos = { x, y }, Size = { x, y } } - the same shape ImGui viewports have.
function darsPlayerViewport(p)
  p = tonumber(p) or 0
  local okV, vp = pcall(function() return im and im.GetMainViewport() end)
  local base = (okV and vp) or nil
  -- (split screen render views are named splitscreen0..3 in player-list order: matched by their player index; the
  -- composite rect is in the game window's own pixels - the ImGui main viewport's place added)
  for i = 0, DARS_VIEW_SCAN_MAX - 1 do
    local ok, rv = pcall(function() return RenderViewManagerInstance and RenderViewManagerInstance:getView('splitscreen' .. tostring(i)) end)
    if ok and rv then
      local okPI, pi = pcall(function() return rv.playerIndex end)
      if okPI and pi == p then
        local okR, cr = pcall(function() return rv.compositeRect end)
        if okR and cr then
          local okP, pt = pcall(function() return cr.point end)
          local okE, ex = pcall(function() return cr.extent end)
          if okP and okE and pt and ex and (tonumber(ex.x) or 0) > 2 and (tonumber(ex.y) or 0) > 2 then
            local ox, oy = 0, 0
            if base and base.Pos then ox, oy = tonumber(base.Pos.x) or 0, tonumber(base.Pos.y) or 0 end
            return { Pos = { x = ox + (tonumber(pt.x) or 0), y = oy + (tonumber(pt.y) or 0) }, Size = { x = tonumber(ex.x), y = tonumber(ex.y) } }
          end
        end
      end
    end
  end
  return base
end

-- is any player's camera near this point (within d m)?
function darsCamNear(p, d)
  if not (p and d) then return false end
  for _, pl in ipairs(darsPlayers()) do
    local cp = darsCamPos(pl)
    if cp and (vec3(cp.x, cp.y, cp.z) - p):length() < d then return true end
  end
  return false
end
