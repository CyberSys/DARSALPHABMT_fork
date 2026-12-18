-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 5: pedals and feet, legs, helmet, steering wheel detection, look-ahead, g-force body motion, handbrake lever
-- Loaded by lua/ge/extensions/driverArms.lua; all parts share one environment, so a name
-- defined at the top level of one part is visible in all the others.
local abs, min, max, sin, cos, rad, sqrt, pi, floor = math.abs, math.min, math.max, math.sin, math.cos, math.rad, math.sqrt, math.pi, math.floor
local atan2 = math.atan2 or math.atan
local pairs, ipairs, type, tostring, tonumber, pcall, setmetatable, next, select = pairs, ipairs, type, tostring, tonumber, pcall, setmetatable, next, select
local math, table, string = math, table, string

-------------------------------------------------------------------------------
-- pedals (live prop transforms) and feet
-------------------------------------------------------------------------------
function samplePedals(veh, vpos, ref, L, B, U, heelZ)
  -- (handlebars: the throttle and brake are on the grips, under his hands - no pedals for his feet - 36_handlebar)
  if barOn and barOn() then state.pedalStatus = 'none (handlebars: throttle and brake on the grips)'; return {} end
  local function loc(v) return vec3(v:dot(L), v:dot(B), v:dot(U)) end
  local out, names = {}, {}
  for func, list in pairs(state.pedalCandidates or {}) do
    local best, bestD
    for _, sp in ipairs(list) do
      local okS, pivotW, q = pcall(function()
        local m = veh:getProp(sp.pid):getLiveTransformWorld()
        local c3 = m:getColumn(3)
        return vec3(c3.x, c3.y, c3.z) + vpos, quat(m:toQuatF())
      end)
      if okS and pivotW then
        local pivot = loc(pivotW - ref)
        -- (the pedal itself along its hinge from the pivot - 03_vehicle / 32_wheelmeasure: sp.lat)
        if sp.lat then pivot = pivot + loc(q * sp.axis):normalized() * sp.lat end
        local d = (pivot - state.camLocal):length()
        if d < 1.6 and (not bestD or d < bestD) then best, bestD = { sp = sp, pivot = pivot, q = q }, d end
      end
    end
    if best then
      local sp, q = best.sp, best.q
      local axis = loc(q * sp.axis):normalized()
      if not sp.armLocal then
        -- which way the pad hangs from the hinge
        local floor = (cfg.pedalHinge == 'floor') or (cfg.pedalHinge == 'auto' and best.pivot.z < heelZ + 0.12)
        local dirL = floor and vec3(0, 0, 1) or vec3(0, 0, -1)
        local arm = dirL - axis * dirL:dot(axis)
        if arm:length() < 1e-4 then arm = vec3(0, -1, 0) end
        local armW = L * arm.x + B * arm.y + U * arm.z
        sp.armLocal = q:conjugated() * armW:normalized()
        sp.floor = floor
      end
      local arm = loc(q * sp.armLocal):normalized()
      local pad = best.pivot + arm * cfg.pedalPadDist
      -- (its pad measured from its model - 03_vehicle: there, the ball of the foot PEDAL_BALL_OFF behind it. The feet
      -- settings - feetRearward / feetUp, made against the fixed guess - still go on top: their built-in values
      -- taken off here, so they're only your own change on that)
      if sp.padModel then
        arm = loc(q * sp.padModel)
        local D = DEFAULTS or {}
        pad = best.pivot + arm + vec3(0, PEDAL_BALL_OFF - (D.feetRearward or 0), -(D.feetUp or 0))
        arm = arm:normalized()
      end
      local N = axis:cross(arm)
      if N.y < 0 then N = N * -1 end
      out[func] = { pad = pad, N = N:normalized(), arm = arm }
      -- (each pedal where it rests, kept while it's let off; pose mode uses that - the car's held there by its
      -- brakes, and an auto clutch keeps its clutch down: the feet left on the pedals as they'd rest)
      local poseEd = poseEditOn and poseEditOn() and not state.isAI
      local real = (state.pedalIn and state.pedalIn[state.vid]) or {}
      local inV = (func == 'parkingbrake') and ((state.handbrakeIn and state.handbrakeIn[state.vid]) or 0) or (real[func] or 0)
      state.pedalRest = state.pedalRest or {}
      if not poseEd and inV < 0.02 then state.pedalRest[func] = out[func]
      elseif poseEd then
        -- (pose mode: at rest unless the player himself presses it - then where it really is. Its rest as seen
        -- while driving, else worked out: the pedal turned back by what its value turns it - the way that brings
        -- the pad back toward the driver. The car's held by its own brakes and an auto clutch / an automatic's
        -- standstill hold keep pedals down at a stop: never seen let off)
        local raw = real.raw or {}
        if func == 'parkingbrake' or (raw[func] or 0) < 0.02 then
          if state.pedalRest[func] then out[func] = state.pedalRest[func]
          elseif sp.deg and inV > 0.001 then
            local function fac(v) local x = v * (sp.mult or 1); if sp.lo then x = max(x, sp.lo) end; if sp.hi then x = min(x, sp.hi) end; return x + (sp.off or 0) end
            local ang = rad(sp.deg * (fac(inV) - fac(0)))
            if abs(ang) > 1e-4 then
              local a1, a2 = rotAround(arm, axis, ang), rotAround(arm, axis, -ang)
              local ar = (a1.y > a2.y) and a1 or a2
              local N2 = axis:cross(ar)
              if N2.y < 0 then N2 = N2 * -1 end
              local D = DEFAULTS or {}
              local padAt = sp.padModel and (best.pivot + ar * sp.padModel:length() + vec3(0, PEDAL_BALL_OFF - (D.feetRearward or 0), -(D.feetUp or 0)))
                or (best.pivot + ar * cfg.pedalPadDist)
              out[func] = { pad = padAt, N = N2:normalized(), arm = ar }
            end
          end
        end
      end
      names[#names + 1] = func
    end
  end
  table.sort(names)
  state.pedalStatus = (#names > 0) and table.concat(names, ', ') or 'none (using the animation\'s foot pose)'
  return out
end

-- surface (point + normal) for each foot target, in car-local coordinates
function footTargets(anim, wc, pedals, braking)
  local T = {}
  local function acRest(side)
    local Ld = anim.legs[side]
    return { pad = wc + v3(Ld.ball), N = v3(Ld.sm) * -1 }
  end
  T.throttle = pedals.throttle or acRest('R')
  T.brake = pedals.brake or { pad = T.throttle.pad + vec3(0.12, 0, 0.02), N = T.throttle.N }
  T.clutch = pedals.clutch
  local a = rad(cfg.footrestAngle)
  -- footrest is anchored to the brake pedal's RESTING position (captured while off the brake),
  -- so the left foot doesn't get dragged along when the brake is pressed
  if pedals.brake and (not braking or not state.brakeRest) then state.brakeRest = pedals.brake.pad end
  local base = state.brakeRest or acRest('L').pad
  T.footrest = { pad = base + vec3(cfg.footrestSide, -cfg.footrestFwd, cfg.footrestUp), N = vec3(0, sin(a), cos(a)):normalized() }
  if not pedals.brake and not pedals.clutch then T.footrest = acRest('L') end
  T.parkingbrake = pedals.parkingbrake                               -- (a foot-operated parking brake)
  return T
end

-- right/left foot decisions: throttle / brake / heel-toe, clutch / footrest / left-foot braking
function updateFeet(anim, wc, pedals, dt)
  local inp = testPedals() or state.pedalIn[state.vid] or {}
  local thr, brk = inp.throttle or 0, inp.brake or 0
  local T = footTargets(anim, wc, pedals, brk > 0.01)
  local gt = state.gearType[state.vid] or ''
  local manual = gt == 'manualGearbox'
  local leftMode = cfg.leftFoot
  if leftMode ~= 'clutch' and leftMode ~= 'footrest' and leftMode ~= 'brake' then
    leftMode = manual and 'clutch' or 'footrest'                 -- automatic detection from the config
  end
  -- (pose mode: the left foot's action picked there)
  local pa = poseEditAct and poseEditAct()
  if pa == 'clutch' then leftMode = 'clutch' elseif pa == 'footrest' then leftMode = 'footrest' elseif pa == 'lbrake' then leftMode = 'brake' end
  local leftBraking = leftMode == 'brake'
  -- (left-foot braking in a car with a clutch: the clutch pressed, the left foot goes over and works it - the right
  -- foot does the braking meanwhile - then back to the brake)
  if leftBraking and pa ~= 'lbrake' and T.clutch and (inp.clutch or 0) > 0.05 then leftMode, leftBraking = 'clutch', false end
  if leftMode == 'clutch' and not T.clutch then leftMode = 'footrest' end

  -- right foot
  local rf = state.rfoot
  local want = rf.cur
  if leftBraking then want = 'throttle'
  elseif brk > 0.02 then want = 'brake'; rf.idle = 0
  elseif thr > 0.02 then want = 'throttle'
  else
    rf.idle = rf.idle + dt
    if rf.cur == 'brake' and rf.idle > 0.5 then want = 'throttle' end
  end
  if want ~= rf.cur then rf.prev, rf.cur, rf.t = rf.cur, want, 0 end
  rf.t = min(1, rf.t + dt / max(cfg.footSwitchTime, 0.03))
  local htTarget = (cfg.heelToe and rf.cur == 'brake' and thr > 0.05) and 1 or 0
  rf.ht = rf.ht + (htTarget - rf.ht) * min(1, dt * 12)

  -- shift every foot target back toward the driver, plus each foot's own forward/back
  local function shifted(tg, fwd)
    if not tg then return nil end
    return { pad = tg.pad + vec3(0, cfg.feetRearward - fwd, cfg.feetUp or 0), N = tg.N, arm = tg.arm }
  end
  local TR, TL = {}, {}
  for k, tg in pairs(T) do TR[k] = shifted(tg, cfg.footFwdR); TL[k] = shifted(tg, cfg.footFwdL) end
  local LR, LL = anim.legs.R, anim.legs.L
  local natural = not cfg.footFlatOnPedal                -- natural mode: pitch is applied as ankle angle instead
  local adjR = { pitch = natural and 0 or cfg.footPitchR, yaw = cfg.footYawR, roll = cfg.footRollR, slideUp = cfg.footSlideUpR, slideSide = cfg.footSlideSideR }
  local adjL = { pitch = natural and 0 or cfg.footPitchL, yaw = cfg.footYawL, roll = cfg.footRollL, slideUp = cfg.footSlideUpL, slideSide = cfg.footSlideSideL }
  -- (each action's own fit on top: fs_<action>_*)
  local function withState(adj, st)
    if not st then return adj, 0 end
    local function g(d) return tonumber(cfg['fs_' .. st .. '_' .. d]) or 0 end
    -- (natural ankle mode: the action's pitch goes on as ankle angle instead - state.fsPitch, buildLegs - since
    -- the natural ankle re-pitches the foot and would undo it here; the pose mode drag then ran away)
    return { pitch = (adj.pitch or 0) + (natural and 0 or g('pitch')), yaw = (adj.yaw or 0) + g('yaw'), roll = (adj.roll or 0) + g('roll'),
             slideUp = (adj.slideUp or 0) + g('up'), slideSide = (adj.slideSide or 0) + g('side') }, g('fwd')
  end
  local function onPedal(L, name, roll, rollSign, st)
    local tg = ((L == LR) and TR or TL)[name]
    local a, fwd = withState((L == LR) and adjR or adjL, st or name)
    return footOnSurface(vec3, L, tg.pad + vec3(0, -fwd, 0), tg.N, cfg.soleGap, roll, rollSign, a)
  end
  local function rightPose(name)
    if name == 'brake' and rf.ht > 0.001 and T.throttle and T.brake then
      -- heel-toe: ball stays on the brake, the foot ROTATES left/right around the ball (about the
      -- pedal's normal) so the heel swings over toward the throttle (+ angle = toward the throttle)
      local tb, tt = TR.brake, TR.throttle
      local N = tb.N
      local probe = footOnSurface(vec3, LR, tb.pad, N, cfg.soleGap, 0, 1, adjR)
      local toThr = tt.pad - tb.pad
      local sign = ((N:cross(probe.d * -1)):dot(toThr) >= 0) and 1 or -1   -- which way moves the heel toward the throttle
      -- height: slide the contact up the brake face so the foot isn't lower than the throttle foot
      local up = cfg.heelToeUp or 0
      if cfg.heelToeLevel then
        local thr = footOnSurface(vec3, LR, tt.pad, tt.N, cfg.soleGap, 0, 1, adjR)
        local dz = thr.ball.z - probe.ball.z
        if dz > 0 then up = up + dz / max(probe.d.z, 0.25) end
      end
      local sideSign = (toThr.x >= 0) and 1 or -1
      local w = rf.ht
      local aS, fS = withState(adjR, 'heeltoe')
      local a2 = { pitch = adjR.pitch + ((aS.pitch or 0) - (adjR.pitch or 0)) * w, roll = adjR.roll + ((aS.roll or 0) - (adjR.roll or 0)) * w,
                   slideUp = (adjR.slideUp or 0) + (up + (aS.slideUp - (adjR.slideUp or 0))) * w,
                   slideSide = (adjR.slideSide or 0) + ((cfg.heelToeSide or 0) * sideSign + (aS.slideSide - (adjR.slideSide or 0))) * w,
                   yaw = (adjR.yaw or 0) + (sign * cfg.heelToeYaw + (aS.yaw - (adjR.yaw or 0))) * w }
      return footOnSurface(vec3, LR, tb.pad + vec3(0, -fS * w, 0), N, cfg.soleGap, 0, 1, a2)
    end
    if name == 'brake' and TR.brake then
      -- normal braking (no heel-toe): its own fit, separate from heel-toe
      local tb, tt = TR.brake, TR.throttle
      local sideSign = (tt and (tt.pad - tb.pad).x < 0) and -1 or 1     -- + = toward the throttle
      local aS, fS = withState(adjR, 'brake')
      local fwd = (cfg.brakeFootFwd or 0) + fS
      local a2 = { pitch = aS.pitch, roll = aS.roll,
                   slideUp = (aS.slideUp or 0) + (cfg.brakeFootUp or 0),
                   slideSide = (aS.slideSide or 0) + (cfg.brakeFootSide or 0) * sideSign,
                   yaw = aS.yaw or 0 }
      if (cfg.brakeFootYaw or 0) ~= 0 and tt then
        local probe = footOnSurface(vec3, LR, tb.pad, tb.N, cfg.soleGap, 0, 1, adjR)
        local ys = ((tb.N:cross(probe.d * -1)):dot(tt.pad - tb.pad) >= 0) and 1 or -1
        a2.yaw = a2.yaw + ys * cfg.brakeFootYaw
      end
      return footOnSurface(vec3, LR, tb.pad + vec3(0, -fwd, 0), tb.N, cfg.soleGap, 0, 1, a2)
    end
    return onPedal(LR, name)
  end
  local function stP(st) return tonumber(cfg['fs_' .. st .. '_pitch']) or 0 end
  local function rightSP(name)
    if name == 'brake' and rf.ht > 0.001 and T.throttle and T.brake then return stP('heeltoe') * rf.ht end
    if name == 'brake' and TR.brake then return stP('brake') end
    return stP(name)
  end
  local spR = rightSP(rf.cur)
  local rFoot = rightPose(rf.cur)
  if rf.prev and rf.t < 1 then
    spR = rightSP(rf.prev) + (spR - rightSP(rf.prev)) * smooth(rf.t)
    local from = rightPose(rf.prev)
    local lift = sin(pi * rf.t) * 0.05
    rFoot = lerpFoot(from, rFoot, smooth(rf.t), (from.N + rFoot.N):normalized(), lift)
  end
  local lName = leftBraking and 'brake' or leftMode
  local lFoot = onPedal(LL, lName, nil, nil, leftBraking and 'lbrake' or leftMode)
  local spL = stP(leftBraking and 'lbrake' or leftMode)
  -- (the left foot moving between its pedals: lifted across, as the right foot is)
  local lf = state.lfoot
  if not lf then lf = {}; state.lfoot = lf end
  local lKey = leftBraking and 'lbrake' or leftMode
  if lf.cur ~= lKey then lf.from, lf.cur, lf.t = lf.last, lKey, lf.last and 0 or 1 end
  lf.t = min(1, (lf.t or 1) + dt / max(cfg.footSwitchTime, 0.03))
  if lf.from and lf.t < 1 then
    lFoot = lerpFoot(lf.from, lFoot, smooth(lf.t), (lf.from.N + lFoot.N):normalized(), sin(pi * lf.t) * 0.05)
  end
  lf.last = lFoot
  -- the foot-operated parking brake: over to its pedal, pushed, back (set or let off - the same press)
  local fp = state.hbFootPress
  -- (pose mode, the parking brake pedal picked: held on it)
  if poseEditAct and poseEditAct() == 'pbrake' and TL.parkingbrake then
    fp = { t = HB_FOOT_IN, on = true, pose = true }
    state.hbFootPress = fp
  end
  if fp and TL.parkingbrake then
    if not fp.pose then fp.t = fp.t + dt end
    local tIn, tHold, tOut = HB_FOOT_IN, HB_FOOT_HOLD, HB_FOOT_OUT
    local w = (fp.t < tIn) and smooth(fp.t / tIn) or ((fp.t < tIn + tHold) and 1 or 1 - smooth((fp.t - tIn - tHold) / tOut))
    local push = (fp.t >= tIn * 0.8 and fp.t < tIn + tHold) and HB_FOOT_PUSH or 0
    local tg = TL.parkingbrake
    if fp.pose then push = 0 end
    local aP, fP = withState(adjL, 'pbrake')
    local pb = footOnSurface(vec3, LL, tg.pad - tg.N * push + vec3(0, -fP, 0), tg.N, cfg.soleGap, 0, 1, aP)
    local lift = sin(pi * clampN(w, 0, 1)) * 0.07
    lFoot = lerpFoot(lFoot, pb, w, (lFoot.N + pb.N):normalized(), lift)
    spL = spL + (stP('pbrake') - spL) * clampN(w, 0, 1)
    lName = lName .. ' -> parking brake pedal'
    if fp.pose and not (poseEditAct and poseEditAct() == 'pbrake') then state.hbFootPress = nil
    elseif fp.t >= tIn + tHold + tOut then state.hbFootPress = nil end
  elseif fp then state.hbFootPress = nil end
  state.fsPitch = natural and { L = spL, R = spR } or nil
  local gname = (gt ~= '' and gt:gsub('Gearbox', '') or 'gearbox not detected')
  return lFoot, rFoot, gname .. ': L ' .. lName .. ', R ' .. rf.cur .. (rf.ht > 0.5 and ' (heel-toe)' or '')
end

-- signed angle from a to b around axis k (radians)
function signedAngle(a, b, k)
  return atan2((a:cross(b)):dot(k), a:dot(b))
end

-- pivot a foot pose around its ball by angle e (radians) about the foot's lateral axis
function repitch(foot, e)
  if e == 0 then return foot end
  local k = unit(foot.fy)
  local b = foot.ball
  local fx = rotAround(foot.fx, k, e)
  return { ankle = b + rotAround(foot.ankle - b, k, e), ball = b, fx = fx, fy = foot.fy, fz = fx:cross(foot.fy), N = foot.N, d = foot.d }
end

-- natural ankle: keep the ball where it is, pivot the foot until the shin-to-foot angle
-- matches AC's relaxed seated pose (+ the user's extra angle), re-solving the leg each step
function wrapPi(a)
  a = (a + pi) % (2 * pi) - pi
  return a
end
lastE = {}
function solveLegNatural(H, foot, Ld, sideSign, kneeOut, kneeBend, extraDeg)
  if cfg.footFlatOnPedal then return solveLeg(vec3, H, foot, Ld, sideSign, kneeOut, kneeBend) end
  local target = signedAngle(v3(Ld.ankle) - v3(Ld.knee), v3(Ld.fx), v3(Ld.fy)) + rad(extraDeg or 0)
  local function residual(e)
    local lg = solveLeg(vec3, H, repitch(foot, e), Ld, sideSign, kneeOut, kneeBend)
    return wrapPi(signedAngle(unit(lg.ankle - lg.knee), lg.fx, unit(lg.fy)) - target), lg
  end
  -- full pitch range: start from the best of a few guesses (incl. last frame's answer)
  local x = rad(extraDeg or 0)
  local e, r, lg
  for _, g in ipairs({ lastE[sideSign] or 0, 0, x, -x, x * 0.5, -x * 0.5 }) do
    local rg, lgg = residual(g)
    if not r or abs(rg) < abs(r) then e, r, lg = g, rg, lgg end
  end
  for _ = 1, 8 do
    if abs(r) < rad(0.3) then break end
    local r2 = residual(e + 0.03)
    local slope = wrapPi(r2 - r) / 0.03
    if abs(slope) < 1e-4 then break end
    local step = clampN(-r / slope, -0.6, 0.6)
    local e2 = clampN(e + step, -pi, pi)
    local rn, lgn = residual(e2)
    if abs(rn) < abs(r) then e, r, lg = e2, rn, lgn else
      e2 = clampN(e + step * 0.5, -pi, pi); rn, lgn = residual(e2)
      if abs(rn) < abs(r) then e, r, lg = e2, rn, lgn else break end
    end
  end
  lastE[sideSign] = e
  return lg
end

function buildLegs(anim, wf, bodyOff, pedals, dt)
  if not (anim and anim.legs and anim.legs.L and anim.legs.R) then return nil end
  local wc = wf.wc
  local hipOff = vec3(cfg.hipSide, -cfg.hipFwd, cfg.hipUp)
  -- (handlebars: his feet flat on the floor in front of the seat - 36_handlebar)
  local barF
  if ((barOn and barOn()) or state.passenger) and barFeet then
    local okF, r = pcall(barFeet, anim, wc, bodyOff, hipOff)
    if okF then barF = r else log('W', logTag, 'Handlebar feet failed: ' .. tostring(r)) end
  end
  local lFoot, rFoot, mode
  if barF then lFoot, rFoot, mode = barF[1], barF[2], barF.why
  else lFoot, rFoot, mode = updateFeet(anim, wc, pedals, dt) end
  state.feetStatus = mode
  local co = state.crashOut
  if co and co.feet then
    local function lift(ft, o) return { ankle = ft.ankle + o, ball = ft.ball + o, fx = ft.fx, fy = ft.fy, fz = ft.fz, N = ft.N, d = ft.d } end
    lFoot, rFoot = lift(lFoot, co.feet[1]), lift(rFoot, co.feet[2])
    state.feetStatus = 'crash: feet off the pedals'
  end
  -- (the outside knee braced in a corner - updateGForce)
  local dk = (not state.crash) and state.dynKnee or nil
  local dkL, dkR = dk and dk.L or 0, dk and dk.R or 0
  -- the torso (chest + hips) is one rigid body; the feet stay on the pedals, the knees re-bend
  local X = torsoXform(anim, wc, bodyOff, cfg)
  local body = torsoFrames(X, wc, bodyOff)
  if barF then
    -- (flat on the floor: the foot as placed, not turned on its ball to a pedal's ankle angle)
    return {
      solveLeg(vec3, X.PL(wc + v3(anim.legs.L.hip) + bodyOff) + hipOff, lFoot, anim.legs.L, 1, cfg.kneeOutL + dkL, cfg.kneeBendL),
      solveLeg(vec3, X.PL(wc + v3(anim.legs.R.hip) + bodyOff) + hipOff, rFoot, anim.legs.R, -1, cfg.kneeOutR + dkR, cfg.kneeBendR),
    }, body
  end
  local legs = {
    solveLegNatural(X.PL(wc + v3(anim.legs.L.hip) + bodyOff) + hipOff, lFoot, anim.legs.L, 1, cfg.kneeOutL + dkL, cfg.kneeBendL, cfg.ankleAngleL - cfg.footPitchL - (state.fsPitch and state.fsPitch.L or 0)),
    solveLegNatural(X.PL(wc + v3(anim.legs.R.hip) + bodyOff) + hipOff, rFoot, anim.legs.R, -1, cfg.kneeOutR + dkR, cfg.kneeBendR, cfg.ankleAngleR - cfg.footPitchR - (state.fsPitch and state.fsPitch.R or 0)),
  }
  return legs, body
end

-- helmet frame: rides on the torso, turned by yaw (deg, + = looking to the car's left) and
-- pitched by cfg.helmetPitch (+ = chin down) around the top of the neck
function buildHead(anim, wf, bodyOff, yawDeg)
  if not (anim and anim.head and anim.head.pivot) then return nil end
  local X = torsoXform(anim, wf.wc, bodyOff, cfg)
  local o = X.P(wf.wc + v3(anim.head.pivot) + bodyOff) + vec3(cfg.helmetSide, -cfg.helmetFwd, cfg.helmetUp)
  if state.crash and (state.crashHeadDrop or 0) > 0 then o = o - X.R(vec3(0, 0, 1)) * state.crashHeadDrop end   -- squashed under the roof
  local yaw, pitch = rad(yawDeg or 0), rad(cfg.helmetPitch or 0)
  -- keep the head level while the body leans for a control / with g-forces (eyes on the road)
  local lvl = 1 - ((state.crashOut and state.crashOut.w) or 0)        -- in a crash the head goes with the body
  local cRec, cLean = rad(dynTorso.recline or 0) * lvl, -rad(dynTorso.lean or 0) * lvl
  local function H(v)
    v = rotAround(rotAround(v, vec3(1, 0, 0), pitch), vec3(0, 0, 1), yaw)
    v = rotAround(rotAround(v, vec3(0, 1, 0), cLean), vec3(1, 0, 0), cRec)
    return X.R(v)
  end
  return { o = o, x = H(vec3(1, 0, 0)), y = H(vec3(0, 1, 0)), z = H(vec3(0, 0, 1)) }
end

-- Reads the steering-wheel prop's live transform. Returns a wheel frame in car-local
-- coordinates plus the wheel's measured rotation in degrees (+ = counter-clockwise
-- as seen by the driver = left), or nil if unavailable.
WHEEL_CENTRE_IN = 0.02                  -- (the steering input this near centre ...)
WHEEL_CENTRE_STILL = 0.15               -- (... and not changing this long (s): the wheel's straight ahead taken)
WHEEL_LOG_MAX = 30
WHEEL_STATS = { logged = 0, inMax = 0, angMax = 0 }
function detectWheel(veh, vpos, ref, L, B, U, rawSteer)
  local list = state.steerProps
  if not list or #list == 0 then return nil end                     -- (the one way the wheel's found: the car's own steering wheel prop)
  local function loc(v) return vec3(v:dot(L), v:dot(B), v:dot(U)) end
  local function sample(sp)
    local p = veh:getProp(sp.pid)
    if not p then return nil end
    local m = p:getLiveTransformWorld()
    local c3 = m:getColumn(3)
    local q = quat(m:toQuatF())
    return loc(vec3(c3.x, c3.y, c3.z) + vpos - ref), loc(q * sp.axis), loc(q * sp.perp)
  end
  local camRef = state.camLocal
  if not state.propIdx or not list[state.propIdx] then
    -- pick the steering prop closest to where the manual calibration says the wheel is
    -- (no driver position yet: the one most to the front-left... just the first)
    local guess = camRef and wheelFrame(vec3, camRef, cfg).wc
    local best, bestD = 1, math.huge
    local top = list[1].score or 1                                  -- (the likeliest kind of prop only - 03_vehicle sorted them)
    for i, sp in ipairs(list) do
      local okS, pos = pcall(sample, sp)
      if okS and pos and guess and (sp.score or 1) >= top then
        local d = (pos - guess):length()
        if d < bestD then best, bestD = i, d end
      end
    end
    state.propIdx, state.wRef = best, nil
  end
  local sp = list[state.propIdx]
  local okS, wc, n, perp = pcall(sample, sp)
  if not okS or not wc then state.propStatus = 'unreadable'; return nil end
  local ax0 = n:normalized()                                 -- (the spin axis as the wheel's own: its measure's way round)
  n = ax0
  camRef = camRef or (wc + vec3(0, 0.6, 0.3))                -- driver sits behind the wheel
  if n:dot(camRef - wc) < 0 then n = n * -1 end              -- axis points at the driver
  state.propStatus = sp.mesh
  -- this wheel measured (32_wheelmeasure: once, from its own model) and your fine fit for it
  local wm = wheelMeasureOf and wheelMeasureOf(sp, state.vehDir)
  local fit = wheelFitOf and wheelFitOf(sp.mesh) or { r = 0, d = 0 }
  state.wheelMesh, state.wheelMeasured = sp.mesh, wm
  local q = quat(veh:getProp(sp.pid):getLiveTransformWorld():toQuatF())
  local function locq(v) local w = q * v; return vec3(w:dot(L), w:dot(B), w:dot(U)) end
  local rimC, R, e1, e2, rows
  if wm then
    rimC = wc + ax0 * wm.depth + n * fit.d                   -- (the rim's own middle: along the column from the pivot)
    R = wm.R + fit.r
    local e1l = vec3(wm.e1[1], wm.e1[2], wm.e1[3])
    local axl = vec3(wm.axis[1], wm.axis[2], wm.axis[3])
    e1, e2 = locq(e1l), locq(axl:cross(e1l))
    rows = wm.rows
  else
    rimC = wc + n * (cfg.rimOffset + fit.d)
    R = cfg.wheelRadius + fit.r
  end

  -- measured wheel rotation, unwrapped, zeroed whenever the steering input is centred
  perp = perp - n * perp:dot(n)
  local angle
  if perp:length() > 1e-6 then
    perp = perp:normalized()
    -- (straight ahead: taken ONCE - the first time the steering's centred and holding still after the car's
    -- set up / reset - and kept. The wheel's turn is measured against that one straight ahead from then on)
    local dtW = state.wDt or 0.016
    if abs(rawSteer) < WHEEL_CENTRE_IN and abs(rawSteer - (state.wPrevIn or rawSteer)) < 1e-4 then
      state.wStillT = (state.wStillT or 0) + dtW
    else
      state.wStillT = 0
    end
    state.wPrevIn = rawSteer
    if not state.wRef and state.wStillT >= WHEEL_CENTRE_STILL then
      state.wRef, state.wPrevRaw, state.wAngle = perp, 0, 0
      -- (the wheel's own "up", taken then in the wheel's own frame and carried with it from then on - the column
      -- tilting, the cab rocking on its own - instead of the car's up every frame, which shook the grips)
      local nW = q * sp.axis
      state.wUpLocal = q:inversed() * (U - nW * U:dot(nW))
      if WHEEL_STATS.logged < WHEEL_LOG_MAX then
        WHEEL_STATS.logged = WHEEL_STATS.logged + 1
        log('I', logTag, string.format('Steering wheel: straight ahead taken (%s, steering input %.3f) - kept till the car is reset', tostring(sp.mesh), rawSteer))
      end
    end
    if state.wRef then
      local raw = math.deg(atan2(n:dot(state.wRef:cross(perp)), state.wRef:dot(perp)))
      local d = raw - state.wPrevRaw
      if d > 180 then d = d - 360 elseif d < -180 then d = d + 360 end
      state.wAngle, state.wPrevRaw = state.wAngle + d, raw
      angle = state.wAngle
      WHEEL_STATS.inMax = math.max(WHEEL_STATS.inMax, abs(rawSteer))
      WHEEL_STATS.angMax = math.max(WHEEL_STATS.angMax, abs(state.wAngle))
    end
  end
  -- the wheel's up: its own, turned back by how far it's turned now (else, till straight ahead's taken: the car's)
  local u
  if state.wUpLocal and angle then
    u = rotAround(locq(state.wUpLocal), n, -math.rad(angle))
  else
    u = vec3(0, 0, 1)
  end
  u = u - n * u:dot(n)
  if u:length() < 1e-3 then local f = vec3(0, -1, 0); u = f - n * f:dot(n) end
  u = u:normalized()
  local l = n:cross(u)
  return { wc = rimC, n = n, u = u, l = l, R = R, rows = rows, e1 = e1, e2 = e2, Rfit = fit.r, tube = wm and wm.tube or nil }, angle
end

-- Driver-camera look-ahead, replicated from core/cameraModes/driver.lua ("rock on a string"
-- on the car's velocity): the angle the driver camera turns toward where the car is
-- actually going, e.g. into a slide while counter-steering. Computed here every frame so the
-- helmet can follow it even while you watch from another camera.
-- Returns degrees, + = looking toward the car's left.
function lookAheadSetting(name, dflt)
  local okS, v = pcall(function() return settings.getValue(name) end)
  v = okS and tonumber(v) or nil
  return v and v / 100 or dflt
end
function updateLook(veh, L, B, U, dt)
  local lk = state.look
  if not lk then lk = { rock = vec3(0, 0, 0), fwd = 0, yaw = 0, out = 0 }; state.look = lk end
  dt = clampN(dt or 0.016, 0, 0.1)
  if dt <= 0 then return lk.out end
  local okV, vel = pcall(function() return vec3(veh:getVelocity()) end)
  if not okV or not vel then vel = vec3(0, 0, 0) end
  local angleSet = lookAheadSetting('cameraDriverLookAheadAngle', 0.5)
  if angleSet <= 0 then angleSet = 0.5 end                -- game look-ahead off: still let the helmet turn
  local smooth = max(lookAheadSetting('cameraDriverLookAheadSmoothness', 0.5), 0.01)
  local rock = lk.rock - vel * dt
  local proj = rock - U * rock:dot(U)
  local rl = rock:length()
  local cap = min(rl, smooth)
  if proj:length() > 1e-9 then proj = proj * (cap / proj:length()) end
  if (rock - proj):length() < 0.1 then rock = proj
  elseif rl > 1e-9 then rock = rock * (cap / rl) end
  local speed = vel:length()
  local vdir = speed > 1e-6 and vel * (1 / speed) or vec3(0, 0, 0)
  lk.fwd = lk.fwd + (-speed * vdir:dot(B) - lk.fwd) * clampN(dt * (1.5 - smooth), 0, 1)
  local nRock = B * (1 - rock:length() / smooth) + rock
  if nRock:length() > 1e-9 then nRock = nRock * (1 / nRock:length()) else nRock = B end
  local look = nRock * -1                                  -- toward where the car is going
  local yaw = atan2(look:dot(L), look:dot(B * -1))
  lk.rock = rock * ((1 - dt * 0.1) * clampN(lk.fwd / 20, 0, 1))
  yaw = clampN(yaw, -1.1, 1.1) * angleSet * clampN(lk.fwd / 15, 0, 1)
  local target = math.deg(yaw) * (cfg.helmetLookGain or 1)
  local k = (cfg.helmetLookSmooth or 0) > 0.001 and min(1, dt / cfg.helmetLookSmooth) or 1
  lk.out = lk.out + (target - lk.out) * k
  return lk.out
end
M._updateLook = updateLook

-- Felt g-forces (specific force: acceleration minus gravity, in the car's frame) drive a
-- spring-damper on the body: lean against the turn, forward when braking, back when
-- accelerating, his hips dropping into the seat over bumps and compressions (his knees fold with it - the feet stay
-- on the pedals), a quicker shake on rough ground, the outside knee braced out in a corner. Off the ground (the car
-- in the air - no felt g): he floats up off the seat - a few cm belted, more without - and, the car pitching nose up
-- / down under him, his body tips the other way; landing slams him down into the seat and forward, and he springs
-- back. How much of each: the app's strengths (gSidePct, gFwdPct, gBouncePct, gAirPct - 100 % as it was, 0 none,
-- 200 % twice that) and seatBelt.
-- Returns recline (deg, - = forward), lean (deg, + = left), dz (m), dy (m, + = back). Also state.dynKnee { L, R } (deg out)
G_AIR_G = 0.35                           -- felt less than this many g ...
G_AIR_T = 0.08                           -- ... this long (s): in the air
G_FLOAT_BELT, G_FLOAT_LOOSE = 0.04, 0.14 -- floated up off the seat in the air (m): belted / not
G_AIR_TIP_BELT, G_AIR_TIP_LOOSE = 10, 22 -- tipped at most (deg) as the car pitches under him in the air
G_LAND_G = 1.6                           -- landed: felt more than this many g just after being in the air
G_SHAKE = 0.012                          -- rough ground: his hips shaken this much (m) per g of quick up / down
G_SHAKE_MAX = 0.025
G_KNEE = 0.6                             -- the outside knee braced out this many deg per deg of lean
local function pctOf(k) return clampN((tonumber(cfg[k]) or 100) / 100, 0, 3) end
function updateGForce(veh, L, B, U, dt)
  local G = state.gf
  if not G then G = { a = vec3(0, 0, 0), x = { 0, 0, 0, 0 }, v = { 0, 0, 0, 0 }, lp = 0, airT = 0, tip = 0 }; state.gf = G end
  G.x[4], G.v[4] = G.x[4] or 0, G.v[4] or 0
  dt = clampN(dt or 0.016, 0, 0.1)
  local kSide, kFwd, kBounce, kAir = pctOf('gSidePct'), pctOf('gFwdPct'), pctOf('gBouncePct'), pctOf('gAirPct')
  local belt = cfg.seatBelt ~= false
  -- felt acceleration, measured on the vehicle side at physics rate and already smoothed (each car's own - AI cars too)
  local f = (ACC_W and ACC_W[state.vid]) or (state.accW and state.accW[state.vid])
  local fT = (ACC_T and ACC_T[state.vid]) or state.accT or -99
  local T = testActive('sway')
  local felt = 1
  if T then
    -- test: corner left / right, then brake / accelerate
    local t = T.t
    local fake = t < 2 and vec3(0.9 * sin(pi * t), 0, 0) or vec3(0, 0.8 * sin(pi * (t - 2)), 0)
    G.a = G.a + (fake - G.a) * min(1, dt / 0.05)
  elseif f and state.time - fT < 1 then
    local fl = vec3(f:dot(L), f:dot(B), f:dot(U) - 9.81) * (1 / 9.81)   -- car frame, in g, minus resting 1 g
    G.a = G.a + (fl - G.a) * min(1, dt / 0.05)                          -- ease between updates
    felt = f:length() / 9.81
  else
    G.a = G.a * (1 - min(1, dt * 3))                                    -- no data: settle
  end
  -- IN THE AIR: no felt g for a moment
  local wasAir = (G.airT or 0) > G_AIR_T
  G.airT = (felt < G_AIR_G) and ((G.airT or 0) + dt) or 0
  local air = G.airT > G_AIR_T
  -- (the car pitching under him: nose up +, rad/s - from its own up turning toward its back)
  local pitchRate = 0
  if G.prevU and dt > 1e-4 then pitchRate = (U - G.prevU):dot(B) / dt end
  G.prevU = U
  local tipMax = (belt and G_AIR_TIP_BELT or G_AIR_TIP_LOOSE) * kAir
  if air then
    G.tip = clampN((G.tip or 0) - math.deg(pitchRate) * dt, -tipMax, tipMax)   -- (nose up: his body tips forward against the seat)
  else
    G.tip = (G.tip or 0) * (1 - min(1, dt * 4))
  end
  -- landing: slammed down into the seat and forward, then back up
  if wasAir and not air and felt > G_LAND_G then
    local hard = clampN(felt - 1, 0, 4) * kBounce * (belt and 1 or 1.5)
    G.v[3] = G.v[3] - 0.35 * hard
    G.v[1] = G.v[1] - 18 * hard * kFwd
  end
  local gm = (cfg.gMax or 20) * (belt and 1 or 1.5)
  local gain = 1
  local C = state.crash
  if C and not C.recover then
    gm, gain = max(gm, cfg.crashSideMax or 30, cfg.crashFwd or 12), cfg.crashBody or 1.5   -- crash: thrown harder, seatbelt stops it
    if C.test then G.a = G.a - C.test.a * (1 / 9.81) * min(1, dt / 0.05) end
  end
  local upMax = 0.08 * max(kBounce, 0.01) * (belt and 1 or 1.4)
  local float = (belt and G_FLOAT_BELT or G_FLOAT_LOOSE) * kAir
  local tgt = {
    clampN(-(cfg.gFwd or 7) * kFwd * G.a.y * gain + (G.tip or 0), -gm, gm),     -- braking (force toward the rear) -> lean forward
    clampN(-(cfg.gSide or 9) * kSide * G.a.x * gain, -gm, gm),                  -- turning left (force to the left) -> body goes right
    air and float or clampN(-(cfg.gUp or 0.03) * kBounce * G.a.z, -upMax, upMax),
    0,
  }
  local w = 2 * pi * (cfg.gFreq or 2.2)
  local z = cfg.gDamping or 0.55
  for i = 1, 4 do
    local wi = (i == 3 and air) and w * 0.6 or w                        -- (floating up: slower)
    local acc = wi * wi * (tgt[i] - G.x[i]) - 2 * z * wi * G.v[i]
    G.v[i] = G.v[i] + acc * dt
    G.x[i] = G.x[i] + G.v[i] * dt
  end
  if C and not C.recover then
    -- the seatbelt is a hard stop: only a little forward, hardly back (the seat), more sideways (no belt: much further)
    local fl = belt and -(cfg.crashFwd or 12) or -(cfg.crashFwd or 12) * 2.2
    local lim = { { fl, 3 }, { -(cfg.crashSideMax or 30), cfg.crashSideMax or 30 } }
    for i = 1, 2 do
      if G.x[i] < lim[i][1] or G.x[i] > lim[i][2] then G.x[i] = clampN(G.x[i], lim[i][1], lim[i][2]); G.v[i] = 0 end
    end
  end
  -- rough ground: the quick part of the up / down, straight on to his hips (not through the slow spring)
  G.lp = (G.lp or 0) + (G.a.z - (G.lp or 0)) * min(1, dt * 4)
  local shake = air and 0 or clampN((G.a.z - G.lp) * G_SHAKE * kBounce, -G_SHAKE_MAX * kBounce, G_SHAKE_MAX * kBounce)
  -- the outside knee braced out in a corner (body thrown right: the right knee out against it)
  local lean = G.x[2]
  state.dynKnee = { L = max(0, lean) * G_KNEE * kSide, R = max(0, -lean) * G_KNEE * kSide }
  return G.x[1], G.x[2], G.x[3] + shake, G.x[4]
end
M._updateGForce = updateGForce

-- THE GRIP'S FIT ON A MEASURED HANDLE: hbGrip* (and hbPull*) are from the handle now. A fit saved before (from the
-- guessed spot) carried over - the hand stays where you put it; the old built-in default and nothing set: on the handle
HB_GRIP_MIN, HB_GRIP_MAX = 0.04, 0.6     -- (a measured handle this far from the lever's pivot (m) is believed)
OLD_HB_FIT = { side = -0.044, fwd = 0.202, up = 0.004 }
function hbFit(v, s, f, u, isGrip)
  local hp = state.hbProp
  if not (hp and hp.corr) then return v end
  s, f, u = s or 0, f or 0, u or 0
  if math.abs(s) + math.abs(f) + math.abs(u) < 1e-6 then return v end
  local O = OLD_HB_FIT
  if isGrip and math.abs(s - O.side) < 1e-4 and math.abs(f - O.fwd) < 1e-4 and math.abs(u - O.up) < 1e-4 then return vec3(0, 0, 0) end
  return v + hp.corr
end
-- where the hand grips the handbrake lever, car-local. Follows the lever prop as it moves.
-- (the lever geometry is fixed: the grip offset sliders are what moves the hand)
HB_LEVER_LEN, HB_PULLUP_ANGLE, HB_DRIFT_ANGLE, HB_GUESS_SWING = 0.18, 15, 80, 30
handbrakeGripImpl = function(veh, vpos, ref, L, B, U, wf, hbIn, atRest, liveOk)
  local function loc(v) return vec3(v:dot(L), v:dot(B), v:dot(U)) end
  local extra = vec3(cfg.hbGripSide, -cfg.hbGripFwd, cfg.hbGripUp)
  hbIn = hbIn or 0
  -- pick (once) the lever: the candidate that swings the most, near the driver
  hbPickLever(veh, vpos, ref, L, B, U)
  local hp = state.hbProp
  local typ = cfg.hbLeverType
  if typ ~= 'pullup' and typ ~= 'drift' then typ = (hp and hp.drift) and 'drift' or 'pullup' end
  state.hbType = typ
  -- direction from the pivot to the grip with the lever at rest (car-local)
  local restAng = (typ == 'drift') and HB_DRIFT_ANGLE or HB_PULLUP_ANGLE
  local ra = rad(restAng)
  local restDir = vec3(0, cos(ra), sin(ra))        -- from the pivot: back toward the driver, tilted up by restAng
  local len = (hp and hp.knob) and 0 or HB_LEVER_LEN
  if hp then
    local m = veh:getProp(hp.pid):getLiveTransformWorld()
    local c3 = m:getColumn(3)
    local q = quat(m:toQuatF())
    local piv = loc(vec3(c3.x, c3.y, c3.z) + vpos - ref)
    -- capture the grip in the lever's own frame while it is at rest, so it then rides the
    -- lever through its whole swing
    -- (at rest: as shown and as the game has it - atRest, from 08_frame. Captured with the lever already up, the
    -- grip sat off it and never moved with it)
    local rest = (atRest == nil) and hbIn < 0.02 or atRest == true
    if not hp.armLocal or rest or hp.len ~= len or hp.typ ~= typ or hp.ang ~= restAng then
      if rest or not hp.armLocal or hp.len ~= len or hp.typ ~= typ or hp.ang ~= restAng then
        local dW = restDir * len
        hp.armLocal = q:conjugated() * (L * dW.x + B * dW.y + U * dW.z)
        if hp.gripLocal then
          -- (the measured handle; and how far that is from where the hand went before - a fit saved then kept where it was)
          hp.armLocal = hp.gripLocal
          if not hp.corr then hp.corr = dW - loc(q * hp.gripLocal) end
        end
        hp.len, hp.typ, hp.ang, hp.capT = len, typ, restAng, state.time
        -- (and where it points and turns about, in the car's frame: the swing worked out from these - below)
        hp.armRestL = loc(q * hp.armLocal)
        hp.axL = hp.axis and loc(q * hp.axis) or nil
      end
    end
    extra = hbFit(extra, cfg.hbGripSide, cfg.hbGripFwd, cfg.hbGripUp, true)
    local arm = loc(q * hp.armLocal)
    -- THE LEVER'S SWING, worked out: from where it rests, turned about its axis by what its value turns it (its own
    -- rotation, multiplier, limits, offset). The game's own live transform of it follows the lever as the game has
    -- it, not as it's shown held for the hand - read as it was, the hand went the wrong way / jumped. That live
    -- transform is only used to learn which way the lever turns: once the lever as shown and as the game has it
    -- agree, well up (liveOk), the turn nearer to it is the one
    if hp.armRestL and hp.axL and hp.axL:length() > 1e-6 and hp.deg and hp.deg > 1 then
      local function fac(v) local x = v * (hp.mult or 1); if hp.lo then x = max(x, hp.lo) end; if hp.hi then x = min(x, hp.hi) end; return x + (hp.off or 0) end
      local ang = rad(hp.deg * (fac(hbIn) - fac(0)))
      local ax = hp.axL:normalized()
      if abs(ang) < 1e-5 then arm = hp.armRestL
      else
        local a1, a2 = rotAround(hp.armRestL, ax, ang), rotAround(hp.armRestL, ax, -ang)
        -- (learnt once, and only when it's plainly one of the two - well up, the game's transform clearly nearer one)
        -- (kept checked, not only the first time: learnt wrong once - the BX's - the hand went down as the lever came up)
        if liveOk and abs(ang) > rad(10) then
          local live = loc(q * hp.armLocal)
          local d1, d2 = (live - a1):length(), (live - a2):length()
          local sg = (abs(d1 - d2) > 0.4 * (a1 - a2):length()) and ((d1 < d2) and 1 or -1) or nil
          if sg and HB_LOG then log('I', logTag, string.format('Handbrake: the lever %s turns %s (learnt from the game)', tostring(hp.mesh), sg > 0 and 'one way' or 'the other way')) end
          if sg then hp.sign = sg end
        end
        -- (not learnt yet: the way that lifts the handle (a pull-up) / brings the top back toward him (a drift lever))
        local sg = hp.sign or ((typ == 'drift') and ((a1.y >= a2.y) and 1 or -1) or ((a1.z >= a2.z) and 1 or -1))
        arm = (sg > 0) and a1 or a2
      end
    end
    -- (the lever at rest and fully pulled, worked out - for the posed pull below and to start its pose from)
    state.hbArmRest, state.hbArmFull, state.hbT = hp.armRestL or arm, nil, clampN(hbIn, 0, 1)
    if hp.armRestL and hp.axL and hp.axL:length() > 1e-6 and hp.deg and hp.deg > 1 then
      local function fac(v) local x = v * (hp.mult or 1); if hp.lo then x = max(x, hp.lo) end; if hp.hi then x = min(x, hp.hi) end; return x + (hp.off or 0) end
      local span = fac(1) - fac(0)
      local ax = hp.axL:normalized()
      local angF = rad(hp.deg * span)
      local f1, f2 = rotAround(hp.armRestL, ax, angF), rotAround(hp.armRestL, ax, -angF)
      local sg = hp.sign or ((typ == 'drift') and ((f1.y >= f2.y) and 1 or -1) or ((f1.z >= f2.z) and 1 or -1))
      state.hbArmFull = (sg > 0) and f1 or f2
      if abs(span) > 1e-6 then state.hbT = clampN((fac(hbIn) - fac(0)) / span, 0, 1) end
    end
    local posed = hbPosedGrip(piv, extra)
    if posed then return posed, typ end
    state.hbGuide = { piv = piv, grip = piv + arm + extra }
    return piv + arm + extra, typ
  end
  -- no lever prop: a guessed lever beside/behind the shift knob that swings like the real ones
  local mx = isMirrored() and -1 or 1
  local piv = state.knobLocal and (state.knobLocal + vec3(0, 0.10, -0.12))
              or (wf.wc + vec3(-0.30 * mx, 0.35, -0.38))
  local a = rad(HB_GUESS_SWING) * hbIn
  -- pull-up: handle (pointing back) rises; drift: top (pointing up) swings back toward the driver
  local d = rotAround(restDir, vec3(1, 0, 0), (typ == 'drift') and -a or a)
  state.hbArmRest, state.hbT = restDir * HB_LEVER_LEN, clampN(hbIn, 0, 1)
  state.hbArmFull = rotAround(restDir, vec3(1, 0, 0), (typ == 'drift') and -rad(HB_GUESS_SWING) or rad(HB_GUESS_SWING)) * HB_LEVER_LEN
  local posed = hbPosedGrip(piv, extra)
  if posed then return posed, typ end
  state.hbGuide = { piv = piv, grip = piv + d * HB_LEVER_LEN + extra }
  return piv + d * HB_LEVER_LEN + extra, typ
end

-- THE POSED PULL (hbPullSet): the hand from its rest pose (the lever at rest + the rest grip offset) to its pulled
-- pose (the same + the pulled offset) round the lever's pivot - the angle between them turned through and the
-- distance from the pivot eased between, by how far the lever is pulled (state.hbT). Both ends yours: no guessing
-- which way the lever turns
function hbArc(v0, v1, t)
  local l0, l1 = v0:length(), v1:length()
  local straight = v0 + (v1 - v0) * t
  if l0 < 1e-4 or l1 < 1e-4 then return straight end
  local u0, u1 = v0 * (1 / l0), v1 * (1 / l1)
  local c = clampN(u0:dot(u1), -1, 1)
  local ang = math.acos(c)
  if ang < 1e-3 then return straight end
  local n = u0:cross(u1)
  if n:length() < 1e-6 then return straight end
  return rotAround(u0, n:normalized(), ang * t) * (l0 + (l1 - l0) * t)
end
function hbPosedGrip(piv, extra)
  if not (cfg.hbPullSet and state.hbArmRest) then return nil end
  local extraP = hbFit(vec3(cfg.hbPullSide or 0, -(cfg.hbPullFwd or 0), cfg.hbPullUp or 0), cfg.hbPullSide, cfg.hbPullFwd, cfg.hbPullUp, false)
  local g = piv + hbArc(state.hbArmRest + extra, state.hbArmRest + extraP, state.hbT or 0)
  state.hbGuide = { piv = piv, grip = g }
  return g
end
-- the pulled pose started from the lever's swing as worked out (the pose studio, the first time it's picked):
-- from there you put the hand where it should be
function hbPullInit()
  local d = (state.hbArmFull and state.hbArmRest) and (state.hbArmFull - state.hbArmRest) or vec3(0, 0, 0)
  cfg.hbPullSide, cfg.hbPullFwd, cfg.hbPullUp = (cfg.hbGripSide or 0) + d.x, (cfg.hbGripFwd or 0) - d.y, (cfg.hbGripUp or 0) + d.z
  cfg.hbPullWristRoll, cfg.hbPullWristPitch, cfg.hbPullWristYaw = cfg.hbWristRoll, cfg.hbWristPitch, cfg.hbWristYaw
  cfg.hbPullSet = true
end
handbrakeGrip = function(...) return handbrakeGripImpl(...) end

-- A LEVER'S OWN BUILT-IN FIT (driverArms_data/leverFits.json, by the lever's model): the hand on it as it was posed
-- for that lever - put in as this car's settings when the lever's picked, each only where the setting is still the
-- built-in one (a fit of yours is kept), and counted as saved (no "unsaved changes" for it). Reset puts back the
-- built-in values as ever
LEVER_FITS_FILE = DATA_DIR .. 'leverFits.json'
local leverFitsD = nil
function leverFitApply(mesh)
  if state.isAI then return false end                              -- (your driver's settings only)
  if leverFitsD == nil then
    local okR, d = pcall(jsonReadFile, LEVER_FITS_FILE)
    leverFitsD = (okR and type(d) == 'table') and d or false
  end
  local F = leverFitsD and leverFitsD[tostring(mesh)]
  if type(F) ~= 'table' then return false end
  local S = state.cfgSaved
  for k, v in pairs(F.values or {}) do
    local d = DEFAULTS[k]
    if type(d) == 'number' and math.abs((tonumber(cfg[k]) or d) - d) < 1e-6 then
      cfg[k] = v
      if S and math.abs((tonumber(S[k]) or d) - d) < 1e-6 then S[k] = v end
    end
  end
  -- (the hand's own fit on the lever - pose mode's hand joint: only if none of its 'hb' fit is set)
  if type(F.hand) == 'table' and hpTable and hpSet then
    local any = false
    for k in pairs(hpTable()) do if tostring(k):sub(1, 3) == 'hb|' then any = true end end
    if not any then
      for k, v in pairs(F.hand) do hpSet('hp:' .. k, v) end
      if S then S.handPoses = cfg.handPoses end
    end
  end
  return true
end
-- the parking-brake lever prop (once per car): the candidate that swings the most, near the driver
function hbPickLever(veh, vpos, ref, L, B, U)
  if state.hbProp ~= nil or not (state.hbCandidates and #state.hbCandidates > 0) then return state.hbProp end
  local function loc(v) return vec3(v:dot(L), v:dot(B), v:dot(U)) end
  local best, bestS
  for _, c in ipairs(state.hbCandidates) do
    local okS, piv = pcall(function()
      local m = veh:getProp(c.pid):getLiveTransformWorld()
      local c3 = m:getColumn(3)
      return loc(vec3(c3.x, c3.y, c3.z) + vpos - ref)
    end)
    if okS and piv and (piv - state.camLocal):length() < 1.5 then
      local sc = c.score - (piv - state.camLocal):length()
      if not bestS or sc > bestS then best, bestS = c, sc end
    end
  end
  if best then
    state.hbProp = { pid = best.pid, mesh = best.mesh, drift = best.drift, knob = (best.rotMag or 99) < 3, axis = best.axis,
                     deg = best.rotMag, mult = best.mult, lo = best.lo, hi = best.hi, off = best.off }
    -- (its handle, from its own model - 32_wheelmeasure: the hand there, not at a guessed spot up the lever)
    if leverGrips and not state.hbProp.knob then
      local okG, G = pcall(leverGrips, { best.mesh }, state.vehDir)
      local g = okG and G and G[best.mesh]
      if g and g:length() > HB_GRIP_MIN and g:length() < HB_GRIP_MAX then state.hbProp.gripLocal = g end
    end
    state.hbStatus = 'prop ' .. best.mesh .. (state.hbProp.gripLocal and ' (the handle measured)' or '')
    pcall(leverFitApply, best.mesh)
  else
    state.hbProp = false
  end
  return state.hbProp
end

-- A FOOT-OPERATED PARKING BRAKE (the D-Series' and many trucks': a pedal left of the clutch, low by the
-- floor): pressed with the left foot to set it, pressed again to let it off - not a hand lever. Told by the
-- lever prop: a 'pedal' by name, or low down (under the seat's height) and ahead of the driver (by the pedals) -
-- cfg.hbLeverType 'foot' / 'pullup' / 'drift' says so instead. Its pedal is then sampled like the others
-- (05_body samplePedals: pedals.parkingbrake) and the left foot goes to it (updateFeet)
HB_FOOT_BELOW, HB_FOOT_AHEAD, HB_FOOT_INWARD = 0.75, 0.3, 0.2   -- (m: the pivot this far below the eyes, ahead of them, at most this far in toward the middle - a pedal)
HB_FOOT_AFTER = 2.0                      -- (s after the car's set up: a foot parking brake or a lever, told then)
HB_FOOT_PEDAL_IN = 0.05                  -- (m: a pedal at most this far in toward the middle from the car's other pedals)
HB_FOOT_IN, HB_FOOT_HOLD, HB_FOOT_OUT = 0.28, 0.3, 0.32   -- the press: the foot over to it, on it, back (s)
HB_FOOT_PUSH = 0.03                      -- (m: pushed this far into the pedal while on it)
function hbIsFootPedal(veh, vpos, ref, L, B, U)
  local hp = hbPickLever(veh, vpos, ref, L, B, U)
  if not hp then return false end
  local typ = cfg.hbLeverType
  if typ == 'foot' then return true elseif typ == 'pullup' or typ == 'drift' then return false end
  local mn = tostring(hp.mesh):lower()
  if mn:find('pedal') then return true end
  -- (named a hand brake / a lever - the utility buggy's floor lever right of the seat: the hand's, however low)
  if mn:find('hand', 1, true) or mn:find('lever', 1, true) then return false end
  -- (one that barely turns - slid out, a knob, a switch: the hand's. A foot pedal swings on its hinge like the
  -- others. The Barstow's pull handle under the dash, low and on the door side: it slides, the left hand pulls it)
  if hp.knob then return false end
  local okP, piv = pcall(function()
    local m = veh:getProp(hp.pid):getLiveTransformWorld()
    local c3 = m:getColumn(3)
    local d = vec3(c3.x, c3.y, c3.z) + vpos - ref
    return vec3(d:dot(L), d:dot(B), d:dot(U))
  end)
  if not (okP and piv and state.camLocal) then return false end
  -- (beside the car's other pedals - their hinges in the same row, about as high, and out on the door's side of
  -- them, not in toward the middle of the car: a pedal (the D-Series'))
  -- (x times this: + = toward the car's middle - from which side he sits, not the arms' mirroring, which can be forced)
  local inSign = (state.camLocal and state.camLocal.x < 0) and 1 or -1
  for _, fn in ipairs({ 'brake', 'clutch', 'throttle' }) do
    for _, sp in ipairs((state.pedalCandidates and state.pedalCandidates[fn]) or {}) do
      local okQ, pp = pcall(function()
        local m = veh:getProp(sp.pid):getLiveTransformWorld()
        local c3 = m:getColumn(3)
        local d = vec3(c3.x, c3.y, c3.z) + vpos - ref
        return vec3(d:dot(L), d:dot(B), d:dot(U))
      end)
      if okQ and pp and abs(pp.z - piv.z) < 0.2 and abs(pp.y - piv.y) < 0.25 and abs(pp.x - piv.x) < 0.5 and (piv.x - pp.x) * inSign < HB_FOOT_PEDAL_IN then return true end
    end
  end
  -- (low by the floor, ahead by the pedals, and not over toward the middle of the car - a console lever)
  local inward = (piv.x - state.camLocal.x) * inSign                          -- + = toward the car's middle
  return piv.z < state.camLocal.z - HB_FOOT_BELOW and piv.y < state.camLocal.y - HB_FOOT_AHEAD and inward < HB_FOOT_INWARD
end
