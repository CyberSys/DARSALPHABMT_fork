-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms: the "Full-body driver" camera - the last one in the C cycle. It is the game's own driver camera
-- (this car's driver seat's: its seat position, mouse look, zoom, seat adjustment, look-ahead, head tracking)
-- - run as it is, through that camera's own update - with the driver drawn; the game's own driver camera
-- itself is plain vanilla again (our driver switched off in it - 03_vehicle isDriverCam / isVanillaDriverCam).
-- The lean / camera offsets / crash follow come on top, as before (driverArmsLean, which only acts in this one).
-- Shown when the mod's driver is on and the car has a driver camera (driverArms fbdTick sets .hidden).
local C = {}
C.__index = C

function C:init()
  self.order = 100000                    -- (after every other camera in the cycle)
  self.hidden = self.hidden == true
  self.icon = 'personSolid'
  self.canUseVehicleTriggerCrosshair = true
  self.vid, self.ctxId, self.van, self.vanName = nil, nil, nil, nil
end

-- this car's own driver camera (the seat's occupant camera, or an older car's 'onboard.driver'); ctxId: the player's
-- camera context (multiseat: each context has its own camera objects)
function C:vanilla(vid, ctxId)
  if self.vid ~= vid or self.ctxId ~= ctxId then self.vid, self.ctxId, self.van, self.vanName = vid, ctxId, nil, nil end
  -- (kept only while it's still a working camera: the game's Lua reloaded - Ctrl+L - rebuilds the car's cameras, and
  -- the one kept from before had no update any more: 'attempt to call a nil value' every frame till it was found again)
  if self.van and type(self.van.update) == 'function' then return self.van end
  self.van, self.vanName = nil, nil
  if not (core_camera and core_camera.getDriverCameraNameById and core_camera.getCameraDataById) then return nil end
  local okN, name = pcall(core_camera.getDriverCameraNameById, vid, ctxId)
  if not okN or not name then return nil end
  local okC, cams = pcall(core_camera.getCameraDataById, vid, ctxId)
  local cam = okC and cams and (cams[name] or (name == 'driver' and cams['onboard.driver']))
  if cam and cam ~= self and type(cam.update) == 'function' then self.van, self.vanName = cam, name end
  return self.van
end

function C:update(data)
  local ctxId = core_camera.getContextIdForPlayer and core_camera.getContextIdForPlayer(data.player)
  local v = self:vanilla(data.vid, ctxId)
  if v then
    if self.focusPending then self.focusPending = nil; if v.onCameraChanged then pcall(v.onCameraChanged, v, true) end end
    local r = v:update(data)
    -- (the field of view set on the DARS camera page, if one is: in place of the seat camera's own)
    local da = driverArms
    if da and da.getCameraFov and data.res then
      local okF, f = pcall(da.getCameraFov, data.player)
      if okF and f then data.res.fov = f end
    end
    -- (a passenger in one of DARS's made-up seats of a seatless car: the view moved to his place - across / a seat
    -- back behind the driver's - with the same mouse look)
    if da and da.getPaxSeatOffset and data.res and data.res.pos then
      local okO, off = pcall(da.getPaxSeatOffset, data.vid, data.player)
      if okO and off then data.res.pos = data.res.pos + off end
    end
    return r
  end
  -- (no driver camera in this car: looking straight ahead from the car's centre - hidden from the cycle anyway)
  data.res.pos = data.pos
  local okD, d = pcall(function() return data.veh:getDirectionVector() end)
  if okD and d then data.res.rot:setFromDir(d, vec3(0, 0, 1)) end
end

function C:onCameraChanged(focused)
  local v = self.van
  if v and v.onCameraChanged then pcall(v.onCameraChanged, v, focused)
  elseif focused then self.focusPending = true end
end
function C:onVehicleCameraConfigChanged() self.van, self.vanName, self.ctxId = nil, nil, nil end
function C:onVehicleResetted() local v = self.van; if v and v.onVehicleResetted then pcall(v.onVehicleResetted, v) end end
function C:mouseLocked(locked) local v = self.van; if v and v.mouseLocked then pcall(v.mouseLocked, v, locked) end end
function C:reset() local v = self.van; if v and v.reset then pcall(v.reset, v) end end
function C:onSettingsChanged() local v = self.van; if v and v.onSettingsChanged then pcall(v.onSettingsChanged, v) end end
function C:resetSeat() local v = self.van; if v and v.resetSeat then pcall(v.resetSeat, v) end end
function C:resetSeatAll() local v = self.van; if v and v.resetSeatAll then pcall(v.resetSeatAll, v) end end

-- DO NOT CHANGE CLASS IMPLEMENTATION BELOW

return function(...)
  local o = ... or {}
  setmetatable(o, C)
  o:init()
  return o
end
