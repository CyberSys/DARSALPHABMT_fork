-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 6: cabin controls: reaching / leaning for switches, bound key / controller buttons
-- Loaded by lua/ge/extensions/driverArms.lua; all parts share one environment, so a name
-- defined at the top level of one part is visible in all the others.
local abs, min, max, sin, cos, rad, sqrt, pi, floor = math.abs, math.min, math.max, math.sin, math.cos, math.rad, math.sqrt, math.pi, math.floor
local atan2 = math.atan2 or math.atan
local pairs, ipairs, type, tostring, tonumber, pcall, setmetatable, next, select = pairs, ipairs, type, tostring, tonumber, pcall, setmetatable, next, select
local math, table, string = math, table, string

-- Cabin controls (BeamNG vehicle triggers): which control is hovered / held, as a car-local
-- point. Returns {out = 1 (left hand) | 2 (right hand), w, target, press} or nil.
-- (a control's place in the car: as it is with the car slow - kept, and used while it's going faster. A control's
-- middle and the car's nodes are taken at different moments: going fast, it came out as far behind as the car goes
-- in a frame - at 145 km/h over half a metre, his hand went for his chest. Controls don't move in the cab)
TRIG_WARM_AFTER = 2                      -- (s after a car's set up: its controls' places all taken then, if it's still - the game
                                         -- hadn't put them in place yet as it was set up)
TRIG_STILL = 3                           -- (m/s: slower than this, a control's place taken as it is - and kept)
trigLocalCache = {}                      -- 'vid:t' -> its place in the car (left, back, up from the reference node)
function triggerCenterLocal(v, t, ref, L, B, U)
  local vo = getObjectByID and getObjectByID(v)
  local key = tostring(v) .. ':' .. tostring(t)
  local okV, spd = pcall(function() return vec3(vo:getVelocity()):length() end)
  local slow = not (okV and spd) or spd < TRIG_STILL
  if not slow and trigLocalCache[key] then return trigLocalCache[key] end
  local tr = vo and vo.getTrigger and vo:getTrigger(t)
  local c = tr and tr:getCenter()
  if not c then return nil end
  local d = vec3(c.x, c.y, c.z) - ref
  local lc = vec3(d:dot(L), d:dot(B), d:dot(U))
  if slow then trigLocalCache[key] = lc end
  return lc
end
-- (every control of the car taken while it's still - 03_vehicle, as the car's set up: before it gets going)
function triggerCacheWarm(veh, ref, L, B, U)
  local vid = veh:getId()
  local vmd = core_vehicle_manager and core_vehicle_manager.getVehicleData(vid)
  for t in pairs(vmd and vmd.vdata and vmd.vdata.triggers or {}) do pcall(triggerCenterLocal, vid, t, ref, L, B, U) end
end
-- How a control is used, from its trigger id and the input actions it is linked to (built from
-- the triggers of every stock vehicle). 'ignore' = outside the cab (hood catch, tailgate,
-- cargo/rear doors, fifth wheel, hitches, rollback bed...), never reached for.
EXTERIOR = { 'hoodcatch', 'hoodlatch', 'tailgate', 'trunk', 'decklid', 'hatch', 'spareholder', 'cargodoor',
  'barndoor', 'sidedoor', 'door_rear', 'cabinet_door', 'sleeper_door', 'batterybox', 'compartment_door', 'fifthwheel',
  'gooseneck', 'towhitch', 'pintle', 'bullbar', 'cabtilt', 'tiltup', 'tiltdown', 'extend', 'retract', 'dumptailgate',
  'folding_step', 'catwalk', 'canopy_hood', 'luggage', 'prisonbus', 'door_rr', 'door_rl', 'latch_rr', 'latch_rl',
  'lock_rr', 'lock_rl', 'lock_s_', 'latch_s_', 'doorlocks_r', 'bedcover', 'boxdoor' }
DRIVETRAIN_CTRL = { 'transfercase', 'rangebox', 'range_box', 'lowrange', 'highrange', 'difflock', 'diff_lock', 'lockdiff', 'locker',
  'locking', '4wd', 'awd', '2wd', 'drivemode', 'drivetrain', 'transmission', 'gearbox', 'gearmode', 'shifter', 'shiftup', 'shiftdown',
  'gearup', 'geardown', 'splitter', 'pto' }
-- the controls only ever pressed and let go (not held on to - the horn, a key turned and held, a handle):
-- a hand still pressing one after REACH_CLICK_MAX lets go of it
REACH_CLICK_MAX = 1.0
REACH_SHORT_PRESS = { point = true, visorUp = true, visorDown = true, grab = true, stalkUp = true, stalkDown = true }
function classifyTrigger(id, actions)
  local idl = tostring(id or ''):lower()
  local a = table.concat(actions, ' '):lower()
  local inside = idl:find('int') ~= nil or idl:find('_in$') ~= nil
  for _, k in ipairs(EXTERIOR) do if a:find(k, 1, true) then return 'ignore' end end
  if a == 'canopy' then return 'ignore' end
  if a == '' then return 'point' end
  if a:find('toggle_doors', 1, true) then return 'point' end      -- bus door button on the dash
  if a:find('startermotor', 1, true) or a:find('ignitionlevel', 1, true) then return 'key' end
  if a:find('door', 1, true) or a:find('hoodrelease', 1, true) or a:find('canopy_door', 1, true) then
    return inside and 'pull' or 'ignore'                       -- inside handle: grab and pull; outside: no
  end
  if a:find('sunvisor', 1, true) then return a:find('open', 1, true) and 'visorDown' or 'visorUp' end
  if a:find('parkingbrake', 1, true) or a:find('trailerair', 1, true) or a:find('ptoaxis', 1, true) or a:find('handbrake', 1, true) then return 'pull' end
  -- drivetrain levers and knobs (transfer case, range box, diff locks, the gearbox's own mode / shifter):
  -- taken in the hand - a fist round the lever - not pointed at
  for _, k in ipairs(DRIVETRAIN_CTRL) do if a:find(k, 1, true) then return 'grab' end end
  if a:find('left_signal', 1, true) then return 'stalkDown' end
  if a:find('right_signal', 1, true) then return 'stalkUp' end
  if a:find('horn', 1, true) then return 'palm' end
  return 'point'
end
M._classifyTrigger = classifyTrigger

trigCache = {}
function triggerInfo(v, t)
  local key = tostring(v) .. ':' .. tostring(t)
  local ci = trigCache[key]
  if ci then return ci end
  local vmd = core_vehicle_manager and core_vehicle_manager.getVehicleData(v)
  local vd = vmd and vmd.vdata
  local tr = vd and vd.triggers and vd.triggers[t]
  local actions = {}
  local links = vd and vd.triggerEventLinksDict and vd.triggerEventLinksDict[t]
  if type(links) == 'table' then
    for _, list in pairs(links) do
      if type(list) == 'table' then
        for _, l in pairs(list) do
          if type(l) == 'table' then actions[#actions + 1] = tostring(l.inputAction or l.targetEvent or '') end
        end
      end
    end
  end
  local id = tr and (tr.id or tr.name) or tostring(t)
  ci = { id = tostring(id), actions = actions, gesture = classifyTrigger(id, actions) }
  trigCache[key] = ci
  return ci
end


-- How much the torso leans / slides to get a hand (out: 1 = left, 2 = right) to a point:
--   short zone : up to reachShort from the shoulder -> arm, and only the lean it takes
--   long zone  : out to reachLong the lean grows to full (LEAN_FWD / LEAN_SIDE), but
--                always at least what it takes to reach; then slide forward in the seat
--   close zone : a point right beside / behind the shoulder (e.g. the driver-side door
--                handle) -> lean away, turn toward it and bring the elbow out and down
-- Body motion toward a control, all automatic. The reaching side does what a real driver
-- does, in this order, only as far as it takes:
--   1. turn the shoulders toward it and lean a little toward that side (the wheel hand's
--      shoulder goes BACK, so the body never folds into the steering wheel)
--   2. slide forward in the seat a bit
--   3. bend forward - in the short zone only a few degrees; in the long zone more, but never
--      so far that the chest gets near the steering wheel
-- Controls right beside the shoulder (driver-door handle): lean away and turn toward it.
TWIST_MAX, SIDE_MAX = 15, 15          -- deg (sideways lean grows to SIDE_BIG for controls off to the side)
SIDE_BIG = 45
SLIDE_MAX = 0.15                      -- m
FWD_SHORT, FWD_LONG = 8, 40           -- forward bend allowed in the short / long zone (deg)
WHEEL_CLEAR = 0.33                    -- chest stays at least this far behind the wheel centre (m)
SH_STRETCH, SH_STRETCH_MAX = 0.05, 0.12   -- shoulder reaching out on its own; more when reaching far (m)
OTHER_STRETCH = 0.10                  -- leaning far: the wheel hand stays on the wheel, its shoulder may give this much (m)
HAND_EXT = { point = 0.17, stalkUp = 0.15, stalkDown = 0.15, key = 0.15 }   -- wrist -> what touches the control
CLOSE_DIST, CLOSE_LEAN, CLOSE_TWIST = 0.30, 15, 15
function leanToward(anim, target, out, ws, trunkH, noClose, gesture)
  local d = { recline = 0, lean = 0, twist = 0, dx = 0, dy = 0, close = 0 }
  local lp = state.lastPose
  local arms = lp and lp.arms
  if not (arms and arms[1] and arms[2] and arms[out] and arms[out].shPre and lp.wf) then return d end
  local wc = lp.wf.wc
  local bodyOff = vec3(cfg.acBodySide, -cfg.acBodyFwd, cfg.acBodyUp) + state.seat
  local shPre, midPre = arms[out].shPre, (arms[1].shPre + arms[2].shPre) * 0.5
  local saved = { dynTorso.recline, dynTorso.lean, dynTorso.twist, dynTorso.dx, dynTorso.dy, dynTorso.dz }
  local function pose(fwdDeg, leanDeg, twistDeg, slide, hz)
    dynTorso.recline, dynTorso.lean, dynTorso.twist = -fwdDeg, leanDeg, twistDeg
    dynTorso.dx, dynTorso.dy, dynTorso.dz = hz.x * slide, hz.y * slide, 0
    local X = torsoXform(anim, wc, bodyOff, cfg)
    return X.P(shPre), X.P(midPre)
  end
  local ok, err = pcall(function()
    local lens = anim.armLength.L
    local reachBase = lens[1] + lens[2] - 0.02 + (HAND_EXT[gesture or ''] or 0.09)
    local reachLen = reachBase + SH_STRETCH
    local zero = vec3(0, 0, 0)
    local S0, M0 = pose(0, 0, 0, 0, zero)
    local toT = target - S0
    local dist = toT:length()
    local hz = vec3(toT.x, toT.y, 0)
    hz = hz:length() > 1e-4 and hz * (1 / hz:length()) or vec3(0, -1, 0)
    if hz.y > 0 then hz = vec3(hz.x, 0, 0); hz = hz:length() > 1e-4 and hz * (1 / hz:length()) or vec3(0, -1, 0) end  -- never slide backward
    -- which way to turn / lean helps (checked on the real body)
    local function better(a, b) return (a - target):length() < (b - target):length() end
    local tw = better((pose(0, 0, 10, 0, zero)), (pose(0, 0, -10, 0, zero))) and 1 or -1
    local ln = better((pose(0, 10, 0, 0, zero)), (pose(0, -10, 0, 0, zero))) and 1 or -1
    -- how far to turn: the wheel hand's arm must not get over-stretched by it
    local oth = arms[out == 1 and 2 or 1]
    local othLen = lens[1] + lens[2]
    local sideways = math.abs(hz.x)                           -- 0 = straight ahead, 1 = straight to the side
    local SD = SIDE_MAX + (SIDE_BIG - SIDE_MAX) * clampN((sideways - 0.3) / 0.5, 0, 1)
    local twMax, sdMax, fwdMax
    local short = cfg.reachShort or 0.65
    local long = max(cfg.reachLong or 1.0, short + 0.05)
    local zt = clampN((dist - short) / (long - short), 0, 1)
    local minY = wc.y + WHEEL_CLEAR
    local function setup(othStretch)
      twMax, sdMax = TWIST_MAX, SD
      if oth and oth.shPre and oth.wrist then
        local function othPos(k)
          dynTorso.recline, dynTorso.lean, dynTorso.twist, dynTorso.dx, dynTorso.dy, dynTorso.dz = 0, SD * ln * k, TWIST_MAX * tw * k, 0, 0, 0
          return torsoXform(anim, wc, bodyOff, cfg).P(oth.shPre)
        end
        local limit = max(othLen + othStretch, (othPos(0) - oth.wrist):length() + othStretch)
        local function okK(k) return (othPos(k) - oth.wrist):length() <= limit end
        if not okK(1) then
          local lo, hi = 0, 1
          for _ = 1, 10 do local mid = (lo + hi) * 0.5; if okK(mid) then lo = mid else hi = mid end end
          twMax, sdMax = TWIST_MAX * lo, SD * lo
        end
      end
      -- forward bend allowed: short zone a little, long zone more, never into the wheel
      fwdMax = FWD_SHORT + (FWD_LONG - FWD_SHORT) * zt
      local function chestOk(f)
        local _, m = pose(f, sdMax * ln, twMax * tw, SLIDE_MAX, hz)
        if m.y < minY then return false end
        -- the wheel hand's elbow must not fold up (shoulder coming at the hand on the wheel)
        if oth and oth.shPre and oth.wrist then
          local Xo = torsoXform(anim, wc, bodyOff, cfg)
          if (Xo.P(oth.shPre) - oth.wrist):length() < 0.32 then return false end
        end
        return true
      end
      if not chestOk(0) then fwdMax = 0
      elseif not chestOk(fwdMax) then
        local lo, hi = 0, fwdMax
        for _ = 1, 10 do local mid = (lo + hi) * 0.5; if chestOk(mid) then lo = mid else hi = mid end end
        fwdMax = lo
      end
    end
    setup(0.02)
    -- effort 0..1: turn toward it + shoulder out, then lean to that side, slide, bend forward
    local function at(e)
      local a = clampN(e / 0.3, 0, 1)
      local b = clampN((e - 0.2) / 0.45, 0, 1)
      local sl = clampN((e - 0.45) / 0.25, 0, 1)
      local c = clampN((e - 0.65) / 0.35, 0, 1)
      return fwdMax * c, sdMax * ln * b, twMax * tw * a, SLIDE_MAX * sl, SH_STRETCH + (SH_STRETCH_MAX - SH_STRETCH) * clampN((e - 0.45) / 0.4, 0, 1)
    end
    -- how far past what the arm (with the shoulder pushed out) can do
    local function shortBy(e) local f, l, t, sl, st = at(e); local S = pose(f, l, t, sl, hz); return (S - target):length() - (reachBase + st) end
    -- a long lean that the body can't make with the wheel hand's shoulder in place: the wheel
    -- hand stays on the wheel and its shoulder gives a little
    if shortBy(1) > 0 then setup(OTHER_STRETCH) end
    local e = 0
    if shortBy(0) > 0 then
      if shortBy(1) > 0 then e = 1
      else
        local lo, hi = 0, 1
        for _ = 1, 14 do local mid = (lo + hi) * 0.5; if shortBy(mid) > 0 then lo = mid else hi = mid end end
        e = hi
      end
    end
    d.unreach = shortBy(e) > 0.04
    local f, l, t, sl = at(e)
    d.recline, d.lean, d.twist = -f * ws, l * ws, t * ws
    d.dx, d.dy = hz.x * sl * ws, hz.y * sl * ws
    if not noClose then
      local cNear = clampN((CLOSE_DIST - dist) / CLOSE_DIST * 2, 0, 1)
      local behind = clampN((toT.y + 0.10) / 0.20, 0, 1)
      local outward = clampN(math.abs(toT.x) / 0.15, 0, 1) * ((toT.x * (out == 1 and 1 or -1)) > 0 and 1 or 0.4)
      local c = max(cNear, behind * outward * clampN((0.65 - dist) / 0.2, 0, 1)) * ws
      d.close = c
      if c > 0 then
        local sgn = (toT.x >= 0) and 1 or -1
        d.recline, d.lean, d.twist, d.dx, d.dy = d.recline * (1 - c), d.lean * (1 - c) - sgn * CLOSE_LEAN * c, d.twist * (1 - c) + sgn * CLOSE_TWIST * c, d.dx * (1 - c), d.dy * (1 - c)
      end
    end
  end)
  dynTorso.recline, dynTorso.lean, dynTorso.twist, dynTorso.dx, dynTorso.dy, dynTorso.dz = saved[1], saved[2], saved[3], saved[4], saved[5], saved[6]
  if not ok then log('W', logTag, 'Reach lean failed: ' .. tostring(err)) end
  return d
end
M._leanToward = function(...) return leanToward(...) end

-- the aim on the control he's reaching for, kept as the camera moves with his lean (updateReach)
REACH_READY_BACK = 0.07                  -- only aimed at: the hand this far short of the control (m) ...
REACH_READY_SKIN = false                 -- (the skinned driver held short / low too - his hand hid the control after all)
REACH_READY_DOWN = 0.10                  -- ... and this far below the line from the eye to it (m)
REACH_AIM_TOL = 0.04                     -- the aim still passes this near (m) where it was on the control
REACH_AIM_MOUSE = 4                      -- the cursor moved this far (px): a new aim, not the lean
local function camLeanWorld()
  local b, sm = state.camBasis, state.camLeanSm
  if not (b and sm and state.camLeanT and state.time - state.camLeanT < 0.5) then return vec3(0, 0, 0) end
  return b.L * sm.x + b.B * sm.y + b.U * sm.z
end
local function mousePos()
  local okM, mp = pcall(function() return im and im.GetIO().MousePos end)
  if okM and mp then return mp.x, mp.y end
  return nil
end
function reachAimRemember(R, ref, L, B, U)
  local vt = core_vehicleTriggers
  local h = vt and vt.state and vt.state.hoveredHitPosWorld
  if not (h and h.x and core_camera and core_camera.getPosition) then return end
  local _p = DARS_CUR_PLAYER or 0
  local hw = vec3(h.x, h.y, h.z)
  -- (the control's own middle, not the game's hover point: that's its 20-a-second raycast, from where the car was a
  -- moment ago - moving, it jumped about on the car tens of cm, and the view, turned to keep it under the cursor,
  -- shook with it. The ignition key, the wiper stalk...)
  if R.cur and triggerCenterLocal then
    local okC, c = pcall(triggerCenterLocal, R.cur.v, R.cur.t, ref, L, B, U)
    if okC and c then hw = ref + L * c.x + B * c.y + U * c.z end
  end
  local eye0 = darsCamPos(_p) - camLeanWorld()
  local d = hw - eye0
  local n = d:length()
  if n < 1e-4 then return end
  d = d * (1 / n)
  local f, r, u = darsCamFwd(_p), darsCamRight(_p), darsCamUp(_p)
  local rel = hw - ref
  local mx, my = mousePos()
  R.aim = { a = d:dot(r), b = d:dot(f), c = d:dot(u), hit = vec3(rel:dot(L), rel:dot(B), rel:dot(U)),
            cursor = vt.state.useCursorCoordinates and true or false, mx = mx, my = my }
end
function reachAimKeeps(R, ref, L, B, U)
  local A = R.aim
  local vt = core_vehicleTriggers
  if not (A and core_camera and core_camera.getPosition) then return false end
  local _p = DARS_CUR_PLAYER or 0
  if (vt and vt.state and vt.state.useCursorCoordinates and true or false) ~= A.cursor then return false end
  if A.cursor then
    local mx, my = mousePos()
    if mx and A.mx and math.sqrt((mx - A.mx) ^ 2 + (my - A.my) ^ 2) > REACH_AIM_MOUSE then return false end
  end
  local f, r, u = darsCamFwd(_p), darsCamRight(_p), darsCamUp(_p)
  local dir = r * A.a + f * A.b + u * A.c
  local eye0 = darsCamPos(_p) - camLeanWorld()
  local p = ref + L * A.hit.x + B * A.hit.y + U * A.hit.z          -- where the aim was on the control, as the car is now
  local v = p - eye0
  local along = v:dot(dir)
  if along <= 0 then return false end
  return (v - dir * along):length() <= REACH_AIM_TOL
end

-- the control the game itself has under the aim: its hover point is that control's middle (core_vehicleTriggers) -
-- taken by the game only now and then: moving, between its updates the point is left where the car was, and the
-- control nearest it was another one behind. So: only a control whose middle is right on the point - this frame or
-- the last (the game updated it then) - and that one kept until the game's point goes or lands on another
HOVER_MATCH = 0.02                       -- (m: a control's middle this near the game's hover point is it)
function hoveredFromGame(hp)
  if not (hp and hp.x and state.vid) then state.hoverStick = nil; return nil end
  local veh = getObjectByID and getObjectByID(state.vid)
  if not veh then return nil end
  local HL = state.hoverList
  if not HL or HL.vid ~= state.vid or state.time - HL.at > 5 then
    local vmd = core_vehicle_manager and core_vehicle_manager.getVehicleData(state.vid)
    local ids = {}
    for t in pairs(vmd and vmd.vdata and vmd.vdata.triggers or {}) do ids[#ids + 1] = t end
    HL = { vid = state.vid, at = state.time, ids = ids, prev = {} }
    state.hoverList = HL
  end
  local p = vec3(hp.x, hp.y, hp.z)
  local now, best, bd = {}, nil, nil
  for _, t in ipairs(HL.ids) do
    local tr = veh:getTrigger(t)
    local c = tr and tr:getCenter()
    if c then
      local cw = vec3(c.x, c.y, c.z)
      now[t] = cw
      for _, w in ipairs({ cw, HL.prev[t] }) do
        if w then
          local d = (w - p):length()
          if d < HOVER_MATCH and (not bd or d < bd) then best, bd = t, d end
        end
      end
    end
  end
  HL.prev = now
  if best ~= nil then state.hoverStick = { v = state.vid, t = best } end
  return state.hoverStick
end

updateReach = function(veh, ref, L, B, U, dt)
  local R = state.reach
  if not R then R = { w = 0, hoverT = 0, holdT = 99, pressT = 99, out = nil, target = nil, rayT = 0 }; state.reach = R end
  local vt = core_vehicleTriggers
  local tgt, info
  local function same(a, b) return a and b and a.v == b.v and a.t == b.t end
  R.sticky = false
  if vt and vt.state then
    local hasRay = be and be.triggerRaycastClosest ~= nil
    local used = vt.state.currentlyUsedTrigger
    -- (a switch clicked in the cabin - a visor, a button, a lever: pressed and let go. The game can leave it
    -- 'in use' after the click - a toggle that moved out from under the cursor, the mouse-up lost - and the
    -- hand stayed pressed on it till the car was reset. Held longer than REACH_CLICK_MAX: let go of)
    if used and used.v == state.vid then
      local key = tostring(used.v) .. ':' .. tostring(used.t)
      if R.usedKey ~= key then R.usedKey, R.usedT, R.usedDone = key, 0, nil end
      R.usedT = (R.usedT or 0) + dt
      if R.usedDone then used = nil
      elseif R.usedT > REACH_CLICK_MAX then
        local gi = triggerInfo(used.v, used.t)
        if gi and REACH_SHORT_PRESS[gi.gesture] then
          R.usedDone = true
          log('I', logTag, string.format('Reach: %s (%s) still "in use" %.1f s after the click - the hand let go of it', tostring(gi.id), tostring(gi.gesture), R.usedT))
          used = nil
        end
      end
    else R.usedKey, R.usedT, R.usedDone = nil, 0, nil end
    local raw
    R.held = false
    R.forced = false
    -- a bound button (key / controller) used a control: go there, press it, come back
    local b = R.bound
    local bActive = false
    if b then
      local now = state.time
      if b.v ~= state.vid then bActive = false
      elseif not b.pressed then bActive = now - b.t0 < 1.5                  -- never got there (out of reach)
      elseif b.momentary and not b.released then
        -- (its key's release never came: a switch is let go of after REACH_CLICK_MAX, anything else 15 s)
        local gi = triggerInfo(b.v, b.t)
        bActive = now - b.pressedAt < ((gi and REACH_SHORT_PRESS[gi.gesture]) and REACH_CLICK_MAX or 15)
      else
        local endT = max(b.released or 0, b.pressedAt + (cfg.pressTime or 0.25)) + (cfg.boundHold or 0.35)
        bActive = now < endT
      end
      if not bActive then
        if same(R.cur, b) then R.cur, R.lostT = nil, 0 end
        R.bound = nil
      end
    end
    if used and used.v == state.vid then
      raw = { v = used.v, t = used.t }; R.held = true
      if not R.wasHeld then state.trigClickT = state.time end
    elseif bActive then
      raw = { v = b.v, t = b.t }; R.forced = true
    elseif vt.state.hoveredHitPosWorld and hasRay then
      -- which control is under the cursor (same raycast the game uses, 20 times a second)
      R.rayT = (R.rayT or 0) - dt
      if R.rayT <= 0 then
        R.rayT = 0.05
        local okH, hit = pcall(function()
          return be:triggerRaycastClosest(vt.getTriggerRaycastDistance and vt.getTriggerRaycastDistance() or 50, vt.state.useCursorCoordinates)
        end)
        R.hit = okH and hit and hit.v and hit.t and { v = hit.v, t = hit.t } or nil
        R.rayOwn = R.hit ~= nil
      end
      -- (our own raycast found nothing while the game's did - the Percheron: the control the game has, looked at every
      -- frame so its own updates are caught)
      if not R.rayOwn then
        local okG, g = pcall(hoveredFromGame, vt.state.hoveredHitPosWorld)
        R.hit = (okG and g) or nil
      end
      raw = R.hit
    else
      R.hit, R.rayOwn, state.hoverStick = nil, nil, nil
    end
    if raw and raw.v ~= state.vid then raw = nil end
    -- (the driver camera follows his lean - and the game picks what's under the aim from where the camera is
    -- now: leaning in took the control out from under it, he let go, sat back, it was under it again... a loop.
    -- So: aimed at from where the eye was before the lean - the same aim (the crosshair's, or the cursor's
    -- if it hasn't moved), from the un-leaned eye - still on the control he's reaching for: still on it)
    if R.cur and not R.held and not R.forced then
      if raw and same(raw, R.cur) then pcall(reachAimRemember, R, ref, L, B, U)
      elseif R.w > 0 and R.aim then
        local okK, keep = pcall(reachAimKeeps, R, ref, L, B, U)
        if okK and keep then raw = { v = R.cur.v, t = R.cur.t } end
      end
    end
    R.wasHeld = R.held
    if hasRay or R.held or R.forced then
      -- lock onto ONE control: follow its live position every frame (not the 20 Hz world
      -- point, which lags a moving car), ignore short hover dropouts, and only switch to a
      -- different control once the cursor has clearly stayed on it
      R.sticky = true
      if raw then
        R.lostT = 0
        if same(raw, R.cur) then
          R.candT = 0
        else
          if same(raw, R.cand) then R.candT = (R.candT or 0) + dt else R.cand, R.candT = raw, dt end
          local need = R.cur and (cfg.reachSwitch or 0.2) or (cfg.reachDelay or 0.12)
          if R.held or R.forced or R.candT >= need then R.cur, R.cand, R.candT = raw, nil, 0 end
        end
      else
        -- short dropout: keep the current control and any candidate (their timers keep running)
        R.lostT = (R.lostT or 0) + dt
        if R.cand then
          R.candT = (R.candT or 0) + dt
          if R.lostT > 0.15 then R.cand, R.candT = nil, 0 end
        end
        if R.lostT > (cfg.reachHold or 0.5) then R.cur = nil end
      end
      R.ctlE, R.ctlK = nil, 0
      if R.cur then
        tgt = triggerCenterLocal(R.cur.v, R.cur.t, ref, L, B, U)
        info = triggerInfo(R.cur.v, R.cur.t)
        if not tgt then R.cur = nil end
        -- (this control's own pose, and a moving one's point carried with it - 38_controls)
        if tgt and ctlTarget then
          local okT, t2, k2, e2 = pcall(ctlTarget, veh, R.cur.t, ref, L, B, U, tgt)
          if okT and t2 then tgt, R.ctlK, R.ctlE = t2, k2 or 0, e2 end
          -- (the handlebar car's range lever: no reach for its middle - its own hand goes on it as posed, High / Low -
          -- 36_handlebar - held there while it's hovered / clicked)
          local BR = state.barRange
          if R.ctlE and R.ctlE.prop and BR and BR.func ~= '' and R.ctlE.prop.func == BR.func and barOn and barOn() then
            tgt, R.ctlE = nil, nil
            state.barRangeHoverT = state.time
            state.reachStatus = 'the range lever: the right hand on it'
          end
        end
      end
    elseif vt.state.hoveredHitPosWorld then
      -- no way to identify controls (older game): use the hovered point as a plain button
      local h = vt.state.hoveredHitPosWorld
      if h.x then local d = vec3(h.x, h.y, h.z) - ref; tgt = vec3(d:dot(L), d:dot(B), d:dot(U)) end
    end
  end
  -- test buttons: a short reach, a long reach, the passenger door
  local T = state.test
  if T and (T.kind == 'reachShort' or T.kind == 'reachLong' or T.kind == 'door') then
    if T.t < (TEST_LEN[T.kind] or 0) then
      if not T.pos then
        local wf0 = state.wfAuto or wheelFrame(vec3, state.camLocal, cfg)
        local mx = isMirrored() and -1 or 1                       -- +x = car left; the console is toward -x
        local out = isMirrored() and 1 or 2                       -- console-side hand
        local Sn0 = (state.neutralSh and state.neutralSh[out]) or (state.camLocal + vec3(-0.18 * mx, 0.12, -0.25))
        local short, long = cfg.reachShort or 0.65, max(cfg.reachLong or 1.25, (cfg.reachShort or 0.65) + 0.05)
        local function nz(v) return v * (1 / max(v:length(), 1e-9)) end
        if T.kind == 'reachShort' then
          T.pos, T.g = Sn0 + nz(vec3(-0.45 * mx, -0.75, -0.35)) * (short * 0.8), 'point'
        elseif T.kind == 'reachLong' then
          T.pos, T.g = Sn0 + nz(vec3(-0.8 * mx, -0.55, -0.25)) * (short + (long - short) * 0.6), 'point'
        else
          local p = vec3(wf0.wc.x - 1.15 * mx, wf0.wc.y + 0.35, wf0.wc.z - 0.10)   -- passenger door handle
          if (p - Sn0):length() > long * 0.97 then p = Sn0 + nz(p - Sn0) * (long * 0.97) end
          T.pos, T.g = p, 'pull'
        end
      end
      tgt, info = T.pos, { id = 'test', gesture = T.g }
    end
  end
  if info and info.gesture == 'ignore' then tgt = nil; state.reachStatus = 'outside the cab: ' .. info.id end
  -- THE HANDBRAKE LEVER'S OWN CONTROL (hovered or clicked): no reach for its middle - the handbrake hand goes on the
  -- lever as you've posed it (at rest / pulled, 08_frame's handbrake hand: state.hbHoverT), and rides it when the
  -- click pulls it. Only a car with a hand lever (a dash knob / switch or a foot pedal: reached for as ever)
  if R.cur and R.cur.v == state.vid then
    local lever = state.hbCandidates and #state.hbCandidates > 0 and state.hbProp ~= false and not state.hbFoot
    if lever then
      local HT = state.hbLeverTrig
      if not HT or HT.vid ~= state.vid or state.time - HT.at > 5 then
        local okT, t = pcall(findHbTrigger, state.vid)
        HT = { vid = state.vid, t = okT and t or nil, at = state.time }
        state.hbLeverTrig = HT
      end
      if HT.t ~= nil and R.cur.t == HT.t then
        tgt = nil
        state.hbHoverT = state.time
        state.reachStatus = 'the handbrake lever: the handbrake hand on it'
      end
    end
  end
  -- reach: arm length + leaning the torso toward the control (up to reachLeanMax)
  local wf = state.wfAuto or wheelFrame(vec3, state.camLocal, cfg)
  local anim = activeAnim and activeAnim() or getAnim(cfg.acAnim)
  local sideOut
  if tgt then
    local natural = (tgt.x > wf.wc.x + (cfg.reachSplit or 0)) and 1 or 2
    -- (the turn signal's stalk: always the hand on its side of the column - the driver's door side - its trigger sits
    -- nearly on the column and the other hand was sent across his body for it)
    local g_ = info and info.gesture
    if g_ == 'stalkUp' or g_ == 'stalkDown' then natural = (isMirrored and isMirrored()) and 2 or 1 end
    local ph = R.ctlE and ctlHandOf and ctlHandOf(R.ctlE.id)                -- (the hand posed for it)
    if ph then natural = ph end
    sideOut = natural
    if R.out and R.target then
      sideOut = R.out
      -- a new control on the other hand's side: bring this hand back first, then use the other
      if natural ~= R.out and (tgt - R.target):length() > 0.15 then R.swapping = true end
    end
  end
  local Sn
  if tgt and anim then
    state.neutralSh = state.neutralSh or {}
    Sn = state.neutralSh[sideOut] or (state.camLocal + vec3(sideOut == 1 and 0.18 or -0.18, 0.12, -0.25))
    local lens = anim.armLength.L
    local arm = lens[1] + lens[2]
    -- what the body can actually do: arm + a little stretch + full lean + sliding forward
    local h = R.trunkH or 0.45
    local maxReach = cfg.reachLong or 1.0                     -- the long reach zone ends here
    if (tgt - Sn):length() > maxReach then tgt = nil; state.reachStatus = 'out of reach: ' .. (info and info.id or '?')
    else
      -- in the zone, but can the body actually get there (without stretching the arm off it)?
      local key = R.cur and (tostring(R.cur.v) .. ':' .. tostring(R.cur.t)) or 'pt'
      if not R.chk or R.chk.key ~= key or state.time - R.chk.t > 0.5 then
        local okC, dC = pcall(leanToward, anim, tgt, sideOut, 1, R.trunkH, true, info and info.gesture or 'point')
        R.chk = { key = key, t = state.time, unreach = okC and dC and dC.unreach }
      end
      if R.chk.unreach then tgt = nil; state.reachStatus = 'out of reach: ' .. (info and info.id or '?') end
    end
  end
  if tgt and R.swapping then
    R.hoverT = R.hoverT + dt; R.holdT = 0
  elseif tgt then
    R.hoverT = R.hoverT + dt; R.holdT = 0
    if not R.target or not R.out then R.out = sideOut end
    -- follow the control; jump straight to a new one only while the hand is still near the wheel
    if R.target and (tgt - R.target):length() > 0.25 and R.w > 0.3 then
      R.target = R.target + (tgt - R.target) * min(1, dt * 6)
    else
      R.target = R.target and (R.target + (tgt - R.target) * min(1, dt * 20)) or tgt
    end
    R.gesture = info and info.gesture or 'point'
    if R.ctlE then
      -- (a moving visor: taken in the hand and ridden down / up with it, not pushed by a set distance)
      if R.ctlE.prop and (R.gesture == 'visorUp' or R.gesture == 'visorDown') then R.gesture = 'grab' end
      if ctlTouchOf then R.gesture = ctlTouchOf(R.ctlE.id, R.gesture) end
    end
    R.label = info and info.id or ''
    state.reachStatus = (R.out == 1 and 'left' or 'right') .. ' hand, ' .. R.gesture .. ': ' .. R.label
  else
    R.hoverT = 0; R.holdT = R.holdT + dt
  end
  local want = (R.hoverT >= (cfg.reachDelay or 0.12) or R.held) or (R.w > 0 and R.holdT < (cfg.reachHold or 0.5))
  if R.holdT >= (cfg.reachHold or 0.5) and not tgt then want = false end
  if R.sticky then want = tgt ~= nil end            -- delay / hold already handled by the lock above
  if R.swapping then want = false end
  -- the hand and the body each move at their own speed (Reach Speed / Lean Speed)
  R.w = clampN(R.w + (want and 1 or -1) * dt * (cfg.reachSpeed or 1) / 0.25, 0, 1)
  R.lw = clampN((R.lw or 0) + (want and 1 or -1) * dt * (cfg.leanSpeed or 1) / 0.25, 0, 1)
  if R.w <= 0 and R.lw <= 0 then
    R.out, R.target, R.swapping = nil, nil, false
    if not tgt and not (state.reachStatus or ''):find('^out') then state.reachStatus = 'idle' end
    -- remember where the shoulders are when not reaching (for the reach test)
    local lp = state.lastPose
    if lp and lp.arms and lp.arms[1] and lp.arms[2] and not (state.hb and (state.hb.w or 0) > 0.01) then
      state.neutralSh = { lp.arms[1].sh0 or lp.arms[1].shoulder, lp.arms[2].sh0 or lp.arms[2].shoulder }
      if lp.legs and lp.legs[1] and lp.legs[2] then
        local hc = (lp.legs[1].hip + lp.legs[2].hip) * 0.5
        R.trunkH = clampN((((lp.arms[1].sh0 or lp.arms[1].shoulder) + (lp.arms[2].sh0 or lp.arms[2].shoulder)) * 0.5 - hc):length(), 0.25, 0.7)
      end
    end
  end
  -- torso while reaching:
  --   arm zone   : within arm length + reachArmZone -> arm only, no lean
  --   lean zone  : beyond that the lean ramps up from 0 to its max over reachLeanRange
  --   close zone : a control right beside / behind the shoulder (e.g. the driver-side door
  --                handle) -> lean away, turn toward it and bring the elbow out and down
  dynTorso.recline, dynTorso.lean, dynTorso.twist, dynTorso.dx, dynTorso.dy = 0, 0, 0, 0, 0
  R.close = 0
  if R.target and R.out and anim then
    -- (with the fingertip's own offset, reachFwd / Side / Up: put far, the body follows it)
    local tgt = R.target + vec3(cfg.reachSide or 0, -(cfg.reachFwd or 0), cfg.reachUp or 0)
    local d = leanToward(anim, tgt, R.out, smooth(R.lw or R.w), R.trunkH, false, R.gesture)
    if d then
      dynTorso.recline, dynTorso.lean, dynTorso.twist, dynTorso.dx, dynTorso.dy = d.recline, d.lean, d.twist, d.dx, d.dy
      R.close = d.close
    end
  end
  -- bound button: press once the hand has arrived
  local bb = R.bound
  if bb and R.forced and not bb.pressed and same(R.cur, bb) and R.w >= 0.9 then
    bb.pressed, bb.pressedAt = true, state.time
    R.pressT = 0
  end
  R.pressT = R.pressT + dt
  local pt = cfg.pressTime or 0.25
  local press = R.pressT < pt and sin(pi * R.pressT / pt) or 0
  if R.held then press = 1 end
  if bb and R.forced and bb.momentary and bb.pressed and not bb.released and R.pressT >= pt * 0.5 then press = 1 end
  if R.w <= 0.001 or not R.target then return nil end
  -- (only aimed at, not clicked: the hand comes up ready just short of the control, below the line from the eye
  -- to it - the game picks the control only where nothing of the car is in front of it, and his hand on it
  -- hid it: the highlight went off, the hand went back, it came on again... Clicked / held, or a key: on it)
  local tgtOut = R.target
  local aimOnly = R.cur and not R.held and not R.forced
  -- (the skinned driver: his hand isn't part of the car, so it doesn't hide the control from the game's pick - the
  -- hand goes right on it as soon as it's aimed at, not short and low. The cut pieces (part of the car): as before)
  if state.skinOn and not REACH_READY_SKIN then aimOnly = false end
  R.aimOnly = R.cur and not R.held and not R.forced
  R.readyK = (R.readyK or 0) + (((aimOnly and R.target) and 1 or 0) - (R.readyK or 0)) * min(1, dt * 8)
  if R.target and R.readyK > 0.001 and state.camLocal then
    local d = R.target - state.camLocal
    local dl = d:length()
    if dl > 0.05 then
      d = d * (1 / dl)
      local down = vec3(0, 0, -1) - d * (-d.z)
      local nl = down:length()
      down = nl > 1e-3 and down * (1 / nl) or vec3(0, 0, -1)
      tgtOut = R.target + (d * -REACH_READY_BACK + down * REACH_READY_DOWN) * R.readyK
    end
  end
  local ce = R.ctlE
  return { out = R.out, w = smooth(R.w), target = tgtOut, press = press, gesture = R.gesture or 'point', close = R.close or 0,
           ctx = ce and ('ctl:' .. tostring(ce.id)) or nil, wrist = (ce and ctlWrist) and ctlWrist(ce.id, R.ctlK or 0) or nil }
end
M._updateReach = function(...) return updateReach(...) end

-------------------------------------------------------------------------------
-- Bound buttons (keyboard / controller bindings): the game runs the action's code directly,
-- with no trigger involved. We tell the vehicle side which functions the cabin controls'
-- actions call; it wraps them and reports back (onBoundAction) -> the driver reaches for
-- the control that action belongs to, leaning like for a hovered control.
-------------------------------------------------------------------------------
NO_ROOT = { controller = true, string = true, math = true, table = true, obj = true, os = true,
  guihooks = true, bdebug = true, pairs = true, ipairs = true, print = true, log = true, dump = true }
NO_PATH = { ['input.event'] = true }            -- also drives steering / pedals every frame

function parseArgs(str)
  str = tostring(str or ''):gsub('^%s+', ''):gsub('%s+$', '')
  if str == '' then return {}, nil end
  local out, valueArg = {}, nil
  for a0 in (str .. ','):gmatch('([^,]*),') do
    local a = a0:gsub('^%s+', ''):gsub('%s+$', '')
    local q = a:match('^"(.*)"$') or a:match("^'(.*)'$")
    if q then out[#out + 1] = q
    elseif a == 'VALUE' then out[#out + 1] = '*'; valueArg = #out
    elseif tonumber(a) then out[#out + 1] = string.format('%g', tonumber(a))
    elseif a == 'true' or a == 'false' then out[#out + 1] = a
    else out[#out + 1] = '*' end                    -- VEHICLEID, variables, expressions
  end
  return out, valueArg
end

-- the vehicle-side functions an action's code calls (simple forms only)
function parseActionCalls(src)
  src = tostring(src or '')
  local calls = {}
  local rest = src
  rest = rest:gsub("getControllersByType%(%s*['\"]([%w_]+)['\"]%s*%)%s*%)%s*do%s+[%w_]+[%.:]([%w_]+)%(([^()]*)%)", function(ty, fn, args)
    local a, va = parseArgs(args)
    calls[#calls + 1] = { ctype = ty, fn = fn, args = a, valueArg = va }
    return ' '
  end)
  rest = rest:gsub("getController%a*%(%s*['\"]([%w_]+)['\"]%s*%)[%.:]([%w_]+)%(([^()]*)%)", function(name, fn, args)
    local a, va = parseArgs(args)
    calls[#calls + 1] = { ctrl = name, fn = fn, args = a, valueArg = va }
    return ' '
  end)
  -- plain value toggles (electrics.values.x = ...): the vehicle side watches the value
  for name in rest:gmatch("electrics%.values%.([%w_]+)%s*=[^=]") do
    calls[#calls + 1] = { watch = name }
  end
  rest = rest:gsub("electrics%.values%.[%w_]+%s*=[^=]", ' ')
  for pre, path, args in rest:gmatch("([^%w_%.%)%]:]?)([%a_][%w_]*%.[%w_%.]*[%w_])%(([^()]*)%)") do
    local root = path:match('^[^%.]+')
    if pre ~= '.' and not NO_ROOT[root] and not NO_PATH[path] then
      local a, va = parseArgs(args)
      calls[#calls + 1] = { path = path, args = a, valueArg = va }
    end
  end
  return calls
end
M._parseActionCalls = parseActionCalls

function luaLiteral(v)
  local t = type(v)
  if t == 'string' then return string.format('%q', v) end
  if t == 'number' or t == 'boolean' then return tostring(v) end
  if t ~= 'table' then return 'nil' end
  local parts = {}
  local n = #v
  for i = 1, n do parts[#parts + 1] = luaLiteral(v[i]) end
  local keys = {}
  for k in pairs(v) do if type(k) == 'string' then keys[#keys + 1] = k end end
  table.sort(keys)
  for _, k in ipairs(keys) do parts[#parts + 1] = k .. '=' .. luaLiteral(v[k]) end
  return '{' .. table.concat(parts, ',') .. '}'
end

function actionDef(vd, lnk)
  local name = tostring(lnk.inputAction or '')
  if name == '' then return nil end
  local plain = name:gsub('^common:', '')
  if vd.inputActions and (vd.inputActions[name] or vd.inputActions[plain]) and (lnk.namespace ~= 'common' or lnk.commonLua) then
    return vd.inputActions[name] or vd.inputActions[plain], plain
  end
  local okA, all = pcall(function() return core_input_actions and core_input_actions.getActiveActions() end)
  if okA and type(all) == 'table' then
    return all[plain] or all[name] or (state.model and all[state.model .. '__' .. plain]), plain
  end
  return nil, plain
end

function buildBoundHooks(vid)
  local list, map = {}, {}
  local vmd = core_vehicle_manager and core_vehicle_manager.getVehicleData(vid)
  local vd = vmd and vmd.vdata
  if not (vd and vd.triggerEventLinksDict) then return nil end
  for k in pairs(trigCache) do if k:find('^' .. tostring(vid) .. ':') then trigCache[k] = nil end end
  for t, perAction in pairs(vd.triggerEventLinksDict) do
    local info = triggerInfo(vid, t)
    if info.gesture ~= 'ignore' and type(perAction) == 'table' then
      for _, links in pairs(perAction) do
        for _, lnk in pairs(type(links) == 'table' and links or {}) do
          if type(lnk) == 'table' then
            local def, plain = actionDef(vd, lnk)
            local pl = tostring(plain or ''):lower()
            if def and not pl:find('parkingbrake', 1, true) and not pl:find('handbrake', 1, true)
              and (def.ctx == nil or def.ctx == 'vlua') then
              for _, ph in ipairs({ { 'onDown', 'down' }, { 'onUp', 'up' }, { 'onChange', 'change' } }) do
                if type(def[ph[1]]) == 'string' then
                  for _, c in ipairs(parseActionCalls(def[ph[1]])) do
                    c.key = #list + 1
                    c.phase = c.watch and 'down' or ph[2]
                    list[#list + 1] = c
                    map[c.key] = { v = vid, t = t, action = plain, momentary = type(def.onUp) == 'string' and type(def.onDown) == 'string' }
                  end
                end
              end
            end
          end
        end
      end
    end
  end
  state.boundMap = { vid = vid, map = map, n = #list }
  local names, seen = {}, {}
  for _, e in pairs(map) do if not seen[e.action] then seen[e.action] = true; names[#names + 1] = e.action end end
  table.sort(names)
  state.boundStatus = (#names > 0) and ('watching ' .. #names .. ' actions (' .. table.concat(names, ', ') .. ')')
    or 'this car has no cabin controls for key / controller actions'
  log('I', logTag, 'Key / controller buttons: ' .. state.boundStatus)
  return list
end

function sendBoundHooks(veh)
  if not veh then return end
  local vid = veh:getId()
  local list = (cfg.reachTriggers and cfg.reachBound ~= false) and buildBoundHooks(vid) or {}
  if not list then state.boundStatus = 'car data not ready yet'; return end
  if not (cfg.reachTriggers and cfg.reachBound ~= false) then state.boundStatus = 'off' end
  veh:queueLuaCommand(senderCmd('if s.setBoundHooks then s.setBoundHooks(' .. luaLiteral(list) .. ') end'))
  state.boundSentAt = state.time
  state.boundSentCfg = cfg.reachTriggers and cfg.reachBound ~= false
end
M._sendBoundHooks = sendBoundHooks

-- trucks / buses (and a few others) have the parking brake as a dash knob / switch with
-- its own cabin control: the handbrake button then reaches for that control (with lean)
function findHbTrigger(vid)
  local vmd = core_vehicle_manager and core_vehicle_manager.getVehicleData(vid)
  local vd = vmd and vmd.vdata
  if not (vd and vd.triggerEventLinksDict) then return nil end
  local veh = getObjectByID and getObjectByID(vid)
  local best, bestD
  for t, perAction in pairs(vd.triggerEventLinksDict) do
    local hit = false
    for _, links in pairs(type(perAction) == 'table' and perAction or {}) do
      for _, lnk in pairs(type(links) == 'table' and links or {}) do
        if type(lnk) == 'table' and tostring(lnk.inputAction or ''):lower():find('parkingbrake', 1, true) then hit = true end
      end
    end
    if hit and triggerInfo(vid, t).gesture ~= 'ignore' then
      local d = 0
      local tr = veh and veh.getTrigger and veh:getTrigger(t)
      local c = tr and tr:getCenter()
      if c and state.camWorld then d = (vec3(c.x, c.y, c.z) - state.camWorld):length() end
      if not bestD or d < bestD then best, bestD = t, d end
    end
  end
  return best
end

-- A GEAR SELECTOR OF BUTTONS (a bus's R / N / D / mode / up / down on the dash): the selector changed, the hand goes
-- to the button for it and presses it (the bound reach, as a key that works a control - updateReach). Which button:
-- the control whose action is that gear (GEAR_BUTTON_WORDS), up / down in the manual mode, the mode button in / out of it
GEAR_BUTTON_WORDS = { R = { 'gearr' }, N = { 'gearn' }, D = { 'geard' }, P = { 'gearp' } }
function gearButtonFor(vid, prevSel, sel)
  local vmd = core_vehicle_manager and core_vehicle_manager.getVehicleData(vid)
  local vd = vmd and vmd.vdata
  if not (vd and vd.triggerEventLinksDict) then return nil end
  sel, prevSel = tostring(sel or ''), tostring(prevSel or '')
  local a, b = sel:match('^[MS](%d+)$'), prevSel:match('^[MS](%d+)$')
  local want
  if a and b then want = (tonumber(a) > tonumber(b)) and { 'shiftup' } or { 'shiftdown' }
  elseif sel:match('^[MS]') or prevSel:match('^[MS]') then want = { 'shiftermode', 'shiftmode', 'gearmode' }
  else want = GEAR_BUTTON_WORDS[sel:upper():sub(1, 1)] end
  if not want then return nil end
  local veh = getObjectByID and getObjectByID(vid)
  local best, bestD
  for t, perAction in pairs(vd.triggerEventLinksDict) do
    local hit = false
    for _, links in pairs(type(perAction) == 'table' and perAction or {}) do
      for _, lnk in pairs(type(links) == 'table' and links or {}) do
        local nm = type(lnk) == 'table' and tostring(lnk.inputAction or ''):lower():gsub('^common:', '') or ''
        for _, w in ipairs(want) do if nm:find(w, 1, true) then hit = true end end
      end
    end
    if hit and triggerInfo(vid, t).gesture ~= 'ignore' then
      local d = 0
      local tr = veh and veh.getTrigger and veh:getTrigger(t)
      local c = tr and tr:getCenter()
      if c and state.camWorld then d = (vec3(c.x, c.y, c.z) - state.camWorld):length() end
      if not bestD or d < bestD then best, bestD = t, d end
    end
  end
  return best
end
function gearButtonPress(vid, prevSel, sel)
  if vid ~= state.vid or not cfg.reachTriggers or state.crash then return false end
  if state.time - (state.trigClickT or -99) < 0.4 then return false end    -- (clicked in the cabin: already on its way)
  local t = gearButtonFor(vid, prevSel, sel)
  if not t then return false end
  local R = state.reach
  if not R then R = { w = 0, hoverT = 0, holdT = 99, pressT = 99, out = nil, target = nil, rayT = 0 }; state.reach = R end
  if R.bound and R.bound.v == vid and R.bound.t == t and not R.bound.released then R.bound.t0, R.bound.pressed = state.time, false; return true end
  R.bound = { v = vid, t = t, t0 = state.time, momentary = false, pressed = false }
  return true
end

function M.onBoundAction(vid, key, phase)
  if vid ~= state.vid or not cfg.reachTriggers or cfg.reachBound == false then return end
  local bm = state.boundMap
  local e = bm and bm.vid == vid and bm.map[key]
  if not e then return end
  if phase ~= 'up' then state.boundStatus = 'last: ' .. tostring(e.action) .. ' -> reaching' end
  local R = state.reach
  if not R then R = { w = 0, hoverT = 0, holdT = 99, pressT = 99, out = nil, target = nil, rayT = 0 }; state.reach = R end
  -- clicked / held through the trigger itself: that path already reaches for it
  if state.time - (state.trigClickT or -99) < 0.4 then
    if phase ~= 'up' then state.boundStatus = 'last: ' .. tostring(e.action) .. ' (clicked in the cabin)' end
    return
  end
  if phase == 'up' then
    if R.bound and R.bound.v == e.v and R.bound.t == e.t then R.bound.released = state.time end
    return
  end
  -- several controls can share one function: keep the nearest one
  if R.bound and state.time - R.bound.t0 < 0.05 and not (R.bound.v == e.v and R.bound.t == e.t) then
    local veh = getObjectByID and getObjectByID(vid)
    local c1 = veh and veh.getTrigger and veh:getTrigger(R.bound.t)
    local c2 = veh and veh.getTrigger and veh:getTrigger(e.t)
    local cam = state.camWorld
    if not (c1 and c2 and cam) then return end
    local p1, p2 = c1:getCenter(), c2:getCenter()
    if (vec3(p2.x, p2.y, p2.z) - cam):length() >= (vec3(p1.x, p1.y, p1.z) - cam):length() then return end
  end
  if R.bound and R.bound.v == e.v and R.bound.t == e.t and not R.bound.released then
    R.bound.t0 = state.time                          -- pressed again while still there
    R.bound.pressed = false
    return
  end
  R.bound = { v = e.v, t = e.t, t0 = state.time, momentary = e.momentary, pressed = false }
end
M._dynTorso = dynTorso

function M.onVehicleTriggersExecuteLink(lnk, value, vehicleId)
  if vehicleId ~= state.vid or not value or value == 0 then return end
  state.trigClickT = state.time
  if state.reach then state.reach.pressT = 0 end
end

M._detectWheel = detectWheel
M._buildLegs = buildLegs
M._buildHead = buildHead
M._torsoXform = torsoXform
M._samplePedals = samplePedals
M._poseFrames = poseFrames
M._allPieces = allPieces
M._ensureMeshes = ensureMeshes
M._ensureProps = ensureProps
M._updateProps = updateProps
M._props = props
M._updateMeshes = updateMeshes
M._setMeshesShown = setMeshesShown
M._destroyMeshes = destroyMeshes
M._state = state
