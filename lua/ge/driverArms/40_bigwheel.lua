-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 40: PALM ON TOP - a bus's, a T-series truck's big flat wheel turned far at a crawl (parking, a tight
-- corner): one hand flat on top of the rim, going round and round with it, the other resting on the gear lever (the
-- clip's own hold on the knob, as pose mode's) - on his thigh where there's no lever. Otherwise the steering is the clip's
-- as on every car. The hand on top starts where the clip's hand is on the rim the moment it begins, and goes back to
-- the clip's as it ends. For those vehicles only (BW_MODELS):
--   slower than BW_PALM_SPEED_IN and the wheel turned past BW_PALM_IN: on; quicker than BW_PALM_SPEED_OUT or back
--   within BW_PALM_OUT of straight: off - eased over BW_PALM_T either way
--   the hand on top: the one away from the gear lever; its elbow out and down (BW_ELBOW), its shoulder reaching on
--   toward it as it goes far (BW_SH_*)
-- And always on those: his shoulders turned with the steering, into the turn (BW_TWIST_*) - the camera following, as it
-- does his lean
local abs, min, max, sin, cos, rad, deg, sqrt, floor, pi = math.abs, math.min, math.max, math.sin, math.cos, math.rad, math.deg, math.sqrt, math.floor, math.pi
local atan2 = math.atan2 or math.atan
local pairs, ipairs, type, tostring, tonumber, pcall = pairs, ipairs, type, tostring, tonumber, pcall
local math, table, string = math, table, string

BW_MODELS = { us_semi = true, citybus = true }
BW_PALM_SPEED_IN = 17.9     -- palm on top: slower than this (m/s - 40 mph) ...
BW_PALM_IN = 120            -- ... and the wheel turned further than this (deg)
BW_PALM_SPEED_OUT = 20      -- back to the clip's steering: faster than this (m/s - 45 mph) ...
BW_PALM_OUT = 50            -- ... or the wheel back within this of straight (deg)
BW_PALM_T = 0.35            -- the change from one to the other (s)
BW_PALM_OPEN = -0.6         -- the hand on top / on the thigh opened this much from the grip (curlHand: -1 flat)
BW_PALM_UP = 0.03           -- the middle of the palm this far above the rim (m)
BW_THIGH = { along = 0.7, up = 0.075, inn = 0.02 }   -- no gear lever: the other hand this share of the way hip to knee, on top, a little in (m)
BW_ELBOW = { side = 0.6, back = 0.1, down = 1 }     -- where the top hand's elbow points: out to the side and down
BW_SH_FROM = 0.72           -- its shoulder reaching on toward the hand past this share of the arm's length ...
BW_SH_MAX = 0.06            -- ... up to this far at full stretch (m)
BW_TWIST_K = 0.025          -- his shoulders (and the camera) turned with the steering: this much of the wheel's turn (deg per deg) ...
BW_TWIST_MAX = 9            -- ... at most (deg)
BW_TWIST_RATE = 6           -- (eased toward it at this rate (1/s))

local function un(v) local l = v:length(); return l > 1e-9 and v * (1 / l) or nil end
function bwOn()
  return state.model ~= nil and BW_MODELS[state.model] == true and not state.barG and not state.crash
end

---------------------------------------------------------------- the clip's hands, wheel straight (once per clip)
-- each hand's 21 points in the wheel's own frame (along l, u, n from its middle; the fist's middle where the clip has
-- it), turned level as the steering is (02_math levelRot) - and where round the rim its fist is, how far out
local function bwTemplate(anim)
  local T = anim._bwT
  if T ~= nil then return T or nil end
  anim._bwT = false
  if not (anim.steer and anim.frames) then return nil end
  local f = steerFrame(anim, 0)
  local i0 = floor(f); local i1 = min(i0 + 1, anim.frames - 1); local t = f - i0
  local F0, F1 = anim.steer[i0 + 1], anim.steer[i1 + 1]
  if not (F0 and F1) then return nil end
  local lv = levelRot(anim)
  T = {}
  for o, side in ipairs({ 'L', 'R' }) do
    local A, B = F0[side], F1[side]
    if not (A and B and A.hand and B.hand) then return nil end
    local hw = lerpArr(A.hand, B.hand, t, {})
    local axial = 0
    for _, j in ipairs(FIST) do axial = axial + hw[(j - 1) * 3 + 3] end
    axial = axial / #FIST
    local c, s = cos(lv[side] or 0), sin(lv[side] or 0)
    local P = {}
    local fx, fy = 0, 0
    for j = 0, NJ - 1 do
      local a, b, z = hw[j * 3 + 1], hw[j * 3 + 2], hw[j * 3 + 3] - axial
      P[j + 1] = { a * c - b * s, a * s + b * c, z }
    end
    for _, j in ipairs(FIST) do fx = fx + P[j][1]; fy = fy + P[j][2] end
    fx, fy = fx / #FIST, fy / #FIST
    T[o] = { P = P, ang = deg(atan2(fy, fx)), r = sqrt(fx * fx + fy * fy) }
  end
  anim._bwT = T
  return T
