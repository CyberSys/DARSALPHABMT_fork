-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 42: FIT TO THE SEAT - each car, the first time you drive it without a setup of your own, the
-- driver fits himself to its own seat model:
--  * his hips on the cushion, not sunk into it (SF_BUTT: the seat's surface that far under his hip joint)
--  * his back along the seat back - the same lean, against it (SF_BACK: his back that far behind his chest joint)
--  * his visor level, looking straight ahead
--  * then his reach: his arms stretched for the wheel / his shoulders pushed forward, or his legs straight for the
--    pedals - the car's own seat slid forward with him in it (31_seatmove: the car reloads once), never so far his
--    knees reach the wheel
-- Saved as the car's setup (fine-tune it in the pose studio as ever). The seat's shape: from its models, the car's
-- own or the shared ones - a slice of it where he sits: the cushion's top, the seat back's front as a line -
-- kept per car in settings/DARS/seats.json.
-- How it sets them: each of its settings tried a little (how far each moves what's measured), then all set together,
-- a few rounds (as the pose studio's click to place)
local abs, min, max, sqrt, deg, atan2 = math.abs, math.min, math.max, math.sqrt, math.deg, math.atan2 or math.atan
local pairs, ipairs, type, tostring, tonumber, pcall = pairs, ipairs, type, tostring, tonumber, pcall

SF_ON = true
SF_FILE = SETTINGS_DIR .. 'seats.json'
SF_VERSION = 1
SF_BUTT = 0.09                           -- the seat's surface this far under his hip joint (m)
SF_BACK = 0.11                           -- his back this far behind his chest joint (m)
SF_SLICE = 0.10                          -- the seat looked at this far either side of where he sits (m)
SF_SETTLE = 1.5                          -- (s: the car still, the wheel straight, this long first)
SF_WAIT = 3                              -- (frames: a setting changed, then this long before it's measured)
SF_ITERS = 8
SF_ARM_MAX, SF_ARM_TO = 0.92, 0.86       -- his arms stretched past this much of their length: the seat forward till this
SF_LEG_MAX, SF_LEG_TO = 0.97, 0.93       -- his legs: the same
SF_SHOULDER_MAX = 0.03                   -- his shoulders pushed forward past this to reach the wheel (m): forward by that
SF_MOVE_MIN = 0.02                       -- (m: less than this - left where it is)
SF_HEAD_SPAN = 20                        -- his head nod changed at most this much by the fit (deg)
SF_HEAD_RESET = 25                       -- (a nod this far off the car's own: put back first - an earlier fit's)
SF_KNEE_CLEAR = 0.06                     -- his knees kept this far from the wheel's rim (m)

seatFit = seatFit or { pending = {} }
local SF = seatFit

local function cp(v) return v and vec3(v.x, v.y, v.z) end
local function J(P, n) local F = P and P.bot; local j = F and F._joints and F._joints[n]; return j and cp(j) end
local function setK(k, v) if M.uiSet then M.uiSet(k, v) else cfg[k] = v end end
local function num(k) return tonumber(cfg[k]) or 0 end

---------------------------------------------------------------- the seat's shape
local store
local function sfLoad()
  if store then return store end
  local okR, d = pcall(jsonReadFile, SF_FILE)
  store = (okR and type(d) == 'table') and d or {}
  return store
end
local function sfSave() pcall(jsonWriteFile, SF_FILE, store or {}, true) end
-- the driver's seat models of this car (their flexbodies: named for a seat, not its belt)
local function seatBodies(vdata)
  local out, seen = {}, {}
  for _, fb in pairs((vdata and vdata.flexbodies) or {}) do
    local m = type(fb) == 'table' and type(fb.mesh) == 'string' and fb.mesh or nil
    local ml = m and m:lower() or ''
    if m and not seen[m] and ml:find('seat', 1, true) and not (ml:find('belt', 1, true) or ml:find('buckle', 1, true)) then
      seen[m] = true
      out[#out + 1] = fb
    end
  end
  table.sort(out, function(a, b) return a.mesh < b.mesh end)
  return out
end
-- the seat's shape where he sits (car-local, the car's seat where it was built): the cushion's top (cz) and the seat
-- back's front as a line y = a + b z (b: how far it leans back per metre up). hip: his hip joint now
local function seatShape(hip)
  local okV, vd = pcall(function() return core_vehicle_manager.getVehicleData(state.vid) end)
  local vdata = okV and vd and vd.vdata
  if not vdata then return nil, 'no vehicle data' end
  local bodies = seatBodies(vdata)
  if #bodies == 0 then return nil, 'no seat models' end
  local names = {}
  for _, fb in ipairs(bodies) do names[#names + 1] = fb.mesh end
  local sk = tostring(state.model) .. '|' .. table.concat(names, ',')
  local seatOff = state.seat or vec3(0, 0, 0)
  local st = sfLoad()
  local e = st[sk]
  -- (kept: where he sat across the car when it was worked out - the same seat: the same side)
  if e and e.v == SF_VERSION and abs((e.hx or 0) - hip.x) < 0.15 then
    if not e.cz then return nil, e.why end
    return { cz = e.cz + seatOff.z, a = e.a and (e.a + seatOff.y - (e.b or 0) * seatOff.z) or nil, b = e.b }
  end
  -- its points, put where the car puts them (its part's own move / turn / size - 03_vehicle knobXf), then in the
  -- car's own frame (from its ref / left / back nodes as built)
  local nodes = vdata.nodes or {}
  local function rest(id) local n = id and nodes[id]; local p = n and n.pos; return p and vec3(p.x, p.y, p.z) end
  local r0, l0, b0 = rest(state.refId), rest(state.leftId), rest(state.backId)
  if not (r0 and l0 and b0) then return nil, 'no ref nodes' end
  local L0, B0, U0 = basisFrom(r0, l0, b0)
  local pts = {}
  for _, fb in ipairs(bodies) do
    local okP, P = pcall(meshPointsOf, fb.mesh, state.vehDir, { 'seat', 'interior' })
    for _, p in ipairs((okP and P) or {}) do
      local q = knobXf(fb, p) - r0
      local l = vec3(q:dot(L0), q:dot(B0), q:dot(U0)) + seatOff      -- (where the car's seat was built: moved as it is)
      if abs(l.x - hip.x) < SF_SLICE and l.y > hip.y - 0.55 and l.y < hip.y + 0.45 and l.z > hip.z - 0.5 and l.z < hip.z + 0.9 then pts[#pts + 1] = l end
    end
  end
  -- (kept as the seat's own shape - the car's seat move taken off)
  local function keep(res, why)
    st[sk] = res and { v = SF_VERSION, hx = hip.x, cz = res.cz - seatOff.z, a = res.a and (res.a - seatOff.y + res.b * seatOff.z) or nil, b = res.b }
      or { v = SF_VERSION, hx = hip.x, why = why }
    sfSave()
  end
  if #pts < 30 then keep(nil, 'seat model not found'); return nil, 'seat model not found' end
  local hipS = hip
  -- the cushion: in front of his hip, below it - its top (most of it: the 85th of every hundred points up)
  local zs = {}
  for _, p in ipairs(pts) do
    if p.y > hipS.y - 0.30 and p.y < hipS.y - 0.02 and p.z < hipS.z + 0.02 then zs[#zs + 1] = p.z end
  end
  if #zs < 10 then keep(nil, 'no cushion found'); return nil, 'no cushion found' end
  table.sort(zs)
  local cz = zs[math.max(1, math.floor(#zs * 0.85))]
  -- the seat back: in bands of height over the cushion, its front-most point in each (not ahead of his hip)
  local bins = {}
  for _, p in ipairs(pts) do
    local h = p.z - cz
    if h > 0.15 and h < 0.60 and p.y > hipS.y - 0.12 then
      local k = math.floor(h / 0.05)
      local cur = bins[k]
      if not cur or p.y < cur.y then bins[k] = { y = p.y, z = p.z } end
    end
  end
  local sz, sy, szz, szy, n = 0, 0, 0, 0, 0
  for _, q in pairs(bins) do sz, sy, szz, szy, n = sz + q.z, sy + q.y, szz + q.z * q.z, szy + q.z * q.y, n + 1 end
  local a, b
  if n >= 4 then
    local den = n * szz - sz * sz
    if abs(den) > 1e-9 then b = (n * szy - sz * sy) / den; a = (sy - b * sz) / n end
    if b and (b < -0.15 or b > 0.9) then a, b = nil, nil end            -- (not a seat back's lean: left out)
  end
  local res = { cz = cz, a = a, b = b }
  keep(res)
  return res
end

---------------------------------------------------------------- his back against the seat back
-- Points down his back - the back of his hips, his lower back, his upper back (each that far behind its joint, square
-- to his spine) - against the seat model's front at the same height: how far the nearest of them is into it (+) or
-- off it (-). The fit closes it by sliding all of him (seatFwd - not his lean). From the seat's own points, so a seat
-- laid far back (a formula car's) is found as well as an upright one.
SB_POINTS = { { 'Hips', 0.10 }, { 'Spine1', 0.10 }, { 'Spine2', SF_BACK } }
SB_ABOVE = 0.05                          -- (m: only his back this far above the cushion - the cushion's not the seat back)
SB_BIN = 0.02
local sbCache = {}                       -- vid|model -> { bins = { [k] = { y, ... } }, cz } in the car's frame as built, or false
local function seatBackShape(hip)
  local key = tostring(state.vid) .. '|' .. tostring(state.model)
  if sbCache[key] ~= nil then return sbCache[key] end
  sbCache[key] = false
  local okV, vd = pcall(function() return core_vehicle_manager.getVehicleData(state.vid) end)
  local vdata = okV and vd and vd.vdata
  if not vdata then return false end
  local bodies = seatBodies(vdata)
  if #bodies == 0 then return false end
  local nodes = vdata.nodes or {}
  local function rest(id) local n = id and nodes[id]; local p = n and n.pos; return p and vec3(p.x, p.y, p.z) end
  local r0, l0, b0 = rest(state.refId), rest(state.leftId), rest(state.backId)
  if not (r0 and l0 and b0) then return false end
  local L0, B0, U0 = basisFrom(r0, l0, b0)
  local hb = hip - (state.seat or vec3(0, 0, 0))
  local bins, zs, n = {}, {}, 0
  for _, fb in ipairs(bodies) do
    local okP, P = pcall(meshPointsOf, fb.mesh, state.vehDir, { 'seat', 'interior' })
    for _, p in ipairs((okP and P) or {}) do
      local q = knobXf(fb, p) - r0
      local l = vec3(q:dot(L0), q:dot(B0), q:dot(U0))
      if abs(l.x - hb.x) < 0.12 and l.y > hb.y - 0.7 and l.y < hb.y + 0.9 and l.z > hb.z - 0.4 and l.z < hb.z + 1.0 then
        local k = math.floor(l.z / SB_BIN)
        local b = bins[k]; if not b then b = {}; bins[k] = b end
        b[#b + 1] = l.y
        n = n + 1
        if l.y < hb.y - 0.02 and l.y > hb.y - 0.30 and l.z < hb.z + 0.02 then zs[#zs + 1] = l.z end
      end
    end
  end
  if n < 30 then return false end
  table.sort(zs)
  local cz = (#zs >= 10) and zs[math.max(1, math.floor(#zs * 0.85))] or (hb.z - SF_BUTT)
  sbCache[key] = { bins = bins, cz = cz }
  return sbCache[key]
end
local function seatBackGap(P)
  local hip, ch = J(P, 'Hips'), J(P, 'Spine2')
  if not (hip and ch) then return nil end
  local okS, sh = pcall(seatBackShape, hip)
  if not (okS and sh) then return nil end
  local raw = state.seat or vec3(0, 0, 0)
  local t = vec3(0, ch.y - hip.y, ch.z - hip.z)
  local tl = t:length()
  if tl < 0.05 then return nil end
  t = t * (1 / tl)
  local nb = vec3(0, t.z, -t.y)
  local hipY = hip.y - raw.y
  local g
  local function probe(p, th)
    local q = p + nb * th - raw
    if q.z < sh.cz + SB_ABOVE then return end
    local k = math.floor(q.z / SB_BIN)
    local surf
    for kk = k - 1, k + 1 do
      local b = sh.bins[kk]
      if b then for _, y in ipairs(b) do if y > hipY - 0.12 and (not surf or y < surf) then surf = y end end end
    end
    if surf then local gi = q.y - surf; if not g or gi > g then g = gi end end
  end
  local prev
  for _, sp in ipairs(SB_POINTS) do
    local p = J(P, sp[1])
    if p then
      probe(p, sp[2])
      if prev then probe((prev[1] + p) * 0.5, (prev[2] + sp[2]) * 0.5) end
      prev = { p, sp[2] }
    end
  end
  return g
end

---------------------------------------------------------------- what's measured
-- the errors (m / deg): up - his hips over the cushion's surface; rec - his back's lean less the seat back's; gap - his
-- back behind the seat back's front (+ into it); head - his visor's pitch (+ up)
local function measure(P, S)
  local E = {}
  local hip, ch = J(P, 'Hips'), J(P, 'Spine2')
  if S and hip then E.up = hip.z - (S.cz + SF_BUTT) end
  if S and S.b and hip and ch then
    local v = ch - hip
    local t = vec3(0, v.y, v.z)
    local tl = t:length()
    if tl > 0.05 then
      t = t * (1 / tl)
      E.rec = deg(atan2(t.y, t.z)) - deg(math.atan(S.b))
      local n = vec3(0, t.z, -t.y)                                    -- (square to his back, toward the back of the car)
      local q = ch + n * SF_BACK
      E.gap = q.y - (S.a + S.b * q.z)
    end
  end
  -- (his back against the seat back: from the seat's own shape where it's found - all of him slid to it, not leaned)
  local gB = seatBackGap(P)
  if gB then E.gap = gB end
  local F = P and P.bot
  local hf = F and (F.DarsHelmet or F.Head)
  if hf and hf.y then
    local f = cp(hf.y) * -1
    -- (his head kept looking where it looked before the fit - the seat back's lean changed under it: not turned to
    -- some 'level' of the head's own bone, which pitched the helmet up and stretched his neck)
    local pitch = deg(atan2(f.z, sqrt(f.x * f.x + f.y * f.y)))
    E.headRaw = pitch
    E.head = pitch - (SF.head0 or pitch)
  end
  return E
end
local KEYS = {
  { k = 'acBodyUp', e = 'up', lo = -0.3, hi = 0.3, st = 0.01, sc = 1 },
  { k = 'seatFwd', e = 'gap', lo = -0.5, hi = 0.5, st = 0.01, sc = 1 },
  { k = 'drvHeadDown', e = 'head', lo = -45, hi = 60, st = 2, sc = 0.01, span = SF_HEAD_SPAN },
}
local TOL = { up = 0.005, rec = 1, gap = 0.005, head = 1 }
local function vecOf(E, use) local o = {}; for i, K in ipairs(use) do o[i] = (E[K.e] or 0) * K.sc end; return o end
-- (J dk = -e, least squares, n unknowns)
local function solveN(Jc, e, n)
  local A, b = {}, {}
  for i = 1, n do
    A[i] = {}
    for k = 1, n do local s = 0; for r = 1, #e do s = s + Jc[i][r] * Jc[k][r] end; A[i][k] = s end
    local s = 0; for r = 1, #e do s = s - Jc[i][r] * e[r] end; b[i] = s
  end
  for i = 1, n do A[i][i] = A[i][i] * 1.0001 + 1e-9 end
  for c = 1, n do
    local p = c
    for r = c + 1, n do if abs(A[r][c]) > abs(A[p][c]) then p = r end end
    A[c], A[p], b[c], b[p] = A[p], A[c], b[p], b[c]
    if abs(A[c][c]) < 1e-12 then return nil end
    for r = c + 1, n do local f = A[r][c] / A[c][c]; for k = c, n do A[r][k] = A[r][k] - f * A[c][k] end; b[r] = b[r] - f * b[c] end
  end
  local x = {}
  for i = n, 1, -1 do local s = b[i]; for k = i + 1, n do s = s - A[i][k] * x[k] end; x[i] = s / A[i][i] end
  return x
end

---------------------------------------------------------------- his reach: how far the seat should come forward
local function limb(P, a, b, c)
  local A, Bj, C = J(P, a), J(P, b), J(P, c)
  if not (A and Bj and C) then return nil end
  local len = (Bj - A):length() + (C - Bj):length()
  if len < 0.1 then return nil end
  return (C - A):length() / len, len
end
local function rimDist(wf, p)
  if not (wf and wf.wc and wf.n and wf.R and p) then return nil end
  local d = p - wf.wc
  local a = d:dot(wf.n)
  local r = d - wf.n * a
  return sqrt((r:length() - wf.R) ^ 2 + a * a)
end
local function reachNeed(P)
  local need, why = 0, nil
  for i, sd in ipairs({ 'Left', 'Right' }) do
    if ((state.handCtx and state.handCtx[i]) or 'wheel') == 'wheel' then
      local r, len = limb(P, sd .. 'Arm', sd .. 'ForeArm', sd .. 'Hand')
      if r and r > SF_ARM_MAX and (r - SF_ARM_TO) * len > need then need, why = (r - SF_ARM_TO) * len, 'his arms stretched for the wheel' end
      local a = P.arms and P.arms[i]
      local s0 = a and (a.sh0 or a.shPre)
      if a and s0 and a.shoulder then
        local fwd = (cp(s0) - cp(a.shoulder)).y                        -- (+: the shoulder pushed forward of where it sits)
        if fwd > SF_SHOULDER_MAX and fwd > need then need, why = fwd, 'his shoulders pushed forward for the wheel' end
      end
    end
    local r, len = limb(P, sd .. 'UpLeg', sd .. 'Leg', sd .. 'Foot')
    if r and r > SF_LEG_MAX and (r - SF_LEG_TO) * len > need then need, why = (r - SF_LEG_TO) * len, 'his legs stretched for the pedals' end
  end
  if need < SF_MOVE_MIN then return 0 end
  -- (never so far forward his knees reach the wheel)
  local clear = 9
  for _, sd in ipairs({ 'Left', 'Right' }) do local d = rimDist(P.wf, J(P, sd .. 'Leg')); if d then clear = min(clear, d) end end
  need = min(need, clear - SF_KNEE_CLEAR)
  if need < SF_MOVE_MIN then return 0 end
  return need, why
end

---------------------------------------------------------------- each frame (08_frame, the player's driver)
local function finish(msg, warn)
  SF.phase = 'done'
  if save then pcall(save) end
  if warn then log('W', logTag, 'Seat fit: ' .. tostring(state.model) .. ' - ' .. msg) end
  if ui_message then ui_message('DARS: ' .. msg, 5, 'driverArms') end
end
function seatFitBusy() return SF.phase ~= nil and SF.phase ~= 'done' and SF.phase ~= 'skip' end
function seatAutoTick(pose, dt)
  if not SF_ON or state.isAI then return end
  -- (a new car - or this one rebuilt, its seat moved: looked at again)
  -- (the car being rebuilt with its seat moved: waited for - its seat where it was sent - then fitted again)
  if SF.phase == 'reload' then
    local b = seatMoveBuilt and seatMoveBuilt[state.vid]
    SF.rt = (SF.rt or 0) + (dt or 0.016)
    if state.ok and state.model == SF.model and ((b and abs((b.move or 0) - (SF.to or 0)) < 1e-3) or SF.rt > 20) then SF.phase, SF.t, SF.vid = 'wait', 0, state.vid end
    return
  end
  if SF.vid ~= state.vid or SF.model ~= state.model then
    SF.vid, SF.model = state.vid, state.model
    local mine = state.configName and configExists and configExists(state.configName)
    SF.phase = (mine and not SF.pending[state.model or '']) and 'skip' or 'wait'
    SF.t = 0
  end
  if SF.phase == 'skip' or SF.phase == 'done' then return end
  if not (state.ok and cfg.enabled and pose and pose.bot) then return end
  if (poseEdit and poseEdit.on) or state.crash or (barOn and barOn()) or (state.model == 'unicycle') then return end
  local P = pose
  if SF.phase == 'wait' then
    local okV, v = pcall(function() local o = scenetree.findObjectById(state.vid); return o and o:getVelocity():length() end)
    local still = okV and v and v < 0.5 and abs(state.steer and state.steer[state.vid] or 0) < 0.05 and not (state.reach and state.reach.cur)
    SF.t = still and (SF.t + (dt or 0.016)) or 0
    if SF.t < SF_SETTLE then return end
    local hip = J(P, 'Hips')
    if not hip then return end
    local okS, S, why = pcall(seatShape, hip)
    SF.S = okS and S or nil
    SF.why = (not okS) and tostring(S) or why
    -- (his head nod: a far-off one - an earlier fit's that pitched the helmet up - back to this car's own first)
    local dh = (defaultsFor and defaultsFor(state.model) or DEFAULTS or {}).drvHeadDown or 8
    if abs(num('drvHeadDown') - dh) > SF_HEAD_RESET then setK('drvHeadDown', dh); SF.t = SF_SETTLE - 0.3; return end
    SF.head0 = nil
    -- the settings to work: what the seat's shape allows (the visor always)
    SF.use = {}
    local E = measure(P, SF.S)
    for _, K in ipairs(KEYS) do if E[K.e] ~= nil and not (K.e == 'head' and abs(E.head) > 50) then SF.use[#SF.use + 1] = K end end
    if #SF.use == 0 then finish('could not fit to this car\'s seat (' .. tostring(SF.why) .. ')', true); return end
    for _, K in ipairs(SF.use) do
      K.base = num(K.k)
      K.lo0, K.hi0 = K.lo0 or K.lo, K.hi0 or K.hi
      if K.span then K.lo, K.hi = max(K.lo0, K.base - K.span), min(K.hi0, K.base + K.span) end    -- (the head: only a little either way)
    end
    SF.phase, SF.k, SF.wait, SF.Jc, SF.iter = 'probe', 0, 0, {}, 0
    return
  end
  -- (driven off part way: what was being tried put back, and waited for again)
  local okM, spd = pcall(function() local o = scenetree.findObjectById(state.vid); return o and o:getVelocity():length() end)
  if okM and spd and spd > 2 and (SF.phase == 'probe' or SF.phase == 'solve') then
    for _, K in ipairs(SF.use or {}) do if K.base then setK(K.k, K.base) end end
    SF.phase, SF.t = 'wait', 0
    return
  end
  if (SF.wait or 0) > 0 then SF.wait = SF.wait - 1; return end
  local use = SF.use
  if SF.phase == 'probe' then
    if SF.k == 0 then local E0 = measure(P, SF.S); SF.head0 = E0.headRaw end
    local e = vecOf(measure(P, SF.S), use)
    if SF.k == 0 then SF.e0 = e
    else
      local K = use[SF.k]
      local col = {}
      for r = 1, #e do col[r] = (e[r] - SF.e0[r]) / K.dst end
      SF.Jc[SF.k] = col
      setK(K.k, K.base)
    end
    SF.k = SF.k + 1
    local K = use[SF.k]
    if K then
      K.dst = (K.base + K.st > K.hi) and -K.st or K.st
      setK(K.k, K.base + K.dst)
      SF.wait = SF_WAIT
      return
    end
    SF.phase, SF.wait = 'solve', SF_WAIT
    return
  end
  if SF.phase == 'solve' then
    local E = measure(P, SF.S)
    local ok = true
    for _, K in ipairs(use) do if abs(E[K.e] or 0) > TOL[K.e] then ok = false end end
    if ok or SF.iter >= SF_ITERS then SF.phase, SF.wait = 'reach', SF_WAIT; return end
    SF.iter = SF.iter + 1
    local x = solveN(SF.Jc, vecOf(E, use), #use)
    if not x then SF.phase = 'reach'; return end
    for i, K in ipairs(use) do
      local v0 = num(K.k)
      setK(K.k, max(K.lo, min(K.hi, v0 + max(-K.st * 5, min(K.st * 5, x[i])))))
    end
    SF.wait = SF_WAIT
    return
  end
  if SF.phase == 'reach' then
    local need, why = reachNeed(P)
    local pend = SF.pending[state.model or '']
    if need > 0 and not (pend and pend.moved) and seatMoveSet and seatMoveApply then
      local cur = seatMoveOf and seatMoveOf(state.vid, state.model) or 0
      local to = min(SEATMOVE_RANGE[2], cur + need)
      if to - cur >= SF_MOVE_MIN then
        if save then pcall(save) end
        SF.pending[state.model or ''] = { moved = true }
        if ui_message then ui_message(string.format('DARS: %s - the seat comes forward %.0f cm (the car reloads)', why or 'fitting', (to - cur) * 100), 5, 'driverArms') end
        seatMoveSet(to)
        SF.phase, SF.to, SF.rt = 'reload', to, 0
        pcall(seatMoveApply)
        return
      end
    end
    SF.pending[state.model or ''] = nil
    finish(SF.S and 'fitted to this car\'s seat - fine-tune it in the pose studio if you like' or ('visor levelled - ' .. tostring(SF.why)), SF.S == nil)
  end
end
-- console: driverArms.seatFit() - this car fitted again (after you've changed things)
function M.seatFit()
  SF.vid, SF.model, SF.phase = state.vid, state.model, 'wait'
  SF.t = 0
  SF.pending[state.model or ''] = SF.pending[state.model or ''] or {}
end
