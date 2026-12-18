-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 38: EACH CONTROL IN THE CAR POSED, AND THE ONES THAT MOVE RIDDEN.
-- Every control in the cab the game lets you click (its vehicle triggers - lights, doors, the key, wipers, dash
-- buttons...; the ones outside the cab still left alone) can have its own pose, set in pose mode ("Controls"):
--   which hand goes to it, how it's touched (a fingertip, a press, a grab, a pull, a pinch), where the hand sits on it
--   and how the wrist's turned, and its fingers (37_fingers, 'ctl:<id>'). Not posed: as before (06_reach).
-- A control with a mesh that moves (a switch, a stalk, a lever, a visor - its prop, found by the trigger's own mesh or
-- the nearest moving prop): when it's used, its mesh is held where it was till his hand's on it (the car side -
-- driverArmsSender propWatch / propGo), then moved at its own pace with his hand riding it - the hand on the point of
-- it he touched, carried with it. Posed at each end in pose mode (Rest / Moved): the hand goes from one to the other.
-- Kept with the finger poses in cfg.handPoses: '@<id>|hand' (0 either, 1 left, 2 right), '@<id>|g' (how it's
-- touched, CTL_TOUCH), '@<id>|<a/b>|fwd / side / up' (m), '@<id>|<a/b>|roll / pitch / yaw' (deg)
local abs, min, max, sin, cos, rad, sqrt = math.abs, math.min, math.max, math.sin, math.cos, math.rad, math.sqrt
local pairs, ipairs, type, tostring, tonumber, pcall = pairs, ipairs, type, tostring, tonumber, pcall

CTL_TOUCH = { 'point', 'palm', 'grab', 'pull', 'key' }              -- (1 .. 5: a fingertip, a press, a grab, a pull, a pinch)
CTL_TOUCH_NAME = { point = 'Fingertip', palm = 'Press', grab = 'Grab', pull = 'Pull', key = 'Pinch' }
CTL_RATE = 4                             -- a moving control moved over at this much of its swing a second, the hand on it
CTL_WAIT = 0.2                           -- used with no hand going for it within this (s): moved at once, as the game has it
CTL_NEAR = 0.15                          -- (no mesh of its own named: the nearest moving prop this near its middle (m))
-- what the game's props do that aren't a control's own (the pedals, the wheel, the shifter, the handbrake lever:
-- worked by their own animations - and the drivetrain, the gauges)
CTL_SKIP = { steering = true, throttle = true, brake = true, clutch = true, parkingbrake = true, parkingbrake_input = true,
  handbrake = true, gearModeIndex = true, sequentialLeverY = true, dualAxisX = true, dualAxisY = true, rpmspin = true,
  wheelspeed = true, rpm = true, rpmTacho = true, fuel = true, watertemp = true, oiltemp = true, airspeed = true, nop = true }
CTL_GROUPS = { { 'Lights', { 'light', 'beam', 'fog', 'hazard', 'signal', 'lamp', 'strobe', 'beacon' } },
  { 'Doors and windows', { 'door', 'window', 'lock' } }, { 'Key and engine', { 'ignition', 'starter', 'engine', 'running' } },
  { 'Wipers', { 'wiper' } }, { 'Horn', { 'horn' } }, { 'Visors', { 'sunvisor' } } }

---------------------------------------------------------------- this car's controls (once a car)
local function groupOf(info)
  local s = (tostring(info.id) .. ' ' .. table.concat(info.actions or {}, ' ')):lower()
  for _, g in ipairs(CTL_GROUPS) do
    for _, w in ipairs(g[2]) do if s:find(w, 1, true) then return g[1] end end
  end
  return 'Dash and other'
end
local function prettyName(id, actions)
  local s = tostring(id):gsub('^sw_', ''):gsub('^btn_', ''):gsub('_', ' ')
  if #s < 3 and actions and actions[1] then s = tostring(actions[1]):gsub('^common:', ''):gsub('_', ' ') end
  return (s:gsub('^%l', string.upper))
