-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 33: THE POSE STUDIO - pose mode (28_posedit) run from the DARS mod UI's own screen (ui/ui-vue/mods/dars,
-- its route 'darsPose'): the joints listed and picked there as well as by their balls, the picked one's handles as
-- sliders, the action being posed, save / leave. And the camera: the free camera, from the passenger seat looking at
-- him, left as it is when a joint's picked; "Focus on the joint" puts it on the picked one and keeps it framed -
-- circled round it with the right mouse button or the screen's arrows, nearer / further - till you let it go (Free
-- camera). The game keeps running (the car held by pose mode, as it always was).
local abs, min, max, sin, cos, rad, deg, sqrt, pi = math.abs, math.min, math.max, math.sin, math.cos, math.rad, math.deg, math.sqrt, math.pi
local atan2 = math.atan2 or math.atan

PS_DIST = 0.6                            -- the camera this far from the joint it's put on (m) ...
PS_DIST_MIN, PS_DIST_MAX = 0.2, 2.5      -- ... nearer / further at most
PS_FLY_T = 0.35                          -- flying there over about this long (s)
PS_ORBIT_DEG_PX = 0.3                    -- circling round it: this many degrees per pixel the mouse moves (right button held)
PS_ZOOM_STEP = 0.88                      -- one notch of the mouse wheel: this much nearer (further: the other way)
PS_PITCH_MAX = 80                        -- looking up / down at it at most this steeply (deg)
PS_LOG = false

poseStudio = poseStudio or { on = false }
local PS = poseStudio

