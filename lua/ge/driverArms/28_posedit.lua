-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 28: POSE MODE - the driver's joints moved and turned on screen instead of with sliders.
-- (Advanced, the app's "Pose mode" button or its key.) The game's free camera; the car held where it is by its
-- own brakes (the engine left running); small orange balls on his joints - click one, then drag its arrows to
-- move it along the car's forward / left / up, its rings to turn it. The mouse wheel over a selected hand opens
-- it to a flat palm / closes it to a fist on what it holds (the shift hand, the handbrake hand: held on the knob /
-- lever while selected). Each handle works the same settings the sliders do (the sliders follow), so the
-- saved configs, the car presets, Reset and Save all work as ever.
-- How a drag drives its setting: the joint's own measured movement, a frame later, along the arrow (or round
-- the ring) - the setting stepped on by the rest still to go over how far the joint moves for it (learnt as
-- it goes: its way round and its size). So no setting needs its direction worked out by hand, and the joint
-- stays under the pointer whatever else the setting does to the pose.
local abs, min, max, sin, cos, rad, sqrt, pi, floor = math.abs, math.min, math.max, math.sin, math.cos, math.rad, math.sqrt, math.pi, math.floor
local atan2 = math.atan2 or math.atan
local pairs, ipairs, type, tostring, tonumber, pcall = pairs, ipairs, type, tostring, tonumber, pcall