end
local function moving(prop)
  local function nz(t) if type(t) ~= 'table' then return false end; return abs(tonumber(t.x) or 0) + abs(tonumber(t.y) or 0) + abs(tonumber(t.z) or 0) > 1e-5 end
  return nz(prop.rotation) or nz(prop.translation)
end
function ctlScan(veh)
  local vid = veh:getId()
  local C = { vid = vid, byT = {}, byFunc = {}, list = {} }
  state.ctl = C
  local vmd = core_vehicle_manager and core_vehicle_manager.getVehicleData(vid)
  local vd = vmd and vmd.vdata
  if not (vd and vd.triggers) then return C end
  -- (the props that move, and aren't the pedals' / wheel's / shifter's...: by mesh)
  local props = {}
  for _, p in pairs(vd.props or {}) do
    if type(p) == 'table' and p.pid and not p.disabled and type(p.func) == 'string' and not CTL_SKIP[p.func]
       and type(p.mesh) == 'string' and p.mesh ~= 'SPOTLIGHT' and p.mesh ~= 'POINTLIGHT' and moving(p) then
      props[#props + 1] = p
    end
  end
  local hbT = findHbTrigger and select(2, pcall(findHbTrigger, vid)) or nil
  for t, tr in pairs(vd.triggers) do
    local okI, info = pcall(triggerInfo, vid, t)
    if okI and info and info.gesture ~= 'ignore' and t ~= hbT then
      local e = { t = t, id = info.id, name = prettyName(info.id, info.actions), group = groupOf(info), gesture = info.gesture }
      -- its moving mesh: the one the trigger names, else the nearest moving one
      local mesh = type(tr) == 'table' and (tr.mesh or tr.highlightMesh) or nil
      local best
      if type(mesh) == 'string' then for _, p in ipairs(props) do if p.mesh == mesh then best = p; break end end end
      if not best then
        local okC, c = pcall(function() local o = veh:getTrigger(t); return o and o:getCenter() end)
        if okC and c then
          local cw, bd = vec3(c.x, c.y, c.z), nil
          for _, p in ipairs(props) do
            local okP, pw = pcall(function() local m = veh:getProp(p.pid):getLiveTransformWorld():getColumn(3); return vec3(m.x, m.y, m.z) + vec3(veh:getPositionXYZ()) end)
            if okP and pw then local d = (pw - cw):length(); if d < CTL_NEAR and (not bd or d < bd) then best, bd = p, d end end
          end
        end
      end
      if best then
        e.prop = { pid = best.pid, func = best.func, mesh = best.mesh }
        C.byFunc[best.func] = e
      end
      C.byT[t] = e
      C.list[#C.list + 1] = e
    end
  end
  table.sort(C.list, function(a, b) if a.group ~= b.group then return a.group < b.group end; return a.name < b.name end)
  return C
end
function ctlOf(veh)
  local C = state.ctl
  if not C or C.vid ~= veh:getId() then
    local ok, r = pcall(ctlScan, veh)
    if not ok then log('W', logTag, 'Controls: ' .. tostring(r)); state.ctl = { vid = veh:getId(), byT = {}, byFunc = {}, list = {} } end
    C = state.ctl
  end
  return C
end

-- the car side: which values move a control's mesh (the range lever's too - 36_handlebar)
function ctlWatch(veh, force)
  local C = ctlOf(veh)
  local now = state.time or 0
  if not force and now - (C.watchT or -9) < 3 then return end
  C.watchT = now
  local names = {}
  for f in pairs(C.byFunc) do names[#names + 1] = f end
  if state.barRange and state.barRange.func and state.barRange.func ~= '' then names[#names + 1] = state.barRange.func end
  table.sort(names)
  local csv = table.concat(names, ',')
  pcall(function() veh:queueLuaCommand(senderCmd(string.format('if s.propWatch then s.propWatch(%q) end', csv))) end)
end

---------------------------------------------------------------- its pose
local function key(id, rest) return 'hp:@' .. tostring(id) .. '|' .. rest end
function ctlKey(id, rest) return key(id, rest) end
function ctlHandOf(id) local h = cfgNum(key(id, 'hand')); return (h == 1 or h == 2) and h or nil end
function ctlTouchOf(id, default)
  local g = CTL_TOUCH[math.floor(cfgNum(key(id, 'g')) + 0.5)]
  return g or default
end
-- 0 at rest .. 1 moved: where it is between its two posed ends
local function endsK(e)
  local m = e and e.mv
  if not (e and e.prop) then return 0 end
  if not m then return 0 end
  return clampN(abs(m.val or 0), 0, 1)
end
function ctlOffset(id, k)
  local function v3k(en) return vec3(cfgNum(key(id, en .. '|side')), -cfgNum(key(id, en .. '|fwd')), cfgNum(key(id, en .. '|up'))) end
  local a, b = v3k('a'), v3k('b')
  return a + (b - a) * k
end
function ctlWrist(id, k)
  local function w(en, d) return cfgNum(key(id, en .. '|' .. d)) end
  local r = { roll = w('a', 'roll') + (w('b', 'roll') - w('a', 'roll')) * k, pitch = w('a', 'pitch') + (w('b', 'pitch') - w('a', 'pitch')) * k,
              yaw = w('a', 'yaw') + (w('b', 'yaw') - w('a', 'yaw')) * k }
  if abs(r.roll) + abs(r.pitch) + abs(r.yaw) < 0.05 then return nil end
  return r
end

---------------------------------------------------------------- the reach for it (06_reach updateReach)
-- target: the trigger's middle (car frame) - for a moving control, the same point of its mesh as it moves; plus its
-- posed place. Returns target, k (0 rest .. 1 moved), the control's entry
CTL_STILL = 1.0                          -- (m/s: the car near still - a moving control's point measured then)
function ctlTarget(veh, t, ref, L, B, U, tgt)
  local C = ctlOf(veh)
  local e = C.byT[t]
  if not e then return tgt, 0, nil end
  local k = 0
  if e.prop then
    local okM, M_ = pcall(function() return veh:getProp(e.prop.pid):getLiveTransformWorld() end)
    if okM and M_ then
      local c0, c1, c2, c3 = M_:getColumn(0), M_:getColumn(1), M_:getColumn(2), M_:getColumn(3)
      local x, y, z = vec3(c0.x, c0.y, c0.z), vec3(c1.x, c1.y, c1.z), vec3(c2.x, c2.y, c2.z)
      local o = vec3(c3.x, c3.y, c3.z) + vec3(veh:getPositionXYZ())
      local tw = ref + L * tgt.x + B * tgt.y + U * tgt.z
      -- (the point of it touched: the trigger's middle in the mesh's own frame, taken while it isn't moving - and the
      -- mesh's own turn then, in the car's frame)
      local function lc(v) return vec3(v:dot(L), v:dot(B), v:dot(U)) end
      local function wd(v) return L * v.x + B * v.y + U * v.z end
      local m = e.mv
      if not e.lp or not e.ax0 or not (m and m.phase) then
        -- (the point in its mesh's frame: fixed - taken with the car near still, where the mesh as drawn and the car's
        -- nodes agree; moving, only if there's none yet, and taken again once it's still)
        local okV, spd = pcall(function() return vec3(veh:getVelocity()):length() end)
        local still = okV and spd and spd < CTL_STILL
        if not e.lp or (still and e.lpMoving) then
          local d = tw - o
          e.lp = vec3(d:dot(x) / max(x:dot(x), 1e-9), d:dot(y) / max(y:dot(y), 1e-9), d:dot(z) / max(z:dot(z), 1e-9))
          e.lpMoving = not still
        end
        e.ax0 = { lc(x), lc(y), lc(z) }
      end
      -- (where that point has gone as the mesh turns - from its turn alone, added to the trigger's own place: the
      -- mesh as drawn and the car's nodes are a frame apart while moving, tens of cm at speed - its place from them
      -- shook the hand, his lean and the view every frame. Its turn is the same either way)
      local dw = (x - wd(e.ax0[1])) * e.lp.x + (y - wd(e.ax0[2])) * e.lp.y + (z - wd(e.ax0[3])) * e.lp.z
      tgt = tgt + lc(dw)
      k = endsK(e)
    end
  end
  return tgt + ctlOffset(e.id, k), k, e
end

---------------------------------------------------------------- a moving control used (the car side's word)
-- phase: 'start' (held where it was - a from, b to), 'move' (let go: a where it's shown now), 'done' (a where it is)
function M.onPropState(vid, name, phase, a, b)
  if vid ~= state.vid then return end
  if barRangeOnState then pcall(barRangeOnState, vid, name, phase, a, b) end   -- (the handlebar car's range lever - 36_handlebar)
  if state.barRange and name == state.barRange.func then return end            -- (its own: not a control's too)
  local C = state.ctl
  local e = C and C.vid == vid and C.byFunc[name]
  if not e then return end
  a = tonumber(a) or 0
  e.mv = e.mv or { val = a }
  local m = e.mv
  m.msgT = state.time or 0
  if phase == 'start' then m.val, m.phase, m.t0 = a, 'wait', state.time or 0
  elseif phase == 'move' then m.val = a; if m.phase ~= 'wait' and m.phase ~= 'reach' then m.phase = 'follow' end
  elseif phase == 'done' then m.val, m.phase = a, nil end
end
-- every frame (08_frame): each used control - held till the hand's on it, then let go and followed; nobody going for
-- it: let go at once. posing: the control pose mode has picked (and the end it's shown at)
function ctlFrame(veh, dt, posing, poseT, poseEnd)
  local C = ctlOf(veh)
  ctlWatch(veh)
  local R = state.reach
  local now = state.time or 0
  local rangeF = state.barRange and state.barRange.func
  for f, e in pairs(C.byFunc) do
    local m = (f ~= rangeF) and e.mv or nil
    if m and m.phase then
      local onIt = R and R.cur and R.cur.t == e.t and (R.w or 0) > 0
      if m.phase == 'wait' then
        if onIt then m.phase = 'reach'
        elseif now - m.t0 > CTL_WAIT then
          m.phase = 'follow'; m.rate = 50
          pcall(function() veh:queueLuaCommand(senderCmd(string.format('if s.propGo then s.propGo(%q, 50) end', f))) end)
        end
      end
      if m.phase == 'reach' and ((R and R.cur and R.cur.t == e.t and (R.w or 0) >= 0.95) or now - m.t0 > 1.4) then
        m.phase, m.rate = 'follow', CTL_RATE
        pcall(function() veh:queueLuaCommand(senderCmd(string.format('if s.propGo then s.propGo(%q, %.2f) end', f, CTL_RATE))) end)
      end
      -- (the car side says how it goes, and when it's over - no word for a while: over)
      if m.phase == 'follow' and now - (m.msgT or now) > 2 then m.phase = nil end
    end
    -- pose mode: the picked control shown at the end being posed
    local want = (posing and poseT == e.t and e.prop) and ((poseEnd == 'b') and 1 or 0) or nil
    if want ~= e.poseShown then
      e.poseShown = want
      e.mv = e.mv or { val = 0 }
      if want then e.mv.val = want end
      pcall(function() veh:queueLuaCommand(senderCmd(string.format('if s.propPose then s.propPose(%q, %s) end', f, want and tostring(want) or 'nil'))) end)
    end
  end
end

-- (pose mode / the studio: this car's controls, its picked one)
function ctlList(veh)
  local C = veh and ctlOf(veh)
  local out = {}
  for _, e in ipairs(C and C.list or {}) do
    out[#out + 1] = { t = e.t, name = e.name, group = e.group, moves = e.prop ~= nil, id = e.id, touch = e.gesture }
  end
  return out
end
function ctlEntry(t) local C = state.ctl; return C and C.byT[t] end
