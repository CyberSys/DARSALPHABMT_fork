-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- the camera's direction in the car's own frame (x his left, y back, z up) - for the gestures aimed where he looks
function gestureCamLocal(player)
  local p = player or DARS_CUR_PLAYER or 0
  local okR, r = pcall(function()
    local veh = getPlayerVehicle and getPlayerVehicle(p)
    if not (veh and core_camera) then return nil end
    local c
    if core_camera.getForward then c = darsCamFwd(p) elseif core_camera.getQuat then c = quat(darsCamQuat(p)) * vec3(0, 1, 0) end
    if not (c and c.x) then return nil end
    c = vec3(c.x, c.y, c.z)
    local f = vec3(veh:getDirectionVector()); local u = vec3(veh:getDirectionVectorUp())
    local l = u:cross(f)
    return vec3(c:dot(l), -c:dot(f), c:dot(u))
  end)
  return okR and r or nil
end
-- driverArms part 8: the per-frame update of one driver
-- Loaded by lua/ge/extensions/driverArms.lua; all parts share one environment, so a name
-- defined at the top level of one part is visible in all the others.
local abs, min, max, sin, cos, rad, sqrt, pi, floor = math.abs, math.min, math.max, math.sin, math.cos, math.rad, math.sqrt, math.pi, math.floor
CAM_HOLD_ON_AIM = false                  -- (true: the camera held still while a control's only aimed at - off: it follows the lean the reach needs, the view turned to keep the control under the aim)
HB_SIDE_CLEAR = 0.08                     -- (m: the handbrake this far to one side of his eyes: that side's hand takes it)
CAM_AT_EYES = true                       -- the full-body driver camera at his own eyes (from his head bone), not the seat camera's spot behind them
CAM_EYE_FWD = 0.10                       -- (m: his eyes ahead of the head bone ...)
CAM_EYE_UP = 0.08                        -- (m: ... and above it)
CAM_EYE_RATE = 3                         -- (the eyes' place followed this fast - his head's small moves not shaking the view; the lean comes on top as ever)
CAM_REACH_BLEND = 4                      -- (a control clicked after only aiming at it: the camera blended into his lean this fast - about 1/4 s)
local atan2 = math.atan2 or math.atan
local pairs, ipairs, type, tostring, tonumber, pcall, setmetatable, next, select = pairs, ipairs, type, tostring, tonumber, pcall, setmetatable, next, select
local math, table, string = math, table, string
SHIFT_HOLD_MAX = 2.0                     -- the hand on the knob at most this long waiting for the lever (s)
SEQ_SPEED = 1.6                          -- a sequential lever's push / pull: the shift played this much quicker
YOKE_PADDLE_CURL = { 28, 22, 12 }       -- a yoke's paddle: the index and middle fingers' knuckle / middle / end joints pulled in this far (deg)
SPLIT_HOLD = 0.45                        -- the range lever / the knob's splitter switch: the hand on it this long (s)
THUMB_T = 0.35                           -- the thumb's press on the splitter switch (s) ...
THUMB_CURL, THUMB_ACROSS = 40, 15        -- ... curled in / across this far at its deepest (deg)
-- the thumb pressing the knob's splitter switch (after fingersPlan): its curl / across added for THUMB_T, once the
-- hand is on the knob
function thumbPressApply(shift, anim)
  if state.thumbPending and shift and (shift.w or 0) > 0.9 and not shift.hb and anim and anim.shift
    and shift.frame >= min(cfg.shiftGrabFrame or 45, #anim.shift - 1) - 0.5 then
    state.thumbPending, state.thumbPressT = nil, state.time
  end
  local t0 = state.thumbPressT
  if not t0 then return end
  local u = (state.time - t0) / THUMB_T
  if u >= 1 or u < 0 then state.thumbPressT = nil; return end
  local w = math.sin(math.pi * u)
  local o = (anim and anim.shiftTiming and anim.shiftTiming.invertHands) and 1 or 2
  if isMirrored and isMirrored() then o = 3 - o end
  state.fingerAdj = state.fingerAdj or {}
  local FA = state.fingerAdj[o] or {}
  state.fingerAdj[o] = FA
  for f = 0, 4 do FA[f] = FA[f] or { c = 0, s = 0, x = 0 } end
  local th = FA[0]
  FA[0] = { c = (th.c or 0) + THUMB_CURL * w, s = th.s or 0, x = (th.x or 0) + THUMB_ACROSS * w }
end
SHIFT_LINGER = 2.5                       -- going up through the gears, throttle down: on the knob this long after each change (s)
SHIFT_LINGER_THR = 0.3                   -- (while the throttle's down at least this far)
SHIFT_RPM_WAIT = 2.5                     -- gone for the knob ready with the revs high: back after this if no gear change (s)
SHIFT_PRE_WAIT = 0.6                     -- gone for the knob with the clutch: back after this if no gear change (s)
SHIFT_SETTLE = 0.1                       -- the lever still this long: done (s)

-- YOU AS A PASSENGER (39_occupant passengerSeatOf): his hands resting on his thighs, palms down, fingers forward
PASS_SEAT_CHECK = 0.25                   -- (s: the seat you're in looked at this often)
PASS_HAND_ON_THIGH = 0.62                -- (along the thigh, hip to knee)
PASS_HAND_UP = 0.07                      -- (above the thigh's line: on top of it (m))
function passengerHands()
  local P = state.lastPose
  local legs = P and P.legs
  local rs = {}
  for o = 1, 2 do
    local sh = (state.neutralSh and state.neutralSh[o]) or (state.camLocal + vec3(o == 1 and 0.18 or -0.18, 0.12, -0.25))
    local tgt
    if legs and legs[1] and legs[2] and legs[1].hip and legs[1].knee and legs[2].hip and legs[2].knee then
      local best, bd
      for i = 1, 2 do
        local d = math.abs(legs[i].hip.x - sh.x)
        if not bd or d < bd then best, bd = legs[i], d end
      end
      tgt = best.hip + (best.knee - best.hip) * PASS_HAND_ON_THIGH + vec3(0, 0, PASS_HAND_UP)
    else
      tgt = sh + vec3(0, -0.28, -0.38)
    end
    rs[#rs + 1] = { out = o, w = 1, target = tgt, press = 0, gesture = 'open', open = true, close = 0,
                    orient = { X = vec3(0, -1, 0), P = vec3(0, 0, -1) } }
  end
  return rs
end

clock = 0
-- (an AI driver's update, part by part - the performance lines: what in it takes the time)
local function aiT() return state.isAI and perfT and perfT() or nil end
local function aiAdd(name, t) if t then perfAdd(name, t) end end
function onPreRender(dtReal, dtSim, veh)
  local dt = dtReal or 0.016
  state.time = clock
  if not veh then return end
  if veh:getId() ~= state.vid then local tS = aiT(); setupVehicle(veh); aiAdd('AI: a new car set up', tS) end
  -- (you moved to another seat of the same car - into the back, or back to the wheel: seated there afresh)
  if not state.isAI and passengerSeatOf then
    state.seatChkT = (state.seatChkT or 0) - dt
    if state.seatChkT <= 0 then
      state.seatChkT = PASS_SEAT_CHECK
      local okPS, ps = pcall(passengerSeatOf, state.vid, state.player or 0)
      if okPS and (ps or '') ~= (state.seatKey or '') then
        pcall(occupantRestore, veh)
        if skinDrvHide then pcall(skinDrvHide) end
        setupVehicle(veh)
      end
    end
  end
  if not state.ok then return end
  if state.passenger then state.shiftT, state.shiftPre, state.shiftHold, state.paddle, state.test = nil, nil, nil, nil, nil end
  -- (your car's driver's seat: the DARS driver as its occupant - 39_occupant)
  if occSwapCheck and not state.isAI then
    local okOS, eOS = pcall(occSwapCheck, veh)
    if not okOS then log('W', logTag, 'Seat occupant: ' .. tostring(eOS)) end
  end
  if state.test then
    state.test.t = state.test.t + dt
    if state.test.t > (TEST_LEN[state.test.kind] or 0) + 2 then state.test = nil end
  end

  local last = state.lastMsg[state.vid] or -10
  if state.time - last > 2 and state.time - state.senderRequestAt > 2 then requestSender(veh) end

  state.seatTimer = state.seatTimer - dt
  if state.seatTimer <= 0 then
    if state.isAI then state.seat = vec3(0, 0, 0) else readSeatOffset() end
    -- (the car's seat moved as it was built - 31_seatmove: he sits where it is)
    local sm = seatMoveOf and seatMoveOf(state.vid, state.model) or 0
    if sm ~= 0 then state.seat = state.seat + vec3(0, -sm, 0) end
    state.seatTimer = 0.5
  end

  local rawSteer = state.steer[state.vid] or 0
  local steer = rawSteer * cfg.steerScale * (cfg.invertSteer and -1 or 1)

  -- car frame from the live reference nodes (follows body flex / crashes)
  local vpos = vec3(veh:getPositionXYZ())
  local ref  = vpos + vec3(veh:getNodePositionXYZ(state.refId))
  local left = vpos + vec3(veh:getNodePositionXYZ(state.leftId))
  local back = vpos + vec3(veh:getNodePositionXYZ(state.backId))
  local L, B, U = basisFrom(ref, left, back)
  if not state.camLocal then
    -- seat from the steering wheel (cars without a driver camera): where the manual
    -- calibration would put the eyes relative to this wheel
    local okW0, wf0 = pcall(detectWheel, veh, vpos, ref, L, B, U, 0)
    if not (okW0 and wf0) then return end
    state.camLocal = wf0.wc - vec3(cfg.wheelSide, -cfg.wheelFwd, -cfg.wheelDown)
    state.rhd = wf0.wc.x < -0.1                                  -- wheel on the car's right
    if state.passenger and darsSeatEyeLocal then
      local eyeL = darsSeatEyeLocal(state.vid, state.passenger, state.player or 0)
      if eyeL then state.camLocal, state.rhd = vec3(eyeL.x, eyeL.y, eyeL.z), false end
    end
    state.wRef, state.propIdx = nil, nil
  end
  state.camBasis = { vid = state.vid, L = L, B = B, U = U, t = state.time }
  -- (a moment after the car's set up and still: every control's place in it taken - 06_reach)
  if state.trigWarmAt and state.time >= state.trigWarmAt and triggerCacheWarm and not state.isAI then
    local okV, spd = pcall(function() return vec3(veh:getVelocity()):length() end)
    if okV and spd and spd < 1 then
      state.trigWarmAt = nil
      if trigLocalCache then local pre = tostring(state.vid) .. ':'; for k in pairs(trigLocalCache) do if k:sub(1, #pre) == pre then trigLocalCache[k] = nil end end end
      pcall(triggerCacheWarm, veh, ref, L, B, U)
    end
  end
  -- rollover: the car tips past crashRollAngle (50 deg) while rolling, or ends up on its side / roof
  if cfg.crashEnabled and cfg.crashRoll ~= false and state.camLocal then
    local up = U.z
    local rate = 0
    if state.prevUp and dt > 1e-4 then
      rate = math.acos(clampN(U:dot(state.prevUp), -1, 1)) / dt   -- how fast the car is turning over (rad/s)
    end
    state.prevUp = U
    state.rollRate = (state.rollRate or 0) + (rate - (state.rollRate or 0)) * min(1, dt * 10)
    if up > 0.7 then state.rollArmed = true end                 -- upright again: the next roll counts
    local tipUp = cos(rad(cfg.crashRollAngle or 50))               -- tipped this far = rolling over
    if (up < tipUp and state.rollRate > 1.2) or up < 0.1 then
      if (not state.crash or state.crash.recover) and state.rollArmed ~= false then
        state.rollArmed = false
        crashStart(vec3(0, 0, 0), 'Rollover')
      elseif state.crash and not state.crash.recover and state.crash.since > 0.4 and state.rollRate > 1.2 then
        state.crash.since = 0                                    -- still rolling: keep him loose
      end
    end
  end
  state.camWorld = ref + L * state.camLocal.x + B * state.camLocal.y + U * state.camLocal.z
  state.wDt = dt
  local tW = aiT()
  local okW, wfAuto, measured = pcall(detectWheel, veh, vpos, ref, L, B, U, rawSteer)
  aiAdd('AI: the steering wheel', tW)
  if not okW then
    log('W', logTag, 'Steering wheel detection failed, using manual calibration: ' .. tostring(wfAuto))
    state.steerProps, wfAuto, measured = {}, nil, nil
    state.propStatus = 'failed'
  end
  if wfAuto and measured and cfg.autoWheelAngle then steer = measured end
  -- (no smoothing: the hands follow the wheel's own angle exactly, so they can't lag it and slip on the rim)
  local Tst = testActive('steer')
  if Tst then steer = 450 * sin(2 * pi * Tst.t / TEST_LEN.steer) end          -- test: full steering sweep
  -- handlebars (36_handlebar): the grips where they are now; the steering clip held straight - his hands are put on
  -- the grips after it, there's no wheel to turn
  local barG
  if barOn and barOn() and not state.crash then
    local okBG, g = pcall(barGrips, veh, vpos, ref, L, B, U)
    if okBG then barG = g elseif (state.barErrT or -9) < state.time - 5 then state.barErrT = state.time; log('W', logTag, 'Handlebar grips: ' .. tostring(g)) end
  end
  if barG then steer = 0 end
  state.barG = barG                                                 -- (pose mode's rings turn the hands round this bar)
  state.knobLocal = nil
  local function toLocal(p) local d = p - ref; return vec3(d:dot(L), d:dot(B), d:dot(U)) end
  -- (a twin stick's range lever: its knob, where the hand goes when the range changes - 09_ui onSplitter)
  state.splitLocal = nil
  if state.splitNode then
    local okS, ps = pcall(function() return toLocal(vpos + vec3(veh:getNodePositionXYZ(state.splitNode))) end)
    if okS and ps then state.splitLocal = state.splitOff and (ps + state.splitOff) or ps end
  end
  if state.knobNode then
    state.knobLocal = toLocal(vpos + vec3(veh:getNodePositionXYZ(state.knobNode)))
    if state.knobOff then state.knobLocal = state.knobLocal + state.knobOff end     -- (the knob measured from the lever's model - 03_vehicle)
  elseif state.knobProp then
    local okK, pk = pcall(function()
      local M = veh:getProp(state.knobProp):getLiveTransformWorld()
      local m = M:getColumn(3)
      local p = vec3(m.x, m.y, m.z) + vpos
      local t = state.knobPropTop
      if t then                                                       -- (the knob on top of the lever, turned with it)
        local c0, c1, c2 = M:getColumn(0), M:getColumn(1), M:getColumn(2)
        p = p + vec3(c0.x, c0.y, c0.z) * t.x + vec3(c1.x, c1.y, c1.z) * t.y + vec3(c2.x, c2.y, c2.z) * t.z
      end
      return p
    end)
    if okK and pk then
      state.knobLocal = toLocal(pk)
      -- (the first look at a measured lever: how far the knob is from its pivot, where the hand went before)
      if state.knobPropTop and not state.knobRefShift then
        local okP, pv = pcall(function() local m = veh:getProp(state.knobProp):getLiveTransformWorld():getColumn(3); return vec3(m.x, m.y, m.z) + vpos end)
        if okP and pv then state.knobRefShift = toLocal(pv) - state.knobLocal; state.knobCorr = nil end
      end
    end
  end
  state.wfAuto = wfAuto
  -- (a square / formula wheel: its own steering animation - 03_vehicle activeAnim)
  do
    local okY, y = pcall(function() return yokeWanted and yokeWanted(cfg, wfAuto or wheelFrame(vec3, state.camLocal, cfg)) end)
    state.yokeNow = (okY and y) and true or false
  end
  local rate = (steer - state.steerPrev) / max(dt, 1e-3)
  state.steerRate = state.steerRate + (rate - state.steerRate) * min(1, dt * 10)
  state.steerPrev = steer

  local anim = activeAnim()
  local shift
  if anim and state.shiftT then
    -- (a sequential lever: a quick push / pull - quicker, and the hand only goes to the knob and rides it, no
    -- H-pattern through the gate; the same for the range lever / the knob's splitter switch)
    local seq = state.gearType and state.gearType[state.vid] == 'sequentialGearbox'
    state.shiftT = state.shiftT + dt * (seq and SEQ_SPEED or 1)
    if anim.shift and anim.shiftTiming then
      -- (the hand on the knob - the clip's hold - kept there while the lever is still moving (its own
      -- animation: H-pattern through the gate, a queued double shift too), or, gone for it with the clutch,
      -- till the gear changes; then the clip carries on back to the wheel. At most SHIFT_HOLD_MAX)
      local T = anim.shiftTiming
      local holdAt = (T.blend or 0) + (T.positive or 0)
      if state.shiftT > holdAt then
        local sh = state.shiftHold or { t = 0 }
        state.shiftHold = sh
        local pre = state.shiftPre
        local clutch = state.pedalIn and state.pedalIn[state.vid] and state.pedalIn[state.vid].clutch or 0
        -- (the revs high, a gear change coming - or going up through the gears with the throttle still down: kept on
        -- the knob between them, SHIFT_LINGER after each - a truck's short gears came round faster than the hand went
        -- back and forth - 09_ui onShiftReady / onGear)
        local ready = state.shiftReady and state.shiftReady[state.vid]
        local thr = state.pedalIn and state.pedalIn[state.vid] and state.pedalIn[state.vid].throttle or 0
        local linger = pre and pre.rpm and pre.changed and state.time < (state.shiftLinger or 0) and thr > SHIFT_LINGER_THR
        local waiting = pre and ((not pre.changed and clutch > SHIFT_CLUTCH_OFF and sh.t < SHIFT_PRE_WAIT)
          or (pre.rpm and ready and sh.t < SHIFT_RPM_WAIT) or linger or ((pre.split or pre.thumb) and sh.t < SPLIT_HOLD))
        local moving = state.leverMoving or (state.leverMoveT and state.time - state.leverMoveT < SHIFT_SETTLE)
        if (waiting or moving) and (linger or sh.t < ((pre and pre.rpm) and max(SHIFT_HOLD_MAX, SHIFT_RPM_WAIT) or SHIFT_HOLD_MAX)) then
          sh.t = sh.t + dt
          state.shiftT = holdAt
        end
      end
      local w, fr = shiftSample(anim.shiftTiming, #anim.shift, state.shiftT)
      local pre = state.shiftPre
      if w and (seq or (pre and (pre.split or pre.thumb))) then fr = min(fr, min(cfg.shiftGrabFrame or 45, #anim.shift - 1)) end
      if w then shift = { w = w, frame = fr } else state.shiftT, state.shiftPre, state.shiftHold, state.thumbPending = nil, nil, nil, nil end
    else
      state.shiftT = nil
    end
  end
  if barG then state.paddle = nil end                              -- (no paddles on a handlebar: the shift lever still taken - barPose)
  if not anim then updateHands(state.hands, steer, state.steerRate, dt, cfg) end
  -- a paddle flick (09_ui onGear): its clip played through once
  local paddle
  if state.paddle and anim and anim.paddle and anim.paddle[state.paddle.key] then
    local P = anim.paddle[state.paddle.key]
    state.paddle.t = state.paddle.t + dt
    local u = state.paddle.t / PADDLE_T
    if u >= 1 then state.paddle = nil
    else paddle = { key = state.paddle.key, side = P.side, frame = u * (#P.frames - 1) } end
  elseif state.paddle then state.paddle = nil end
  -- (pose mode - 28_posedit: no shifting; the shift hand selected there: held on the knob)
  local poseEd = not state.isAI and poseEditOn and poseEditOn()
  if poseEd then
    state.shiftT, state.shiftPre, state.shiftHold = nil, nil, nil
    shift = nil
    local hk, hw = poseEditHold()
    if hk == 'shift' and anim and anim.shift and hw > 0 then shift = { w = hw, frame = min(cfg.shiftGrabFrame or 45, #anim.shift - 1) } end
  end

  -- handbrake: blend the console-side hand onto the lever (reuses the shift animation's grip)
  local hbKnob
  local reach = nil
  dynTorso.recline, dynTorso.lean, dynTorso.twist, dynTorso.dz, dynTorso.dx, dynTorso.dy = 0, 0, 0, 0, 0, 0
  local reachTest = state.test and (state.test.kind == 'reachShort' or state.test.kind == 'reachLong' or state.test.kind == 'door')
  -- (pose mode, the dash parking brake picked: the hand kept reaching for its knob / switch)
  local poseDash = poseEd and poseEditAct and poseEditAct() == 'dashpb' and state.hbTrig and state.hbTrig.t
  if poseDash and state.reach then
    state.reach.bound = { v = state.vid, t = state.hbTrig.t, t0 = state.time, momentary = true, pressed = false }
  end
  -- (pose mode, a control picked - 38_controls: the hand kept on it)
  local poseCtl = poseEd and poseEditAct and poseEditAct() == 'ctl' and poseEdit and poseEdit.ctl or nil
  if poseCtl and state.reach then
    state.reach.bound = { v = state.vid, t = poseCtl, t0 = state.time, momentary = true, pressed = false }
  end
  -- (the controls whose meshes move: held for the hand, then ridden - 38_controls)
  if ctlFrame and anim and not state.isAI and not state.lite and not state.passenger then
    local okCF, eCF = pcall(ctlFrame, veh, dt, poseEd, poseCtl, poseEdit and poseEdit.ctlEnd)
    if not okCF and (state.ctlErrT or -9) < state.time - 5 then state.ctlErrT = state.time; log('W', logTag, 'Controls: ' .. tostring(eCF)) end
  end
  if anim and anim.shift and (cfg.reachTriggers or reachTest or poseDash or poseCtl or (state.reach and ((state.reach.w or 0) > 0 or (state.reach.lw or 0) > 0))) and not state.isAI and not state.crash and not state.passenger and (not poseEd or poseDash or poseCtl) then
    local okR, r = pcall(function() return updateReach(veh, ref, L, B, U, dt) end)
    if okR then reach = r else log('W', logTag, 'Reach update failed: ' .. tostring(r)) end
  end
  -- test: lean around (forward, side to side, turning) to check the view for clipping
  local Tln = testActive('lean')
  if Tln and anim then
    local t, len = Tln.t, TEST_LEN.lean
    local env = smooth(t / 0.6) * smooth((len - t) / 0.6)
    dynTorso.recline = dynTorso.recline - 14 * env
    dynTorso.lean = dynTorso.lean + 22 * sin(2 * pi * t / 2) * env
    dynTorso.twist = (dynTorso.twist or 0) + 12 * sin(2 * pi * t / 2) * env
    dynTorso.dy = (dynTorso.dy or 0) - 0.05 * env
  end
  -- (a bus's / a T-series' big flat wheel: his shoulders turned with the steering - the camera with them, as his lean -
  -- and, turned far at a crawl, one palm on top of the rim, the other hand on the gear lever - 40_bigwheel)
  local bigW = anim and not barG and not state.passenger and bwOn and bwOn()
  local bwPalm = 0
  if bigW then
    local okBU, pw, tw = pcall(bwUpdate, veh, steer, dt)
    if okBU then bwPalm = pw or 0; dynTorso.twist = (dynTorso.twist or 0) + (tw or 0)
    else bigW = false; if (state.bwErrT or -9) < state.time - 5 then state.bwErrT = state.time; log('W', logTag, 'Big wheel: ' .. tostring(pw)) end end
  end
  -- remember the reach part of the lean (the camera follows it with its own amount)
  state.dynReach = { recline = dynTorso.recline, lean = dynTorso.lean, twist = dynTorso.twist or 0, dz = dynTorso.dz or 0, dx = dynTorso.dx or 0, dy = dynTorso.dy or 0 }
  -- (handlebars: his shoulders turn a little with the bar - 36_handlebar)
  if barG then dynTorso.twist = (dynTorso.twist or 0) + barShoulderTurn(barG) end
  if anim and not state.lite and not poseEd and (cfg.gForceBody or state.crash or testActive('sway')) then
    local okG, gr, gl, gz, gy = pcall(updateGForce, veh, L, B, U, dtSim or dt)
    if okG then
      -- (the g-forces lean him only as far as his arms let him: held on the wheel, they stop his body - gLim,
      -- cut back the moment his arms were short (26_cardrv cdExcess), let out again slowly. The crash isn't held)
      local gk = state.crash and 1 or (state.gLim or 1)
      dynTorso.recline = dynTorso.recline + gr * gk
      dynTorso.lean = dynTorso.lean + gl * gk
      dynTorso.dz = (dynTorso.dz or 0) + gz * gk
      dynTorso.dy = (dynTorso.dy or 0) + (gy or 0) * gk
    end
  end
  -- crash over and the car at rest (on its roof, in a wall...): nothing moves any more, so the
  -- collision work can slow right down
  if state.crash then
    local okSp, spd = pcall(function() return vec3(veh:getVelocity()):length() end)
    -- (a wrecked car keeps creaking and twitching: small knocks don't count as moving)
    local still = okSp and spd < 1.0 and (state.rollRate or 0) < 0.5 and state.crash.since > 0.3
    state.crashStillT = still and (state.crashStillT or 0) + dt or 0
    state.crashSettled = state.crashStillT > 0.5
    state.crashFrame = (state.crashFrame or 0) + 1
  else
    state.crashStillT, state.crashSettled = 0, false
  end
  -- crash: chest, shoulders and helmet don't go through the wheel, dash, doors or roof
  -- (another player's driver, as seen here: no cabin collision at all - crashLite, 07_crash)
  if anim and state.crash and not state.lite and cfg.crashCollide ~= false and not state.crashLite then
    -- (worked out every 2nd frame while the car still moves - the lean changes smoothly, the frames between
    -- reuse its limits; at rest every CRASH_REST_EVERY, and once it's been still a while every CRASH_STILL_EVERY)
    local every = crashEvery()
    local skip = state.crash.cap ~= nil and state.crashFrame % every ~= 0
    -- (its easing by the time since it last ran, not one frame's)
    state.crashBodyDt = (state.crashBodyDt or 0) + (dtSim or dt)
    local okB, errB = pcall(skip and crashBodyReapply or crashBodyCollide, veh, ref, L, B, U, anim, state.crashBodyDt)
    if not skip then state.crashBodyDt = 0 end
    if not okB then log('W', logTag, 'Crash body collision failed: ' .. tostring(errB)) end
  end
  -- handbrake as a dash knob / switch (trucks, buses...): reach for that control like a
  -- bound button, with lean, instead of the lever grab
  local hbViaReach = false
  -- (0.40 gave every car a parking-brake trigger: a car with a lever we can see moving keeps the lever grab -
  -- only one without (a truck's / bus's knob or switch) reaches for its trigger)
  local hasLever = state.hbCandidates and #state.hbCandidates > 0 and state.hbProp ~= false
  if anim and anim.shift and state.hb and cfg.handbrakeAnim and cfg.reachTriggers and not state.isAI and not state.crash and not hasLever and not barG then
    if not state.hbTrig or state.hbTrig.vid ~= state.vid or state.time - state.hbTrig.at > 5 then
      local okT, t = pcall(findHbTrigger, state.vid)
      state.hbTrig = { vid = state.vid, t = okT and t or nil, at = state.time }
    end
    local ht = state.hbTrig.t
    if ht ~= nil then
      hbViaReach = true
      state.hbStatus, state.hbType = 'dash knob / switch: the hand reaches for it', 'cabin control'
      local hbIn = testHandbrake() or (state.handbrakeIn and state.handbrakeIn[state.vid]) or 0
      local up = hbIn > cfg.hbThreshold
      local R = state.reach
      -- (as it was when first seen - a car spawned with its parking brake on, or got into like that - is
      -- no press: only a change is)
      if state.hbTrig.up == nil then state.hbTrig.up = up end
      if R then
        if up and not state.hbTrig.up then
          R.bound = { v = state.vid, t = ht, t0 = state.time, momentary = true, pressed = false }
        elseif not up and state.hbTrig.up and R.bound and R.bound.t == ht and not R.bound.released then
          R.bound.released = state.time
        end
        -- (a knob / switch is pressed, not held: the parking brake stays on by itself - the hand comes away
        -- after a moment however long it stays on; held on a moving car - a handbrake turn - it stays)
        local B_ = R.bound
        if up and B_ and B_.t == ht and not B_.released and state.time - (B_.t0 or state.time) > HB_KNOB_PRESS_T then
          local okSp, spd = pcall(function() return vec3(veh:getVelocity()):length() end)
          if not okSp or (spd or 0) < (cfg.hbLockSpeed or 1.0) then B_.released = state.time end
        end
      end
      state.hbTrig.up = up
    end
  end
  -- a foot-operated parking brake (05_body hbIsFootPedal): the left foot presses its pedal - set or let off -
  -- each time the parking brake changes; no hand on a lever
  if anim and state.hb and hasLever and not state.crash then
    -- (told once the car's settled: told at once, its props weren't where they are yet - every lever beside the pedals,
    -- a foot pedal: the BX, the Covet, the Pigeon... their left foot went for the lever)
    if state.hbFoot == nil and state.time >= (state.hbFootAt or 0) then
      local okF, isF = pcall(hbIsFootPedal, veh, vpos, ref, L, B, U)
      state.hbFoot = okF and isF or false
      if state.hbFoot and state.hbProp then
        state.pedalCandidates = state.pedalCandidates or {}
        state.pedalCandidates.parkingbrake = { { pid = state.hbProp.pid, mesh = tostring(state.hbProp.mesh), axis = state.hbProp.axis or vec3(1, 0, 0) } }
        -- (its pad along its hinge, like the other pedals - 03_vehicle)
        local pb = state.pedalCandidates.parkingbrake[1]
        if pedalCentres then
          local okC, C = pcall(pedalCentres, { pb.mesh }, state.vehDir)
          local c = okC and C and C[pb.mesh]
          local lat = c and c:dot(pb.axis) or 0
          if math.abs(lat) > PEDAL_LAT_MIN then pb.lat = lat end
        end
        log('I', logTag, 'Parking brake: a foot pedal (' .. tostring(state.hbProp.mesh) .. ') - the left foot works it')
      end
    end
    if state.hbFoot then
      state.hbStatus, state.hbType = 'foot pedal: the left foot presses it', 'foot'
      local hbIn = testHandbrake() or (state.handbrakeIn and state.handbrakeIn[state.vid]) or 0
      local up = hbIn > cfg.hbThreshold
      if state.hbFootUp == nil then state.hbFootUp = up end              -- (as first seen: no press)
      if up ~= state.hbFootUp and cfg.handbrakeAnim then state.hbFootPress = { t = 0, on = up } end
      state.hbFootUp = up
    end
  end
  if anim and anim.shift and state.hb and not hbViaReach and not state.crash and not state.lite and not state.hbFoot and not barG then
    local hb = state.hb
    local hbTest = testHandbrake()
    local hbIn = hbTest or (state.handbrakeIn and state.handbrakeIn[state.vid]) or 0
    local lv = hbTest or (state.handbrakeLever and state.handbrakeLever[state.vid]) or hbIn   -- where the lever really is
    local thr = cfg.hbThreshold
    -- lever moving? (pulled, released, or a parked handbrake being switched off)
    if hb.prevLv == nil then hb.parked = lv >= 0.98 end           -- spawned with the handbrake locked on: don't grab it
    local vel = (dt > 0 and hb.prevLv) and (lv - hb.prevLv) / dt or 0
    hb.prevLv = lv
    hb.lvVel = (hb.lvVel or 0) + (vel - (hb.lvVel or 0)) * min(1, dt * 15)
    local moving = math.abs(hb.lvVel) > 0.05
    local up = lv > thr or hbIn > thr
    -- (let-go time counted only once the lever has stopped: the hand rides it all the way back down)
    if up or moving then hb.offT = 0 else hb.offT = hb.offT + dt end
    -- The game only LOCKS the handbrake when the car is stopped (press again to release).
    -- Moving: it is only ever held -> the hand stays on and rides the lever back to the start.
    -- Stopped and fully up, not moving: locked -> let go after a moment; grab again when it moves.
    local okSp, spd = pcall(function() return vec3(veh:getVelocity()):length() end)
    spd = okSp and spd or 0
    local stopped = spd < (cfg.hbLockSpeed or 1.0)
    if lv >= 0.98 and not moving and stopped then hb.fullT = hb.fullT + dt else hb.fullT = 0 end
    if (moving and lv > thr) or not stopped then hb.parked = false end
    if hb.fullT >= cfg.hbLetGoAfter then hb.parked = true end
    local want = cfg.handbrakeAnim and not hb.parked and (up or hb.offT < cfg.hbReleaseDelay)
    -- (pose mode, the handbrake hand being posed: on the lever at rest as well as pulled, never let go)
    if poseEditHbEnd and poseEditHbEnd() then want, hb.parked = true, false end
    -- (its control in the cabin hovered / clicked: the hand on the lever, as posed - 06_reach)
    if cfg.handbrakeAnim and state.hbHoverT and state.time - state.hbHoverT < 0.2 then want, hb.parked = true, false end
    hb.w = clampN(hb.w + (want and 1 or -1) * dt / max(cfg.hbReachTime, 0.03), 0, 1)
    -- THE LEVER AS SHOWN: held where it is while his hand is on its way to it, then moved with his hand to where
    -- the game has it (HB_VIS_RATE) - pulled up from rest by him, not up before he's there (the car side shows
    -- the lever's props at this: driverArmsSender.setHbVis. The brake itself is the game's, at once)
    if hb.vis == nil then hb.vis = lv end
    -- (only with a car side that shows it - driverArmsSender tells: onHbVisOk. Without, the lever as the game has it)
    local canHold = state.hbVisOk and state.hbVisOk[state.vid] and state.time - state.hbVisOk[state.vid] < 5
    if not (canHold and want and hb.w < 0.98) then
      local step = HB_VIS_RATE * dt
      hb.vis = hb.vis + clampN(lv - hb.vis, -step, step)
    end
    local vis = hb.vis
    if HB_LOG and (want and not hb.logOn) then
      hb.logOn, hb.logN, hb.logT = true, 0, -1
      log('I', logTag, string.format('Handbrake: hand to the lever - %s, the car side %s',
        state.hbProp and string.format('its prop %s (swings %.0f deg%s)', tostring(state.hbProp.mesh), state.hbProp.deg or 0, state.hbProp.knob and ', a knob: the grip on its pivot' or '') or 'no prop (a guessed lever)', canHold and 'holds the lever for the hand' or 'does NOT hold the lever (reload the car: Ctrl+R)'))
    elseif not want and hb.w <= 0 then hb.logOn = nil end
    if HB_LOG and hb.logOn and hb.logN < 12 and state.time - hb.logT > 0.04 then
      hb.logN, hb.logT = hb.logN + 1, state.time
      local g = state.hbGripLocal
      log('I', logTag, string.format('Handbrake: lever %.2f, shown %.2f, hand %.2f on | grip %s', lv, vis, hb.w,
        g and string.format('%.3f, %.3f, %.3f', g.x, g.y, g.z) or '-'))
    end
    do
      -- (against the lever as the GAME shows it - not lv: pose mode's / a test's held lever isn't the game's, and
      -- the lever has to be shown there too, not let go back to rest under the hand)
      local realLv = (state.handbrakeLever and state.handbrakeLever[state.vid]) or (state.handbrakeIn and state.handbrakeIn[state.vid]) or 0
      hb.realLv = realLv
      local differs = abs(vis - realLv) > 0.003
      if differs or hb.visSent then
        if differs and (hb.visSent == nil or abs(vis - hb.visSent) > 0.002 or state.time - (hb.visAt or -9) > 0.25) then
          hb.visSent, hb.visAt = vis, state.time
          pcall(function() veh:queueLuaCommand(string.format('local s = extensions.driverArmsSender; if s and s.setHbVis then s.setHbVis(%.3f) end', vis)) end)
        elseif not differs then
          hb.visSent = nil
          pcall(function() veh:queueLuaCommand('local s = extensions.driverArmsSender; if s and s.setHbVis then s.setHbVis(nil) end') end)
        end
      end
    end
    local atRest = vis < 0.02 and lv < 0.02
    -- (the lever as shown and as the game has it the same, and settled a moment: the game's own transform of it right)
    local rl = hb.realLv or lv
    if abs(vis - lv) < 0.003 and abs(lv - rl) < 0.003 and not moving then hb.agreeT = (hb.agreeT or 0) + dt else hb.agreeT = 0 end
    local liveOk = hb.agreeT > 0.3
    local needCapture = atRest and (state.hbProp == nil or (state.hbProp and (not state.hbProp.armLocal or (state.time - (state.hbProp.capT or -99)) > 0.5)))
    if hb.w > 0.001 or needCapture or cfg.showWheelGuide then
      local okG, grip, typ = pcall(handbrakeGrip, veh, vpos, ref, L, B, U, wfAuto or wheelFrame(vec3, state.camLocal, cfg), vis, atRest, liveOk)
      if okG and grip then state.hbGripLocal = grip end
      if okG and grip and hb.w > 0.001 then
        -- the hand nearer the lever takes it (a lever on the door side, e.g. under the dash on
        -- the left, goes to the left hand instead of the right one reaching across)
        local consoleHand = isMirrored() and 1 or 2
        if hb.hand == nil or hb.w < 0.02 then
          -- (which side of him the lever is - from where he sits: in toward the car's middle, the inner hand; out by
          -- the door, the outer one. Only one nearly straight ahead of him: the nearer shoulder. The mirroring of the
          -- arms isn't asked - a left-hand-drive BX's left hand reached across for the lever between the seats)
          local ns = state.neutralSh
          local cx = state.camLocal and state.camLocal.x or 0
          local inner = (cx >= 0) and 2 or 1                               -- (he sits to the car's left: his right hand is the inner one)
          local inward = (grip.x - cx) * ((cx >= 0) and -1 or 1)
          if inward > HB_SIDE_CLEAR then hb.hand = inner
          elseif inward < -HB_SIDE_CLEAR then hb.hand = 3 - inner
          elseif ns and ns[1] and ns[2] then hb.hand = ((grip - ns[1]):length() < (grip - ns[2]):length()) and 1 or 2
          else hb.hand = consoleHand end
        end
        if hb.hand == consoleHand then
          hbKnob = grip
          shift = { w = smooth(hb.w), frame = min(cfg.shiftGrabFrame or 45, #anim.shift - 1), hb = true, hbType = typ }
        else
          reach = { out = hb.hand, w = smooth(hb.w), target = grip, press = 0, gesture = 'grab', close = 0, ctx = 'hb' }
        end
        -- lever out of the arm's reach (seat far back...): lean / slide toward it too
        do
          local okL, d = pcall(leanToward, anim, grip, hb.hand, smooth(hb.w), state.reach and state.reach.trunkH, true, 'fist')
          if okL and d then
            dynTorso.recline = dynTorso.recline + d.recline
            dynTorso.lean = dynTorso.lean + d.lean
            dynTorso.dx = (dynTorso.dx or 0) + d.dx
            dynTorso.dy = (dynTorso.dy or 0) + d.dy
            local dr = state.dynReach
            if dr then
              dr.recline, dr.lean = dr.recline + d.recline, dr.lean + d.lean
              dr.dx, dr.dy = (dr.dx or 0) + d.dx, (dr.dy or 0) + d.dy
            end
          end
        end
      elseif okG == false then
        log('W', logTag, 'Handbrake grip failed: ' .. tostring(grip))
      end
    end
  end

  -- the shift knob (where the hand's put on it, shifterFwd / Side / Up) out of the arm's reach: lean / slide toward it,
  -- the same as the handbrake lever above - the body follows the hand however far it's put
  if shift and not shift.hb and (shift.w or 0) > 0.001 and state.knobLocal and cfg.autoShifter and anim and not state.crash then
    local fS, fF, fU = shifterFit(cfg)
    local tgt = state.knobLocal + vec3(fS, -fF, fU)
    local okL, d = pcall(leanToward, anim, tgt, isMirrored() and 1 or 2, smooth(clampN(shift.w, 0, 1)), state.reach and state.reach.trunkH, true, 'fist')
    if okL and d then
      dynTorso.recline = dynTorso.recline + d.recline
      dynTorso.lean = dynTorso.lean + d.lean
      dynTorso.dx = (dynTorso.dx or 0) + d.dx
      dynTorso.dy = (dynTorso.dy or 0) + d.dy
      local dr = state.dynReach
      if dr then
        dr.recline, dr.lean = dr.recline + d.recline, dr.lean + d.lean
        dr.dx, dr.dy = (dr.dx or 0) + d.dx, (dr.dy or 0) + d.dy
      end
    end
  end

  -- gestures (the flip-off...): the hand leaves the wheel, holds the gesture up at the
  -- windshield for a moment, then goes back
  local GS = state.gesture
  if GS and anim and anim.shift and not state.crash and not state.isAI then
    GS.t = GS.t + dt
    local up, hold, down = 0.30, cfg.gestureHold or 1.5, 0.35
    local w = (GS.t < up) and GS.t / up or ((GS.t < up + hold) and 1 or 1 - (GS.t - up - hold) / down)
    if GS.t > up + hold + down then
      state.gesture = nil
    else
      local out = GS.hand
      local ns = state.neutralSh and state.neutralSh[out]
      local Sn = ns or (state.camLocal + vec3(out == 1 and 0.18 or -0.18, 0.12, -0.25))
      -- just above the steering wheel's rim, over the top on this hand's side (about 11 / 1
      -- o'clock): no further forward than the rim, so he hardly has to lean
      local wfG = state.wfAuto or wheelFrame(vec3, state.camLocal, cfg)
      local sideL = (out == 1) and 1 or -1
      local a30 = rad(30)
      local rimPt = wfG.wc + (wfG.u * cos(a30) + wfG.l * (sin(a30) * sideL)) * wfG.R
      local tgt = rimPt + vec3(0, 0.03, 0.14)
      -- (aimed where the camera looks: out the windscreen ahead, out the side window to the side, up over
      -- his shoulder behind - within the arm's reach from his seat; eased as the camera turns)
      local cl = gestureCamLocal()
      if cl then
        GS.dirS = GS.dirS and (GS.dirS + (cl - GS.dirS) * min(1, dt / 0.12)) or cl
        local d = GS.dirS
        local hz = vec3(d.x, d.y, 0)
        if hz:length() > 1e-3 then
          hz = hz:normalized()
          local fwdK = clampN(-hz.y, -1, 1)                            -- (1 ahead, 0 to the side, -1 behind)
          local shoulder = Sn + vec3(0, 0, 0.05)
          local side = shoulder + vec3(hz.x * 0.42, hz.y * 0.25, 0.12 + clampN(d.z, -0.2, 0.4) * 0.3)
          local back = shoulder + vec3(sideL * 0.12, 0.02, 0.32)        -- (up beside his head, over the shoulder)
          if fwdK > 0.6 then
            local k = (fwdK - 0.6) / 0.4
            tgt = side * (1 - k) + tgt * k
          elseif fwdK > -0.3 then tgt = side
          else
            local k = clampN((-0.3 - fwdK) / 0.5, 0, 1)
            tgt = side * (1 - k) + back * k
          end
        end
      end
      -- a couple of small jabs at them, leaning in a touch with each one
      local jab = 0
      if GS.t > up and GS.t < up + hold then jab = max(0, sin(2 * pi * (GS.t - up) / 0.55)) end
      tgt = tgt + vec3(0, -0.025 * jab, 0.005 * jab)
      local ws = smooth(clampN(w, 0, 1))
      dynTorso.recline = dynTorso.recline - (1.5 + 2.5 * jab) * ws
      -- (the hand turned: finger up, a touch toward them; the palm always toward his own head / the camera -
      -- the back of the hand to whoever it's for)
      local aim = GS.dirS and vec3(GS.dirS.x, GS.dirS.y, 0) or vec3(0, -1, 0)
      if aim:length() > 1e-3 then aim = aim:normalized() else aim = vec3(0, -1, 0) end
      local toHead = (state.camLocal or (tgt + vec3(0, 0.3, 0.1))) - tgt
      if toHead:length() < 1e-3 then toHead = vec3(0, 1, 0) end
      reach = { out = out, w = ws, target = tgt, press = 0, gesture = GS.kind, close = 0,
                orient = { X = vec3(0, 0, 1) + aim * 0.15, P = toHead } }
      shift = (shift and ((isMirrored() and 1 or 2) ~= out)) and shift or nil
      if hbKnob and (isMirrored() and 1 or 2) == out then hbKnob = nil end
      local okL, d = pcall(leanToward, anim, tgt, out, ws, state.reach and state.reach.trunkH, true, 'fist')
      if okL and d then
        dynTorso.recline = dynTorso.recline + d.recline
        dynTorso.lean = dynTorso.lean + d.lean
        dynTorso.dx = (dynTorso.dx or 0) + d.dx
        dynTorso.dy = (dynTorso.dy or 0) + d.dy
      end
    end
  end

  -- AI / traffic driver reaction to a hit: turn the head and shoulders toward the other car,
  -- then flip off / slam the horn / hands up / honk / "what the hell" at them
  local RC = state.react
  if RC and RC.horn and (state.crash or state.lite) then             -- never leave a horn stuck on
    veh:queueLuaCommand('if electrics and electrics.horn then electrics.horn(false) end'); RC.horn = false
  end
  if RC and anim and anim.shift and state.isAI and not state.crash and not state.lite then
    RC.t = RC.t + dt
    local pc = (playerCtx and playerCtx.cfg) or cfg
    local function horn(on)
      on = on and pc.aiReactHorn ~= false
      if RC.horn ~= on then
        RC.horn = on
        veh:queueLuaCommand(on and 'if electrics and electrics.horn then electrics.horn(true) end' or 'if electrics and electrics.horn then electrics.horn(false) end')
      end
    end
    if RC.t > RC.dur then
      horn(false); state.react = nil; RC = nil
    else
      local ov = RC.other and scenetree.findObjectById and scenetree.findObjectById(RC.other)
      if ov then
        local d = vec3(ov:getPositionXYZ()) - vpos
        local dl = vec3(d:dot(L), d:dot(B), 0)
        if dl:length() > 0.2 then RC.dir = dl * (1 / dl:length()) end
      end
      local dir = RC.dir or vec3(0, -1, 0)
      local inW = smooth(clampN(RC.t / 0.35, 0, 1)) * smooth(clampN((RC.dur - RC.t) / 0.45, 0, 1))
      -- look at them, shoulders turn and lean a little their way
      local yaw = clampN(math.deg(atan2(dir.x, -dir.y)), -95, 95)
      RC.look = yaw * inW
      dynTorso.twist = (dynTorso.twist or 0) + clampN(yaw * 0.3, -24, 24) * inW
      dynTorso.lean = dynTorso.lean + clampN(dir.x * 5, -5, 5) * inW
      -- the gesture, after the first startle
      local gt = RC.t - 0.3
      local gw = smooth(clampN(gt / 0.3, 0, 1)) * smooth(clampN((RC.dur - 0.05 - RC.t) / 0.4, 0, 1))
      local wfR = state.wfAuto or wheelFrame(vec3, state.camLocal, cfg)
      local rimTop = (wfR.wc + wfR.u * wfR.R).z
      local function shoulderOf(o)
        local ns = state.neutralSh and state.neutralSh[o]
        return ns or (state.camLocal + vec3(o == 1 and 0.18 or -0.18, 0.12, -0.25))
      end
      local near = (dir.x > 0) and 1 or 2                         -- the hand on their side
      local UPv = vec3(0, 0, 1)
      local hornNow = false
      if gt > 0 and gw > 0.001 then
        local k = RC.kind
        if k == 'flip' then
          local S0 = shoulderOf(near)
          local tgt
          if dir.y > 0.35 then tgt = S0 + vec3(0, -0.30, 0.26)    -- they're behind: up in the mirror
          else tgt = S0 + dir * 0.30 + vec3(0, 0, 0.20) end
          if tgt.y < wfR.wc.y + 0.12 and tgt.z < rimTop + 0.12 then tgt = vec3(tgt.x, tgt.y, rimTop + 0.12) end
          local jab = max(0, sin(2 * pi * gt / 0.55))
          tgt = tgt + dir * (0.03 * jab)
          reach = { out = near, w = gw, target = tgt, press = 0, gesture = 'flip', close = 0,
                    orient = { X = UPv + dir * 0.15, P = dir * -1 } }  -- knuckles at them
          dynTorso.recline = dynTorso.recline - 2.5 * jab * gw
        elseif k == 'wth' then
          local S0 = shoulderOf(near)
          local thr = max(0, sin(2 * pi * gt / 0.65))
          local tgt = S0 + dir * (0.27 + 0.05 * thr) + vec3(0, 0, 0.05 + 0.03 * thr)
          if tgt.y < wfR.wc.y + 0.12 and tgt.z < rimTop + 0.10 then tgt = vec3(tgt.x, tgt.y, rimTop + 0.10) end
          reach = { out = near, w = gw, target = tgt, press = 0, gesture = 'open', open = true, close = 0,
                    orient = { X = dir + UPv * 0.45, P = UPv } }   -- palm up, fingers at them
          dynTorso.lean = dynTorso.lean + clampN(dir.x * 4, -4, 4) * thr * gw
        elseif k == 'handsup' then
          local rs = {}
          for o = 1, 2 do
            local tgt = shoulderOf(o) + vec3(0, -0.17, 0.27) + dir * 0.04
            rs[#rs + 1] = { out = o, w = gw, target = tgt, press = 0, gesture = 'open', open = true, close = 0,
                            orient = { X = UPv, P = dir } }       -- palms toward them
          end
          reach = rs
          dynTorso.recline = dynTorso.recline + 5 * gw            -- pulls back from it
        elseif k == 'rage' then
          -- both fists off the wheel, flailing up and down out of step, shaking his body
          local rs = {}
          local per = { 0.40, 0.46 }
          for o = 1, 2 do
            local ph = 2 * pi * gt / per[o] + (o == 2 and pi or 0)
            local sideO = (o == 1) and 1 or -1
            -- out in front of his chest (well clear of the helmet), fists going up and down
            local tgt = shoulderOf(o) + vec3(0.05 * sideO, -0.30, 0.09) + dir * 0.06
              + vec3(0.05 * sideO * sin(ph * 0.5 + o), -0.05 * max(0, sin(ph)), 0.10 * sin(ph))
            if tgt.y < wfR.wc.y + 0.12 and tgt.z < rimTop + 0.06 then tgt = vec3(tgt.x, tgt.y, rimTop + 0.06) end
            rs[#rs + 1] = { out = o, w = gw, target = tgt, press = 0, gesture = 'fist', close = 0,
                            orient = { X = vec3(0, -1, 0.5), P = vec3(-sideO, 0, -0.3) } }  -- knuckles forward, palms in
          end
          reach = rs
          local shake = sin(2 * pi * gt / 0.43)
          dynTorso.lean = dynTorso.lean + 4 * shake * gw
          dynTorso.recline = dynTorso.recline - 2.5 * max(0, sin(2 * pi * gt / 0.40)) * gw
          RC.look = RC.look + 7 * sin(2 * pi * gt / 0.5) * gw     -- shaking his head at them
        elseif k == 'horn' or k == 'slam' then
          local o = isMirrored() and 1 or 2                       -- the hand on the console side
          local pad = wfR.wc + wfR.n * 0.03
          if k == 'horn' then
            reach = { out = o, w = gw, target = pad, press = 1, gesture = 'palm', close = 0 }
            hornNow = gw > 0.85 and gt < RC.dur - 0.75
          else
            local per = 0.36
            local p = (gt % per) / per
            local h = 0.11 * (0.5 - 0.5 * cos(2 * pi * p))         -- 0 = on the pad
            reach = { out = o, w = gw, target = pad + wfR.n * h, press = 0, gesture = 'fist', close = 0 }
            hornNow = gw > 0.8 and h < 0.015                      -- honks each time it connects
            dynTorso.recline = dynTorso.recline - 3 * (1 - h / 0.11) * gw
          end
        end
        if shift then shift = nil end
        hbKnob = nil
      end
      horn(hornNow)
    end
  end

  -- handlebars: the range lever (hi / lo) - the right hand off its grip to it when it moves, or held there posing it
  -- (36_handlebar). Not while that hand's busy with a control / gesture already
  if barG and anim and anim.shift and not state.crash and not state.isAI then
    local posingRange = poseEd and poseEditAct and poseEditAct() == 'range'
    local rOut = BAR_RANGE_HAND
    local busy = reach and ((reach.out == rOut and (reach.w or 0) > 0) or (not reach.out))
    if not busy then
      local okRR, rr = pcall(barRangeReach, veh, vpos, ref, L, B, U, dt, posingRange)
      if okRR and rr then
        reach = rr
        local okL, d = pcall(leanToward, anim, rr.target, rOut, rr.w, state.reach and state.reach.trunkH, true, 'fist')
        if okL and d then
          dynTorso.recline = dynTorso.recline + d.recline
          dynTorso.lean = dynTorso.lean + d.lean
          dynTorso.dx = (dynTorso.dx or 0) + d.dx
          dynTorso.dy = (dynTorso.dy or 0) + d.dy
        end
      elseif not okRR and (state.barErrT or -9) < state.time - 5 then state.barErrT = state.time; log('W', logTag, 'Handlebar range lever: ' .. tostring(rr)) end
    end
  end

  -- View smoothing moves the body itself (the camera then stays inside the helmet instead of
  -- trailing behind the head into the neck / shoulders). Not in a crash: collisions need it exact.
  do
    local sk = (cfg.camSmooth or 0) > 0.001 and min(1, dt / cfg.camSmooth) or 1
    if state.crash or state.isAI then sk = 1 end
    local DS, RS = state.dynSm or {}, state.dynReachSm or {}
    state.dynSm, state.dynReachSm = DS, RS
    local dr = state.dynReach or {}
    for _, f in ipairs({ 'recline', 'lean', 'twist', 'dz', 'dx', 'dy' }) do
      local v = dynTorso[f] or 0
      DS[f] = (DS[f] or v) + (v - (DS[f] or v)) * sk
      dynTorso[f] = DS[f]
      local r = dr[f] or 0
      RS[f] = (RS[f] or r) + (r - (RS[f] or r)) * sk
      dr[f] = RS[f]
    end
    state.dynReach = dr
  end

  -- crash: hands off the wheel (thrown about, then limp)
  local crashPose
  if anim and state.crash and not state.lite then
    local okC, cr
    if state.crashSettled and state.crashFrame and state.crashFrame % crashEvery() ~= 0 and state.crash.lastCr then
      okC, cr = true, state.crash.lastCr                               -- at rest: same as last time
      state.crash.since = state.crash.since + (dtSim or dt)
    else
      local tC = aiT()
      okC, cr = pcall(updateCrash, veh, L, B, U, dtSim or dt, anim, ref)
      aiAdd('AI: crash', tC)
      if okC and state.crash then state.crash.lastCr = cr end
    end
    if okC then crashPose = cr else log('W', logTag, 'Crash update failed: ' .. tostring(cr)); state.crash = nil end
    if crashPose then shift, hbKnob, reach = nil, nil, nil end
  end

  local wantProps, wantMeshes = false, false
  -- (the pieces in the car: the walking character's - 26_cardrv; the old driver's animation still works out the pose)
  local propAnim = anim and carDriverAnim and carDriverAnim() or anim
  -- (your driver as the one skinned model - 30_skindrv: the cut pieces then hidden, all but the helmet)
  local skinOn = (propAnim and propAnim.drv and skinDrvWanted and skinDrvWanted()) and true or false
  if state.skinOn ~= skinOn then state.skinOn = skinOn; if propsDirty then pcall(propsDirty) end end
  if anim and cfg.useMeshes then
    if state.isAI then
      -- (an AI driver is his own model only: no old pieces sent into his car - none while he waits for a model either)
      wantProps = false
    elseif cfg.meshMode == 'prop' and not props.failed and not state.passenger then   -- (a passenger: no pieces sent - the car's AI driver has its own there)
      local tP = aiT()
      local okP, r = pcall(ensureProps, veh, propAnim)
      aiAdd('AI: pieces in the car', tP)
      if not okP then log('E', logTag, 'Prop mode failed, using scene objects: ' .. tostring(r)); props.failed = true
      else wantProps = r end
    end
    if wantProps then
      if meshes.source then destroyMeshes() end
    elseif not state.isAI and not (propAnim and propAnim.drv) then
      wantMeshes = ensureMeshes(anim)     -- fallback (or 'static' mode); AI cars: props only
    end
  end
  local driverCam = isDriverCam()
  -- (a passenger: his own seat's camera is his first-person view - his head kept out of it)
  if state.passenger and not state.isAI then
    local an = core_camera and core_camera.getActiveCamName and core_camera.getActiveCamName(state.player or 0)
    local darsSeat = darsIsDarsSeat and darsIsDarsSeat(state.passenger) or false
    driverCam = (an ~= nil and an == state.passengerCam) or (darsSeat and (an == FBD_CAM or (state.passenger == PAX_CARRY_SEAT and an == 'unicycle')))
  end
  local visible = cfg.enabled and (cfg.showInAllCameras or driverCam)
  if state.isAI then visible = cfg.enabled and (wantProps or skinOn); driverCam = false
  elseif isVanillaDriverCam() then visible = false end          -- (the game's own driver camera: plain vanilla - our driver off)
  if poseEd then visible = cfg.enabled end                         -- (pose mode: shown in the free camera, his head too)
  -- scheduled refresh: keep everything hidden for a moment, then the normal path shows it again
  local rq = state.refreshQueue
  if rq and rq[1] and state.time >= rq[1] then
    table.remove(rq, 1)
    -- (the ones asked for close after it: the same refresh - one blink, not three)
    while rq[1] and rq[1] - state.time < REFRESH_MERGE do table.remove(rq, 1) end
    state.pulseUntil = state.time + REFRESH_HIDE
  end
  if state.pulseUntil and state.time < state.pulseUntil then visible = false end
  -- helmet: only with "Show in all cameras", and never inside the driver camera itself
  local headOn = visible and cfg.showHelmet and (cfg.showInAllCameras or state.isAI or poseEd) and not driverCam and anim ~= nil
  local lookYaw = 0
  if cfg.showHelmet and anim and not state.lite then
    local yaw = updateLook(veh, L, B, U, dtSim or dt)
    if cfg.helmetFollowLook then lookYaw = yaw end
  end
  if state.react and state.react.look then
    lookYaw = state.react.look                                    -- reacting: looking at the other car
  end
  if not visible or not wantProps then propsSendVisible(veh, false) end
  if not visible then
    if skinDrvHide then pcall(skinDrvHide) end
    setMeshesShown(false, false)
    pcall(occupantRestore, veh)                                     -- (the game's own seated driver handed back)
    return
  end

  local function W(p) return ref + L * p.x + B * p.y + U * p.z end

  local pose
  if anim then
    local animCfg = cfg
    if hbKnob and not cfg.autoShifter then animCfg = setmetatable({ autoShifter = true }, { __index = cfg }) end
    local tB = aiT()
    -- (palm on top: the other hand resting on the gear lever - the clip's hold on the knob, as far as it's on; not while
    -- it's shifting already)
    local bwShift = isMirrored() and 1 or 2
    if anim.shiftTiming and anim.shiftTiming.invertHands then bwShift = 3 - bwShift end
    local bwLever = state.knobLocal ~= nil
    if bigW and bwPalm > 0 and bwLever and not shift and anim.shift and not crashPose then
      shift = { w = smooth(bwPalm), frame = min(cfg.shiftGrabFrame or 45, #anim.shift - 1) }
    end
    -- (the range splitter switched on a twin stick: the hand to the range lever's knob, not the gear lever's)
    local knobAt = hbKnob or state.knobLocal
    if not hbKnob and state.shiftPre and state.shiftPre.split and state.splitLocal then knobAt = state.splitLocal end
    -- (a passenger: his hands resting on his thighs, nothing to hold)
    if state.passenger and not crashPose then reach, shift, paddle, knobAt, steer = passengerHands(), nil, nil, nil, 0 end
    pose = buildPoseAC(vec3, anim, state.camLocal, state.seat, steer, shift, isMirrored(), animCfg, wfAuto, knobAt, reach, crashPose, paddle)
    if barG and not crashPose then
      -- (the shift hand: off its grip as far as it's gone to the lever)
      local sOut, sW
      if shift and not shift.hb and (shift.w or 0) > 0 then
        sOut = (anim.shiftTiming and anim.shiftTiming.invertHands) and 1 or 2
        if isMirrored() then sOut = 3 - sOut end
        sW = shift.w
      end
      local okBP, eBP = pcall(barPose, pose, anim, barG, reach, sOut, sW)
      if not okBP and (state.barErrT or -9) < state.time - 5 then state.barErrT = state.time; log('W', logTag, 'Handlebar hands: ' .. tostring(eBP)) end
    end
    if bigW and bwPalm > 0 and not crashPose then
      local okBW, eBW = pcall(bwPose, pose, anim, reach, bwShift, bwLever)
      if not okBW and (state.bwErrT or -9) < state.time - 5 then state.bwErrT = state.time; log('W', logTag, 'Big wheel hands: ' .. tostring(eBW)) end
    end
    -- (each finger as posed for what each hand's doing - 37_fingers)
    if fingersPlan and not state.isAI then
      local okFP, eFP = pcall(fingersPlan, anim, shift, reach, barG, crashPose)
      if not okFP and (state.fgErrT or -9) < state.time - 5 then state.fgErrT = state.time; log('W', logTag, 'Fingers: ' .. tostring(eFP)) end
      -- (and each whole hand moved / turned as posed for what it's doing)
      if okFP and handAdjApply then pcall(handAdjApply, pose) end
      -- (the splitter switch on the knob: the thumb pressed on it, once the hand's there - 09_ui onSplitter)
      if okFP then pcall(thumbPressApply, shift, anim) end
      -- (a yoke's paddle: the hand stays on its grip, the index and middle fingers pull the paddle behind it and let go)
      if okFP and pose.yoke and paddle and anim.paddle and anim.paddle[paddle.key] then
        local nf = #anim.paddle[paddle.key].frames
        local u = clampN(paddle.frame / max(nf - 1, 1), 0, 1)
        local w = sin(pi * u)
        local hi = (paddle.side == 'L') and 1 or 2
        state.fingerAdj = state.fingerAdj or {}
        local FA = state.fingerAdj[hi]
        if not FA then FA = {}; for f_ = 0, 4 do FA[f_] = { c = 0, s = 0, x = 0 } end; state.fingerAdj[hi] = FA end
        for f_ = 1, 2 do
          local e = FA[f_] or { c = 0, s = 0, x = 0 }
          e.c1 = (e.c1 or 0) + YOKE_PADDLE_CURL[1] * w
          e.c2 = (e.c2 or 0) + YOKE_PADDLE_CURL[2] * w
          e.c3 = (e.c3 or 0) + YOKE_PADDLE_CURL[3] * w
          FA[f_] = e
        end
      end
    end
    aiAdd('AI: arms and body pose', tB)
    local bodyOff = vec3(cfg.acBodySide, -cfg.acBodyFwd, cfg.acBodyUp) + state.seat
    if headOn then pose.head = buildHead(anim, pose.wf, bodyOff, lookYaw) end
    local prevPose = state.lastPose
    -- (the nearest AI drivers' legs worked out too - their hips bounce with the car now, their knees with them)
    if anim.legs and ((state.lod or 0) >= 1 or state.lite) and prevPose and prevPose.legs and not state.crash then
      pose.legs, pose.body = prevPose.legs, prevPose.body              -- further away / behind, or an AI driver (no legs shown): as they were
    elseif anim.legs then
      local heelZ = pose.wf.wc.z + anim.legs.R.heel[3] + bodyOff.z + cfg.hipUp
      local okL, legs, body = pcall(function()
        local tPd = aiT()
        local pedals = (not state.passenger) and samplePedals(veh, vpos, ref, L, B, U, heelZ) or {}
        aiAdd('AI: pedals', tPd)
        state.lastPedals = pedals
        return buildLegs(anim, pose.wf, bodyOff, pedals, dt)
      end)
      if okL then pose.legs, pose.body = legs, body
      else log('E', logTag, 'Leg update failed: ' .. tostring(legs)) end
    end
  else
    pose = buildPoseProcedural(vec3, state.camLocal, state.seat, state.hands, cfg, wfAuto)
  end
  -- (the driver's pieces - the walking character: the pose put on to his bones)
  if propAnim and propAnim.drv and pose and pose.arms then
    cdExcess = 0
    -- (the exact steering - its arms, its model: your skinned driver only, 26_cardrv / 30_skindrv)
    local exactOn = (skinOn and carExactOn and carExactOn()) and true or false
    local tD = aiT()
    local okD, F = pcall(carDriverFrames, pose, state.vid, exactOn)
    aiAdd('AI: body frames', tD)
    if okD and not state.crash then
      local g0 = state.gLim or 1
      if (cdExcess or 0) > 0.002 then state.gLim = max(0, g0 - 0.35)
      else state.gLim = min(1, g0 + (dtSim or dt) * 0.6) end
    end
    if okD and F then pose.bot = F
    elseif not okD and (state.cdErrT or -9) < (state.time or 0) - 5 then state.cdErrT = state.time or 0; log('W', logTag, 'Driver in the car: ' .. tostring(F)) end
    if skinOn and okD and F then
      -- (his head: hidden under the helmet, and in the driver camera; his neck: in the driver camera)
      -- (not from pose.head: that's only made with the helmet on - so "Wear the helmet" off lost his head)
      local headShow = (cfg.showInAllCameras or poseEd) and not driverCam
      local tK = aiT()
      local okS, rS = pcall(skinDrvUpdate, F, ref, L, B, U, { head = headShow and not cfg.showHelmet, neck = headShow, gearHead = headShow and not cfg.showHelmet, helmet = headShow and cfg.showHelmet })
      aiAdd('AI: the model posed', tK)
      if not okS then log('W', logTag, 'Skinned driver: ' .. tostring(rS)) end
      if not (okS and rS) then state.skinOn = false; if propsDirty then pcall(propsDirty) end end
    end
  elseif skinDrvHide and state.skinOn then pcall(skinDrvHide)
  end
  state.lastPose = pose
  if not state.isAI then state.poseBasis = { ref = ref, L = L, B = B, U = U, vid = state.vid } end
  -- (fitted to the car's own seat, the first time without a setup of yours - 42_seatfit)
  if seatAutoTick and not state.isAI and not state.fit and not state.passenger then
    local okA, eA = pcall(seatAutoTick, pose, dt)
    if not okA and not state.seatFitErr then state.seatFitErr = true; log('W', logTag, 'Seat fit: ' .. tostring(eA)) end
  end
  if state.fit and not state.isAI and seatFitStep and not state.passenger then
    local okF, eF = pcall(seatFitStep, pose)
    if not okF then state.fit = nil; log('W', logTag, 'Fit to this car: ' .. tostring(eF)) end
  end
  -- (where the driver sits - his hips, in the car's frame: getting out / in walks from / to there - 19_car)
  if not state.isAI and not state.passenger and pose.legs and pose.legs[1] and pose.legs[2] and pose.legs[1].hip and state.vid then
    SHARED.carSeat = SHARED.carSeat or {}
    SHARED.carSeat[state.vid] = { hip = (pose.legs[1].hip + pose.legs[2].hip) * 0.5, mir = isMirrored() and true or false }
  end
  -- remember where the shoulders sit when the driver isn't reaching / leaning (the lean
  -- toward controls and the handbrake is measured from there)
  if anim and pose.arms and pose.arms[1] and pose.arms[2] and not reach and not hbKnob
    and math.abs(dynTorso.recline) + math.abs(dynTorso.lean) < 2 and math.abs(dynTorso.dx or 0) + math.abs(dynTorso.dy or 0) < 0.01 then
    state.neutralSh = { pose.arms[1].sh0 or pose.arms[1].shoulder, pose.arms[2].sh0 or pose.arms[2].shoulder }
    if pose.legs and pose.legs[1] and pose.legs[2] and state.reach then
      local hc = (pose.legs[1].hip + pose.legs[2].hip) * 0.5
      state.reach.trunkH = clampN((((pose.arms[1].sh0 or pose.arms[1].shoulder) + (pose.arms[2].sh0 or pose.arms[2].shoulder)) * 0.5 - hc):length(), 0.25, 0.7)
    end
  end

  -- View: the driver camera follows the reach lean (per-axis amounts, smoothed) plus a fixed
  -- offset; handed to the camera filter (core/cameraModes/driverArmsLean.lua) as a world vector
  local leanD = vec3(0, 0, 0)
  local eyeLean = vec3(0, 0, 0)                -- (how far his lean has moved his eyes now - CAM_AT_EYES takes it off the head's place)
  local leanR = vec3(0, 0, 0)                  -- (the reach's own part of it - the aim's turn keeps up with only this)
  if anim and pose.wf and not state.isAI and (dynTorso.recline ~= 0 or dynTorso.lean ~= 0 or (dynTorso.twist or 0) ~= 0 or (dynTorso.dz or 0) ~= 0 or (dynTorso.dx or 0) ~= 0 or (dynTorso.dy or 0) ~= 0) then
    local bodyOff = vec3(cfg.acBodySide, -cfg.acBodyFwd, cfg.acBodyUp) + state.seat
    local eye = state.camLocal + state.seat
    local tot = { recline = dynTorso.recline, lean = dynTorso.lean, twist = dynTorso.twist, dz = dynTorso.dz, dx = dynTorso.dx, dy = dynTorso.dy }
    local rch = state.dynReach or { recline = 0, lean = 0, twist = 0, dz = 0, dx = 0, dy = 0 }
    local function eyeWith(d) dynTorso.recline, dynTorso.lean, dynTorso.twist, dynTorso.dz, dynTorso.dx, dynTorso.dy = d.recline, d.lean, d.twist, d.dz, d.dx or 0, d.dy or 0
      return torsoXform(anim, pose.wf.wc, bodyOff, cfg).P(eye) end
    local e0 = eyeWith({ recline = 0, lean = 0, twist = 0, dz = 0, dx = 0, dy = 0 })
    local eR = eyeWith(rch)
    local eT = eyeWith(tot)
    eyeLean = eT - e0
    dynTorso.recline, dynTorso.lean, dynTorso.twist, dynTorso.dz, dynTorso.dx, dynTorso.dy = tot.recline, tot.lean, tot.twist, tot.dz, tot.dx, tot.dy
    local dReach = cfg.camFollowLean and (eR - e0) * (cfg.camLeanAmount or 1) or vec3(0, 0, 0)
    -- (only aimed at, not clicked: the camera kept still - it leaning with him moved the aim off the control, the hand
    -- went back, it was on it again... the view shook. Clicked / held / a key: it follows his lean as ever)
    local Rc = state.reach
    local aimK = state.reachAimK or 0
    -- (held still at once - eased in, its first moments let the camera move a little; let go of slowly once clicked:
    -- blended into his lean over about half a second)
    if CAM_HOLD_ON_AIM and Rc and Rc.aimOnly then aimK = 1 else aimK = aimK + (0 - aimK) * min(1, dt * CAM_REACH_BLEND) end
    state.reachAimK = aimK
    dReach = dReach * (1 - aimK)
    local cw = (state.crashOut and state.crashOut.w) or 0
    local dG = (eT - eR) * ((cfg.camGAmount or 0.5) * (1 - cw) + ((cfg.camCrash or 30) / 100) * cw)
    leanR = vec3(dReach.x * (cfg.camLeanSide or 1), dReach.y * (cfg.camLeanFwd or 1), dReach.z * (cfg.camLeanUp or 1))
    leanD = leanR + dG
  end
  local sm = state.camLeanSm or vec3(0, 0, 0)
  local k = (cfg.camSmooth or 0) > 0.001 and min(1, dt / cfg.camSmooth) or 1
  sm = sm + (leanD - sm) * k
  local lag = sm - leanD                       -- never more than 2 cm behind the eyes
  if lag:length() > 0.02 then sm = leanD + lag * (0.02 / lag:length()) end
  state.camLeanSm = sm
  state.camLeanT = state.time
  local smR = state.camReachSm or vec3(0, 0, 0)
  smR = smR + (leanR - smR) * k
  local lagR = smR - leanR
  if lagR:length() > 0.02 then smR = leanR + lagR * (0.02 / lagR:length()) end
  state.camReachSm = smR
  -- (CAM_AT_EYES: where his eyes are with him sat still - his head's place less his lean, which the camera adds on top
  -- as before - as an offset from the seat camera's spot; getCameraLean puts the camera there)
  if CAM_AT_EYES and not state.isAI and pose and pose.bot and pose.bot.Head and pose.bot.Head.o and pose.bot.Head.y and pose.bot.Head.z then
    local H = pose.bot.Head
    local base = H.o + H.z * CAM_EYE_UP - H.y * CAM_EYE_FWD - eyeLean - (state.camLocal + state.seat)
    local cb = state.camEyeBase
    if not cb or (base - cb):length() > 0.3 then cb = vec3(base.x, base.y, base.z)
    else cb = cb + (base - cb) * min(1, dt * CAM_EYE_RATE) end
    state.camEyeBase, state.camEyeT = cb, state.time
  end

  if wantProps then
    local okU, errU = pcall(updateProps, veh, pose)
    if okU then propsSendVisible(veh, true); propsSendHead(veh, pose.head ~= nil)
    else log('E', logTag, 'Prop update failed, using scene objects: ' .. tostring(errU)); props.failed = true; propsSendVisible(veh, false) end
  end
  if wantMeshes then
    updateMeshes(pose, ref, L, B, U)
    setMeshesShown(true, pose.head ~= nil)
  else
    setMeshesShown(false, false)
  end
  local meshOn = wantProps or wantMeshes or state.skinOn
  -- (ours drawn: the game's own seated driver hidden - else handed back)
  if meshOn then pcall(occupantHide, veh) else pcall(occupantRestore, veh) end
  if state.isAI then return end                 -- AI / traffic drivers: car pieces only, no guides

  local sleeve, handCol = colorOf(cfg.sleeveColor), colorOf(cfg.handColor)
  for i = 1, (meshOn and 0 or 2) do
    local arm = pose.arms[i]
    local S, E, Wr = W(arm.shoulder), W(arm.elbow), W(arm.wrist)
    cylinder(S, E, cfg.upperRadius, sleeve)
    sphere(E, cfg.upperRadius * 0.95, sleeve)
    cylinder(E, Wr, cfg.forearmRadius, sleeve)
    if arm.hand then
      drawHandAC(W, arm.hand, handCol, cfg)
    else
      local G = W(arm.grip)
      sphere(Wr, cfg.handRadius * 1.05, handCol)
      cylinder(Wr, G, cfg.handRadius, handCol)
      local half = arm.tangent * 0.05
      cylinder(W(arm.grip - half), W(arm.grip + half), cfg.handRadius * 0.95, handCol)
    end
  end

  if not meshOn and pose.head then
    sphere(W(pose.head.o + pose.head.z * 0.05 + pose.head.y * -0.02), 0.13, handCol)
  end

  if not meshOn and cfg.showLegs and pose.legs then
    for i = 1, 2 do
      local lg = pose.legs[i]
      cylinder(W(lg.hip), W(lg.knee), cfg.upperRadius * 1.25, sleeve)
      sphere(W(lg.knee), cfg.upperRadius * 1.1, sleeve)
      cylinder(W(lg.knee), W(lg.ankle), cfg.forearmRadius * 1.1, sleeve)
      cylinder(W(lg.ankle), W(lg.ball), cfg.handRadius * 1.1, handCol)
    end
  end

  if cfg.showWheelGuide and state.hbGuide then
    -- handbrake: pivot (orange) and where the hand grips (green); match the green one to the handle
    local g = state.hbGuide
    sphere(W(g.piv), 0.015, ColorF(1, 0.5, 0, 1))
    sphere(W(g.grip), 0.02, ColorF(0.2, 1, 0.2, 1))
    debugDrawer:drawLineInstance(W(g.piv), W(g.grip), 3, ColorF(0.2, 1, 0.2, 1))
  end
  -- the controls reached for: the game's own middle of the control (red, straight from the game), where the hand is
  -- sent (yellow), where the pose puts its hand's contact (green), where his hand's contact is (blue)
  if cfg.showWheelGuide and state.reach and state.reach.cur then
    local Rg = state.reach
    pcall(function()
      local vo = getObjectByID(Rg.cur.v)
      local tr = vo and vo:getTrigger(Rg.cur.t)
      local c = tr and tr:getCenter()
      if c then sphere(vec3(c.x, c.y, c.z), 0.012, ColorF(1, 0.1, 0.1, 1)) end
    end)
    if Rg.target then sphere(W(Rg.target), 0.016, ColorF(1, 0.9, 0.1, 1)) end
    local RA = state.reachAnchor
    if RA and RA.goal then sphere(W(RA.goal), 0.01, ColorF(0.2, 1, 0.2, 1)) end
    if state.reachMine then sphere(W(state.reachMine), 0.01, ColorF(0.2, 0.5, 1, 1)) end
  end
  if cfg.showWheelGuide then
    local wf = pose.wf
    -- pedal pads the feet aim at
    for name, pd in pairs(state.lastPedals or {}) do
      local aim = pd.pad + vec3(0, cfg.feetRearward, cfg.feetUp or 0)   -- where the feet actually aim
      sphere(W(pd.pad), 0.012, ColorF(0.5, 0.5, 0.5, 1))
      sphere(W(aim), 0.02, ColorF(0.2, 0.6, 1, 1))
      debugDrawer:drawLineInstance(W(aim), W(aim + pd.N * 0.08), 3, ColorF(0.2, 0.6, 1, 1))
    end
    local col = ColorF(0.1, 1, 0.3, 1)
    local prev
    for k = 0, 48 do
      local a = k / 48 * 2 * pi
      local dir = wf.u * cos(a) + wf.l * sin(a)
      local p = W(wf.wc + dir * ((wf.rows and wheelRadiusAt) and wheelRadiusAt(wf, dir) or wf.R))
      if prev then debugDrawer:drawLineInstance(prev, p, 3, col) end
      prev = p
    end
    local top = rad(steer)
    debugDrawer:drawLineInstance(W(wf.wc), W(wf.wc + (wf.u * cos(top) + wf.l * sin(top)) * wf.R), 3, ColorF(1, 0.2, 0.2, 1))
    -- reaching for a control: where it's aimed (yellow), the animation's fingertip (blue), his fingertip (pink);
    -- once there, how far off each is goes in the log (a couple of times a second)
    local R = state.reach
    if R and R.target and (R.w or 0) > 0.05 and R.out then
      local arm = pose.arms and pose.arms[R.out]
      local sd = (R.out == 1) and 'Left' or 'Right'
      sphere(W(R.target), 0.012, ColorF(1, 0.9, 0.1, 1))
      local acTip = arm and arm.hand and arm.hand[9]
      if acTip then sphere(W(acTip), 0.009, ColorF(0.2, 0.6, 1, 1)) end
      local F = pose.bot
      local i3, i2 = F and F[sd .. 'HandIndex3'], F and F[sd .. 'HandIndex2']
      local hisTip
      if i3 and i2 and i3.o and i2.o then
        local d = i3.o - i2.o
        hisTip = i3.o + d * (0.022 / math.max(d:length(), 1e-6))     -- (his last finger joint, on by a fingertip's length)
        sphere(W(hisTip), 0.009, ColorF(1, 0.3, 0.8, 1))
      end
      if (R.w or 0) > 0.95 then
        if os.clock() - (state.reachLogT or 0) > 0.5 then
          state.reachLogT = os.clock()
          log('I', logTag, string.format('Reach guide: %s hand, %s - aimed at %s, the animation\'s fingertip %.1f cm off it, his %s',
            sd, tostring(R.gesture), tostring(R.label or '?'), acTip and (acTip - R.target):length() * 100 or -1,
            hisTip and string.format('%.1f cm', (hisTip - R.target):length() * 100) or '(not drawn)'))
        end
      end
    end
  end
end
