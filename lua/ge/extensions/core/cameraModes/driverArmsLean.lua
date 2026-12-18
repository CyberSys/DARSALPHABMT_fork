-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms camera filter: moves the driver camera with the driver's torso when he leans
-- over to reach a cabin control (the same kind of filter as the game's TrackIR head tracking).
-- Runs after the active camera, before TrackIR (0.5) and the final output (1.0).
local C = {}
C.__index = C

function C:init()
  self.isGlobal = true
  self.isFilter = true
  self.hidden = true
  self.runningOrder = 0.45
end

function C:update(data)
  if data.openxrSessionRunning then return true end           -- leave VR head tracking alone
  local da = driverArms
  if not (da and da.getCameraLean) then return true end
  local ok, off = pcall(da.getCameraLean, data.vid, data.player)
  if ok and off then
    local pos0 = data.res.pos
    data.res.pos = pos0 + off
    -- (reaching for a control: the view turned by as much as the lean moved it off that control - it stays
    -- under the cursor / crosshair, so the game keeps it picked)
    local okA, P, rOff = false, nil, nil
    if da.getCameraAim then okA, P, rOff = pcall(da.getCameraAim, data.vid, pos0, data.player) end
    if okA and P and data.res.rot then
      pcall(function()
        -- (turned only for what the reach moved it: from where it'd be without the reach to where it is)
        local base = rOff and (data.res.pos - rOff) or pos0
        local w0, w1 = P - base, P - data.res.pos
        local l0, l1 = w0:length(), w1:length()
        if l0 < 0.05 or l1 < 0.05 then return end
        w0, w1 = w0 * (1 / l0), w1 * (1 / l1)
        local ax = w0:cross(w1)
        local s = ax:length()
        if s < 1e-6 then return end
        ax = ax * (1 / s)
        local a = math.atan2(s, w0:dot(w1))
        local function turn(v) local c, sn = math.cos(a), math.sin(a); return v * c + ax:cross(v) * sn + ax * (ax:dot(v) * (1 - c)) end
        local rot = data.res.rot
        local f, u = rot * vec3(0, 1, 0), rot * vec3(0, 0, 1)
        if quatFromDir then data.res.rot = quatFromDir(turn(f), turn(u)) else rot:setFromDir(turn(f), turn(u)) end
      end)
    end
  end
  return true
end

-- DO NOT CHANGE CLASS IMPLEMENTATION BELOW

return function(...)
  local o = ... or {}
  setmetatable(o, C)
  o:init()
  return o
end