end

-- the clip's hand o (1 his left, 2 his right) holding the rim at angle a (deg), lifted off it by lift (m): car frame
local function bwHandAt(T, o, wf, a, lift)
  local tp = T[o]
  local d = rad(a - tp.ang)
  local c, s = cos(d), sin(d)
  local ar = rad(a)
  local radial = wf.l * cos(ar) + wf.u * sin(ar)
  local R = wf.R or tp.r
  if wf.rows and wheelRadiusAt then R = wheelRadiusAt(wf, radial) or R end
  local out = radial * (R - tp.r) + wf.n * (lift or 0)
  local pts = {}
  for j = 1, NJ do
    local p = tp.P[j]
    local x, y = p[1] * c - p[2] * s, p[1] * s + p[2] * c
    pts[j] = wf.wc + wf.l * x + wf.u * y + wf.n * p[3] + out
  end
  return pts, radial, R
end

-- the hand turned whole: its fingers along X, its palm facing P, the middle of its palm on goal (its own frame read
-- from the gripping hand - the way its fingers curl is the palm's side - then opened by open)
local function bwOrient(hp, X, P, goal, open)
  local px = un(hp[10] - hp[1])
  local pn = px and un(px:cross(hp[6] - hp[18]))
  X = X and un(X)
  if not (px and pn and X) then return nil end
  if (hp[17] - hp[14]):dot(pn) < 0 then pn = pn * -1 end
  local pz = px:cross(pn)
  local Pn = un(P - X * P:dot(X))
  if not Pn then return nil end
  local Z = X:cross(Pn)
  local h = {}
  for j = 1, NJ do h[j] = hp[j] end
  if open and open ~= 0 then curlHand(h, open) end
  local pts = {}
  for j = 1, NJ do
    local d = h[j] - hp[1]
    pts[j] = hp[1] + X * d:dot(px) + Pn * d:dot(pn) + Z * d:dot(pz)
  end
  local m = (pts[1] + pts[6] + pts[10] + pts[14] + pts[18]) * 0.2
  local sh = goal - m
  for j = 1, NJ do pts[j] = pts[j] + sh end
  return pts
end


---------------------------------------------------------------- on or off (08_frame, every frame, before the pose)
-- returns how far palm-on-top is on (0..1), his shoulders' turn with the steering (deg)
function bwUpdate(veh, steer, dt)
  local S = state.bw
  if not S or S.vid ~= state.vid then S = { vid = state.vid, palm = false, palmW = 0 }; state.bw = S end
  local okSp, spd = pcall(function() return vec3(veh:getVelocity()):length() end)
  spd = okSp and spd or 0
  if not S.palm and spd < BW_PALM_SPEED_IN and abs(steer) > BW_PALM_IN then
    S.palm = true
    if (S.palmW or 0) <= 0 then S.palmG = nil end                  -- (where on the rim: the clip's hand, next pose)
  elseif S.palm and (spd > BW_PALM_SPEED_OUT or abs(steer) < BW_PALM_OUT) then
    S.palm = false
  end
  S.palmW = clampN(S.palmW + (S.palm and 1 or -1) * dt / BW_PALM_T, 0, 1)
  if S.palmW <= 0 then S.palmG = nil end
  S.steer = steer
  -- his shoulders turned with the steering, into the turn (08_frame: before his lean's kept - the camera follows it)
  local twT = clampN(steer * BW_TWIST_K, -BW_TWIST_MAX, BW_TWIST_MAX)
  S.tw = (S.tw or 0) + (twT - (S.tw or 0)) * min(1, dt * BW_TWIST_RATE)
  return S.palmW, S.tw
end

---------------------------------------------------------------- the hand put on top (08_frame, after the pose)
-- pose: buildPoseAC's (the top hand's points replaced as far as it's on); reach: a hand away to a control / a gesture;
-- shiftHand: the hand that works the gear lever (1 his left, 2 his right); lever: it rests on the lever (else his thigh)
function bwPose(pose, anim, reach, shiftHand, lever)
  local S = state.bw
  local wf = pose and pose.wf
  if not (S and (S.palmW or 0) > 0 and wf and wf.l and wf.u and wf.n and pose.arms and anim and anim.armLength) then return end
  local T = bwTemplate(anim)
  if not T then return end
  local rwOf = {}
  if reach then
    if reach.out then rwOf[reach.out] = reach.w or 0
    else for _, r in ipairs(reach) do if r.out then rwOf[r.out] = r.w or 0 end end end
  end
  local pO = 3 - (shiftHand or 2)
  local k0 = smooth(S.palmW)
  for o = 1, 2 do
    local arm = pose.arms[o]
    if arm and arm.hand and arm.hand[21] then
      local kw = k0 * (1 - clampN(rwOf[o] or 0, 0, 1))
      local sideSg = (o == 1) and 1 or -1
      local sh = arm.sh0 or arm.shoulder
      local pts
      if o == pO then
        -- (where it starts: the clip's hand on the rim right then - round the rim from nine o'clock - carried with the wheel)
        if not S.palmG then
          local f = vec3(0, 0, 0)
          for _, j in ipairs(FIST) do f = f + arm.hand[j] end
          f = f * (1 / #FIST) - wf.wc
          S.palmG = deg(atan2(f:dot(wf.u), f:dot(wf.l))) + (S.steer or 0)
        end
        local g, radial, R = bwHandAt(T, o, wf, S.palmG - (S.steer or 0), 0)
        local gp = wf.wc + radial * R + wf.n * BW_PALM_UP
        local X = gp - sh; X = X - wf.n * X:dot(wf.n)
        pts = bwOrient(g, X, wf.n * -1, gp, BW_PALM_OPEN)
      elseif not lever then
        local legs = state.lastPose and state.lastPose.legs
        local lg = legs and legs[o]
        if lg and lg.hip and lg.knee then
          local g = bwHandAt(T, o, wf, (o == 1) and 0 or 180, 0)
          local goal = lg.hip + (lg.knee - lg.hip) * BW_THIGH.along + vec3(-sideSg * BW_THIGH.inn, 0, BW_THIGH.up)
          pts = bwOrient(g, lg.knee - lg.hip, vec3(0, 0, -1), goal, BW_PALM_OPEN)
        end
      end
      if pts and kw > 0 then
        local H = arm.hand
        for j = 1, NJ do H[j] = H[j] + (pts[j] - H[j]) * kw end
        arm.wrist = H[1]
        local want = vec3(sideSg * BW_ELBOW.side, BW_ELBOW.back, -BW_ELBOW.down)
        arm.pole = (arm.pole or want) * (1 - kw) + want * kw
        arm.exactW = (arm.exactW or 0) * (1 - kw)                   -- (the clip's car steering: not as far as it's on top)
        arm.padH0, arm.padHk = nil, nil
        local lens = anim.armLength[arm.srcSide or ((o == 1) and 'L' or 'R')]
        if lens and sh then
          if o == pO then
            local len = lens[1] + lens[2]
            local toH = H[10] - sh
            local dl = toH:length()
            local reachOn = clampN((dl / max(len, 0.1) - BW_SH_FROM) / max(1 - BW_SH_FROM, 0.05), 0, 1) * BW_SH_MAX * kw
            if dl > 1e-6 then arm.shAC0 = (arm.shAC0 or sh) - toH * (reachOn / dl) end
          end
          local E = solveIK(arm.shoulder or sh, arm.wrist, lens[1], lens[2], arm.pole, vec3(0, 0, -1))
          if E then arm.elbow = E end
        end
      end
    end
  end
end