-- the camera's own frame from where it looks (yaw round the car's up, pitch up / down) - in the car's frame, so it
-- stays put on him as the car sits (it's held still anyway)
local function basis() return state.poseBasis end
local function dirOf(B, yaw, pitch)
  -- (yaw 0: looking at him from in front - the car's forward is -B; + round to his left)
  local fwdC = B.B * -1
  local h = fwdC * cos(yaw) + B.L * sin(yaw)
  return (h * cos(pitch) + B.U * sin(pitch)):normalized()
end
local function anglesOf(B, d)
  local x, y, z = d:dot(B.B * -1), d:dot(B.L), d:dot(B.U)
  return atan2(y, x), atan2(z, sqrt(x * x + y * y))
end

local function camPos() local okP, p = pcall(core_camera.getPosition); return okP and p and vec3(p.x, p.y, p.z) or nil end

-- put the camera on a joint: from where it's looking from now (kept - no jump round), at PS_DIST
-- the passenger seat: his head mirrored across the car's middle, a little back (as pose mode starts the camera)
local function passengerSeat(B)
  local hw = poseEditJointWorld and poseEditJointWorld('head')
  if not hw then return nil end
  local d = hw - B.ref
  local lx, ly, lz = d:dot(B.L), d:dot(B.B), d:dot(B.U)
  return B.ref + B.L * (-lx) + B.B * (ly + (PE_CAM_SEAT_BACK or 0.15)) + B.U * lz
end
local function camName() local okN, n = pcall(core_camera.getActiveCamName, 0); return okN and n or nil end

-- put the camera on a joint. The first one: looked at from the passenger seat's side (the free camera's own place
-- can read as the map's origin - from there it came up from under the car); after that, from where you've turned it
-- round to (the angles kept from joint to joint)
local function focus(id)
  local B = basis()
  local p = id and poseEditJointWorld and poseEditJointWorld(id)
  if not (B and p) then return false end
  local c = camPos()
  local yaw, pitch
  if PS.cam and PS.cam.yaw then
    yaw, pitch = PS.cam.yaw, PS.cam.pitch
  else
    local seat = passengerSeat(B)
    local d = seat and (seat - p) or nil
    if d and d:length() > 0.05 then yaw, pitch = anglesOf(B, d:normalized())
    else yaw, pitch = rad(-60), rad(15) end
    pitch = max(rad(5), pitch)                                    -- (never from below: a little from above at least)
  end
  pitch = max(-rad(PS_PITCH_MAX), min(rad(PS_PITCH_MAX), pitch))
  -- (flown there from where the camera is - unless it's far off, the map's origin: put there at once)
  local from = (c and (c - p):length() < 5) and c or nil
  PS.cam = { id = id, yaw = yaw, pitch = pitch, dist = PS.cam and PS.cam.dist or PS_DIST, at = p, from = from, flyT = 0 }
  -- (the free camera switched on only if it isn't on: switching it on again put it back at the origin)
  if camName() ~= 'free' then pcall(core_camera.setByName, 0, 'free') end
  if PS_LOG then log('I', logTag, string.format('Pose studio: camera on %s - the joint at %.2f, %.2f, %.2f, from %s, %.0f deg round, %.0f deg up',
    tostring(id), p.x, p.y, p.z, from and string.format('%.2f, %.2f, %.2f', from.x, from.y, from.z) or 'right there', deg(yaw), deg(pitch))) end
  return true
end

-- every frame: the camera kept framing the joint (its place followed - eased - as it moves with the settings)
-- (the gear lever's knob shown while posing: a green ball where it was found from the lever's model, orange where its
-- model wasn't found - on the lever's node / pivot; blue: a twin stick's range lever. 03_vehicle)
PS_KNOB_R = 0.018
local function knobMarker()
  local B = basis()
  if not (B and sphere and ColorF) then return end
  local function W(p) return B.ref + B.L * p.x + B.B * p.y + B.U * p.z end
  if state.knobLocal then
    local ok = state.knobFrom == 'model'
    pcall(sphere, W(state.knobLocal), PS_KNOB_R, ok and ColorF(0.25, 0.9, 0.35, 0.85) or ColorF(1, 0.55, 0.1, 0.85))
  end
  if state.splitLocal then pcall(sphere, W(state.splitLocal), PS_KNOB_R, ColorF(0.3, 0.55, 1, 0.85)) end
end
function poseStudioFrame()
  if not PS.on then return end
  knobMarker()
  -- (a joint picked - by its ball or from the list: the camera left where it is - only "Focus on the joint" puts it on
  -- one. Already on one: it stays on that one)
  if not PS.cam then return end
  local C, B = PS.cam, basis()
  if not B then return end
  local dt = 0.016
  if im then pcall(function() dt = max(0.001, min(0.1, im.GetIO().DeltaTime)) end) end
  -- (the camera held still while the joint is moved - its arrows, rings or sliders: it doesn't chase it. It's
  -- put on the joint again where it is now when you pick it, or press a camera button)
  if not C.at then return end
  if PS.vmouse then PS.vmouse.wheel = 0 end                       -- (the wheel only opens / closes a picked hand)
  local want = C.at + dirOf(B, C.yaw, C.pitch) * C.dist
  local pos = want
  if C.from and C.flyT < PS_FLY_T then
    C.flyT = C.flyT + dt
    local t = min(1, C.flyT / PS_FLY_T)
    t = t * t * (3 - 2 * t)
    pos = C.from + (want - C.from) * t
  end
  local look = C.at - pos
  if look:length() < 1e-4 then return end
  local q = quatFromDir(look:normalized(), B.U)
  pcall(core_camera.setPosRot, 0, pos.x, pos.y, pos.z, q.x, q.y, q.z, q.w)
end

---------------------------------------------------------------- the screen's calls (driverArms.<fn>)
-- the route's own (ui_router): entered - pose mode on; left - off (changes kept, unsaved: the screen asks first)
function M.poseStudioEnter()
  PS.on, PS.cam, PS.msg, PS.lastSel = true, nil, nil, nil
  if not (poseEditOn and poseEditOn()) then
    local ok = poseEditStart and poseEditStart()
    if not ok then PS.msg = 'Get in a car with the driver on, then open the pose studio again.' end
  end
  if PS_LOG then log('I', logTag, 'Pose studio: open' .. (PS.msg and (' - ' .. PS.msg) or '')) end
end
function M.poseStudioLeave()
  if not PS.on then return end
  PS.on, PS.cam = false, nil
  if poseEditOn and poseEditOn() and poseEditStop then poseEditStop('keep') end
  if PS_LOG then log('I', logTag, 'Pose studio: closed') end
end

-- what the screen shows: the car, saved or not, the actions, the joints, the picked one's sliders, the camera
function M.poseStudioState()
  local on = poseEditOn and poseEditOn() == true
  local okT, tools = false, nil
  if on and ptStudioState then okT, tools = pcall(ptStudioState) end
  local pe = poseEdit or {}
  local sel = on and pe.sel or nil
  local acts = {}
  if on and poseEditActs then acts = poseEditActs() end
  return jsonEncode({
    on = on, msg = PS.msg or '', model = state.model or '', configName = state.configName or '',
    dirty = cfgDirty and cfgDirty() == true, prompt = pe.prompt or '',
    act = (on and pe.act) or 'drive', acts = acts,
    joints = on and poseEditJoints and poseEditJoints() or {},
    sel = sel or '', controls = (sel and poseEditControls and poseEditControls(sel)) or {},
    cam = PS.cam and { id = PS.cam.id, dist = PS.cam.dist } or false,
    hbEnd = (on and poseEditHbEnd and poseEditHbEnd()) or '', hbPosed = cfg.hbPullSet == true,
    rangeEnd = (on and pe.act == 'range' and (pe.rangeEnd or 'hi')) or '',
    -- (the controls, posing them - 38_controls)
    ctlList = (on and pe.act == 'ctl' and ctlList) and ctlList(getPlayerVehicle and getPlayerVehicle(0)) or {},
    ctl = (on and pe.act == 'ctl' and pe.ctl) or false, ctlEnd = pe.ctlEnd or 'a',
    ctlMoves = (on and pe.ctl and ctlEntry and ctlEntry(pe.ctl) and ctlEntry(pe.ctl).prop ~= nil) or false,
    ctlHand = (on and pe.ctl and ctlEntry and ctlEntry(pe.ctl) and ctlHandOf(ctlEntry(pe.ctl).id)) or 0,
    ctlTouch = (on and pe.ctl and ctlEntry and ctlEntry(pe.ctl) and math.floor(cfgNum(ctlKey(ctlEntry(pe.ctl).id, 'g')) + 0.5)) or 0,
    ctlTouchAuto = (on and pe.ctl and ctlEntry and ctlEntry(pe.ctl) and CTL_TOUCH_NAME[ctlEntry(pe.ctl).gesture]) or '',
    ctlReady = (on and pe.ctl and state.reach and (state.reach.w or 0) > 0.9) or false,
    ctlStatus = (on and pe.ctl and state.reachStatus) or '',
    handPoses = (on and pickedHandSide and pickedHandSide()) and PS_HAND_POSES or {},
    knob = { status = tostring(state.knobStatus or 'not found'), from = state.knobFrom or '', mesh = state.knobMesh or '',
             split = state.splitMesh or (state.splitNode and 'its node') or '' },
    -- (41_posetools: click to place, how far off, the walk-through, the check pass's list)
    tools = (okT and tools) or false,
  })
end
-- a joint picked from the list: selected (as clicking its ball) - the camera left as it is
function M.poseStudioSelect(id)
  if poseEditSelect then poseEditSelect(id) end
end
function M.poseStudioSet(key, value)
  local v = tonumber(value)
  if not v or type(key) ~= 'string' then return end
  if poseEditSetKey then poseEditSetKey(key, v) end
end
function M.poseStudioAct(k) if poseEditSetAct then poseEditSetAct(k) end end
-- a control picked to pose (its trigger), the end it's posed at ('a' / 'b'), its hand / touch (field 'hand' / 'g')
function M.poseStudioCtl(t) if poseEditSetCtl then poseEditSetCtl(tonumber(t) or t) end end
function M.poseStudioCtlEnd(e) if poseEditSetCtlEnd then poseEditSetCtlEnd(e) end end
function M.poseStudioCtlSet(field, v)
  local e = poseEdit and poseEdit.ctl and ctlEntry and ctlEntry(poseEdit.ctl)
  if not (e and (field == 'hand' or field == 'g')) then return end
  hpSet(ctlKey(e.id, field), tonumber(v) or 0)
  if state.reach then state.reach.cur = nil end
end
-- HAND POSES: a picked hand (or one of its fingers) given a whole shape at once - each finger's curl / spread and the
-- thumb across the palm set for what that hand's doing now (its context, as its sliders), on top of the animation's
-- hand there; the sliders fine-tune it after. c: curl (thumb .. little finger), s: spread, x: the thumb across
PS_HAND_POSES = {
  { k = 'anim',    t = 'As animated', c = { 0, 0, 0, 0, 0 },          s = { 0, 0, 0, 0, 0 },     x = 0 },
  { k = 'relaxed', t = 'Relaxed',     c = { 10, 25, 30, 35, 40 },     s = { 0, 0, 0, 0, 0 },     x = 0 },
  { k = 'fist',    t = 'Fist',        c = { 45, 100, 100, 100, 100 }, s = { 0, 0, 0, 0, 0 },     x = 35 },
  { k = 'open',    t = 'Open',        c = { -30, -45, -45, -45, -45 }, s = { 15, 8, 0, -6, -12 }, x = -15 },
  { k = 'flat',    t = 'Flat',        c = { -20, -60, -60, -60, -60 }, s = { 5, 2, 0, -2, -4 },   x = -10 },
  { k = 'point',   t = 'Point',       c = { 45, -55, 100, 100, 100 }, s = { 0, 0, 0, 0, 0 },     x = 35 },
  { k = 'thumb',   t = 'Thumb up',    c = { -40, 100, 100, 100, 100 }, s = { 0, 0, 0, 0, 0 },    x = -20 },
}
-- the hand picked: 'L' / 'R' (nil: no hand or finger picked)
function pickedHandSide()
  local sel = poseEdit and poseEdit.sel
  if type(sel) ~= 'string' then return nil end
  if sel:sub(1, 4) == 'hand' then return sel:sub(5, 5) end
  if sel:sub(1, 2) == 'fg' then return sel:sub(3, 3) end
  return nil
end
function M.poseStudioHandPose(k)
  local sd = pickedHandSide()
  if not (sd and hpKey and hpSet) then return end
  local P
  for _, p in ipairs(PS_HAND_POSES) do if p.k == k then P = p end end
  if not P then return end
  local ctx = (state.handCtx and state.handCtx[(sd == 'L') and 1 or 2]) or 'wheel'
  for f = 0, 4 do
    hpSet(hpKey(ctx, sd, f, 'c'), P.c[f + 1])
    hpSet(hpKey(ctx, sd, f, 's'), P.s[f + 1])
    for k = 1, 3 do hpSet(hpKey(ctx, sd, f, 'c' .. k), 0) end      -- (each joint's own curl: back to none)
  end
  hpSet(hpKey(ctx, sd, 0, 'x'), P.x)
end

-- the picked hand's pose (its fingers, its whole-hand move / turn, its wrist and elbow) copied onto the other hand,
-- mirrored across the car's middle - for what the hands are doing now (the wheel...). The other hand's own pose for
-- that is replaced. (Car-frame moves / turns: sideways ones and turns about up / ahead flip; a finger's own curl,
-- spread and thumb-across are the hand's own, the same)
HP_MIRROR_FLIP = { side = true, yaw = true, roll = true, wside = true, eside = true }
function M.poseStudioMirrorHand()
  local sd = pickedHandSide and pickedHandSide() or 'R'
  if not (hpTable and hpSet and hpKey) then return end
  local od = (sd == 'L') and 'R' or 'L'
  local ctx = (state.handCtx and state.handCtx[(sd == 'L') and 1 or 2]) or 'wheel'
  local t = hpTable()
  local from, gone = {}, {}
  local pre, opre = ctx .. '|' .. sd .. '|', ctx .. '|' .. od .. '|'
  for k, v in pairs(t) do
    if k:sub(1, #pre) == pre then from[#from + 1] = { k:sub(#pre + 1), v }
    elseif k:sub(1, #opre) == opre then gone[#gone + 1] = k:sub(#opre + 1) end
  end
  for _, r in ipairs(gone) do
    local f, dof = r:match('^([^|]+)|(.+)$')
    if f then hpSet(hpKey(ctx, od, f, dof), 0) end
  end
  for _, e in ipairs(from) do
    local f, dof = e[1]:match('^([^|]+)|(.+)$')
    if f then
      local v = tonumber(e[2]) or 0
      if f == 'h' and HP_MIRROR_FLIP[dof] then v = -v end
      hpSet(hpKey(ctx, od, f, dof), v)
    end
  end
  return #from
end

-- the range lever (handlebars): posed in high or low ('hi' / 'lo')
function M.poseStudioRangeEnd(e) if poseEditSetRangeEnd then poseEditSetRangeEnd(e) end end
-- the handbrake hand: posed with the lever at rest or pulled ('rest' / 'pull'); 'auto' - the posed pull forgotten,
-- the lever's swing worked out again
function M.poseStudioHbEnd(e)
  if e == 'auto' then cfg.hbPullSet = false; if poseEditSetHbEnd then poseEditSetHbEnd('rest') end; return end
  if poseEditSetHbEnd then poseEditSetHbEnd(e) end
end
-- the camera: 'focus' (on the joint picked), 'free' (let go - the free camera as ever), 'zoom' (by a factor),
-- 'orbit' (by degrees round / up)
function M.poseStudioCam(cmd, a, b)
  local B = basis()
  if cmd == 'free' then PS.cam = nil; return end
  if cmd == 'focus' then local id = (poseEdit and poseEdit.sel) or (PS.cam and PS.cam.id); if id then focus(id) end; return end
  local C = PS.cam
  if not (C and B) then return end
  local cur = camPos()
  local pj = poseEditJointWorld and poseEditJointWorld(C.id)
  if pj then C.at = pj end
  if cmd == 'zoom' then C.dist = max(PS_DIST_MIN, min(PS_DIST_MAX, C.dist * (tonumber(a) or 1)))
  elseif cmd == 'orbit' then
    C.yaw = C.yaw + rad(tonumber(a) or 0)
    C.pitch = max(-rad(PS_PITCH_MAX), min(rad(PS_PITCH_MAX), C.pitch + rad(tonumber(b) or 0)))
  end
  -- (eased there from where it is, not jumped)
  C.from, C.flyT = cur, 0
end
-- leaving with unsaved changes: the screen's answer first (save / discard), then it goes back to the game
function M.poseStudioAnswer(answer)
  if answer == 'save' then if save then save() end
  elseif answer == 'discard' then if cfgDiscard then cfgDiscard() end end
end

-- THE STUDIO'S POINTER: its screen covers the game, so the mouse comes from there - where it is (0..1 of the screen),
-- the left button (a click, held), the wheel (notches, + nearer) - for pose mode's balls, arrows and rings; and the
-- right button dragged: round the joint (degrees, as the screen works them out from the pixels)
function M.poseStudioMouse(x, y, down, clicked, wheel, inside)
  local vm = PS.vmouse or {}
  PS.vmouse = vm
  vm.x, vm.y = tonumber(x) or 0.5, tonumber(y) or 0.5
  vm.down = down == true or down == 1
  if clicked == true or clicked == 1 then vm.clicked = true end
  local w = tonumber(wheel) or 0
  if w ~= 0 then vm.wheel = (vm.wheel or 0) + w end
  vm.inside = inside ~= false
  vm.t = os.clock()
end
function M.poseStudioOrbit(dx, dy)
  local C = PS.cam
  if not C then return end
  C.yaw = C.yaw - rad((tonumber(dx) or 0) * PS_ORBIT_DEG_PX)
  C.pitch = max(-rad(PS_PITCH_MAX), min(rad(PS_PITCH_MAX), C.pitch + rad((tonumber(dy) or 0) * PS_ORBIT_DEG_PX)))
  C.from = nil
end