PE_BALL_R = 0.025                        -- the joint balls: this big (m - a couple of inches across)
PE_ARROW_LEN = 0.11                      -- (old: the arrows' length in metres - now a set size on the screen, PE_ARROW_PX)
PE_RING_R = 0.075                        -- (old: the rings' size in metres - PE_RING_PX)
PE_ARROW_PX = 80                         -- the arrows: this long on the screen (px) - the same size however near or far
PE_RING_PX = 52                          -- the rings: this wide on the screen (px)
PE_PICK_PX = 8                           -- the pointer this near a handle (px) picks it
PE_HOLD_T = 0.25                         -- the shift / handbrake hand: this long to get to the knob / lever (s)
PE_GRIP_STEP = 0.1                       -- the mouse wheel: one notch opens / closes the hand this much (of -1 .. 1)
PE_LOG = false

poseEdit = poseEdit or { on = false }
local PE = poseEdit

local AXES = { fwd = vec3(0, -1, 0), left = vec3(1, 0, 0), up = vec3(0, 0, 1) }
local AX_COL = { fwd = { 0.25, 0.55, 1.0 }, left = { 1.0, 0.25, 0.25 }, up = { 0.3, 0.95, 0.3 } }
local AX_NAME = { fwd = 'forward / back', left = 'left / right', up = 'up / down' }
-- THE RINGS: round the joint's OWN axes (as it sits now - not the car's), coloured by what they do: red bends it
-- forward / back, green leans it in / out (to the side), blue twists it round itself
local ROLE_COL = { bend = { 1.0, 0.25, 0.25 }, side = { 0.3, 0.95, 0.3 }, twist = { 0.25, 0.55, 1.0 } }
local ROLE_NAME = { bend = 'bend forward / back', side = 'lean in / out', twist = 'twist' }

local function un(v) local l = v and v:length() or 0; if l < 1e-9 then return nil end; return v * (1 / l) end
local function hipsMid(P) local g = P.legs; if g and g[1] and g[2] and g[1].hip and g[2].hip then return (g[1].hip + g[2].hip) * 0.5 end end
local function shoulders(P) local a = P.arms; if a and a[1] and a[2] and a[1].shoulder and a[2].shoulder then return a[1].shoulder, a[2].shoulder end end
local function knuckle(P, i) local a = P.arms and P.arms[i]; return a and a.hand and a.hand[10] end
local function handVec(P, i, which)
  local a = P.arms and P.arms[i]; local H = a and a.hand
  if not (H and H[1] and H[10] and H[6] and H[18]) then return nil end
  if which == 'across' then return H[6] - H[18] end
  return H[10] - H[1]
end
local function anim0() return (activeAnim and activeAnim()) or (cfg.useACAnim and getAnim and getAnim(cfg.acAnim)) or nil end
-- which hand shifts / pulls the handbrake (1 left, 2 right), as the pose has it
local function shiftHandIdx()
  local a = anim0()
  local s = (a and a.shiftTiming and a.shiftTiming.invertHands) and 1 or 2
  if isMirrored and isMirrored() then s = 3 - s end
  return s
end
local function hbHandIdx() return (state.hb and state.hb.hand) or ((isMirrored and isMirrored()) and 1 or 2) end

-- THE JOINTS. pos(P): where it is (car-local; nil: not there now). move: { key, ax (fwd / left / up), r (its
-- first guess at how far the joint moves per unit of the setting along the arrow - the size and way round are
-- learnt from what it does), lo, hi }. turn: { key, ax (or axis(P)), v(P) (a direction on the joint that turns
-- with it - its turn measured from that), r, lo, hi }. grip: the setting the mouse wheel opens / closes.
-- hold: the hand put on the knob / lever while it's selected
-- the drawn driver's own joints (the walking character in the seat - 26_cardrv), else the pose's
local function J(P, name) local F = P.bot; local j = F and F._joints and F._joints[name]; return j end
local function cp(v) return v and vec3(v.x, v.y, v.z) end
-- a direction on a bone that turns with it, as square as can be to the axis it's turned round
-- (picked once when a drag starts, then kept: switching to another of the bone's directions part way
-- through a drag made the measured angle jump and the drag run off the wrong way - the head going up)
local BV_LOCK = {}
local function boneVec(P, name, ax)
  local f = P.bot and P.bot[name]
  if not (f and f.x and f.y and f.z) then return nil end
  local vs = { f.x, f.y, f.z }
  local k = name .. '|' .. ax.x .. ',' .. ax.y .. ',' .. ax.z
  local i = BV_LOCK[k]
  if not i then
    local bd
    for n, v in ipairs(vs) do local d = abs(v:dot(ax)); if not bd or d < bd then i, bd = n, d end end
    BV_LOCK[k] = i
  end
  return cp(vs[i])
end
local function sub(a, b) return a and b and (a - b) or nil end
-- a joint's own axes from its bone (along it) and a direction across it (its left - right): side (the axis it
-- bends forward / back round), fwd (where it faces: the axis it leans in / out round), along (the axis it twists
-- round). (Which way round each is doesn't matter - a drag learns that from what the joint does.)
local function axesOf(along, across)
  along = un(along)
  if not (along and across) then return nil end
  local side = un(across - along * across:dot(along))
  if not side then return nil end
  return { side = side, fwd = un(along:cross(side)), along = along }
end
local function axisFn(fr, which) return function(P) local f = fr(P); return f and f[which] end end
-- a bone's own frame (26_cardrv: x its left, y its back, z its up as it turns)
local function boneAx(P, name, k) local f = P.bot and P.bot[name]; return f and f[k] and cp(f[k]) end
local function sideName(sd) return (sd == 'L') and 'Left' or 'Right' end
local function legOf(P, side) local g = P.legs; return g and g[side == 'L' and 1 or 2] end
-- the foot's settings: with an action of this foot's picked (the gas / brake / heel-toe for the right; the clutch /
-- footrest / left-foot brake / parking brake pedal for the left), that action's own fit (fs_<action>_*, 01_config) -
-- else the foot's own position, under all of them
local FOOT_ACTS = { R = { throttle = true, brake = true, heeltoe = true }, L = { clutch = true, footrest = true, lbrake = true, pbrake = true } }
local function footKey(sd, base, dof)
  return function()
    local a = PE.act
    if a and FOOT_ACTS[sd][a] then return 'fs_' .. a .. '_' .. dof end
    return base .. sd
  end
end
local function footJoint(sd)
  return { id = 'foot' .. sd, name = sideName(sd) .. ' foot',
    pos = function(P) local g = legOf(P, sd); return g and g.ball end,
    move = { { key = footKey(sd, 'footFwd', 'fwd'), ax = 'fwd', r = 1, lo = -0.3, hi = 0.3 },
             { key = footKey(sd, 'footSlideSide', 'side'), ax = 'left', r = 1, lo = -0.25, hi = 0.25 },
             { key = footKey(sd, 'footSlideUp', 'up'), ax = 'up', r = 0.8, lo = -0.3, hi = 0.3 } },
    -- (its own axes: fx toward the toes, fy across it, fz square to the sole)
    turn = { { key = footKey(sd, 'footPitch', 'pitch'), role = 'bend', name = 'toes up / down', axis = function(P) local g = legOf(P, sd); return g and un(cp(g.fy)) end, v = function(P) local g = legOf(P, sd); return g and cp(g.fx) end, r = rad(1), lo = -180, hi = 180 },
             { key = footKey(sd, 'footYaw', 'yaw'), role = 'side', name = 'toes in / out', axis = function(P) local g = legOf(P, sd); return g and un(cp(g.fz)) end, v = function(P) local g = legOf(P, sd); return g and cp(g.fx) end, r = rad(1), lo = -60, hi = 60 },
             { key = footKey(sd, 'footRoll', 'roll'), role = 'twist', name = 'roll the sole', axis = function(P) local g = legOf(P, sd); return g and un(cp(g.fx)) end, v = function(P) local g = legOf(P, sd); return g and cp(g.fy) end, r = rad(1), lo = -60, hi = 60 } } }
end
local function kneeJoint(sd)
  local N = sideName(sd)
  local function axis(P) local h, a = J(P, N .. 'UpLeg'), J(P, N .. 'Foot'); return h and a and un(a - h) end
  local function v(P) local k, h = J(P, N .. 'Leg'), J(P, N .. 'UpLeg'); return sub(k, h) end
  return { id = 'knee' .. sd, name = N .. ' knee',
    pos = function(P) return J(P, N .. 'Leg') end,
    move = {},
    turn = { { key = 'kneeOut' .. sd, role = 'side', name = 'knee in / out', axis = axis, v = v, r = rad(1), lo = -45, hi = 60 } } }
end
local function heldBy(sd)
  local i = (sd == 'L') and 1 or 2
  local hk = PE.hold
  return (hk == 'shift' and shiftHandIdx() == i) or (hk == 'hb' and hbHandIdx() == i)
end
-- the elbow swung out / in round the line from the shoulder to the hand (the hand stays where it holds the rim):
-- the one ring the upper arm, the forearm and the wrist all have
local function elbowSwing(sd)
  local N = sideName(sd)
  return { key = 'elbowSwing' .. sd, role = 'side', name = 'swing the elbow out / in',
    axis = function(P) local s, w = J(P, N .. 'Arm'), J(P, N .. 'Hand'); return s and w and un(w - s) end,
    v = function(P) local e, s = J(P, N .. 'ForeArm'), J(P, N .. 'Arm'); return sub(e, s) end, r = rad(1), lo = -90, hi = 90 }
end
-- (the wrist's and the elbow's places, for what this hand's doing now - 37_fingers: kept with the hand's own pose)
local function armKeyFn(sd, dof)
  local i = (sd == 'L') and 1 or 2
  return function() return hpKey((state.handCtx and state.handCtx[i]) or 'wheel', sd, 'h', dof) end
end
-- the wrist: its arrows move it - the hand kept where it's posed, turned round its knuckles to meet it - and its
-- ring swings the elbow
local function wristJoint(sd)
  local N = sideName(sd)
  return { id = 'wrist' .. sd, name = N .. ' wrist',
    pos = function(P)
      local a = P.arms and P.arms[(sd == 'L') and 1 or 2]
      return J(P, N .. 'Hand') or (a and a.hand and a.hand[1]) or knuckle(P, (sd == 'L') and 1 or 2)
    end,
    move = { { key = armKeyFn(sd, 'wfwd'), ax = 'fwd', r = 1, lo = -0.25, hi = 0.25 },
             { key = armKeyFn(sd, 'wside'), ax = 'left', r = 1, lo = -0.25, hi = 0.25 },
             { key = armKeyFn(sd, 'wup'), ax = 'up', r = 1, lo = -0.25, hi = 0.25 } },
    turn = { elbowSwing(sd) } }
end
-- the elbow: its arrows move it as far as the arm allows - the hand kept where it's posed, the shoulder where it is
-- (it swings round the line between them, nearest to where it's put) - and its ring swings it
local function forearmJoint(sd)
  local N = sideName(sd)
  return { id = 'forearm' .. sd, name = N .. ' forearm (elbow)',
    pos = function(P) return J(P, N .. 'ForeArm') end,
    move = { { key = armKeyFn(sd, 'efwd'), ax = 'fwd', r = 1, lo = -0.5, hi = 0.5 },
             { key = armKeyFn(sd, 'eside'), ax = 'left', r = 1, lo = -0.5, hi = 0.5 },
             { key = armKeyFn(sd, 'eup'), ax = 'up', r = 1, lo = -0.5, hi = 0.5 } },
    turn = { elbowSwing(sd) } }
end
local function upperArmJoint(sd)
  local N = sideName(sd)
  return { id = 'upperArm' .. sd, name = N .. ' upper arm (shoulder)',
    pos = function(P) return J(P, N .. 'Arm') end,
    move = { { key = 'shFwd' .. sd, ax = 'fwd', r = 1, lo = -0.15, hi = 0.15 },
             { key = 'shSide' .. sd, ax = 'left', r = 1, lo = -0.15, hi = 0.15 },
             { key = 'shUp' .. sd, ax = 'up', r = 1, lo = -0.15, hi = 0.15 } },
    turn = { elbowSwing(sd) } }
end
-- the back: its rings bend it, its arrows move the upper body (the hips kept where they are)
local BACK_MOVE = { { key = 'seatLean', ax = 'fwd', r = 1, lo = -0.2, hi = 0.2 },
                    { key = 'chestSide', ax = 'left', r = 1, lo = -0.2, hi = 0.2 },
                    { key = 'chestUp', ax = 'up', r = 1, lo = -0.2, hi = 0.2 } }
local function shouldersVec(P) return sub(J(P, 'LeftArm'), J(P, 'RightArm')) end
local function hipsVec(P) return sub(J(P, 'LeftUpLeg'), J(P, 'RightUpLeg')) end
local HIPS_AX = function(P) return axesOf(sub(J(P, 'Neck'), J(P, 'Hips')), hipsVec(P)) end
local LOW_AX = function(P) return axesOf(sub(J(P, 'Neck'), J(P, 'Spine1')), shouldersVec(P)) end
local CHEST_AX = function(P) return axesOf(sub(J(P, 'Head'), J(P, 'Spine2')), shouldersVec(P)) end
-- the helmet (its own bone, on the head - the skinned driver wearing it): where it is, its own axes
local function helmetF(P) local f = P.bot and P.bot.DarsHelmet; return f and f.o and f end
local function helmetOn()
  if not (cfg.showHelmet and state.skinOn) then return false end
  local m = skinMetaGet and skinMetaGet()
  return m and m.helmetBone == 'DarsHelmet'
end
-- THE HANDS AND FINGERS (37_fingers): the hand's ball on its middle knuckle; picked, a ball on each fingertip, its
-- rings curl / spread that finger (the thumb also across the palm) - for what that hand's doing now (state.handCtx)
local FG_N = { 'Thumb', 'Index', 'Middle', 'Ring', 'Pinky' }
local FG_SHOW = { 'thumb', 'index finger', 'middle finger', 'ring finger', 'little finger' }
local function fingerKeyFn(sd, f, dof)
  local i = (sd == 'L') and 1 or 2
  return function() return hpKey((state.handCtx and state.handCtx[i]) or 'wheel', sd, f, dof) end
end
local function handOpen(sd) local s = PE.sel; return s ~= nil and (s == 'hand' .. sd or s:sub(1, 3) == 'fg' .. sd) end
local function fJ(P, sd, f, k) return J(P, sideName(sd) .. 'Hand' .. FG_N[f + 1] .. k) end
local function palmN(P, sd)
  local N = sideName(sd)
  local w, m, i, p = J(P, N .. 'Hand'), J(P, N .. 'HandMiddle1'), J(P, N .. 'HandIndex1'), J(P, N .. 'HandPinky1')
  if not (w and m and i and p) then return nil end
  return un((m - w):cross(i - p))
end
-- the hand itself: moved anywhere and turned any way for what it's doing (its arrows along the car's own axes, its
-- rings about them), on top of everything else - and picked, its fingers' balls come up
local function handKeyFn(sd, dof)
  local i = (sd == 'L') and 1 or 2
  return function() return hpKey((state.handCtx and state.handCtx[i]) or 'wheel', sd, 'h', dof) end
end
local function handJoint(sd)
  local i = (sd == 'L') and 1 or 2
  local function v(P) return cp(handVec(P, i)) end
  local function vx(P) return cp(handVec(P, i, 'across')) end
  return { id = 'hand' .. sd, name = sideName(sd) .. ' hand',
    pos = function(P)                                              -- (the middle of the hand: half way from the wrist to the knuckles)
      local N = sideName(sd)
      local a = P.arms and P.arms[i]
      local w = J(P, N .. 'Hand') or (a and a.hand and a.hand[1])
      local k = J(P, N .. 'HandMiddle1') or knuckle(P, i)
      if w and k then return w + (k - w) * 0.5 end
      return k or w
    end,
    move = { { key = handKeyFn(sd, 'fwd'), ax = 'fwd', r = 1, lo = -0.6, hi = 0.6 },
             { key = handKeyFn(sd, 'side'), ax = 'left', r = 1, lo = -0.6, hi = 0.6 },
             { key = handKeyFn(sd, 'up'), ax = 'up', r = 1, lo = -0.6, hi = 0.6 } },
    turn = { { key = handKeyFn(sd, 'pitch'), role = 'bend', name = 'tilt up / down', axis = function() return vec3(1, 0, 0) end, v = v, r = rad(1), lo = -180, hi = 180 },
             { key = handKeyFn(sd, 'yaw'), role = 'side', name = 'turn left / right', axis = function() return vec3(0, 0, 1) end, v = v, r = rad(1), lo = -180, hi = 180 },
             { key = handKeyFn(sd, 'roll'), role = 'twist', name = 'roll', axis = function() return vec3(0, -1, 0) end, v = vx, r = rad(1), lo = -180, hi = 180 } } }
end
-- the axis a finger bends round: across the hand (the knuckles' line), square to the finger - always pointing the same
-- way (toward the thumb's side), so its ring never flips over as the finger bends or straightens
function fingerBendAxis(P, sd, f)
  local N = sideName(sd)
  local a, b = fJ(P, sd, f, 1), fJ(P, sd, f, 2)
  local i, p = J(P, N .. 'HandIndex1'), J(P, N .. 'HandPinky1')
  if not (a and b and i and p) then return nil end
  local bu = un(b - a)
  local across = un(i - p)
  if not (bu and across) then return nil end
  local ax = un(across - bu * across:dot(bu))
  return ax or across
end
-- a finger's knuckle (the thumb's base): its ball on that joint - its ring turns the whole finger in toward the palm /
-- out of it (just at the knuckle, the finger kept as it is), and spreads it (the thumb also across the palm)
local function fingerJoint(sd, f)
  local function v(P) local a, b = fJ(P, sd, f, 1), fJ(P, sd, f, 4) or fJ(P, sd, f, 3); return sub(b, a) end
  local turn = {
    { key = fingerKeyFn(sd, f, 'c1'), role = 'bend', name = 'in / out of the palm',
      axis = function(P) return fingerBendAxis(P, sd, f) end, v = v, r = rad(1), lo = -60, hi = 110 },
    { key = fingerKeyFn(sd, f, 's'), role = 'side', name = 'spread left / right', axis = function(P) return palmN(P, sd) end, v = v, r = rad(1), lo = -40, hi = 40 },
  }
  if f == 0 then
    turn[3] = { key = fingerKeyFn(sd, f, 'x'), role = 'twist', name = 'across the palm',
      axis = function(P) local N = sideName(sd); local w, m = J(P, N .. 'Hand'), J(P, N .. 'HandMiddle1'); return w and m and un(m - w) end,
      v = v, r = rad(1), lo = -60, hi = 60 }
  end
  return { id = 'fg' .. sd .. f, name = sideName(sd) .. ' ' .. FG_SHOW[f + 1] .. ((f == 0) and ': base' or ': knuckle'),
    pos = function(P) return fJ(P, sd, f, 1) end,
    usable = function() return handOpen(sd) end,
    move = {}, turn = turn }
end
-- a finger's other joints (2 its middle joint, 3 its tip joint): a ball on that joint, its ring bending just that joint
-- (and what's past it) in / out
local FG_JOINT_SHOW = { 'knuckle', 'middle joint', 'tip joint' }
local FG_THUMB_SHOW = { 'base', 'middle joint', 'tip joint' }
local function fingerSegJoint(sd, f, k)
  -- (where this joint's bone points: to the next joint - the tip joint's bone has none in some skeletons: its own
  -- frame's axis along it, the one most along the bone before it, picked once per drag)
  local bn = sideName(sd) .. 'Hand' .. FG_N[f + 1] .. k
  local function v(P)
    local a, b = fJ(P, sd, f, k), fJ(P, sd, f, k + 1)
    if a and b and (b - a):length() > 1e-4 then return sub(b, a) end
    local fr = P.bot and P.bot[bn]
    local p0 = fJ(P, sd, f, k - 1)
    if not (fr and fr.x and fr.y and fr.z and a and p0) then return nil end
    local key = 'along|' .. bn
    local i = BV_LOCK[key]
    local vs = { fr.x, fr.y, fr.z }
    if not i then
      local d0 = un(a - p0)
      if not d0 then return nil end
      local bd
      for n_, vv in ipairs(vs) do local d = abs(vv:dot(d0)); if not bd or d > bd then i, bd = n_, d end end
      BV_LOCK[key] = i
    end
    return cp(vs[i])
  end
  local turn = {
    { key = fingerKeyFn(sd, f, 'c' .. k), role = 'bend', name = (k == 2) and 'bend the finger' or 'bend the tip',
      axis = function(P) return fingerBendAxis(P, sd, f) end, v = v, r = rad(1), lo = -45, hi = 110 },
  }
  local show = (f == 0) and FG_THUMB_SHOW or FG_JOINT_SHOW
  return { id = 'fg' .. sd .. f .. '_' .. k, name = sideName(sd) .. ' ' .. FG_SHOW[f + 1] .. ': ' .. show[k],
    pos = function(P) return fJ(P, sd, f, k) end,
    usable = function() return handOpen(sd) end,
    move = {}, turn = turn }
end
-- (a control's pose keys - 38_controls: for the control picked, at the end being posed)
local function ctlKeyFn(rest)
  return function()
    local e = PE.ctl and ctlEntry and ctlEntry(PE.ctl)
    return ctlKey(e and e.id or '?', (PE.ctlEnd or 'a') .. '|' .. rest)
  end
end
local function ctlHandIdx() local R = state.reach; return (R and R.out) or 2 end
PE_JOINTS = {
  { id = 'hips', name = 'Hips (the whole body)',
    pos = function(P) return J(P, 'Hips') end,
    move = { { key = 'seatFwd', ax = 'fwd', r = 1, lo = -0.5, hi = 0.5 },
             { key = 'acBodySide', ax = 'left', r = 1, lo = -0.25, hi = 0.25 },
             { key = 'acBodyUp', ax = 'up', r = 1, lo = -0.3, hi = 0.3 } },
    turn = { { key = 'torsoRecline', role = 'bend', name = 'recline / sit up', axis = axisFn(HIPS_AX, 'side'), v = function(P) return sub(J(P, 'Neck'), J(P, 'Hips')) end, r = rad(1), lo = -40, hi = 45 },
             { key = 'torsoLean', role = 'side', axis = axisFn(HIPS_AX, 'fwd'), v = function(P) return sub(J(P, 'Neck'), J(P, 'Hips')) end, r = rad(1), lo = -30, hi = 30 },
             { key = 'torsoTwist', role = 'twist', axis = axisFn(HIPS_AX, 'along'), v = shouldersVec, r = rad(1), lo = -40, hi = 40 } } },
  { id = 'lowChest', name = 'Lower chest (lower back)',
    pos = function(P) return J(P, 'Spine1') end,
    move = BACK_MOVE,
    turn = { { key = 'drvLowBend', role = 'bend', axis = axisFn(LOW_AX, 'side'), v = function(P) return sub(J(P, 'Neck'), J(P, 'Spine1')) end, r = rad(1), lo = 0, hi = 90 },
             { key = 'drvLowLean', role = 'side', axis = axisFn(LOW_AX, 'fwd'), v = function(P) return sub(J(P, 'Neck'), J(P, 'Spine1')) end, r = rad(1), lo = -45, hi = 45 },
             { key = 'drvLowTwist', role = 'twist', axis = axisFn(LOW_AX, 'along'), v = shouldersVec, r = rad(1), lo = -45, hi = 45 } } },
  { id = 'chest', name = 'Chest (upper back)',
    pos = function(P) return J(P, 'Spine2') end,
    move = BACK_MOVE,
    turn = { { key = 'drvHunch', role = 'bend', name = 'hunch / straighten', axis = axisFn(CHEST_AX, 'side'), v = function(P) return sub(J(P, 'Head'), J(P, 'Spine2')) end, r = rad(1), lo = 0, hi = 150 },
             { key = 'chestLean', role = 'side', axis = axisFn(CHEST_AX, 'fwd'), v = function(P) return sub(J(P, 'Head'), J(P, 'Spine2')) end, r = rad(1), lo = -45, hi = 45 },
             { key = 'chestTwist', role = 'twist', axis = axisFn(CHEST_AX, 'along'), v = shouldersVec, r = rad(1), lo = -60, hi = 60 } } },
  { id = 'head', name = 'Head',
    pos = function(P) return J(P, 'Head') end,
    move = { { key = 'drvNeck', ax = 'fwd', r = 0.003, lo = -40, hi = 40 } },
    turn = { { key = 'drvHeadDown', role = 'bend', name = 'nod down / up', axis = function(P) return boneAx(P, 'Head', 'x') end, v = function(P) return boneAx(P, 'Head', 'y') end, r = rad(1), lo = -45, hi = 60 },
             { key = 'headRoll', role = 'side', name = 'tilt to the side', axis = function(P) return boneAx(P, 'Head', 'y') end, v = function(P) return boneAx(P, 'Head', 'z') end, r = rad(1), lo = -45, hi = 45 },
             { key = 'headYaw', role = 'twist', name = 'look left / right', axis = function(P) return boneAx(P, 'Head', 'z') end, v = function(P) return boneAx(P, 'Head', 'y') end, r = rad(1), lo = -90, hi = 90 } } },
  -- the helmet: slid forward / back along where it faces and up / down along the head, pitched chin down / up round its own side axis
  { id = 'helmet', name = 'Helmet',
    pos = function(P) local f = helmetF(P); return f and (f.o + f.z * 0.15) end,
    usable = helmetOn,
    move = { { key = 'helmetSkinFwd', name = 'forward / back', axis = function(P) local f = helmetF(P); return f and (cp(f.y) * -1) end, col = AX_COL.fwd, r = 1, lo = -0.08, hi = 0.08 },
             { key = 'helmetSkinUp', name = 'up / down', axis = function(P) local f = helmetF(P); return f and cp(f.z) end, col = AX_COL.up, r = 1, lo = -0.08, hi = 0.08 } },
    turn = { { key = 'helmetSkinPitch', role = 'bend', name = 'chin down / up', axis = function(P) local f = helmetF(P); return f and cp(f.x) end, v = function(P) local f = helmetF(P); return f and cp(f.y) end, r = rad(1), lo = -30, hi = 30 } } },
  upperArmJoint('L'), upperArmJoint('R'), forearmJoint('L'), forearmJoint('R'), wristJoint('L'), wristJoint('R'),
  kneeJoint('L'), kneeJoint('R'), footJoint('L'), footJoint('R'),
  handJoint('L'), handJoint('R'),
  fingerJoint('L', 0), fingerJoint('L', 1), fingerJoint('L', 2), fingerJoint('L', 3), fingerJoint('L', 4),
  fingerJoint('R', 0), fingerJoint('R', 1), fingerJoint('R', 2), fingerJoint('R', 3), fingerJoint('R', 4),
  fingerSegJoint('L', 0, 2), fingerSegJoint('L', 0, 3), fingerSegJoint('L', 1, 2), fingerSegJoint('L', 1, 3), fingerSegJoint('L', 2, 2),
  fingerSegJoint('L', 2, 3), fingerSegJoint('L', 3, 2), fingerSegJoint('L', 3, 3), fingerSegJoint('L', 4, 2), fingerSegJoint('L', 4, 3),
  fingerSegJoint('R', 0, 2), fingerSegJoint('R', 0, 3), fingerSegJoint('R', 1, 2), fingerSegJoint('R', 1, 3), fingerSegJoint('R', 2, 2),
  fingerSegJoint('R', 2, 3), fingerSegJoint('R', 3, 2), fingerSegJoint('R', 3, 3), fingerSegJoint('R', 4, 2), fingerSegJoint('R', 4, 3),
  { id = 'shift', name = 'Shift hand (on the knob)', grip = 'gripShift', hold = 'shift',
    pos = function(P)
      if PE.hold == 'shift' and (PE.holdW or 0) > 0.95 then return J(P, sideName(shiftHandIdx() == 1 and 'L' or 'R') .. 'Hand') or knuckle(P, shiftHandIdx()) end
      return state.knobLocal or knuckle(P, shiftHandIdx())
    end,
    move = { { key = 'shifterFwd', ax = 'fwd', r = 1, lo = -1.0, hi = 1.0 },
             { key = 'shifterSide', ax = 'left', r = 1, lo = -1.0, hi = 1.0 },
             { key = 'shifterUp', ax = 'up', r = 1, lo = -1.0, hi = 1.0 } },
    -- (only a car with a shifter: without one this joint sat on the shift hand's knuckle on the wheel - the same hand
    -- as the handbrake's, so picking the handbrake hand picked this instead)
    usable = function() return state.knobLocal ~= nil and PE.hold ~= 'hb' end },
  { id = 'hb', name = 'Handbrake hand', grip = 'gripHb', hold = 'hb',
    pos = function(P)
      if PE.hold == 'hb' and (PE.holdW or 0) > 0.95 and state.hb and (state.hb.w or 0) > 0.95 then return J(P, sideName(hbHandIdx() == 1 and 'L' or 'R') .. 'Hand') or knuckle(P, hbHandIdx()) end
      return state.hbGripLocal
    end,
    move = { { key = 'hbGripFwd', ax = 'fwd', r = 1, lo = -1.0, hi = 1.0 },
             { key = 'hbGripSide', ax = 'left', r = 1, lo = -1.0, hi = 1.0 },
             { key = 'hbGripUp', ax = 'up', r = 1, lo = -1.0, hi = 1.0 } },
    turn = { { key = 'hbWristPitch', role = 'bend', name = 'bend the wrist up / down', axis = axisFn(function(P) local i = hbHandIdx(); return axesOf(handVec(P, i), handVec(P, i, 'across')) end, 'side'), v = function(P) return cp(handVec(P, hbHandIdx())) end, r = rad(1), lo = -90, hi = 90 },
             { key = 'hbWristYaw', role = 'side', name = 'bend the wrist in / out', axis = axisFn(function(P) local i = hbHandIdx(); return axesOf(handVec(P, i), handVec(P, i, 'across')) end, 'fwd'), v = function(P) return cp(handVec(P, hbHandIdx())) end, r = rad(1), lo = -90, hi = 90 },
             { key = 'hbWristRoll', role = 'twist', name = 'roll the hand', axis = axisFn(function(P) local i = hbHandIdx(); return axesOf(handVec(P, i), handVec(P, i, 'across')) end, 'along'), v = function(P) return cp(handVec(P, hbHandIdx(), 'across')) end, r = rad(1), lo = -180, hi = 180 } },
    usable = function() return state.hbGripLocal ~= nil end },
  { id = 'dashHand', name = 'Hand on the dash parking brake',
    pos = function(P) local R = state.reach; local i = R and R.out; return i and (J(P, sideName(i == 1 and 'L' or 'R') .. 'Hand') or knuckle(P, i)) end,
    move = { { key = 'reachFwd', ax = 'fwd', r = 1, lo = -1.0, hi = 1.0 },
             { key = 'reachSide', ax = 'left', r = 1, lo = -1.0, hi = 1.0 },
             { key = 'reachUp', ax = 'up', r = 1, lo = -1.0, hi = 1.0 } },
    turn = { { key = 'reachRoll', role = 'twist', name = 'roll the hand', axis = axisFn(function(P) local R = state.reach; local i = R and R.out; return i and axesOf(handVec(P, i), handVec(P, i, 'across')) end, 'along'), v = function(P) local R = state.reach; local i = R and R.out; return i and cp(handVec(P, i, 'across')) end, r = rad(1), lo = -180, hi = 180 } },
    usable = function() return PE.act == 'dashpb' and state.reach and (state.reach.w or 0) > 0.9 end },
  -- (a control in the car, picked in the studio - 38_controls: its hand's place on it and its wrist, at the end shown)
  { id = 'ctlHand', name = 'Hand on the control', act = 'ctl',
    pos = function(P) local i = ctlHandIdx(); return J(P, sideName(i == 1 and 'L' or 'R') .. 'Hand') or knuckle(P, i) end,
    move = { { key = ctlKeyFn('fwd'), ax = 'fwd', r = 1, lo = -0.3, hi = 0.3 },
             { key = ctlKeyFn('side'), ax = 'left', r = 1, lo = -0.3, hi = 0.3 },
             { key = ctlKeyFn('up'), ax = 'up', r = 1, lo = -0.3, hi = 0.3 } },
    turn = { { key = ctlKeyFn('pitch'), role = 'bend', name = 'bend the wrist up / down', axis = axisFn(function(P) local i = ctlHandIdx(); return axesOf(handVec(P, i), handVec(P, i, 'across')) end, 'side'), v = function(P) return cp(handVec(P, ctlHandIdx())) end, r = rad(1), lo = -90, hi = 90 },
             { key = ctlKeyFn('yaw'), role = 'side', name = 'bend the wrist in / out', axis = axisFn(function(P) local i = ctlHandIdx(); return axesOf(handVec(P, i), handVec(P, i, 'across')) end, 'fwd'), v = function(P) return cp(handVec(P, ctlHandIdx())) end, r = rad(1), lo = -90, hi = 90 },
             { key = ctlKeyFn('roll'), role = 'twist', name = 'roll the hand', axis = axisFn(function(P) local i = ctlHandIdx(); return axesOf(handVec(P, i), handVec(P, i, 'across')) end, 'along'), v = function(P) return cp(handVec(P, ctlHandIdx(), 'across')) end, r = rad(1), lo = -180, hi = 180 } },
    usable = function() return PE.act == 'ctl' and PE.ctl ~= nil and state.reach ~= nil and (state.reach.w or 0) > 0.9 end },
  -- (handlebars: the right hand on the range lever, hi / lo - 36_handlebar)
  { id = 'rangeHand', name = 'Hand on the range lever', act = 'range',
    -- (on the lever's knob till the hand's there, then on the hand)
    pos = function(P)
      local S = state.barRangeSt
      if PE.act == 'range' and S and (S.w or 0) > 0.95 then return J(P, 'RightHand') or knuckle(P, 2) end
      return S and S.loc
    end,
    move = { { key = 'rangeFwd', ax = 'fwd', r = 1, lo = -0.3, hi = 0.3 },
             { key = 'rangeSide', ax = 'left', r = 1, lo = -0.3, hi = 0.3 },
             { key = 'rangeUp', ax = 'up', r = 1, lo = -0.3, hi = 0.3 } },
    usable = function() return barOn and barOn() and state.barG ~= nil and state.barRange ~= nil end },
}
local JBY = {}
for _, j in ipairs(PE_JOINTS) do JBY[j.id] = j end

-- HANDLEBARS (36_handlebar): each wrist's handles then move the fist along its grip - the bar's own left / ahead /
-- up - its ring turns the hand round the bar, the mouse wheel opens / closes it. As a car: the wrist's own (the
-- elbow's swing only - the hand stays on the rim)
local function barAxis(k) return function() local G = state.barG; return G and G[k] and cp(G[k]) end end
local function barWristSet(sd)
  local i = (sd == 'L') and 1 or 2
  return {
    move = { { key = 'barHandSide' .. sd, name = 'along the grip', axis = barAxis('a'), col = AX_COL.left, r = 1, lo = -0.15, hi = 0.15 },
             { key = 'barHandFwd' .. sd, name = 'forward / back', axis = barAxis('f'), col = AX_COL.fwd, r = 1, lo = -0.15, hi = 0.15 },
             { key = 'barHandUp' .. sd, name = 'up / down', axis = barAxis('up'), col = AX_COL.up, r = 1, lo = -0.15, hi = 0.15 } },
    turn = { { key = 'barWrist' .. sd, role = 'bend', name = 'turn the hand round the bar', axis = barAxis('a'),
               v = function(P) return cp(handVec(P, i)) end, r = rad(1), lo = -90, hi = 90 },
             { key = 'barWristYaw' .. sd, role = 'twist', name = 'turn the wrist in / out', axis = barAxis('up'),
               v = function(P) return cp(handVec(P, i)) end, r = rad(1), lo = -60, hi = 60 }, elbowSwing(sd) },
    grip = 'barGrip' .. sd }
end
local WRIST_SETS = { car = {}, bar = {} }
for _, sd in ipairs({ 'L', 'R' }) do
  local j = JBY['wrist' .. sd]
  WRIST_SETS.car[sd] = { move = j.move, turn = j.turn, grip = j.grip }
  WRIST_SETS.bar[sd] = barWristSet(sd)
end
local function onBar() return barOn and barOn() and state.barG ~= nil end
local function wristSets()
  local set = onBar() and WRIST_SETS.bar or WRIST_SETS.car
  for _, sd in ipairs({ 'L', 'R' }) do
    local j, s = JBY['wrist' .. sd], set[sd]
    if j.move ~= s.move then j.move, j.turn, j.grip = s.move, s.turn, s.grip; if PE.sel == j.id then PE.drag = nil end end
  end
end

-- THE HANDBRAKE HAND'S TWO ENDS: posed with the lever at rest (hbGrip*, hbWrist*) and pulled (hbPull*, the same
-- handles on those) - the hand then goes from one to the other as it's pulled (05_body hbPosedGrip)
local HB_PULL_KEY = { hbGripFwd = 'hbPullFwd', hbGripSide = 'hbPullSide', hbGripUp = 'hbPullUp',
                      hbWristPitch = 'hbPullWristPitch', hbWristYaw = 'hbPullWristYaw', hbWristRoll = 'hbPullWristRoll' }
local function hbSwapped(list)
  local out = {}
  for i, e in ipairs(list or {}) do
    local c = {}
    for k, v in pairs(e) do c[k] = v end
    c.key = HB_PULL_KEY[e.key] or e.key
    out[i] = c
  end
  return out
end
-- THE RANGE LEVER'S TWO ENDS (handlebars - 36_handlebar): the hand posed with it in high and in low
local RANGE_SETS = { hi = JBY.rangeHand.move, lo = {} }
for i, e in ipairs(JBY.rangeHand.move) do
  local c = {}
  for k, v in pairs(e) do c[k] = v end
  c.key = 'rangeLo' .. e.key:sub(6)                                  -- (rangeFwd -> rangeLoFwd ...)
  RANGE_SETS.lo[i] = c
end
function poseEditSetRangeEnd(e)
  e = (e == 'lo') and 'lo' or 'hi'
  PE.rangeEnd = e
  JBY.rangeHand.move = RANGE_SETS[e]
  PE.drag = nil
end
local HB_SETS = { rest = { move = JBY.hb.move, turn = JBY.hb.turn } }
HB_SETS.pull = { move = hbSwapped(JBY.hb.move), turn = hbSwapped(JBY.hb.turn) }
function poseEditHbEnd() if not (PE.on and PE.hold == 'hb') then return nil end return PE.hbEnd or 'rest' end
function poseEditSetHbEnd(e)
  e = (e == 'pull') and 'pull' or 'rest'
  if e == 'pull' and not cfg.hbPullSet and hbPullInit then hbPullInit() end
  PE.hbEnd = e
  JBY.hb.move, JBY.hb.turn = HB_SETS[e].move, HB_SETS[e].turn
  PE.drag = nil
  if PE_LOG then log('I', logTag, 'Pose mode: the handbrake hand ' .. (e == 'pull' and 'with the lever pulled' or 'with the lever at rest')) end
end

---------------------------------------------------------------- on / off
function poseEditOn() return PE.on == true end
-- the hand held on the knob / lever (for 08_frame / 03_vehicle): 'shift' / 'hb' / nil, and how far it's there
function poseEditHold() if not PE.on then return nil, 0 end return PE.hold, PE.holdW or 0 end
-- THE ACTION BEING POSED (the app's row in pose mode): 'drive' (as driving - the pedals as you press them), the
-- right foot on the gas / brake / heel-toeing, the left on the clutch / footrest / braking / the parking brake
-- pedal, the hand on the shifter / handbrake lever / dash parking brake. Its pedals / lever held, the limbs on
-- them - each one's own fit set with the joints then
PE_ACTS = { drive = 'Driving', throttle = 'Gas', brake = 'Brake', heeltoe = 'Heel-toe', clutch = 'Clutch', footrest = 'Footrest',
            lbrake = 'Left-foot brake', pbrake = 'Parking brake pedal', shift = 'Shifter', hb = 'Handbrake lever', dashpb = 'Dash parking brake',
            range = 'Range lever', ctl = 'Controls' }
PE_ACT_ORDER = { 'drive', 'throttle', 'brake', 'heeltoe', 'clutch', 'footrest', 'lbrake', 'pbrake', 'shift', 'hb', 'dashpb', 'range', 'ctl' }
function poseEditAct() if not PE.on then return nil end return PE.act end
function poseEditSetAct(k)
  if not PE.on or not PE_ACTS[k] then return end
  PE.act = (k ~= 'drive') and k or nil
  local hold = (k == 'shift' or k == 'hb') and k or nil
  if hold ~= PE.hold then PE.hold, PE.holdW = hold, 0 end
  PE.sel, PE.drag = nil, nil
  poseEditSetHbEnd('rest')
  poseEditSetRangeEnd('hi')
  if k ~= 'ctl' then PE.ctl = nil end
  PE.ctlEnd = 'a'
  if PE_LOG then log('I', logTag, 'Pose mode: posing ' .. PE_ACTS[k]) end
end
-- the control being posed (38_controls: its trigger) and its end ('a' at rest / 'b' moved)
function poseEditSetCtl(t)
  if not PE.on then return end
  if PE.act ~= 'ctl' then poseEditSetAct('ctl') end
  PE.ctl, PE.ctlEnd, PE.drag = t, 'a', nil
  if state.reach then state.reach.cur = nil end                     -- (to this one at once)
end
function poseEditSetCtlEnd(e) PE.ctlEnd = (e == 'b') and 'b' or 'a'; PE.drag = nil end
-- the actions this car has (for the app)
function poseEditActs()
  local out = {}
  -- (handlebars: no pedals, no lever - just as he rides)
  if onBar() then
    local o = { { k = 'drive', t = PE_ACTS.drive } }
    if state.knobLocal ~= nil then o[#o + 1] = { k = 'shift', t = PE_ACTS.shift } end
    if state.barRange ~= nil then o[#o + 1] = { k = 'range', t = PE_ACTS.range } end
    if state.ctl and #(state.ctl.list or {}) > 0 then o[#o + 1] = { k = 'ctl', t = PE_ACTS.ctl } end
    return o
  end
  local pc = state.pedalCandidates or {}
  local has = { drive = true, throttle = true, brake = true, heeltoe = cfg.heelToe ~= false, clutch = pc.clutch ~= nil and #pc.clutch > 0,
                footrest = true, lbrake = true, pbrake = state.hbFoot == true, shift = state.knobLocal ~= nil,
                hb = state.hbGripLocal ~= nil and not state.hbFoot, dashpb = state.hbTrig ~= nil and state.hbTrig.t ~= nil,
                ctl = state.ctl ~= nil and #(state.ctl.list or {}) > 0 }
  for _, k in ipairs(PE_ACT_ORDER) do if has[k] then out[#out + 1] = { k = k, t = PE_ACTS[k] } end end
  return out
end

local function playerCar()
  local okV, v = pcall(getPlayerVehicle, 0)
  if not (okV and v) then return nil end
  if tostring(v:getJBeamFilename()) == 'unicycle' then return nil end
  return v
end
local function freeze(veh, on)
  if veh and veh.queueLuaCommand then pcall(function() veh:queueLuaCommand('if controller and controller.setFreeze then controller.setFreeze(' .. (on and 1 or 0) .. ') end') end) end
end
-- (the game's seats - 0.40: which seat you're in, kept through pose mode. Out of it in another seat (the passenger's:
-- the car's driving controls are switched off for a passenger), you're put back in the one you had - the game's own
-- requestEnterSeat)
local function seatNow()
  local so = gameplay_seatOccupants
  local okP, p = pcall(function() return so and so.getPlayerPresence and so.getPlayerPresence(0) end)
  return okP and type(p) == 'table' and p or nil
end
local function seatBack(vid)
  local want = PE.seat
  PE.seat = nil
  if not (want and vid) then return end
  local p = seatNow()
  if p and p.vehicleId == vid and p.seatId == want then return end
  local so = gameplay_seatOccupants
  if so and so.requestEnterSeat then
    local okE = pcall(so.requestEnterSeat, vid, want, 0)
    log('W', logTag, 'Pose mode: you were in seat ' .. tostring(p and p.seatId) .. ' - put back in ' .. tostring(want) .. (okE and '' or ' (failed)'))
  end
end
local function camBack()
  local vid = be and be:getPlayerVehicleID(0)
  local cams = vid and core_camera and core_camera.getCameraDataById and core_camera.getCameraDataById(vid)
  local mine = cams and cams[FBD_CAM]
  if mine and not mine.hidden then pcall(core_camera.setByName, 0, FBD_CAM)
  else
    local dn = vid and core_camera.getDriverCameraNameById and core_camera.getDriverCameraNameById(vid)
    pcall(core_camera.setByName, 0, dn or 'orbit')
  end
end

-- the free camera put in the passenger seat looking across at him (his head mirrored across the car's middle, a
-- little back), not left wherever the free camera last was - the map's origin, the first time
PE_CAM_SEAT_BACK = 0.15                  -- (m) behind where the passenger's head would be
local function camToPassenger()
  local P, B = state.lastPose, state.poseBasis
  local F = P and P.bot and P.bot._joints
  local head, chest = F and F.Head, F and (F.Spine2 or F.Spine1)
  if not (B and head and chest) then return false end
  local hw = B.ref + B.L * head.x + B.B * head.y + B.U * head.z
  local cw = B.ref + B.L * chest.x + B.B * chest.y + B.U * chest.z
  -- (mirrored: his head's sideways place the other side of the car's middle - the ref node's line)
  local pos = B.ref + B.L * (-head.x) + B.B * (head.y + PE_CAM_SEAT_BACK) + B.U * head.z
  local look = (cw + (hw - cw) * 0.3) - pos
  if look:length() < 0.1 then return false end
  local q = quatFromDir(look:normalized(), B.U)
  local ok = pcall(core_camera.setPosRot, 0, pos.x, pos.y, pos.z, q.x, q.y, q.z, q.w)
  -- (logged once per start: where it was put, where he is, where it really is now)
  if PE_LOG and not PE.camSeatLogged then
    PE.camSeatLogged = true
    local okC, c = pcall(core_camera.getPosition)
    log('I', logTag, string.format('Pose mode camera: put at %.2f, %.2f, %.2f (passenger seat) looking at %.2f, %.2f, %.2f | his head %.2f, %.2f, %.2f | the camera now %s | car ref %.2f, %.2f, %.2f',
      pos.x, pos.y, pos.z, (pos + look).x, (pos + look).y, (pos + look).z, hw.x, hw.y, hw.z,
      (okC and c) and string.format('%.2f, %.2f, %.2f', c.x, c.y, c.z) or '?', B.ref.x, B.ref.y, B.ref.z))
  end
  return ok
end
function poseEditCamToPassenger() return camToPassenger() end

function poseEditStart()
  if PE.on then return true end
  local veh = playerCar()
  if not (veh and cfg and cfg.enabled and state.ok and state.lastPose and state.poseBasis) then
    if ui_message then ui_message('DARS: pose mode needs you in a car with the driver on', 3, 'driverArms') end
    return false
  end
  PE.on, PE.vid, PE.sel, PE.drag, PE.hold, PE.holdW, PE.prompt, PE.act = true, veh:getId(), nil, nil, nil, 0, nil, nil
  PE.placeArm = false
  PE.hbEnd = 'rest'; JBY.hb.move, JBY.hb.turn = HB_SETS.rest.move, HB_SETS.rest.turn
  poseEditSetRangeEnd('hi')
  PE.fpx = nil
  freeze(veh, true)
  wristSets()
  -- (the game's clickable spots in the car - a seat to sit in / get out from, doors...: off while posing - a click on
  -- a joint went through to them. The game's own action filter)
  pcall(function()
    core_input_actionFilter.setGroup('dars_poseTriggers', { 'triggerAction0', 'triggerAction1', 'triggerAction2' })
    core_input_actionFilter.addAction(0, 'dars_poseTriggers', true)
  end)
  do local p = seatNow(); PE.seat = (p and p.vehicleId == PE.vid) and p.seatId or nil end
  pcall(core_camera.setByName, 0, 'free')
  -- (and put in the passenger seat - again for a few frames: the free camera can take a frame to come on)
  PE.camSeatLogged = nil
  camToPassenger(); PE.camSeatN = 4
  if PE_LOG then log('I', logTag, 'Pose mode: on (' .. tostring(state.model) .. ') - the free camera from the passenger seat, the car held') end
  return true
end
local function finish()
  local veh = PE.vid and scenetree.findObjectById(PE.vid)
  freeze(veh, false)
  pcall(function() core_input_actionFilter.addAction(0, 'dars_poseTriggers', false) end)
  seatBack(PE.vid)
  PE.on, PE.sel, PE.drag, PE.hold, PE.holdW, PE.prompt, PE.act = false, nil, nil, nil, 0, nil, nil
  PE.placeArm = false
  if poseTools then poseTools.place, poseTools.walk = nil, nil end
  PE.hbEnd = 'rest'; JBY.hb.move, JBY.hb.turn = HB_SETS.rest.move, HB_SETS.rest.turn
  poseEditSetRangeEnd('hi')
  camBack()
  if PE_LOG then log('I', logTag, 'Pose mode: off') end
end
-- leaving: with unsaved changes the app asks first (Save / Discard / Cancel); asked again while it's asking:
-- left with them kept, unsaved
function poseEditStop(answer)
  if not PE.on then return end
  if answer == 'save' then if save then save() end; finish(); return end
  if answer == 'discard' then if cfgDiscard then cfgDiscard() end; finish(); return end
  if answer == 'cancel' then PE.prompt = nil; return end
  if answer == 'keep' then PE.prompt = nil; finish(); return end            -- (the pose studio closed: changes kept, unsaved)
  if PE.prompt then finish(); return end
  if cfgDirty and cfgDirty() then PE.prompt = 'leavePose'; return end
  finish()
end
function M.poseEditToggle()
  if PE.on then poseEditStop() else poseEditStart() end
end
-- (got out, changed car, driver switched off: pose mode just ends - changes kept, unsaved)
function poseEditCheck()
  if not PE.on then return end
  local veh = playerCar()
  if not veh or veh:getId() ~= PE.vid or not (cfg and cfg.enabled) then
    PE.prompt = nil
    finish()
  end
end

---------------------------------------------------------------- maths
local function toWorld(B, p) return B.ref + B.L * p.x + B.B * p.y + B.U * p.z end
local function dirWorld(B, d) return B.L * d.x + B.B * d.y + B.U * d.z end
local function toLocal(B, w) local d = w - B.ref; return vec3(d:dot(B.L), d:dot(B.B), d:dot(B.U)) end
local function dirLocal(B, d) return vec3(d:dot(B.L), d:dot(B.B), d:dot(B.U)) end
-- a direction square to n (for a ring's drawing / angles)
local function perpOf(n)
  local a = (abs(n.z) < 0.9) and vec3(0, 0, 1) or vec3(1, 0, 0)
  return un(a - n * a:dot(n))
end
-- signed angle of v1 from v0 round axis n (both squared off n first)
local function angleAbout(n, v0, v1)
  if not (v0 and v1) then return nil end
  local a, b = v0 - n * v0:dot(n), v1 - n * v1:dot(n)
  if a:length() < 1e-6 or b:length() < 1e-6 then return nil end
  return atan2(a:cross(b):dot(n), a:dot(b))
end
local function wrapPi(a) while a > pi do a = a - 2 * pi end; while a < -pi do a = a + 2 * pi end; return a end

-- the view: where a world point lands on the screen (x, y px, its depth; nil behind the eye). The focal length
-- in px from the camera's field of view (taken as vertical), set right by the mouse's own ray when it's well off
-- the middle (the pointer is where that ray goes) - whichever way the game counts its field of view
local V = {}
local function viewUpdate(vp)
  if not (core_camera and core_camera.getPosition) then return false end
  V.pos, V.f, V.r, V.u = core_camera.getPosition(), core_camera.getForward(), core_camera.getRight(), core_camera.getUp()
  if not (V.pos and V.f and V.r and V.u) then return false end
  V.cx, V.cy = vp.Pos.x + vp.Size.x * 0.5, vp.Pos.y + vp.Size.y * 0.5
  V.x0, V.y0, V.x1, V.y1 = vp.Pos.x, vp.Pos.y, vp.Pos.x + vp.Size.x, vp.Pos.y + vp.Size.y
  -- (the screen's scale: from the camera's field of view this frame - a zoom or another camera changes it at once -
  -- times what the pointer's own ray says it really is, learned slowly: the handles stay on what they're drawn for)
  local okF, fov = pcall(core_camera.getFovDeg)
  fov = (okF and tonumber(fov)) or 60
  local fFov = (vp.Size.y * 0.5) / math.tan(rad(fov) * 0.5)
  PE.fpxK = PE.fpxK or 1
  PE.fpx = fFov * PE.fpxK
  local okR, ray = pcall(getCameraMouseRay)
  if okR and ray and ray.dir and PE.mx then
    local d = vec3(ray.dir.x, ray.dir.y, ray.dir.z)
    local df = d:dot(V.f)
    if df > 0.2 then
      local a, b = d:dot(V.r) / df, d:dot(V.u) / df
      local est
      if abs(PE.mx - V.cx) > 60 and abs(a) > 0.03 then est = (PE.mx - V.cx) / a end
      if abs(PE.my - V.cy) > 60 and abs(b) > 0.03 then local e2 = (V.cy - PE.my) / b; est = est and (est + e2) * 0.5 or e2 end
      if est and est > 50 and est < 20000 then
        local k = clampN(est / fFov, 0.5, 2)
        PE.fpxK = PE.fpxK + (k - PE.fpxK) * 0.05
        PE.fpx = fFov * PE.fpxK
      end
    end
    V.ro, V.rd = vec3(ray.pos.x, ray.pos.y, ray.pos.z), d
  else V.ro, V.rd = nil, nil end
  return true
end
local function proj(w)
  local d = w - V.pos
  local z = d:dot(V.f)
  if z < 0.05 then return nil end
  return V.cx + PE.fpx * d:dot(V.r) / z, V.cy - PE.fpx * d:dot(V.u) / z, z
end
local function segDist(px, py, ax, ay, bx, by)
  local dx, dy = bx - ax, by - ay
  local l2 = dx * dx + dy * dy
  local t = l2 > 1e-6 and max(0, min(1, ((px - ax) * dx + (py - ay) * dy) / l2)) or 0
  local qx, qy = ax + dx * t - px, ay + dy * t - py
  return sqrt(qx * qx + qy * qy)
end
-- along the line P0 + A t (world): the t nearest the mouse's ray
local function rayLineT(P0, A)
  if not V.ro then return nil end
  local w0 = P0 - V.ro
  local b = A:dot(V.rd)
  local den = 1 - b * b
  if den < 1e-4 then return nil end
  local d, e = A:dot(w0), V.rd:dot(w0)
  return (b * e - d) / den
end
-- the mouse's ray on the plane through C square to n (world): its angle round n from e1 (nil: edge on)
local function rayPlaneAngle(C, n, e1)
  if not V.ro then return nil end
  local dn = V.rd:dot(n)
  if abs(dn) < 0.08 then return nil end
  local t = (C - V.ro):dot(n) / dn
  if t <= 0 then return nil end
  local q = V.ro + V.rd * t - C
  local e2 = n:cross(e1)
  return atan2(q:dot(e2), q:dot(e1))
end

---------------------------------------------------------------- the handles of the selected joint
local function jointUsable(j)
  if j.usable and not j.usable() then return false end
  if j.hide and j.hide() then return false end
  return true
end
local function turnAxis(B, P, t)
  if t.axis then return t.axis(P) end
  return AXES[t.ax]
end
-- each handle: { kind = 'move' / 'turn', dof, A (local unit), Aw (world unit), C (world centre) }
local function holdReady(j)
  if not j.hold then return true end
  if PE.hold ~= j.hold or (PE.holdW or 0) < 1 then return false end
  if j.hold == 'hb' then return state.hb ~= nil and (state.hb.w or 0) > 0.95 end
  return true
end
local function handlesOf(j, P, B, Cl)
  local out = {}
  if not holdReady(j) then return out end           -- (the hand still on its way to the knob / lever)
  local C = toWorld(B, Cl)
  for _, m in ipairs(j.move or {}) do
    local A = (m.axis and un(m.axis(P))) or AXES[m.ax]
    if A then out[#out + 1] = { kind = 'move', dof = m, A = A, Aw = un(dirWorld(B, A)), C = C, col = m.col or AX_COL[m.ax] or { 1, 0.85, 0.2 },
                                label = m.name or AX_NAME[m.ax] or 'move' } end
  end
  for _, t in ipairs(j.turn or {}) do
    local A = turnAxis(B, P, t)
    A = A and un(A)
    if A then out[#out + 1] = { kind = 'turn', dof = t, A = A, Aw = un(dirWorld(B, A)), C = C, col = (t.role and ROLE_COL[t.role]) or (t.ax and AX_COL[t.ax]) or { 1, 0.85, 0.2 },
                                label = t.name or (t.role and ROLE_NAME[t.role]) or 'turn' } end
  end
  return out
end

---------------------------------------------------------------- dragging: the setting stepped by the joint's own movement
local function setKey(key, v)
  v = floor(v * 10000 + 0.5) / 10000
  if type(key) == 'string' and key:sub(1, 3) == 'hp:' then if hpSet then hpSet(key, v) end; return end   -- (a finger's - 37_fingers)
  if M.uiSet then M.uiSet(key, v) else cfg[key] = v end
end
local function measure(D, P, B)
  local j, dof = D.j, D.dof
  local pl = j.pos(P)
  if not pl then return nil end
  if D.kind == 'move' then return (pl - D.P0):dot(D.A) end
  local v = dof.v and dof.v(P)
  local a = v and angleAbout(D.A, D.v0, v)
  return a
end
local function dragStart(h, P, B)
  local j = JBY[PE.sel]
  local P0 = j.pos(P)
  if not P0 then return end
  P0 = vec3(P0.x, P0.y, P0.z)
  local D = { j = j, kind = h.kind, dof = h.dof, A = h.A, label = h.label, Aw = h.Aw, P0 = P0, Cw = h.C, keyName = (type(h.dof.key) == 'function') and h.dof.key() or h.dof.key,
              r = h.dof.r or 1, r0 = abs(h.dof.r or 1), want = 0 }
  D.key0 = cfgNum(D.keyName)
  D.key = D.key0
  if h.kind == 'move' then
    D.t0 = rayLineT(h.C, h.Aw)
    if not D.t0 then return end
  else
    D.e1 = perpOf(h.Aw)
    D.a0 = rayPlaneAngle(h.C, h.Aw, D.e1)
    if not D.a0 then return end
    BV_LOCK = {}
    D.v0 = h.dof.v and h.dof.v(P)
    D.v0 = D.v0 and vec3(D.v0.x, D.v0.y, D.v0.z)
    if not D.v0 then return end
    D.acc, D.aPrev = 0, D.a0
  end
  D.mPrev, D.kPrev = 0, D.key
  PE.drag = D
end
local function dragStep(P, B)
  local D = PE.drag
  -- where the pointer wants the joint: along the arrow (m) / round the ring (rad, unwrapped)
  if D.kind == 'move' then
    local t = rayLineT(D.Cw, D.Aw)
    if t then D.want = t - D.t0 end
  else
    local a = rayPlaneAngle(D.Cw, D.Aw, D.e1)
    if a then D.acc = D.acc + wrapPi(a - D.aPrev); D.aPrev = a; D.want = D.acc end
  end
  local fine = im and pcall(function() return im.GetIO().KeyShift end) and im.GetIO().KeyShift
  local want = D.want
  if fine then
    -- (Shift held: a tenth as far, from where it was when Shift went down)
    D.fineFrom = D.fineFrom or { want = want, at = D.wantDone or 0 }
    want = D.fineFrom.at + (want - D.fineFrom.want) * 0.1
  elseif D.fineFrom then
    -- (let go of Shift: carries on from there)
    if D.kind == 'move' then D.t0 = D.t0 + (D.want - (D.wantDone or 0)) else D.acc = D.wantDone or 0 end
    D.want = D.wantDone or 0; want = D.want
    D.fineFrom = nil
  end
  D.wantDone = want
  -- what the joint really did, then the setting stepped on by what's left over what it moves for one unit
  local m = measure(D, P, B)
  if not m then return end
  local dk = D.key - D.kPrev
  if abs(dk) > 1e-6 then
    local obs = (m - D.mPrev) / dk
    if abs(obs) > D.r0 * 0.05 then
      -- (the other way round: only once it's been seen twice running, so one jumpy reading can't flip the drag)
      if obs * D.r < 0 and abs(m - D.mPrev) > ((D.kind == 'move') and 0.002 or rad(0.4)) then
        D.flip = (D.flip or 0) + 1
        if D.flip >= 2 then D.r = obs; D.flip = 0 end
      elseif obs * D.r > 0 then D.r = D.r * 0.6 + obs * 0.4; D.flip = 0 end
      local s = D.r < 0 and -1 or 1
      D.r = s * min(D.r0 * 6, max(D.r0 * 0.15, abs(D.r)))
    end
  end
  D.mPrev, D.kPrev = m, D.key
  local dof = D.dof
  -- (the setting gone a long way with the joint not moving at all: it doesn't work this joint here - put back)
  if abs(D.key - D.key0) > (dof.hi - dof.lo) * 0.25 and abs(m) < ((D.kind == 'move') and 0.003 or rad(0.5)) then
    setKey(D.keyName, D.key0)
    log('W', logTag, 'Pose mode: ' .. tostring(D.keyName) .. ' does not move the ' .. tostring(D.j.name) .. ' in this car - put back')
    PE.drag = nil
    return
  end
  local step = (want - m) / D.r
  local span = (dof.hi - dof.lo)
  local cap = span * 0.15
  if D.kind == 'move' then cap = min(cap, 0.06) end              -- (the wide shifter / lever ranges: no big jumps)
  step = max(-cap, min(cap, step))
  local nk = max(dof.lo, min(dof.hi, D.key + step))
  if abs(nk - D.key) > 1e-7 then D.key = nk; setKey(D.keyName, nk) end
end

---------------------------------------------------------------- drawing (the game's ImGui, on top of everything)
local function col(c, a) return im.GetColorU322(im.ImVec4(c[1], c[2], c[3], a or 1)) end
local ORANGE, WHITE, DARK = { 1.0, 0.47, 0.05 }, { 1, 1, 1 }, { 0.05, 0.05, 0.06 }
local function line(dl, x0, y0, x1, y1, c, th)
  local dx, dy = x1 - x0, y1 - y0
  local l = sqrt(dx * dx + dy * dy)
  if l < 0.5 then return end
  local nx, ny = -dy / l * th * 0.5, dx / l * th * 0.5
  im.ImDrawList_AddQuadFilled(dl, im.ImVec2(x0 + nx, y0 + ny), im.ImVec2(x1 + nx, y1 + ny), im.ImVec2(x1 - nx, y1 - ny), im.ImVec2(x0 - nx, y0 - ny), c)
end
local function circle(dl, x, y, r, c, th)
  im.ImDrawList_PathClear(dl)
  im.ImDrawList_PathArcTo(dl, im.ImVec2(x, y), r, 0, 2 * pi, 24)
  im.ImDrawList_PathStroke(dl, c, 0, th)
end
local function text(dl, x, y, s, c)
  local okT, ts = pcall(im.CalcTextSize, s)
  local tw, th = (okT and ts and ts.x) or #s * 7, (okT and ts and ts.y) or 14
  pcall(im.ImDrawList_AddRectFilled, dl, im.ImVec2(x - tw * 0.5 - 6, y - th * 0.5 - 3), im.ImVec2(x + tw * 0.5 + 6, y + th * 0.5 + 3), col(DARK, 0.78))
  im.ImDrawList_AddText1(dl, im.ImVec2(x - tw * 0.5, y - th * 0.5), c, s)
end
-- a handle's screen points: an arrow (base, tip) / a ring (its points)
-- (metres per pixel at the handle's centre: its size kept the same on the screen from anywhere)
local function pxScale(h)
  local _, _, z = proj(h.C)
  return z and (z / max(1, PE.fpx or 800)) or nil
end
local function arrowPts(h)
  local k = pxScale(h)
  if not k then return nil end
  local ax, ay = proj(h.C)
  local bx, by = proj(h.C + h.Aw * (PE_ARROW_PX * k))
  if not (ax and bx) then return nil end
  return ax, ay, bx, by
end
local function ringPts(h)
  local k = pxScale(h)
  if not k then return nil end
  local e1 = perpOf(h.Aw); local e2 = h.Aw:cross(e1)
  local pts = {}
  for i = 0, 40 do
    local a = 2 * pi * i / 40
    local x, y = proj(h.C + (e1 * cos(a) + e2 * sin(a)) * (PE_RING_PX * k))
    if not x then return nil end
    pts[#pts + 1] = { x, y }
  end
  return pts
end
local function handleDist(h, mx, my)
  if h.kind == 'move' then
    local ax, ay, bx, by = arrowPts(h)
    if not ax then return 1e9 end
    return segDist(mx, my, ax + (bx - ax) * 0.2, ay + (by - ay) * 0.2, bx, by)
  end
  local pts = ringPts(h)
  if not pts then return 1e9 end
  local best = 1e9
  for i = 1, #pts - 1 do best = min(best, segDist(mx, my, pts[i][1], pts[i][2], pts[i + 1][1], pts[i + 1][2])) end
  return best
end

---------------------------------------------------------------- each frame
local function capture(full, vp)
  -- (a window under the pointer - or over everything while dragging - takes the clicks and the mouse wheel
  -- off the game: no camera speed change, no click on the car)
  local flags = bit.bor(im.WindowFlags_NoDecoration or 0, im.WindowFlags_NoBackground or 0, im.WindowFlags_NoSavedSettings or 0,
    im.WindowFlags_NoFocusOnAppearing or 0, im.WindowFlags_NoNav or 0, im.WindowFlags_NoMove or 0)
  if full then
    im.SetNextWindowPos(im.ImVec2(vp.Pos.x, vp.Pos.y)); im.SetNextWindowSize(im.ImVec2(vp.Size.x, vp.Size.y))
  else
    im.SetNextWindowPos(im.ImVec2(PE.mx - 24, PE.my - 24)); im.SetNextWindowSize(im.ImVec2(48, 48))
  end
  im.Begin('##darsPoseCapture', nil, flags)
  im.End()
end

local function frameIn(vp, dl)
  local P, B = state.lastPose, state.poseBasis
  if not (P and B and B.vid == PE.vid) then return end
  -- (the pose studio's screen covers the game: its pointer comes from there - 33_posestudio's virtual mouse -
  -- else the game's own, as ever)
  local vm = poseStudio and poseStudio.on and poseStudio.vmouse
  if vm and os.clock() - (vm.t or -9) > 1.0 then vm = nil end
  PE.vm = vm
  if vm then
    PE.mx, PE.my = vp.Pos.x + vm.x * vp.Size.x, vp.Pos.y + vm.y * vp.Size.y
    if not vm.inside then PE.mx, PE.my = nil, nil end
  else
    local okM, mp = pcall(im.GetMousePos)
    PE.mx, PE.my = (okM and mp and mp.x) or nil, (okM and mp and mp.y) or nil
  end
  if not PE.mx or PE.mx < -1e6 then PE.mx, PE.my = nil, nil end
  if not viewUpdate(vp) then return end
  -- the hand on the knob / lever: there over PE_HOLD_T
  local dt = 0.016
  pcall(function() dt = max(0.001, min(0.1, im.GetIO().DeltaTime)) end)
  PE.holdW = PE.hold and min(1, (PE.holdW or 0) + dt / PE_HOLD_T) or 0
  -- the balls: on screen, how big
  local balls, inView = {}, 0
  for _, j in ipairs(PE_JOINTS) do
    if jointUsable(j) then
      local pl = j.pos(P)
      if pl then
        local w = toWorld(B, pl)
        local x, y, z = proj(w)
        if x then
          local r = max(4, min(16, PE.fpx * PE_BALL_R / z))
          balls[#balls + 1] = { j = j, x = x, y = y, z = z, r = r, w = w, l = pl }
          if x > V.x0 and x < V.x1 and y > V.y0 and y < V.y1 then inView = inView + 1 end
        end
      end
    end
  end
  -- the selected joint's handles
  local sel = PE.sel and JBY[PE.sel]
  local selBall
  for _, b in ipairs(balls) do if sel and b.j == sel then selBall = b end end
  local handles = (selBall and handlesOf(sel, P, B, selBall.l)) or {}
  -- the pointer: dragging / over a handle / over a ball
  local mx, my = PE.mx, PE.my
  local overH, overB
  if mx and not PE.drag then
    local best = PE_PICK_PX
    for _, h in ipairs(handles) do local d = handleDist(h, mx, my); if d < best then best, overH = d, h end end
    if not overH then
      local bz = 1e9
      for _, b in ipairs(balls) do
        local dx, dy = mx - b.x, my - b.y
        if dx * dx + dy * dy <= (b.r + 3) ^ 2 and b.z < bz then bz, overB = b.z, b end
      end
    end
  end
  local clicked, down
  if PE.vm then
    clicked = mx and PE.vm.clicked; PE.vm.clicked = false             -- (a click: used once)
    down = PE.vm.down == true
  else
    clicked = mx and im.IsMouseClicked(0)
    down = im.IsMouseDown(0)
  end
  if PE.prompt then clicked = false end
  -- (click to place - 41_posetools: armed, a click off the balls and handles puts the picked joint there)
  if clicked and PE.placeArm and sel and not overH and not overB then
    PE.placeArm = false
    clicked = false
    local dir = un(V.f * PE.fpx + V.r * (mx - V.cx) - V.u * (my - V.cy))
    if dir and ptPlaceClick then pcall(ptPlaceClick, vec3(V.pos.x, V.pos.y, V.pos.z), dir) end
  end
  if clicked then
    if overH then dragStart(overH, P, B)
    elseif overB then
      -- (picked the same way as from the studio's list: a hand / its fingers keep it where it's held)
      poseEditSelect(overB.j.id)
    end
  end
  if PE.drag then
    if down then pcall(dragStep, P, B) else PE.drag = nil end
  end
  -- the mouse wheel over the selected hand: open / close it
  if sel and sel.grip and selBall and mx and not PE.drag then
    local dx, dy = mx - selBall.x, my - selBall.y
    if dx * dx + dy * dy <= (selBall.r + 10) ^ 2 then
      local okW, wh
      if PE.vm then okW, wh = true, PE.vm.wheel or 0; if wh ~= 0 then PE.vm.wheel = 0 end      -- (taken: not a zoom)
      else okW, wh = pcall(function() return im.GetIO().MouseWheel end) end
      if okW and wh and wh ~= 0 then
        local v = max(-1, min(1, (tonumber(cfg[sel.grip]) or 0) + (wh > 0 and PE_GRIP_STEP or -PE_GRIP_STEP)))
        setKey(sel.grip, v)
      end
      overB = overB or selBall
    end
  end
  PE.cap = (PE.drag and 'full') or ((overH or overB or (PE.placeArm and sel)) and 'small') or nil

  -- draw: the handles, then the balls (the selected one ringed white), its name and what to do
  for _, h in ipairs(handles) do
    local hot = (PE.drag and PE.drag.dof == h.dof) or (overH == h)
    local c = col(hot and { 1, 1, 0.35 } or h.col, hot and 1 or 0.9)
    if h.kind == 'move' then
      local ax, ay, bx, by = arrowPts(h)
      if ax then
        line(dl, ax, ay, bx, by, c, hot and 4 or 3)
        local dx, dy = bx - ax, by - ay
        local l = sqrt(dx * dx + dy * dy)
        if l > 4 then
          local ux, uy = dx / l, dy / l
          local s = 9
          im.ImDrawList_AddQuadFilled(dl, im.ImVec2(bx + ux * s, by + uy * s), im.ImVec2(bx - uy * s * 0.6, by + ux * s * 0.6),
            im.ImVec2(bx, by), im.ImVec2(bx + uy * s * 0.6, by - ux * s * 0.6), c)
        end
      end
    else
      local pts = ringPts(h)
      if pts then for i = 1, #pts - 1 do line(dl, pts[i][1], pts[i][2], pts[i + 1][1], pts[i + 1][2], c, hot and 3.5 or 2.5) end end
    end
  end
  for _, b in ipairs(balls) do
    local isSel = sel and b.j == sel
    local hot = (overB == b)
    im.ImDrawList_AddCircleFilled(dl, im.ImVec2(b.x, b.y), b.r, col(hot and { 1, 0.68, 0.25 } or ORANGE, 1), 20)
    if isSel then circle(dl, b.x, b.y, b.r + 3, col(WHITE, 1), 2.5) end
  end
  -- (the handle under the pointer / being dragged: what it does, by the pointer)
  local hl = (PE.drag and PE.drag.label) or (overH and overH.label)
  if hl and mx then text(dl, mx + 14, my - 22, hl, col(WHITE, 1)) end
  if selBall then
    local tip = sel.name
    if sel.grip then tip = tip .. string.format('  -  grip %+.0f%% (mouse wheel)', (tonumber(cfg[sel.grip]) or 0) * 100) end
    text(dl, selBall.x, selBall.y - selBall.r - 26, tip, col(WHITE, 1))
  elseif overB then
    text(dl, overB.x, overB.y - overB.r - 18, overB.j.name, col(WHITE, 1))
  end
  local hint = 'POSE MODE  -  click an orange ball, drag its arrows to move it, its rings to turn it (Shift: fine). ' ..
               'Rings: red bends, green leans in / out, blue twists.'
  text(dl, V.cx, V.y0 + 70, hint, col(WHITE, 0.95))
  text(dl, V.cx, V.y0 + 96, 'Posing: ' .. (PE.act and PE_ACTS[PE.act] or 'Driving') .. (poseStudio and poseStudio.on and '' or '   (pick the action in the DARS app)'), col({ 1, 0.7, 0.3 }, 1))
  if inView == 0 then text(dl, V.cx, V.cy, 'Put the driver in view', col({ 1, 0.6, 0.2 }, 1)) end
  -- (click to place armed: a cross on the pointer, what the click does)
  if PE.placeArm and sel and mx then
    local cw = col({ 0.4, 1, 0.5 }, 1)
    line(dl, mx - 12, my, mx - 4, my, cw, 2); line(dl, mx + 4, my, mx + 12, my, cw, 2)
    line(dl, mx, my - 12, mx, my - 4, cw, 2); line(dl, mx, my + 4, mx, my + 12, cw, 2)
    text(dl, mx + 14, my + 22, 'Click where the ' .. tostring(sel.name):lower() .. ' goes', cw)
  end
  if PE.prompt then text(dl, V.cx, V.y0 + 124, 'Unsaved changes - answer in the DARS pose studio (or press the pose key again to keep them unsaved)', col({ 1, 0.85, 0.3 }, 1)) end
end

function poseEditDraw()
  if not PE.on then return end
  if (PE.camSeatN or 0) > 0 then PE.camSeatN = PE.camSeatN - 1; pcall(camToPassenger) end
  poseEditCheck()
  wristSets()
  if PE.on and ptTick then pcall(ptTick) end                         -- (41_posetools: placing, the walk-through's camera)
  if not (PE.on and im) then return end
  local okV, vp = pcall(im.GetMainViewport)
  if not (okV and vp) then return end
  local flags = bit.bor(im.WindowFlags_NoDecoration or 0, im.WindowFlags_NoInputs or 0, im.WindowFlags_NoBackground or 0,
    im.WindowFlags_NoSavedSettings or 0, im.WindowFlags_NoFocusOnAppearing or 0, im.WindowFlags_NoNav or 0)
  im.SetNextWindowPos(im.ImVec2(vp.Pos.x, vp.Pos.y))
  im.SetNextWindowSize(im.ImVec2(vp.Size.x, vp.Size.y))
  im.Begin('##darsPoseOverlay', nil, flags)
  local dl = im.GetWindowDrawList()
  PE.cap = nil
  local ok, err = pcall(frameIn, vp, dl)
  im.End()
  if ok and PE.cap and PE.mx then pcall(capture, PE.cap == 'full', vp) end
  if not ok then
    if not PE.errT or os.clock() - PE.errT > 5 then PE.errT = os.clock(); log('W', logTag, 'Pose mode: ' .. tostring(err)) end
    if PE.drag then PE.drag = nil end
  end
end


---------------------------------------------------------------- for the pose studio (33_posestudio, the DARS mod UI)
-- the joints, grouped for its list; the one selected's handles as sliders (each the setting it works, its range);
-- picking one from the list as clicking its ball does
local GROUP_OF = { hips = 'Body', lowChest = 'Body', chest = 'Body', head = 'Body', helmet = 'Body',
  upperArmL = 'Left arm', forearmL = 'Left arm', wristL = 'Left arm', upperArmR = 'Right arm', forearmR = 'Right arm', wristR = 'Right arm',
  kneeL = 'Left leg', footL = 'Left leg', kneeR = 'Right leg', footR = 'Right leg', shift = 'Controls', hb = 'Controls', dashHand = 'Controls', rangeHand = 'Controls', ctlHand = 'Controls',
  handL = 'Left hand', handR = 'Right hand', fgL0 = 'Left hand', fgL1 = 'Left hand', fgL2 = 'Left hand', fgL3 = 'Left hand', fgL4 = 'Left hand',
  fgR0 = 'Right hand', fgR1 = 'Right hand', fgR2 = 'Right hand', fgR3 = 'Right hand', fgR4 = 'Right hand' }
for _, sd in ipairs({ 'L', 'R' }) do for f = 0, 4 do for k = 1, 3 do GROUP_OF['fg' .. sd .. f .. '_' .. k] = (sd == 'L') and 'Left hand' or 'Right hand' end end end
local function keyOf(k) if type(k) == 'function' then return k() end return k end
function poseEditJoints()
  local out = {}
  for _, j in ipairs(PE_JOINTS) do
    out[#out + 1] = { id = j.id, name = j.name, group = GROUP_OF[j.id] or 'Body', usable = jointUsable(j) }
  end
  return out
end
-- the selected joint's controls: kind (move / turn / grip), the setting, what it does, its range, its value now
function poseEditControls(id)
  wristSets()
  local j = JBY[id or PE.sel or '']
  if not j then return {} end
  local out = {}
  for _, m in ipairs(j.move or {}) do
    local k = keyOf(m.key)
    out[#out + 1] = { kind = 'move', key = k, name = m.name or AX_NAME[m.ax] or k, lo = m.lo, hi = m.hi, value = cfgNum(k) }
  end
  for _, t in ipairs(j.turn or {}) do
    local k = keyOf(t.key)
    out[#out + 1] = { kind = 'turn', key = k, name = t.name or ROLE_NAME[t.role] or k, lo = t.lo, hi = t.hi, value = cfgNum(k) }
  end
  if j.grip then out[#out + 1] = { kind = 'grip', key = j.grip, name = 'open / close the hand', lo = -1, hi = 1, value = tonumber(cfg[j.grip]) or 0 } end
  return out
end
function poseEditSelect(id)
  wristSets()
  local j = JBY[id or '']
  if not (PE.on and j and jointUsable(j)) then return false end
  PE.sel, PE.drag = id, nil
  -- (a joint that's one action's own - the range lever's hand: picking it poses that action)
  if j.act and PE.act ~= j.act and poseEditSetAct then poseEditSetAct(j.act); PE.sel = id end
  local hold = j.hold or ((PE.act == 'shift' or PE.act == 'hb') and PE.act) or nil
  -- (a hand or its fingers picked: the hand left where it is - on the knob / lever it was put on - to pose its fingers there)
  if not j.hold and (id:sub(1, 4) == 'hand' or id:sub(1, 2) == 'fg') then hold = PE.hold end
  if hold ~= PE.hold then PE.hold, PE.holdW = hold, 0 end
  return true
end
-- where a joint is in the world now (nil: not there)
function poseEditJointWorld(id)
  local j = JBY[id or '']
  local P, B = state.lastPose, state.poseBasis
  if not (j and P and B) then return nil end
  local pl = j.pos(P)
  return pl and toWorld(B, pl) or nil
end
function poseEditSetKey(key, v) setKey(key, v) end
