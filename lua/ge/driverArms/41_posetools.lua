-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 41: POSE TOOLS - the quick way through a car's poses.
--  * CLICK TO PLACE (pose studio): a joint picked, "Click to place", then a click where it should go - on the car
--    where the click lands near the joint (its own model, else its body's triangles), else on the plane through the
--    joint square to the view. Its own settings (the same ones its arrows work) are then worked out: each one
--    tried a little to see how far it moves the joint, then all set together to put it there (a few rounds).
--    The nudge buttons / keys do the same a fixed step at a time along the car's forward / left / up.
--  * HOW FAR OFF: the picked hand / foot from what it holds - the wheel's rim, the gear knob, the pedal.
--  * THE WALK-THROUGH: every position this car has, one after another - the action held, the joint picked, the
--    camera put on it - Next / Back, and Save at the end.
--  * THE CHECK PASS (console: driverArms.checkPass(), or driverArms.checkPass('pickup,etk800'), stop with
--    driverArms.checkPass('stop')): each car spawned in turn, the driver set up, then checked - what was found
--    from the models, hands on the rim, arms / legs stretched straight, the right foot on the gas, a knee in the
--    wheel, the head in the roof, the knob / handbrake in reach - a picture of each and a list of the ones to look
--    at (settings/DARS/checkpass/). The car you were in comes back at the end.
local abs, min, max, sqrt, floor, acos, deg = math.abs, math.min, math.max, math.sqrt, math.floor, math.acos, math.deg
local pairs, ipairs, type, tostring, tonumber, pcall = pairs, ipairs, type, tostring, tonumber, pcall

PT_PLACE_WAIT = 3                        -- (frames: a setting changed, then this long for the pose to follow before it's measured)
PT_PLACE_TOL = 0.003                     -- placed: this near (m)
PT_PLACE_ITERS = 6                       -- rounds at most
PT_NUDGE = 0.005                         -- one nudge (m)
PT_NUDGE_FINE = 0.001                    -- one fine nudge (m)
PT_SURFACE_NEAR = 0.5                    -- a click on the car this near the joint: put there (else the plane through the joint)
PT_SURFACE_OFF = 0.012                   -- (m: off the surface clicked, toward the camera - not sunk into it)
PT_GOOD_CM = 2                           -- how far off: this near counts as on it (cm)
CP_DIR = 'settings/DARS/checkpass/'
CP_TYPES = { Car = true, Truck = true, Bus = true }
CP_SETTLE = 3.0                          -- (s: the driver set up this long before he's checked)
CP_TIMEOUT = 75                          -- (s: not set up by then - noted, on to the next)
CP_SHOT_WAIT = 0.8                       -- (s: the camera put in the passenger seat this long before the picture)
CP_STRAIGHT_DEG = 175                    -- an arm / leg straighter than this: stretched
CP_OFF_WHEEL = 0.05                      -- a hand this far off the rim (m)
CP_OFF_PEDAL = 0.06                      -- the right foot this far off the gas (m)
CP_KNEE_WHEEL = 0.04                     -- a knee this near the rim (m)
CP_HEAD_UP = 0.14                        -- (m: the car body's roof this near over the head's joint: into it - its triangles sit inside the roof you see)
CP_FEET_SIDE, CP_FEET_BACK, CP_FEET_UP = 0.5, 0.2, 0.35   -- (m: the footwell picture's camera from his feet - across, back, up)
CP_CAM_SIDE = 1.1                        -- (m: the picture's camera this far across the car from his head)
CP_REACH_LEAN = 0.10                     -- (m: what his lean / shoulder adds to the arm's own reach)

poseTools = poseTools or {}
local PT = poseTools

local function un(v) local l = v and v:length() or 0; if l < 1e-9 then return nil end; return v * (1 / l) end
local function cp(v) return v and vec3(v.x, v.y, v.z) end
local function jointById(id) for _, j in ipairs(PE_JOINTS or {}) do if j.id == id then return j end end end
local function curPos(j)
  local P = state.lastPose
  if not (j and P) then return nil end
  local ok, p = pcall(j.pos, P)
  return ok and p and cp(p) or nil
end
local function dofsOf(j)
  local out = {}
  for _, m in ipairs((j and j.move) or {}) do
    local k = m.key
    if type(k) == 'function' then k = k() end
    if type(k) == 'string' then out[#out + 1] = { key = k, lo = m.lo, hi = m.hi } end
  end
  return out
end
local function setK(k, v) if poseEditSetKey then poseEditSetKey(k, v) end end
local function toWorld(B, p) return B.ref + B.L * p.x + B.B * p.y + B.U * p.z end
local function toLocal(B, w) local d = w - B.ref; return vec3(d:dot(B.L), d:dot(B.B), d:dot(B.U)) end
local function J(P, n) local F = P and P.bot; local j = F and F._joints and F._joints[n]; return j and cp(j) end
local function sideName(sd) return (sd == 'L') and 'Left' or 'Right' end
-- the middle of the fist - where what it holds sits: the palm's middle and the curled fingers round it
local function fist(P, sd)
  local N = sideName(sd)
  local w, m = J(P, N .. 'Hand'), J(P, N .. 'HandMiddle1')
  if not (w and m) then return nil end
  local s, n = (w + m) * 0.5, 1
  for _, k in ipairs({ 'HandIndex2', 'HandMiddle2', 'HandMiddle3', 'HandRing2' }) do
    local p = J(P, N .. k)
    if p then s, n = s + p, n + 1 end
  end
  return s * (1 / n)
end
-- a point's distance from the wheel's rim (its circle)
local function rimDist(wf, p)
  if not (wf and wf.wc and wf.n and wf.R and p) then return nil end
  local d = p - wf.wc
  local a = d:dot(wf.n)
  local r = d - wf.n * a
  return sqrt((r:length() - wf.R) ^ 2 + a * a)
end
local function angleAt(a, b, c)
  if not (a and b and c) then return nil end
  local u, v = un(a - b), un(c - b)
  if not (u and v) then return nil end
  return deg(acos(max(-1, min(1, u:dot(v)))))
end
local function shiftSide() return (isMirrored and isMirrored()) and 'L' or 'R' end

---------------------------------------------------------------- click to place / nudge
-- the joint's settings tried one at a time (how far each moves it), then all set at once toward the target
local function solve(Jc, e, n)
  -- (J^T J + small) x = J^T e, n unknowns (1 .. 3)
  local A, b = {}, {}
  local tr = 0
  for i = 1, n do
    A[i] = {}
    for k = 1, n do A[i][k] = Jc[i]:dot(Jc[k]) end
    b[i] = Jc[i]:dot(e)
    tr = tr + A[i][i]
  end
  local lam = max(1e-9, tr * 1e-4)
  for i = 1, n do A[i][i] = A[i][i] + lam end
  for c = 1, n do
    local p = c
    for r = c + 1, n do if abs(A[r][c]) > abs(A[p][c]) then p = r end end
    A[c], A[p], b[c], b[p] = A[p], A[c], b[p], b[c]
    if abs(A[c][c]) < 1e-12 then return nil end
    for r = c + 1, n do
      local f = A[r][c] / A[c][c]
      for k = c, n do A[r][k] = A[r][k] - f * A[c][k] end
      b[r] = b[r] - f * b[c]
    end
  end
  local x = {}
  for i = n, 1, -1 do
    local s = b[i]
    for k = i + 1, n do s = s - A[i][k] * x[k] end
    x[i] = s / A[i][i]
  end
  return x
end
local function sameKeys(a, b)
  if #a ~= #b then return false end
  for i = 1, #a do if a[i].key ~= b[i].key then return false end end
  return true
end
function ptPlaceStart(id, target)
  local j = jointById(id)
  if not (j and target) then return false end
  local D = dofsOf(j)
  if #D == 0 then PT.msg = 'This one has no arrows to move it - only turns.'; return false end
  local old = PT.place
  for _, d in ipairs(D) do d.base = cfgNum(d.key) end
  -- (the same joint again - a nudge after a nudge: how its settings move it is known already)
  if old and old.id == id and old.Jc and sameKeys(old.D, D) and not old.stuck then
    PT.place = { id = id, j = j, D = D, target = target, Jc = old.Jc, use = old.use, phase = 'solve', wait = 0, iter = 0 }
  else
    PT.place = { id = id, j = j, D = D, target = target, phase = 'probe', k = 0, wait = 0, iter = 0, Jc = {} }
  end
  PT.msg = nil
  return true
end
function ptPlaceTick()
  local S = PT.place
  if not S or S.done then return end
  local pe = poseEdit or {}
  if not pe.on or pe.sel ~= S.id or pe.drag then
    -- (picked another, dragged a handle: let go - a probe in the middle put back)
    if S.phase == 'probe' and S.k > 0 and S.D[S.k] then setK(S.D[S.k].key, S.D[S.k].base) end
    PT.place = nil
    return
  end
  if S.wait > 0 then S.wait = S.wait - 1; return end
  local p = curPos(S.j)
  if not p then return end
  if S.phase == 'probe' then
    if S.k == 0 then S.p0 = p
    else
      local d = S.D[S.k]
      S.Jc[S.k] = (p - S.p0) * (1 / d.step)
      setK(d.key, d.base)
    end
    S.k = S.k + 1
    local d = S.D[S.k]
    if d then
      local st = max(0.004, min(0.03, (d.hi - d.lo) * 0.02))
      if d.base + st > d.hi then st = -st end
      d.step = st
      setK(d.key, d.base + st)
      S.wait = PT_PLACE_WAIT
      return
    end
    -- (the ones that don't move it here left out)
    S.use = {}
    for i = 1, #S.D do if S.Jc[i] and S.Jc[i]:length() > 1e-4 then S.use[#S.use + 1] = i end end
    if #S.use == 0 then S.done, S.stuck = true, true; PT.msg = 'Its settings don\'t move it in this car.'; return end
    S.phase, S.wait = 'solve', PT_PLACE_WAIT
    return
  end
  local e = S.target - p
  S.err = e:length()
  if S.err < PT_PLACE_TOL or S.iter >= PT_PLACE_ITERS then S.done = true; return end
  S.iter = S.iter + 1
  local Jc = {}
  for i, ix in ipairs(S.use) do Jc[i] = S.Jc[ix] end
  local x = solve(Jc, e, #Jc)
  if not x then S.done, S.stuck = true, true; return end
  local moved = false
  for i, ix in ipairs(S.use) do
    local d = S.D[ix]
    local v0 = cfgNum(d.key)
    local v = max(d.lo, min(d.hi, v0 + x[i]))
    if abs(v - v0) > 1e-6 then setK(d.key, v); moved = true end
  end
  if not moved then S.done = true; return end                     -- (at its limits: as near as it goes)
  S.wait = PT_PLACE_WAIT
end
-- a click (a ray from the camera, world): where on the car / in front of it the picked joint goes
function ptPlaceClick(o, d)
  local pe = poseEdit or {}
  local id = pe.sel
  local j = jointById(id)
  local B = state.poseBasis
  local pl = curPos(j)
  if not (j and B and pl and o and d) then return false end
  local pw = toWorld(B, pl)
  local hit, nrm
  -- (the car's own model where the pointer is - the game's ray onto what's drawn - if it's along this ray)
  local okR, r = pcall(cameraMouseRayCast, true, SOTVehicle)
  if okR and type(r) == 'table' and r.pos and r.object and r.object.getID and r.object:getID() == pe.vid then
    local hp = vec3(r.pos.x, r.pos.y, r.pos.z)
    local q = hp - o
    local along = q:dot(d)
    if along > 0 and (q - d * along):length() < 0.02 * along + 0.01 then
      hit = hp
      if r.normal then nrm = un(vec3(r.normal.x, r.normal.y, r.normal.z)) end
    end
  end
  -- (else the car body's own triangles)
  if not hit and vehMeshRay and pe.vid then
    local okT, t = pcall(vehMeshRay, pe.vid, o, d, 4)
    if okT and t then hit = o + d * t; nrm = vehMeshRayN and cp(vehMeshRayN) end
  end
  if hit and (hit - pw):length() > PT_SURFACE_NEAR then hit = nil end
  local how = 'on the car'
  if hit then
    -- (lifted off the surface toward the camera)
    local off = nrm or (d * -1)
    if off:dot(d) > 0 then off = off * -1 end
    hit = hit + off * PT_SURFACE_OFF
  else
    hit = o + d * (pw - o):dot(d)
    how = 'level with where it was'
  end
  PT.lastHow = how
  return ptPlaceStart(id, toLocal(B, hit))
end
-- one nudge: 'fwd' / 'left' / 'up', +1 / -1, fine
local NUDGE_AX = { fwd = vec3(0, -1, 0), left = vec3(1, 0, 0), up = vec3(0, 0, 1) }
function ptNudge(ax, sign, fine)
  local pe = poseEdit or {}
  local j = jointById(pe.sel)
  local A = NUDGE_AX[ax]
  if not (j and A) then return false end
  local S = PT.place
  local base = (S and S.id == pe.sel and S.target) or curPos(j)
  if not base then return false end
  return ptPlaceStart(pe.sel, base + A * ((tonumber(sign) or 1) * ((fine == true or fine == 1) and PT_NUDGE_FINE or PT_NUDGE)))
end

---------------------------------------------------------------- how far off
-- the spot on a pedal the ball of the foot aims for: the pad moved back / down by the feet settings (05_body:
-- the ball is inside the foot, the sole on the pedal). std: with the built-in feet settings (the usual spot),
-- else with this car's
function footSpot(pad, sd, std)
  local D = DEFAULTS or {}
  local rear = std and (D.feetRearward or 0) or (cfg.feetRearward or 0)
  local up = std and (D.feetUp or 0) or (cfg.feetUp or 0)
  local fwd = std and 0 or (tonumber(cfg['footFwd' .. sd]) or 0)
  return cp(pad) + vec3(0, rear - fwd, up)
end
local FOOT_PEDAL = { throttle = 'throttle', brake = 'brake', heeltoe = 'brake', clutch = 'clutch', pbrake = 'parkingbrake', lbrake = 'brake' }
local PEDAL_NAME = { throttle = 'gas pedal', brake = 'brake pedal', clutch = 'clutch pedal', parkingbrake = 'parking brake pedal' }
function ptReadout()
  local pe = poseEdit or {}
  local P = state.lastPose
  local sel = pe.sel
  if not (pe.on and P and type(sel) == 'string') then return nil end
  local act = pe.act or 'drive'
  local function out(dist, what)
    if not dist then return nil end
    local cm = dist * 100
    return { t = string.format('%.1f cm from the %s', cm, what), cm = cm, ok = cm <= PT_GOOD_CM }
  end
  -- the gear knob
  if (sel == 'shift' or (act == 'shift' and (sel == 'hand' .. shiftSide() or sel == 'wrist' .. shiftSide()))) and state.knobLocal then
    if pe.hold == 'shift' and (pe.holdW or 0) < 1 then return { t = 'His hand is on its way to the knob...', cm = 0, ok = false } end
    return out((fist(P, shiftSide()) and (fist(P, shiftSide()) - cp(state.knobLocal)):length()), 'gear knob' .. (state.knobFrom == 'model' and '' or ' (its pivot)'))
  end
  -- a pedal
  local sd = sel:match('^foot([LR])$')
  if sd then
    local lp = state.lastPedals or {}
    local g = P.legs and P.legs[sd == 'L' and 1 or 2]
    local ball = g and g.ball
    if not ball then return nil end
    local want = FOOT_PEDAL[act]
    if act == 'drive' then want = (sd == 'R') and ((state.rfoot and state.rfoot.cur) or 'throttle') or nil end
    if act == 'footrest' then return { t = 'Footrest: no pedal to measure against - put it where it looks right.', cm = 0, ok = true } end
    if (sd == 'R' and (want == 'clutch' or want == 'parkingbrake')) or (sd == 'L' and (want == 'throttle')) then want = nil end
    if not want then
      -- (the nearest pedal)
      local bd
      for k, pd in pairs(lp) do
        if pd and pd.pad then local dd = (footSpot(pd.pad, sd, true) - ball):length(); if not bd or dd < bd then bd, want = dd, k end end
      end
    end
    local pd = want and lp[want]
    if not (pd and pd.pad) then return { t = 'No ' .. (PEDAL_NAME[want] or 'pedal') .. ' found in this car.', cm = 0, ok = false } end
    return out((footSpot(pd.pad, sd, true) - ball):length(), 'usual spot on the ' .. (PEDAL_NAME[want] or want))
  end
  -- a hand on the wheel
  local hs = sel:match('^hand([LR])$') or sel:match('^wrist([LR])$')
  if hs and (act == 'drive') and P.wf then
    return out(rimDist(P.wf, fist(P, hs)), 'wheel rim')
  end
  return nil
end

---------------------------------------------------------------- the walk-through
PT_WALK = {
  { k = 'seat', act = 'drive', sel = 'hips', t = 'Seat and body',
    tip = 'Where he sits: the hips forward / up, recline with the red ring. Everything else hangs off this, so it comes first.' },
  { k = 'wheelL', act = 'drive', sel = 'handL', t = 'Left hand on the wheel', tip = 'Click to place it on the rim, or nudge it there.' },
  { k = 'wheelR', act = 'drive', sel = 'handR', t = 'Right hand on the wheel', tip = 'Click to place it on the rim, or nudge it there.' },
  { k = 'gas', act = 'throttle', sel = 'footR', t = 'Right foot on the gas', tip = 'The ball of the foot on the pedal.' },
  { k = 'brake', act = 'brake', sel = 'footR', t = 'Right foot on the brake', tip = 'The ball of the foot on the pedal.' },
  { k = 'clutch', act = 'clutch', sel = 'footL', need = 'clutch', t = 'Left foot on the clutch', tip = 'The ball of the foot on the pedal.' },
  { k = 'footrest', act = 'footrest', sel = 'footL', t = 'Left foot resting', tip = 'Where the left foot waits - on the floor or a footrest.' },
  { k = 'pbrake', act = 'pbrake', sel = 'footL', need = 'pbrake', t = 'Left foot on the parking brake pedal', tip = 'The ball of the foot on the pedal.' },
  { k = 'shift', act = 'shift', sel = 'shift', need = 'shift', t = 'Hand on the gear knob',
    tip = 'One fit for every gear: the hand follows the knob from gear to gear.' },
  { k = 'hbRest', act = 'hb', sel = 'hb', hbEnd = 'rest', need = 'hb', t = 'Hand on the handbrake (at rest)', tip = 'The hand on the lever as it sits.' },
  { k = 'hbPull', act = 'hb', sel = 'hb', hbEnd = 'pull', need = 'hb', t = 'Hand on the handbrake (pulled)', tip = 'The hand with the lever pulled - it goes from one to the other as you pull it.' },
  { k = 'dashpb', act = 'dashpb', sel = 'dashHand', need = 'dashpb', t = 'Hand on the dash parking brake', tip = 'Where the hand presses it.' },
  { k = 'rangeHi', act = 'range', sel = 'rangeHand', rangeEnd = 'hi', need = 'range', t = 'Hand on the range lever (high)', tip = 'The hand on the lever in high.' },
  { k = 'rangeLo', act = 'range', sel = 'rangeHand', rangeEnd = 'lo', need = 'range', t = 'Hand on the range lever (low)', tip = 'The hand on the lever in low.' },
}
local function walkApply()
  local W = PT.walk
  local s = W and W.steps[W.i]
  if not s then return end
  PT.place = nil
  if poseEditSetAct then poseEditSetAct(s.act) end
  if s.hbEnd and poseEditSetHbEnd then poseEditSetHbEnd(s.hbEnd) end
  if s.rangeEnd and poseEditSetRangeEnd then poseEditSetRangeEnd(s.rangeEnd) end
  if poseEditSelect then poseEditSelect(s.sel) end
  if s.hbEnd and poseEditSetHbEnd then poseEditSetHbEnd(s.hbEnd) end            -- (the hand held on the lever by the pick: the end kept)
  W.camAt = 6                                                                  -- (the camera put on it once the hand's there)
end
function ptWalk(cmd)
  if cmd == 'stop' then PT.walk = nil; return end
  if cmd == 'start' then
    local have = {}
    for _, a in ipairs((poseEditActs and poseEditActs()) or {}) do have[a.k] = true end
    local steps = {}
    for _, s in ipairs(PT_WALK) do
      if have[s.act] and (not s.need or have[s.need]) then steps[#steps + 1] = s end
    end
    if #steps == 0 then return end
    PT.walk = { i = 1, steps = steps }
    walkApply()
    return
  end
  local W = PT.walk
  if not W then return end
  if cmd == 'next' then W.i = min(#W.steps, W.i + 1)
  elseif cmd == 'back' then W.i = max(1, W.i - 1)
  elseif cmd == 'again' then -- (the same step again: the action, the pick, the camera)
  elseif cmd == 'finish' then if save then save() end; PT.walk = nil; return end
  walkApply()
end
-- each frame (pose mode on): the placing, the walk-through's camera
function ptTick()
  if not (poseEdit and poseEdit.on) then PT.place = nil; return end
  ptPlaceTick()
  local W = PT.walk
  if W and W.camAt then
    W.camAt = W.camAt - 1
    if W.camAt <= 0 then W.camAt = nil; if M.poseStudioCam then pcall(M.poseStudioCam, 'focus') end end
  end
end

---------------------------------------------------------------- the check pass
local CPR = nil
local function cpLoad()
  if PT.cpRes == nil then
    local ok, d = pcall(jsonReadFile, CP_DIR .. 'report.json')
    PT.cpRes = (ok and type(d) == 'table' and type(d.cars) == 'table') and d or false
  end
  return PT.cpRes or nil
end
local function writeText(path, s)
  if writeFile then local ok = pcall(writeFile, path, s); if ok then return true end end
  local okO, f = pcall(io.open, path, 'w')
  if okO and f then f:write(s); f:close(); return true end
  return false
end
-- what's wrong with this car's driver, as he sits now: { { step = walk-through step, t = what } }, what was found
local function cpEval(veh)
  local P, B = state.lastPose, state.poseBasis
  local I = {}
  local function add(step, t) I[#I + 1] = { step = step, t = t } end
  local found = {}
  -- (what was found from the car's own models)
  found.wheel = state.wheelMeasured and 'measured' or 'from the settings'
  if not state.wheelMeasured then add('wheelR', 'Steering wheel not measured from its model: its size comes from the settings') end
  if state.knobLocal then
    found.knob = (state.knobFrom == 'model') and ('from its model (' .. tostring(state.knobMesh) .. ')') or 'on the lever\'s pivot'
    if state.knobFrom ~= 'model' then add('shift', 'Gear knob: its model not found - the hand goes to the lever\'s pivot') end
  else found.knob = 'none' end
  local lp = state.lastPedals or {}
  local pn = {}
  for k in pairs(lp) do pn[#pn + 1] = k end
  table.sort(pn)
  found.pedals = (#pn > 0) and table.concat(pn, ', ') or 'none'
  local bar = barOn and barOn() and true or false                   -- (handlebars: no wheel, no pedals)
  found.bar = bar
  if not bar then
    if not lp.throttle then add('gas', 'Gas pedal not found') end
    if not lp.brake then add('brake', 'Brake pedal not found') end
    local manual = state.gearType and state.gearType[state.vid] == 'manualGearbox'
    if manual and not lp.clutch then add('clutch', 'Manual gearbox, but no clutch pedal found') end
  end
  -- (the handbrake: a lever, a foot pedal, none)
  local isFoot = state.hbFoot == true                               -- (what the mod decided for this car)
  if state.hbFoot == nil and hbIsFootPedal and veh and B then
    local okF, f = pcall(hbIsFootPedal, veh, veh:getPosition(), B.ref, B.L, B.B, B.U)
    isFoot = okF and f == true
  end
  found.handbrake = state.hbProp and (isFoot and 'a foot pedal' or ('a lever (' .. tostring(state.hbProp.mesh) .. ')')) or 'none'
  if not P then return I, found end
  -- the hands on the rim, the arms
  for _, sd in ipairs({ 'L', 'R' }) do
    local N = sideName(sd)
    -- (only a hand that's meant to be on the wheel: not one resting on the shifter / doing something else)
    local onWheel = not bar and ((state.handCtx and state.handCtx[sd == 'L' and 1 or 2]) or 'wheel') == 'wheel'
    local d = onWheel and rimDist(P.wf, fist(P, sd))
    if d and d > CP_OFF_WHEEL then add('wheel' .. sd, string.format('%s hand %.0f cm off the wheel rim', N, d * 100)) end
    local a = angleAt(J(P, N .. 'Arm'), J(P, N .. 'ForeArm'), J(P, N .. 'Hand'))
    if a and a > CP_STRAIGHT_DEG then add('wheel' .. sd, N .. ' arm stretched straight - the wheel may be too far') end
    local k = angleAt(J(P, N .. 'UpLeg'), J(P, N .. 'Leg'), J(P, N .. 'Foot'))
    if k and k > CP_STRAIGHT_DEG then add(sd == 'R' and 'gas' or 'footrest', N .. ' leg stretched straight - the pedals may be too far') end
    local kn = (not bar) and rimDist(P.wf, J(P, N .. 'Leg'))
    if kn and kn < CP_KNEE_WHEEL then add('seat', N .. ' knee in the steering wheel') end
  end
  -- the right foot on its pedal (the gas, or the brake - held at a standstill)
  local g = P.legs and P.legs[2]
  local rp = (state.rfoot and state.rfoot.cur == 'brake') and 'brake' or 'throttle'
  if not bar and g and g.ball and lp[rp] and lp[rp].pad then
    local d = (footSpot(lp[rp].pad, 'R', false) - cp(g.ball)):length()
    if d > CP_OFF_PEDAL then add(rp == 'brake' and 'brake' or 'gas', string.format('Right foot %.0f cm short of its spot on the %s pedal - the leg can\'t reach it', d * 100, rp == 'brake' and 'brake' or 'gas')) end
  end
  -- the knob / handbrake in reach of the hand that takes it
  local function reach(step, sd, tgt, what)
    local N = sideName(sd)
    local s, e, w = J(P, N .. 'Arm'), J(P, N .. 'ForeArm'), J(P, N .. 'Hand')
    if not (s and e and w and tgt) then return end
    local len = (e - s):length() + (w - e):length() + 0.07 + CP_REACH_LEAN
    local d = (cp(tgt) - s):length()
    if d > len then add(step, string.format('%s out of his reach (%.0f cm too far)', what, (d - len) * 100)) end
  end
  reach('shift', shiftSide(), state.knobLocal, 'Gear knob')
  if state.hbProp and state.hbGripLocal and not isFoot then reach('hbRest', (isMirrored and isMirrored()) and 'L' or 'R', state.hbGripLocal, 'Handbrake lever') end
  return I, found
end
-- the cars to check: the game's own list (cars, trucks, buses), or the ones named
local function cpModels(arg)
  local out = {}
  if type(arg) == 'string' and arg ~= '' and arg ~= 'all' then
    for m in arg:gmatch('[^,%s]+') do out[#out + 1] = m end
    return out
  end
  local okL, L = pcall(function() return core_vehicles.getModelList(true).models end)
  for _, m in ipairs((okL and L) or {}) do
    if m and m.key and CP_TYPES[tostring(m.Type)] then out[#out + 1] = m.key end
  end
  table.sort(out)
  return out
end
local function cpFinish(stopped)
  local R = CPR
  CPR = nil
  if not R then return end
  -- the report: the ones to look at first, then the rest
  local need, okN = {}, 0
  for _, m in ipairs(R.done) do if #(R.cars[m].issues or {}) > 0 or R.cars[m].fail then need[#need + 1] = m else okN = okN + 1 end end
  local L = { 'DARS check pass - ' .. os.date('%Y-%m-%d %H:%M') .. (stopped and ' (stopped part way)' or ''),
              string.format('%d cars checked: %d look fine, %d to look at', #R.done, okN, #need), '' }
  for _, m in ipairs(need) do
    local c = R.cars[m]
    L[#L + 1] = m .. (c.fail and (' - ' .. c.fail) or '')
    for _, i in ipairs(c.issues or {}) do L[#L + 1] = '  - ' .. i.t end
    if c.found then L[#L + 1] = string.format('    found: wheel %s | knob %s | pedals %s | handbrake %s', tostring(c.found.wheel), tostring(c.found.knob), tostring(c.found.pedals), tostring(c.found.handbrake)) end
    if c.shot then L[#L + 1] = '    picture: ' .. c.shot .. '.jpg' end
    if c.shotFeet then L[#L + 1] = '    feet: ' .. c.shotFeet .. '.jpg' end
  end
  L[#L + 1] = ''
  L[#L + 1] = 'Look fine:'
  for _, m in ipairs(R.done) do if not (#(R.cars[m].issues or {}) > 0 or R.cars[m].fail) then L[#L + 1] = '  ' .. m end end
  if FS and FS.directoryCreate then pcall(function() FS:directoryCreate('/' .. CP_DIR, true) end) end
  writeText(CP_DIR .. 'report.txt', table.concat(L, '\n') .. '\n')
  pcall(jsonWriteFile, CP_DIR .. 'report.json', { at = os.date('%Y-%m-%d %H:%M'), cars = R.cars }, true)
  PT.cpRes = nil
  log('W', logTag, string.format('Check pass done: %d cars, %d to look at - the list is in %sreport.txt', #R.done, #need, CP_DIR))
  if ui_message then ui_message(string.format('DARS check pass: %d cars, %d to look at (%sreport.txt)', #R.done, #need, CP_DIR), 10, 'driverArms') end
  -- the car you were in, back
  if R.orig and R.orig.model then
    pcall(core_vehicles.replaceVehicle, R.orig.model, { config = R.orig.config })
  end
  pcall(core_camera.setByName, 0, 'orbit')
end
function M.checkPass(arg)
  if arg == 'stop' then if CPR then CPR.stop = true end; return end
  if CPR then log('W', logTag, 'Check pass: already running - driverArms.checkPass("stop") to stop it'); return end
  local okV, veh = pcall(getPlayerVehicle, 0)
  if not (okV and veh) then if ui_message then ui_message('DARS check pass: get in a car first', 5, 'driverArms') end; return end
  if poseEditOn and poseEditOn() and poseEditStop then poseEditStop('keep') end
  local list = cpModels(arg)
  if #list == 0 then log('W', logTag, 'Check pass: no cars to check'); return end
  CPR = { list = list, i = 0, phase = 'next', t = 0, cars = {}, done = {},
          orig = { model = veh:getJBeamFilename(), config = veh.partConfig } }
  if FS and FS.directoryCreate then pcall(function() FS:directoryCreate('/' .. CP_DIR, true) end) end
  log('W', logTag, 'Check pass: ' .. #list .. ' cars - driverArms.checkPass("stop") stops it')
end
function checkPassTick()
  local R = CPR
  if not R then return end
  local now = os.clock()
  local dt = min(0.25, now - (R.clk or now))
  R.clk = now
  if R.stop then cpFinish(true); return end
  R.t = R.t + dt
  local model = R.list[R.i]
  if R.phase == 'next' then
    R.i = R.i + 1
    model = R.list[R.i]
    if not model then cpFinish(false); return end
    if ui_message then ui_message(string.format('DARS check pass: %s (%d of %d)', model, R.i, #R.list), 4, 'driverArms') end
    local okS = pcall(core_vehicles.replaceVehicle, model, {})
    R.phase, R.t, R.readyT, R.shot = 'wait', 0, 0, nil
    if not okS then R.cars[model] = { fail = 'could not spawn', issues = {} }; R.done[#R.done + 1] = model; R.phase = 'next' end
    return
  end
  local okV, veh = pcall(getPlayerVehicle, 0)
  veh = okV and veh or nil
  if R.phase == 'wait' then
    local vid = veh and veh:getId()
    local ready = veh and tostring(veh:getJBeamFilename()) == model and state.ok and state.vid == vid and state.lastPose
      and state.lastPose.bot and state.poseBasis and state.poseBasis.vid == vid
      and not (seatFitBusy and seatFitBusy())                         -- (fitting himself to the seat first - 42_seatfit)
    R.readyT = ready and (R.readyT + dt) or 0
    if R.readyT >= CP_SETTLE then
      local okE, I, found = pcall(cpEval, veh)
      R.cars[model] = { issues = okE and I or {}, found = okE and found or nil, fail = (not okE) and ('check failed: ' .. tostring(I)) or nil }
      pcall(core_camera.setByName, 0, 'free')
      R.phase, R.t = 'shot', 0
    elseif R.t > CP_TIMEOUT then
      R.cars[model] = { fail = 'the driver did not set up in this one', issues = {} }
      R.done[#R.done + 1] = model
      R.phase = 'next'
    end
    return
  end
  if R.phase == 'shot' then
    local okN, cn = pcall(core_camera.getActiveCamName, 0)
    if not (okN and cn == 'free') then pcall(core_camera.setByName, 0, 'free') end
    pcall(cpCamera)
    if not R.shot and R.t >= CP_SHOT_WAIT then
      R.shot = true
      local name = CP_DIR .. model
      local okP = screenshot and screenshot.doScreenshot and pcall(screenshot.doScreenshot, nil, nil, '/' .. name, 'jpg')
      if okP then R.cars[model].shot = name end
    end
    if R.t >= CP_SHOT_WAIT + 0.6 then
      R.phase, R.t, R.shot = 'feet', 0, nil
    end
    return
  end
  -- a second picture: down into the footwell from the passenger's side, at his feet on the pedals
  if R.phase == 'feet' then
    local okN, cn = pcall(core_camera.getActiveCamName, 0)
    if not (okN and cn == 'free') then pcall(core_camera.setByName, 0, 'free') end
    pcall(cpCamera, 'feet')
    if not R.shot and R.t >= CP_SHOT_WAIT then
      R.shot = true
      local name = CP_DIR .. model .. '_feet'
      local okP = screenshot and screenshot.doScreenshot and pcall(screenshot.doScreenshot, nil, nil, '/' .. name, 'jpg')
      if okP and R.cars[model] then R.cars[model].shotFeet = name end
    end
    if R.t >= CP_SHOT_WAIT + 0.6 then
      R.done[#R.done + 1] = model
      R.phase = 'next'
    end
  end
end
function checkPassOn() return CPR ~= nil end
-- the check pass's picture: the camera across the car from him (on the passenger's side, CP_CAM_SIDE out from his
-- head), a little above, looking at his chest - the whole of him from the hips up and the wheel
function cpCamera(what)
  local P, B = state.lastPose, state.poseBasis
  local h, c = J(P, 'Head'), J(P, 'Spine2') or J(P, 'Spine1')
  if not (B and h and c) then return false end
  local side = (h.x >= 0) and 1 or -1                                -- (he sits to the car's left: the camera to his right)
  if what == 'feet' then
    local g = P.legs
    local f = g and g[1] and g[2] and g[1].ball and g[2].ball and (cp(g[1].ball) + cp(g[2].ball)) * 0.5
    if not f then return false end
    local pos = toWorld(B, vec3(f.x - side * CP_FEET_SIDE, f.y + CP_FEET_BACK, f.z + CP_FEET_UP))
    local look = toWorld(B, f) - pos
    if look:length() < 0.1 then return false end
    local q = quatFromDir(look:normalized(), B.U)
    return pcall(core_camera.setPosRot, 0, pos.x, pos.y, pos.z, q.x, q.y, q.z, q.w)
  end
  local pos = toWorld(B, vec3(h.x - side * CP_CAM_SIDE, h.y + 0.15, h.z + 0.1))
  local look = toWorld(B, c + (h - c) * 0.2) - pos
  if look:length() < 0.1 then return false end
  local q = quatFromDir(look:normalized(), B.U)
  return pcall(core_camera.setPosRot, 0, pos.x, pos.y, pos.z, q.x, q.y, q.z, q.w)
end

---------------------------------------------------------------- for the pose studio (33_posestudio)
function ptStudioState()
  local pe = poseEdit or {}
  local S = PT.place
  local j = jointById(pe.sel)
  local out = {
    canPlace = j ~= nil and #dofsOf(j) > 0,
    placeArmed = pe.placeArm == true,
    placing = S ~= nil and not S.done and S.id == pe.sel,
    placeMsg = PT.msg or '',
    readout = ptReadout() or false,
  }
  if S and S.done and S.id == pe.sel and S.err then
    out.placeMsg = (S.err * 100 <= 0.6) and ('Placed ' .. tostring(PT.lastHow or '') .. '.')
      or string.format('As near as its settings go: %.1f cm off.', S.err * 100)
  end
  local W = PT.walk
  if W then
    local s = W.steps[W.i]
    local res = cpLoad()
    local car = res and res.cars and res.cars[state.model or '']
    local flags = {}
    for _, i in ipairs((car and car.issues) or {}) do if i.step == s.k then flags[#flags + 1] = i.t end end
    out.walk = { i = W.i, n = #W.steps, t = s.t, tip = s.tip, flags = flags }
  else
    out.walk = false
  end
  -- (the check pass's list for this car, outside the walk-through too)
  local res = cpLoad()
  local car = res and res.cars and res.cars[state.model or '']
  local all = {}
  for _, i in ipairs((car and car.issues) or {}) do all[#all + 1] = i.t end
  if car and car.fail then all[#all + 1] = car.fail end
  out.cpIssues = all
  out.cpAt = (car and res.at) or ''
  return out
end
function M.poseStudioWalk(cmd) ptWalk(cmd) end
function M.poseStudioPlace(cmd)
  local pe = poseEdit
  if not pe then return end
  if cmd == 'arm' then pe.placeArm = not pe.placeArm
  elseif cmd == 'cancel' then pe.placeArm = false; PT.place = nil end
end
function M.poseStudioNudge(ax, sign, fine) ptNudge(ax, tonumber(sign) or 1, fine == true or fine == 1 or fine == 'true') end
