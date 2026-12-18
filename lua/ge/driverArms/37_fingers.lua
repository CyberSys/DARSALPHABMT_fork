-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 37: EACH FINGER POSED - pose mode's hand joint: picked, a ball on each fingertip, and each finger
-- curled in / straightened and spread to one side or the other (the thumb also swung across the palm), on top of
-- whatever the hand is doing. Kept for each thing the hand does - the steering wheel, the handlebar grips, the shift
-- lever, the handbrake lever, the range lever, each control in the car - and for each hand.
--   cfg.handPoses: one setting (saved with the car's others) holding them all, as text: "<what>|<L/R>|<finger>|<c/s/x>"
--   -> degrees. <finger> 0 thumb .. 4 little finger; c curl (+ in toward the palm), s spread (+ toward the thumb's
--   side), x the thumb across the palm (+ in over it), c1 / c2 / c3 one joint's own curl on top (1 the knuckle - the
--   thumb's base -, 2 the middle joint, 3 the end joint; + in toward the palm)
-- Worked out each frame (08_frame fingersPlan: what each hand is doing, eased between as it goes from one to
-- another), put on his finger bones as the last thing (26_cardrv carDriverFrames - fingersAdjust).
local abs, min, max, sin, cos, rad, sqrt = math.abs, math.min, math.max, math.sin, math.cos, math.rad, math.sqrt
local pairs, ipairs, type, tostring, tonumber, pcall = pairs, ipairs, type, tostring, tonumber, pcall

FG_NAMES = { 'Thumb', 'Index', 'Middle', 'Ring', 'Pinky' }        -- (finger 0 .. 4)
FG_DOFS = { 'c', 's', 'x', 'c1', 'c2', 'c3' }                      -- (a finger's settings: see above)
FG_CURL_SHARE = { 0.4, 0.35, 0.25 }                                 -- a finger's curl shared out over its three joints
-- curling a finger in (+): as a real one closes - the knuckle leads, the middle joint folds in after it and keeps going,
-- the end joint with it - so brought in to the palm it's a fist, not a straight finger tipped in. At the curl's full
-- (its slider's top, FG_CURL_FULL): the knuckle FG_CURL_MCP, the middle joint FG_CURL_PIP, the end joint FG_CURL_DIP of
-- the middle's. Straightening (-) and the thumb: shared out as ever (FG_CURL_SHARE)
FG_CURL_FULL = 100          -- (deg on the slider)
FG_CURL_MCP = 85            -- the knuckle (deg) ...
FG_CURL_MCP_BY = 0.8        -- ... all of it by this share of the way
FG_CURL_PIP = 100           -- the middle joint (deg) ...
FG_CURL_PIP_FROM = 0.15     -- ... from this share of the way on
FG_CURL_DIP = 0.7           -- the end joint: this much of the middle's
-- the reaches that are controls being worked (their own finger poses); any other (a gesture - the finger, hands up,
-- shaking a fist...) has its own hand shape: no finger poses on it
FG_CONTROL_GESTURES = { point = true, press = true, pull = true, grab = true, key = true, palm = true,
  stalkUp = true, stalkDown = true, visorUp = true, visorDown = true }

---------------------------------------------------------------- the store (cfg.handPoses)
local hpStr, hpTab = nil, {}
function hpTable()
  local s = (cfg and cfg.handPoses) or ''
  if s ~= hpStr then
    hpStr = s
    local ok, t = false, nil
    if s ~= '' then ok, t = pcall(jsonDecode, s) end
    hpTab = (ok and type(t) == 'table') and t or {}
  end
  return hpTab
end
-- pose mode's keys for them: 'hp:<what>|<L/R>|<finger>|<c/s/x>'
function hpKey(ctx, sd, f, dof) return 'hp:' .. tostring(ctx) .. '|' .. sd .. '|' .. f .. '|' .. dof end
function hpGet(key) return tonumber(hpTable()[key:sub(4)]) or 0 end
function hpSet(key, v)
  local t = hpTable()
  local k = key:sub(4)
  v = tonumber(v) or 0
  if abs(v) < 1e-4 then t[k] = nil else t[k] = math.floor(v * 10000 + 0.5) / 10000 end
  local okE, s = pcall(jsonEncode, t)
  if okE and type(s) == 'string' then
    if not next(t) then s = '' end
    hpStr = s
    cfg.handPoses = s
  end
end
-- any setting by name, pose mode's own (hp:...) too
function cfgNum(k)
  if type(k) == 'string' and k:sub(1, 3) == 'hp:' then return hpGet(k) end
  return tonumber(cfg[k]) or 0
end

---------------------------------------------------------------- what each hand's doing (08_frame, each frame)
-- shift: the shift / handbrake hand's blend; reach: a hand (or both) away to a control / a gesture; bar: handlebars
function fingersPlan(anim, shift, reach, bar, crashPose)
  state.fingerAdj = state.fingerAdj or {}
  state.handCtx = state.handCtx or {}
  if crashPose then state.fingerAdj[1], state.fingerAdj[2] = nil, nil; return end
  local base = bar and 'bar' or 'wheel'
  local act = { {}, {} }                                            -- per hand: { ctx, w } of what it's doing besides
  if shift and (shift.w or 0) > 0 and anim then
    local o = (anim.shiftTiming and anim.shiftTiming.invertHands) and 1 or 2
    if isMirrored and isMirrored() then o = 3 - o end
    if shift.hb and state.hb and state.hb.hand then o = state.hb.hand end
    act[o] = { ctx = shift.hb and 'hb' or 'shift', w = shift.w }
  end
  local list = reach and (reach.out and { reach } or reach) or {}
  for _, r in ipairs(list) do
    if r.out and (r.w or 0) > 0 then
      local ctx = r.ctx
      if not ctx then ctx = FG_CONTROL_GESTURES[r.gesture or 'point'] and 'ctl' or false end
      act[r.out] = { ctx = ctx, w = r.w }
    end
  end
  local t = hpTable()
  local has = next(t) ~= nil
  state.handAdj = state.handAdj or {}
  for i = 1, 2 do
    local sd = (i == 1) and 'L' or 'R'
    local a = act[i]
    local w = clampN(a.w or 0, 0, 1)
    state.handCtx[i] = (a.ctx and w > 0.5) and a.ctx or base
    -- (the whole hand moved / turned for what it's doing - pose mode's hand joint: '<what>|<L/R>|h|<fwd / side / up /
    -- pitch / yaw / roll>')
    state.handAdj[i] = nil
    if has then
      local h, anyH = {}, false
      for _, dof in ipairs(FG_HAND_DOFS) do
        local b = tonumber(t[base .. '|' .. sd .. '|h|' .. dof]) or 0
        local v = (a.ctx and tonumber(t[a.ctx .. '|' .. sd .. '|h|' .. dof])) or 0
        local x = (a.ctx == false) and b * (1 - w) or (b * (1 - w) + v * w)
        h[dof] = x
        if abs(x) > 1e-4 then anyH = true end
      end
      if anyH then state.handAdj[i] = h end
    end
    if not has then state.fingerAdj[i] = nil
    else
      local out, any = {}, false
      for f = 0, 4 do
        local e = {}
        for _, dof in ipairs(FG_DOFS) do
          local b = tonumber(t[base .. '|' .. sd .. '|' .. f .. '|' .. dof]) or 0
          local v = (a.ctx and tonumber(t[a.ctx .. '|' .. sd .. '|' .. f .. '|' .. dof])) or 0
          local x = b * (1 - w) + v * w
          if a.ctx == false then x = b * (1 - w) end                 -- (a gesture: its own hand shape)
          e[dof] = x
          if abs(x) > 0.05 then any = true end
        end
        out[f] = e
      end
      state.fingerAdj[i] = any and out or nil
    end
  end
end

---------------------------------------------------------------- the whole hand moved / turned
FG_HAND_DOFS = { 'fwd', 'side', 'up', 'pitch', 'yaw', 'roll', 'wfwd', 'wside', 'wup', 'efwd', 'eside', 'eup' }
-- the turn (about the car's own left, up and ahead - as pose mode's rings) and the move (car frame) of hand i, or nil
function handAdjOf(i)
  local h = state.handAdj and state.handAdj[i]
  if not h then return nil end
  return h, vec3(h.side or 0, -(h.fwd or 0), h.up or 0)
end
local function turnAbout(v, h)
  if (h.yaw or 0) ~= 0 then v = rotAround(v, vec3(0, 0, 1), rad(h.yaw)) end
  if (h.pitch or 0) ~= 0 then v = rotAround(v, vec3(1, 0, 0), rad(h.pitch)) end
  if (h.roll or 0) ~= 0 then v = rotAround(v, vec3(0, -1, 0), rad(h.roll)) end
  return v
end
-- the wrist moved (the hand kept where it is: turned round its knuckles toward it): the turn as axis + angle
local function wristTurn(h, toWrist)
  local off = vec3(h.wside or 0, -(h.wfwd or 0), h.wup or 0)
  if off:length() < 1e-5 then return nil end
  local v1 = toWrist + off
  local a0, a1 = toWrist:length(), v1:length()
  if a0 < 1e-5 or a1 < 1e-5 then return nil end
  local ax = toWrist:cross(v1)
  local s = ax:length()
  if s < 1e-9 then return nil end
  return ax * (1 / s), math.atan2(s, toWrist:dot(v1))
end
-- the elbow moved (08_frame / 26_cardrv): where it's put from where it'd be, car frame - or nil
function elbowOffOf(i)
  local h = state.handAdj and state.handAdj[i]
  if not h then return nil end
  local o = vec3(h.eside or 0, -(h.efwd or 0), h.eup or 0)
  return (o:length() > 1e-5) and o or nil
end
-- the elbow turned toward where it's put: the pole the arm's solved with (S shoulder, W wrist, E the elbow as it was)
function elbowPoleFor(i, S, W, E)
  local o = elbowOffOf(i)
  if not (o and S and W and E) then return nil end
  return (E + o) - (S + W) * 0.5
end
-- the pose's hand points (08_frame, after the pose): turned round the middle knuckle, then moved; the wrist then
-- turned round the knuckles to where it's put
function handAdjApply(pose)
  for i = 1, 2 do
    local h, mv = handAdjOf(i)
    local arm = pose and pose.arms and pose.arms[i]
    local P = arm and arm.hand
    if h and P and P[10] then
      local c = P[10]
      for j = 1, #P do P[j] = c + turnAbout(P[j] - c, h) + mv end
      c = P[10]
      local ax, ang = wristTurn(h, P[1] - c)
      if ax then for j = 1, #P do P[j] = c + rotAround(P[j] - c, ax, ang) end end
      arm.wrist = P[1]
    end
  end
end
-- the exact steering's hand (26_cardrv): its wrist Wt and turn QH (a quaternion {w, x, y, z}); knuckle: the middle
-- knuckle's offset from the wrist in the hand's frame. The same turn and move as above
function handAdjExact(i, Wt, QH, knuckle, qmulF, qrotF)
  local h, mv = handAdjOf(i)
  if not h then return Wt, QH end
  local q = { 1, 0, 0, 0 }
  local function ax(axv, deg)
    if deg == 0 then return end
    local a = rad(deg) * 0.5
    q = qmulF({ cos(a), axv.x * sin(a), axv.y * sin(a), axv.z * sin(a) }, q)
  end
  ax(vec3(0, 0, 1), h.yaw or 0); ax(vec3(1, 0, 0), h.pitch or 0); ax(vec3(0, -1, 0), h.roll or 0)
  local c = Wt + qrotF(QH, knuckle)
  Wt, QH = c + qrotF(q, Wt - c) + mv, qmulF(q, QH)
  -- (the wrist moved: round the knuckles)
  c = Wt + qrotF(QH, knuckle)
  local wax, wang = wristTurn(h, Wt - c)
  if wax then
    local a = wang * 0.5
    local qw = { cos(a), wax.x * sin(a), wax.y * sin(a), wax.z * sin(a) }
    Wt, QH = c + qrotF(qw, Wt - c), qmulF(qw, QH)
  end
  return Wt, QH
end

---------------------------------------------------------------- put on his finger bones (26_cardrv carDriverFrames)
local function un(v) local l = v:length(); return l > 1e-9 and v * (1 / l) or nil end
local function qmul(a, b)
  return { a[1] * b[1] - a[2] * b[2] - a[3] * b[3] - a[4] * b[4], a[1] * b[2] + a[2] * b[1] + a[3] * b[4] - a[4] * b[3],
           a[1] * b[3] - a[2] * b[4] + a[3] * b[1] + a[4] * b[2], a[1] * b[4] + a[2] * b[3] - a[3] * b[2] + a[4] * b[1] }
end
local function qrot(q, v)
  local w, x, y, z = q[1], q[2], q[3], q[4]
  local tx, ty, tz = 2 * (y * v.z - z * v.y), 2 * (z * v.x - x * v.z), 2 * (x * v.y - y * v.x)
  return vec3(v.x + w * tx + (y * tz - z * ty), v.y + w * ty + (z * tx - x * tz), v.z + w * tz + (x * ty - y * tx))
end
local function qAxis(ax, ang) local h = ang * 0.5; local s = sin(h); return { cos(h), ax.x * s, ax.y * s, ax.z * s } end
-- H, Q: his joints' places / turns (indexed by I[name]); off: each joint's offset from its parent at rest
function fingersAdjust(H, Q, I, off)
  local FA = state and state.fingerAdj
  if not FA then return end
  for si, sd in ipairs({ 'Left', 'Right' }) do
    local adj = FA[si]
    local iW = I[sd .. 'Hand']
    if adj and iW and H[iW] then
      local function J(n, k) return I[sd .. 'Hand' .. n .. k] end
      local m1, i1, p1 = J('Middle', 1), J('Index', 1), J('Pinky', 1)
      if m1 and i1 and p1 and H[m1] and H[i1] and H[p1] then
        local along = un(H[m1] - H[iW])
        local across = un(H[i1] - H[p1])                            -- (toward the thumb's side)
        -- (the palm's side: where the fingers curl to, as they are now - else square to the palm, this hand's way)
        local palm = vec3(0, 0, 0)
        for f = 1, 4 do
          local b1, b4 = J(FG_NAMES[f + 1], 1), J(FG_NAMES[f + 1], 4)
          if b1 and b4 and H[b1] and H[b4] and along then
            local d = H[b4] - H[b1]
            palm = palm + (d - along * d:dot(along))
          end
        end
        local pn = along and across and un(along:cross(across))
        if pn and palm:length() > 0.01 and pn:dot(palm) < 0 then pn = pn * -1 end
        for f = 0, 4 do
          local e = adj[f]
          local nm = FG_NAMES[f + 1]
          local b = { J(nm, 1), J(nm, 2), J(nm, 3) }
          local b4 = J(nm, 4)
          if e and b[1] and b[2] and b[3] and H[b[1]] and H[b[2]] and H[b[3]] then
            local function tip() return b4 and off[b4] and (H[b[3]] + qrot(Q[b[3]], off[b4])) or H[b[3]] end
            -- turn joints k..3 round an axis through joint k's place
            local function turnFrom(k, ax, ang)
              if not ax or abs(ang) < 1e-5 then return end
              local q = qAxis(ax, ang)
              local piv = H[b[k]]
              for m = k, 3 do
                Q[b[m]] = qmul(q, Q[b[m]])
                if m > k then H[b[m]] = piv + qrot(q, H[b[m]] - piv) end
              end
            end
            -- spread: the whole finger round the palm's normal at its knuckle (+ toward the thumb's side)
            if abs(e.s or 0) > 0.05 and pn and across then
              local d = un(tip() - H[b[1]])
              if d then
                local a = rad(e.s)
                local t1 = qrot(qAxis(pn, a), d)
                if (t1 - d):dot(across) * a < 0 then a = -a end
                turnFrom(1, pn, a)
              end
            end
            -- the thumb across the palm: round the line of the palm (+ in over it)
            if f == 0 and abs(e.x or 0) > 0.05 and along and pn then
              local d = un(tip() - H[b[1]])
              if d then
                local a = rad(e.x)
                local t1 = qrot(qAxis(along, a), d)
                if (t1 - d):dot(pn) * a < 0 then a = -a end
                turnFrom(1, along, a)
              end
            end
            -- the finger's own bend (the axis it curls round, the way that takes it to the palm), as it is now
            local function curlAxis()
              local bu = un(H[b[2]] - H[b[1]])
              local t = tip() - H[b[1]]
              local ax
              if bu then
                local dev = t - bu * t:dot(bu)
                if dev:length() > 0.004 then ax = un(bu:cross(dev)) end
                if not ax and across then ax = across end
                if ax and pn then
                  local t1 = qrot(qAxis(ax, 0.2), bu)
                  if (t1 - bu):dot(pn) < 0 then ax = ax * -1 end
                end
              end
              return ax
            end
            -- curl: each joint bent on round the finger's own bend (+ in toward the palm)
            if abs(e.c or 0) > 0.05 then
              local bu = un(H[b[2]] - H[b[1]])
              local t = tip() - H[b[1]]
              local ax
              if bu then
                local dev = t - bu * t:dot(bu)
                if dev:length() > 0.004 then ax = un(bu:cross(dev)) end
                -- (a straight finger: round the knuckles' line, the way that takes it to the palm)
                if not ax and across then ax = across end
                if ax and pn then
                  local t1 = qrot(qAxis(ax, 0.2), bu)
                  if (t1 - bu):dot(pn) < 0 then ax = ax * -1 end
                end
              end
              if ax then
                if e.c > 0 and f > 0 then
                  local u = e.c / FG_CURL_FULL
                  local pip = FG_CURL_PIP * max(0, min(1, (u - FG_CURL_PIP_FROM) / (1 - FG_CURL_PIP_FROM)))
                  turnFrom(1, ax, rad(FG_CURL_MCP * min(1, u / FG_CURL_MCP_BY)))
                  turnFrom(2, ax, rad(pip))
                  turnFrom(3, ax, rad(pip * FG_CURL_DIP))
                else
                  local a = rad(e.c)
                  for k = 1, 3 do turnFrom(k, ax, a * FG_CURL_SHARE[k]) end
                end
              end
            end
            -- each joint's own curl on top (pose mode's ball on that joint)
            for k = 1, 3 do
              local ck = e['c' .. k] or 0
              if abs(ck) > 0.05 then
                local ax = curlAxis()
                if ax then turnFrom(k, ax, rad(ck)) end
              end
            end
            -- (the end bone after them)
            if b4 and off[b4] then H[b4] = H[b[3]] + qrot(Q[b[3]], off[b4]); Q[b4] = Q[b[3]] end
          end
        end
      end
    end
  end
end
